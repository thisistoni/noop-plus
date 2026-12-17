# What's open

Everything that's planned, unproven or known to be off. Finished things leave this list and live in the commit history.

## Ideas for next

- The log: what a thing does to the rest of the day (stress, strain), and a reminder for things you log daily
- Steps: the usual curve through the day drawn under today's, as Apple Health does
- "Regular hours" in the sleep score. It isn't measured yet, so it counts half. This changes sleep and recovery a little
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
- The breathing rate only moves in big steps (16.0, then 17.1), so small changes don't show
- UI tests don't start on the development Mac, so pages are checked by screenshot

## Before the first release

- [ ] Everything under "not yet proven" tried at least once
- [ ] Publish the release with the .ipa

## Decided against

- A layout editor for Today. The page stays calm and the same for everyone
- Calories on Today. They're a rough estimate from heart rate, so they stay with each workout
