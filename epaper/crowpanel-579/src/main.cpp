#include <Arduino.h>
#include <SPI.h>
#include <GxEPD2_BW.h>
#include <Fonts/FreeSansBold9pt7b.h>
#include <Fonts/FreeSans12pt7b.h>
#include <Fonts/FreeSansBold24pt7b.h>
#include "TreadmillBLE.h"

// Elecrow CrowPanel ESP32 E-Paper HMI 5.79" (272x792, 2x SSD1683,
// monochrome). Pins are from the official factory source (spi.h /
// main.ino) in Elecrow-RD's GitHub repo -- there's no public datasheet
// pinout table, so these were pulled directly from vendor example code:
//   https://github.com/Elecrow-RD/CrowPanel-ESP32-5.79-E-paper-HMI-Display-with-272-792
static const int PIN_EPD_SCK = 12;
static const int PIN_EPD_MOSI = 11;
static const int PIN_EPD_CS = 45;
static const int PIN_EPD_DC = 46;
static const int PIN_EPD_RST = 47;
static const int PIN_EPD_BUSY = 48;
static const int PIN_PWR_EN1 = 7;   // both must be driven HIGH to power the panel
static const int PIN_PWR_EN2 = 42;

// Five physical inputs: a rotary knob (rotate + push-click) plus Home and
// Back buttons. Plain GPIOs, active LOW -- the board has external
// pull-ups, so no INPUT_PULLUP needed (matches vendor example code).
static const int PIN_HOME = 2;
static const int PIN_BACK = 1;
static const int PIN_PRV = 6;   // rotary counter-clockwise
static const int PIN_NEXT = 4;  // rotary clockwise
static const int PIN_OK = 5;    // rotary push/click

GxEPD2_BW<GxEPD2_579_GDEY0579T93, GxEPD2_579_GDEY0579T93::HEIGHT> display(
    GxEPD2_579_GDEY0579T93(PIN_EPD_CS, PIN_EPD_DC, PIN_EPD_RST, PIN_EPD_BUSY));

static TreadmillBLE treadmill;

static portMUX_TYPE statsMux = portMUX_INITIALIZER_UNLOCKED;
static TreadmillStats sharedStats;
static volatile bool statsDirty = false;
static volatile bool connected = false;

static const float MPH_TO_KPH = 1.60934f;
static uint16_t mphToUnits(uint8_t mph) {
  return (uint16_t)lroundf(mph * MPH_TO_KPH * 1000.0f);
}
// Calibrated against a real PitPat treadmill using the companion PaperColor
// firmware (epaper/papercolor) -- see that project's main.cpp for the full
// story. Short version: the outgoing command field is in kph while the
// treadmill displays mph, AND there's a genuine ~0.6 mph minimum-speed
// floor below which the motor won't reliably run, so plain mph*1.60934
// math alone isn't enough at the low end. 1700/2430 were the empirically
// verified raw values for ~1.1/~1.5 mph on that unit -- re-verify with the
// serial debug console below (type a raw number + enter while connected)
// if your treadmill behaves differently.
static const uint16_t SPEED_LEVELS[] = {0, 1700, 2430, mphToUnits(2)};
static const char* LEVEL_LABELS[] = {"0", "1", "1.5", "2"};
static const uint8_t MAX_SPEED_LEVEL = 3;
static uint8_t currentLevel = 0;

// This board has no framework button class (unlike M5Unified on the
// PaperColor build) -- these are plain GPIOs, so debounce and click/hold
// edge-detection by hand.
struct Btn {
  int pin = -1;
  bool stableState = false;  // true = pressed
  bool lastRaw = false;
  unsigned long lastChangeMs = 0;
  unsigned long pressedAtMs = 0;
  bool pendingClick = false;
  bool holdFired = false;

  void begin(int p) {
    pin = p;
    pinMode(pin, INPUT);
  }

  void update() {
    bool raw = digitalRead(pin) == LOW;
    unsigned long now = millis();
    if (raw != lastRaw) {
      lastRaw = raw;
      lastChangeMs = now;
    }
    if (now - lastChangeMs > 30 && raw != stableState) {
      stableState = raw;
      if (stableState) {
        pressedAtMs = now;
        holdFired = false;
        pendingClick = true;
      }
    }
  }

