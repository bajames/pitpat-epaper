#include <M5Unified.h>
#include <utility/led/LED_Strip_Class.hpp>
#include <math.h>
#include "TreadmillBLE.h"

// Button layout (3 user buttons, no touchscreen):
//   BtnA long press  : disconnect (short press unused)
//   BtnB short press : go / speed up (0 -> 1 -> 1.5 -> 2 mph) (or: connect, if disconnected)
//   BtnC short press : stop
//
// Four speeds are used: 0 (stopped), ~1, ~1.5, and 2 mph.
//
// The SET-SPEED command's field is in native kph*1000 while the reported
// speed (and the treadmill's own display) is in mph, so commanding mph
// directly undershoots -- e.g. sending 1000 for "1.0 mph" actually only
// requests 1.0 kph (~0.6 mph). Converting mph -> kph (mphToUnits()) fixes
// this and was verified against the physical display: raw 3219 (2 mph
// target) reads exactly 2.0 mph, raw 2430 reads exactly 1.5 mph, and raw
// 1800/1700 both settle at 1.1 mph.
//
// However there's also a genuine hardware floor: raw values below ~1650-1700
// (i.e. targeting below ~1.05 mph) clamp hard to a fixed ~0.6 mph idle speed
// instead of the requested value -- true 1.0 mph is not achievable on this
// motor. 1700 was the lowest tested raw value that reliably cleared the
// floor (settles at 1.1 mph), so SPEED_LEVELS uses that directly instead of
// mphToUnits(1). If you have a different unit (kph display) or the floor
// moves, use the serial debug console (type a raw number + enter while
// connected) to re-probe, then update SPEED_LEVELS/LEVEL_LABELS accordingly.
//
// Display: 4" Spectra-6 color e-paper. Full-quality color refreshes take
// 15-30s, so we redraw with epd_fast for routine updates and only do a slow
// epd_quality full refresh occasionally to clear ghosting, per M5Stack's
// guidance for the PaperColor panel.

static TreadmillBLE treadmill;
static M5Canvas canvas(&M5.Display);

static portMUX_TYPE statsMux = portMUX_INITIALIZER_UNLOCKED;
static TreadmillStats sharedStats;
static volatile bool statsDirty = false;
static volatile bool connected = false;

static const float MPH_TO_KPH = 1.60934f;
static uint16_t mphToUnits(uint8_t mph) {
  return (uint16_t)lroundf(mph * MPH_TO_KPH * 1000.0f);
}
static const uint16_t SPEED_LEVELS[] = {0, 1700, 2430, mphToUnits(2)};  // protocol units; see note above
static const char* LEVEL_LABELS[] = {"0", "1", "1.5", "2"};
static const uint8_t MAX_SPEED_LEVEL = 3;
static uint8_t currentLevel = 0;  // our own intended level; do not derive this from the
                                   // device's reported speed (units differ, see above)

static unsigned long lastDrawMs = 0;
static uint8_t partialRefreshCount = 0;
static const uint8_t FULL_REFRESH_EVERY_N = 10;

// The e-paper panel is slow, so redraws are deliberately rationed:
//  - button presses coalesce into one redraw REDRAW_DEBOUNCE_MS after the
//    last press, instead of once per press
//  - routine stat updates only redraw once every STATS_REDRAW_INTERVAL_MS,
//    not on every BLE notification
static bool redrawPending = false;
static unsigned long redrawRequestMs = 0;
static const unsigned long REDRAW_DEBOUNCE_MS = 400;
static const unsigned long STATS_REDRAW_INTERVAL_MS = 15000;

static void requestRedraw() {
  redrawPending = true;
  redrawRequestMs = millis();
}

// PaperColor has two onboard RGB LEDs on G21. We flash them blue on every
// registered button press so there's instant feedback independent of the
// e-paper refresh, which can take up to ~30s and blocks the loop while it
// runs -- without this there's no way to tell a press was seen at all.
static bool ledReady = false;
static unsigned long ledOffAtMs = 0;
static const unsigned long LED_MIN_ON_MS = 200;

static void ledOn() {
  if (!ledReady) return;
  M5.Led.setColor(0, 0, 120, 255);
  M5.Led.setColor(1, 0, 120, 255);
  M5.Led.display();
  ledOffAtMs = millis() + LED_MIN_ON_MS;
}

static void ledOff() {
  if (!ledReady) return;
  M5.Led.setColor(0, 0, 0, 0);
  M5.Led.setColor(1, 0, 0, 0);
  M5.Led.display();
  ledOffAtMs = 0;
}

