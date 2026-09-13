// PitPat treadmill BLE protocol, per KeiranY/PitPat-WebBT (public domain).
// Verify against the real device before trusting blindly — see README notes
// in the plan about checking GATT UUIDs with nRF Connect first.

const SERVICE_UUID = '0000fba0-0000-1000-8000-00805f9b34fb';
const WRITE_CHAR_UUID = '0000fba1-0000-1000-8000-00805f9b34fb';
const NOTIFY_CHAR_UUID = '0000fba2-0000-1000-8000-00805f9b34fb';

const CMD = { STOP: 0, PAUSE: 2, START: 4 };
const HEARTBEAT = new Uint8Array([0x6a, 0x05, 0xfd, 0xf8, 0x43]);
const HEARTBEAT_INTERVAL_MS = 1000;

export class Treadmill extends EventTarget {
  constructor() {
    super();
    this.device = null;
    this.writeChar = null;
    this.notifyChar = null;
    this.heartbeatTimer = null;
    this.lastSpeed = 1000; // 1.0 kph, in protocol units of 0.001
  }

  get connected() {
    return !!(this.device && this.device.gatt && this.device.gatt.connected);
  }

  async connect() {
    this.device = await navigator.bluetooth.requestDevice({
      filters: [{ services: [SERVICE_UUID] }],
    });
    this.device.addEventListener('gattserverdisconnected', () => this._handleDisconnect());

    const server = await this.device.gatt.connect();
    const service = await server.getPrimaryService(SERVICE_UUID);
    this.writeChar = await service.getCharacteristic(WRITE_CHAR_UUID);
    this.notifyChar = await service.getCharacteristic(NOTIFY_CHAR_UUID);

    await this.notifyChar.startNotifications();
    this.notifyChar.addEventListener('characteristicvaluechanged', (event) =>
      this._handleNotification(event)
    );

    this._startHeartbeat();
    this._emitConnectionChange(true);
  }

  disconnect() {
    this._stopHeartbeat();
    if (this.connected) {
      this.device.gatt.disconnect();
    } else {
      this._handleDisconnect();
    }
  }

  async start(speed = this.lastSpeed) {
    this.lastSpeed = speed;
    await this._writeRaw(this._makePacket(CMD.START, speed));
  }

  async setSpeed(speed) {
    this.lastSpeed = speed;
    await this._writeRaw(this._makePacket(CMD.START, speed));
  }

  async pause() {
    await this._writeRaw(this._makePacket(CMD.PAUSE, this.lastSpeed));
  }

  async stop() {
    await this._writeRaw(this._makePacket(CMD.STOP, 0));
  }

  _handleDisconnect() {
    this._stopHeartbeat();
    this.writeChar = null;
    this.notifyChar = null;
    this._emitConnectionChange(false);
  }

  _emitConnectionChange(connected) {
    this.dispatchEvent(new CustomEvent('connectionchange', { detail: { connected } }));
  }

  _startHeartbeat() {
    this._stopHeartbeat();
    this.heartbeatTimer = setInterval(() => {
      this._writeRaw(HEARTBEAT).catch(() => {});
    }, HEARTBEAT_INTERVAL_MS);
  }

  _stopHeartbeat() {
    if (this.heartbeatTimer) {
      clearInterval(this.heartbeatTimer);
      this.heartbeatTimer = null;
    }
  }

  _makePacket(cmd, speed) {
    const arr = new Uint8Array(23);
    arr[0] = 0x6a;
    arr[1] = 0x17;
    arr[6] = (speed >> 8) & 0xff;
    arr[7] = speed & 0xff;
    arr[12] = cmd & 0xf7;
    let checksum = 0;
    for (let i = 1; i <= 20; i++) checksum ^= arr[i];
    arr[21] = checksum;
    arr[22] = 0x43;
    return arr;
  }

  async _writeRaw(bytes) {
    if (!this.writeChar) throw new Error('Not connected');
    await this.writeChar.writeValue(bytes);
  }

  _handleNotification(event) {
    const value = event.target.value; // DataView
    const hex = Array.from(new Uint8Array(value.buffer))
      .map((b) => b.toString(16).padStart(2, '0'))
      .join(' ');

    if (value.byteLength < 27) {
      this.dispatchEvent(new CustomEvent('rawpacket', { detail: { hex, short: true } }));
      return;
    }

    const speed = value.getUint16(3, false) / 1000;
    const distance = value.getUint32(7, false) / 1000;
    const steps = value.getUint32(14, false);
    const calories = (value.getUint8(18) << 8) | value.getUint8(19);
    const duration = value.getUint32(20, false) / 1000;
    const flags = value.getUint8(26);
    const runningState = flags & 24;
    const mph = (flags & 0x80) !== 0;

    let state = 'stopped';
    if (runningState === 24) state = 'starting';
    else if (runningState === 8) state = 'running';
    else if (runningState === 16) state = 'paused';

    this.dispatchEvent(
      new CustomEvent('stats', {
        detail: { speed, distance, steps, calories, duration, state, unit: mph ? 'mph' : 'kph' },
      })
    );
    this.dispatchEvent(new CustomEvent('rawpacket', { detail: { hex, short: false } }));
  }
}
