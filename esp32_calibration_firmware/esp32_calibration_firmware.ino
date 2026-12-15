/*
 * Vendroid Calibration - ESP32 Dual-Link Firmware (BLE NUS + USB Serial)
 * Implements the full JSON protocol in PLAN.md:
 *   - BLE Nordic UART Service (NUS) + USB Serial (115200 8N1) simultaneously
 *   - Non-volatile NVS storage (Preferences) for tray count, padding & points
 *   - Non-blocking jog, goto, test, save_point, save_settings, stop, ping
 *   - Heartbeat / disconnect auto-stop watchdog + pickup_floor < pickup_ceil check
 *
 * Open this folder in Arduino IDE (or compile with arduino-cli for esp32:esp32)
 * to flash onto any ESP32 board.
 */

#include <Arduino.h>
#include <BLE.h>
#include <Preferences.h>
#include <math.h>
#include <stdarg.h>
#include <stdlib.h>
#include <string.h>

// -----------------------------------------------------------------------------
// Hardware & Machine Configuration (Customize pins & limits for your machine)
// -----------------------------------------------------------------------------
static const char* DEVICE_NAME = "Vendroid Controller";
static const char* MACHINE_UNIT = "mm";
static const double LIMIT_X_MAX = 600.0;
static const double LIMIT_Y_MAX = 900.0;
static const double STEP_SMALL = 1.0;
static const double STEP_MEDIUM = 5.0;
static const double STEP_BIG = 20.0;

static const int MAX_TRAYS = 48;
static const int LED_PIN = 2;

// Timing (milliseconds)
static const unsigned long JOG_STEP_MS = 120;
static const unsigned long GOTO_MOVE_MS = 220;
static const unsigned long TEST_TRAY_MS = 450;
static const unsigned long HEARTBEAT_TIMEOUT_MS = 15000;

// Nordic UART Service (NUS) UUIDs expected by the Vendroid Calibration app
static const BLEUUID NUS_SERVICE_UUID("6e400001-b5a3-f393-e0a9-e50e24dcca9e");
static const BLEUUID NUS_RX_UUID("6e400002-b5a3-f393-e0a9-e50e24dcca9e");
static const BLEUUID NUS_TX_UUID("6e400003-b5a3-f393-e0a9-e50e24dcca9e");

// -----------------------------------------------------------------------------
// Machine State & NVS Persistence
// -----------------------------------------------------------------------------
struct SavedPoint {
  bool set;
  double x;
  double y;
};

static Preferences prefs;

static int trayCount = 1;
static double paddingVal = 5.0;
static double curX = 0.0;
static double curY = 0.0;

static SavedPoint ptDispense = {false, 0, 0};
static SavedPoint ptFloor    = {false, 0, 0};
static SavedPoint ptCeil     = {false, 0, 0};
static SavedPoint ptTrays[MAX_TRAYS]; // index 0 -> Tray 1

// Active motion / test state
enum ActivityKind { ACT_NONE, ACT_MOVE, ACT_TEST };
static ActivityKind activity = ACT_NONE;
static unsigned long activityTimer = 0;
static double targetX = 0.0;
static double targetY = 0.0;

static int testFirstTray = 1;
static int testLastTray = 1;
static int testCurrentTray = 1;
static int testPassed = 0;
static int testFailed = 0;

static unsigned long lastPingMs = 0;
static bool heartbeatSeen = false;

// -----------------------------------------------------------------------------
// BLE & Serial Transport State
// -----------------------------------------------------------------------------
static BLEServer bleServer;
static BLECharacteristic txChar;
static BLECharacteristic rxChar;
static volatile bool bleConnected = false;
static volatile bool bleNotifyReset = false;
static volatile uint16_t bleMtu = 23;

static portMUX_TYPE rxMux = portMUX_INITIALIZER_UNLOCKED;
static char bleRxRaw[4096];
static volatile size_t bleRxLen = 0;
static String bleLineBuf;
static String usbLineBuf;

