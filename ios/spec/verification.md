# PitPat Remote: Verification

How each requirement in [requirements.md](requirements.md) is checked, and what has actually been checked so far.
Automated checks (V-n) run in CI on every change to `ios/`. Manual checks (M-n) need the phone and the treadmill.

## Automated checks

CI (`.github/workflows/ios.yml`, implementation I-10) must pass before a change is merged:

- **Build**: the app and widget compile for iOS with no errors.
- **Unit tests**: `ios/Tests/PitPatProtocolTests.swift` and `ios/Tests/WalkerPoseTests.swift` on an iPhone simulator. Expected protocol bytes were computed from the
  reference implementation `web/treadmill.js` (`_makePacket`).

| ID | Test | Checks | Covers |
|----|------|--------|--------|
| V-1 | `testStartPacketAtOneMph` | 1.0 mph → 1609 units; start packet `6A 17 00 00 00 00 06 49 00 00 00 00 04 00…00 5C 43` | R-3, R-5 |
| V-2 | `testKickstartPacket` | 2.0 mph → 3219 units (the kickstart); packet `…0C 93…04…8C 43` | R-3 |
| V-3 | `testStopPacket` | stop packet: all zero but `6A 17`, checksum `17`, `43` | R-4 |
| V-4 | `testHeartbeat` | `6A 05 FD F8 43` | R-11 |
| V-5 | `testParseRunningMph` | a 27-byte notification with speed 1609 (km/h × 1000) and the mph flag parses to 1.0 mph, echo 1609 units, 0.845 mi, 2140 steps, 85 cal, 1860 s, running | R-6, R-7 |
| V-6 | `testParseStates` | flags 0/8/16/24 → stopped/running/paused/starting; no 0x80 bit → km/h | R-7 |
| V-7 | `testShortNotificationIsIgnored` | 26 bytes → ignored | R-7 |
| V-8 | `testClamp` | 0.2 → 0.6, 9 → 3.8, 1.04 → 1.0, 1.26 → 1.3 | R-5 |
| V-9 | `testWalkKeepsAFootOnTheBelt` | at 1.0 and 2.0 mph, over a full cycle, the lower ankle is always on the belt (y = 0 within 0.001) | R-14 |
| V-10 | `testJogHasAirborneMoments` | at 3.8 mph some phase has both ankles at least 0.3 units above the belt; at 1.0 mph none does | R-14 |
| V-11 | `testFootTapLiftsOnlyTheToe` | standing: both ankles on the belt; tap 1 raises the near toe above the belt, tap 0 keeps both toes on it | R-14 |

## Manual checks

Before each manual run, force-quit the official PitPat app, and switch the treadmill on.

| ID | Steps | Pass when | Covers |
|----|-------|-----------|--------|
| M-1 | Fresh install, open the app, allow Bluetooth | Status goes Looking → Connecting → Connected · Stopped within 20 s | R-1, R-2, R-21 |
| M-2 | Force-quit the app, open it again | Connects without scanning (no "Looking for treadmill…") | R-1 |
| M-3 | Set 1.0 mph while stopped, then Start | Belt starts briskly, then settles at a real ~1.0 mph (not stuck at ~0.6) | R-3, R-5 |
| M-4 | While walking, tap Faster 3 times, then Slower once | Belt ends 0.4 mph faster; the number on screen matches | R-5, R-6 |
| M-17 | Walk at 1.0, 2.0 and 3.0 mph (set in the app); compare the app, the widget and the treadmill's display | All three agree within 0.1 mph at each speed | R-7 |
| M-18 | Watch the walker: not connected; connected and stopped; walking at 1.0, 2.0 and 3.0 mph; at 3.8 mph; then Stop. Repeat with Reduce Motion on, and with VoiceOver | Grey and still; tapping a foot; steps get faster with speed and smoothly become a jog near the top; belt moves only while walking; no jumps when the speed changes; still poses with Reduce Motion; VoiceOver reads the state and speed | R-14, R-22 |
| M-5 | Stop | Belt stops; status Connected · Stopped | R-4 |
| M-6 | Kill the app, relaunch, look at the speed | The last target speed is shown | R-5 |
| M-7 | Watch stats while walking for 2 minutes | Time, distance, steps and calories increase; the units match the treadmill | R-7 |
| M-8 | Add the small and medium widgets; with the app closed, use Start, Faster, Slower, Stop | Each tap acts on the treadmill within a few seconds; the widget updates its state and speed | R-8, R-11 |
| M-9 | Add the Walk, Faster and Slower controls to Control Center and a Lock Screen button; use them with the phone locked | Each acts on the treadmill; the Walk toggle shows the right state | R-9, R-11 |
| M-10 | "Hey Siri, start my walk with PitPat", then "…stop my walk with PitPat"; run Set Treadmill Speed 1.5 from Shortcuts | The treadmill starts, stops, and changes speed | R-10 |
| M-11 | Start a walk, lock the phone for 10 minutes | The walk continues and the link doesn't drop; stats are current when the app is opened | R-11 |
| M-12 | Bluetooth off, then tap Start; treadmill off, then Connect; PitPat app connected, then Forget Treadmill and Connect | The R-12 messages for Bluetooth off, not answering / not found | R-12 |
| M-13 | Disconnect, then Connect; Forget Treadmill, then Connect | Disconnect drops the link; Forget makes the next connect scan again | R-13 |
| M-14 | VoiceOver on: swipe through the app and the widget buttons | Every button speaks its name | R-22 |
| M-15 | iPad: open the app, rotate | Layout works in every orientation | R-20 |
| M-16 | Run the workflow with Upload to TestFlight; install from TestFlight | The build appears in TestFlight with no export-compliance question; it installs and runs | R-23, R-25 |

R-24 (reproducible) is checked by review: a change to the code without a matching change to the spec is not merged.

## Traceability

| Requirement | Checked by |
|-------------|------------|
| R-1 | M-1, M-2 |
| R-2 | M-1 |
| R-3 | V-1, V-2, M-3 |
| R-4 | V-3, M-5 |
| R-5 | V-1, V-8, M-3, M-4, M-6 |
| R-6 | V-5, M-4 |
| R-7 | V-5, V-6, V-7, M-7, M-17 |
| R-8 | M-8 |
| R-9 | M-9 |
| R-10 | M-10 |
| R-11 | V-4, M-8, M-9, M-11 |
| R-12 | M-12 |
| R-13 | M-13 |
| R-14 | V-9, V-10, V-11, M-18 |
| R-20 | M-15 (plus the iOS 18 deployment target, I-9) |
| R-21 | M-1 (only Bluetooth is asked for), review of I-9 |
| R-22 | M-14, M-18 |
| R-23 | CI, M-16 |
| R-24 | Review |
| R-25 | M-16 |

## Status

Update this table whenever checks are run. Use the date, the commit, and the result.

| Date | Commit | Checks | Result |
|------|--------|--------|--------|
| 2026-12-29 | 108ec83 | Build, V-1..V-8 (CI run 52640717806, Xcode on macos-15) | Passed: build with no warnings, 8/8 tests |
| 2026-12-30 | af98bb7 | Owner's walk on the treadmill (M-4, display part) | **Failed**: app showed 1.6 / 1.9 / 2.2 mph, treadmill 1.0 / 1.2 / 1.4 mph. Cause: the speed echo is km/h, read as mph (I-2). Fixed in the next commit; recheck with M-17. |
| | | M-1..M-16 | Not run yet: needs the developer account and a TestFlight build |
