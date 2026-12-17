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
