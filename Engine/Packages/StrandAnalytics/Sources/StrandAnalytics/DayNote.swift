import Foundation

/// Noop+: the day in a few words, from what is most worth knowing about it. The same on Today, in the widget and in the
/// morning's notification. Only facts that are on other pages too, so nothing here is a new judgement.
public enum DayNote {
    public struct Facts: Equatable, Sendable {
        public var recovery: Int
        /// The mornings before, newest first, nil where there was no recovery.
        public var before: [Int?]
        /// Today's strain so far and what suits today.
        public var strain: Int?, target: ClosedRange<Int>?
        /// The days before, newest first, nil where there was none.
        public var strains: [Int?]
        public var asleepMin: Double?, needMin: Double?
        /// Owed now.
        public var debtMin: Double
        public init(recovery: Int, before: [Int?] = [], strain: Int? = nil, target: ClosedRange<Int>? = nil, strains: [Int?] = [],
                    asleepMin: Double? = nil, needMin: Double? = nil, debtMin: Double = 0) {
            self.recovery = recovery; self.before = before; self.strain = strain; self.target = target; self.strains = strains
            self.asleepMin = asleepMin; self.needMin = needMin; self.debtMin = debtMin
        }
    }
    /// A big day (as the app calls it), an easy one, a night far too short, a debt worth a word, a jump worth a word.
    public static let bigDay = 67, easyDay = 30, shortMin = 90.0, debtMin = 120.0, jump = 12, best = 7

    /// A steady day with nothing special about it.
    static let plain = "Fit for a moderate workout."

    /// The day's strain is where it should be, or past it.
    public static func done(_ f: Facts) -> Bool {
        guard let s = f.strain, let t = f.target else { return false }
        return f.recovery < 34 ? s > t.upperBound : s >= t.lowerBound
    }

    /// The headline.
    public static func head(_ f: Facts, span: (Double) -> String) -> String {
        let r = f.recovery, down = r < 34, up = r >= 67
        if let s = f.strain, let t = f.target {
            if down { if s > t.upperBound { return "That’s enough for today." } }
            else if s > t.upperBound { return "Past your target. Rest now." }
            else if s >= t.lowerBound { return "Target reached. Wind down." }
        }
        let short = zip2(f.needMin, f.asleepMin).map { $0 - $1 } ?? 0
        let yesterday = f.strains.first ?? nil, big = (yesterday ?? 0) >= bigDay
        let easy = f.strains.prefix(3).compactMap { $0 }.filter { $0 < easyDay }.count == 3
        let change = (f.before.first ?? nil).map { r - $0 }
        if down {
            if short >= shortMin { return "Too little sleep. Take it easy." }
            if big { return "Yesterday’s \(yesterday!) is still in you." }
            return "Run down. Take it easy."
        }
        if up {
            // "Best in a week" only over days that nearly all had a recovery to beat.
            let n = f.before.prefix { $0.map { $0 < r } ?? true }.count, had = f.before.prefix(n).compactMap { $0 }.count
            if n >= best, Double(had) >= 0.7 * Double(n) { return "Your best morning in \(n) days." }
            if easy { return "Rested. Time for a hard day." }
            if let c = change, c >= jump { return "Up \(c) since yesterday. Go hard." }
            return "Recovered. Go hard today."
        }
        if short >= shortMin { return "Short night. Keep it moderate." }
        if big, (f.strains.dropFirst().first ?? nil) ?? 0 >= bigDay { return "Two big days. Go lighter now." }
        if let c = change, c <= -jump { return "Down \(-c) since yesterday." }
        if f.debtMin >= debtMin { return "You owe \(span(f.debtMin)) of sleep." }
        if let c = change, c >= jump { return "Back up \(c) since yesterday." }
        if easy { return "Three easy days. Room to train." }
        return plain
    }

    /// What to do with it, where the target isn't shown beside it. nil once the day's strain is done.
    public static func action(_ f: Facts) -> String? {
        guard let t = f.target, !done(f) else { return nil }
        return f.recovery < 34 ? "Stay under a strain of \(t.upperBound)." : f.recovery >= 67 ? "A strain of \(t.lowerBound) to \(t.upperBound) suits you." : "Aim for a strain of \(t.lowerBound) to \(t.upperBound)."
    }
    private static func zip2<A, B>(_ a: A?, _ b: B?) -> (A, B)? { a.flatMap { a in b.map { (a, $0) } } }
}
