import Foundation

/// Noop+: what the things someone logs do, tested the way many tests at once have to be.
///
/// The log page used to test every logged thing against four morning readings, each at p < 0.05 with nothing
/// else, so with a handful of things logged a false "effect" was more likely than not to turn up somewhere.
///
/// - **Like with like.** Each morning is put in a group by the kind of day before it: weekend or not, and how hard
///   the day before was (the person's own easier, middle or harder third of strain). Mornings after the logged
///   thing are compared with mornings without it in the same group, and the group differences are averaged,
///   weighted by how many logged mornings each has. That way "alcohol on Saturdays after a long ride" isn't
///   measured against quiet Tuesdays. Used when at least 70 % of the logged mornings (and 5) have a match in their
///   group; otherwise the plain difference, and the page says so.
/// - **Chance.** Every number on the page is one test. Their p-values are adjusted together with the
///   Benjamini–Hochberg method, so of the effects shown at q ≤ 0.10, about one in ten or fewer is chance.
/// - **Worth it.** An effect is shown only if it also is at least the smallest change worth noticing: a fifth of
///   how much that reading usually differs from day to day (0.2 × its spread, a small effect in Cohen's terms),
///   and with at least 5 mornings on each side. Everything else reads "no clear effect yet", always with the days.
public enum LogEffects {
    public static let minDays = 5
    public static let fdr = 0.10
    public static let worthSpreads = 0.2
    public static let matchShare = 0.7

    public struct Test: Sendable {
        public let tag: String, outcome: String
        public let with: Set<String>, without: Set<String>
        public let values: [String: Double]
        /// The group of the day before each morning, for like-with-like.
        public let group: [String: String]
        public init(tag: String, outcome: String, with: Set<String>, without: Set<String>, values: [String: Double], group: [String: String] = [:]) {
            self.tag = tag; self.outcome = outcome; self.with = with; self.without = without; self.values = values; self.group = group
        }
    }

    public struct Result: Equatable, Sendable {
        public let tag: String, outcome: String
        public let delta: Double
        public let nWith: Int, nWithout: Int
        public let matched: Bool
        public let p: Double
        /// Adjusted for all the tests made together (Benjamini–Hochberg).
        public var q: Double
        /// The smallest change worth noticing for this reading.
        public let worth: Double
        public var shown: Bool { q <= LogEffects.fdr && abs(delta) >= worth && min(nWith, nWithout) >= LogEffects.minDays }
    }

    /// Values that each are a change (like heart rate in the hour after against before, or stress in the hours after
    /// against the same hours on other days, `LogStress`). `nWithout`: how many days it was measured against, when that
    /// isn't the same as the values. `against`: the variance of the average it was measured against, with its degrees of
    /// freedom, when that's a sample of its own (0 for a change within the same day).
    public struct Changes: Sendable {
        public let tag: String, outcome: String, values: [Double], worth: Double
        public let nWithout: Int?, matched: Bool
        public let against: Double, againstDf: Double
        public init(tag: String, outcome: String, values: [Double], worth: Double, nWithout: Int? = nil, matched: Bool = true, against: Double = 0, againstDf: Double = 1) {
            self.tag = tag; self.outcome = outcome; self.values = values; self.worth = worth; self.nWithout = nWithout; self.matched = matched
            self.against = against; self.againstDf = againstDf
        }
    }

    /// Where one thing stands for one reading, for a list that says something about each.
    public enum Standing: Equatable, Sendable {
        case clear(Double)
        /// Enough days, and no difference that's both clear and worth noticing.
        case unclear
        /// This many more with it, or without it, before it's compared.
        case needs(Int), needsWithout(Int)
        /// Logged often enough, but too few of those days have the reading.
        case unread
    }
    /// `with`: how often it was logged so far, for when there's no result yet.
    public static func standing(_ r: Result?, with: Int) -> Standing {
        guard let r else { return with < minDays ? .needs(minDays - with) : .unread }
        if r.nWith < minDays { return .needs(minDays - r.nWith) }
        if r.nWithout < minDays { return .needsWithout(minDays - r.nWithout) }
        return r.shown ? .clear(r.delta) : .unclear
    }

    public static func run(_ tests: [Test], changes: [Changes] = []) -> [Result] {
        var out = tests.compactMap(one)
        for c in changes where c.values.count >= 3 {
            let n = Double(c.values.count), m = c.values.reduce(0, +) / n
            let v = c.values.count > 1 ? c.values.map { ($0 - m) * ($0 - m) }.reduce(0, +) / (n - 1) : 0
            // Both errors, with Welch–Satterthwaite's degrees of freedom.
            let a = v / n, b = max(0, c.against), se = (a + b).squareRoot()
            let df = a + b > 0 ? (a + b) * (a + b) / (a * a / (n - 1) + b * b / max(1, c.againstDf)) : n - 1
            let p = se > 0 ? twoSidedP(t: m / se, df: df) : (m == 0 ? 1 : 0)
            out.append(Result(tag: c.tag, outcome: c.outcome, delta: m, nWith: c.values.count, nWithout: c.nWithout ?? c.values.count, matched: c.matched, p: p, q: p, worth: c.worth))
        }
        // Benjamini–Hochberg over everything tested together.
        let m = Double(out.count), order = out.indices.sorted { out[$0].p < out[$1].p }
        var running = 1.0
        for (rank, i) in order.enumerated().reversed() {
            running = min(running, out[i].p * m / Double(rank + 1))
            out[i].q = min(1, running)
        }
        return out
    }

