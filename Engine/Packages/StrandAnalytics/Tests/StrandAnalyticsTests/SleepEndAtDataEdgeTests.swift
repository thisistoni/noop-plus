import XCTest
@testable import StrandAnalytics
import WhoopProtocol

/// A sleep's end must not land on the last sample only because the data stops there.
///
/// The app runs detection over the streams it has so far. When it is opened a few minutes after
/// someone gets up, the last minutes of the stream are already awake, but they form an active run
/// shorter than `mergeMin`. `mergePeriods` used to fold any short run into its reachable neighbour,
/// and at the end of the data the only neighbour is the sleep before it, so the sleep ran on to the
/// last sample: the moment the app was opened. Once more waking data arrived the active run grew past
/// `mergeMin`, stopped being merged, and the end moved back to where the waking began.
final class SleepEndAtDataEdgeTests: XCTestCase {

    private let refMidnight = 1_749_513_600            // 2025-06-10 00:00:00 UTC, made-up day
    private func at(_ min: Int) -> Int { refMidnight + min * 60 }

    private func stillG(_ fromMin: Int, _ toMin: Int) -> [GravitySample] {
        stride(from: at(fromMin), to: at(toMin), by: 60).map { GravitySample(ts: $0, x: 0, y: 0, z: 1.0) }
    }

    private func movingG(_ fromMin: Int, _ toMin: Int) -> [GravitySample] {
        stride(from: at(fromMin), to: at(toMin), by: 60).enumerated().map { i, t in
            i % 2 == 0 ? GravitySample(ts: t, x: 1.0, y: 0, z: 0)
                       : GravitySample(ts: t, x: 0, y: 1.0, z: 0)
        }
    }

    private func hr(_ fromMin: Int, _ toMin: Int, _ bpm: Int) -> [HRSample] {
        stride(from: at(fromMin), to: at(toMin), by: 10).map { HRSample(ts: $0, bpm: bpm) }
    }

    /// A daytime nap: an awake morning, asleep from minute `napStart` to `wake`, then `awakeMin`
    /// minutes of clearly waking data (moving, heart rate back up), then nothing.
    private func nap(awakeMin: Int, napStart: Int = 14 * 60, wake: Int = 15 * 60 + 40)
        -> (hr: [HRSample], grav: [GravitySample]) {
        let morning = 8 * 60
        let grav = movingG(morning, napStart) + stillG(napStart, wake) + movingG(wake, wake + awakeMin)
        let hrs = hr(morning, napStart, 80) + hr(napStart, wake, 54) + hr(wake, wake + awakeMin, 82)
        return (hrs, grav)
    }

    /// A night: an awake evening, asleep from 23:00 to 07:00, then `awakeMin` minutes awake, then nothing.
    private func night(awakeMin: Int, brief: Bool = false) -> (hr: [HRSample], grav: [GravitySample]) {
        let evening = -3 * 60, onset = -60, wake = 7 * 60
        var grav = movingG(evening, onset)
        var hrs = hr(evening, onset, 78)
        if brief {
            // A brief awakening at 03:00 for six minutes inside the night.
            grav += stillG(onset, 180) + movingG(180, 186) + stillG(186, wake)
            hrs += hr(onset, 180, 52) + hr(180, 186, 75) + hr(186, wake, 52)
        } else {
            grav += stillG(onset, wake)
            hrs += hr(onset, wake, 52)
        }
        grav += movingG(wake, wake + awakeMin)
        hrs += hr(wake, wake + awakeMin, 80)
        return (hrs, grav)
    }

    private func lastEnd(_ s: (hr: [HRSample], grav: [GravitySample])) -> Int? {
        SleepStager.detectSleep(hr: s.hr, gravity: s.grav).last?.end
    }

    /// The table in the report: for N minutes awake before the data stops, where the end lands, in
    /// minutes relative to the real wake. Printed so a run shows the whole shape, asserted below.
    func testPrintTable() {
        let wake = 15 * 60 + 40
        var rows: [String] = []
        for n in [0, 2, 3, 5, 8, 10, 12, 13, 15, 18, 20, 25, 30] {
            let s = nap(awakeMin: n)
            let edge = at(wake + n) - 60
            let end = lastEnd(s)
            let longer = lastEnd(nap(awakeMin: n + 30))
            func rel(_ t: Int?) -> String { t.map { "\(($0 - at(wake)) / 60) min" } ?? "none" }
            rows.append("N=\(n): end \(rel(end))\(end == edge && n > 0 ? " (edge)" : "")"
                        + "  | +30 min awake: end \(rel(longer))")
        }
        print("nap, end relative to the real wake:\n" + rows.joined(separator: "\n"))
    }

