#include <Wire.h>
#include <BluetoothSerial.h>
#include <ArduinoJson.h>
#include <rdm6300.h>

// --- I2C Configuration ---
// The I2C address of the Arduino Nano (must match I2C_SLAVE_ADDRESS in the Nano code).
#define NANO_I2C_ADDRESS 1

// Nano status byte (read over I2C) - must match the Nano code
#define NANO_READY 0
#define NANO_BUSY  1
#define NANO_DONE  2
#define NANO_ERROR 3

// Tray numbers accepted by the machine: 1..MAX_TRAY
#define MAX_TRAY 15

// Max time to wait for the Nano to finish one dispense (homing + moves + servo)
#define DISPENSE_TIMEOUT_MS 180000UL

BluetoothSerial SerialBT;

const String AUTH_PASSWORD = "1234";
const int LED_PIN = 2;

// ESP32 pin where RDM6300 TX is connected
#define RDM6300_RX_PIN 16  // GPIO16 (change to your wiring)

// Create an instance of the RDM6300 class
Rdm6300 rdm6300;

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------
void sendResponse(JsonDocument &doc) {
  String output;
  serializeJson(doc, output);
  SerialBT.println(output);
  Serial.println("[OUTPUT] Sent: " + output);
}

void sendSimple(const char *status, const char *message = nullptr) {
  StaticJsonDocument<128> doc;
  doc["status"] = status;
  if (message) doc["message"] = message;
  sendResponse(doc);
}

void sendDispenseReply(const char *status, const char *message, int dispenserId) {
  StaticJsonDocument<192> doc;
  doc["status"] = status;
  doc["message"] = message;
  doc["dispenser_no"] = String(dispenserId);
  sendResponse(doc);
}

// Reads the 1-byte status from the Nano. Returns -1 if the Nano did not answer.
int readNanoStatus() {
  uint8_t n = Wire.requestFrom((uint8_t)NANO_I2C_ADDRESS, (uint8_t)1);
  if (n != 1 || !Wire.available()) return -1;
  return Wire.read();
}

// ---------------------------------------------------------------------------
// DISPENSE
// ---------------------------------------------------------------------------
void handleDispense(JsonDocument &incomingDoc) {
  // dispenser_no may arrive as a string ("5") or a number (5) - accept both
  JsonVariant dv = incomingDoc["dispenser_no"];
  int dispenserId = 0;
  if (dv.is<const char *>()) dispenserId = atoi(dv.as<const char *>());
  else dispenserId = dv.as<int>();

  Serial.println("[ACTION] Dispense request for tray: " + String(dispenserId));

  // 1) Validate tray number
  if (dispenserId < 1 || dispenserId > MAX_TRAY) {
    Serial.println("[ERROR] Invalid dispenser number: " + String(dispenserId));
    sendDispenseReply("error", "Invalid dispenser number (1-15)", dispenserId);
    return;
  }

  // 2) Is the Nano alive and free?
  int st = readNanoStatus();
  if (st < 0) {
    Serial.println("[I2C] Nano did not respond.");
    sendDispenseReply("error", "Machine controller not responding", dispenserId);
    return;
  }
  if (st == NANO_BUSY) {
    Serial.println("[I2C] Nano is busy.");
    sendDispenseReply("busy", "Machine is busy, try again", dispenserId);
    return;
  }

  // 3) Send the tray number
  Wire.beginTransmission(NANO_I2C_ADDRESS);
  Wire.write((uint8_t)dispenserId);
  byte i2cError = Wire.endTransmission();
  if (i2cError != 0) {
    Serial.println("[I2C] Error sending to Nano. Code: " + String(i2cError));
    sendDispenseReply("error", "I2C send failed", dispenserId);
    return;
  }
  Serial.println("[I2C] Sent dispenser ID " + String(dispenserId) + " to Nano.");

  // 4) Confirm the Nano accepted it (it switches to BUSY immediately)
  delay(50);
  st = readNanoStatus();
  if (st != NANO_BUSY) {
    // ERROR = tray invalid / not recorded on the Nano
    Serial.println("[I2C] Nano rejected the command. Status: " + String(st));
    sendDispenseReply("error", "Machine rejected this tray (not set up?)", dispenserId);
    return;
  }

  // 5) Tell the app dispensing really started
  sendDispenseReply("success", "Dispensing started", dispenserId);
  digitalWrite(LED_PIN, HIGH);

  // 6) Wait for the Nano to really finish
  unsigned long start = millis();
  int failCount = 0;
  while (millis() - start < DISPENSE_TIMEOUT_MS) {
    delay(500);
    st = readNanoStatus();

    if (st < 0) {
      if (++failCount >= 10) {
        Serial.println("[I2C] Lost contact with Nano.");
        digitalWrite(LED_PIN, LOW);
        sendDispenseReply("error", "Lost contact with machine controller", dispenserId);
        return;
      }
      continue;
    }
    failCount = 0;

    if (st == NANO_DONE || st == NANO_READY) {
      Serial.println("[I2C] Nano finished dispensing.");
      digitalWrite(LED_PIN, LOW);
      sendDispenseReply("complete", "Dispensing finished", dispenserId);
      return;
    }
    if (st == NANO_ERROR) {
      Serial.println("[I2C] Nano reported an error.");
      digitalWrite(LED_PIN, LOW);
      sendDispenseReply("error", "Machine reported an error", dispenserId);
      return;
    }
    // st == NANO_BUSY -> keep waiting
  }

  Serial.println("[ERROR] Dispense timed out.");
  digitalWrite(LED_PIN, LOW);
  sendDispenseReply("timeout", "Dispensing took too long", dispenserId);
}

