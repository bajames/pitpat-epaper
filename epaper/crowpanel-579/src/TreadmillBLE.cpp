#include "TreadmillBLE.h"

void TreadmillBLE::ClientCallbacks::onDisconnect(NimBLEClient* client, int reason) {
  owner_->handleDisconnect();
}

void TreadmillBLE::begin() {
  NimBLEDevice::init("");
}

bool TreadmillBLE::scanAndConnect(uint32_t scanSeconds) {
  NimBLEScan* scan = NimBLEDevice::getScan();
  scan->setActiveScan(true);
  NimBLEScanResults results = scan->getResults(scanSeconds * 1000, false);
  Serial.printf("[Treadmill] scan found %d devices\n", results.getCount());

  const NimBLEAdvertisedDevice* target = nullptr;
  for (int i = 0; i < results.getCount(); i++) {
    const NimBLEAdvertisedDevice* device = results.getDevice(i);
    if (device->isAdvertisingService(NimBLEUUID(SERVICE_UUID))) {
      target = device;
      break;
    }
  }
  if (!target) {
    Serial.println("[Treadmill] no device advertising the treadmill service UUID");
    return false;
  }
  Serial.printf("[Treadmill] found target: %s\n", target->getAddress().toString().c_str());

  client_ = NimBLEDevice::createClient();
  client_->setClientCallbacks(&clientCallbacks_, false);

  if (!client_->connect(target)) {
    Serial.println("[Treadmill] GATT connect failed");
    NimBLEDevice::deleteClient(client_);
    client_ = nullptr;
    return false;
  }

  NimBLERemoteService* service = client_->getService(SERVICE_UUID);
  if (!service) {
    Serial.println("[Treadmill] service UUID not found after connecting");
    client_->disconnect();
    return false;
  }

  writeChar_ = service->getCharacteristic(WRITE_UUID);
  notifyChar_ = service->getCharacteristic(NOTIFY_UUID);
  if (!writeChar_ || !notifyChar_) {
    Serial.printf("[Treadmill] characteristics missing: write=%p notify=%p\n", writeChar_,
                  notifyChar_);
    client_->disconnect();
    return false;
  }
  Serial.printf("[Treadmill] write char canWrite=%d canWriteNoResp=%d; notify char canNotify=%d\n",
                writeChar_->canWrite(), writeChar_->canWriteNoResponse(),
                notifyChar_->canNotify());

  notifyChar_->subscribe(
      true,
      [this](NimBLERemoteCharacteristic* c, uint8_t* data, size_t len, bool isNotify) {
        handleNotification(c, data, len, isNotify);
      });

  connected_ = true;
  lastHeartbeatMs_ = millis();
  if (connCb_) connCb_(true);
  return true;
}

void TreadmillBLE::disconnect() {
  if (client_ && client_->isConnected()) {
    client_->disconnect();
  } else {
    handleDisconnect();
  }
}

void TreadmillBLE::handleDisconnect() {
  writeChar_ = nullptr;
  notifyChar_ = nullptr;
  connected_ = false;
  lastKnownState_ = TreadmillState::Stopped;
  if (connCb_) connCb_(false);
}

void TreadmillBLE::loop() {
  if (!connected_) return;
  unsigned long now = millis();
  if (now - lastHeartbeatMs_ >= HEARTBEAT_INTERVAL_MS) {
    lastHeartbeatMs_ = now;
    static const uint8_t heartbeat[] = {0x6a, 0x05, 0xfd, 0xf8, 0x43};
    if (writeChar_ && !writeChar_->writeValue(heartbeat, sizeof(heartbeat), true)) {
      Serial.println("[Treadmill] heartbeat write failed");
    }
  }
}

std::array<uint8_t, 23> TreadmillBLE::makePacket(uint8_t cmd, uint16_t speedUnits) {
  std::array<uint8_t, 23> arr{};
  arr[0] = 0x6a;
  arr[1] = 0x17;
  arr[6] = (speedUnits >> 8) & 0xff;
  arr[7] = speedUnits & 0xff;
  arr[12] = cmd & 0xf7;
  uint8_t checksum = 0;
  for (int i = 1; i <= 20; i++) checksum ^= arr[i];
  arr[21] = checksum;
  arr[22] = 0x43;
  return arr;
}