    static func one(_ t: Test) -> Result? {
        var w: [(String, Double)] = [], o: [(String, Double)] = []
        for (d, v) in t.values { if t.with.contains(d) { w.append((d, v)) } else if t.without.contains(d) { o.append((d, v)) } }
        guard !w.isEmpty, !o.isEmpty, w.count + o.count >= 3 else { return nil }
        let all = (w + o).map(\.1), mAll = mean(all)
        let spread = all.count > 1 ? (all.map { ($0 - mAll) * ($0 - mAll) }.reduce(0, +) / Double(all.count - 1)).squareRoot() : 0
        let worth = worthSpreads * spread

        // Like with like: groups with at least one logged morning and two without.
        let gw = Dictionary(grouping: w) { t.group[$0.0] ?? "" }, go = Dictionary(grouping: o) { t.group[$0.0] ?? "" }
        let usable = gw.keys.filter { !t.group.isEmpty && (go[$0]?.count ?? 0) >= 2 }
        let covered = usable.reduce(0) { $0 + gw[$1]!.count }
        if covered >= max(minDays, Int((matchShare * Double(w.count)).rounded(.up))) {
            var delta = 0.0, ss = 0.0, k = 0, used = 0
            for g in usable {
                let a = gw[g]!.map(\.1), b = go[g]!.map(\.1), ma = mean(a), mb = mean(b)
                delta += Double(a.count) * (ma - mb); used += a.count + b.count; k += 2
                ss += a.map { ($0 - ma) * ($0 - ma) }.reduce(0, +) + b.map { ($0 - mb) * ($0 - mb) }.reduce(0, +)
            }
            delta /= Double(covered)
            let df = Double(used - k), s2 = df > 0 ? ss / df : 0
            let v = usable.reduce(0.0) { acc, g in
                let n1 = Double(gw[g]!.count), n2 = Double(go[g]!.count), share = n1 / Double(covered)
                return acc + share * share * s2 * (1 / n1 + 1 / n2)
            }
            let p = v > 0 && df > 0 ? twoSidedP(t: delta / v.squareRoot(), df: df) : 1
            let nw = covered, no = usable.reduce(0) { $0 + go[$1]!.count }
            return Result(tag: t.tag, outcome: t.outcome, delta: delta, nWith: nw, nWithout: no, matched: true, p: p, q: p, worth: worth)
        }
        // Plain: Welch.
        let a = w.map(\.1), b = o.map(\.1), ma = mean(a), mb = mean(b)
        let va = variance(a, ma), vb = variance(b, mb)
        let se2 = va / Double(a.count) + vb / Double(b.count)
        var p = 1.0
        if se2 > 0 {
            let num = se2 * se2
            let den = (a.count > 1 ? pow(va / Double(a.count), 2) / Double(a.count - 1) : 0) + (b.count > 1 ? pow(vb / Double(b.count), 2) / Double(b.count - 1) : 0)
            p = twoSidedP(t: (ma - mb) / se2.squareRoot(), df: den > 0 ? num / den : 1)
        }
        return Result(tag: t.tag, outcome: t.outcome, delta: ma - mb, nWith: a.count, nWithout: b.count, matched: false, p: p, q: p, worth: worth)
    }

    /// The group of the day before a morning: weekend or not, and the strain third.
    public static func groups(previousStrain: [String: Double], weekend: [String: Bool]) -> [String: String] {
        let s = previousStrain.values.sorted()
        guard s.count >= 6 else { return [:] }
        let t1 = s[s.count / 3], t2 = s[2 * s.count / 3]
        var out: [String: String] = [:]
        for (d, v) in previousStrain { out[d] = "\(weekend[d] == true ? "w" : "d")\(v < t1 ? 0 : v < t2 ? 1 : 2)" }
        return out
    }

    static func mean(_ v: [Double]) -> Double { v.reduce(0, +) / Double(max(1, v.count)) }
    static func variance(_ v: [Double], _ m: Double) -> Double { v.count > 1 ? v.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(v.count - 1) : 0 }

    // MARK: Student's t

    /// Two-sided p for t with df degrees of freedom: I(df/(df+t²); df/2, 1/2).
    static func twoSidedP(t: Double, df: Double) -> Double {
        guard t.isFinite, df > 0 else { return t.isFinite ? 1 : 0 }
        return min(1, max(0, incompleteBeta(df / (df + t * t), df / 2, 0.5)))
    }
    /// Regularized incomplete beta, by Lentz's continued fraction (Numerical Recipes 6.4).
    static func incompleteBeta(_ x: Double, _ a: Double, _ b: Double) -> Double {
        if x <= 0 { return 0 }; if x >= 1 { return 1 }
        let lbeta = lgamma(a + b) - lgamma(a) - lgamma(b) + a * log(x) + b * log(1 - x)
        if x < (a + 1) / (a + b + 2) { return exp(lbeta) * fraction(x, a, b) / a }
        return 1 - exp(lbeta) * fraction(1 - x, b, a) / b
    }
    private static func fraction(_ x: Double, _ a: Double, _ b: Double) -> Double {
        let tiny = 1e-30
        var c = 1.0, d = 1 - (a + b) * x / (a + 1)
        if abs(d) < tiny { d = tiny }
        d = 1 / d; var h = d
        for m in 1...200 {
            let m = Double(m), m2 = 2 * m
            var aa = m * (b - m) * x / ((a + m2 - 1) * (a + m2))
            d = 1 + aa * d; if abs(d) < tiny { d = tiny }; c = 1 + aa / c; if abs(c) < tiny { c = tiny }; d = 1 / d; h *= d * c
            aa = -(a + m) * (a + b + m) * x / ((a + m2) * (a + m2 + 1))
            d = 1 + aa * d; if abs(d) < tiny { d = tiny }; c = 1 + aa / c; if abs(c) < tiny { c = tiny }; d = 1 / d
            let del = d * c; h *= del
            if abs(del - 1) < 3e-12 { break }
        }
        return h
    }
}