// ---------------------------------------------------------------------------
// RFID
// ---------------------------------------------------------------------------
void handleReadRfid() {
  // Flush any stale data from the RDM6300 buffer
  Serial.println("[SYSTEM] Flushing RDM6300 buffer...");
  while (rdm6300.update()) {
    // discard old complete packets
  }
  Serial.println("[SYSTEM] Buffer flushed. Scan RFID please...");

  unsigned long start = millis();
  while (millis() - start < 10000UL) {
    if (rdm6300.update() && rdm6300.is_tag_near()) {
      uint32_t tag = rdm6300.get_tag_id();
      Serial.println("[ACTION] RFID read: " + String(tag));

      StaticJsonDocument<128> doc;
      doc["status"] = "success";
      doc["rfid"] = String(tag);
      sendResponse(doc);
      return;
    }
    delay(1);  // Prevent watchdog reset
  }

  Serial.println("[ERROR] RFID scan timed out.");
  sendSimple("timeout", "No RFID tag scanned in time.");
}

// ---------------------------------------------------------------------------
// SETUP / LOOP
// ---------------------------------------------------------------------------
void setup() {
  Serial.begin(115200);
  SerialBT.begin("VendroidMachine");  // Bluetooth device name
  pinMode(LED_PIN, OUTPUT);
  digitalWrite(LED_PIN, LOW);

  // I2C Master (default ESP32 pins: SDA = GPIO21, SCL = GPIO22)
  Wire.begin();
  Wire.setTimeOut(100);  // ms, so a missing Nano never hangs the ESP32
  Serial.println("[SYSTEM] I2C Master started.");

  // Initialize RDM6300
  rdm6300.begin(RDM6300_RX_PIN);

  Serial.println("[SYSTEM] Bluetooth device started. Waiting for connection...");
}

void loop() {
  if (!SerialBT.available()) return;

  String input = SerialBT.readStringUntil('\n');
  input.trim();
  if (input.length() == 0) return;

  Serial.println("[INPUT] Received raw: " + input);

  StaticJsonDocument<256> incomingDoc;
  DeserializationError error = deserializeJson(incomingDoc, input);

  if (error) {
    Serial.println("[ERROR] Failed to parse JSON: " + String(error.c_str()));
    sendSimple("invalid_json");
    return;
  }

  String auth = incomingDoc["auth"] | "";
  String cmd = incomingDoc["cmd"] | "";

  Serial.println("[INFO] Command: " + cmd);  // password is intentionally not printed

  if (auth != AUTH_PASSWORD) {
    Serial.println("[SECURITY] Access denied due to wrong password.");
    sendSimple("access_denied");
  } else if (cmd == "READ_RFID") {
    handleReadRfid();
  } else if (cmd == "DISPENSE") {
    handleDispense(incomingDoc);
  } else {
    Serial.println("[ERROR] Unknown command received: " + cmd);
    sendSimple("unknown_command");
  }
}
