import XCTest
@testable import StrandAnalytics
import WhoopProtocol
import WhoopStore

/// Noop+: a stretch with no data at all inside a night is a hole, not sleep. It used to take the stage
/// before it: on the owner's nights a 2-hour cut became 2 hours of unbroken deep sleep.
final class SleepDataHoleTests: XCTestCase {

    private let midnight = 1_749_513_600            // 2025-06-10 00:00:00 UTC
    private func at(_ min: Int) -> Int { midnight + min * 60 }

    private func hr(_ fromMin: Int, _ toMin: Int, _ bpm: Int, every: Int = 1) -> [HRSample] {
        stride(from: at(fromMin), to: at(toMin), by: every).map { HRSample(ts: $0, bpm: bpm) }
    }
    private func still(_ fromMin: Int, _ toMin: Int) -> [GravitySample] {
        stride(from: at(fromMin), to: at(toMin), by: 1).map { GravitySample(ts: $0, x: 0, y: 0, z: 1.0) }
    }
    private func moving(_ fromMin: Int, _ toMin: Int) -> [GravitySample] {
        stride(from: at(fromMin), to: at(toMin), by: 1).map { t in
            t % 2 == 0 ? GravitySample(ts: t, x: 1.0, y: 0, z: 0) : GravitySample(ts: t, x: 0, y: 1.0, z: 0)
        }
    }

    func testAFiveMinuteGapInDenseDataIsAHole() {
        let h = hr(0, 60, 55) + hr(70, 120, 55)
        let holes = SleepStager.dataHoles(start: at(0), end: at(120), hr: h, rr: [], grav: [])
        XCTAssertEqual(holes.count, 1)
        XCTAssertEqual(holes.first?.start, at(60) - 1)
        XCTAssertEqual(holes.first?.end, at(70))
        // Four minutes is a dropout, not a hole.
        XCTAssertTrue(SleepStager.dataHoles(start: at(0), end: at(120), hr: hr(0, 60, 55) + hr(64, 120, 55),
                                            rr: [], grav: []).isEmpty)
    }

    /// Any stream keeps the time recorded: motion without heart rate is not a hole.
    func testMotionAloneIsNotAHole() {
        let holes = SleepStager.dataHoles(start: at(0), end: at(120), hr: hr(0, 60, 55) + hr(70, 120, 55),
                                          rr: [], grav: still(55, 75))
        XCTAssertTrue(holes.isEmpty)
    }

    /// A WHOOP 4.0 night synced from memory has sparse heart rate; its gaps are how it records.
    func testSparseHeartRateFindsNoHoles() {
        let h = hr(0, 480, 55, every: 600)
        XCTAssertTrue(SleepStager.dataHoles(start: at(0), end: at(480), hr: h, rr: [], grav: []).isEmpty)
    }

    func testRemovingHolesSplitsTheStageAroundIt() {
        let stages = [StageSegment(start: 0, end: 1000, stage: "deep"), StageSegment(start: 1000, end: 2000, stage: "light")]
        let out = SleepStager.removingHoles(stages, holes: [(start: 600, end: 1400)])
        XCTAssertEqual(out, [StageSegment(start: 0, end: 600, stage: "deep"), StageSegment(start: 1400, end: 2000, stage: "light")])
    }

    func testEfficiencyIsOverRecordedTime() {
        // 2000 s in bed, 800 s not recorded, 120 s awake of the 1200 recorded.
        let stages = [StageSegment(start: 0, end: 480, stage: "light"), StageSegment(start: 480, end: 600, stage: "wake"),
                      StageSegment(start: 1400, end: 2000, stage: "light")]
        XCTAssertEqual(SleepStager.efficiency(start: 0, end: 2000, stages: stages), 1080.0 / 1200.0, accuracy: 1e-9)
        // Stages that tile the night are unchanged.
        let tiled = [StageSegment(start: 0, end: 1880, stage: "light"), StageSegment(start: 1880, end: 2000, stage: "wake")]
        XCTAssertEqual(SleepStager.efficiency(start: 0, end: 2000, stages: tiled), 1880.0 / 2000.0, accuracy: 1e-9)
    }

    /// End to end: a dense night with 30 minutes missing at 03:00 stays one night, loses those 30 minutes
    /// from its sleep, and carries them as time not recorded.
    func testAHoleInsideANightIsNotSleep() {
        func night(hole: Bool) -> AnalyticsEngine.DayResult {
            let keep: (Int) -> Bool = { !hole || $0 < self.at(180) || $0 >= self.at(210) }
            let h = (hr(-120, -60, 85) + hr(-60, 420, 52) + hr(420, 480, 85)).filter { keep($0.ts) }
            let g = (moving(-120, -60) + still(-60, 420) + moving(420, 480)).filter { keep($0.ts) }
            return AnalyticsEngine.analyzeDay(day: "2025-06-10", hr: h, gravity: g, profile: UserProfile(), baselines: AnalyticsEngine.ProfileBaselines(), tzOffsetSeconds: 0)
        }
        let full = night(hole: false), holed = night(hole: true)
        XCTAssertEqual(full.cachedSleep.count, 1)
        XCTAssertEqual(holed.cachedSleep.count, 1, "a 30-minute hole must not split the night")
        let lost = (full.daily.totalSleepMin ?? 0) - (holed.daily.totalSleepMin ?? 0)
        XCTAssertEqual(lost, 30, accuracy: 1.5)
        guard let c = holed.cachedSleep.first else { return }
        let unrecorded = (Double(c.endTs - c.effectiveStartTs) - HypnogramCoverage.coveredSeconds(stagesJSON: c.stagesJSON)) / 60
        XCTAssertEqual(unrecorded, 30, accuracy: 1.5)
        let stages = AnalyticsEngine.decodeStages(c.stagesJSON)
        XCTAssertFalse(stages.contains { $0.start < self.at(209) && $0.end > self.at(181) }, "nothing is staged inside the hole")
        XCTAssertEqual(holed.daily.efficiency ?? 0, full.daily.efficiency ?? 0, accuracy: 0.02)
    }
}
