/*****************************************************************************************
 * Nasta Vendy motor driver - Nano v6c (I2C + USB-OTG jig console)
 *
 * v6c changes (boot-time reliability on the real machine board):
 *   - The servo is NOT attached or moved in setup(). The old boot-time servo
 *     move + 3 s delay could brown out the Nano on weak USB-OTG power, so it
 *     reset-looped and never answered the app's 'P' probe. The servo is now
 *     attached on the first dispense instead.
 *   - LED_BUILTIN (D13) blinks 3x at every boot: if it blinks again every few
 *     seconds the board is resetting (power problem).
 *   - A POSITION line is printed once setup() is done, so the app sees data
 *     even if its first 'P' probes were lost during the bootloader window.
 *
 * Hardware:
 * - Arduino Nano (ATmega328P)
 * - CNC Shield v3, 2x A4988, 2x NEMA 17, servo dispenser
 *
 * The I2C side is unchanged from v6, so the old ESP32 v2 firmware keeps
 * working. The USB serial console additionally speaks the measurement-jig
 * ASCII dialect the Flutter app already uses for USB OTG:
 *   P / p              -> "POSITION  X = .. mm   Y = .. mm" (probe/query)
 *   on                 -> enable motors
 *   h                  -> home (requires limit switches)
 *   x+3.5 / x-2 / y+10 -> relative move, then prints the POSITION line
 *   r <tray>           -> replies RECORDED (the app owns the data)
 *
 * I2C slave address 0x01. Two protocols are accepted on the same bus:
 *
 * 1) Legacy (old ESP32 v2, unchanged):
 *      master WRITES one byte tray 1..15
 *      master READS  one status byte: 0 READY, 1 BUSY, 2 DONE, 3 ERROR
 *
 * 2) Framed (new ESP32 v3 / measurement jig bridge):
 *      master WRITES [0xA5, opcode, args...]
 *      master READS  12 bytes:
 *        [0] status (same 0..3)
 *        [1] flags  bit0 homed, bit1 X limit, bit2 Y limit
 *        [2..5] X position, int32 little-endian, in steps
 *        [6..9] Y position, int32 little-endian, in steps
 *        [10..11] last error, uint16 little-endian
 *
 *      opcodes:
 *        0x01 PING (keepalive)
 *        0x02 STATUS (read state)
 *        0x10 HOME
 *        0x11 JOG_X + int16 steps (relative)
 *        0x12 JOG_Y + int16 steps (relative)
 *        0x13 GOTO  + int16 x steps + int16 y steps (absolute)
 *        0x14 STOP
 *        0x20 DISPENSE + tray byte (1..15)
 *
 * Framed motion uses a 5 s keepalive: the master must send PING while a
 * JOG/GOTO is moving, otherwise the Nano stops for safety.
 *
 * Startup does NOT home. This makes bench flashing safe. The first legacy
 * dispense homes itself (as v5 did), and the new HOME command homes on demand.
 *
 * USB serial console (9600 baud) for bench checks:
 *   P                  print status/position
 *   H                  home (requires limit switches)
 *   J <dx_mm> <dy_mm>  relative move (requires homing first)
 *   G <x_mm> <y_mm>    absolute move (requires homing first)
 *   S                  stop
 *   D <tray>           dispense (homes first; motors move)
 *   on                 enable motors (app home prelude)
 *   x+<mm> / y-<mm>    relative move, prints POSITION line (app jog)
 *   r <tray>           reply RECORDED (app-owned calibration data)
 *   ?                  help
 *****************************************************************************************/

#include <Wire.h>
#include <AccelStepper.h>
#include <Servo.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
#include <ctype.h>

// --- Pin Definitions for CNC Shield v3 ---
#define X_STEP_PIN 5
#define X_DIR_PIN 2
#define Y_STEP_PIN 6
#define Y_DIR_PIN 3
#define ENABLE_PIN 8
#define SERVO_PIN 12

// Limit switches: matched to the working tray measurement tool.
#define X_LIMIT_PIN 10
#define Y_LIMIT_PIN 9

#define I2C_SLAVE_ADDRESS 1

