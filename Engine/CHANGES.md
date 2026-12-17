# Engine

Copied from [ryanbr/noop](https://github.com/ryanbr/noop) 12.1.0, commit `2a1de7609843b095505274ad6fc811757210be80`
(PolyForm Noncommercial 1.0.0, see `LICENSE` and `NOTICE`). Non-commercial use only. Not a medical device.

Left out: all screens, the Mac app, the watch app, widgets, translations, Android.

Changed here:
- `Extracted/`: small helper types copied out of upstream screen files, because the engine uses them.
- `BLEManager`, `Commands`, `FrameRouter`: renaming a WHOOP 5.0/MG (commands 140 and 141). Confirmed on an MG, firmware 50.44.1.0.
- `FrameRouter.commandResponsePayload`: read the length of a 5.0/MG reply where it really is. Upstream got no payload at all.
- `BLEManager.connectCore`: no strap is contacted until the owner has picked one in this app (`noop.strapChosen`).
- `DataBackup`: backups are made from a consistent copy instead of the live database file.
- `AppModel.captureWorkoutSample`: live strain uses the measured resting heart rate, like the saved one.
- `Data/WatchSessionBridge.swift`, `Data/RollingStepsAverage.swift`, `App/TabRoute.swift`: removed, they depended on old screens.
- `BLEManager`: `phoneName` (the name iOS has stored). After a 5.0/MG rename the strap restarts if iOS still has the old name; checked on an MG, iOS takes the new name on reconnect.
- `AppleDemoSeeder`: sleep efficiency as a fraction, like everywhere else (demo data only).
- `WearableImporter`: Oura, Fitbit, Garmin and Mi Band files store sleep efficiency as a fraction, not as a percentage.
- `BLEManager.onEcg`: hands every ECG packet to the app. `LiveState.sharing`: whether the strap confirmed that it shares its heart rate.
- `DaytimeStress.analyze(anyHour:)`: can score hours outside of 06:00 to 22:00, for people who are up later. The default is unchanged.
- `Whoop5EcgProbe.Window.capture` is 90 s instead of 60 s, so there is time to touch the clasp before a recording of 39 s.
- `StrandiOS`: Siri shortcuts, the icon menu, Live Activities and the route export are gone, the app has its own. `AppModel+iOS` only keeps `readyStrap`, which waits for a connection.
- `AppModel`: no widget snapshot, no notification about unusual readings and no smart alarm when the app opens. The app does the first two itself.
- `BatteryNotifier`: shorter texts.
- `BLEManager.storeAlarm`, `LiveState.onAlarmStored`: writes the strap's own alarm slots and reads them back. `buzzStrapOnce` no longer sends RUN_ALARM to a 5.0/MG, which deletes a stored alarm (upstream #2796).
- `AppModel`: the nightly re-arm is not started. With the engine's alarm off it cleared all alarms on the strap at 00:01.
- `SmartWake`: when someone will have slept enough, from the strap's own sleep state.
- `IntelligenceEngine`: sleep the strap found is left out where it overlaps a night someone has corrected or removed, so nothing counts twice.
- `CycleForecast`: the cycle day and the next period, from logged starts and the rise in skin temperature. Used instead of `CyclePhaseEngine`, whose window comes about two weeks late.
- `HealthKitBridge.notBefore`: nothing in Apple Health from before a chosen day is read, also not by the background wake-ups or the one-time 90 days of hourly steps.
- `BLEManager.syncQuiet`, `LiveState.onSyncQuiet`: whether a history sync is running or about to start (the connect kick's 1.5 s, an auto-continue being decided), and a call when that's over. The app's alarm messages wait for it.
- `BLEManager.requestSync`: a sync starts no sooner than 4 s after an alarm message, so the strap's answer isn't caught in the offload. `readAlarm` asks a 5.0/MG what a slot holds without changing it.
- `WhoopProtocol/AlarmSendGate`: what to send to the alarm slots and when; waits for a quiet link, but never within 15 min of the alarm or longer than 5 min.
- `NightLog`: a week of one-line entries for connects, restores, syncs (rows, reason it ended), alarm messages and answers, and background launches. No readings.
- `BLEManager.willRestoreState`: a restored connected strap has its services discovered once, not twice (the handshake went out twice).
- `BLEManager`: a restored 5.0/MG estimates battery against the 5.0/MG rated life, and each connect re-seeds the battery history (upstream #2912).
- `BLEManager`: a scan still running when the app leaves the screen becomes a direct connect to the known strap (upstream #2946, the scan part only).
- `WhoopStore.Reads`: a re-score reads the store with less CPU, same results (upstream #2949).
- `SleepStager.respRateFromRR`: breathing rate from a cubic spline of the beats, each breath peak placed between samples, the median breath per 5-minute window and a 10 % trimmed mean of the windows, pooled over the night's pieces. It used to read only 16.00 or 17.14.
- `SleepStager.dataHoles`, `AnalyticsEngine.analyzeDay`: five minutes or more with no sample at all inside a dense night is cut out of the stages instead of taking the stage before it; efficiency is over the recorded time.
- `ChargeBaselines.before`, `beforeEach`, `IntelligenceEngine`: each day's recovery is scored against the 21 days of nights before it only, never its own night or a later one; no score until four such nights. The app resolves the same normal per day, so its sum always matches the saved score and "Normal has shifted since" is gone.
- `Baselines.chargeHRVLnCfg`, `MetricCfg.winsorK`, `MetricCfg.rejectHardOutliers`: the recovery HRV normal is folded in ln(ms), every night clamped at 2 spreads instead of far-off nights set aside for good, 7-night half-life, 0.07 floor, so a lasting change becomes the new normal within about two weeks.
- `RecoveryScorer.respTermZ`: breathing rate lowers recovery when it is off in either direction, no longer "lower is better".
- `RecoveryScorer.skinTempDevForScore`, `CycleForecast.secondHalf`: in the warm second half of a logged cycle, up to 0.3 °C of extra warmth no longer lowers recovery.
- `IntelligenceEngine.sleepWearRescoreFlagKey` v2: the full-history rescore runs once more, so stored past scores follow these rules.
- `SleepRegularity`: the Sleep Regularity Index from each night's bed and wake times over the last week, used for the sleep score's regular-hours part (app and `IntelligenceEngine`) in place of 1 minus the variation in night length; recovery keeps reading the night on its own.
- `SleepStager.mergePeriods` (upstream #2849): a short run is no longer absorbed into a neighbour across a data gap longer than `maxGapMin`, so a few still minutes before hours on the charger can't drag the night into the gap and get it dropped as off-wrist.
- `AppleSleepNights`, `HealthKitBridge.collectSleep`: Apple Health sleep is stored per whole night (wake day, from 18:00 the evening before) and from the one source with the most sleep that night, instead of split at midnight and summed over sources, so a watch night can be compared with the strap's.
- `SleepBook` (StrandAnalytics): the one sleep need, debt, night's aim and sleep score for every page, the alarm and the engine. Need starts at 8 h (9 h under 18), learns from nights woken without an alarm and not after a short night, moves 15 min a week at most, stays within −60/+90 min of the start (−90 after 20 such nights without signs of missing sleep), and can't fall below where HRV shows short nights cost. Debt halves in three nights and clears below 10 min.
- `SleepNeed` and its tests are gone; `SleepBook` replaces it. `SleepDebt` is no longer used by the app.
- `NightNote` (StrandAnalytics): one plain line on what stood out in a night (late, short, broken, heart rate slow to settle, logged that evening), from facts only.
- `IntelligenceEngine`, `Repository.dailyColumn`: the stored sleep score uses the need and regular hours the app saved for that night (`SleepBook.Saved`), and notes what it used, so the app can rescore days whose need changed. Formula version `formula3`.
- `AppleDemoSeeder`: demo days get their sleep score and recovery from the real formulas, so the recovery breakdown adds up.
- `StrandAnalytics/Usual`: the usual range of a set of readings, a value against earlier ones, marks that crowd together, and time low, medium and high against usual days.
- `StrandAnalytics/CycleDays`: past cycles with their period days, from logged starts and (new) logged ends; the stage of the cycle; whether it is regular.
- `CycleTrackingStore`: the last day of a period can be logged and removed (`period_end`); forgetting all starts forgets the ends too.
- `AppleDemoSeeder`: two short wakings inside each night (demo data only).
- `WhoopStore/DailyMerge` (from `Repository.mergeDaily`): on a day with a hand-edited sleep, the computed sleep fields only win when the computed row has sleep. Before, adding a nap blanked an imported night (sleep ring empty, night filed under the day before).
- `SleepMerge.merge(keepEdited:)`: when the import wins a day, hand-added sleep that doesn't overlap it is kept beside it. `Repository.mergeSleep` uses it.
- `StrandAnalytics/Spells`: "ill" and "night shift" spells (start, optional end), the days they cover, `dropIll` to keep ill days out of normals, and the usual wake time during a night shift.
- `Repository.refresh`, `IntelligenceEngine.analyzeRecent`: recovery normals (`ChargeBaselines`) leave ill days out; those days are still scored.
- `StrandAnalytics/AwakeResting`: resting heart rate while awake, from quiet waking five-minute stretches (10th percentile), with a fallback from the asleep value.
- `StrandAnalytics/StrainTarget`: the day's strain range from the person's own last 28 days and recovery, blended with the shared bands in the first three weeks, with a brake when the load climbs fast.
- `StrandAnalytics/LogEffects`: log effects against matched days (weekday or weekend, strain the day before), Welch test otherwise, Benjamini-Hochberg across all tests, shown only when clear and big enough.
- `SleepBook.debt`: capped at one night's need (`ceiling(need:)`), after Van Dongen 2003.
- `AppleDemoSeeder`: efficiency is asleep / (asleep + awake), and the time in bed includes the awake minutes (demo data only).
- `AlarmSendGate.Tries`: at most 3 writes per alarm slot and link for the same wanted time, so a strap that answers a write with another time isn't written to all night; another time or a new link starts again. `AlarmSendGate.syncWait`, `BLEManager.requestSync`: a sync waits for alarm messages to settle 30 s in all at most.
- `IntelligenceEngine` history repair: when it completes it also marks the app's one-time sleep-need pass done (`SleepBook.Saved.rescoredKey`), since it noted what it used for every night; `historyRepairPending`.
- `AppleSleepNights.readStart`, `nights(_:dayOf:from:)`, `HealthKitBridge.collectSleep`: Apple Health sleep is read from 18:00 the evening before the first day, so the first night of a read is whole and no longer replaces the stored one with a shorter one; no night before the first day is kept.
- `SleepBook.Saved.load`, `loadUsed`: decoded again only when the stored bytes changed. `SleepBook.Mornings`: which mornings the alarm could have woken someone, read once for the whole history.
- `StrandAnalytics/StepsThroughDay`: a day's running step count at every quarter hour of the local clock from midnight (the `StepsCounter` kernel, so it ends on the day's total; hours off the strap stay flat; daylight saving days have 97 points too), and the usual day as the middle of earlier days' curves at each quarter hour, from seven days with steps. `WhoopStore.stepSampleTallies`: count, first and last time of the step samples in each window, so the app keeps finished days' curves until a sync adds to them.
- `SleepBook.Mornings.note`: the first moment the alarm could wake someone each morning is the latest time, or an earlier time the strap held (or was sent) when it came, instead of the start of the smart alarm's three hours. Mornings kept the old way stay as they were.
- `BatteryEstimator.usableHours`, `short`, `eveningWarning`: will the strap last until the end of the coming night with a 3-hour reserve, by the measured use or, before that, the model's rated life; never at 50% or more, never while charging. `AppModel` no longer runs the bedtime night-guard (`BatteryNotifier.onBedtimeRunway`): the app's evening warning replaces it, also before a bedtime is learned.
- `StrandAnalytics/NoScore`: why a day has no recovery, sleep or strain score (syncing, on the charger, battery ran out, strap off, awake, short night, holes, no HRV, still learning), only as far as the readings show it.
- `StrandAnalytics/LogStress`: stress in the four hours after something was logged (half hours awake with a level, at least four), against the same clock hours on days without it in the same group (`LogEffects.groups`), as one change per day; kept levels as 48 characters a day. `LogEffects.Changes` can carry how many days it was measured against and whether it was matched.
- `StrandAnalytics/LogReminder`: what was logged on at least 5 of the last 7 full days and not yet today, the evening time an hour before bed (18:00 to 23:30, 21:00 when unknown), the usual time of a thing, and the title.
- `StrandAnalytics/PeriodImport`: menstrual flow days to periods (a gap of more than two days or a marked cycle start begins a new one, a lone light day or light days before a marked start are spotting), merged with entered dates: none within five days of one that's there, and every date looked at is remembered so a removed one doesn't come back.