  bool wasClicked() {
    bool r = pendingClick;
    pendingClick = false;
    return r;
  }

  bool wasHold(unsigned long ms = 600) {
    if (stableState && !holdFired && millis() - pressedAtMs >= ms) {
      holdFired = true;
      pendingClick = false;  // don't also fire a click for the same press
      return true;
    }
    return false;
  }
};

static Btn btnHome, btnBack, btnPrv, btnNext, btnOk;

static unsigned long lastDrawMs = 0;
static bool redrawPending = false;
static unsigned long redrawRequestMs = 0;
static const unsigned long REDRAW_DEBOUNCE_MS = 250;
// This panel is monochrome-only, with a ~450ms fast partial refresh (vs.
// the PaperColor's color panel, which can take up to ~30s) -- so updates
// don't need to be rationed nearly as aggressively.
static const unsigned long STATS_REDRAW_INTERVAL_MS = 5000;
static const uint8_t FULL_REFRESH_EVERY_N = 10;
static uint8_t partialRefreshCount = 0;

static void requestRedraw() {
  redrawPending = true;
  redrawRequestMs = millis();
}

static void drawCentered(const GFXfont* font, const char* text, int16_t cx, int16_t cy) {
  display.setFont(font);
  int16_t x1, y1;
  uint16_t w, h;
  display.getTextBounds(text, 0, 0, &x1, &y1, &w, &h);
  display.setCursor(cx - w / 2 - x1, cy - h / 2 - y1);
  display.print(text);
}

// Big centered icon: outlined "?" circle (disconnected), filled square
// (stopped), or filled triangle (going). No color on this panel, so shape
// carries the meaning instead of red/green like on the PaperColor build.
static void drawStateIcon(int cx, int cy, int r, bool isConnected, bool go) {
  if (!isConnected) {
    display.drawCircle(cx, cy, r, GxEPD_BLACK);
    display.drawCircle(cx, cy, r - 2, GxEPD_BLACK);
    drawCentered(&FreeSansBold24pt7b, "?", cx, cy);
    return;
  }
  if (go) {
    display.fillTriangle(cx - r, cy - r, cx - r, cy + r, cx + r, cy, GxEPD_BLACK);
  } else {
    display.fillRect(cx - r, cy - r, r * 2, r * 2, GxEPD_BLACK);
  }
}

static void drawScreen(bool forceFullRefresh) {
  TreadmillStats stats;
  bool isConnected;
  portENTER_CRITICAL(&statsMux);
  stats = sharedStats;
  portEXIT_CRITICAL(&statsMux);
  isConnected = connected;

  bool go = isConnected &&
            (stats.state == TreadmillState::Running || stats.state == TreadmillState::Starting);

  bool doFull = forceFullRefresh || (partialRefreshCount >= FULL_REFRESH_EVERY_N);
  partialRefreshCount = doFull ? 0 : partialRefreshCount + 1;

  int w = display.width();
  int h = display.height();

  if (doFull) {
    display.setFullWindow();
  } else {
    display.setPartialWindow(0, 0, w, h);
  }

  display.firstPage();
  do {
    display.fillScreen(GxEPD_WHITE);
    display.setTextColor(GxEPD_BLACK);

    display.setFont(&FreeSansBold9pt7b);
    display.setCursor(10, 22);
    display.print("PitPat Treadmill");

    int dotX = w - 20, dotY = 16, dotR = 8;
    if (isConnected) display.fillCircle(dotX, dotY, dotR, GxEPD_BLACK);
    else display.drawCircle(dotX, dotY, dotR, GxEPD_BLACK);

    int iconR = h / 4;
    int iconCx = w / 5;
    int cy = h / 2 + 12;
    drawStateIcon(iconCx, cy, iconR, isConnected, go);

    int numCx = (w * 2) / 3;
    if (go) {
      drawCentered(&FreeSansBold24pt7b, LEVEL_LABELS[currentLevel], numCx, cy - 20);
      drawCentered(&FreeSans12pt7b, "mph", numCx, cy + 55);
    } else {
      drawCentered(&FreeSans12pt7b, isConnected ? "STOPPED" : "DISCONNECTED", numCx, cy);
    }

    drawCentered(&FreeSansBold9pt7b,
                 "OK/Home: go   Back: stop   Prv/Next: speed   (hold Home: disconnect)", w / 2,
                 h - 12);
  } while (display.nextPage());

  lastDrawMs = millis();
}