void TreadmillBLE::sendCommand(uint8_t cmd, uint16_t speedUnits) {
  if (!writeChar_) {
    Serial.println("[Treadmill] sendCommand: no write characteristic (not connected?)");
    return;
  }
  auto packet = makePacket(cmd, speedUnits);
  bool ok = writeChar_->writeValue(packet.data(), packet.size(), true);
  Serial.printf("[Treadmill] cmd=%u speed=%u write %s: ", cmd, speedUnits,
                ok ? "ok" : "FAILED");
  for (auto b : packet) Serial.printf("%02x ", b);
  Serial.println();
}

void TreadmillBLE::start(uint16_t speedUnits) {
  if (speedUnits == 0) speedUnits = lastSpeed_;
  lastSpeed_ = speedUnits;
  // The device's reported speed is not a real tachometer reading -- it just
  // echoes/ramps toward whatever raw value was last sent, regardless of the
  // belt's true physical speed. That means we have no reliable way to tell
  // whether the belt is already moving cleanly or stuck at its ~0.6 mph
  // floor (seen even when notifications already say "Running"). So rather
  // than trying to detect that, always kick to a known strong speed before
  // throttling down to a sub-floor-risk target.
  if (speedUnits < KICKSTART_UNITS) {
    Serial.println("[Treadmill] kicking before throttling to target");
    sendCommand(CMD_START, KICKSTART_UNITS);
    delay(KICKSTART_SETTLE_MS);
  }

  // The throttle-down command has been observed to get silently dropped
  // sometimes -- identical command, sent the same way, sometimes takes
  // effect immediately and sometimes doesn't. Verify via the echo and
  // retry rather than hoping one send works.
  for (uint8_t attempt = 0; attempt < MAX_THROTTLE_ATTEMPTS; attempt++) {
    sendCommand(CMD_START, speedUnits);
    delay(KICKSTART_SETTLE_MS);
    int diff = (int)reportedRawEcho_ - (int)speedUnits;
    if (diff < 0) diff = -diff;
    if (diff <= CONVERGENCE_TOLERANCE_UNITS) {
      Serial.printf("[Treadmill] throttle confirmed after %u attempt(s)\n", attempt + 1);
      return;
    }
  }
  Serial.println("[Treadmill] throttle NOT confirmed after max attempts -- device may be stuck");
}

void TreadmillBLE::setSpeed(uint16_t speedUnits) {
  lastSpeed_ = speedUnits;
  sendCommand(CMD_START, speedUnits);
}

void TreadmillBLE::pause() {
  sendCommand(CMD_PAUSE, lastSpeed_);
}

void TreadmillBLE::stop() {
  sendCommand(CMD_STOP, 0);
}

void TreadmillBLE::handleNotification(NimBLERemoteCharacteristic* c, uint8_t* data, size_t len,
                                       bool isNotify) {
  // Notifications arrive ~10x/sec; printing a full hex dump every time
  // overflows the USB CDC buffer and corrupts the log. Throttle to 1/sec.
  static unsigned long lastLogMs = 0;
  unsigned long now = millis();
  if (now - lastLogMs >= 1000) {
    lastLogMs = now;
    Serial.printf("[Treadmill] notify (%u bytes): ", (unsigned)len);
    for (size_t i = 0; i < len; i++) Serial.printf("%02x ", data[i]);
    Serial.println();
  }

  if (len < 27 || !statsCb_) return;

  auto u16 = [&](size_t off) -> uint16_t { return (data[off] << 8) | data[off + 1]; };
  auto u32 = [&](size_t off) -> uint32_t {
    return (uint32_t(data[off]) << 24) | (uint32_t(data[off + 1]) << 16) |
           (uint32_t(data[off + 2]) << 8) | uint32_t(data[off + 3]);
  };

  reportedRawEcho_ = u16(3);

  TreadmillStats stats;
  stats.speed = u16(3) / 1000.0f;
  stats.distance = u32(7) / 1000.0f;
  stats.steps = u32(14);
  stats.calories = (uint16_t(data[18]) << 8) | data[19];
  stats.durationSec = u32(20) / 1000;
  uint8_t flags = data[26];
  uint8_t runningState = flags & 24;
  stats.mph = (flags & 0x80) != 0;

  if (runningState == 24) stats.state = TreadmillState::Starting;
  else if (runningState == 8) stats.state = TreadmillState::Running;
  else if (runningState == 16) stats.state = TreadmillState::Paused;
  else stats.state = TreadmillState::Stopped;
  lastKnownState_ = stats.state;

  statsCb_(stats);
}
