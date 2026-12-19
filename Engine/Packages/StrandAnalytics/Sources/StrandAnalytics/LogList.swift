import Foundation

/// Noop+: the things someone logs, in two groups. The usual ones are tapped when they happen; the lasting ones stay on
/// until they're tapped again (`Spells`): Ill and Night shift come with the app, and people add their own ("On holiday").
///
/// A name is one thing whatever its letters: "coffee" and "Coffee" are the same, and the first spelling is kept.
/// A name typed into the other group's field moves to that group; what was logged under it stays as it is.
public struct LogList: Equatable, Sendable {
    public static let start = ["Coffee", "Alcohol", "Big meal", "Sauna", "Cold shower", "Stress"]
    /// The lasting ones that come with the app. They're always lasting: typed into either field, they come back as lasting.
    public static let builtIn = ["Ill", "Night shift"]

    public var list: [String]                // tapped when it happens, in this order
    public var lasting: [String]             // stays on until tapped again, in this order
    public var lastingOff: [String]          // lasting ones taken off the list, to put back

    public init(list: [String] = LogList.start, lasting: [String] = LogList.builtIn, lastingOff: [String] = []) {
        self.list = list; self.lasting = lasting; self.lastingOff = lastingOff
    }

    static let listKey = "log.tags", lastingKey = "log.lasting", lastingOffKey = "log.lasting.off", oldOffKey = "log.spells.off"

    /// What's saved. Before there were lasting ones of one's own, only the built-in ones taken off were kept
    /// (`log.spells.off`): they stay off, and the usual list is read as it is.
    public static func load(_ d: UserDefaults = .standard) -> LogList {
        let list = d.stringArray(forKey: listKey) ?? start
        if let l = d.stringArray(forKey: lastingKey) {
            return LogList(list: list, lasting: l, lastingOff: d.stringArray(forKey: lastingOffKey) ?? [])
        }
        let old = d.stringArray(forKey: oldOffKey) ?? []
        return LogList(list: list, lasting: builtIn.filter { !old.contains($0) }, lastingOff: builtIn.filter(old.contains))
    }
    public func save(_ d: UserDefaults = .standard) {
        d.set(list, forKey: Self.listKey); d.set(lasting, forKey: Self.lastingKey); d.set(lastingOff, forKey: Self.lastingOffKey)
        d.set(lastingOff.filter { Self.isBuiltIn($0) }, forKey: Self.oldOffKey)      // read by an older version, after going back
    }

    public static func clean(_ t: String) -> String { String(t.trimmingCharacters(in: .whitespacesAndNewlines).prefix(30)) }
    static func same(_ a: String, _ b: String) -> Bool { a.lowercased() == b.lowercased() }
    static func find(_ t: String, in x: [String]) -> String? { x.first { same($0, t) } }
    public static func isBuiltIn(_ t: String) -> Bool { find(t, in: builtIn) != nil }

    /// Lasting, on the list or taken off.
    public func isLasting(_ t: String) -> Bool { Self.find(t, in: lasting + lastingOff) != nil || Self.isBuiltIn(t) }
    /// The name as it's kept, from a note in any letters.
    public func tag(_ note: String) -> String { Self.find(note, in: list + lasting + lastingOff + Self.builtIn) ?? note }

    /// What came with the app or was lasting, and was taken off: to put it back.
    public var off: [String] {
        Self.start.filter { s in Self.find(s, in: list + lasting + lastingOff) == nil } + lastingOff
    }

    /// What `add` did, for the caller to act on: a lasting one that became a usual one ends its stretch if one is on.
    public struct Added: Equatable, Sendable { public let name: String; public let wasLasting: Bool }

    /// Adds `t` to the usual ones, or with `lasting` to the lasting ones. Already in the other group, it moves.
    @discardableResult public mutating func add(_ t: String, lasting toLasting: Bool) -> Added? {
        let t = Self.clean(t); guard !t.isEmpty else { return nil }
        if let b = Self.find(t, in: Self.builtIn) { putBack(b); return Added(name: b, wasLasting: true) }
        let inList = Self.find(t, in: list), inLasting = Self.find(t, in: lasting), inOff = Self.find(t, in: lastingOff)
        let name = inList ?? inLasting ?? inOff ?? t
        if toLasting {
            if inLasting != nil { return Added(name: name, wasLasting: true) }
            list.removeAll { Self.same($0, name) }; lastingOff.removeAll { Self.same($0, name) }
            lasting.append(name)
            return Added(name: name, wasLasting: inOff != nil)
        }
        if inList != nil { return Added(name: name, wasLasting: false) }
        lasting.removeAll { Self.same($0, name) }; lastingOff.removeAll { Self.same($0, name) }
        list.append(name)
        return Added(name: name, wasLasting: inLasting != nil || inOff != nil)
    }

    /// Takes it off Today. A lasting one waits under "Not on Today"; a usual one goes (one that came with the app waits too).
    public mutating func remove(_ t: String) {
        if let l = Self.find(t, in: lasting) {
            lasting.removeAll { Self.same($0, l) }
            if Self.find(l, in: lastingOff) == nil { lastingOff.append(l) }
        } else { list.removeAll { Self.same($0, t) } }
    }

    /// Drops a lasting one of their own for good, from the list and from "Not on Today": for one that was never on
    /// (a typing mistake), which would otherwise wait under "Not on Today" for ever. The built-in ones always wait.
    public mutating func forget(_ t: String) {
        guard !Self.isBuiltIn(t) else { return }
        lasting.removeAll { Self.same($0, t) }; lastingOff.removeAll { Self.same($0, t) }
    }

    /// Puts one from "Not on Today" back where it was.
    public mutating func back(_ t: String) {
        if let o = Self.find(t, in: lastingOff) { putBack(o) } else { add(t, lasting: false) }
    }
    private mutating func putBack(_ t: String) {
        lastingOff.removeAll { Self.same($0, t) }; list.removeAll { Self.same($0, t) }
        if Self.find(t, in: lasting) == nil { lasting.append(t) }
    }

    public mutating func move(_ from: IndexSet, _ to: Int) { list.move(fromOffsets: from, toOffset: to) }
}

extension Array {
    fileprivate mutating func move(fromOffsets s: IndexSet, toOffset d: Int) {
        let moving = s.sorted().map { self[$0] }
        let before = s.filter { $0 < d }.count
        for i in s.sorted(by: >) { remove(at: i) }
        insert(contentsOf: moving, at: Swift.max(0, Swift.min(count, d - before)))
    }
}
