# What's open

Everything that's planned, unproven or known to be off. Finished things leave this list and live in the commit history.

## Numbers you can trust

- Sleep stages: deep and REM come out too high, because each night is split by its own percentages. Compare with the person's own normal instead, and call them an estimate. First a few nights with an Apple Watch next to the strap, to know how far off they are
- Check HRV against a chest strap
- The guessed values to check with real nights: the pulse awake when nothing better is known, and getting up at 15:00 after a night shift

- Stress: low, medium and high are now 7.5 and 15 beats a minute over the person's own calm, awake heart rate. The 15 comes from a comparison with another tracker, the 7.5 is a choice. Check a few real days against how they felt. In the first four days, before a normal is known, a calm day still reads medium
- A nap added by hand on a day whose night came from an import makes the day use the strap's own reading of that night instead, so the Sleep page can show times from one and minutes from the other
- Recovery starts from an HRV that usually varies by about 15% from night to night, a choice between studies that say 10 to over 20. Look at it again with two months of nights from several people
- A day with the strap on all day but no night showed steps and stress and no strain. Seen once, the cause isn't known yet

## Ideas for next

- The log: heart rate in the hour after is compared with the 20 minutes before, so something always done at the same time of day, like coffee on getting up, can take credit for what the body does then anyway. Compare with the same hour on days without it
- A week as a picture to share
- The month on its first days says it has changed against the month before from a day or two. Show only what's there until there are enough days, in the PDF too

## Built, but not yet proven on a real strap and iPhone

New on 2 Jan:

- [ ] Strain has its own page for a day, opened by its ring on Today and from Training: how it built up with the workouts marked, effort from workouts and from the rest of the day, minutes in each zone, and the trend. What's left to the target comes with how long an easy or steady session would take. Worked out from the same heart rate as the score; where the two differ by more than 1.5 the page leaves the curve out
- [ ] Today goes from what matters to what's detail: scores, advice, plan, right now, log, the day in order with "Start a workout" and "Add a workout", steps, heart rate. The calendar and the share icon are in the header
- [ ] The day's list and the Strain page count workouts from midnight to midnight. The marks over the heart rate chart still follow its own 24 hours, so a late workout can show there on the day after
- [ ] Sleep shows the night's heart rate under the stages on the same time line, with its lowest point
- [ ] The log is one list for one reading at a time: what each thing does to the sleep score, recovery, its two readings, stress or heart rate, with the nights it rests on and dots to the left or right. A tap on the title picks the reading. The map of days and the rest are a page deeper
- [ ] Stress over a week and a month with each day's average, the stretch before, and how much of the waking time was measured. The first opening reads two months of heart rate; see how long that takes on the phone
- [ ] The fall in heart rate in the first minute after a workout is the fall itself. It showed the fall as the heart rate reached and the other way round ("fell by 146, to 24 bpm" for a fall of 24). Proven in the engine's tests; look at a real workout
- [ ] Recovery's "What moved it" shows the night's own readings next to the usual ones, before only behind the info button
- [ ] Today lists the day's workouts, naps and log in the order they happened, each workout with its strain. Once bedtime has passed, the plan says how much sleep is left until the alarm or the usual time to get up
- [ ] Body only calls a reading outside the normal range when the numbers shown say so too
- [ ] Workouts of a week open from the week's page. Heart rates say bpm, distances km or mi, VO₂ max its unit, the zones include the time below them, and everything that shares has the share icon

New on 29 Dec:

- [ ] With an AI connected and the switch on (off at first), it writes the short lines under the scores on Today, Recovery, Sleep and Training, in the morning and once later, each with a small AI tag before it. The app's own lines stand there when it has none. It goes on in the background and asks again on return when cut off. Still to be seen: how the lines read over a few real days, and how often it asks
- [ ] Ask and insights now see what was logged the day before each morning. Before, alcohol was compared with the morning of the same day, so the AI could miss what it did
- [ ] The daily backup to the server rests between pieces while the app is in the background. iOS had closed the app twice for compressing a large history in one go, and each time an unfinished file stayed on the phone; those are removed before the next backup. Still to be seen: a backup in the background on the phone
- [ ] The sentence on Today comes from the day's own numbers for everyone: the best morning in so many days, a drop since yesterday, sleep owed, a short night, two hard days or three easy ones in a row. It said "Steady. Keep it moderate" on most days
- [ ] Today shows recovery, sleep and strain as three equal rings again, with the advice under them. Strain opens Training. Recovery and Training start with the same ring, larger, and the training ring marks the day's target. Seen in the simulator
- [ ] Charts over time are plain columns with a scale and dates, for a week, a month or a year, and the choice stays the same on every page. The title says what they show, with the average, the stretch before and the highest under them. They sit near the top of Recovery, Sleep and Training
- [ ] Sleep shows the hours slept in front of the hours needed over a week, a month or a year, with both averages
- [ ] VoiceOver opens Recovery, Sleep and Strain on Today and the readings on Body. It read them out, but a double tap did nothing. Seen with `--press`, which presses buttons by their spoken label in the simulator; try it with VoiceOver on a phone
- [ ] Rows that open a page have an arrow, rows that do something don't. The log on Today is one line to swipe through with the plus always there
- [ ] The Stress page starts with the level right now, the heart rate it comes from and the person's calm one, then the day from getting up. What's usual shows from four hours on. The info button shows the limits in beats a minute. Seen in the simulator, not yet over a whole day on the phone
- The pictures and the film in the README show the older charts and no insights
- [ ] Recovery no longer falls close to 0 on an ordinary bad night in the first weeks: how much HRV usually varies starts at a middle value and moves to the person's own. A really bad night still reads under 10. Past days are worked out again
- [ ] The sleep score: regular hours count 20% (were 10) and deep and REM, which are only estimated, 10% (were 20). Every part shrinks with a short night. A night without stages leaves that part out instead of counting 0
- [ ] In the first three weeks a recovered day asks for a strain of 42 to 60, a normal workout. It asked for 67 to 86, more than a half marathon

