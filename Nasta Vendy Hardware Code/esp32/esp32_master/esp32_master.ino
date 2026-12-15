#include <Wire.h>
#include <BluetoothSerial.h>
#include <ArduinoJson.h>
#include <rdm6300.h>

// --- I2C Configuration ---
// The I2C address of the Arduino Nano.
// Make sure this matches the address set in your Nano's code.
#define NANO_I2C_ADDRESS 1

BluetoothSerial SerialBT;

const String AUTH_PASSWORD = "1234";
const int LED_PIN = 2;


// ESP32 pin where RDM6300 TX is connected
#define RDM6300_RX_PIN 16  // GPIO16 (change to your wiring)

// Create an instance of the RDM6300 class
Rdm6300 rdm6300;

void setup() {
  Serial.begin(115200);
  SerialBT.begin("VendroidMachine");  // Bluetooth device name
  pinMode(LED_PIN, OUTPUT);
  digitalWrite(LED_PIN, LOW);

  // Initialize I2C communication as Master
  // Default ESP32 I2C pins are SDA: GPIO21, SCL: GPIO22
  Wire.begin();
  Serial.println("[SYSTEM] I2C Master started.");


  // Initialize RDM6300
  rdm6300.begin(RDM6300_RX_PIN);

  Serial.println("[SYSTEM] Bluetooth device started. Waiting for connection...");
}

void loop() {
  if (SerialBT.available()) {
    String input = SerialBT.readStringUntil('\n');
    input.trim();

    Serial.println("[INPUT] Received raw: " + input);

    StaticJsonDocument<256> incomingDoc;
    DeserializationError error = deserializeJson(incomingDoc, input);

    StaticJsonDocument<128> responseDoc;

    if (error) {
      Serial.println("[ERROR] Failed to parse JSON: " + String(error.c_str()));
      responseDoc["status"] = "invalid_json";
      String output;
      serializeJson(responseDoc, output);
      SerialBT.println(output);
      Serial.println("[OUTPUT] Sent: " + output);
    } else {
      String auth = incomingDoc["auth"] | "";
      String cmd = incomingDoc["cmd"] | "";

      Serial.println("[INFO] Auth: " + auth);
      Serial.println("[INFO] Command: " + cmd);

      if (auth != AUTH_PASSWORD) {
        Serial.println("[SECURITY] Access denied due to wrong password.");
        responseDoc["status"] = "access_denied";
        String output;
        serializeJson(responseDoc, output);
        SerialBT.println(output);
        Serial.println("[OUTPUT] Sent: " + output);
      } else if (cmd == "READ_RFID") {

        // --- FIX: Flush any stale data from the RDM6300 buffer ---
        Serial.println("[SYSTEM] Flushing RDM6300 buffer...");
        while (rdm6300.update()) {
          // This loop will run as long as there is old, complete data packets in the buffer.
          // It effectively discards them.
        }
        Serial.println("[SYSTEM] Buffer flushed. Ready for new scan.");

        // Check if a new tag is available
        long start = millis();
        bool tagFound = false;
        while (millis() - start < 10000) {
          Serial.println("Scan RFID Please");
          if (rdm6300.update() && rdm6300.is_tag_near()) {
            // Get tag ID as unsigned long
            uint32_t tag = rdm6300.get_tag_id();

            Serial.println("[ACTION] RFID read: " + String(tag));

            responseDoc["status"] = "success";
            responseDoc["rfid"] = String(tag);
            String output;
            serializeJson(responseDoc, output);
            SerialBT.println(output);
            Serial.println("[OUTPUT] Sent: " + output);
            tagFound = true;
            break;
          }
          delay(1);  // Prevent watchdog reset
        }
        if (!tagFound) {
            Serial.println("[ERROR] RFID scan timed out.");
            responseDoc["status"] = "timeout";
            responseDoc["message"] = "No RFID tag scanned in time.";
            String output;
            serializeJson(responseDoc, output);
            SerialBT.println(output);
            Serial.println("[OUTPUT] Sent: " + output);
        }

      } else if (cmd == "DISPENSE") {
        String dispenserNoStr = incomingDoc["dispenser_no"] | "0";

        Serial.println("[ACTION] Starting dispense on dispenser: " + dispenserNoStr);

        // --- First Response: Dispensing Started ---
        responseDoc["status"] = "success";
        responseDoc["message"] = "Dispensing started";
        responseDoc["dispenser_no"] = dispenserNoStr;
        String outputStarted;
        serializeJson(responseDoc, outputStarted);
        SerialBT.println(outputStarted);
        Serial.println("[OUTPUT] Sent: " + outputStarted);

        // --- I2C Communication to Arduino Nano ---
        int dispenserId = dispenserNoStr.toInt();
        if (dispenserId > 0) {
            Wire.beginTransmission(NANO_I2C_ADDRESS); // Start transmission to Nano
            Wire.write(dispenserId);                   // Send dispenser number as a byte
            byte i2cError = Wire.endTransmission();    // Stop transmission

            if (i2cError == 0) {
                Serial.println("[I2C] Sent dispenser ID " + String(dispenserId) + " to Nano.");
            } else {
                Serial.println("[I2C] Error sending to Nano. Code: " + String(i2cError));
                // You might want to send a Bluetooth error message back here
            }
        } else {
            Serial.println("[ERROR] Invalid dispenser number: " + dispenserNoStr);
        }

        // --- Simulate Dispensing Time ---
        delay(3000);  // Simulate 3-second dispensing
        Serial.println("[WAIT] Simulating dispensing...");

        // --- Second Response: Dispensing Finished ---
        responseDoc.clear();
        responseDoc["status"] = "complete";
        responseDoc["message"] = "Dispensing finished";
        responseDoc["dispenser_no"] = dispenserNoStr;
        String outputFinished;
        serializeJson(responseDoc, outputFinished);
        SerialBT.println(outputFinished);
        Serial.println("[OUTPUT] Sent: " + outputFinished);
      } else {
        Serial.println("[ERROR] Unknown command received: " + cmd);
        responseDoc["status"] = "unknown_command";
        String output;
        serializeJson(responseDoc, output);
        SerialBT.println(output);
        Serial.println("[OUTPUT] Sent: " + output);
      }
    }
  }
}
