import Foundation

/// Noop addition: what to send to the strap's alarm slots, and when.
///
/// A 5.0/MG history sync seems to come back empty when alarm messages arrive in the middle of it, so they wait for a
/// quiet link: no sync running, none about to start. The alarm itself must never be lost to that wait, so it has two
/// limits, and past either one the message goes at once, sync or not.
public enum AlarmSendGate {
    /// Within this of the earliest alarm involved, nothing waits. A sync that brings back an evening away takes a few
    /// minutes; this leaves room for it, a dropped link, a reconnect and a second try before anything is due.
    public static let soon: TimeInterval = 15 * 60
    /// The longest a message waits for a quiet link. A normal sync with its follow-ups is over well before; a sync that
    /// never seems to end can't keep the alarm off the strap for longer than this.
    public static let longest: TimeInterval = 5 * 60
    /// How long the strap gets to answer a read before what it holds counts as unknown, and is written again.
    public static let answerWait: TimeInterval = 20

    public enum Decision: Equatable { case send, wait(until: Date) }

    /// - quiet: no history sync running or about to start.
    /// - waitingSince: when these messages first had to wait, nil if they haven't yet.
    /// - due: the earliest alarm involved, the one being sent or one the strap holds now.
    public static func decide(now: Date, quiet: Bool, waitingSince: Date?, due: Date?) -> Decision {
        if quiet { return .send }
        var until = (waitingSince ?? now).addingTimeInterval(longest)
        if let due, due > now { until = min(until, due.addingTimeInterval(-soon)) }
        return until <= now ? .send : .wait(until: until)
    }

    /// The slots that need a message, and the time for each (0 clears it).
    ///
    /// - want: per slot, the time it should hold, 0 for nothing.
    /// - known: what the strap said it holds. A slot missing here is unknown and gets written.
    /// - untouched: nothing was ever set, so an empty wish needs no clearing either.
    /// Slot 1 is the smart time, which moves a little after every sync: a minute more or less isn't worth a message.
    public static func changes(want: [UInt8: Int], known: [UInt8: Int], now: Int, untouched: Bool) -> [UInt8: Int] {
        want.filter { id, at in
            if at == 0, untouched { return false }
            guard let has = known[id] else { return true }
            return at == 0 ? has != 0 && has >= now : abs(has - at) >= (id == 1 ? 60 : 1)
        }
    }

    /// A strap that answers a write with another time (it refused it, or kept the old one after a clear) must not be
    /// written to again and again: every answer would start the next write. Per slot and link, the same wanted time is
    /// written at most `most` times. Another wanted time, or a new link, starts again.
    public struct Tries: Equatable, Sendable {
        public static let most = 3
        /// The smart time moves a little after every sync, and while it is due it follows the clock: that is still the same wish.
        static func same(_ id: UInt8, _ a: Int, _ b: Int) -> Bool { a == b || (id == 1 && a != 0 && b != 0 && abs(a - b) < 300) }
        struct Slot: Equatable, Sendable { var want: Int, count: Int, last: Int }
        var slots: [UInt8: Slot] = [:]
        public init() {}

        /// The changes that may still be written, and the slots whose writes are used up.
        public func allowed(_ changes: [UInt8: Int]) -> (send: [UInt8: Int], refused: [UInt8]) {
            var send: [UInt8: Int] = [:], refused: [UInt8] = []
            for (id, at) in changes {
                if let s = slots[id], Self.same(id, s.want, at), s.count >= Self.most { refused.append(id) } else { send[id] = at }
            }
            return (send, refused.sorted())
        }
        /// A write went out. Returns true when this was the last one allowed for that time.
        @discardableResult public mutating func sent(_ id: UInt8, _ at: Int) -> Bool {
            if let s = slots[id], Self.same(id, s.want, at) { slots[id]!.count += 1; slots[id]!.last = at } else { slots[id] = Slot(want: at, count: 1, last: at) }
            return slots[id]!.count >= Self.most
        }
        /// The strap says what it holds. The time last written means it takes them, so only refused writes add up.
        public mutating func answered(_ id: UInt8, _ at: Int) { if slots[id]?.last == at { slots[id] = nil } }
    }

    /// The longest a history sync waits in all for alarm messages to settle. Each message makes it wait a few seconds;
    /// a stream of them can't keep it from starting for longer than this.
    public static let syncHoldLongest: TimeInterval = 30

    /// How much longer a sync should wait for an alarm message to settle, nil to start now.
    /// - lastAlarm: when the last alarm message went out. - heldSince: when this sync first had to wait, nil if not yet.
    public static func syncWait(now: Date, lastAlarm: Date?, settle: TimeInterval, heldSince: Date?) -> TimeInterval? {
        guard let lastAlarm else { return nil }
        let wait = settle - now.timeIntervalSince(lastAlarm)
        guard wait > 0 else { return nil }
        let left = syncHoldLongest - now.timeIntervalSince(heldSince ?? now)
        guard left > 0 else { return nil }
        return min(wait, left)
    }

    /// The earliest moment still ahead that these messages are about: a new time, or one the strap would ring at now.
    public static func due(changes: [UInt8: Int], held: [UInt8: Int], now: Int) -> Date? {
        let times = changes.values.filter { $0 > now } + changes.keys.compactMap { held[$0] }.filter { $0 > now }
        return times.min().map { Date(timeIntervalSince1970: TimeInterval($0)) }
    }
}