New on 28 Dec:

- [ ] A strap that charges under 20% an hour below 70% says so, on the strap page and as a notice, and a battery pack that's on without anything arriving too. Tested against one good and one slow charge of a real strap; still to be seen live. The strap's own charging flag stayed off through both, so a rising level counts as charging now
- [ ] Recovery, Sleep and Training show their score over a week, a month and a year, with the average and how it compares with the time before
- [ ] The "Log" widget (small: the first three things on the list, medium: six): a tap logs it without opening the app, the count goes up at once, and the app has it at the right time, also when it wasn't running, while the phone is locked, and after two quick taps
- [ ] "Log coffee in Noop+" with Siri, and "Log something" in Shortcuts and on the Action button, with a time if wanted
- [ ] "Nothing from your strap since 14:20" comes after six hours of silence, or 45 minutes before bed from three hours on, never at night, and once for each silence. Leave the strap out of reach for an evening; also see that it does not come on a normal day with the app in the background
- [ ] Stress reads low on calm hours, and sleeping in no longer makes the day look tense. Checked on ten real days outside the app; the first opening after the update works a month out again
- [ ] The sleep score of a short night is lower (four and a half of eight hours: about 50, was 70), for past nights too, once the app has been open for a while. Recovery stays about as it was
- [ ] Past the day's strain target, Today, Training, the widget and the notification say so instead of "Target reached"
- [ ] This week is compared with the same days of last week, from three days on
- [ ] A day with only a nap has no night: under three hours of sleep, its middle five hours or more from the usual middle of the night, gives no sleep score and no recovery. An evening on the sofa shows as a nap. Past days are worked out again; proven with made-up data
- [ ] "Things to log" is put in order by dragging, the lasting things too. The drag was seen working in the simulator, driven by code; try it with a finger, slowly, fast and past the end, and see that the page still scrolls
- [ ] Less grey text under headings, one name for strength workouts, and backups and exports in their own part of Settings

New on 18 Dec:

