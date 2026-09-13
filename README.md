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

## `epaper/` — M5Stack PaperColor firmware

Standalone firmware for an [M5Stack
PaperColor](https://docs.m5stack.com/en/core/PaperColor) (ESP32-S3 + 4"
color e-paper) that turns it into a dedicated physical remote — no phone,
laptop, or browser needed once it's flashed.

![E-paper display mockup](docs/epaper-mockup.png)
*(mockup of the display layout — swap in a real photo whenever you have one)*

The screen shows a big state icon — an outlined "?" when disconnected, a
filled red square when stopped, a filled green triangle plus the current
speed when going — sized to fill the display, since e-paper refreshes are
slow (up to ~30s for a full-quality clear) and redraws are deliberately
rationed to avoid wearing out the panel or draining the battery.

**Controls** (3 physical buttons, no touchscreen):

| Button | Action |
|---|---|
| **B** | Connect (if disconnected), otherwise step speed up: 0 → 1 → 1.5 → 2 mph |
| **C** | Stop |
| **A** (hold) | Disconnect |

**Build and flash** with [PlatformIO](https://platformio.org/):

```sh
cd epaper
pio run -t upload
pio device monitor    # debug logging, including a raw-speed test console
```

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
