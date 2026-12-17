import Foundation
import WhoopStore

// ChargeBaselines.swift — which nights the Charge baselines are folded from (#2525).
//
// Charge scores a night against personal baselines for HRV, resting HR, respiration and skin
// temperature. Before #2525 those baselines were folded from the WHOLE imported vendor history plus only
// the nights of the current scan window (21 by default). The wearer's own older nights dropped out on
// every pass while the import never did, so an import kept roughly a third of the weight for good, pinned
// to the wearer's state at the end of their subscription however old that was.
//
// The rule here is a correction of which nights count, not a new scoring method:
//   - Only nights inside a fixed calendar window (`windowDays`, counted back from the anchor day) count.
//     The window is the scan window's own 21 days, so a wearer with no import folds exactly the nights the
//     21-day pass always folded; what changes is that an imported night ages out like an own one, and
//     that a full-history repair pass folds the same 21 days instead of the whole history.
//   - The wearer's own (NOOP-computed) nights are the baseline. Imported vendor nights only SEED it: they
//     take part while the own nights alone would not yet make a trusted baseline (`handoffNights`, the
//     model's own `minNightsTrust`), and drop out entirely once they would. The two sources are different
//     algorithms, so they are never mixed past the cold start.
//   - The rule keeps no state. Every call decides from the nights it is given.
//
// Pure and database-free; the engine feeds it this pass's fresh values, the dashboard the stored rows.
// Byte-identical twin of the Kotlin `ChargeBaselines`.
public enum ChargeBaselines {

    /// Calendar days of nightly history a Charge baseline reads, counted back from the anchor day and
    /// including it. Deliberately the default scan window (`analyzeRecent(maxDays: 21)`), so the own nights
    /// a baseline reads are the ones the pass has just scored, and nothing changes for a wearer with no
    /// import.
    public static let windowDays: Int = 21

    /// One metric's nightly history for a Charge baseline, oldest first, ready for
    /// `Baselines.foldHistory(_:dayKeys:cfg:baselineEpoch:)`, plus the counts the diagnostic line reports.
    public struct History: Equatable, Sendable {
        /// `yyyy-MM-dd` keys, ascending, parallel to `values`.
        public let dayKeys: [String]
        /// The nightly values; nil is a night that exists but carried no value (skip-and-hold).
        public let values: [Double?]
        /// True while imported vendor nights still take part (the own nights are not yet trusted on
        /// their own and the window holds at least one imported night).
        public let seededByImport: Bool
        /// Valid own nights on or after the epoch inside the window: the count the handoff is decided on.
        public let ownValidNights: Int
        /// Imported nights this history carries (0 once the own nights have taken over).
        public let importedNights: Int

        public init(dayKeys: [String], values: [Double?], seededByImport: Bool,
                    ownValidNights: Int, importedNights: Int) {
            self.dayKeys = dayKeys
            self.values = values
            self.seededByImport = seededByImport
            self.ownValidNights = ownValidNights
            self.importedNights = importedNights
        }
    }

