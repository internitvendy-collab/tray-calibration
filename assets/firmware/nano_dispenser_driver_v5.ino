/*****************************************************************************************
 * 2-Axis Product Dispenser Machine Controller with Homing
 * * This sketch controls a 2-axis (X/Y) gantry system with a servo-based dispenser.
 * It operates as an I2C slave, waiting for a command from a master controller.
 * Upon receiving a product ID, it moves to the corresponding coordinates and
 * performs a multi-step dispensing action.
 * * Hardware:
 * - Arduino Nano
 * - CNC Shield v3
 * - 2x A4988 Stepper Drivers (on X and Y slots)
 * - 2x NEMA 17 Stepper Motors
 * - 1x Standard Servo Motor
 * * Libraries:
 * - Wire.h (for I2C communication)
 * - AccelStepper.h (for stepper motor control)
 * - Servo.h (for servo motor control)
 * * I2C Communication:
 * - Slave Address: 0x01
 * - Command: A single byte = tray number 1..15 (master WRITES it).
 * - Status:  Master can READ 1 byte at any time (even while dispensing):
 *            0 = READY, 1 = BUSY, 2 = DONE (last dispense finished), 3 = ERROR (command rejected)
 * *****************************************************************************************/

#include <Wire.h>
#include <AccelStepper.h>
#include <Servo.h>

// --- Pin Definitions for CNC Shield v3 ---
// X-Axis Stepper
#define X_STEP_PIN 5
#define X_DIR_PIN 2
// Y-Axis Stepper
#define Y_STEP_PIN 6
#define Y_DIR_PIN 3
// Stepper Enable Pin (shared on CNC Shield)
#define ENABLE_PIN 8
// Servo Pin
#define SERVO_PIN 12

// Limit Switch Pins
// MATCHED to the working tray measurement tool (the tool used to record trayPositions[]):
//   X_LIMIT_PIN = 10, Y_LIMIT_PIN = 9
#define X_LIMIT_PIN 10
#define Y_LIMIT_PIN 9

// --- I2C Configuration ---
#define I2C_SLAVE_ADDRESS 1

// --- Servo Configuration ---
const int SERVO_OPEN_ANGLE = 20;
const int SERVO_CLOSED_ANGLE = 165;
const int SERVO_DELAY = 3000;  // ms to wait for servo to move

// --- Dispensing Sequence Parameters ---
const long verticalOffset = 250;  // Steps to move above/below the tray for servo action

// --- Door (product pick-up) position in mm ---
// TODO: confirm with the measurement tool. (Old code used tray 9 = {233, 481} as the door.)
const long DOOR_X_MM = 202.90;
const long DOOR_Y_MM = 452.90;

// --- Tray coordinate data in mm: index = tray number (1..15), index 0 is unused ---
// { -1, -1 } = NOT RECORDED YET -> the Nano will refuse that tray (safe).
// Record each one with the measurement tool, then replace the { -1, -1 }.
const int NUM_TRAYS = 15;
const long trayPositions[NUM_TRAYS + 1][2] = {
  { 0, 0 },        // 0  (unused)
  { 199, 56 },     // 1
  { 2, 60 },       // 2
  { 245, 195 },    // 3
  { 43, 202 },    // 4
  { 207, 312 },      // 5
  { 2, 327 },    // 6
  { 3, 458 },    // 7
  {205, 588 },      // 8
  { -1, -1 },      // 9   TODO record
  { -1, -1 },      // 10  TODO record
  { -1, -1 },      // 11  TODO record
  { -1, -1 },      // 12  TODO record
  { -1, -1 },      // 13  TODO record
  { -1, -1 },      // 14  TODO record
  { -1, -1 },      // 15  TODO record
};

const float STEPS_PER_MM = 40.4368;

// --- Global Objects ---
AccelStepper stepperX(AccelStepper::DRIVER, X_STEP_PIN, X_DIR_PIN);
AccelStepper stepperY(AccelStepper::DRIVER, Y_STEP_PIN, Y_DIR_PIN);
Servo dispenserServo;

// --- State Variables ---
volatile bool newCommandReceived = false;
volatile int dispenserID = 0;

// I2C status byte the master can read
#define STATUS_READY 0
#define STATUS_BUSY  1
#define STATUS_DONE  2
#define STATUS_ERROR 3
volatile byte i2cStatus = STATUS_BUSY;  // BUSY until startup homing is finished

