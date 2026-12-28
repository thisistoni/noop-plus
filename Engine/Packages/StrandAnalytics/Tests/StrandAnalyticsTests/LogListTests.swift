import XCTest
@testable import StrandAnalytics

final class LogListTests: XCTestCase {
    private func fresh() -> UserDefaults {
        let n = "loglist.\(UUID().uuidString)"; let d = UserDefaults(suiteName: n)!; d.removePersistentDomain(forName: n); return d
    }

    // MARK: What's saved, after the update

    func testNothingSavedGivesTheStartingList() {
        let l = LogList.load(fresh())
        XCTAssertEqual(l.list, LogList.start); XCTAssertEqual(l.lasting, ["Ill", "Night shift"]); XCTAssertEqual(l.lastingOff, [])
        XCTAssertEqual(l.off, [])
    }

    func testAnOlderListIsKeptExactly() {
        let d = fresh(), mine = ["Sauna", "Matcha", "coffee", "Late screen", "Big meal"]
        d.set(mine, forKey: "log.tags"); d.set(["Night shift"], forKey: "log.spells.off")
        let l = LogList.load(d)
        XCTAssertEqual(l.list, mine)
        XCTAssertEqual(l.lasting, ["Ill"]); XCTAssertEqual(l.lastingOff, ["Night shift"])
        XCTAssertEqual(l.off, ["Alcohol", "Cold shower", "Stress", "Night shift"])     // "coffee" is Coffee
    }

    func testSavedAndReadAgain() {
        let d = fresh()
        var l = LogList.load(d); l.add("On holiday", lasting: true); l.remove("Ill"); l.save(d)
        let r = LogList.load(d)
        XCTAssertEqual(r, l)
        XCTAssertEqual(d.stringArray(forKey: "log.spells.off"), ["Ill"])                 // an older version still sees Ill taken off
    }

    // MARK: Adding and moving

    func testTypedInTheLastingFieldIsLasting() {
        var l = LogList()
        XCTAssertEqual(l.add("  On holiday ", lasting: true), .init(name: "On holiday", wasLasting: false))
        XCTAssertEqual(l.lasting, ["Ill", "Night shift", "On holiday"]); XCTAssertFalse(l.list.contains("On holiday"))
        XCTAssertNil(l.add("   ", lasting: true))
    }

    func testAUsualOneTypedAsLastingMovesAndKeepsItsSpelling() {
        var l = LogList()
        XCTAssertEqual(l.add("sauna", lasting: true), .init(name: "Sauna", wasLasting: false))
        XCTAssertEqual(l.lasting.last, "Sauna"); XCTAssertFalse(l.list.contains("Sauna"))
        XCTAssertFalse(l.off.contains("Sauna"))                                         // not also "taken off" as a usual one
        XCTAssertEqual(l.tag("SAUNA"), "Sauna")
    }

    func testALastingOneTypedAtTheTopBecomesUsual() {
        var l = LogList(); l.add("Injured", lasting: true)
        XCTAssertEqual(l.add("injured", lasting: false), .init(name: "Injured", wasLasting: true))
        XCTAssertEqual(l.list.last, "Injured"); XCTAssertFalse(l.isLasting("Injured"))
    }

    func testSameNameInOtherLettersIsOneThing() {
        var l = LogList(); l.add("Travelling", lasting: true)
        XCTAssertEqual(l.add("TRAVELLING", lasting: true), .init(name: "Travelling", wasLasting: true))
        XCTAssertEqual(l.lasting.filter { $0.lowercased() == "travelling" }.count, 1)
        XCTAssertEqual(l.add("coffee", lasting: false)?.name, "Coffee"); XCTAssertEqual(l.list.filter { $0 == "Coffee" }.count, 1)
    }

    func testBuiltInOnesStayLastingWhereverTheyreTyped() {
        var l = LogList(); l.remove("Ill")
        XCTAssertEqual(l.add("ill", lasting: false), .init(name: "Ill", wasLasting: true))
        XCTAssertTrue(l.lasting.contains("Ill")); XCTAssertFalse(l.list.contains("Ill")); XCTAssertEqual(l.lastingOff, [])
    }

    // MARK: Taking off and putting back