    /// Build one metric's Charge history from the imported and own nights (#2525).
    ///
    /// - Parameters:
    ///   - imported: imported vendor nights as `(day, value)`; a nil value is a night the import covers
    ///     without that metric. A repeated day keeps its last value.
    ///   - own: NOOP-computed nights, same shape. A repeated day keeps its last value.
    ///   - anchorDay: the `yyyy-MM-dd` day the window ends on (the scoring pass's local today).
    ///   - cfg: the metric's baseline configuration, used to count the valid own nights exactly as the
    ///     fold will.
    ///   - baselineEpoch: the epoch (seconds) the caller's fold will drop earlier nights by: the manual
    ///     recalibration epoch, or a later device-era cut. Own nights before it do not count toward the
    ///     handoff, because the fold will not use them.
    ///   - windowDays: see `windowDays`.
    ///   - handoffNights: valid own nights at which the imported nights stop taking part.
    ///
    /// Days are filtered with pure civil-day arithmetic (no time zone), keeping only days on or before the
    /// anchor and fewer than `windowDays` days before it. An unparseable key is dropped; an unparseable
    /// anchor yields an empty history, so a caller can only ever under-state a baseline, never read one
    /// from nights it cannot place. While seeding, an imported value wins a day both sources cover; an own
    /// night fills a day the import does not cover or covers without a value (the precedence of the
    /// dashboard's `mergeDaily` and of the engine merge before #2525, so a blank imported row can never
    /// shadow a night the strap measured). Kotlin twin: `ChargeBaselines.history`.
    public static func history(imported: [(day: String, value: Double?)],
                               own: [(day: String, value: Double?)],
                               anchorDay: String,
                               cfg: MetricCfg,
                               baselineEpoch: Double,
                               windowDays: Int = ChargeBaselines.windowDays,
                               handoffNights: Int = Baselines.minNightsTrust) -> History {
        let empty = History(dayKeys: [], values: [], seededByImport: false, ownValidNights: 0, importedNights: 0)
        guard windowDays > 0, let anchor = Baselines.isoEpochDay(anchorDay) else { return empty }
        let inWindow: (String) -> Bool = { day in
            guard let d = Baselines.isoEpochDay(day) else { return false }
            return d <= anchor && anchor - d < windowDays
        }

        var ownByDay: [String: Double?] = [:]
        for night in own where inWindow(night.day) { ownByDay[night.day] = night.value }
        let ownKeys = ownByDay.keys.sorted()
        let ownValues = ownKeys.map { ownByDay[$0]! }
        let ownValid = Baselines.foldHistory(ownValues, dayKeys: ownKeys, cfg: cfg,
                                             baselineEpoch: baselineEpoch).nValid

        var importedByDay: [String: Double?] = [:]
        for night in imported where inWindow(night.day) { importedByDay[night.day] = night.value }

        // Handed off, or nothing to seed with: the own nights are the whole history.
        if ownValid >= handoffNights || importedByDay.isEmpty {
            return History(dayKeys: ownKeys, values: ownValues, seededByImport: false,
                           ownValidNights: ownValid, importedNights: 0)
        }

        // Seeding: every imported night in the window, then the own nights on the days it leaves open. The
        // map's values are Optional, so `merged[day]` is `.some(nil)` for an imported night without a value:
        // that slot is open too, and the own night fills it. An own night without a value still registers
        // the day (a missing night), exactly as it would with no import.
        var merged = importedByDay
        for (day, value) in ownByDay {
            if let existing = merged[day], existing != nil { continue }   // an imported value wins
            merged[day] = value
        }
        let keys = merged.keys.sorted()
        return History(dayKeys: keys, values: keys.map { merged[$0]! }, seededByImport: true,
                       ownValidNights: ownValid, importedNights: importedByDay.count)
    }

    /// The Charge baselines the dashboard reads, resolved from the stored daily rows with the same rule the
    /// engine's pass-2 fold applies (#2525), so the "What shaped it" rows, the calibration count and the
    /// confidence tier describe the baseline the Charge headline was scored against.
    public struct Resolved: Equatable, Sendable {
        public let hrvHistory: History
        public let restingHRHistory: History
        public let respHistory: History
        public let hrv: BaselineState
        public let restingHR: BaselineState
        public let resp: BaselineState
        /// Noop+: the HRV normal recovery is scored against, in ln(ms) (`Baselines.chargeHRVLnCfg`), folded
        /// from the same nights as `hrv`. `hrv` stays in ms for the counts and the readings in ms.
        public let hrvLn: BaselineState
        /// Noop+: the skin temperature normal (absolute °C, own nights only; imports carry no absolute).
        public let skinTemp: BaselineState

        public init(hrvHistory: History, restingHRHistory: History, respHistory: History,
                    hrv: BaselineState, restingHR: BaselineState, resp: BaselineState,
                    hrvLn: BaselineState? = nil, skinTemp: BaselineState? = nil) {
            self.hrvHistory = hrvHistory
            self.restingHRHistory = restingHRHistory
            self.respHistory = respHistory
            self.hrv = hrv
            self.restingHR = restingHR
            self.resp = resp
            self.hrvLn = hrvLn ?? Baselines.foldHistory([], cfg: Baselines.chargeHRVLnCfg)
            self.skinTemp = skinTemp ?? Baselines.foldHistory([], cfg: Baselines.metricCfg["skin_temp"]!)
        }
    }

