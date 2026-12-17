# What's open

Everything that's planned, unproven or known to be off. Finished things leave this list and live in the commit history.

## Numbers you can trust

- Sleep stages: deep and REM come out too high, because each night is split by its own percentages. Compare with the person's own normal instead, and call them an estimate. First a few nights with an Apple Watch next to the strap, to know how far off they are
- Check HRV against a chest strap
- A smart alarm hides who wakes up on their own: every night with one counts as ended by the alarm unless you were up before its three hours began, so the sleep need hardly learns. If the strap held no early time that night, it can count
- The guessed values to check with real nights: the pulse awake when nothing better is known, and getting up at 15:00 after a night shift
- Take from the original Noop's open changes: sleep after an evening on the charger, battery after a restart, fewer stops by iOS during a sync

## The look

- README, its pictures and the film still show the look before the rings
- The charge warning "before bed" only comes very late on an MG whose battery use isn't known yet

## Server and AI access

- Behind a Cloudflare tunnel and Traefik together, the server sees only the tunnel, so wrong codes of all people count as one person's. Nobody gets in, but a stranger could block typing a code for ten minutes. "Approve" in the app still works. It needs its own setting for a tunnel, and the README says it too simply

## Ideas for next

- The log: what a thing does to the rest of the day (stress, strain), and a reminder for things you log daily
- Steps: the usual curve through the day drawn under today's, as Apple Health does
- Say which reading is missing when a day has no score
- Period dates from Apple Health
- Opening Ask: the tab bar and its Ask button melt together and become the text field. Build it as a test first and compare it with the simple fade. iOS draws the tab bar itself and doesn't let it turn into something else, so this needs our own glass bar
- Your server: tell another service when a new day is ready (signed webhooks), and separate MCP tools for summaries and raw readings. Seen at [Open Wearables](https://openwearables.io)

## Built, but not yet proven on a real strap and iPhone

New on 17 Dec:

- [ ] Alarm messages wait for the sync, and syncs at night bring data. Settings, hold down Version, "Share the night log": each sync start should end with more than 0 rows
- [ ] A strap that refuses an alarm time: three tries, then the Alarm page says so
- [ ] The scores of all past days worked out again once after the update, with the app open
- [ ] The sleep need that learns, and a debt that clears
- [ ] Holes in the data left out of the night
- [ ] Breathing rate in fine steps, recovery that no longer changes afterwards
- [ ] The rings and Body moving smoothly on a real iPhone
- [ ] The sleep widget, small, medium and on the lock screen
- [ ] What happened when, above the stress and heart rate charts
- [ ] The cycle page with an ended period and expected days
- [ ] Fitness age from the pulse awake, and the strain target from your own days
- [ ] "Ill" and "Night shift" in the log: no strain target, another bedtime
- [ ] Approve or refuse an AI app's sign-in in Noop+
- [ ] Nights of an Apple Watch next to the strap's, whole from the evening on

From before:

- [ ] Alarm: "Buzz in 15 seconds"
- [ ] Alarm: a fixed one with the iPhone locked, and the iPhone ringing three minutes later
- [ ] Alarm: a smart one that wakes early
- [ ] ECG: a new recording with the cleaned-up line
- [ ] Heart rate sharing with another app (Hevy, Strava) and a gym machine
- [ ] Double tap on the strap
- [ ] Buzz at a new heart rate zone, and the breathing guide
- [ ] Recognised workouts: are they found, and is the sport right. The limit is now stricter, as a busy day looked like a workout of ten hours
- [ ] The opening animation on a real iPhone
- [ ] Correct a night, and add one that was missed
- [ ] Share the monthly report as a PDF
- [ ] Cycle tracking with someone's real cycles. The temperature rule is only tested with made-up nights
- [ ] Apple Health: the chosen amount of history, also "nothing from before" a day later
- [ ] A workout tracked in Hevy: does it arrive through Apple Health, once, with strain from the strap
- [ ] Steps from Apple Health on days without the strap
- [ ] Notifications
- [ ] Widgets, lock screen workout and Dynamic Island
- [ ] Claude and ChatGPT connected to your own server over MCP
- [ ] Ask with each AI provider
- [ ] Your phone syncing real data to your server (linked on 17 Dec), and an agent reading it over MCP
- [ ] The log: coffee and the rest logged when it happens, and "What it does" once there are five mornings with it
- [ ] Steps "usually … by now" with real strap data
- [ ] A night awake with the strap on: tomorrow's sleep need goes up (17 Dec)
- [ ] The log on an earlier day

## Known problems

- After iOS restarts the app in the background at night, syncs can come back empty. The smart alarm depends on them
- UI tests don't start on the development Mac, so pages are checked by screenshot

## Before the first release

- [ ] Everything under "not yet proven" tried at least once
- [ ] Publish the release with the .ipa

## Decided against

- A layout editor for Today. The page stays calm and the same for everyone
- Calories on Today. They're a rough estimate from heart rate, so they stay with each workout