// --- Servo / dispenser geometry (same as v5) ---
const int SERVO_OPEN_ANGLE = 20;
const int SERVO_CLOSED_ANGLE = 165;
const int SERVO_DELAY = 3000;
const int verticalOffset = 250;

const int DOOR_X_MM = 202;
const int DOOR_Y_MM = 452;

const int NUM_TRAYS = 15;
const int trayPositions[NUM_TRAYS + 1][2] = {
  { 0, 0 },        // 0 (unused)
  { 199, 56 },     // 1
  { 2, 60 },       // 2
  { 245, 195 },    // 3
  { 43, 202 },     // 4
  { 207, 312 },    // 5
  { 2, 327 },      // 6
  { 3, 458 },      // 7
  { 205, 588 },    // 8
  { -1, -1 },      // 9  not recorded yet
  { -1, -1 },      // 10 not recorded yet
  { -1, -1 },      // 11 not recorded yet
  { -1, -1 },      // 12 not recorded yet
  { -1, -1 },      // 13 not recorded yet
  { -1, -1 },      // 14 not recorded yet
  { -1, -1 },      // 15 not recorded yet
};

const float STEPS_PER_MM = 40.4368;
const float MAX_X_MM = 300.0;
const float MAX_Y_MM = 620.0;

const unsigned long HOMING_TIMEOUT_MS = 60000UL;
const unsigned long FRAME_KEEPALIVE_MS = 5000UL;

// --- Status ---
#define STATUS_READY 0
#define STATUS_BUSY 1
#define STATUS_DONE 2
#define STATUS_ERROR 3

// --- Error codes ---
#define ERR_NONE 0
#define ERR_INVALID_TRAY 1
#define ERR_HOMING_TIMEOUT 2
#define ERR_NOT_HOMED 3
#define ERR_LIMIT 4
#define ERR_BAD_FRAME 5
#define ERR_BAD_COMMAND 6
#define ERR_HEARTBEAT 7

// --- Framed protocol ---
#define I2C_PREFIX 0xA5
#define OP_PING 0x01
#define OP_STATUS 0x02
#define OP_HOME 0x10
#define OP_JOG_X 0x11
#define OP_JOG_Y 0x12
#define OP_GOTO 0x13
#define OP_STOP 0x14
#define OP_DISPENSE 0x20
#define RESP_LEGACY 0
#define RESP_FRAMED 1

// --- Objects ---
AccelStepper stepperX(AccelStepper::DRIVER, X_STEP_PIN, X_DIR_PIN);
AccelStepper stepperY(AccelStepper::DRIVER, Y_STEP_PIN, Y_DIR_PIN);
Servo dispenserServo;

// --- State shared with the I2C interrupt handlers ---
volatile byte i2cStatus = STATUS_READY;
volatile byte i2cResponseMode = RESP_LEGACY;
volatile uint16_t lastError = ERR_NONE;
volatile bool homed = false;

volatile bool legacyPending = false;
volatile int legacyTray = 0;

volatile bool framePending = false;
volatile byte pendingOp = 0;
volatile int16_t pendingA = 0;
volatile int16_t pendingB = 0;
volatile unsigned long lastKeepAliveMs = 0;

// --- Loop-only state ---
bool motionActive = false;
char serialBuf[24];
uint8_t serialLen = 0;

// ======================================================================================
// Helpers
// ======================================================================================
// Loop-only atomic update for state shared with I2C ISRs (uint16_t writes
// are non-atomic on 8-bit AVR). Do not call from inside an ISR.
void setStateAtomic(byte status, uint16_t err) {
  noInterrupts();
  i2cStatus = status;
  lastError = err;
  interrupts();
}

long mmToSteps(long mm) {
  return lround((float)mm * STEPS_PER_MM);
}

long stepsToMm10(long steps) {
  return lround((float)steps * 10.0 / STEPS_PER_MM);
}

bool validTarget(long xSteps, long ySteps) {
  long maxX = lround(MAX_X_MM * STEPS_PER_MM);
  long maxY = lround(MAX_Y_MM * STEPS_PER_MM);
  return xSteps >= 0 && xSteps <= maxX && ySteps >= 0 && ySteps <= maxY;
}