// Track which transport sent the last active command (replies go to both or active)
static void sendLine(const String& line);
static void emitEvent(const char* eventName, const char* dataJson);
static void stopActivity(bool reportStopPosition);

// -----------------------------------------------------------------------------
// Hardware Hooks (Replace internals when wiring real stepper drivers/sensors)
// -----------------------------------------------------------------------------
static void hardwareInit() {
  pinMode(LED_PIN, OUTPUT);
  digitalWrite(LED_PIN, LOW);
}

static void hardwareMoveTo(double x, double y) {
  // Hook: drive X/Y steppers to (x, y) and enforce physical limit switches.
  curX = x;
  curY = y;
}

static void hardwareStopMotors() {
  // Hook: immediately halt stepper pulse generation / disable motor enable pin.
}

static bool hardwareRunTrayTest(int trayIdx) {
  // Hook: pick from ptTrays[trayIdx] and move to ptDispense, checking sensors.
  if (!ptTrays[trayIdx].set) return false;
  hardwareMoveTo(ptTrays[trayIdx].x, ptTrays[trayIdx].y);
  if (ptDispense.set) {
    hardwareMoveTo(ptDispense.x, ptDispense.y);
  }
  return true;
}

// -----------------------------------------------------------------------------
// NVS Storage Helpers
// -----------------------------------------------------------------------------
static void loadCalibration() {
  prefs.begin("vendroid", true);
  trayCount = constrain(prefs.getInt("tray_count", 1), 1, MAX_TRAYS);
  paddingVal = prefs.getDouble("padding", 5.0);
  if (!isfinite(paddingVal) || paddingVal < 0) paddingVal = 5.0;

  ptDispense.set = prefs.getBool("d_set", false);
  ptDispense.x   = prefs.getDouble("d_x", 0.0);
  ptDispense.y   = prefs.getDouble("d_y", 0.0);

  ptFloor.set    = prefs.getBool("f_set", false);
  ptFloor.y      = prefs.getDouble("f_y", 0.0);

  ptCeil.set     = prefs.getBool("c_set", false);
  ptCeil.y       = prefs.getDouble("c_y", 0.0);

  char key[16];
  for (int i = 0; i < MAX_TRAYS; i++) {
    snprintf(key, sizeof(key), "t%d_s", i + 1);
    ptTrays[i].set = prefs.getBool(key, false);
    snprintf(key, sizeof(key), "t%d_x", i + 1);
    ptTrays[i].x = prefs.getDouble(key, 0.0);
    snprintf(key, sizeof(key), "t%d_y", i + 1);
    ptTrays[i].y = prefs.getDouble(key, 0.0);
  }
  prefs.end();
}

static void saveSettingsNvs() {
  prefs.begin("vendroid", false);
  prefs.putInt("tray_count", trayCount);
  prefs.putDouble("padding", paddingVal);
  char key[16];
  for (int i = trayCount; i < MAX_TRAYS; i++) {
    if (ptTrays[i].set) {
      ptTrays[i].set = false;
      snprintf(key, sizeof(key), "t%d_s", i + 1);
      prefs.putBool(key, false);
    }
  }
  prefs.end();
}

static void savePointNvs(const char* prefix, const SavedPoint& pt, bool saveX) {
  prefs.begin("vendroid", false);
  char key[16];
  snprintf(key, sizeof(key), "%s_s", prefix);
  prefs.putBool(key, pt.set);
  if (saveX) {
    snprintf(key, sizeof(key), "%s_x", prefix);
    prefs.putDouble(key, pt.x);
  }
  snprintf(key, sizeof(key), "%s_y", prefix);
  prefs.putDouble(key, pt.y);
  prefs.end();
}

// -----------------------------------------------------------------------------
// Formatting & Minimal JSON Helpers
// -----------------------------------------------------------------------------
static String fmtNum(double v) {
  if (fabs(v - round(v)) < 1e-6) {
    return String((long)round(v));
  }
  String s = String(v, 3);
  while (s.endsWith("0")) s.remove(s.length() - 1);
  if (s.endsWith(".")) s.remove(s.length() - 1);
  return s;
}