void setup() {
  Serial.begin(115200);
  delay(200);
  Serial.println("[CrowPanel] booted");

  pinMode(PIN_PWR_EN1, OUTPUT);
  digitalWrite(PIN_PWR_EN1, HIGH);
  pinMode(PIN_PWR_EN2, OUTPUT);
  digitalWrite(PIN_PWR_EN2, HIGH);
  delay(100);  // let the panel's power rail settle before talking SPI to it

  SPI.begin(PIN_EPD_SCK, /*MISO=*/-1, PIN_EPD_MOSI, PIN_EPD_CS);
  display.init(115200, true, 10, false);
  display.setRotation(0);  // adjust if the panel ends up mounted upside down

  btnHome.begin(PIN_HOME);
  btnBack.begin(PIN_BACK);
  btnPrv.begin(PIN_PRV);
  btnNext.begin(PIN_NEXT);
  btnOk.begin(PIN_OK);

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
}

void loop() {
  btnHome.update();
  btnBack.update();
  btnPrv.update();
  btnNext.update();
  btnOk.update();
  treadmill.loop();

  static unsigned long lastHeartbeatMs = 0;
  if (millis() - lastHeartbeatMs > 2000) {
    lastHeartbeatMs = millis();
    Serial.printf("[CrowPanel] alive t=%lu connected=%d level=%d reportedSpeed=%.3f state=%d\n",
                  millis(), connected, currentLevel, sharedStats.speed, (int)sharedStats.state);
  }

  // Debug: type a raw protocol speed value (e.g. "1800") + enter to send it
  // directly, bypassing the fixed speed levels. Used to calibrate the real
  // command<->physical-speed relationship -- see the note above
  // SPEED_LEVELS.
  static String serialLine;
  while (Serial.available()) {
    char c = (char)Serial.read();
    if (c == '\n' || c == '\r') {
      if (serialLine.length() > 0) {
        long raw = serialLine.toInt();
        serialLine = "";
        if (connected && raw >= 0 && raw <= 65535) {
          Serial.printf("[CrowPanel] debug: sending raw speed %ld\n", raw);
          treadmill.start((uint16_t)raw);
        } else {
          Serial.println("[CrowPanel] debug: not connected, or value out of range");
        }
      }
    } else {
      serialLine += c;
    }
  }

  bool homeClicked = btnHome.wasClicked();
  bool homeHeld = btnHome.wasHold();
  bool backClicked = btnBack.wasClicked();
  bool okClicked = btnOk.wasClicked();
  bool nextClicked = btnNext.wasClicked();
  bool prvClicked = btnPrv.wasClicked();

  if (homeHeld && connected) {
    treadmill.disconnect();
    currentLevel = 0;
    requestRedraw();
  } else if (homeClicked || okClicked) {
    if (!connected) {
      treadmill.scanAndConnect(5);  // blocking; screen updates once after it resolves
    } else {
      if (currentLevel == 0) currentLevel = 1;
      treadmill.start(SPEED_LEVELS[currentLevel]);
    }
    requestRedraw();
  }

  if (backClicked && connected) {
    currentLevel = 0;
    treadmill.stop();
    requestRedraw();
  }

  if (nextClicked && connected) {
    currentLevel = min<uint8_t>(MAX_SPEED_LEVEL, currentLevel + 1);
    treadmill.start(SPEED_LEVELS[currentLevel]);
    requestRedraw();
  }

  // Unlike the 3-button PaperColor build, this board has a dedicated
  // "down" input (rotary counter-clockwise), so speed-down is available
  // here.
  if (prvClicked && connected && currentLevel > 0) {
    currentLevel--;
    if (currentLevel == 0) {
      treadmill.stop();
    } else {
      treadmill.start(SPEED_LEVELS[currentLevel]);
    }
    requestRedraw();
  }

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