// Jig jogging is allowed before homing: without a homed zero the soft limits
// have no physical meaning, so the range is symmetric around the power-up
// origin. Press Home to establish 0 and the normal 0..max limits.
bool validJigTarget(long xSteps, long ySteps) {
  long maxX = lround(MAX_X_MM * STEPS_PER_MM);
  long maxY = lround(MAX_Y_MM * STEPS_PER_MM);
  if (homed) {
    return xSteps >= 0 && xSteps <= maxX && ySteps >= 0 && ySteps <= maxY;
  }
  return xSteps >= -maxX && xSteps <= maxX &&
         ySteps >= -maxY && ySteps <= maxY;
}

const char *statusName(byte status) {
  switch (status) {
    case STATUS_READY: return "READY";
    case STATUS_BUSY: return "BUSY";
    case STATUS_DONE: return "DONE";
    default: return "ERROR";
  }
}

void motorsEnable() {
  digitalWrite(ENABLE_PIN, LOW);
  delay(2);
}

void motorsDisable() {
  digitalWrite(ENABLE_PIN, HIGH);
}

// Attach the servo only when a dispense needs it. Attaching at power-up made the
// servo jump to its closed angle while the 5V rail was still weak. It stays
// attached afterwards so it keeps holding the tray like before.
void servoOn() {
  if (!dispenserServo.attached()) dispenserServo.attach(SERVO_PIN);
}

void printMm10(long mm10) {
  if (mm10 < 0) {
    Serial.print('-');
    mm10 = -mm10;
  }
  Serial.print(mm10 / 10);
  Serial.print('.');
  Serial.print(mm10 % 10);
}

void printStatusLine() {
  noInterrupts();
  byte st = i2cStatus;
  uint16_t err = lastError;
  bool isHomed = homed;
  interrupts();

  long x = stepperX.currentPosition();
  long y = stepperY.currentPosition();

  Serial.print(F("status="));
  Serial.print(st);
  Serial.print(F(" ("));
  Serial.print(statusName(st));
  Serial.print(F(") homed="));
  Serial.print(isHomed ? 1 : 0);
  Serial.print(F(" X_steps="));
  Serial.print(x);
  Serial.print(F(" Y_steps="));
  Serial.print(y);
  Serial.print(F(" X_mm="));
  printMm10(stepsToMm10(x));
  Serial.print(F(" Y_mm="));
  printMm10(stepsToMm10(y));
  Serial.print(F(" fw=6c"));
  Serial.print(F(" err="));
  Serial.println(err);
}

// The Flutter app's USB jig dialect reads this exact line shape:
// POSITION  X = 12.34 mm   Y = 45.67 mm
void printJigPosition() {
  Serial.print(F("POSITION  X = "));
  Serial.print((float)stepperX.currentPosition() / STEPS_PER_MM, 2);
  Serial.print(F(" mm   Y = "));
  Serial.print((float)stepperY.currentPosition() / STEPS_PER_MM, 2);
  Serial.println(F(" mm"));
}

void printHelp() {
  Serial.println(F("Commands: P=status, H=home, J <dx_mm> <dy_mm>, G <x_mm> <y_mm>, S=stop, D <tray>, ?=help"));
  Serial.println(F("App USB: p=position, on=motors, h=home, x+<mm>/x-<mm>, y+<mm>/y-<mm>"));
  Serial.println(F("Motors only move on H/J/G/D/x/y. Keep the machine clear."));
}

