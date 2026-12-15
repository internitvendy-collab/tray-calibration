/*****************************************************************************************
 * 2-Axis Product Dispenser Machine Controller with Homing   (v2 - heat/idle fix)
 *
 * Hardware:
 *  - Arduino Nano + CNC Shield v3 + 2x A4988 + 2x NEMA17 + 1x Servo
 *
 * I2C: Slave Address 0x01, command = single byte (tray ID 1..9)
 *
 * CHANGES vs previous version (PIN NUMBERS NOT CHANGED):
 *  1. MOTOR HEAT FIX: ENABLE pin was held LOW forever -> both steppers were
 *     energized (full holding current) even when idle -> hot motors/drivers.
 *     Now drivers are DISABLED (EN = HIGH) whenever the machine is idle, exactly
 *     like medvendy (motorDisable() after every move). They are enabled only
 *     while homing / dispensing.
 *  2. Homing timeout: homing can no longer loop forever if a limit switch is
 *     disconnected/broken (motors stop, error is printed, drivers disabled).
 *  3. BUSY protection: new I2C commands are ignored while a dispense is running
 *     (previously one could be queued and run later by surprise).
 *  4. Tray ID 0 is rejected: its coordinates are (0,0) and "Y - verticalOffset"
 *     would drive Y to a NEGATIVE position, i.e. past the home switch.
 *     All Y targets are also clamped to >= 0 for the same reason.
 *  5. No Serial.print inside the I2C interrupt handler (can block / corrupt
 *     timing). Messages are printed from loop() instead.
 *****************************************************************************************/

#include <Wire.h>
#include <AccelStepper.h>
#include <Servo.h>

// --- Pin Definitions for CNC Shield v3 (UNCHANGED) ---
#define X_STEP_PIN 5
#define X_DIR_PIN 2
#define Y_STEP_PIN 6
#define Y_DIR_PIN 3
#define ENABLE_PIN 8      // shared, ACTIVE LOW (LOW = motors on, HIGH = motors off)
#define SERVO_PIN 12

// Limit Switch Pins (UNCHANGED)
#define X_LIMIT_PIN 9
#define Y_LIMIT_PIN 10

// --- I2C Configuration ---
#define I2C_SLAVE_ADDRESS 1

// --- Servo Configuration ---
const int SERVO_OPEN_ANGLE = 20;
const int SERVO_CLOSED_ANGLE = 165;
const int SERVO_DELAY = 3000;  // ms to wait for servo to move

// --- Dispensing Sequence Parameters ---
const long verticalOffset = 250;  // Steps to move above/below the tray for servo action
const long dispense_tray = 9;

// --- Safety ---
const unsigned long HOMING_TIMEOUT_MS = 30000;  // max time allowed for one homing run

// --- Product Coordinate Data ---
const long trayPositions[][2] = {
  { 0, 0 },
  { 232, 93 },
  { 0, 87 },
  { 240, 224 },
  { 119, 227 },
  { 0, 233 },
  { 242, 346 },
  { 120, 347 },
  { 0, 350 },
  { 233, 481 },
};

const int NUM_PRODUCTS = sizeof(trayPositions) / sizeof(trayPositions[0]);
const float STEPS_PER_MM = 40.4368;

// --- Global Objects ---
AccelStepper stepperX(AccelStepper::DRIVER, X_STEP_PIN, X_DIR_PIN);
AccelStepper stepperY(AccelStepper::DRIVER, Y_STEP_PIN, Y_DIR_PIN);
Servo dispenserServo;

// --- State Variables ---
volatile bool newCommandReceived = false;
volatile int  dispenserID = 0;
volatile bool busy = true;          // true during setup/homing/dispensing
volatile bool rxBusyReject = false; // set by ISR, printed in loop()
volatile bool rxInvalid = false;    // set by ISR, printed in loop()
volatile int  rxInvalidVal = 0;
bool homed = false;

// ======================================================================================
// MOTOR ENABLE / DISABLE  (this is what stops the heating)
// ======================================================================================
void motorsEnable() {
  digitalWrite(ENABLE_PIN, LOW);   // A4988 ON
  delay(2);                        // let the driver wake up before the first step
}

void motorsDisable() {
  digitalWrite(ENABLE_PIN, HIGH);  // A4988 OFF -> no holding current -> no heat
}

