# PitPat Treadmill Control

Two apps for controlling a PitPat (and similarly-badged Superun/Deerrun)
under-desk treadmill directly over Bluetooth Low Energy, bypassing the PitPat
phone app entirely.

The treadmill's BLE protocol is proprietary and undocumented by the
manufacturer, so both apps talk to it using a protocol reverse-engineered by
the open-source community — see [Protocol](#protocol) below.

## `web/` — browser control panel

A static, no-backend web page using the [Web Bluetooth
API](https://developer.chrome.com/docs/capabilities/bluetooth). Connect,
start/pause/stop, adjust speed, and see live stats (speed, distance,
duration, steps, calories).

![Web app screenshot](docs/web-app.png)

**Requirements:** Chrome, Edge, or another browser with Web Bluetooth
support, on desktop or Android. **Not supported on iOS/macOS Safari** — Web
Bluetooth isn't implemented there.

**Run it:**

```sh
cd web
python3 -m http.server 8080
```

Then open `http://localhost:8080` in Chrome. Web Bluetooth requires a secure
context (`https://` or `localhost`), so it won't work opened directly from a
`file://` URL.

## `epaper/` — standalone e-paper remotes

Firmware that turns an ESP32 e-paper board into a dedicated physical
remote — no phone, laptop, or browser needed once it's flashed. Two boards
are supported so far, each its own PlatformIO project sharing the same
`TreadmillBLE` protocol implementation:

| | `epaper/papercolor/` | `epaper/crowpanel-579/` |
|---|---|---|
| Board | [M5Stack PaperColor](https://docs.m5stack.com/en/core/PaperColor) | [Elecrow CrowPanel ESP32 E-Paper HMI 5.79"](https://github.com/Elecrow-RD/CrowPanel-ESP32-5.79-E-paper-HMI-Display-with-272-792) |
| Display | 4", 600×400, 6-color Spectra | 5.79", 792×272, monochrome |
| Refresh | slow (up to ~30s full-quality) | fast (~450ms partial) |
| Input | 3 buttons | Home/Back buttons + rotary knob (rotate + click) |
| Graphics lib | M5GFX / M5Unified | GxEPD2 |

Both show the same big state icon — an outlined "?" when disconnected, a
filled square when stopped, a filled triangle plus the current speed when
going (red/green on the PaperColor's color panel, plain black on the
CrowPanel's monochrome one) — sized to fill the display, since e-paper
redraws are deliberately rationed to avoid wearing out the panel or
draining the battery, especially on the much slower color unit.

![E-paper display mockup](docs/epaper-mockup.png)
*(mockup of the display layout — swap in a real photo whenever you have one)*

**PaperColor controls** (3 physical buttons, no touchscreen):

| Button | Action |
|---|---|
| **B** | Connect (if disconnected), otherwise step speed up: 0 → 1 → 1.5 → 2 mph |
| **C** | Stop |
| **A** (hold) | Disconnect |

**CrowPanel controls** (Home/Back buttons + rotary knob):

| Input | Action |
|---|---|
| **Home** / **OK** (rotary click) | Connect (if disconnected), otherwise go at the current level |
| **Back** | Stop |
| **Next** (rotary clockwise) | Speed up: 0 → 1 → 1.5 → 2 mph |
| **Prv** (rotary counter-clockwise) | Speed down |
| **Home** (hold) | Disconnect |

(The CrowPanel has a dedicated speed-down input, unlike the 3-button
PaperColor, which only cycles upward.)

**Build and flash** with [PlatformIO](https://platformio.org/), from
whichever board's directory:

```sh
cd epaper/papercolor        # or epaper/crowpanel-579
pio run -t upload
pio device monitor    # debug logging, including a raw-speed test console
```

## `ios/` — iPhone app

A native iPhone app with a Home Screen widget, Control Center / Lock Screen
controls and Siri shortcuts. It's built from the specification in
[`ios/spec/`](ios/spec/); see [`ios/README.md`](ios/README.md) to build it or
install it through TestFlight.

## Protocol

Both apps target the same GATT service:

- Service: `0000fba0-0000-1000-8000-00805f9b34fb`
- Write (commands): `0000fba1-0000-1000-8000-00805f9b34fb`
- Notify (stats): `0000fba2-0000-1000-8000-00805f9b34fb`

Protocol groundwork comes from
[KeiranY/PitPat-WebBT](https://github.com/KeiranY/PitPat-WebBT) (public
domain). Notes from getting it working on real hardware, in case you're
adapting this for a different unit:

- The notification's speed field is in mph, but the *outgoing* set-speed
  command is in native kph — convert mph → kph before sending, or a "1.0
  mph" request only produces ~0.6 mph.
- There's a real minimum-speed floor (~0.6 mph) below which the motor won't
  reliably run; a low target sent directly can get stuck there even though
  it's a valid, achievable speed once the belt is already moving. The
  firmware works around this by "kickstarting" — briefly commanding a known
  strong speed, then throttling down to the real target.
- The same throttle-down command has been observed to occasionally get
  silently dropped by the device. The firmware verifies via the notification
  echo and retries.
- The notification's reported speed is not a true tachometer reading — it
  tracks whatever was last commanded, not the belt's real physical speed.
  Treat it as a command-acknowledgment signal, not a speed sensor.