- [ ] Tapping a notification no longer stops the app (two crash reports from TestFlight, build 2612172141). The answer to iOS is proven to come from the main thread; a real tap is still to be tried
- [ ] Pictures to share: a workout (sport, heart rate line, time, strain, heart rates) and 26 weeks of training as squares, each on black, or see-through for laying over a photo: in white for a dark photo, in dark for a bright one. The files were checked; the iOS share sheet was never opened
- [ ] On a picture to share: your own photo behind it (chosen in the sheet, moved by a sideways drag, veiled just enough to read on), a tap on a number leaves it off, and a workout with distance shows it with pace (speed when not on foot). The files were checked on test photos; the real photo picker, the drag and the taps were never tried on a phone
- [ ] Two more pictures to share: a night (time asleep, the stages as on the Sleep page, the moon, sleep score, deep sleep, fell asleep, woke up) from "Share this night" at the end of Sleep, and a day's three rings from "Share this day" at the end of Today. Both in all three versions and on your own photo; a tap leaves a number or a ring off. Checked as files with made-up nights; never shared from a phone
- [ ] Today's steps chart: the dots under the day's line end just above the usual line and never go on under it (so they show how far ahead the day is; a day behind has none), and the usual line is hidden where it lies on the day's line. Seen in the simulator with made-up steps
- [ ] The strap at the top of Today is green while it charges, also below 15 % where it was orange. Seen in the simulator with a pretend strap; on the phone it depends on the strap saying that it charges
- [ ] The same map for each thing in the log: a square a day, brighter the more often, and the line above reads a picked day with its times. Never tried with a finger
- [ ] "Workouts by day" on Training: a square a day over 26 weeks, brighter for more minutes. Touching and dragging across it, and opening a workout from it, were never tried with a finger
- [ ] The strap's picture on the pairing step, with rings spreading from it while it's looked for. Only seen in the simulator, where no strap can be found
- [ ] Ask is a page pushed by the system, not a tab: the tab bar is gone in the first frame, the page comes in at the system's pace, and the system's swipe from the left edge goes back. Its button stays the search button of the tab bar and only opens the page (`AskButton`). Proven in the simulator on iOS 26.5 with touches sent by a test; a finger on the phone is still to come. Ways in that were only read, not run: the question from Shortcuts, the notification, the icon's menu
- [ ] The strap page says how full the battery pack is while it's on the strap ("Charging. Battery pack at 64%."). The engine reads it from what the strap sends every couple of minutes; seen only with a pretend pack, and whether the number matches WHOOP's own app is to be checked on the strap
- [ ] The strap page's battery dots are green while the strap charges, like the strap at the top of Today. Seen with a pretend strap
- [ ] Leaving Ask, the tab bar comes back as the page starts to go: at the start of the swipe from the edge (and away again if the swipe is let go), and in the first frame after the chevron. Proven with test touches in the simulator; a finger on the phone is still to come
- [ ] Today's sleep debt counts a nap at once: what is owed now is the morning's debt less the naps since. The night-by-night book is unchanged, so tomorrow's figure is the same as before. The sheet's rows were seen adding up with a made-up nap; the server and Ask get the same figure
- [ ] Ask is told what a night without sleep is (awake with the strap on, or not recorded and why) and gets "What stands out, last 14 days" (nights without sleep, debt and its peak, long naps, readings outside the normal range, big strain days, strap off). Answers may grow with the question, and the model sheet has "Depth: Quick / Thorough". Eight made-up months with the facts a good answer must name: 19 of 37 before, 37 of 37 after, with Sonnet 5.5 answering the exact text Ask sends. Not one request to Claude, ChatGPT or Gemini was sent from here (no key on the Mac): the effort and thinking fields, the retry without them, and a real answer on the phone are all still to be seen
- [ ] Next for Ask: let the model fetch readings itself from the phone's database in several rounds, with the tools the MCP server has (`get_days` and `get_habit_effect` first). Needed for habit effects over months, trends, heart rate around strap gaps and workouts older than 45 days
- [ ] A night counts as awake when the strap has heart rate for most of 22:00 to 08:00 and found no sleep. A night the strap was worn and missed real sleep looks the same and adds a full night of debt: check that heart rate stayed at waking level, or ask on the Sleep page, before counting it
- [ ] "I wasn't asleep" for a night the strap found wrongly: the night goes, and its sleep score and recovery with it

New on 19 Dec:

