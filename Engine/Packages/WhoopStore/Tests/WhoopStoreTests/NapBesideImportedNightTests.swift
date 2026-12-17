import XCTest
@testable import WhoopStore

/// Noop+: a nap added by hand on a day whose night came from an import (a WHOOP export, the demo data) blanked
/// that night: the computed row for the day had 0 minutes of sleep and, because the day now held an edited
/// session, its sleep fields won over the import. Today showed "no night yet" beside a recovery, and the
/// added nap itself was dropped because the imported night won the day.
final class NapBesideImportedNightTests: XCTestCase {
    private func row(_ day: String, sleep: Double?, recovery: Double? = nil) -> DailyMetric {
        DailyMetric(day: day, totalSleepMin: sleep, efficiency: sleep == nil ? nil : 0.9, deepMin: sleep.map { $0 * 0.2 },
                    remMin: nil, lightMin: nil, disturbances: nil, restingHr: 52, avgHrv: 80, recovery: recovery,
                    strain: nil, exerciseCount: nil)
    }

    func testNapBesideImportedNightKeepsTheNight() {
        let imported = [row("2026-12-17", sleep: 409, recovery: 97)]
        let computed = [row("2026-12-17", sleep: 0)]
        let m = DailyMerge.merge(imported: imported, computed: computed, userEditedDays: ["2026-12-17"])
        XCTAssertEqual(m.first?.totalSleepMin, 409)
        XCTAssertEqual(m.first?.recovery, 97)
    }

    func testEditedComputedNightStillWins() {
        let imported = [row("2026-12-17", sleep: 409)]
        let computed = [row("2026-12-17", sleep: 350)]
        XCTAssertEqual(DailyMerge.merge(imported: imported, computed: computed, userEditedDays: ["2026-12-17"]).first?.totalSleepMin, 350)
        XCTAssertEqual(DailyMerge.merge(imported: imported, computed: computed).first?.totalSleepMin, 409, "not edited: the import wins")
    }

    func testAddedNapStaysBesideImportedNight() {
        let night = CachedSleepSession(startTs: 0, endTs: 7 * 3600, efficiency: nil, restingHr: nil, avgHrv: nil, stagesJSON: nil)
        let nap = CachedSleepSession(startTs: 9 * 3600, endTs: 9 * 3600 + 1500, efficiency: nil, restingHr: nil, avgHrv: nil,
                                     stagesJSON: nil, userEdited: true)
        let found = CachedSleepSession(startTs: 3600, endTs: 6 * 3600, efficiency: nil, restingHr: nil, avgHrv: nil, stagesJSON: nil)
        let key: (CachedSleepSession) -> String = { _ in "d" }
        let m = SleepMerge.merge(imported: [night], computed: [nap, found], endDay: key, keepEdited: true)
        XCTAssertEqual(m.map(\.startTs), [0, 9 * 3600], "the imported night and the added nap; the strap's own copy of the night yields")
        XCTAssertEqual(SleepMerge.merge(imported: [night], computed: [nap], endDay: key).count, 1, "old rule unchanged without keepEdited")
    }
}