// ======================================================================================
// HOMING FUNCTION  (returns true on success, false on timeout)
// Caller must call motorsEnable() before and motorsDisable() after.
// ======================================================================================
bool homeAxes() {
  Serial.println(F("Homing both axes..."));

  stepperX.move(-1000000);
  stepperY.move(-1000000);

  // Polarity matched to tray_measurement.ino (tested/working):
  //   X_LIMIT_PIN (9)  -> stop when LOW  (keeps running while HIGH)
  //   Y_LIMIT_PIN (10) -> stop when HIGH (keeps running while LOW)
  unsigned long startMs = millis();
  unsigned long lastDebugPrint = 0;
  while (digitalRead(X_LIMIT_PIN) == HIGH || digitalRead(Y_LIMIT_PIN) == LOW) {
    if (digitalRead(X_LIMIT_PIN) == HIGH) stepperX.run();
    if (digitalRead(Y_LIMIT_PIN) == LOW)  stepperY.run();

    if (millis() - startMs > HOMING_TIMEOUT_MS) {
      // Cancel motion and leave position unknown
      stepperX.setCurrentPosition(stepperX.currentPosition());
      stepperY.setCurrentPosition(stepperY.currentPosition());
      Serial.println(F("[ERROR] Homing TIMEOUT - check limit switches/wiring!"));
      homed = false;
      return false;
    }

    if (millis() - lastDebugPrint > 300) {
      lastDebugPrint = millis();
      Serial.print(F("[HOMING] X_LIMIT: ")); Serial.print(digitalRead(X_LIMIT_PIN));
      Serial.print(F("  Y_LIMIT: ")); Serial.print(digitalRead(Y_LIMIT_PIN));
      Serial.print(F("  X_pos: ")); Serial.print(stepperX.currentPosition());
      Serial.print(F("  Y_pos: ")); Serial.println(stepperY.currentPosition());
    }
  }

  stepperX.setCurrentPosition(0);
  stepperY.setCurrentPosition(0);
  homed = true;

  Serial.println(F("Homing complete. Both axes at (0,0)."));
  return true;
}

// ======================================================================================
// SETUP FUNCTION
// ======================================================================================
void setup() {
  Serial.begin(9600);
  Serial.println(F("Dispenser Machine Initializing..."));

  // Motors OFF first (write HIGH before making it an output -> no enable glitch)
  digitalWrite(ENABLE_PIN, HIGH);
  pinMode(ENABLE_PIN, OUTPUT);

  // Limit switches
  pinMode(X_LIMIT_PIN, INPUT_PULLUP);
  pinMode(Y_LIMIT_PIN, INPUT_PULLUP);

  // Steppers
  stepperX.setMaxSpeed(3000);
  stepperX.setAcceleration(3000);
  stepperX.setCurrentPosition(0);

  stepperY.setMaxSpeed(3000);
  stepperY.setAcceleration(3000);
  stepperY.setCurrentPosition(0);

  // Servo
  dispenserServo.attach(SERVO_PIN);
  dispenserServo.write(SERVO_CLOSED_ANGLE);
  delay(SERVO_DELAY);

  // I2C (commands arriving before we are ready are rejected via busy flag)
  Wire.begin(I2C_SLAVE_ADDRESS);
  Wire.onReceive(receiveEvent);

  Serial.print(F("[I2C] Listening as slave address: 0x"));
  Serial.println(I2C_SLAVE_ADDRESS, HEX);
  Serial.print(F("[LIMIT] Startup X_LIMIT_PIN("));
  Serial.print(X_LIMIT_PIN);
  Serial.print(F(")=")); Serial.print(digitalRead(X_LIMIT_PIN));
  Serial.print(F("  Y_LIMIT_PIN("));
  Serial.print(Y_LIMIT_PIN);
  Serial.print(F(")=")); Serial.println(digitalRead(Y_LIMIT_PIN));

  // Home on startup, then switch motors OFF again
  Serial.println(F("Starting homing sequence..."));
  motorsEnable();
  homeAxes();
  motorsDisable();

  busy = false;
  Serial.println(F("Ready. Motors disabled while idle (no heating)."));
}