// Big centered icon: outlined "?" circle (disconnected), filled red square
// (stopped), or filled green triangle (going).
static void drawStateIcon(int cx, int cy, int r, bool isConnected, bool go) {
  if (!isConnected) {
    canvas.drawCircle(cx, cy, r, TFT_BLACK);
    canvas.drawCircle(cx, cy, r - 2, TFT_BLACK);
    canvas.setTextDatum(middle_center);
    canvas.setTextColor(TFT_BLACK);
    canvas.setTextSize(6);
    canvas.drawString("?", cx, cy);
    return;
  }
  if (go) {
    canvas.fillTriangle(cx - r, cy - r, cx - r, cy + r, cx + r, cy, TFT_GREEN);
  } else {
    canvas.fillRect(cx - r, cy - r, r * 2, r * 2, TFT_RED);
  }
}

void drawScreen(bool forceFullRefresh) {
  TreadmillStats stats;
  bool isConnected;
  portENTER_CRITICAL(&statsMux);
  stats = sharedStats;
  portEXIT_CRITICAL(&statsMux);
  isConnected = connected;

  bool doFull = forceFullRefresh || (partialRefreshCount >= FULL_REFRESH_EVERY_N);
  M5.Display.setEpdMode(doFull ? epd_mode_t::epd_quality : epd_mode_t::epd_fast);
  partialRefreshCount = doFull ? 0 : partialRefreshCount + 1;

  int w = canvas.width();
  int h = canvas.height();

  canvas.fillSprite(TFT_WHITE);

  // Top bar: title + connection dot.
  canvas.setTextDatum(top_left);
  canvas.setTextColor(TFT_BLACK);
  canvas.setTextSize(2);
  canvas.drawString("PitPat Treadmill", 10, 10);
  canvas.fillCircle(w - 20, 20, 8, isConnected ? TFT_GREEN : TFT_RED);

  bool go = isConnected &&
            (stats.state == TreadmillState::Running || stats.state == TreadmillState::Starting);

  int iconR = (int)(fmin(w, h) * 0.22f);
  int iconCx = (int)(w * 0.28f);
  int cy = (int)(h * 0.48f);
  drawStateIcon(iconCx, cy, iconR, isConnected, go);

  if (go) {
    // currentLevel (0/1/2), not stats.speed: the device's reported speed
    // field turns out to just echo/ramp toward whatever raw value we last
    // sent, not the true physical belt speed (verified empirically -- see
    // the calibration note above SPEED_LEVELS), so it's not a reliable
    // thing to display as "the speed".
    int numCx = (int)(w * 0.70f);

    canvas.setTextDatum(middle_center);
    canvas.setTextColor(TFT_BLACK);
    canvas.setTextSize((int)(iconR / 12));
    canvas.drawString(LEVEL_LABELS[currentLevel], numCx, cy - 10);
    canvas.setTextSize(3);
    canvas.drawString("mph", numCx, cy + iconR - 10);
  } else {
    canvas.setTextDatum(middle_center);
    canvas.setTextColor(TFT_BLACK);
    canvas.setTextSize(3);
    canvas.drawString(isConnected ? "STOPPED" : "DISCONNECTED", (int)(w * 0.70f), cy);
  }

  canvas.setTextDatum(bottom_center);
  canvas.setTextColor(TFT_BLACK);
  canvas.setTextSize(1);
  canvas.drawString("B: go / speed+   C: stop   (hold A: disconnect)", w / 2, h - 10);

  canvas.pushSprite(0, 0);
  lastDrawMs = millis();
  ledOff();  // refresh finished; LED had signaled "busy" since the triggering press
}

