import Foundation

// AppleSleepNights.swift — Noop+: Apple Health sleep samples, as whole nights from one source.
//
// Apple Health sleep used to be summed per calendar day of each sample's end, so a night from 23:00 to
// 07:00 lost its first hour to the day before, and two sources writing the same night (the Watch and a
// sleep app, or the Watch and the iPhone) were added up. Stored that way it can't be compared with the
// strap's night. Here a sample belongs to the night of the day it ends on, counted from 18:00 the evening
// before, the same wake-day key the strap's nights use, and each night takes the one source that recorded
// the most sleep in it. These rows are kept under the Apple Health source only; nothing of the strap's
// nights, scores or normal reads them.
//
// Pure and side-effect-free.
public enum AppleSleepNights {

    public enum Stage: Sendable { case deep, rem, core }

    public struct Sample: Sendable {
        public let start: Int, end: Int
        public let stage: Stage
        public let source: String
        public init(start: Int, end: Int, stage: Stage, source: String) {
            self.start = start; self.end = end; self.stage = stage; self.source = source
        }
    }

    public struct Night: Equatable, Sendable {
        public var asleepMin = 0.0, deepMin = 0.0, remMin = 0.0, coreMin = 0.0
        public var source = ""
    }

    /// Local hour a night starts from: sleep that ends after it counts for the next day.
    public static let eveningHour = 18

    /// Where a read must begin for the night of `day` to be whole: 18:00 the evening before. A read from midnight
    /// misses what was slept before it, and the stored night would be replaced by the shorter one.
    public static func readStart(day: Date, calendar: Calendar = .current) -> Date {
        let evening = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: day)) ?? day
        return calendar.date(bySettingHour: eveningHour, minute: 0, second: 0, of: evening) ?? evening
    }

    /// The nights of `firstDay` and after, from samples read from `readStart(day:)` of that day: each of them is
    /// whole. A sample that ends after 18:00 on the evening before belongs to `firstDay` already, so nothing earlier
    /// is kept, also not a day before the first one someone wants read.
    public static func nights(_ samples: [Sample], dayOf: (Int) -> String, from firstDay: String) -> [String: Night] {
        nights(samples, dayOf: dayOf).filter { $0.key >= firstDay }
    }

    /// Nights keyed `yyyy-MM-dd` by wake day. `dayOf` gives the local day key of a unix time.
    public static func nights(_ samples: [Sample], dayOf: (Int) -> String) -> [String: Night] {
        var bySource: [String: [String: Night]] = [:]
        for s in samples where s.end > s.start {
            let day = dayOf(s.end + (24 - eveningHour) * 3600)
            let mins = Double(s.end - s.start) / 60
            var n = bySource[day, default: [:]][s.source, default: Night()]
            n.source = s.source; n.asleepMin += mins
            switch s.stage {
            case .deep: n.deepMin += mins
            case .rem: n.remMin += mins
            case .core: n.coreMin += mins
            }
            bySource[day, default: [:]][s.source] = n
        }
        return bySource.mapValues { sources in
            sources.values.max { ($0.asleepMin, $1.source) < ($1.asleepMin, $0.source) }!
        }
    }
}