static String buildConfigJson() {
  String json = "{";
  json += "\"unit\":\"";
  json += MACHINE_UNIT;
  json += "\",\"axes\":[\"x\",\"y\"],\"tray_count\":";
  json += String(trayCount);
  json += ",\"padding\":";
  json += fmtNum(paddingVal);
  json += ",\"limits\":{\"x_max\":";
  json += fmtNum(LIMIT_X_MAX);
  json += ",\"y_max\":";
  json += fmtNum(LIMIT_Y_MAX);
  json += "},\"steps\":[";
  json += fmtNum(STEP_SMALL);
  json += ",";
  json += fmtNum(STEP_MEDIUM);
  json += ",";
  json += fmtNum(STEP_BIG);
  json += "],\"points\":{";

  bool first = true;
  if (ptDispense.set) {
    json += "\"dispense\":{\"x\":" + fmtNum(ptDispense.x) + ",\"y\":" + fmtNum(ptDispense.y) + "}";
    first = false;
  }
  if (ptFloor.set) {
    if (!first) json += ",";
    json += "\"pickup_floor\":{\"y\":" + fmtNum(ptFloor.y) + "}";
    first = false;
  }
  if (ptCeil.set) {
    if (!first) json += ",";
    json += "\"pickup_ceil\":{\"y\":" + fmtNum(ptCeil.y) + "}";
    first = false;
  }
  for (int i = 0; i < trayCount; i++) {
    if (!ptTrays[i].set) continue;
    if (!first) json += ",";
    json += "\"tray:" + String(i + 1) + "\":{\"x\":" + fmtNum(ptTrays[i].x) + ",\"y\":" + fmtNum(ptTrays[i].y) + "}";
    first = false;
  }
  json += "}}";
  return json;
}

static void sendReplyOk(long id, const String& dataJson) {
  sendLine("{\"id\":" + String(id) + ",\"ok\":true,\"data\":" + dataJson + "}");
}

static void sendReplyErr(long id, const char* code) {
  sendLine("{\"id\":" + String(id) + ",\"ok\":false,\"error\":\"" + String(code) + "\"}");
}

static void emitEvent(const char* eventName, const char* dataJson) {
  sendLine("{\"event\":\"" + String(eventName) + "\",\"data\":" + String(dataJson) + "}");
}

static void emitPosition() {
  String data = "{\"x\":" + fmtNum(curX) + ",\"y\":" + fmtNum(curY) + "}";
  emitEvent("position", data.c_str());
}

static void emitBusy(bool busy) {
  emitEvent("busy", busy ? "{\"busy\":true}" : "{\"busy\":false}");
}

// Lightweight JSON field extractors (avoids external library dependency)
static int findJsonKey(const String& src, const char* key, int startPos = 0) {
  String pattern = "\"" + String(key) + "\"";
  int pos = startPos;
  while (true) {
    pos = src.indexOf(pattern, pos);
    if (pos < 0) return -1;
    int after = pos + pattern.length();
    while (after < (int)src.length() && isspace((unsigned char)src[after])) after++;
    if (after < (int)src.length() && src[after] == ':') {
      after++;
      while (after < (int)src.length() && isspace((unsigned char)src[after])) after++;
      return after;
    }
    pos += pattern.length();
  }
}

static bool jsonGetLong(const String& src, const char* key, long& out) {
  int pos = findJsonKey(src, key);
  if (pos < 0) return false;
  char* endPtr = nullptr;
  long val = strtol(src.c_str() + pos, &endPtr, 10);
  if (endPtr == src.c_str() + pos) return false;
  out = val;
  return true;
}

static bool jsonGetDouble(const String& src, const char* key, double& out) {
  int pos = findJsonKey(src, key);
  if (pos < 0) return false;
  char* endPtr = nullptr;
  double val = strtod(src.c_str() + pos, &endPtr);
  if (endPtr == src.c_str() + pos || !isfinite(val)) return false;
  out = val;
  return true;
}