// ======================================================================================
// MAIN LOOP
// ======================================================================================
void loop() {
  // Messages queued by the I2C interrupt handler
  if (rxBusyReject) {
    rxBusyReject = false;
    Serial.println(F("[CMD] IGNORED - machine BUSY"));
  }
  if (rxInvalid) {
    rxInvalid = false;
    Serial.print(F("Received invalid product ID: "));
    Serial.println(rxInvalidVal);
  }

  if (newCommandReceived) {
    newCommandReceived = false;
    int id = dispenserID;
    Serial.print(F("Received command to dispense product ID: "));
    Serial.println(id);
    dispenseProduct(id);
  }

  // Idle: nothing to move (distanceToGo == 0) and motors are disabled
  stepperX.run();
  stepperY.run();
}

// ======================================================================================
// I2C RECEIVE EVENT HANDLER  (kept short - no Serial here)
// ======================================================================================
void receiveEvent(int howMany) {
  if (Wire.available()) {
    int id = Wire.read();
    while (Wire.available()) Wire.read();  // drop any extra bytes

    if (busy) { rxBusyReject = true; return; }

    // ID 0 is (0,0) -> would push Y below home, so it is not allowed
    if (id >= 1 && id < NUM_PRODUCTS) {
      dispenserID = id;
      busy = true;
      newCommandReceived = true;
    } else {
      rxInvalidVal = id;
      rxInvalid = true;
    }
  }
}

// ======================================================================================
// DISPENSE PRODUCT FUNCTION
// ======================================================================================
void dispenseProduct(int id) {
  busy = true;
  motorsEnable();   // energize ONLY for the duration of the job

  // If a previous homing failed, try again before moving anywhere
  if (!homed) {
    Serial.println(F("Not homed - homing first..."));
    if (!homeAxes()) {
      motorsDisable();
      busy = false;
      Serial.println(F("Dispense ABORTED - homing failed."));
      return;
    }
  }

  long targetX = trayPositions[id][0] * STEPS_PER_MM;
  long targetY = trayPositions[id][1] * STEPS_PER_MM;

  long prePullY = targetY - verticalOffset;
  if (prePullY < 0) prePullY = 0;   // never go below home

  long dispX = trayPositions[dispense_tray][0] * STEPS_PER_MM;
  long dispY = trayPositions[dispense_tray][1] * STEPS_PER_MM;
  long dispPreY  = dispY + verticalOffset;
  long dispPostY = dispY - verticalOffset;
  if (dispPostY < 0) dispPostY = 0;

  Serial.println(F("Starting dispense sequence..."));
  Serial.print(F("Target Coordinates: ("));
  Serial.print(targetX);
  Serial.print(F(", "));
  Serial.print(targetY);
  Serial.println(F(")"));

  // Step 2: Move to Pre-Pull Position
  Serial.println(F("Step 2: Moving to Pre-Pull Position..."));
  stepperX.moveTo(targetX);
  stepperY.moveTo(prePullY);
  stepperX.runToPosition();
  stepperY.runToPosition();

  // Step 3: Pull Tray
  Serial.println(F("Step 3: Pulling tray (opening servo)..."));
  dispenserServo.write(SERVO_OPEN_ANGLE);
  delay(SERVO_DELAY);

  // Step 4: Move to Clear Position
  Serial.println(F("Step 4: Moving to Clear Position..."));
  stepperY.moveTo(targetY + verticalOffset);
  stepperY.runToPosition();

  // Step 5: Close Tray
  Serial.println(F("Step 5: Closing tray..."));
  dispenserServo.write(SERVO_CLOSED_ANGLE);
  delay(SERVO_DELAY);

  // Step 6: Move to Dispense Position
  Serial.println(F("Step 6: Moving to Dispense Position..."));
  stepperX.moveTo(dispX);
  stepperY.moveTo(dispPreY);
  stepperX.runToPosition();
  stepperY.runToPosition();

  // Step 7: Push Product
  Serial.println(F("Step 7: Pushing product..."));
  dispenserServo.write(SERVO_OPEN_ANGLE);
  delay(SERVO_DELAY);

  // Step 8: Retract from Dispense
  Serial.println(F("Step 8: Retracting from dispense..."));
  stepperY.moveTo(dispPostY);
  stepperY.runToPosition();

  // Step 9: Reset Servo
  Serial.println(F("Step 9: Resetting servo..."));
  dispenserServo.write(SERVO_CLOSED_ANGLE);
  delay(SERVO_DELAY);

  // Step 10: Home Axes after dispense
  Serial.println(F("Step 10: Homing after dispense..."));
  homeAxes();

  // DONE -> motors OFF so they stay cool while idle
  motorsDisable();
  busy = false;

  Serial.println(F("Dispense sequence complete. Motors disabled. Ready for next command."));
}