- [ ] A sleep or nap no longer ends at the minute the app is opened when the person was already up: the few waking minutes at the end of the data are no longer folded into the sleep, so the end is where the waking began. Before, it only moved back once about 13 minutes of waking had arrived. Shown with made-up data in the engine's tests; to be seen on the phone after the next nap or night
- [ ] Still open there: up for three minutes or less before opening (the end can sit up to a couple of minutes late until the next sync), waking minutes with the wrist held still, getting up and taking the strap off right away, and straps that send no movement
- [ ] The strap's battery can drain two to three times faster with "Share your heart rate" on: the setting is stored on the strap, so it keeps broadcasting heart rate with the app closed. Seen on one MG strap from the strap's own battery log; to be proven by switching it off for a day or two and comparing. If it holds: say so on the sharing page, or switch sharing on only for a workout
- [ ] The ECG unlock setting (`enable_raw_data_w_ecg`) is written to the strap on the first ECG and never taken back. Whether it costs battery is unknown; test after the sharing test, then take it back after a recording if it does
- [ ] The strap page could show the drain itself: percent per day of this charge against earlier charges (the strap's battery log is already stored, `batterySamples`, `BatteryEstimator`), and say when it is well above the usual
- [ ] Things to log of your own can stay on until tapped again, like Ill and Night shift: the lasting ones are their own section on "Things to log" with their own field. They show on Today's chips, lit on the earlier days they covered, in "All entries", as a card in "Your log" (each day inside counts as a day with it), in what Ask is told, and as `marked` in what goes to the server. Only Ill and Night shift change how a day is worked out. Seen in the simulator with made-up things; never typed or tapped on a phone
- [ ] The row on Today is "Your log" (was "What it does"), and "Things to log" is a button at the top of that page
- [ ] Server: `marked` (the lasting things on a day) is passed through by `get_days` only; `get_habit_effect` and `list_options` don't know it yet
- [ ] A lasting thing logged by mistake can be put right: on an earlier day Today shows the lasting chips as buttons (lit when on that day), and a tap takes that day out of it or puts it in; in "All entries" a tap on a stretch opens it with Delete. Ill changes rebuild the scores and the normal. The cutting and joining are proven in the engine's tests (also on DST days); in the simulator the results were seen through launch switches, not a tap, and nothing yet on the phone
- [ ] Server: ChatGPT's sign-in is accepted. Its client ID document asks for `private_key_jwt`, which the server refused with "This app signs in a way Noop+ doesn't offer"; now it checks ChatGPT's signed note against the keys it publishes, or takes PKCE alone when ChatGPT sends no note, and says it offers both. Proven only with the server's tests and a made-up ChatGPT-shaped app; not yet seen working with the real ChatGPT

New on 17 Dec:

- [ ] Nights with a smart alarm that teach the sleep need, when someone was up before it could buzz
- [ ] "Charge your strap this evening", once a day at most and gone when it's charging
- [ ] Why a day has no score: on the charger, strap off, battery empty, short night, gaps
- [ ] Webhooks from the server to Home Assistant or n8n
- [ ] The log: stress in the four hours after, against the same hours on similar days. How long the first opening takes with years of strap data
- [ ] The evening reminder for things logged most days: comes about an hour before bed, "Log it" asks the time, "Not today", gone once logged, nothing while ill
- [ ] Period dates from Apple Health with real flow data: the question from iOS, starts and ends, nothing twice, a removed one stays away
- [ ] Alarm messages wait for the sync, and syncs at night bring data. Settings, hold down Version, "Share the night log": each sync start should end with more than 0 rows
- [ ] A strap that refuses an alarm time: three tries, then the Alarm page says so
- [ ] The scores of all past days worked out again once after the update, with the app open
- [ ] The sleep need that learns, and a debt that clears
- [ ] Holes in the data left out of the night
- [ ] Breathing rate in fine steps, recovery that no longer changes afterwards
- [ ] The rings and Body moving smoothly on a real iPhone
- [ ] What happened when, above the stress and heart rate charts
- [ ] The cycle page with an ended period and expected days
- [ ] Fitness age from the pulse awake, and the strain target from your own days
- [ ] "Ill" and "Night shift" in the log: no strain target, another bedtime
- [ ] Approve or refuse an AI app's sign-in in Noop+
- [ ] Nights of an Apple Watch next to the strap's, whole from the evening on
- [ ] Steps through the day against usual, with real strap data

From before:

- [ ] Alarm: a fixed one with the iPhone locked, and the iPhone ringing three minutes later
- [ ] Alarm: a smart one that wakes early
- [ ] The sharing page says whether the strap confirmed it, for off as well as on. To be seen with a real strap
- A strap gives its name, live heart rate, serial number and firmware version to any device nearby, without pairing. Tried with a Mac on one MG: it also announces itself as a heart rate sensor with sharing switched off. History and events were refused without pairing; sending commands and pairing mode weren't tried. It's the strap's own firmware, Noop+ can't lock it
- [ ] Heart rate sharing with another app (Hevy, Strava) and a gym machine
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
- [ ] Lock screen workout and Dynamic Island
- [ ] Claude and ChatGPT connected to your own server over MCP
- [ ] Ask with each AI provider
- [ ] Your phone syncing real data to your server (linked on 17 Dec), and an agent reading it over MCP
- [ ] The log: coffee and the rest logged when it happens, and "What it does" once there are five mornings with it
- [ ] A night awake with the strap on: tomorrow's sleep need goes up (17 Dec)
- [ ] The log on an earlier day

## Known problems

- After iOS restarts the app in the background at night, syncs can come back empty. The smart alarm depends on them
- UI tests don't start on the development Mac, so pages are checked by screenshot. The runner stays suspended at launch; macOS Developer mode is off there, which is the likely reason (`sudo DevToolsSecurity -enable`)

## Before the first release

- [ ] Everything under "not yet proven" tried at least once
- [x] Publish the release with the .ipa: 0.1.0 went out on 19 Dec, ahead of the line above, with what is unproven said in the release notes
- [ ] Install that .ipa once through Feather, Sideloadly or AltStore and see that widgets and Apple Health work when the tool signs it; so far the app only went onto a phone from Xcode and TestFlight
- [ ] Have someone pair a WHOOP 4.0 or 5.0; only an MG has been tried

## Decided against

- The log and strain for the rest of the day. There's no fair comparison: someone who has a coffee may be about to train
- More separate MCP tools for summaries and raw readings. They already are apart, and more tools only make the choice harder for an AI
- A layout editor for Today. The page stays calm and the same for everyone
- Calories on Today. They're a rough estimate from heart rate, so they stay with each workout
