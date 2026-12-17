import Foundation

/// Noop+: one line on what stood out about a night, from facts that are there and nothing else. It says what
/// happened next to each other (asleep late, heart rate slow to settle, short, broken, something logged that
/// evening), never that one caused the other. Nothing worth saying: nil.
public enum NightNote {
    public struct Facts: Equatable, Sendable {
        public var asleepMin: Double
        /// What the night should have been.
        public var aimMin: Double
        /// When sleep began, and the usual time over the nights before, in minutes after noon the day before so a
        /// night never wraps.
        public var startMin: Double?, usualStartMin: Double?
        /// Awake between falling asleep and getting up.
        public var awakeMin: Double?
        /// Minutes from falling asleep until heart rate came down near the night's low, and the usual.
        public var settleMin: Double?, usualSettleMin: Double?
        /// Things logged in the five hours before sleep, already worded ("Alcohol at 21:30").
        public var evening: [String]
        public init(asleepMin: Double, aimMin: Double, startMin: Double? = nil, usualStartMin: Double? = nil, awakeMin: Double? = nil,
                    settleMin: Double? = nil, usualSettleMin: Double? = nil, evening: [String] = []) {
            self.asleepMin = asleepMin; self.aimMin = aimMin; self.startMin = startMin; self.usualStartMin = usualStartMin
            self.awakeMin = awakeMin; self.settleMin = settleMin; self.usualSettleMin = usualSettleMin; self.evening = evening
        }
    }

    public static let lateMin = 60.0, shortMin = 45.0, brokenMin = 45.0, settleLongerMin = 40.0, settleLongMin = 60.0

    public static func line(_ f: Facts, span: (Double) -> String) -> String? {
        var bad: [String] = []
        if let s = f.startMin, let u = f.usualStartMin, s - u >= lateMin { bad.append("asleep \(span(s - u)) later than usual") }
        if let s = f.settleMin, let u = f.usualSettleMin, s >= settleLongMin, s - u >= settleLongerMin {
            bad.append("heart rate took \(span(s)) to settle, usually \(span(u))")
        }
        if f.aimMin - f.asleepMin >= shortMin { bad.append("\(span(f.aimMin - f.asleepMin)) short of the night’s aim") }
        if let a = f.awakeMin, a >= brokenMin { bad.append("awake for \(span(a)) in between") }
        let logged = f.evening.isEmpty ? "" : " Logged that evening: " + f.evening.prefix(3).joined(separator: ", ") + "."
        if !bad.isEmpty {
            let two = bad.prefix(2), s = two.joined(separator: ", and ")
            return s.prefix(1).uppercased() + s.dropFirst() + "." + logged
        }
        let long = f.asleepMin >= f.aimMin - 10, calm = (f.awakeMin ?? 0) < 20
        if long && calm { return "Long enough and hardly broken." + logged }
        return logged.isEmpty ? "A normal night for you." : String(logged.dropFirst())
    }

    /// Minutes from `onset` until the first five-minute average within 3 bpm of the night's lowest one.
    /// Needs readings from the first two hours.
    public static func settle(_ buckets: [(ts: Int, bpm: Double)], onset: Int) -> Double? {
        let b = buckets.filter { $0.ts >= onset }.sorted { $0.ts < $1.ts }
        guard let low = b.map(\.bpm).min(), let first = b.first, first.ts - onset < 1800, b.count >= 12 else { return nil }
        return b.first { $0.bpm <= low + 3 }.map { Double($0.ts - onset) / 60 }
    }
}
