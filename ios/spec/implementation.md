# PitPat Remote: Implementation

How the app meets [requirements.md](requirements.md). This is detailed enough to regenerate every file in `ios/` and
`.github/workflows/ios.yml`. Sections have stable IDs (I-n); requirement IDs in brackets say what each section serves.

## I-1 Repository layout [R-24]

```
ios/
  project.yml                 XcodeGen project definition (I-9). The .xcodeproj is generated, not committed.
  App/                        App target only
    PitPatRemoteApp.swift     @main App + AppShortcutsProvider (I-7)
    ContentView.swift         The app's single screen (I-6)
    WalkerPose.swift          Pure pose math for the animated walker (I-12)
    WalkerView.swift          Draws and animates the walker (I-12)
    Assets.xcassets/          AppIcon (I-11)
  Shared/                     Compiled into BOTH the app and the widget extension
    PitPatProtocol.swift      Protocol constants, packet builder, parser, clamp (I-2, I-3)
    SharedStore.swift         Snapshot shared through the App Group (I-5)
    TreadmillManager.swift    CoreBluetooth link and commands (I-4)
    TreadmillIntents.swift    App Intents (I-7)
  Widget/
    PitPatWidgets.swift       WidgetBundle: Home Screen widget + 3 controls (I-8)
  Tests/
    PitPatProtocolTests.swift Unit tests V-1..V-8 (verification.md)
    WalkerPoseTests.swift     Unit tests V-9..V-11
  tools/make_icon.py          Generates the app icon (I-11)
  spec/                       This specification
.github/workflows/ios.yml     CI (I-10)
```

Swift 5 language mode (`SWIFT_VERSION 5.0`), SwiftUI, no third-party dependencies.

## I-2 Bluetooth protocol [R-1, R-3..R-7]

Reverse-engineered by the community; the reference implementations are `web/treadmill.js` and
`epaper/*/src/TreadmillBLE.cpp` in this repo (based on KeiranY/PitPat-WebBT, public domain).

- GATT service `0000FBA0-0000-1000-8000-00805F9B34FB`
- Write characteristic `0000FBA1-…` (commands). Write *with response* if the characteristic supports it, else without.
- Notify characteristic `0000FBA2-…` (stats, about 10 per second while connected)

**Command packet**: 23 bytes, all zero except:

| Byte | Value |
|------|-------|
| 0 | `0x6A` |
| 1 | `0x17` |
| 6, 7 | speed, big-endian, in **km/h × 1000** (even on mph treadmills) |
| 12 | command `& 0xF7`: stop = 0, pause = 2, start = 4 (start is also "set speed") |
| 21 | XOR of bytes 1…20 |
| 22 | `0x43` |

Stop is sent with speed 0. mph → units: `round(mph × 1.60934 × 1000)`.

**Heartbeat**: `6A 05 FD F8 43`, at most once per second while connected, or the treadmill drops the link.

**Notification** (ignore anything shorter than 27 bytes; integers big-endian):

| Bytes | Field |
|-------|-------|
| 3–4 | speed in **km/h × 1000, whatever the unit flag says**. An echo of the last command, not a belt measurement. |
| 7–10 | distance × 1000, in miles or km |
| 14–17 | steps |
| 18–19 | calories |
| 20–23 | elapsed time in ms (stored as whole seconds) |
| 26 | flags: bit `0x80` set = mph units; `flags & 24`: 24 starting, 8 running, 16 paused, otherwise stopped |

The echo is already in command units, so it is compared with the command directly. Speed for display: `raw / 1000 / 1.60934` mph.

History: the repo README says this field is in mph, and an earlier version of the app read it that way. On the owner's treadmill the app then showed 1.6 / 1.9 / 2.2 "mph" while the treadmill showed 1.0 / 1.2 / 1.4 mph (ratio 1.609), and the e-paper firmware's direct comparison of the echo with km/h units is confirmed on hardware. Both show the field is km/h.