// ======================================================================================
// Motion
// ======================================================================================
bool homeAxes() {
  Serial.println(F("Homing both axes..."));
  stepperX.move(-1000000);
  stepperY.move(-1000000);

  unsigned long start = millis();
  unsigned long lastDebug = 0;

  while (digitalRead(X_LIMIT_PIN) == HIGH || digitalRead(Y_LIMIT_PIN) == LOW) {
    if (digitalRead(X_LIMIT_PIN) == HIGH) stepperX.run();
    if (digitalRead(Y_LIMIT_PIN) == LOW) stepperY.run();

    if (millis() - start > HOMING_TIMEOUT_MS) {
      stepperX.setCurrentPosition(stepperX.currentPosition());
      stepperY.setCurrentPosition(stepperY.currentPosition());
      homed = false;
      lastError = ERR_HOMING_TIMEOUT;
      Serial.println(F("HOMING TIMEOUT - check limit switches/power."));
      return false;
    }

    if (millis() - lastDebug > 300) {
      lastDebug = millis();
      Serial.print(F("[HOMING] X_LIMIT: ")); Serial.print(digitalRead(X_LIMIT_PIN));
      Serial.print(F("  Y_LIMIT: ")); Serial.print(digitalRead(Y_LIMIT_PIN));
      Serial.print(F("  X_pos: ")); Serial.print(stepperX.currentPosition());
      Serial.print(F("  Y_pos: ")); Serial.println(stepperY.currentPosition());
    }
  }

  stepperX.setCurrentPosition(0);
  stepperY.setCurrentPosition(0);
  homed = true;
  lastError = ERR_NONE;
  motionActive = false;
  Serial.println(F("Homing complete. Both axes at (0,0)."));
  return true;
}

void startMove(long xSteps, long ySteps) {
  if (!homed) {
    i2cStatus = STATUS_ERROR;
    lastError = ERR_NOT_HOMED;
    Serial.println(F("Move rejected: not homed. Send HOME first."));
    return;
  }
  if (!validTarget(xSteps, ySteps)) {
    i2cStatus = STATUS_ERROR;
    lastError = ERR_LIMIT;
    Serial.println(F("Move rejected: outside soft limits."));
    return;
  }

  motorsEnable();
  stepperX.moveTo(xSteps);
  stepperY.moveTo(ySteps);
  motionActive = true;
  lastKeepAliveMs = millis();
  i2cStatus = STATUS_BUSY;
  lastError = ERR_NONE;
}

void startRelative(long dxSteps, long dySteps) {
  startMove(stepperX.currentPosition() + dxSteps,
            stepperY.currentPosition() + dySteps);
}

void stopNow() {
  stepperX.setCurrentPosition(stepperX.currentPosition());
  stepperY.setCurrentPosition(stepperY.currentPosition());
  motionActive = false;
  motorsDisable();
}

void stopMotion() {
  if (!motionActive) {
    i2cStatus = STATUS_READY;
    return;
  }
  stepperX.stop();
  stepperY.stop();
  lastKeepAliveMs = millis();
}

void runMotion() {
  if (!motionActive) return;

  if (millis() - lastKeepAliveMs > FRAME_KEEPALIVE_MS) {
    stopNow();
    i2cStatus = STATUS_ERROR;
    lastError = ERR_HEARTBEAT;
    Serial.println(F("Keepalive lost - motion stopped."));
    return;
  }

  stepperX.run();
  stepperY.run();

  if (stepperX.distanceToGo() == 0 && stepperY.distanceToGo() == 0) {
    motionActive = false;
    motorsDisable();
    i2cStatus = STATUS_DONE;
    lastError = ERR_NONE;
  }
}