    /// Noop+: ln of a nightly HRV in ms, nil for no reading. The recovery HRV normal is folded on these.
    public static func lnHRV(_ ms: Double?) -> Double? {
        guard let v = ms, v > 0, v.isFinite else { return nil }
        return log(v)
    }

    /// Noop+: the `yyyy-MM-dd` key `days` calendar days before `day` (pure civil arithmetic, no time zone).
    public static func dayKey(_ day: String, minus days: Int) -> String? {
        guard let d = Baselines.isoEpochDay(day) else { return nil }
        // Howard Hinnant's civil_from_days, the inverse of `Baselines.isoEpochDay`.
        let z = d - days + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let dd = doy - (153 * mp + 2) / 5 + 1
        let mm = mp < 10 ? mp + 3 : mp - 9
        let yy = yoe + era * 400 + (mm <= 2 ? 1 : 0)
        return String(format: "%04d-%02d-%02d", yy, mm, dd)
    }

    /// Noop+: the normal a day's recovery is scored against. Only the nights BEFORE `day` count (the
    /// `windowDays` days up to and including the day before), never the night of the day itself or any
    /// later one, so a past score stays put unless the past itself changes. Before, every rescored day was
    /// measured against the normal of the newest day, its own night and the nights after it included, so
    /// yesterday's score moved with tonight's night. Same nights rule as `resolve` otherwise.
    ///
    /// `own` rows are the wearer's own (computed) nights; their `skinTempC` feeds the skin normal.
    /// `respEpoch` defaults to `recoveryEpoch`; the engine passes its later device-era cut.
    public static func before(day: String, imported: [DailyMetric], own: [DailyMetric],
                              hrvEpoch: Double, recoveryEpoch: Double,
                              respEpoch: Double? = nil) -> Resolved? {
        guard let anchor = dayKey(day, minus: 1) else { return nil }
        return resolve(imported: imported, own: own, anchorDay: anchor, hrvEpoch: hrvEpoch,
                       recoveryEpoch: recoveryEpoch, respEpoch: respEpoch)
    }

