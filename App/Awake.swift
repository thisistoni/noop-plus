import StrandAnalytics
import WhoopProtocol
import Foundation

/// Stress over one stretch of being awake: from getting up until now, or until falling asleep. Midnight doesn't matter, and naps are left out.
struct Awake {
    let from: Int, to: Int, naps: [(Int, Int)], past: Bool
    var r = DaytimeStress.Result.empty
    /// How it is right now. Nothing if the last reading is too old to say so.
    var now: Double? { past ? nil : r.timeline.last { $0.hasData && $0.startTs + 3600 > to - 3 * 3600 }?.level }
    /// One point for every half hour, also where nothing was measured, so the time axis is true.
    var points: [DaytimeStress.HourPoint] {
        guard let a = r.timeline.first?.startTs, let b = r.timeline.last?.startTs else { return [] }
        let by = Dictionary(r.timeline.map { ($0.startTs, $0) }, uniquingKeysWith: { a, _ in a })
        return stride(from: a, through: b, by: 1800).map { by[$0] ?? .init(hour: 0, startTs: $0, level: nil, meanHR: nil, rmssd: nil) }
    }
    func napping(_ t: Int) -> Bool { naps.contains { $0.0 < t + 2700 && $0.1 > t + 900 } }
}

@MainActor extension DayStore {
    private static var kept: [Int: (key: String, a: Awake)] = [:]

    /// The current stretch, and with `back` 1 the one before it.
    func awake(_ back: Int = 0) async -> Awake? {
        let now = Int(Date().timeIntervalSince1970), nights = days.prefix(4).compactMap(\.night).sorted { $0.start > $1.start }
        let midnight = Int(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970)
        var from: Int, to = now
        // Without a night in the last day, the strap was off. Then it counts from midnight.
        if let n = nights.first, now - n.end < 86_400 { from = n.end } else { from = midnight }
        if back == 1 { to = nights.first.map { from == $0.end ? $0.start : from } ?? from; from = nights.first { $0.end < to && to - $0.end < 86_400 }?.end ?? to - 16 * 3600 }
        guard to > from else { return nil }
        let naps = days.prefix(4).flatMap(\.naps).map { ($0.start, $0.end) }.filter { $0.1 > from && $0.0 < to }
        var a = Awake(from: from, to: to, naps: naps, past: back == 1)
        let repo = model.repo, key = "\(from) \(back == 1 ? to : 0) \(naps.map { "\($0.0)-\($0.1)" }) " + (await repo.hrFingerprintUnion(from: from, to: to))
        if let k = Self.kept[back], k.key == key { a.r = k.a.r; return a }
        let hr = await repo.hrSamples(from: from, to: to, limit: 200_000).filter { s in !naps.contains { $0.0 <= s.ts && s.ts <= $0.1 } }
        if hr.count >= DaytimeStress.minHourHRSamples {
            let gravity = await repo.gravitySamplesUnion(from: from, to: to, limit: 200_000)
            let start = Date(timeIntervalSince1970: Double(from)), tz = TimeZone.current.secondsFromGMT(for: start)
            let mode = await DaytimeStressMode.selected(repo: repo, startOfToday: Calendar.current.startOfDay(for: start), personalBaseline: true)
            a.r = await Task.detached(priority: .utility) { DaytimeStress.analyze(hr: hr, rr: [], gravity: gravity, tzOffsetSeconds: tz, mode: mode, includeTimeline: true, anyHour: true) }.value
        }
        Self.kept[back] = (key, a); return a
    }
}