static bool jsonGetString(const String& src, const char* key, String& out) {
  int pos = findJsonKey(src, key);
  if (pos < 0 || pos >= (int)src.length() || src[pos] != '"') return false;
  int end = src.indexOf('"', pos + 1);
  if (end < 0) return false;
  out = src.substring(pos + 1, end);
  return true;
}

// -----------------------------------------------------------------------------
// Protocol Command Execution
// -----------------------------------------------------------------------------
static void stopActivity(bool reportStopPosition) {
  hardwareStopMotors();
  bool wasBusy = (activity != ACT_NONE);
  activity = ACT_NONE;
  if (reportStopPosition) emitPosition();
  if (wasBusy || reportStopPosition) emitBusy(false);
}

static SavedPoint* resolvePoint(const String& pointWire, int& trayIndexOut) {
  trayIndexOut = -1;
  if (pointWire == "dispense") return &ptDispense;
  if (pointWire == "pickup_floor") return &ptFloor;
  if (pointWire == "pickup_ceil") return &ptCeil;
  if (pointWire.startsWith("tray:")) {
    long n = strtol(pointWire.c_str() + 5, nullptr, 10);
    if (n >= 1 && n <= trayCount) {
      trayIndexOut = (int)(n - 1);
      return &ptTrays[trayIndexOut];
    }
  }
  return nullptr;
}