    /// Resolve HRV, resting-HR and respiration baselines from stored rows: `imported` are the imported
    /// vendor rows, `own` the NOOP-computed ("-noop") rows. HRV folds on `hrvEpoch`, resting HR and
    /// respiration on `recoveryEpoch`, exactly as the engine does. The engine additionally cuts respiration
    /// at a device-era boundary (#459), which needs a per-night source the stored rows do not carry; the
    /// two agree for every single-brand history. Kotlin twin: `ChargeBaselines.resolve`.
    public static func resolve(imported: [DailyMetric], own: [DailyMetric], anchorDay: String,
                               hrvEpoch: Double, recoveryEpoch: Double, respEpoch: Double? = nil) -> Resolved {
        let hrvCfg = Baselines.hrvCfg, rhrCfg = Baselines.restingHRCfg, respCfg = Baselines.respCfg
        let lnCfg = Baselines.chargeHRVLnCfg, skinCfg = Baselines.metricCfg["skin_temp"]!
        let respEpoch = respEpoch ?? recoveryEpoch
        let hrvHistory = history(imported: imported.map { (day: $0.day, value: $0.avgHrv) },
                                 own: own.map { (day: $0.day, value: $0.avgHrv) },
                                 anchorDay: anchorDay, cfg: hrvCfg, baselineEpoch: hrvEpoch)
        let lnHistory = history(imported: imported.map { (day: $0.day, value: lnHRV($0.avgHrv)) },
                                own: own.map { (day: $0.day, value: lnHRV($0.avgHrv)) },
                                anchorDay: anchorDay, cfg: lnCfg, baselineEpoch: hrvEpoch)
        let skinHistory = history(imported: [], own: own.map { (day: $0.day, value: $0.skinTempC) },
                                  anchorDay: anchorDay, cfg: skinCfg, baselineEpoch: recoveryEpoch)
        let rhrHistory = history(imported: imported.map { (day: $0.day, value: $0.restingHr.map(Double.init)) },
                                 own: own.map { (day: $0.day, value: $0.restingHr.map(Double.init)) },
                                 anchorDay: anchorDay, cfg: rhrCfg, baselineEpoch: recoveryEpoch)
        let respHistory = history(imported: imported.map { (day: $0.day, value: $0.respRateBpm) },
                                  own: own.map { (day: $0.day, value: $0.respRateBpm) },
                                  anchorDay: anchorDay, cfg: respCfg, baselineEpoch: respEpoch)
        return Resolved(
            hrvHistory: hrvHistory, restingHRHistory: rhrHistory, respHistory: respHistory,
            hrv: Baselines.foldHistory(hrvHistory.values, dayKeys: hrvHistory.dayKeys, cfg: hrvCfg,
                                       baselineEpoch: hrvEpoch),
            restingHR: Baselines.foldHistory(rhrHistory.values, dayKeys: rhrHistory.dayKeys, cfg: rhrCfg,
                                             baselineEpoch: recoveryEpoch),
            resp: Baselines.foldHistory(respHistory.values, dayKeys: respHistory.dayKeys, cfg: respCfg,
                                        baselineEpoch: respEpoch),
            hrvLn: Baselines.foldHistory(lnHistory.values, dayKeys: lnHistory.dayKeys, cfg: lnCfg,
                                         baselineEpoch: hrvEpoch),
            skinTemp: Baselines.foldHistory(skinHistory.values, dayKeys: skinHistory.dayKeys, cfg: skinCfg,
                                            baselineEpoch: recoveryEpoch))
    }

    /// Noop+: `before(day:...)` for many days at once, each from its own window. The rows are bucketed by
    /// day once, so a full-history pass costs `windowDays` lookups per day rather than a scan of every row.
    public static func beforeEach(days: [String], imported: [DailyMetric], own: [DailyMetric],
                                  hrvEpoch: Double, recoveryEpoch: Double, respEpoch: Double? = nil,
                                  windowDays: Int = ChargeBaselines.windowDays) -> [String: Resolved] {
        let importedByDay = Dictionary(imported.map { ($0.day, $0) }, uniquingKeysWith: { _, last in last })
        let ownByDay = Dictionary(own.map { ($0.day, $0) }, uniquingKeysWith: { _, last in last })
        var out: [String: Resolved] = [:]
        for day in Set(days) where windowDays > 0 {
            let keys = (1...windowDays).compactMap { dayKey(day, minus: $0) }
            out[day] = before(day: day, imported: keys.compactMap { importedByDay[$0] },
                              own: keys.compactMap { ownByDay[$0] }, hrvEpoch: hrvEpoch,
                              recoveryEpoch: recoveryEpoch, respEpoch: respEpoch)
        }
        return out
    }

    /// The Recovery test-mode line naming what each Charge baseline was folded from this pass. Per metric,
    /// `own/N` means the own nights alone, N of them valid; `seed/N+M` means N valid own nights still seeded
    /// by M imported nights. It reports only the composition the engine decided, not why the wearer's values
    /// moved. Kotlin twin: `ChargeBaselines.logLine`, byte-identical.
    public static func logLine(anchorDay: String, hrv: History, restingHR: History, resp: History,
                               skin: History, windowDays: Int = ChargeBaselines.windowDays) -> String {
        let part: (History) -> String = { h in
            h.seededByImport ? "seed/\(h.ownValidNights)+\(h.importedNights)" : "own/\(h.ownValidNights)"
        }
        return "charge baseline anchor=\(anchorDay) window=\(windowDays)d hrv=\(part(hrv)) " +
            "rhr=\(part(restingHR)) resp=\(part(resp)) skin=\(part(skin))"
    }
}