    func testOwnLastingTakenOffWaitsAndComesBackLasting() {
        var l = LogList(); l.add("On holiday", lasting: true); l.add("Injured", lasting: true)
        l.remove("On holiday")
        XCTAssertEqual(l.off, ["On holiday"]); XCTAssertTrue(l.isLasting("On holiday"))
        l.back("On holiday")
        XCTAssertEqual(l.lasting.last, "On holiday"); XCTAssertEqual(l.off, [])
    }

    func testAllLastingTakenOff() {
        var l = LogList(); l.remove("Ill"); l.remove("Night shift")
        XCTAssertEqual(l.lasting, []); XCTAssertEqual(l.off, ["Ill", "Night shift"])
        l.add("Away", lasting: true); XCTAssertEqual(l.lasting, ["Away"])
    }

    func testTypingOneThatsTakenOffPutsItBack() {
        var l = LogList(); l.add("Away", lasting: true); l.remove("Away")
        XCTAssertEqual(l.add("away", lasting: true), .init(name: "Away", wasLasting: true)); XCTAssertEqual(l.lastingOff, [])
        l.remove("Away")
        XCTAssertEqual(l.add("away", lasting: false), .init(name: "Away", wasLasting: true))
        XCTAssertEqual(l.list.last, "Away"); XCTAssertEqual(l.lastingOff, [])
    }

    func testMove() {
        var l = LogList(list: ["A", "B", "C"]); l.move(0, 1); XCTAssertEqual(l.list, ["B", "A", "C"])
        l.move(2, 0); XCTAssertEqual(l.list, ["C", "B", "A"])
        l.move(0, 2); XCTAssertEqual(l.list, ["B", "A", "C"])
        l.move(0, 3); l.move(-1, 0); XCTAssertEqual(l.list, ["B", "A", "C"], "a place that isn't there changes nothing")
        l.lasting = ["Ill", "Away"]; l.move(1, 0, lasting: true); XCTAssertEqual(l.lasting, ["Away", "Ill"]); XCTAssertEqual(l.list, ["B", "A", "C"])
    }

    // MARK: On and off across days

    func testOnStaysOnAcrossDaysUntilTapped() {
        let d = fresh(), c = Calendar(identifier: .gregorian)
        let fri = c.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 19))!, sun = c.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 8))!
        Spells.toggle(named: "On holiday", at: fri, d)
        XCTAssertNotNil(Spells.current(named: "on holiday", d))                         // still on, read again later, in any letters
        XCTAssertEqual(Spells.days(Spells.load(named: "On holiday", d), now: sun, calendar: c), ["2026-12-18", "2026-12-19", "2026-12-20"])
        XCTAssertEqual(Spells.toggle(named: "On holiday", at: sun, d), fri)
        XCTAssertNil(Spells.current(named: "On holiday", d))
        XCTAssertEqual(Spells.load(named: "On holiday", d), [Spell(start: fri.timeIntervalSince1970, end: sun.timeIntervalSince1970)])
    }

    func testOwnOnesDontTouchIllOrEachOther() {
        let d = fresh()
        Spells.toggle(named: "Injured", at: Date(timeIntervalSince1970: 1000), d)
        XCTAssertTrue(Spells.load(.ill, d).isEmpty); XCTAssertTrue(Spells.load(named: "Away", d).isEmpty)
        Spells.toggle(named: "Ill", at: Date(timeIntervalSince1970: 2000), d)
        XCTAssertEqual(Spells.load(.ill, d).count, 1)                                     // Ill by name is the built-in one
        XCTAssertTrue(Spells.end(named: "Injured", at: Date(timeIntervalSince1970: 3000), d))
        XCTAssertFalse(Spells.end(named: "Injured", at: Date(timeIntervalSince1970: 4000), d))
    }

    func testNoEntriesNoStretch() {
        // A usual one moved to lasting has no stretch until it's tapped: its old one-off entries are notes, not stretches.
        XCTAssertNil(Spells.current(named: "Coffee", fresh()))
    }

    /// A lasting one of their own that is forgotten is gone from both places; a built-in one can't be forgotten.
    func testForgetDropsAnOwnLastingOneForGood() {
        var l = LogList()
        l.add("On holliday", lasting: true)
        l.remove("On holliday")
        XCTAssertTrue(l.off.contains("On holliday"))
        l.forget("on holliday")
        XCTAssertFalse(l.off.contains("On holliday"))
        XCTAssertFalse(l.isLasting("On holliday"))
        l.remove("Ill"); l.forget("Ill")
        XCTAssertTrue(l.off.contains("Ill"))
    }
}