static void handleJsonLine(const String& raw) {
  String msg = raw;
  msg.trim();
  if (!msg.startsWith("{")) return; // Ignore non-JSON boot/noise text

  long id = 0;
  String cmd;
  if (!jsonGetLong(msg, "id", id) || !jsonGetString(msg, "cmd", cmd)) {
    return;
  }

  digitalWrite(LED_PIN, HIGH);

  if (cmd == "ping") {
    lastPingMs = millis();
    heartbeatSeen = true;
    sendReplyOk(id, "{}");
    digitalWrite(LED_PIN, LOW);
    return;
  }

  if (cmd == "stop") {
    stopActivity(true);
    sendReplyOk(id, "{}");
    digitalWrite(LED_PIN, LOW);
    return;
  }

  if (cmd == "get_config") {
    lastPingMs = millis();
    heartbeatSeen = true;
    sendReplyOk(id, buildConfigJson());
    emitPosition();
    emitBusy(activity != ACT_NONE);
    digitalWrite(LED_PIN, LOW);
    return;
  }

  // Reject motion/mutating commands while busy
  if (activity != ACT_NONE) {
    sendReplyErr(id, "BUSY");
    digitalWrite(LED_PIN, LOW);
    return;
  }

  if (cmd == "save_settings") {
    long nextCount = 0;
    double nextPad = 0;
    if (!jsonGetLong(msg, "tray_count", nextCount) ||
        !jsonGetDouble(msg, "padding", nextPad) ||
        nextCount < 1 || nextCount > MAX_TRAYS || nextPad < 0) {
      sendReplyErr(id, "HARDWARE");
      digitalWrite(LED_PIN, LOW);
      return;
    }
    trayCount = (int)nextCount;
    paddingVal = nextPad;
    saveSettingsNvs();
    sendReplyOk(id, buildConfigJson());
  } else if (cmd == "jog") {
    String axis;
    double delta = 0;
    if (!jsonGetString(msg, "axis", axis) || !jsonGetDouble(msg, "delta", delta)) {
      sendReplyErr(id, "HARDWARE");
      digitalWrite(LED_PIN, LOW);
      return;
    }
    double nx = curX;
    double ny = curY;
    if (axis == "x") {
      nx += delta;
    } else if (axis == "y") {
      ny += delta;
    } else {
      sendReplyErr(id, "HARDWARE");
      digitalWrite(LED_PIN, LOW);
      return;
    }
    if (nx < 0 || nx > LIMIT_X_MAX || ny < 0 || ny > LIMIT_Y_MAX) {
      sendReplyErr(id, "LIMIT_REACHED");
      digitalWrite(LED_PIN, LOW);
      return;
    }
    targetX = nx;
    targetY = ny;
    activity = ACT_MOVE;
    activityTimer = millis() + JOG_STEP_MS;
    sendReplyOk(id, "{}");
    emitBusy(true);
  } else if (cmd == "goto") {
    String pointWire;
    int trayIdx = -1;
    if (!jsonGetString(msg, "point", pointWire)) {
      sendReplyErr(id, "HARDWARE");
      digitalWrite(LED_PIN, LOW);
      return;
    }
    SavedPoint* pt = resolvePoint(pointWire, trayIdx);
    if (pt == nullptr) {
      sendReplyErr(id, "HARDWARE");
      digitalWrite(LED_PIN, LOW);
      return;
    }
    if (!pt->set) {
      sendReplyErr(id, "NOT_SET");
      digitalWrite(LED_PIN, LOW);
      return;
    }
    bool isPickup = (pointWire == "pickup_floor" || pointWire == "pickup_ceil");
    targetX = isPickup ? curX : pt->x;
    targetY = pt->y;
    activity = ACT_MOVE;
    activityTimer = millis() + GOTO_MOVE_MS;
    sendReplyOk(id, "{}");
    emitBusy(true);
  } else if (cmd == "save_point") {
    String pointWire;
    int trayIdx = -1;
    if (!jsonGetString(msg, "point", pointWire)) {
      sendReplyErr(id, "HARDWARE");
      digitalWrite(LED_PIN, LOW);
      return;
    }
    SavedPoint* pt = resolvePoint(pointWire, trayIdx);
    if (pt == nullptr) {
      sendReplyErr(id, "HARDWARE");
      digitalWrite(LED_PIN, LOW);
      return;
    }
    if (pointWire == "pickup_floor" && ptCeil.set && curY >= ptCeil.y) {
      sendReplyErr(id, "LIMIT_REACHED");
      digitalWrite(LED_PIN, LOW);
      return;
    }
    if (pointWire == "pickup_ceil" && ptFloor.set && curY <= ptFloor.y) {
      sendReplyErr(id, "LIMIT_REACHED");
      digitalWrite(LED_PIN, LOW);
      return;
    }
    pt->set = true;
    if (pointWire == "dispense") {
      pt->x = curX;
      pt->y = curY;
      savePointNvs("d", *pt, true);
    } else if (pointWire == "pickup_floor") {
      pt->y = curY;
      savePointNvs("f", *pt, false);
    } else if (pointWire == "pickup_ceil") {
      pt->y = curY;
      savePointNvs("c", *pt, false);
    } else if (trayIdx >= 0) {
      pt->x = curX;
      pt->y = curY;
      char prefix[8];
      snprintf(prefix, sizeof(prefix), "t%d", trayIdx + 1);
      savePointNvs(prefix, *pt, true);
    }
    sendReplyOk(id, buildConfigJson());
  } else if (cmd == "test") {
    String trayStr;
    long trayNum = 0;
    if (jsonGetString(msg, "tray", trayStr) && trayStr == "all") {
      testFirstTray = 1;
      testLastTray = trayCount;
    } else if (jsonGetLong(msg, "tray", trayNum) &&
               trayNum >= 1 && trayNum <= trayCount) {
      if (!ptTrays[trayNum - 1].set) {
        sendReplyErr(id, "NOT_SET");
        digitalWrite(LED_PIN, LOW);
        return;
      }
      testFirstTray = (int)trayNum;
      testLastTray = (int)trayNum;
    } else {
      sendReplyErr(id, "HARDWARE");
      digitalWrite(LED_PIN, LOW);
      return;
    }
    testCurrentTray = testFirstTray;
    testPassed = 0;
    testFailed = 0;
    activity = ACT_TEST;
    activityTimer = millis() + TEST_TRAY_MS;
    sendReplyOk(id, "{}");
    emitBusy(true);
  } else {
    sendReplyErr(id, "HARDWARE");
  }

  digitalWrite(LED_PIN, LOW);
}

