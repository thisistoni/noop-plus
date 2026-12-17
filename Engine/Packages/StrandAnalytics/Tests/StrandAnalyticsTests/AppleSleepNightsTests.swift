import XCTest
@testable import StrandAnalytics

/// Noop+: Apple Health sleep as whole nights, from one source.
final class AppleSleepNightsTests: XCTestCase {
    private let midnight = 1_765_000_000 - 1_765_000_000 % 86_400      // a UTC midnight
    private func dayOf(_ ts: Int) -> String { AnalyticsEngine.dayString(ts, offsetSec: 0) }
    private func at(_ h: Double) -> Int { midnight + Int(h * 3600) }

    func testANightAcrossMidnightStaysOneNight() {
        let s = [AppleSleepNights.Sample(start: at(-1), end: at(-0.25), stage: .core, source: "watch"),
                 AppleSleepNights.Sample(start: at(-0.25), end: at(1), stage: .deep, source: "watch"),
                 AppleSleepNights.Sample(start: at(1), end: at(7), stage: .rem, source: "watch")]
        let n = AppleSleepNights.nights(s, dayOf: dayOf)
        XCTAssertEqual(n.count, 1)
        let night = n[dayOf(midnight)]!
        XCTAssertEqual(night.asleepMin, 480, accuracy: 1e-9)
        XCTAssertEqual(night.deepMin, 75, accuracy: 1e-9)
    }

    func testTwoSourcesForOneNightAreNotAddedUp() {
        let watch = [AppleSleepNights.Sample(start: at(-1), end: at(7), stage: .core, source: "watch")]
        let app = [AppleSleepNights.Sample(start: at(0), end: at(6.5), stage: .core, source: "app")]
        let night = AppleSleepNights.nights(watch + app, dayOf: dayOf)[dayOf(midnight)]!
        XCTAssertEqual(night.asleepMin, 480, accuracy: 1e-9)
        XCTAssertEqual(night.source, "watch")
    }

    func testAnAfternoonNapIsThatDay() {
        let nap = [AppleSleepNights.Sample(start: at(14), end: at(15), stage: .core, source: "watch")]
        XCTAssertNotNil(AppleSleepNights.nights(nap, dayOf: dayOf)[dayOf(midnight)])
    }
}