// ======================================================================================
// Dispense sequence (same behavior as v5, plus homing timeout handling)
// ======================================================================================
void dispenseProduct(int id) {
  if (id < 1 || id > NUM_TRAYS || trayPositions[id][0] < 0) {
    i2cStatus = STATUS_ERROR;
    lastError = ERR_INVALID_TRAY;
    Serial.println(F("Invalid/unrecorded tray."));
    return;
  }

  motorsEnable();
  motionActive = false;
  homed = false;

  servoOn();
  dispenserServo.write(SERVO_CLOSED_ANGLE);
  delay(800);

  Serial.println(F("Step 1: Homing before dispense..."));
  if (!homeAxes()) {
    motorsDisable();
    i2cStatus = STATUS_ERROR;
    lastError = ERR_HOMING_TIMEOUT;
    return;
  }

  long targetX = trayPositions[id][0] * STEPS_PER_MM;
  long targetY = trayPositions[id][1] * STEPS_PER_MM;

  Serial.println(F("Starting dispense sequence..."));
  Serial.print(F("Target Coordinates: ("));
  Serial.print(targetX);
  Serial.print(F(", "));
  Serial.print(targetY);
  Serial.println(F(")"));

  Serial.println(F("Step 2: Moving to Pre-Pull Position..."));
  stepperX.moveTo(targetX);
  stepperY.moveTo(targetY - verticalOffset);
  stepperX.runToPosition();
  stepperY.runToPosition();

  Serial.println(F("Step 3: Pulling tray (opening servo)..."));
  dispenserServo.write(SERVO_OPEN_ANGLE);
  delay(SERVO_DELAY);

  Serial.println(F("Step 4: Moving to Clear Position..."));
  stepperY.moveTo(targetY + verticalOffset);
  stepperY.runToPosition();

  Serial.println(F("Step 5: Closing tray..."));
  dispenserServo.write(SERVO_CLOSED_ANGLE);
  delay(SERVO_DELAY);

  Serial.println(F("Step 6: Moving to Dispense Position..."));
  stepperX.moveTo(DOOR_X_MM * STEPS_PER_MM);
  stepperY.moveTo((DOOR_Y_MM * STEPS_PER_MM) + verticalOffset);
  stepperX.runToPosition();
  stepperY.runToPosition();

  Serial.println(F("Step 7: Pushing product..."));
  dispenserServo.write(SERVO_OPEN_ANGLE);
  delay(SERVO_DELAY);

  Serial.println(F("Step 8: Retracting from dispense..."));
  stepperY.moveTo((DOOR_Y_MM * STEPS_PER_MM) - verticalOffset);
  stepperY.runToPosition();

  Serial.println(F("Step 9: Resetting servo..."));
  dispenserServo.write(SERVO_CLOSED_ANGLE);
  delay(SERVO_DELAY);

  Serial.println(F("Step 10: Homing after dispense..."));
  if (!homeAxes()) {
    motorsDisable();
    i2cStatus = STATUS_ERROR;
    lastError = ERR_HOMING_TIMEOUT;
    return;
  }

  motorsDisable();
  i2cStatus = STATUS_DONE;
  lastError = ERR_NONE;
  Serial.println(F("Dispense sequence complete. Ready for next command."));
}

// ======================================================================================
// I2C
// ======================================================================================
void enqueue(byte op, int16_t a = 0, int16_t b = 0) {
  if (i2cStatus == STATUS_BUSY) return;
  pendingOp = op;
  pendingA = a;
  pendingB = b;
  framePending = true;
  i2cStatus = STATUS_BUSY;
  lastError = ERR_NONE;
}

void badFrame() {
  i2cResponseMode = RESP_FRAMED;
  i2cStatus = STATUS_ERROR;
  lastError = ERR_BAD_FRAME;
}

void receiveEvent(int howMany) {
  if (howMany <= 0) return;
  byte first = Wire.read();

  // Legacy one-byte tray (old ESP32 v2). Tray values are 1..15, never 0xA5.
  if (first != I2C_PREFIX) {
    while (Wire.available()) Wire.read();
    i2cResponseMode = RESP_LEGACY;

    if (i2cStatus == STATUS_BUSY) return;
    if (first < 1 || first > NUM_TRAYS || trayPositions[first][0] < 0) {
      i2cStatus = STATUS_ERROR;
      lastError = ERR_INVALID_TRAY;
      return;
    }
    legacyTray = first;
    legacyPending = true;
    i2cStatus = STATUS_BUSY;
    lastError = ERR_NONE;
    return;
  }

  if (howMany < 2) {
    badFrame();
    return;
  }

  byte op = Wire.read();
  byte args[4];
  byte n = 0;
  while (Wire.available() && n < sizeof(args)) args[n++] = Wire.read();
  while (Wire.available()) Wire.read();

  i2cResponseMode = RESP_FRAMED;
  lastKeepAliveMs = millis();

  switch (op) {
    case OP_PING:
    case OP_STATUS:
      break;

    case OP_HOME:
      enqueue(OP_HOME);
      break;

    case OP_JOG_X:
      if (n < 2) { badFrame(); return; }
      enqueue(OP_JOG_X, (int16_t)((uint16_t)args[0] | ((uint16_t)args[1] << 8)));
      break;

    case OP_JOG_Y:
      if (n < 2) { badFrame(); return; }
      enqueue(OP_JOG_Y, (int16_t)((uint16_t)args[0] | ((uint16_t)args[1] << 8)));
      break;

    case OP_GOTO:
      if (n < 4) { badFrame(); return; }
      enqueue(OP_GOTO,
              (int16_t)((uint16_t)args[0] | ((uint16_t)args[1] << 8)),
              (int16_t)((uint16_t)args[2] | ((uint16_t)args[3] << 8)));
      break;

    case OP_STOP:
      pendingOp = OP_STOP;
      pendingA = 0;
      pendingB = 0;
      framePending = true;
      i2cStatus = STATUS_BUSY;
      break;

    case OP_DISPENSE:
      if (n < 1) { badFrame(); return; }
      if (args[0] < 1 || args[0] > NUM_TRAYS || trayPositions[args[0]][0] < 0) {
        i2cStatus = STATUS_ERROR;
        lastError = ERR_INVALID_TRAY;
        return;
      }
      enqueue(OP_DISPENSE, (int16_t)args[0]);
      break;

    default:
      i2cStatus = STATUS_ERROR;
      lastError = ERR_BAD_COMMAND;
      break;
  }
}