// -----------------------------------------------------------------------------
// BLE Transport Writing
// -----------------------------------------------------------------------------
static void sendBleText(const String& payload) {
  if (!bleConnected || !txChar || txChar.getSubscribedCount() == 0) return;
  uint16_t mtu = bleMtu;
  size_t maxChunk = (mtu > 23) ? (size_t)(mtu - 3) : 20;
  if (maxChunk < 20) maxChunk = 20;
  if (maxChunk > 240) maxChunk = 240;

  const uint8_t* bytes = (const uint8_t*)payload.c_str();
  size_t total = payload.length();
  for (size_t off = 0; off < total; off += maxChunk) {
    size_t len = min(maxChunk, total - off);
    txChar.setValue(bytes + off, len);
    txChar.notify();
    delay(6);
  }
}

static void sendLine(const String& line) {
  String framed = line + "\n";
  Serial.print(framed);
  sendBleText(framed);
}

// Handles either LF-terminated lines or a standalone JSON object without LF
static void drainBuffer(String& buf) {
  while (buf.length() > 0) {
    int nl = buf.indexOf('\n');
    if (nl >= 0) {
      String line = buf.substring(0, nl);
      buf.remove(0, nl + 1);
      handleJsonLine(line);
      continue;
    }
    // Trim leading whitespace/garbage before '{'
    int brace = buf.indexOf('{');
    if (brace < 0) {
      if (buf.length() > 512) buf = "";
      return;
    }
    if (brace > 0) buf.remove(0, brace);

    // Also allow complete JSON object without newline
    int depth = 0;
    bool inStr = false;
    bool esc = false;
    int completeEnd = -1;
    for (int i = 0; i < (int)buf.length(); i++) {
      char c = buf[i];
      if (esc) {
        esc = false;
        continue;
      }
      if (inStr) {
        if (c == '\\') esc = true;
        else if (c == '"') inStr = false;
      } else {
        if (c == '"') inStr = true;
        else if (c == '{') depth++;
        else if (c == '}') {
          depth--;
          if (depth == 0) {
            completeEnd = i;
            break;
          }
        }
      }
    }
    if (completeEnd >= 0) {
      String obj = buf.substring(0, completeEnd + 1);
      buf.remove(0, completeEnd + 1);
      handleJsonLine(obj);
    } else {
      if (buf.length() > 4096) buf = "";
      return;
    }
  }
}

// -----------------------------------------------------------------------------
// Arduino Setup & Main Loop
// -----------------------------------------------------------------------------
void setup() {
  Serial.begin(115200);
  hardwareInit();
  loadCalibration();

  BLE.begin(DEVICE_NAME);
  BLE.setMTU(247);

  bleServer = BLE.createServer();
  bleServer.onConnect([](BLEServer s, const BLEConnInfo& conn) {
    bleConnected = true;
    bleMtu = conn.getMTU();
    lastPingMs = millis();
    heartbeatSeen = false;
  });
  bleServer.onDisconnect([](BLEServer s, const BLEConnInfo& conn, uint8_t reason) {
    bleConnected = false;
    bleNotifyReset = true;
    s.startAdvertising();
  });
  bleServer.onMtuChanged([](BLEServer s, const BLEConnInfo& conn, uint16_t mtu) {
    bleMtu = mtu;
  });

  BLEService svc = bleServer.createService(NUS_SERVICE_UUID);
  txChar = svc.createCharacteristic(
    NUS_TX_UUID,
    BLEProperty::Read | BLEProperty::Notify,
    BLEPermission::ReadOpen
  );
  rxChar = svc.createCharacteristic(
    NUS_RX_UUID,
    BLEProperty::Write | BLEProperty::WriteNR,
    BLEPermission::WriteOpen
  );
  rxChar.onWrite([](BLECharacteristic c, const BLEConnInfo& conn) {
    size_t len = 0;
    const uint8_t* data = c.getValue(&len);
    if (data == nullptr || len == 0) return;
    portENTER_CRITICAL(&rxMux);
    size_t room = sizeof(bleRxRaw) - bleRxLen;
    size_t copyLen = len < room ? len : room;
    if (copyLen > 0) {
      memcpy((void*)(bleRxRaw + bleRxLen), data, copyLen);
      bleRxLen += copyLen;
    }
    portEXIT_CRITICAL(&rxMux);
  });

  bleServer.start();
  BLEAdvertising adv = BLE.getAdvertising();
  adv.addServiceUUID(NUS_SERVICE_UUID);
  adv.setScanResponse(true);
  adv.start();

  Serial.println("Vendroid ESP32 calibration controller ready.");
}