    /// Opened a few minutes after getting up from a nap: the end is where the waking began, not the
    /// last sample.
    func testANapEndsWhereTheWakingBeganNotAtTheEdge() {
        let wake = 15 * 60 + 40
        for n in [3, 5, 8, 10, 12, 13, 15, 18, 25] {
            let s = nap(awakeMin: n)
            guard let end = lastEnd(s) else { return XCTFail("N=\(n): the nap must be found") }
            XCTAssertLessThanOrEqual(end, at(wake), "N=\(n): the nap must not run into the waking minutes")
            XCTAssertGreaterThanOrEqual(end, at(wake - 5), "N=\(n): the nap must end near the real wake")
        }
    }

    /// More waking data does not move the end any more: it is the same with N minutes and N + 30.
    /// From about five minutes up: with fewer, the still-window at the edge only sees the past and has
    /// not yet counted the waking minutes as active, so the end can still move back by a few minutes.
    func testMoreWakingDataDoesNotMoveTheEnd() {
        for n in [5, 8, 10, 12, 13] {
            XCTAssertEqual(lastEnd(nap(awakeMin: n)), lastEnd(nap(awakeMin: n + 30)), "N=\(n)")
        }
    }

    /// Still asleep when the data stops: the sleep reaches the edge, because that is all we know.
    func testStillAsleepAtTheEdgeReachesTheEdge() {
        let s = nap(awakeMin: 0)
        XCTAssertEqual(lastEnd(s), at(15 * 60 + 40) - 60)
    }

    /// A night opened a few minutes after waking ends where the waking began.
    func testANightEndsWhereTheWakingBegan() {
        for n in [5, 10, 13] {
            guard let end = lastEnd(night(awakeMin: n)) else { return XCTFail("N=\(n): the night must be found") }
            XCTAssertLessThanOrEqual(end, at(7 * 60), "N=\(n)")
            XCTAssertGreaterThanOrEqual(end, at(7 * 60 - 5), "N=\(n)")
        }
    }

    /// `mergePeriods` on its own: a short active run at the end stays its own run, the same run
    /// between two sleep runs is still absorbed.
    func testMergePeriodsKeepsATrailingShortActiveRun() {
        typealias P = SleepStager.Period
        let out = SleepStager.mergePeriods([P(stage: "sleep", start: 0, end: 3600),
                                            P(stage: "active", start: 3601, end: 3601 + 600)],
                                           keepTrailingActive: true)
        XCTAssertEqual(out.map(\.stage), ["sleep", "active"])
        XCTAssertEqual(out.first?.end, 3600)
        let inside = SleepStager.mergePeriods([P(stage: "sleep", start: 0, end: 3600),
                                               P(stage: "active", start: 3601, end: 3601 + 600),
                                               P(stage: "sleep", start: 4202, end: 7200)],
                                              keepTrailingActive: true)
        XCTAssertEqual(inside.count, 1)
        XCTAssertEqual(inside.first?.end, 7200)
    }

    /// Opened during a brief awakening in the night: for now the night ends where the stir began, and
    /// once the rest of the night has arrived it is one night again.
    func testOpenedDuringABriefAwakeningHealsOnceTheNightContinues() {
        let full = night(awakeMin: 40, brief: true)
        let cut = at(184)   // four minutes into the 03:00 stir
        let early = SleepStager.detectSleep(hr: full.hr.filter { $0.ts < cut },
                                            gravity: full.grav.filter { $0.ts < cut })
        XCTAssertEqual(early.count, 1)
        XCTAssertLessThanOrEqual(early.last?.end ?? .max, at(180))
        let later = SleepStager.detectSleep(hr: full.hr, gravity: full.grav)
        XCTAssertEqual(later.count, 1)
        XCTAssertGreaterThanOrEqual(later.last?.end ?? 0, at(7 * 60 - 5))
    }

    /// A brief awakening inside the night still stays inside the night.
    func testABriefAwakeningInsideTheNightStaysInside() {
        let sessions = SleepStager.detectSleep(hr: night(awakeMin: 40, brief: true).hr,
                                               gravity: night(awakeMin: 40, brief: true).grav)
        XCTAssertEqual(sessions.count, 1, "the stir must not split the night")
        XCTAssertLessThanOrEqual(abs((sessions.first?.start ?? 0) - at(-60)), 5 * 60)
        XCTAssertLessThanOrEqual(sessions.first?.end ?? 0, at(7 * 60))
        XCTAssertGreaterThanOrEqual(sessions.first?.end ?? 0, at(7 * 60 - 5))
    }
}