## I-3 Constants

| Name | Value | Notes |
|------|-------|-------|
| `minMph` | 0.6 | motor floor [R-5] |
| `maxMph` | 3.8 | see Open questions in requirements |
| `stepMph` | 0.2 | per tap [R-5] |
| `kickstartUnits` | 3219 | 2.0 mph [R-3] |
| kickstart settle | 800 ms | wait after each speed command |
| verify attempts | 4 | [R-6] |
| verify tolerance | ±60 units | between echo and command |
| Bluetooth power-on wait | 5 s | then `bluetoothOff` error |
| connect / scan wait | 20 s | then `notFound` (was scanning) or `timeout` |
| stats wait | 1.5 s | before deciding start vs stop, or whether to send a speed |
| restore identifier | `pitpat-remote-central` | CoreBluetooth state restoration |
| default target | 1.0 mph | before anything is saved |

`clamp(mph) = min(max(round(mph × 10) / 10, minMph), maxMph)`.

## I-4 TreadmillManager [R-1..R-7, R-11..R-13]

A `@MainActor` `ObservableObject` singleton (`TreadmillManager.shared`) that owns one `CBCentralManager`
(delegate queue: main; options: the restore identifier, and show-power-alert). Published: `link`
(idle / searching / connecting / connected), `stats` (last parsed notification, plus `received`), `targetMph`
(loaded from the snapshot at start-up), `lastError`. `isReady` = connected and write characteristic found.
`isWalking` = state is running or starting.

**ensureConnected()**
1. Return if ready.
2. Wait up to 5 s for Bluetooth to be powered on, else throw `bluetoothOff`.
3. If idle: if a remembered peripheral ID exists and `retrievePeripherals` returns it, connect to it (link = connecting).
   Otherwise scan for the service (link = searching); the first peripheral found is remembered and connected to.
4. Wait up to 20 s for ready. On timeout: stop scanning, cancel the connection, drop the link, and throw
   `notFound` if it was still searching, else `timeout`.

**Connection sequence**: connected → discover the service → discover both characteristics (cancel the connection if
either is missing) → subscribe to notifications → link = connected → start the 1 s heartbeat timer → publish.
On failure, disconnect or Bluetooth turning off: clear the characteristics, link = idle, stop the timer,
`stats.received = false`, publish. On state restoration, adopt the restored peripheral; when Bluetooth is powered on
and that peripheral is still connected, rediscover its service.

**Heartbeat** is sent when at least 1 s has passed since the last one, from two places: the 1 s timer (foreground) and
every incoming notification (keeps working in the background, where the timer is suspended but notifications still
wake the app).

**Commands** (all `async throws`; the app's buttons wrap them in `run`, which puts any error's message in
`lastError` and clears it on success):
- `startWalk(mph?)`: connect; target = clamp(mph ?? target), saved; if target units < 3219 and not already walking,
  send start at 3219 and wait 800 ms; then *verified send* of the target.
- *Verified send*: up to 4 times: send start with the units, wait 800 ms, stop if |echo − units| ≤ 60.
  (The same comparison as the e-paper firmware.)
- `stopWalk()`: connect; send stop.
- `toggleWalk()`: connect; wait ≤ 1.5 s for the first stats; stop if walking, else start.
- `setSpeed(mph)`: target = clamp(mph), saved; connect; wait ≤ 1.5 s for stats; if walking, verified send.
- `changeSpeed(by:)` = `setSpeed(target + delta)`.
- `disconnect()`: cancel the connection and drop the link. `forget()`: disconnect, forget the peripheral object and
  the remembered ID.

Error messages [R-12]:
- `bluetoothOff`: "Bluetooth is off, or PitPat isn't allowed to use it."
- `notFound`: "Couldn't find the treadmill. Make sure it's on, and that the PitPat app isn't connected to it."
- `timeout`: "The treadmill didn't answer. Make sure it's on and nearby."