void setup() {
  // Set up the RGB LED bus before M5.begin(), in case the board's own init
  // sequence claims GPIO21 or an RMT channel for something else first.
  auto ledBus = std::make_shared<m5::LedBus_RMT>();
  auto ledBusCfg = ledBus->getConfig();
  ledBusCfg.pin_data = 21;  // PaperColor's two onboard RGB LEDs
  ledBus->setConfig(ledBusCfg);
  auto ledStrip = std::make_shared<m5::LED_Strip_Class>();
  auto ledStripCfg = ledStrip->getConfig();
  ledStripCfg.led_count = 2;
  ledStripCfg.byte_per_led = 3;
  ledStripCfg.color_order = m5::LED_Strip_Class::config_t::color_order_grb;
  ledStrip->setConfig(ledStripCfg);
  ledStrip->setBus(ledBus);
  M5.Led.setLedInstance(ledStrip);
  ledReady = M5.Led.begin();

  auto cfg = M5.config();
  cfg.serial_baudrate = 115200;  // M5.begin() only starts Serial if this is set
  // M5.begin() otherwise performs its own full-quality e-paper clear
  // synchronously (can take ~30s) before setup() even continues -- we do our
  // own full clear via drawScreen(true) below right after, so skip the
  // redundant one here. This was also the cause of the double-refresh seen
  // on every boot.
  cfg.clear_display = false;
  M5.begin(cfg);
  Serial.println("[PitPat] M5.begin() done");
  Serial.printf("[PitPat] LED begin() -> %s\n", ledReady ? "ok" : "FAILED");
  M5.Display.setRotation(1);  // landscape; adjust if buttons end up on the wrong edge
  canvas.setColorDepth(8);
  canvas.createSprite(M5.Display.width(), M5.Display.height());

  treadmill.begin();
  treadmill.onConnectionChange([](bool c) {
    connected = c;
    if (!c) currentLevel = 0;
  });
  treadmill.onStats([](const TreadmillStats& s) {
    portENTER_CRITICAL(&statsMux);
    sharedStats = s;
    statsDirty = true;
    portEXIT_CRITICAL(&statsMux);
  });

  drawScreen(true);

  // GPIOs can float for a moment before boot-time pull-ups settle, which can
  // register as a phantom click. Drain any button state that accumulated
  // during setup() before the main loop starts acting on presses.
  unsigned long settleUntil = millis() + 300;
  while (millis() < settleUntil) {
    M5.update();
    (void)M5.BtnA.wasClicked();
    (void)M5.BtnA.wasHold();
    (void)M5.BtnB.wasClicked();
    (void)M5.BtnC.wasClicked();
    (void)M5.BtnC.wasHold();
    delay(10);
  }
}

void loop() {
  M5.update();
  treadmill.loop();

  // Debug: type a raw protocol speed value (e.g. "1800") over serial + enter
  // to send it directly, bypassing the fixed 0/1/2mph button levels. Used to
  // calibrate the real command<->physical-speed relationship.
  static String serialLine;
  while (Serial.available()) {
    char c = (char)Serial.read();
    if (c == '\n' || c == '\r') {
      if (serialLine.length() > 0) {
        long raw = serialLine.toInt();
        serialLine = "";
        if (connected && raw >= 0 && raw <= 65535) {
          Serial.printf("[PitPat] debug: sending raw speed %ld\n", raw);
          treadmill.start((uint16_t)raw);
        } else {
          Serial.println("[PitPat] debug: not connected, or value out of range");
        }
      }
    } else {
      serialLine += c;
    }
  }

  static unsigned long lastHeartbeatMs = 0;
  if (millis() - lastHeartbeatMs > 2000) {
    lastHeartbeatMs = millis();
    Serial.printf(
        "[PitPat] alive t=%lu connected=%d level=%d ledReady=%d reportedSpeed=%.3f state=%d\n",
        millis(), connected, currentLevel, ledReady, sharedStats.speed, (int)sharedStats.state);
  }

  bool aHeld = M5.BtnA.wasHold();
  bool bClicked = M5.BtnB.wasClicked();
  bool cClicked = M5.BtnC.wasClicked();

  if (aHeld || bClicked || cClicked) ledOn();  // instant feedback that a press was seen at all

  if (aHeld && connected) {
    treadmill.disconnect();
    currentLevel = 0;
    requestRedraw();
  }

  if (bClicked) {
    if (!connected) {
      treadmill.scanAndConnect(5);  // blocking; screen updates once after it resolves
    } else {
      currentLevel = min<uint8_t>(MAX_SPEED_LEVEL, currentLevel + 1);
      treadmill.start(SPEED_LEVELS[currentLevel]);
    }
    requestRedraw();
  }

  if (cClicked && connected) {
    currentLevel = 0;
    treadmill.stop();
    requestRedraw();
  }

  if (ledOffAtMs && millis() >= ledOffAtMs) ledOff();  // fallback for presses with no redraw

  // Coalesce rapid button presses into a single redraw, and only fall back
  // to the slow periodic stats redraw once nothing else is pending.
  if (redrawPending && millis() - redrawRequestMs >= REDRAW_DEBOUNCE_MS) {
    redrawPending = false;
    statsDirty = false;
    drawScreen(false);
  } else if (!redrawPending && statsDirty && millis() - lastDrawMs >= STATS_REDRAW_INTERVAL_MS) {
    statsDirty = false;
    drawScreen(false);
  }

  delay(20);
}