void loop() {
  if (bleNotifyReset) {
    bleNotifyReset = false;
    portENTER_CRITICAL(&rxMux);
    bleRxLen = 0;
    portEXIT_CRITICAL(&rxMux);
    bleLineBuf = "";
    if (activity != ACT_NONE) {
      stopActivity(false);
    }
  }

  // Drain BLE RX queue without allocating inside the spinlock
  char localBuf[512];
  size_t localLen = 0;
  portENTER_CRITICAL(&rxMux);
  if (bleRxLen > 0) {
    localLen = bleRxLen < sizeof(localBuf) ? bleRxLen : sizeof(localBuf);
    memcpy(localBuf, (const void*)bleRxRaw, localLen);
    if (localLen < bleRxLen) {
      memmove((void*)bleRxRaw, (const void*)(bleRxRaw + localLen), bleRxLen - localLen);
    }
    bleRxLen -= localLen;
  }
  portEXIT_CRITICAL(&rxMux);
  if (localLen > 0) {
    for (size_t i = 0; i < localLen; i++) {
      bleLineBuf += localBuf[i];
    }
    drainBuffer(bleLineBuf);
  }

  // Drain USB Serial RX
  while (Serial.available() > 0) {
    char c = (char)Serial.read();
    usbLineBuf += c;
    if (c == '\n' || usbLineBuf.length() > 4096) {
      drainBuffer(usbLineBuf);
    }
  }

  // Heartbeat safety watchdog while executing motion/test
  unsigned long now = millis();
  if (activity != ACT_NONE && heartbeatSeen &&
      (long)(now - lastPingMs) > (long)HEARTBEAT_TIMEOUT_MS) {
    stopActivity(true);
  }

  // Non-blocking motion & test progress state machine
  if (activity == ACT_MOVE && (long)(now - activityTimer) >= 0) {
    hardwareMoveTo(targetX, targetY);
    activity = ACT_NONE;
    emitPosition();
    emitBusy(false);
  } else if (activity == ACT_TEST && (long)(now - activityTimer) >= 0) {
    int idx = testCurrentTray - 1;
    bool setOk = ptTrays[idx].set;
    bool ok = setOk && hardwareRunTrayTest(idx);
    if (ok) {
      testPassed++;
      emitPosition();
    } else {
      testFailed++;
    }
    String prog = "{\"tray\":" + String(testCurrentTray) +
                  ",\"ok\":" + String(ok ? "true" : "false");
    if (!ok) {
      prog += ",\"error\":\"";
      prog += setOk ? "HARDWARE" : "NOT_SET";
      prog += "\"";
    }
    prog += "}";
    emitEvent("test_progress", prog.c_str());

    if (testCurrentTray >= testLastTray) {
      String done = "{\"passed\":" + String(testPassed) +
                    ",\"failed\":" + String(testFailed) + "}";
      emitEvent("test_done", done.c_str());
      activity = ACT_NONE;
      emitBusy(false);
    } else {
      testCurrentTray++;
      activityTimer = now + TEST_TRAY_MS;
    }
  }
}