void requestEvent() {
  if (i2cResponseMode == RESP_LEGACY) {
    Wire.write((byte)i2cStatus);
    return;
  }

  uint8_t buf[12];
  buf[0] = (uint8_t)i2cStatus;

  uint8_t flags = 0;
  if (homed) flags |= 0x01;
  if (digitalRead(X_LIMIT_PIN) == LOW) flags |= 0x02;
  if (digitalRead(Y_LIMIT_PIN) == HIGH) flags |= 0x04;
  buf[1] = flags;

  int32_t x = (int32_t)stepperX.currentPosition();
  int32_t y = (int32_t)stepperY.currentPosition();
  buf[2] = (uint8_t)(x & 0xFF);
  buf[3] = (uint8_t)((x >> 8) & 0xFF);
  buf[4] = (uint8_t)((x >> 16) & 0xFF);
  buf[5] = (uint8_t)((x >> 24) & 0xFF);
  buf[6] = (uint8_t)(y & 0xFF);
  buf[7] = (uint8_t)((y >> 8) & 0xFF);
  buf[8] = (uint8_t)((y >> 16) & 0xFF);
  buf[9] = (uint8_t)((y >> 24) & 0xFF);

  uint16_t err = lastError;
  buf[10] = (uint8_t)(err & 0xFF);
  buf[11] = (uint8_t)((err >> 8) & 0xFF);

  Wire.write(buf, sizeof(buf));
}

// ======================================================================================
// Pending command dispatch
// ======================================================================================
void processPending() {
  noInterrupts();
  bool legacy = legacyPending;
  legacyPending = false;
  int tray = legacyTray;

  bool framed = framePending;
  framePending = false;
  byte op = pendingOp;
  int16_t a = pendingA;
  int16_t b = pendingB;
  interrupts();

  if (legacy) {
    dispenseProduct(tray);
    return;
  }
  if (!framed) return;

  switch (op) {
    case OP_HOME:
      motorsEnable();
      {
        bool ok = homeAxes();
        motorsDisable();
        i2cStatus = ok ? STATUS_DONE : STATUS_ERROR;
        lastError = ok ? ERR_NONE : ERR_HOMING_TIMEOUT;
      }
      break;

    case OP_JOG_X:
      startRelative((long)a, 0);
      break;

    case OP_JOG_Y:
      startRelative(0, (long)a);
      break;

    case OP_GOTO:
      startMove((long)a, (long)b);
      break;

    case OP_STOP:
      stopMotion();
      break;

    case OP_DISPENSE:
      dispenseProduct((int)a);
      break;

    default:
      i2cStatus = STATUS_ERROR;
      lastError = ERR_BAD_COMMAND;
      break;
  }
}

