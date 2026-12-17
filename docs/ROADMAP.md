# What's open

Everything that's planned, unproven or known to be off. Finished things leave this list and live in the commit history.

## Numbers you can trust

Found on 17 Dec by reading every formula and running the engine on real nights. In this order.

- Alarm and sync: the alarm is sent to the strap again right when the history sync starts. Probably the reason for empty syncs at night. Send it after the sync, then compare a night's log
- A hole in the data counts as sleep, in whatever stage came before it. It should stay a hole, and the night should say so
- One sleep need everywhere. Now the page, the bedtime and the debt each measure against their own, and the score on screen isn't the one that's stored
- A sleep need that learns: from nights without an alarm and how your body answers, between 7:00 and 9:30 h, moving slowly. Someone who sleeps 7 h and is fine is told 9:13 h for ever, because the debt can't clear
- Recovery: past days are scored again with later nights in their normal. Freeze them. Let a lasting change in HRV become the new normal, and count breathing and skin temperature as unusual in both directions, without the warm half of a cycle
- Breathing rate: it only takes values like 16.0 and 17.1, because breaths are measured in quarter seconds. Finding the peak between two samples makes it smooth
- Sleep stages: deep and REM come out too high, because each night is split by its own percentages. Compare with the person's own normal instead, and call them an estimate
- "Regular hours" in the sleep score, from real bed and wake times
- Fitness age uses the lowest heart rate in sleep, so it comes out too young
- Strain target from what you're used to, not the same band for everyone
- The log: fewer false effects (many things are tested at once), and entries that matter. "Ill" pauses the training advice, "night shift" moves the expected sleep
- Say why a night was good or bad in one line, and whether a reading is good for you
- Check against a second device: a week or two of nights with an Apple Watch, and a chest strap for HRV
- Take from the original Noop's open changes: sleep after an evening on the charger, battery after a restart, fewer stops by iOS during a sync

## The next look

- Today's three scores as circles (three versions to choose from)
- Body: a colour and a form for each reading, the usual range in words, one sign for "outside your usual"
- What happened when: sleep, workouts and logged things as icons over the stress chart, and against a usual weekday
- A sleep widget in the look of the Sleep page, small, medium and lock screen
- Cycle: the phase by name, expected days as hollow dots, past cycles as rows of dots, the end of a period
- Own icons for sports, also in the workout rows. Names of readings stay in words
- Sleep: the usual range on each stage, usual bed and wake times on the week, times you woke up
- Workouts against your usual for that sport, and the heart rate range on each zone
- Four dots that fill while recovery learns, and a strap battery that turns red with "charge before bed"
- First pages: the texts overlap for a moment when a page changes, no help when no strap is found, and "Oura, Fitbit or Garmin" looks like a button
- Stress: "A calm day" over a medium right now. The headline and the numbers must agree

## Server and AI access

- Notes and logs for the tools, so "what does coffee do to my sleep" can be answered
- Heart rate during a workout, minute by minute
- A tool that compares two periods, and one for the effect of a habit on any reading
- Time zone and age of the data in every answer
- Wrong codes: a stranger can lock the owner out, and the address it counts by can be made up
- Sign-in: the newer way for apps to introduce themselves, Cursor's address, and "Approve" in the app instead of a code to type
- Tell connected apps apart, and replace the old entry when one connects again

## Ideas for next

- The log: what a thing does to the rest of the day (stress, strain), and a reminder for things you log daily
- Steps: the usual curve through the day drawn under today's, as Apple Health does
- Say which reading is missing when a day has no score
- Period dates from Apple Health
- Opening Ask: the tab bar and its Ask button melt together and become the text field. Build it as a test first and compare it with the simple fade. iOS draws the tab bar itself and doesn't let it turn into something else, so this needs our own glass bar
- Your server: tell another service when a new day is ready (signed webhooks), and separate MCP tools for summaries and raw readings. Seen at [Open Wearables](https://openwearables.io)

## Built, but not yet proven on a real strap and iPhone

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
