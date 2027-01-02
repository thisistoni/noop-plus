import WhoopProtocol
import XCTest
@testable import StrandAnalytics

final class StrainThroughDayTests: XCTestCase {
    private let marks = (0...96).map { 1_000_000 + $0 * 900 }
    /// Resting 60, highest 160: zone 1 starts at 110, zone 3 at 130.
    private func day(_ bpm: (Int) -> Int, hours: Int = 24, step: Int = 30) -> [HRSample] {
        stride(from: 0, to: hours * 3600, by: step).map { HRSample(ts: 1_000_000 + $0, bpm: bpm($0)) }
    }
    private func make(_ hr: [HRSample], until: Int? = nil, _ w: [Range<Int>] = []) -> StrainThroughDay.Result? {
        StrainThroughDay.make(hr, marks: marks, until: until, workouts: w, restingHR: 60, maxHR: 160)
    }

    func testEndsOnTheDaysOwnStrain() throws {
        let hr = day { 70 + ($0 / 700) % 80 }, r = try XCTUnwrap(make(hr))
        XCTAssertEqual(r.total, try XCTUnwrap(StrainScorer.strain(hr, maxHR: 160, restingHR: 60)), accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(r.line.last), r.total); XCTAssertEqual(r.line.count, 97); XCTAssertEqual(r.line[0], 0)
        XCTAssertEqual(r.line, r.line.sorted())
    }
    func testRisesOnlyWhileTheHeartWorks() throws {
        // An hour in zone 3 from 12:00 on.
        let noon = 12 * 3600, hr = day { (noon..<noon + 3600).contains($0) ? 135 : 70 }, r = try XCTUnwrap(make(hr))
        XCTAssertEqual(r.line[48], 0); XCTAssertGreaterThan(r.line[49], 0)
        XCTAssertEqual(r.line[52], StrainScorer.trimpToStrain(180), accuracy: 0.01)
        XCTAssertEqual(r.line[52], r.line[96])
    }
    func testSplitsWorkoutsFromTheRestAndLosesNoMinute() throws {
        let noon = 12 * 3600, hr = day { (noon..<noon + 3600).contains($0) ? 135 : 70 }
        let start = 1_000_000 + noon, r = try XCTUnwrap(make(hr, [start..<start + 2400]))
        XCTAssertEqual(StrainThroughDay.Result.effort(r.workouts), 40, accuracy: 0.01)
        XCTAssertEqual(StrainThroughDay.Result.effort(r.rest), 20, accuracy: 0.01)
        XCTAssertEqual((r.workouts + r.rest).reduce(0, +), 1440, accuracy: 0.6)
    }
    func testTodayStopsAtNow() throws {
        let r = try XCTUnwrap(make(day({ _ in 120 }, hours: 10), until: 1_000_000 + 10 * 3600 + 60))
        XCTAssertEqual(r.line.count, 41)
    }
    func testAGapWithoutTheStrapAddsNothing() throws {
        let hr = day({ _ in 135 }).filter { $0.ts < 1_003_600 || $0.ts >= 1_020_000 && $0.ts < 1_020_060 }
        let r = try XCTUnwrap(make(hr))
        XCTAssertEqual(StrainThroughDay.Result.effort(r.rest), 63, accuracy: 1)      // the hour, two minutes into the gap, one after it
    }
    func testNothingToShow() {
        XCTAssertNil(make([])); XCTAssertNil(StrainThroughDay.make(day { _ in 80 }, marks: marks, workouts: [], restingHR: 160, maxHR: 160))
    }
    func testMinutesLeadToTheTarget() {
        // 60 minutes in zone 2 are 120 points.
        XCTAssertEqual(StrainThroughDay.minutes(from: 0, to: StrainScorer.trimpToStrain(120), zone: 2), 60, accuracy: 0.1)
        let now = StrainScorer.trimpToStrain(50), then = StrainScorer.trimpToStrain(140)
        XCTAssertEqual(StrainThroughDay.minutes(from: now, to: then, zone: 3), 30, accuracy: 0.1)
        XCTAssertEqual(StrainThroughDay.minutes(from: 50, to: 40, zone: 2), 0)
    }
    func testSessionPicksAZoneThatFitsTheTime() throws {
        let easy = try XCTUnwrap(StrainThroughDay.session(from: 0, to: 42)); XCTAssertEqual(easy.zone, 2); XCTAssertEqual(easy.minutes, 20)
        let hard = try XCTUnwrap(StrainThroughDay.session(from: 41, to: 58)); XCTAssertEqual(hard.zone, 3); XCTAssertEqual(hard.minutes, 45)
        XCTAssertNil(StrainThroughDay.session(from: 0, to: 80)); XCTAssertNil(StrainThroughDay.session(from: 60, to: 58))
        XCTAssertEqual(StrainThroughDay.session(from: 41.9, to: 42)?.minutes, 5)
    }
}