// ======================================================================================
// USB serial bench console
// ======================================================================================
void moveAxesBlocking(long xSteps, long ySteps) {
  if (!validTarget(xSteps, ySteps)) {
    Serial.println(F("Move rejected: outside soft limits."));
    return;
  }
  // Confirm receipt over serial BEFORE energizing A4988 drivers so a USB
  // drop during motorsEnable()/stepping is clearly distinguishable from a
  // dropped TX command, and jog at a gentler speed/accel to cut EMI surges.
  Serial.println(F("MOVING"));
  Serial.flush();
  stepperX.setMaxSpeed(1500);
  stepperX.setAcceleration(1500);
  stepperY.setMaxSpeed(1500);
  stepperY.setAcceleration(1500);
  motorsEnable();
  stepperX.moveTo(xSteps);
  stepperY.moveTo(ySteps);
  stepperX.runToPosition();
  stepperY.runToPosition();
  motorsDisable();
  stepperX.setMaxSpeed(3000);
  stepperX.setAcceleration(3000);
  stepperY.setMaxSpeed(3000);
  stepperY.setAcceleration(3000);
  motionActive = false;
  setStateAtomic(STATUS_READY, ERR_NONE);
  printStatusLine();
}

// Jig-dialect move: the app waits for a POSITION line, and treats BLOCKED as
// LIMIT_REACHED. Fractional millimetres (x+0.5) are supported here.
void moveAxesBlockingJig(long xSteps, long ySteps) {
  if (!validJigTarget(xSteps, ySteps)) {
    setStateAtomic(STATUS_READY, ERR_LIMIT);
    Serial.println(F("BLOCKED outside soft limits."));
    printJigPosition();
    return;
  }
  // Confirm receipt over serial BEFORE energizing A4988 drivers so a USB
  // drop during motorsEnable()/stepping is clearly distinguishable from a
  // dropped TX command, and jog at a gentler speed/accel to cut EMI surges.
  Serial.println(F("MOVING"));
  Serial.flush();
  stepperX.setMaxSpeed(1500);
  stepperX.setAcceleration(1500);
  stepperY.setMaxSpeed(1500);
  stepperY.setAcceleration(1500);
  motorsEnable();
  stepperX.moveTo(xSteps);
  stepperY.moveTo(ySteps);
  stepperX.runToPosition();
  stepperY.runToPosition();
  motorsDisable();
  stepperX.setMaxSpeed(3000);
  stepperX.setAcceleration(3000);
  stepperY.setMaxSpeed(3000);
  stepperY.setAcceleration(3000);
  motionActive = false;
  setStateAtomic(STATUS_READY, ERR_NONE);
  printJigPosition();
  printStatusLine();
}

void handleSerialLine(char *line) {
  while (*line == ' ') line++;
  char cmd = toupper((unsigned char)line[0]);
  if (cmd == '\0') return;

  if (cmd == 'P') {
    printJigPosition();
    printStatusLine();
    return;
  }
  if (cmd == '?') {
    printHelp();
    return;
  }
  if (cmd == 'S') {
    stopNow();
    setStateAtomic(STATUS_READY, ERR_NONE);
    Serial.println(F("Stopped."));
    printJigPosition();
    printStatusLine();
    return;
  }
  if (cmd == 'O') {
    motorsEnable();
    setStateAtomic(STATUS_READY, ERR_NONE);
    Serial.println(F("Motors on."));
    return;
  }
  if (cmd == 'R') {
    Serial.println(F("RECORDED"));
    return;
  }

  if (i2cStatus == STATUS_BUSY || motionActive) {
    Serial.println(F("Busy; wait for the current command to finish."));
    return;
  }

  if (cmd == 'H') {
    motorsEnable();
    bool ok = homeAxes();
    motorsDisable();
    setStateAtomic(ok ? STATUS_READY : STATUS_ERROR,
                   ok ? ERR_NONE : ERR_HOMING_TIMEOUT);
    printJigPosition();
    printStatusLine();
    return;
  }

  char *a1 = line + 1;
  while (*a1 == ' ') a1++;

  if (cmd == 'D') {
    int tray = atoi(a1);
    if (tray < 1 || tray > NUM_TRAYS || trayPositions[tray][0] < 0) {
      Serial.println(F("Invalid/unrecorded tray."));
      return;
    }
    dispenseProduct(tray);
    printStatusLine();
    return;
  }

  if (cmd == 'J' || cmd == 'G') {
    char *a2 = strchr(a1, ' ');
    if (a2 == NULL) {
      Serial.println(F("Usage: J <dx_mm> <dy_mm> or G <x_mm> <y_mm>"));
      return;
    }
    *a2++ = '\0';
    long x = atol(a1);
    long y = atol(a2);

    if (!homed) {
      Serial.println(F("Not homed. Send H first."));
      return;
    }

    long tx = (cmd == 'J') ? stepperX.currentPosition() + mmToSteps(x)
                           : mmToSteps(x);
    long ty = (cmd == 'J') ? stepperY.currentPosition() + mmToSteps(y)
                           : mmToSteps(y);

    i2cStatus = STATUS_BUSY;
    moveAxesBlocking(tx, ty);
    return;
  }

  // App jig jog: x+3.5, x-2, y+10, y-0.5 (fractional millimetres allowed).
  if (cmd == 'X' || cmd == 'Y') {
    char sign = *a1;
    if (sign == '+' || sign == '-') {
      float mm = atof(a1 + 1);
      if (mm <= 0.0f) {
        Serial.println(F("Usage: x+<mm> or y-<mm>"));
        return;
      }
      bool negative = sign == '-';
      // Before homing there is no trusted origin, so both directions are
      // allowed; the jig step sizes are small and the operator watches the
      // machine. Homing (H) restores the normal 0..max limits.
      long delta = lroundf(mm * STEPS_PER_MM);
      long tx = stepperX.currentPosition() +
                (cmd == 'X' ? (negative ? -delta : delta) : 0);
      long ty = stepperY.currentPosition() +
                (cmd == 'Y' ? (negative ? -delta : delta) : 0);
      i2cStatus = STATUS_BUSY;
      moveAxesBlockingJig(tx, ty);
      return;
    }
  }

  Serial.println(F("Unknown command. Send ? for help."));
}