## I-5 Shared state [R-8, R-9]

App Group `group.<BUNDLE_PREFIX>`, named in each target's Info.plist key `AppGroupID`. In its `UserDefaults`:
- `snapshot`: JSON of `TreadmillSnapshot` { connected, state, speedMph, targetMph, distance, distanceUnit ("mi"/"km"),
  durationSec, steps, updated }. Derived: `isWalking`; `startDate` = updated − durationSec (for the live timer).
- `peripheralID`: UUID string of the remembered treadmill.

The manager saves the snapshot on every notification and state change. It reloads all widget timelines and all
controls when forced, when connected/state/target changed since the last save, or when 60 s have passed since the
last reload. `speedMph` is always the km/h echo divided by 1.60934 (I-2).

## I-6 App screen [R-7, R-13, R-22]

One `NavigationStack` titled "PitPat":
- Status line with an icon, green when connected: the R-7 state words ("Connected · Stopped" when stopped).
- The animated walker (I-12), 150 pt tall, full width.
- Speed in 72 pt bold rounded digits: current speed while walking, else the target; caption "mph" or
  "mph when you start".
- Row: Slower (64 pt circle, "minus"), Start/Stop (96 pt circle, green "play.fill" / red "stop.fill"),
  Faster ("plus"). Each has an accessibility label.
- 2 × 2 grid: Time (m:ss or h:mm:ss), Distance (2 decimals + unit), Steps, Calories.
- Last error in red, if any.
- Toolbar menu: Connect, Disconnect, Forget Treadmill (destructive).
- Connects when the screen appears.

## I-7 Intents [R-8..R-11]

All are `LiveActivityIntent`s, so iOS runs them in the **app's** process (which owns the Bluetooth link), starting the
app in the background if needed, never in the widget extension. `perform()` is `@MainActor` and calls the manager.

| Intent | Parameter | Calls |
|--------|-----------|-------|
| `StartWalkIntent` "Start Treadmill Walk" | — | `startWalk()` |
| `StopWalkIntent` "Stop Treadmill Walk" | — | `stopWalk()` |
| `ToggleWalkIntent` "Start or Stop Treadmill Walk" | — | `toggleWalk()` |
| `ChangeSpeedIntent` "Change Treadmill Speed" | `delta` mph, default 0.2 | `changeSpeed(by:)` |
| `SetSpeedIntent` "Set Treadmill Speed" | `mph`, default 1.5, range 0.6–3.8 | `setSpeed(mph:)` |
| `SetWalkingIntent` "Treadmill Walking" (`SetValueIntent`) | `value: Bool` | start or stop |

`PitPatShortcuts` (app target) registers "Start my walk with ${applicationName}" → Start, and
"Stop my walk with ${applicationName}" → Stop, with the SF Symbols `figure.walk` and `stop.fill`.

## I-8 Widget extension [R-8, R-9, R-22]

`PitPatWidgetBundle` contains:
- **TreadmillWidget** (kind `PitPatTreadmill`, "Treadmill", small and medium). The timeline is one entry from the
  snapshot with policy `.never`; the app reloads it (I-5). The preview uses a sample walking snapshot. Background:
  `.fill.tertiary`. Layout: status label with `figure.walk` (green while walking; "Treadmill" when not connected,
  else Walking / Starting / Paused / Stopped); speed at 34 pt bold rounded with "mph" or "mph when started";
  medium adds, on the right, the live timer (while walking), distance and steps; at the bottom, three bordered
  buttons: `ChangeSpeedIntent(−0.2)` "minus", `ToggleWalkIntent` "play.fill"/"stop.fill" tinted green/red,
  `ChangeSpeedIntent(+0.2)` "plus".
- **WalkControl** (kind `PitPatWalk`): `ControlWidgetToggle` "Treadmill" with `SetWalkingIntent`; its value is the
  snapshot's `isWalking`; label Walking/Stopped with `figure.walk`.
