<p align="center"><img src="docs/logo.png" width="120" alt="Noop+ logo: a disc of dots from blue to orange"></p>

<p align="center"><img src="docs/hero.png" alt="Noop+ on five iPhones: training, last night's sleep, today with its three rings, body and Ask"></p>

<p align="center">
<b>Recovery, sleep, strain and every reading behind them,<br>straight from the strap to your iPhone.</b><br><br>
<a href="#install">Install</a> · <a href="#your-own-server">Your own server</a> · <a href="#how-the-scores-work">How the scores work</a> · <a href="#questions">Questions</a>
</p>

Noop+ is an iPhone app for WHOOP straps. It talks to the strap over Bluetooth and works everything out on the phone. No WHOOP account, no membership, no cloud you don't own.

It runs on the engine of [Noop](https://github.com/ryanbr/noop), the open-source project that worked out how to talk to these straps. The app on top is new.

<table>
<tr>
<td width="34%"><img src="docs/film.gif" alt="The rings and charts move as you go through days and tabs"></td>
<td>

### One look in the morning

Recovery as a disc of light with one sentence on what it means, sleep and strain under it, and what suits today. Every reading has its own colour and chart, and they move when the day changes.

- **Today**: recovery, sleep, strain, a plan, stress, your steps against a usual day, and your heart rate over 24 hours or down to 10 minutes, with marks for what happened when
- **Sleep**: your night in stages, what you needed and what you got, naps included. What you need is learned from your own nights. Wrong times? Correct them, and the scores follow
- **Training**: live workouts with zones and routes, a target from your own days and your recovery, and whether you do more than your body is used to
- **Body**: HRV, resting heart rate, breathing, skin temperature, blood oxygen and steps, next to what's normal for *you*, plus your fitness age from your pulse while awake
- **Log**: tap coffee, alcohol or anything else when it happens, and see what it does to your sleep and recovery once the effect is clear. Ill or on a night shift? Tap that too, and the plan follows
- **History**: every day you ever recorded, by week and by month

</td>
</tr>
</table>

## More than scores

<p align="center"><img src="docs/more.png" alt="An ECG recording, the widgets and the lock screen workout, the last 24 hours with what happened when, and past cycles as rows of days"></p>

- **ECG** on a WHOOP MG: touch the clasp, hold still, and share the result as a PDF
- **Workouts it notices**: forgot to press start? Noop+ finds the workout and asks if you want to keep it
- **On your lock screen**: the running workout with heart rate, zone and time, also in the Dynamic Island
- **Widgets** for the home and lock screen: the scores, last night, the heart rate, and buttons to log a coffee without opening the app
- **Moments**: double tap the strap to mark one, and see later what your heart did
- **Sleep debt**: how much you owe, where it comes from and when it's gone
- **A monthly report** as a PDF, to keep or to show a doctor
- **Cycle tracking**: the next period from your own cycles, past cycles as rows of days, and the warmer nights of the second half
- **Alarms** on the strap: at a fixed time, or as soon as you've slept enough, with the iPhone as a backup
- **Breathing exercises** the strap guides with a gentle buzz
- **Notifications** when your recovery is ready, it's time for bed or the strap needs charging. Each one can be switched off
- **Heart rate for other apps**: the strap can work as a Bluetooth heart rate sensor for Strava, Hevy, gym machines and bike computers, while Noop+ keeps recording

## No black boxes

<table>
<tr>
<td>

Every score has an info button. It opens the real formula, filled in with your own numbers from that day.

If your recovery is 97, you can see that +2.03 came from your HRV, −0.06 from your resting heart rate, and check the sum yourself.

</td>
<td width="34%"><img src="docs/formula.png" alt="The recovery formula with each reading, its weight and what it added"></td>
</tr>
</table>

## Ask about your body

<table>
<tr>
<td width="34%"><img src="docs/ask.png" alt="A question, a one-line answer, and a chart from the person's own readings"></td>
<td>

Ask a question in your own words. The answer comes first, the reason after it, with a chart drawn from your readings. Your chats stay on the phone, so you can go back to them.

Switch on insights, and the AI you connected also looks at your last weeks in the morning and evening. What it notices stands on Today, and a tap asks more about it.

You choose who answers: **Claude, ChatGPT, Gemini**, or a model on **your own machine** with Ollama or LM Studio. You use your own API key, and it stays in the iPhone's keychain.

</td>
</tr>
</table>

## Your own server

<table>
<tr>
<td>

Optional, and entirely yours. One small container keeps a copy of your history, and the app leaves a full backup there about once a day, when it syncs on Wi-Fi.

Switch on **AI access**, and Claude or ChatGPT can read your data outside the app too, over [MCP](https://modelcontextprotocol.io). Each new sign-in waits until you tap **Approve** in Noop+, next to the same word your browser shows. Read only, and you can revoke it any time.

</td>
<td width="34%"><img src="docs/server.png" alt="The server page: synced, AI access on, and an AI app's sign-in waiting for Approve"></td>
</tr>
</table>

```sh
curl -O https://raw.githubusercontent.com/thisistoni/noop-plus/main/server/compose.yaml
docker compose up -d && docker compose logs
```

The log shows a code. Enter it in the app under Settings, Your server. The [server guide](server/README.md) has the rest.

## Install

You need an iPhone with iOS 17 or later and a **WHOOP 4.0, 5.0 or MG**. Noop+ is developed on an MG.

**With Feather, Sideloadly, AltStore or a similar app.** Take `Noop+.ipa` from [Releases](https://github.com/thisistoni/noop-plus/releases/latest), or build it yourself. You need Xcode 26 and [XcodeGen](https://github.com/yonaskolb/XcodeGen):

```sh
git clone https://github.com/thisistoni/noop-plus && cd noop-plus
scripts/ipa.sh
```

**Straight from Xcode.** Put your team into `Config/Local.xcconfig`, as [`Config/App.xcconfig`](Config/App.xcconfig) explains, then run `scripts/phone.sh <your phone's id>`.

Then open Noop+ and follow the first pages. Close the WHOOP app and the original Noop first, because a strap talks to one app at a time.

**Already have a history?** Bring it from a Noop backup, a WHOOP export, Apple Health, Oura, Fitbit, Garmin, Mi Band, Hevy or Liftosaur. Without one, recovery starts after four nights, because it needs to learn what's normal for you.

## How the scores work

All of them go from 0 to 100.

| | What goes in | How it adds up |
|---|---|---|
| **Recovery** | HRV 55%, resting heart rate 20%, sleep 15%, breathing 5%, skin temperature 5% | Each reading is compared with your normal from the three weeks before that morning. A night exactly at your normal gives 58. From 67 you're recovered, below 34 you're run down. |
| **Sleep** | Time asleep 50%, efficiency 20%, regular hours 20%, deep and REM sleep 10% | On a short night, the other parts count only for the share of your need you slept. Time asleep is measured against your need. It starts at what's usual for your age and learns from nights you wake on your own. |
| **Strain** | Every minute from the first heart rate zone up | Harder zones count more, and each extra point takes more work than the last. 100 is almost out of reach. The day's target comes from your own last four weeks and your recovery. |

The numbers aren't WHOOP's and will differ from them. Both judge the same signals, but WHOOP doesn't publish its formulas.

## Where your data goes

- Your readings are stored on your iPhone.
- If you link a server, a copy goes there.
- If you use Ask, your question and recent readings go to the AI you picked.
- If you switch on insights, your recent readings also go to that AI by themselves, usually twice a day. They are off until you turn them on, and switching them off deletes what it wrote.
- If you connect Apple Health, readings are shared with it in both directions.

That's all. There is no analytics and no account.

## Questions

<details><summary><b>Does it work without a WHOOP membership?</b></summary><br>Yes. The strap needs to be paired with Noop+, and nothing else.</details>
<details><summary><b>Can I keep using the WHOOP app?</b></summary><br>Not at the same time. The strap sends its stored nights to one app, and the other one won't get them.</details>
<details><summary><b>Is there an alarm?</b></summary><br>Yes. A fixed one, and a smart one that wakes you once you've slept enough or recovered, at your latest time otherwise. The strap keeps the times itself and buzzes, and your iPhone rings three minutes later if you haven't stopped it (iOS 26 or newer, a notification before that). It's new, so keep your usual alarm on as well until it has proven itself on your strap.</details>
<details><summary><b>Android?</b></summary><br>No, but the original <a href="https://github.com/ryanbr/noop">Noop</a> has an Android app.</details>

What is planned and what is still unproven is in the [open list](docs/ROADMAP.md).

## What's in here

| | |
|---|---|
| [`App`](App) | The interface, in SwiftUI |
| [`Widgets`](Widgets), [`Shared`](Shared) | Widgets, the lock screen workout and the controls |
| [`Engine`](Engine) | Bluetooth, storage and scoring from Noop 12.1.0. [What was changed](Engine/CHANGES.md) |
| [`server`](server) | The sync server and its MCP side. Node, no dependencies |

`scripts/build.sh` builds for the simulator. Start the app with `--demo-seed` for made-up data. All pictures on this page show made-up data, and the answer in Ask is an example.

## Thanks and license

Noop+ stands on [Noop](https://github.com/ryanbr/noop) by ryanbr and its contributors. [NOTICE](Engine/NOTICE) lists the work it builds on.

[PolyForm Noncommercial 1.0.0](LICENSE): free to use, change and share, but not to sell. Noop+ isn't affiliated with WHOOP and isn't a medical device.