// ======================================================================================
// MOTOR ENABLE / DISABLE (A4988 EN pin is active LOW)
// ======================================================================================
void motorsEnable() {
  digitalWrite(ENABLE_PIN, LOW);
  delay(2);
}

void motorsDisable() {
  digitalWrite(ENABLE_PIN, HIGH);
}

// ======================================================================================
// HOMING FUNCTION
// ======================================================================================
void homeAxes() {
  Serial.println("Homing both axes...");

  // Move both axes far in the negative direction
  stepperX.move(-1000000);
  stepperY.move(-1000000);


  // Run both until their respective limit switches are triggered
  // FIXED: polarity matched to tray_measurement.ino (tested/working):
  //   X_LIMIT_PIN (10) -> runs while HIGH, stops when LOW
  //   Y_LIMIT_PIN (9)  -> runs while LOW,  stops when HIGH
  unsigned long lastDebugPrint = 0;
  while (digitalRead(X_LIMIT_PIN) == HIGH || digitalRead(Y_LIMIT_PIN) == LOW) {
    if (digitalRead(X_LIMIT_PIN) == HIGH) stepperX.run();
    if (digitalRead(Y_LIMIT_PIN) == LOW) stepperY.run();

    // Throttled debug so Serial doesn't flood/slow down the stepper loop
    if (millis() - lastDebugPrint > 300) {
      lastDebugPrint = millis();
      Serial.print("[HOMING] X_LIMIT: "); Serial.print(digitalRead(X_LIMIT_PIN));
      Serial.print("  Y_LIMIT: "); Serial.print(digitalRead(Y_LIMIT_PIN));
      Serial.print("  X_pos: "); Serial.print(stepperX.currentPosition());
      Serial.print("  Y_pos: "); Serial.println(stepperY.currentPosition());
    }
  }

  // Stop motors and reset positions
  stepperX.setCurrentPosition(0);
  stepperY.setCurrentPosition(0);

  Serial.println("Homing complete. Both axes at (0,0).");
}


// ======================================================================================
// SETUP FUNCTION
// ======================================================================================
void setup() {
  Serial.begin(9600);
  Serial.println("Dispenser Machine Initializing...");

  // Initialize I2C
  Wire.begin(I2C_SLAVE_ADDRESS);
  Wire.onReceive(receiveEvent);
  Wire.onRequest(requestEvent);

  // Configure limit switches
  pinMode(X_LIMIT_PIN, INPUT_PULLUP);
  pinMode(Y_LIMIT_PIN, INPUT_PULLUP);

  // Enable stepper motors
  pinMode(ENABLE_PIN, OUTPUT);
  digitalWrite(ENABLE_PIN, HIGH);  // motors OFF when idle (no heating)

  // Configure steppers
  stepperX.setMaxSpeed(3000);
  stepperX.setAcceleration(3000);
  stepperX.setCurrentPosition(0);

  stepperY.setMaxSpeed(3000);
  stepperY.setAcceleration(3000);
  stepperY.setCurrentPosition(0);

  // Configure servo
  dispenserServo.attach(SERVO_PIN);
  dispenserServo.write(SERVO_CLOSED_ANGLE);
  delay(SERVO_DELAY);

  Serial.print("[I2C] Listening as slave address: 0x");
  Serial.println(I2C_SLAVE_ADDRESS, HEX);
  Serial.print("[LIMIT] Startup X_LIMIT_PIN(");
  Serial.print(X_LIMIT_PIN);
  Serial.print(")="); Serial.print(digitalRead(X_LIMIT_PIN));
  Serial.print("  Y_LIMIT_PIN(");
  Serial.print(Y_LIMIT_PIN);
  Serial.print(")="); Serial.println(digitalRead(Y_LIMIT_PIN));

  // Home axes on startup
  Serial.println("Starting homing sequence...");
  motorsEnable();
  homeAxes();
  motorsDisable();
  Serial.println("Homing finished. Ready to dispense.");
  i2cStatus = STATUS_READY;

  // --- Optional startup test (can remove in production) ---
  // Serial.println("--- RUNNING STARTUP TEST ---");
  // for (int i = 1; i <= 8; i++) dispenseProduct(i);
  // Serial.println("--- STARTUP TEST COMPLETE ---");
  // Serial.println("Waiting for I2C commands.");
}

