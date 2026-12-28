<p align="center"><img src="docs/icon.png" width="96" alt="Knockd app icon: two white dots, the knocks, left of a white trackpad on orange"></p>

# Knockd

**Knock twice on your MacBook to run an action: one for the left of the trackpad, one for the right.**

**[Try it → knockd.bhanusadhu.com](https://knockd.bhanusadhu.com)**: knock on the page, no install. The app is free, with no account, and nothing leaves your Mac.

<p align="center"><img src="docs/demo.gif" width="720" alt="The Knockd popover above a drawing of a MacBook, in dark mode. Two knocks land left of the trackpad and Knock left runs Play / Pause. Two land on the right and Knock right runs New Note in Notes. Then Teach my knock asks for two knocks on the left and two on the right, ten prompts in all, and ends on Learned Your Knock."></p>
<p align="center"><sub>The popover is the app itself, fed pretend knocks. The laptop around it is a drawing.</sub></p>

## The problem

Pausing a song or opening a new note takes the right app in front, or a key combination you have to remember. Meanwhile your hands rest on the one part of a MacBook that does nothing.

The Mac can feel a knock there. It has an accelerometer and a gyroscope, though macOS gives apps no public way to read them. Reading them is the easy half. The hard half is that a knock looks a lot like a bump or a hard keystroke, and an action that runs by itself is worse than no action.

**The goal: two knocks on a side run that side's action, and nothing else runs anything.**

## How it works

1. **Teach it your knock.** Ten prompts, five a side, about a minute. It learns how hard you knock, how fast, and what left and right feel like on your Mac.
2. **Pick what each side does.** Media keys, a screenshot, locking the screen, one of your Shortcuts, opening an app, or any command in an app's own menus.
3. **Knock.** Two to four knocks on one side, at your own pace. When they stop, the action runs.
4. **See why it didn't.** Knock with the popover open and it says what was wrong: too soft, both sides, one knock, or the Mac had just moved.

## Product decisions

| Decision | Trade-off |
| --- | --- |
| **One action a side, any two to four knocks** | Two knocks and three used to be separate triggers, four actions in all. But 44 of 79 teaching tries were refused for the wrong number of knocks. Half the actions went, and the counting went with them. |
| **When unsure, do nothing** | Knocks must read as one side, be about as hard as the ones you taught, and tip the Mac the same way. Some real knocks have to be repeated. An app that opens by itself costs more trust. |
| **Teach before anything runs** | A minute of setup before the first action. In return it knows your strength, your pace and your two sides instead of guessing them. |
| **Root for the sensor and nothing else** | Only root can read the sensor, so installing asks for a password. That part is a small service that reports knocks. The app that runs your actions is an ordinary one. |
| **Off closes the sensor** | After switching on, the first reading takes about 0.15 s. In return, off costs 0.1% of a CPU core. It used to keep listening while off, at 3.8%. |
| **Pick from menus, nothing to type** | Running another app's menu commands needs the Accessibility permission, and that app open once to read them. |

## Architecture

```mermaid
flowchart TD
  subgraph service["Sensor service"]
    direction LR
    sensor["Motion sensor<br/>at 800 Hz"] --> detector["Tap detector"] --> knock["Each knock:<br/>strength, motion"] --> socket["Unix socket"]
  end
  subgraph app["Menu bar app"]
    direction LR
    group["Groups knocks<br/>until they stop"] --> checks["Drops bumps<br/>and typing"] --> side["Side model:<br/>left or right"] --> action["Runs your action"]
  end
  service --> app
```

Everything runs on the Mac. The service runs as root under launchd and opens the sensor only while the app asks for knocks. The app keeps your triggers and taught knocks in `~/Library/Application Support/Knockd`, and a log of knocks, never keys, in `~/Library/Logs/Knockd.log`. Neither has any network code.

## Hard problems

**Telling left from right.** A knock beside the trackpad tips the Mac toward that corner, so the first version learned which way it turned. It got 95% of its own teaching right, then refused three deliberate doubles in a row as "on both sides". The cause: a knocked Mac rocks back a moment later, sometimes harder than it went. In 9 of 40 real knocks, the hardest moment was the swing back.

What holds is the line it rocks along. Pitch and roll reverse almost together, so pitch × roll keeps its sign while each of them flips:

<p align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/knocks-dark.svg">
  <img src="docs/knocks-light.svg" width="680" alt="Forty real knocks on a dial of pitch against roll, by which way the Mac was turning at the hardest moment. Of 20 left knocks, 13 were turning one way and 7 the other, but 19 are in the two opposite quarters marked blue. Of 20 right knocks, 10 were turning each way, but 17 are in the two marked orange.">
</picture>
</p>

Taught on one session and read on the other, 13 hours apart ([side reading](Sources/KnockCore/Tap.swift), [model](Sources/KnockCore/SideModel.swift), [test](Tests/KnockCoreTests/RealKnockTests.swift)):

| | Which way it turns | Which line it tips along |
| --- | --- | --- |
| Sides read right, of 40 knocks | 16 (a coin gets 20) | **34** |
| Doubles that run the right action, of 20 | 3 | **13** |
| Doubles that run the wrong one | 4 | **0** |

A double here is two of those knocks in a row. Teaching asks again when a knock is unclear, so these are the clearer ones.

**Bumps that pass for knocks.** Moving the Mac once opened a new chat by itself: a light tap, a hit nearly five times as hard, and an echo. A double knocked on purpose is even. In the least even one in the log, the softer knock was 43% of the harder, and in this it was 21%. So hits under 30% of a burst's hardest no longer count ([rule](Sources/KnockCore/CountRule.swift)).

Then came the first night on a Mac in use. Nine bumps ran an action by themselves, all on the right, and Knockd got switched off seconds after the ninth. The log showed three causes, and each is a rule now:

- **Tipping neither way.** The model always names the nearer side. The taught right knocks had tipped the Mac less than the left ones, so a bump that didn't tip it at all was nearer to right, and read as 99% sure. Now knocks must be at least 40% like the taught ones ([model](Sources/KnockCore/SideModel.swift)).
- **Too soft.** Half as hard as usual was enough. Now it's 80%.
- **Too fast.** Two hits 0.12 s apart counted as two knocks. The fastest double knocked on purpose was 0.22 s, so hits under 0.18 s apart are one.

The same night, replayed through the app before and after ([test](Tests/KnockdAppTests/RealEveningTests.swift)):

| | Before | Now |
| --- | --- | --- |
| Bursts of bumps that run an action, of 65 | 10 | **0** |
| The same, with every bump varied at random, on average | 13 | **0.9** |
| Doubles knocked on purpose that run the right action, of 12 | 12 | **11** |

The rules were chosen on this night, so the middle row is the better guess at the next one. The double that stopped working was the softest.

A hand coming down to type bumps the Mac too. So nothing runs if the keys or trackpad were in use just before, between or within 0.4 s after the knocks. The log doesn't record typing, so what that adds isn't in the table.

**A sensor with no manual.** It sends nothing until every driver in its family is switched on, with 32-bit values. Readings then arrive in bunches, up to 14 ms late, and the side is read partly from a knock's first 15 ms. So knocks are timed by the stamp on each reading ([sensor](Sources/knockd/SPUSensor.swift)).

A firm knock also tipped the Mac enough to pass for someone picking it up, which hid the next one. Turning is now ignored for half a second after a knock ([detector](Sources/KnockCore/TapDetector.swift)).

## Results

- **104 tests pass**, with no sensor and no packages needed. They check that:
  - on a simulated Mac taught on a desk, then moved to another desk, a bed and a lap, at least 39 of 40 knocks a side read right
  - the 40 real knocks score exactly what the first table above says
  - none of that night's 65 bursts of bumps runs anything, and varied at random, at most one does
  - knocks near typing, clicks or movement, or while an action runs, are dropped and never replayed
  - readings fetched one, 16 or 129 at a time give the same knocks
  - a report that shows nothing new redraws nothing
  - a sensor service older than the app can't run anything
  - settings saved by older versions keep their actions
- **About 1.2% of one CPU core** while listening, app and service together. That rises to about 2% while you type, and falls to **0.1%** switched off. Measured on an M3 MacBook Air.
- **Not measured:** how often a bump gets through on another night, real knocks on a bed or a lap, and anyone else's knocks.

## How it was built

1. **Hearing a knock.** A service, a detector and a first menu bar app. The first probe read 0 Hz until the sensor's whole family of drivers was awake.
2. **A popover that takes clicks.** On macOS 26, SwiftUI's menu bar extra opened for accessibility tools and ignored real clicks. The icon and popover are AppKit now, with SwiftUI inside.
3. **Teaching like Touch ID.** One prompt at a time, with a ring that fills, replaced knocking eight times on one side and then eight on the other.
4. **Four triggers to two.** The log showed counting was what failed, so it went.
5. **Bumps.** Wrong actions in the log became rules, each with a test: both sides, too soft, just moved, uneven.
6. **The side, again.** Three refused doubles led back to the saved knocks, and those to the line the Mac tips along.
7. **Listening all day.** Six hours into real use it was taking 14% of a CPU core. The popover was being laid out ten times a second after it had closed, and the service woke 1,600 times a second to take readings one by one. It now draws only what changed and fetches readings every 20 ms.
8. **The first night.** Nine actions ran by themselves. The night's bumps became a test, and the test three rules.

## Tech stack

| Layer | Technology |
| --- | --- |
| App | Swift 6.3, SwiftUI views in an AppKit menu bar popover |
| Sensor service | Swift and IOKit, run by launchd |
| Between them | JSON lines over a Unix socket |
| Side model | Linear discriminant on three numbers, 129 lines of Swift |
| Testing | Swift Testing and XCTest |
| Cost | None: no servers, no accounts, no dependencies |

## Run it locally

You need a MacBook with Apple silicon, macOS 15 or later, and Xcode with Swift 6. Not every model has the motion sensor, so the installer looks for it before it changes anything.

```bash
git clone https://github.com/bhnsadhu/knockd.git
cd knockd
./scripts/install.sh      # build and install (asks for your password)
swift test                # 104 tests
./scripts/uninstall.sh    # remove it, keep your settings (--all removes those too)
```

Click the hand in the menu bar and press **Start** to teach it. To update, pull and run `install.sh` again: triggers and teaching are kept.

## Project structure

```
Sources/
  KnockCore/            Shared: detection, side reading, messages
    TapDetector.swift     Motion in, knocks out
    CountRule.swift       Which hits in a burst are knocks
    Tap.swift             One knock, and how it tipped the Mac
    SideModel.swift       Left or right, from taught knocks
  knockd/               The sensor service: sensor, detector, socket
  KnockdApp/            The menu bar app: popover, teaching, checks, actions
Tests/                  104 tests, with real knocks and a night of real bumps
scripts/                Build, install, uninstall
site/                   The website: plain HTML, CSS and JavaScript, no build step
```

## What's next

Known limits:

- Tested on one Mac, with one person's knocks.
- The sensor is undocumented. A macOS update could change it or take it away.
- Taught on one session and read on the other, 7 of 20 doubles did nothing in the test above. Teaching again takes a minute.
- Build from source only.

Next:

- Teach with the newest reading, the first 15 ms of a knock. It did best on simulated knocks, and no real ones have been through it yet.
- Count wrong and missed actions over a week of normal use. Those two numbers decide whether 80% sure is the right bar.
- Try it on other MacBooks, and with other people's knocks.

---

[MIT license](LICENSE)