- **SpeedUpControl** (`PitPatFaster`) and **SpeedDownControl** (`PitPatSlower`): `ControlWidgetButton`s with
  `ChangeSpeedIntent(±0.2)`, labels "Treadmill Faster" / "Treadmill Slower", icons `plus.circle` / `minus.circle`.

## I-9 Project definition (XcodeGen) [R-20, R-21, R-24, R-25]

`project.yml`: deployment target iOS 18.0; device family iPhone + iPad; automatic signing; settings
`BUNDLE_PREFIX` (default `com.example.pitpatremote`), `APP_GROUP_ID = group.$(BUNDLE_PREFIX)`, `DEVELOPMENT_TEAM`
(empty; set by the user or CI), version 1.0, build 1 (CI overrides the build number).

| Target | Type | Sources | Bundle ID |
|--------|------|---------|-----------|
| PitPatRemote | application | App, Shared | `$(BUNDLE_PREFIX)` |
| PitPatWidget | app-extension (`com.apple.widgetkit-extension`) | Widget, Shared | `$(BUNDLE_PREFIX).widget` |
| PitPatTests | bundle.unit-test (no host app, generated Info.plist) | Tests, Shared/PitPatProtocol.swift, App/WalkerPose.swift | `$(BUNDLE_PREFIX).tests` |

App Info.plist: display name "PitPat"; `UILaunchScreen` {}; `NSBluetoothAlwaysUsageDescription` "PitPat connects to
your treadmill over Bluetooth to start, stop and change its speed."; `UIBackgroundModes` [bluetooth-central];
`NSSupportsLiveActivities` true; `ITSAppUsesNonExemptEncryption` false; `AppGroupID`; portrait on iPhone, all four
orientations on iPad; app icon `AppIcon`. Widget Info.plist: display name "PitPat", the extension point, `AppGroupID`,
a Bluetooth usage string. Both targets have the entitlement `com.apple.security.application-groups` = [`$(APP_GROUP_ID)`].
Scheme `PitPatRemote`: builds both targets, tests `PitPatTests`, archives Release.

## I-10 CI: `.github/workflows/ios.yml` [R-23]

Runs on `macos-15` for pushes and pull requests that touch `ios/**` or the workflow, and on manual dispatch with a
boolean input "Upload to TestFlight".
- **compile** job (in `ios/`): `brew install xcodegen`; `xcodegen`; build the scheme for `generic/platform=iOS`, Debug,
  `CODE_SIGNING_ALLOWED=NO`; run the tests on the first available iPhone simulator; print only errors, warnings, test
  results and the final status; upload `build.log` and `test.log` as artifacts.
- **testflight** job (after compile, only on dispatch with the box ticked): repository variables `APPLE_TEAM_ID`,
  `BUNDLE_PREFIX`; secrets `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8` (an App Store Connect Team API key with the Admin
  role). Writes the key to `~/private_keys/AuthKey_<id>.p8`; archives Release with `-allowProvisioningUpdates` and the
  key (so Xcode creates certificates and profiles itself), `DEVELOPMENT_TEAM`, `BUNDLE_PREFIX` and
  `CURRENT_PROJECT_VERSION = run number`; exports with method `app-store-connect`, destination `upload`, automatic
  signing, `manageAppVersionAndBuildNumber` false; uploads `archive.log`.

## I-11 App icon [R-24]

`tools/make_icon.py <out.png>` (Python with Pillow) draws the 1024 × 1024 icon: navy background `#152448`; a white
play triangle (400,230)–(400,590)–(700,410); a teal `#2EC4B6` rounded belt (150,690)–(874,790), radius 50, with navy
slats 14 px wide from x = 230 to 820 every 90 px, each from (x,712) to (x−30,768). Saved as
`App/Assets.xcassets/AppIcon.appiconset/icon-1024.png`, a single universal iOS 1024 × 1024 entry.

