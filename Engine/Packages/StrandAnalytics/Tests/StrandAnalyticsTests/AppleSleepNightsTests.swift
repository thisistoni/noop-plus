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

    // MARK: The first day of a read

    private var utc: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }
    /// What a HealthKit query from `from` returns: every sample that reaches past it.
    private func read(_ s: [AppleSleepNights.Sample], from: Int) -> [AppleSleepNights.Sample] { s.filter { $0.end > from } }
    /// A night the Watch writes in short pieces: 22:00 to 06:30, the first ones over before midnight.
    private var pieces: [AppleSleepNights.Sample] {
        stride(from: -2.0, to: 6.5, by: 0.5).map { AppleSleepNights.Sample(start: at($0), end: at($0 + 0.5), stage: .core, source: "watch") }
    }

    func testAReadBeginsAt18TheEveningBefore() {
        let day = Date(timeIntervalSince1970: TimeInterval(at(9)))
        XCTAssertEqual(Int(AppleSleepNights.readStart(day: day, calendar: utc).timeIntervalSince1970), at(-6))
        XCTAssertEqual(Int(AppleSleepNights.readStart(day: Date(timeIntervalSince1970: TimeInterval(midnight)), calendar: utc).timeIntervalSince1970), at(-6))
    }

    func testTheFirstNightOfAReadIsWhole() {
        let first = dayOf(midnight)
        // Before: read from midnight, the first night lost its two hours before it.
        XCTAssertEqual(AppleSleepNights.nights(read(pieces, from: midnight), dayOf: dayOf)[first]!.asleepMin, 390, accuracy: 1e-9)
        // Now: read from 18:00 the evening before, the whole night.
        let from = Int(AppleSleepNights.readStart(day: Date(timeIntervalSince1970: TimeInterval(midnight)), calendar: utc).timeIntervalSince1970)
        let n = AppleSleepNights.nights(read(pieces, from: from), dayOf: dayOf, from: first)
        XCTAssertEqual(n[first]!.asleepMin, 510, accuracy: 1e-9)
        XCTAssertEqual(n[first], AppleSleepNights.nights(pieces, dayOf: dayOf)[first])
    }

    func testNoNightBeforeTheFirstDayIsKept() {
        // A nap over at 17:30 the day before is that day's and stays out; one that runs past 18:00 is the first night's.
        let early = AppleSleepNights.Sample(start: at(-8), end: at(-6.5), stage: .core, source: "watch")
        let late = AppleSleepNights.Sample(start: at(-6.5), end: at(-5.5), stage: .core, source: "watch")
        let n = AppleSleepNights.nights([early, late] + pieces, dayOf: dayOf, from: dayOf(midnight))
        XCTAssertEqual(Set(n.keys), [dayOf(midnight)])
        XCTAssertEqual(n[dayOf(midnight)]!.asleepMin, 510 + 60, accuracy: 1e-9)
    }
}
