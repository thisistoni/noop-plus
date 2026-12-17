import Foundation

/// Imported and computed daily rows, one per day. Moved here from the app's `Repository.mergeDaily` (Noop+), so it
/// can be tested with the package.
public enum DailyMerge {
    /// Imported daily values win field-by-field; computed rows fill only nil imported fields.
    ///
    /// H5 (#509): on a day in `userEditedDays` (someone changed sleep by hand) the COMPUTED row's sleep fields win
    /// over the import, so a re-imported night can't mask a correction. Noop+: only when the computed row has a
    /// night of its own (more than 0 minutes). A nap added by hand beside an imported night gave a computed row
    /// with 0 minutes, and that blanked the imported night: no sleep on Today, the night gone from its day.
    public static func merge(imported: [DailyMetric], computed: [DailyMetric],
                             userEditedDays: Set<String> = []) -> [DailyMetric] {
        var byDay: [String: DailyMetric] = [:]
        for d in computed { byDay[d.day] = d }
        for d in imported {
            if let existing = byDay[d.day] {
                let merged = d.fillingNilFields(from: existing)
                byDay[d.day] = userEditedDays.contains(d.day) && (existing.totalSleepMin ?? 0) > 0
                    ? merged.takingSleepFields(from: existing)
                    : merged
            } else {
                byDay[d.day] = d
            }
        }
        return byDay.values.sorted { $0.day < $1.day }
    }
}

extension DailyMetric {
    /// A copy of self where every nil field is backfilled from `fallback`. Used by the field-by-field
    /// daily merge so an imported export keeps its own values while a computed row fills the gaps it
    /// doesn't carry (e.g. on-device Charge / skin-temp deviation / activity totals).
    public func fillingNilFields(from fallback: DailyMetric) -> DailyMetric {
        DailyMetric(
            day: day,
            totalSleepMin: totalSleepMin ?? fallback.totalSleepMin,
            efficiency: efficiency ?? fallback.efficiency,
            deepMin: deepMin ?? fallback.deepMin,
            remMin: remMin ?? fallback.remMin,
            lightMin: lightMin ?? fallback.lightMin,
            disturbances: disturbances ?? fallback.disturbances,
            restingHr: restingHr ?? fallback.restingHr,
            avgHrv: avgHrv ?? fallback.avgHrv,
            recovery: recovery ?? fallback.recovery,
            strain: strain ?? fallback.strain,
            exerciseCount: exerciseCount ?? fallback.exerciseCount,
            spo2Pct: spo2Pct ?? fallback.spo2Pct,
            skinTempDevC: skinTempDevC ?? fallback.skinTempDevC,
            respRateBpm: respRateBpm ?? fallback.respRateBpm,
            steps: steps ?? fallback.steps,
            activeKcalEst: activeKcalEst ?? fallback.activeKcalEst,
            // Raw SpO2 is on-device only (imports never carry it), so the imported row's nil is
            // backfilled from the computed fallback — otherwise the nightly means would be lost. (#93)
            spo2Red: spo2Red ?? fallback.spo2Red,
            spo2Ir: spo2Ir ?? fallback.spo2Ir,
            avgSdnn: avgSdnn ?? fallback.avgSdnn,
            // On-device only (imports never carry it), so an imported row's nil is backfilled from the
            // computed fallback — otherwise the night's absolute would be lost. (#1636)
            skinTempC: skinTempC ?? fallback.skinTempC,
            // Same shape, same reason (#1801): only a scoring pass knows how the night was staged, so an
            // imported row's nil takes the computed answer rather than erasing it.
            sleepHrOnly: sleepHrOnly ?? fallback.sleepHrOnly
        )
    }

    /// A copy of self where the SLEEP fields are overridden by `source` , used by the H5 edit-merge so a
    /// hand-edited night's computed sleep figures win over the import for that day (#509). Only the sleep
    /// columns move; every other field (recovery/strain/HRV/RHR/activity/in-sleep vitals) is left as-is, so
    /// the import still wins for non-sleep metrics on the edited day.
    public func takingSleepFields(from source: DailyMetric) -> DailyMetric {
        DailyMetric(
            day: day,
            totalSleepMin: source.totalSleepMin,
            efficiency: source.efficiency,
            deepMin: source.deepMin,
            remMin: source.remMin,
            lightMin: source.lightMin,
            disturbances: source.disturbances,
            restingHr: restingHr,
            avgHrv: avgHrv,
            recovery: recovery,
            strain: strain,
            exerciseCount: exerciseCount,
            spo2Pct: spo2Pct,
            skinTempDevC: skinTempDevC,
            respRateBpm: respRateBpm,
            steps: steps,
            activeKcalEst: activeKcalEst,
            spo2Red: spo2Red,   // non-sleep field: preserved as-is (#93)
            spo2Ir: spo2Ir,
            avgSdnn: avgSdnn,   // non-sleep (HRV) field: preserved as-is
            skinTempC: skinTempC, // non-sleep (thermal) field: preserved as-is (#1636)
            // MOVES with the sleep columns, unlike the others here: it describes how the very stage
            // figures being taken were derived, so leaving `self`'s behind would caption the source's
            // hypnogram with the import's staging — and an import's is always nil. (#1801)
            sleepHrOnly: source.sleepHrOnly
        )
    }
}
