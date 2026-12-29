# PitPat Remote (iPhone)

An iPhone app that controls a PitPat (Superun/Deerrun) walking treadmill directly over Bluetooth, plus:

- **Home Screen widget** (small and medium): current speed, time, distance and steps, with **− / Start·Stop / +** buttons.
- **Control Center / Lock Screen / Action button controls**: a Walk toggle, Faster and Slower.
- **Siri and Shortcuts**: "Start my walk with PitPat", "Stop my walk with PitPat", and a Set Speed action.

The app is specified in [`spec/`](spec/): [requirements](spec/requirements.md), [implementation](spec/implementation.md) and [verification](spec/verification.md). The code is produced from the spec, so change the spec first.

The Bluetooth protocol comes from [bajames/pitpat-epaper](https://github.com/bajames/pitpat-epaper), which builds on KeiranY/PitPat-WebBT. It includes the same workarounds: a 1-second heartbeat, a 2.0 mph kickstart for low starting speeds, and resending a speed command until the treadmill's echo confirms it.

## How the widget controls work

Widget and Control Center taps run App Intents that conform to `LiveActivityIntent`. iOS runs those in the **app's** process, starting it in the background if it isn't running. The app reconnects to the saved treadmill and sends the command, so you don't need to open it. The app has the `bluetooth-central` background mode. While you walk, the treadmill sends stats about 10 times a second, and each one also triggers the heartbeat, so the link stays up with the app in the background.

## Build and install

You need a Mac with Xcode 16 or later, and an iPhone on iOS 18 or later.

1. Install XcodeGen and generate the project:
   ```sh
   brew install xcodegen
   cd ios
   xcodegen
   open PitPatRemote.xcodeproj
   ```
2. In `project.yml` (then run `xcodegen` again), or in Xcode's Signing & Capabilities for **both** targets:
   - Set `BUNDLE_PREFIX` to something unique, e.g. `com.yourname.pitpatremote`. The App Group becomes `group.<prefix>`.
   - Choose your Team.
3. Plug in your iPhone, choose it as the run destination, and press Run.
   - First run: on the iPhone, go to Settings → General → VPN & Device Management and trust your developer certificate. Turn on Developer Mode if asked.
   - With a free Apple ID, the app stops opening after 7 days, and you run it from Xcode again. A paid developer account avoids that.
4. Open the app and allow Bluetooth. It finds the treadmill on its own (it scans for the PitPat service) and remembers it.
   **Force-quit the official PitPat app first.** The treadmill accepts only one connection at a time.
5. Add the controls:
   - Home Screen: touch and hold → Edit → Add Widget → PitPat.
   - Control Center: swipe down → touch and hold → Add a Control → PitPat.
   - Lock Screen buttons: touch and hold the Lock Screen → Customize → Lock Screen → tap a bottom button.

## Cloud builds and TestFlight (no Mac needed)

`.github/workflows/ios.yml` compiles the app on GitHub's macOS runners on every push that changes `ios/`.

To send a build to TestFlight from GitHub:
1. Join the Apple Developer Program.
2. In App Store Connect → Apps → **+ New App**: platform iOS, any name, and a bundle ID such as `com.yourname.pitpatremote`. Register that ID first if needed, at developer.apple.com → Identifiers.
3. In App Store Connect → Users and Access → Integrations → **App Store Connect API**, create a **Team key** with the **Admin** role (needed so the build can create its own signing certificate). Download the `.p8` file; it can only be downloaded once.
4. In the GitHub repo → Settings → Secrets and variables → Actions:
   - Variables: `APPLE_TEAM_ID` (developer.apple.com → Membership) and `BUNDLE_PREFIX` (the bundle ID from step 2)
   - Secrets: `ASC_KEY_ID`, `ASC_ISSUER_ID` (both shown on the API keys page), and `ASC_KEY_P8` (the whole text of the `.p8` file)
5. Actions → **iOS app** → Run workflow → tick **Upload to TestFlight**.
6. After Apple finishes processing (usually 5–30 minutes), add yourself under TestFlight → Internal Testing, then install the app from the TestFlight app on your iPhone.

## Tuning

In `Shared/PitPatProtocol.swift`: `minMph`, `maxMph` (3.8 by default; change it if your model goes faster), and `stepMph` (0.2 per tap).

## Known limits

- Not tested on a treadmill yet: see the status table in `spec/verification.md`.
- If you force-quit the PitPat Remote app from the app switcher, iOS won't relaunch it in the background for Bluetooth. Widget taps still launch it through the intents, but the first tap takes a few seconds to connect.
- The speed the treadmill reports is an echo of the last command, not a real belt reading (see the original repo's notes).
