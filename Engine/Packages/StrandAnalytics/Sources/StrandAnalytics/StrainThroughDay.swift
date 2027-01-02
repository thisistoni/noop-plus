import Foundation
import WhoopProtocol

// StrainThroughDay.swift: how a day's strain came together.
//
// The same readings, zones and durations as `StrainScorer.strain` (Edwards), cut at every quarter hour of the local clock
// and split into the time inside and outside workouts. Two parts of a day can't be added up as strain, since each extra
// point takes more work than the last, so the split is in minutes, and only the whole is a score.

public enum StrainThroughDay {
    public struct Result: Equatable, Sendable {
        /// The strain reached by each quarter hour from midnight on. `line[0]` is 0. It never falls.
        public var line: [Double]
        /// Minutes below zone 1, then in zones 1 to 5: inside workouts, and the rest of the day.
        public var workouts: [Double], rest: [Double]
        public var total: Double
        /// Minutes that count towards strain, from zone 1 up.
        public static func effort(_ zones: [Double]) -> Double { zones.dropFirst().reduce(0, +) }
    }

    /// `marks` are the day's 97 quarter hours (`StepsThroughDay.marks`), `workouts` from start to end in seconds.
    /// Nil without readings, or with a highest heart rate that isn't above the resting one.
    public static func make(_ hr: [HRSample], marks: [Int], until: Int? = nil, workouts: [Range<Int>], restingHR: Double, maxHR: Double) -> Result? {
        guard let first = marks.first, let last = marks.last, maxHR > restingHR else { return nil }
        let stop = min(last - 1, until ?? Int.max), day = hr.filter { $0.ts >= first && $0.ts <= stop }
        guard day.count > 1 else { return nil }
        let minutes = StrainScorer.sampleDurationsMinutes(day), reserve = maxHR - restingHR
        let reached = stop >= last - 1 ? marks.count : marks.filter { $0 <= stop }.count
        var line = [Double](repeating: 0, count: max(1, reached)), k = 1, points = 0.0
        var inside = [Double](repeating: 0, count: 6), rest = inside
        for (i, s) in day.enumerated() {
            while k < reached, marks[k] <= s.ts { line[k] = StrainScorer.trimpToStrain(points); k += 1 }
            let z = StrainScorer.zoneWeight(Double(s.bpm), restingHR: restingHR, hrReserve: reserve)
            points += Double(z) * minutes[i]
            if workouts.contains(where: { $0.contains(s.ts) }) { inside[z] += minutes[i] } else { rest[z] += minutes[i] }
        }
        let total = StrainScorer.trimpToStrain(points)
        while k < reached { line[k] = total; k += 1 }
        return Result(line: line, workouts: inside, rest: rest, total: total)
    }

    /// How many minutes in zone `zone` (1 to 5) take the strain from `now` to `goal`.
    public static func minutes(from now: Double, to goal: Double, zone: Int) -> Double {
        guard goal > now, zone > 0 else { return 0 }
        let points = { (s: Double) in exp(max(0, s) / StrainScorer.maxStrain * log(StrainScorer.strainDenominator)) }
        return (points(goal) - points(now)) / Double(zone)
    }

    /// What's left to a target as one piece of training: in zone 2 when that takes an hour at most, else in zone 3,
    /// in steps of five minutes. Nil when nothing is left or it would take more than an hour and a half.
    public static func session(from now: Double, to goal: Double) -> (zone: Int, minutes: Int)? {
        for (zone, most) in [(2, 60.0), (3, 90.0)] {
            let m = minutes(from: now, to: goal, zone: zone)
            if m <= 0 { return nil }
            if m <= most { return (zone, max(5, Int((m / 5).rounded()) * 5)) }
        }
        return nil
    }
}
