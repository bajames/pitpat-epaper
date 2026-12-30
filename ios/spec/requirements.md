# PitPat Remote: Requirements

What the iPhone app must do, from the user's point of view. Each requirement has a stable ID (R-n) that
[implementation.md](implementation.md) and [verification.md](verification.md) refer to. Do not renumber; retire an ID
by marking it *Withdrawn*.

This spec is the source of truth. The code in `ios/` is produced from it. To change the app, change this file first,
then `implementation.md`, then `verification.md`, then the code (see the repo's `CLAUDE.md`).

## Purpose

Control a PitPat walking treadmill (also sold as Superun and Deerrun) from an iPhone over Bluetooth Low Energy,
without the official PitPat app. Starting and stopping a walk and changing its speed should take one tap from the
Home Screen, Control Center or Lock Screen, without opening the app.

## Users and context

- A single owner using their own treadmill at home, usually while working at a desk.
- The phone is near the treadmill (Bluetooth range) and often locked or showing another app.

## Functional requirements

| ID | Requirement |
|----|-------------|
| R-1 | **Find and remember the treadmill.** The first time, the app finds the treadmill by scanning for its Bluetooth service, with no manual pairing step. It remembers the treadmill and reconnects to it directly afterwards. |
| R-2 | **Connect on demand.** Any command (start, stop, speed) connects first if needed, then acts. The app also connects when it opens. |
| R-3 | **Start a walk** at the current target speed. Low target speeds must start reliably (the motor stalls if started below about 2 mph; see I-4). |
| R-4 | **Stop the walk.** |
| R-5 | **Change speed** in steps of 0.2 mph, within 0.6–3.8 mph, rounded to 0.1 mph. While walking the belt changes speed; while stopped the change sets the speed for the next start. The target speed is remembered across launches. |
| R-6 | **Make speed changes stick.** If the treadmill ignores a speed command, the app retries until the treadmill confirms it (up to 4 attempts). |
| R-7 | **Show live stats** in the app: state (Not connected / Looking / Connecting / Stopped / Starting / Walking / Paused), speed in mph, elapsed time, distance (in the unit the treadmill reports), steps, calories. The speed shown must match the treadmill's own display within 0.1 mph. |
| R-8 | **Home Screen widget**, small and medium sizes: state, speed (current speed while walking, else the target), and three buttons: Slower, Start/Stop, Faster. Medium also shows elapsed time (live while walking), distance and steps. Buttons work without opening the app. |
| R-9 | **System controls** (iOS 18): a Walk on/off toggle, a Faster button and a Slower button, usable in Control Center, as Lock Screen buttons and on the Action button. They work without opening the app. |
| R-10 | **Siri and Shortcuts:** "Start my walk with PitPat", "Stop my walk with PitPat", plus Shortcuts actions for start, stop, start-or-stop, change speed by an amount, and set speed. |
| R-11 | **Background operation.** The connection stays up while walking with the app in the background or the phone locked. A widget, control or Siri action works even if the app isn't running (iOS starts it in the background). |
| R-12 | **Errors** are shown in plain words: Bluetooth off or not allowed; treadmill not found (with the hint that the PitPat app may hold the connection); treadmill not answering. |
| R-13 | **Manage the connection** from the app: Connect, Disconnect, and Forget Treadmill (clears the remembered treadmill so the next connect scans again). |
| R-14 | **Animated walker.** The app shows a small animated figure on a treadmill belt that shows the state at a glance: greyed out and still when not connected; standing and impatiently tapping a foot when stopped; standing still when paused; walking while the belt moves, with faster steps as the speed rises, changing smoothly into a jog near the top speed. The belt moves with the speed. With Reduce Motion on, the figure shows a still pose for the state. VoiceOver describes the state. |

## Non-functional requirements

| ID | Requirement |
|----|-------------|
| R-20 | iOS 18.0 or later. Runs on iPhone (portrait) and iPad. |
| R-21 | No network access, accounts or analytics. No data leaves the device. The only permission asked for is Bluetooth. |
| R-22 | Accessibility: every icon-only button has a spoken label (Slower, Faster, Start, Stop). |
| R-23 | Buildable without a Mac: GitHub Actions compiles the app and runs the automated tests on every change to `ios/`, and can upload a signed build to TestFlight on request. |
| R-24 | Reproducible: the app, project file, icon and CI can be regenerated from this spec and `implementation.md`. Generated files (the `.xcodeproj`) are not committed. |
| R-25 | Uses no encryption beyond the system's (so the App Store export-compliance question is answered "no" in the build). |

## Out of scope (for now)

- A Pause button (the protocol supports pause; the app doesn't expose it).
- A Live Activity on the Lock Screen / Dynamic Island while walking.
- Saving walks to Apple Health.
- Speed controls in km/h, and more than one treadmill.
- Lock Screen (accessory) widget sizes other than the R-9 controls.
- Publishing on the App Store. Distribution is TestFlight internal testing or direct install from Xcode.

## Open questions

- **Top speed:** 3.8 mph (6.1 km/h) is assumed. Confirm the owner's model's real maximum.
- **Pause state:** what the belt does after a "paused" notification hasn't been observed; the app treats paused as not walking.
