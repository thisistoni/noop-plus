import Foundation
import WhoopStore

// MARK: - Menstrual cycle tracker storage
//
// A logged period start is one value-1 metricSeries point under the dedicated local source
// `noop-cycle`. The source is intentionally separate from strap/import/computed ids so an import or
// re-analysis cannot overwrite sensitive user-entered history. This is the byte-parity twin of Android
// `CycleTrackingStore`: same source id, key, value, local ISO day, ordering, and real-delete semantics.
// No schema change is needed and no data leaves the device.

enum CycleTrackingStore {
    static let sourceId = "noop-cycle"
    static let periodStartKey = "period_start"
    /// Noop+: the last day of a period, logged the same way, so real period days can be drawn.
    static let periodEndKey = "period_end"
    static let loggedValue = 1.0
    static let earliestDay = "0000-01-01"
    static let latestDay = "9999-12-31"
}

extension Repository {

    /// Logged period-start days, oldest first. A value gate makes reads forward-compatible if another
    /// cycle event kind is ever projected into this source.
    func periodStarts(from: String = CycleTrackingStore.earliestDay,
                      to: String = CycleTrackingStore.latestDay) async -> [String] {
        guard let store = await storeHandle() else { return [] }
        let rows = (try? await store.metricSeries(deviceId: CycleTrackingStore.sourceId,
                                                  key: CycleTrackingStore.periodStartKey,
                                                  from: from, to: to)) ?? []
        return rows.filter { $0.value >= CycleTrackingStore.loggedValue }.map(\.day)
    }

    /// Log (or idempotently re-log) one local calendar day as cycle day 1.
    func logPeriodStart(day: String) async {
        guard let store = await storeHandle() else { return }
        _ = try? await store.upsertMetricSeries(
            [MetricPoint(day: day, key: CycleTrackingStore.periodStartKey,
                         value: CycleTrackingStore.loggedValue)],
            deviceId: CycleTrackingStore.sourceId)
        noteCycleTrackingChanged()
    }

    /// Remove one logged start. This is a physical row delete, not a zero/sentinel marker.
    func deletePeriodStart(day: String) async {
        guard let store = await storeHandle() else { return }
        _ = try? await store.deleteMetricSeriesPoint(deviceId: CycleTrackingStore.sourceId,
                                                      day: day,
                                                      key: CycleTrackingStore.periodStartKey)
        noteCycleTrackingChanged()
    }

    /// Noop+: logged last days of a period, oldest first.
    func periodEnds() async -> [String] {
        guard let store = await storeHandle() else { return [] }
        let rows = (try? await store.metricSeries(deviceId: CycleTrackingStore.sourceId, key: CycleTrackingStore.periodEndKey,
                                                  from: CycleTrackingStore.earliestDay, to: CycleTrackingStore.latestDay)) ?? []
        return rows.filter { $0.value >= CycleTrackingStore.loggedValue }.map(\.day)
    }

    /// Noop+: log one local calendar day as the last day of a period.
    func logPeriodEnd(day: String) async {
        guard let store = await storeHandle() else { return }
        _ = try? await store.upsertMetricSeries([MetricPoint(day: day, key: CycleTrackingStore.periodEndKey, value: CycleTrackingStore.loggedValue)],
                                                deviceId: CycleTrackingStore.sourceId)
        noteCycleTrackingChanged()
    }

    /// Noop+: remove one logged end, as a real delete.
    func deletePeriodEnd(day: String) async {
        guard let store = await storeHandle() else { return }
        _ = try? await store.deleteMetricSeriesPoint(deviceId: CycleTrackingStore.sourceId, day: day, key: CycleTrackingStore.periodEndKey)
        noteCycleTrackingChanged()
    }

    /// Delete every logged period start, and every logged end, after an explicit user confirmation.
    func deleteAllPeriodStarts() async {
        guard let store = await storeHandle() else { return }
        _ = try? await store.deleteMetricSeries(deviceId: CycleTrackingStore.sourceId,
                                                 key: CycleTrackingStore.periodStartKey)
        _ = try? await store.deleteMetricSeries(deviceId: CycleTrackingStore.sourceId, key: CycleTrackingStore.periodEndKey)
        noteCycleTrackingChanged()
    }
}