// ======================================================================================
// MAIN LOOP
// ======================================================================================
void loop() {
  if (newCommandReceived) {
    newCommandReceived = false;
    dispenseProduct(dispenserID);
  }

  // Non-blocking stepper movement
  stepperX.run();
  stepperY.run();
}

// ======================================================================================
// I2C RECEIVE EVENT HANDLER
// ======================================================================================
void receiveEvent(int howMany) {
  if (Wire.available()) {
    int id = Wire.read();
    while (Wire.available()) Wire.read();  // drop any extra bytes

    if (i2cStatus == STATUS_BUSY) {
      // Already homing/dispensing: ignore (master should check status first)
      Serial.println("Command ignored: machine BUSY");
      return;
    }

    if (id >= 1 && id <= NUM_TRAYS && trayPositions[id][0] >= 0) {
      Serial.print("Received command to dispense product ID: ");
      Serial.println(id);
      dispenserID = id;
      i2cStatus = STATUS_BUSY;
      newCommandReceived = true;
    } else {
      Serial.print("Received invalid/unrecorded product ID: ");
      Serial.println(id);
      i2cStatus = STATUS_ERROR;
    }
  }
}

// ======================================================================================
// I2C REQUEST EVENT HANDLER (master reads 1 status byte)
// ======================================================================================
void requestEvent() {
  Wire.write((byte)i2cStatus);
}

// ======================================================================================
// DISPENSE PRODUCT FUNCTION
// ======================================================================================
void dispenseProduct(int id) {
  motorsEnable();  // motors ON only while working

  // Step 1: make sure the servo is CLOSED, then HOME first.
  // Motors were OFF while idle, so the position is re-established from the limit
  // switches before every dispense. (If already at home this finishes immediately.)
  dispenserServo.write(SERVO_CLOSED_ANGLE);
  delay(800);
  Serial.println("Step 1: Homing before dispense...");
  homeAxes();

  long targetX = trayPositions[id][0] * STEPS_PER_MM;
  long targetY = trayPositions[id][1] * STEPS_PER_MM;

  Serial.println("Starting dispense sequence...");
  Serial.print("Target Coordinates: (");
  Serial.print(targetX);
  Serial.print(", ");
  Serial.print(targetY);
  Serial.println(")");

  // Step 2: Move to Pre-Pull Position
  Serial.println("Step 2: Moving to Pre-Pull Position...");
  stepperX.moveTo(targetX);
  stepperY.moveTo(targetY - verticalOffset);
  stepperX.runToPosition();
  stepperY.runToPosition();

  // Step 3: Pull Tray
  Serial.println("Step 3: Pulling tray (opening servo)...");
  dispenserServo.write(SERVO_OPEN_ANGLE);
  delay(SERVO_DELAY);

  // Step 4: Move to Clear Position
  Serial.println("Step 4: Moving to Clear Position...");
  stepperY.moveTo(targetY + verticalOffset);
  stepperY.runToPosition();

  // Step 5: Close Tray
  Serial.println("Step 5: Closing tray...");
  dispenserServo.write(SERVO_CLOSED_ANGLE);
  delay(SERVO_DELAY);

  // Step 6: Move to Dispense Position
  Serial.println("Step 6: Moving to Dispense Position...");
  stepperX.moveTo(DOOR_X_MM * STEPS_PER_MM);
  stepperY.moveTo((DOOR_Y_MM * STEPS_PER_MM) + verticalOffset);
  stepperX.runToPosition();
  stepperY.runToPosition();

  // Step 7: Push Product
  Serial.println("Step 7: Pushing product...");
  dispenserServo.write(SERVO_OPEN_ANGLE);
  delay(SERVO_DELAY);

  // Step 8: Retract from Dispense
  Serial.println("Step 8: Retracting from dispense...");
  stepperY.moveTo((DOOR_Y_MM * STEPS_PER_MM) - verticalOffset);
  stepperY.runToPosition();

  // Step 9: Reset Servo
  Serial.println("Step 9: Resetting servo...");
  dispenserServo.write(SERVO_CLOSED_ANGLE);
  delay(SERVO_DELAY);

  // Step 10: Home Axes after dispense
  Serial.println("Step 10: Homing after dispense...");
  homeAxes();
  motorsDisable();  // motors OFF again -> stays cool

  i2cStatus = STATUS_DONE;
  Serial.println("Dispense sequence complete. Ready for next command.");
}