## I-12 Animated walker [R-14, R-22]

**Pose math** (`WalkerPose.swift`, pure, no UI): a side-view stick figure facing right, in figure units, with the
belt surface at y = 0 and y pointing down. Segment lengths: thigh 2.4, shin 2.4, foot 0.8, torso 3.0, neck to head
centre 1.5, head radius 0.9, upper arm 1.8, forearm 1.7. A pose is the hip, shoulder, head centre, and for each side
(0 = near, 1 = far) knee, ankle, toe, elbow and hand.

Modes:
- **Standing** (`tap` = 0…1): thighs at +0.1 (near) / −0.1 (far) rad, knees straight, no lean. Near arm at −0.6 rad
  with the elbow bent 1.9 rad (hand on hip, looking impatient); far arm at 0.08 rad, elbow 0.1. Feet flat. The tap
  lifts the near toe by rotating the foot up around the ankle by 0.7 × tap rad; ankles stay on the belt.
- **Moving** (`mph`, `phase` in radians): gait blend `r = clamp((mph − 2.6) / 0.8, 0, 1)` (0 = walk, 1 = jog).
  Parameters, linear in r from walk to jog: thigh swing (16° + 4° × min(mph, 2.6))→40° (longer strides as the
  walk speeds up), knee bend 35°→95°, forward lean 3°→12°,
  arm swing 20°→35°, elbow bend 15°→85°, airborne lift 0→0.6.
  For side s, `ps = phase + s·π`; thigh angle `θ = swing·sin(ps)` (from vertical, forward positive); knee bend
  `k = bend·max(0, cos(ps))`; knee = hip + thigh·(sin θ, cos θ); ankle = knee + shin·(sin(θ−k), cos(θ−k));
  toe = ankle + (0.8, 0). The hip's height puts the lower ankle on the belt (y = 0), then rises by
  `lift·max(0, sin 2·phase)` (both feet off the belt while jogging). Shoulder = hip + 3.0 in the lean direction;
  head = shoulder + 1.5 the same way. Arm s swings opposite its leg: `α = −armSwing·sin(ps)`;
  elbow = shoulder + 1.8·(sin α, cos α); hand = elbow + 1.7·(sin(α+elbowBend), cos(α+elbowBend)).

**Drawing and animation** (`WalkerView.swift`): a `TimelineView(.animation)` around a `Canvas`. The figure is scaled so
10.5 units fill the height above the belt and is centred horizontally; lines 0.35 units wide with round caps and
joins, head stroked. Below the feet, a belt: a capsule outline 0.6 units tall, 70 % of the width, with vertical slats
every 1.6 units that scroll left at `1.4 × mph` units per second while moving (still otherwise).
The walk phase advances by `2π × cadence × Δt` each frame (Δt capped at 0.1 s, so speed changes don't jump), with
cadence `0.55 + 0.35 × mph + 0.25 × r` cycles per second. The tap runs at 2 taps per second:
`tap = max(0, sin(2π × 2 × t))`.

State → look: not connected → standing, no tap, secondary colour, frozen. Connected and stopped → standing with tap,
primary colour. Paused → standing, no tap. Starting or running → moving at `max(speedMph, 0.6)`, primary colour.
The timeline is paused whenever nothing moves. With Reduce Motion: no animation; moving shows the pose at
phase π/2, standing shows tap 0. Accessibility: one element with the label "Walker" and a value of
"not connected", "tapping a foot, waiting to start", "paused", "walking at X mph" or "jogging at X mph"
(jogging when r ≥ 0.5; X to one decimal).

## Regenerating the app from this spec

1. Write the files of I-1 as described in I-2 to I-11, using the constants of I-3 and the texts quoted here.
2. Run `python3 tools/make_icon.py App/Assets.xcassets/AppIcon.appiconset/icon-1024.png`.
3. Push. CI must pass (verification.md, automated checks). Then run the manual checks that cover what changed.
