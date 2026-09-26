#pragma once

#include <Arduino.h>
#include <NimBLEDevice.h>
#include <array>
#include <functional>

// PitPat treadmill BLE protocol, ported from the web app's treadmill.js
// (itself adapted from KeiranY/PitPat-WebBT, public domain). Verify the
// UUIDs and byte layout against the real device before trusting them.

enum class TreadmillState { Stopped, Starting, Running, Paused };

struct TreadmillStats {
  float speed = 0;        // in reported unit (kph or mph)
  float distance = 0;
  uint32_t steps = 0;
  uint16_t calories = 0;
  uint32_t durationSec = 0;
  TreadmillState state = TreadmillState::Stopped;
  bool mph = false;
};

class TreadmillBLE {
 public:
  using StatsCallback = std::function<void(const TreadmillStats&)>;
  using ConnectionCallback = std::function<void(bool connected)>;

  void begin();

  // Blocking scan for a device advertising the treadmill's service UUID,
  // then connect and subscribe to stats notifications. Returns false on
  // timeout or failure.
  bool scanAndConnect(uint32_t scanSeconds = 5);

  void disconnect();
  bool isConnected() const { return connected_; }

  // Call frequently from loop(); sends the periodic keep-alive heartbeat.
  void loop();

  void start(uint16_t speedUnits = 0);
  void setSpeed(uint16_t speedUnits);
  void pause();
  void stop();

  uint16_t lastSpeed() const { return lastSpeed_; }

  void onStats(StatsCallback cb) { statsCb_ = cb; }
  void onConnectionChange(ConnectionCallback cb) { connCb_ = cb; }

 private:
  static constexpr const char* SERVICE_UUID = "0000fba0-0000-1000-8000-00805f9b34fb";
  static constexpr const char* WRITE_UUID = "0000fba1-0000-1000-8000-00805f9b34fb";
  static constexpr const char* NOTIFY_UUID = "0000fba2-0000-1000-8000-00805f9b34fb";
  static constexpr uint32_t HEARTBEAT_INTERVAL_MS = 1000;
  // A low target commanded directly from a dead stop gets stuck near a
  // ~0.6 mph floor (static friction); the same target reaches its real
  // speed if sent while already moving. So a cold start kicks to a known
  // strong speed first, then throttles down to the actual target once the
  // belt is moving. 3219 = confirmed-accurate 2.0 mph (mph * 1.60934 * 1000).
  static constexpr uint16_t KICKSTART_UNITS = 3219;
  static constexpr uint32_t KICKSTART_SETTLE_MS = 800;
  // The throttle-down command has been observed to be silently dropped by
  // the device sometimes (identical command, sent the same way, sometimes
  // takes effect immediately and sometimes doesn't) -- genuine flakiness,
  // not something we can prevent. So verify it actually landed via the
  // notification echo, and resend if not, instead of hoping one send works.
  static constexpr uint8_t MAX_THROTTLE_ATTEMPTS = 4;
  static constexpr uint16_t CONVERGENCE_TOLERANCE_UNITS = 50;

  enum Cmd : uint8_t { CMD_STOP = 0, CMD_PAUSE = 2, CMD_START = 4 };

  class ClientCallbacks : public NimBLEClientCallbacks {
   public:
    explicit ClientCallbacks(TreadmillBLE* owner) : owner_(owner) {}
    void onDisconnect(NimBLEClient* client, int reason) override;

   private:
    TreadmillBLE* owner_;
  };

  NimBLEClient* client_ = nullptr;
  NimBLERemoteCharacteristic* writeChar_ = nullptr;
  NimBLERemoteCharacteristic* notifyChar_ = nullptr;
  bool connected_ = false;
  uint16_t lastSpeed_ = 1000;  // protocol units of 0.001; 1.0 kph default
  unsigned long lastHeartbeatMs_ = 0;
  TreadmillState lastKnownState_ = TreadmillState::Stopped;
  volatile uint16_t reportedRawEcho_ = 0;  // raw units, from notifications; see .cpp for caveats
  ClientCallbacks clientCallbacks_{this};

  StatsCallback statsCb_;
  ConnectionCallback connCb_;

  static std::array<uint8_t, 23> makePacket(uint8_t cmd, uint16_t speedUnits);
  void sendCommand(uint8_t cmd, uint16_t speedUnits);
  void handleNotification(NimBLERemoteCharacteristic* c, uint8_t* data, size_t len, bool isNotify);
  void handleDisconnect();
};