void pollSerial() {
  while (Serial.available()) {
    char c = Serial.read();
    if (c == '\n' || c == '\r') {
      if (serialLen > 0) {
        serialBuf[serialLen] = '\0';
        handleSerialLine(serialBuf);
        serialLen = 0;
      }
    } else if (serialLen < sizeof(serialBuf) - 1) {
      serialBuf[serialLen++] = c;
    }
  }
}

// ======================================================================================
// Setup / loop
// ======================================================================================
void setup() {
  // Disable the stepper drivers first. A floating ENABLE pin is pulled low by
  // the A4988/DRV8825 and energises the motors, so do this before anything slow.
  pinMode(ENABLE_PIN, OUTPUT);
  digitalWrite(ENABLE_PIN, HIGH);

  // Boot marker: 3 short blinks. Repeating blinks = the Nano keeps resetting.
  pinMode(LED_BUILTIN, OUTPUT);
  for (uint8_t i = 0; i < 3; i++) {
    digitalWrite(LED_BUILTIN, HIGH);
    delay(60);
    digitalWrite(LED_BUILTIN, LOW);
    delay(60);
  }

  Serial.begin(9600);
  Serial.println();
  Serial.println(F("Nano v6c: Nasta dispenser + jog/position I2C + USB jig"));
  Serial.println(F("Legacy: 1-byte tray / 1-byte status"));
  Serial.println(F("Framed: 0xA5 opcode ... / 12-byte status"));

  Wire.begin(I2C_SLAVE_ADDRESS);
  Wire.onReceive(receiveEvent);
  Wire.onRequest(requestEvent);

  pinMode(X_LIMIT_PIN, INPUT_PULLUP);
  pinMode(Y_LIMIT_PIN, INPUT_PULLUP);


  stepperX.setMaxSpeed(3000);
  stepperX.setAcceleration(3000);
  stepperX.setCurrentPosition(0);

  stepperY.setMaxSpeed(3000);
  stepperY.setAcceleration(3000);
  stepperY.setCurrentPosition(0);

  // Servo is intentionally NOT attached here (see v6c notes). servoOn() runs
  // on the first dispense.

  i2cStatus = STATUS_READY;
  i2cResponseMode = RESP_LEGACY;
  lastError = ERR_NONE;
  homed = false;
  motionActive = false;
  lastKeepAliveMs = millis();

  Serial.println(F("Not homed at startup. Send H, or the first dispense will home."));
  printHelp();
  printStatusLine();
  printJigPosition();
}

void loop() {
  pollSerial();
  processPending();
  runMotion();
}