/*****************************************************************************************
 * TRAY TEACH / RECORD TOOL  (robot-arm style position training)
 *
 * Same pins + same homing logic as your tray_measurement.ino (NOT changed).
 *
 * HOW IT WORKS
 *  - Machine homes at start (0,0). From then on, the Arduino counts every step it
 *    sends, so it always knows the exact X/Y position in mm.
 *  - You JOG the axes with serial commands until the lifter is exactly at the tray,
 *    then type  r 1  (record tray 1).  Type  list  to get the finished table to paste
 *    into the dispenser code.
 *
 *  IMPORTANT: a stepper has no encoder. If you push the motor by hand, the Arduino
 *  CANNOT know it moved. That is why you jog with commands instead of by hand.
 *  (Command "off" releases the motors for hand-moving, but then you must re-home "h".)
 *
 * COMMANDS  (Serial Monitor 9600 baud, "Newline" line ending)
 *   a / d        jog X  - / +   by the current jog step
 *   s / w        jog Y  - / +   by the current jog step
 *   step 0.5     set jog step in mm (default 1)      e.g. step 10, step 0.2
 *   x+25  y-3.5  relative move in mm (same format as your old code)
 *   p            print current position
 *   r 1          RECORD current position as tray 1   (r 1 ... r 9)
 *   go 1         move to a recorded tray (to verify it)
 *   list         print all recorded trays as a ready-to-paste C array
 *   h            home both axes again
 *   off / on     release / re-enable motors  (after "on" send "h")
 *   speed 1500   set max speed (steps/s)   accel 1500  set acceleration
 *   help         show this list
 *****************************************************************************************/

#include <AccelStepper.h>

// --- Pin Definitions for CNC Shield v3 (UNCHANGED) ---
#define X_STEP_PIN 5
#define X_DIR_PIN 2
#define Y_STEP_PIN 6
#define Y_DIR_PIN 3
#define ENABLE_PIN 8
#define X_LIMIT_PIN 10
#define Y_LIMIT_PIN 9

const float STEPS_PER_MM = 40.4368;

// Soft travel limits (mm) - protects against typing a huge number. Edit if needed.
const float MAX_X_MM = 300.0;
const float MAX_Y_MM = 520.0;

const int NUM_SLOTS = 10;          // tray 0..9 (0 unused, same as dispenser table)
float recX[NUM_SLOTS];
float recY[NUM_SLOTS];
bool  recorded[NUM_SLOTS];

float jogMm = 1.0;
bool  homed = false;

AccelStepper stepperX(AccelStepper::DRIVER, X_STEP_PIN, X_DIR_PIN);
AccelStepper stepperY(AccelStepper::DRIVER, Y_STEP_PIN, Y_DIR_PIN);

char inBuf[24];
byte inLen = 0;

// Limit switch "triggered" states - taken from your homing code:
//   X homes while pin == HIGH  -> X triggered when LOW
//   Y homes while pin == LOW   -> Y triggered when HIGH
bool limitX() { return digitalRead(X_LIMIT_PIN) == LOW; }
bool limitY() { return digitalRead(Y_LIMIT_PIN) == HIGH; }

float posXmm() { return stepperX.currentPosition() / STEPS_PER_MM; }
float posYmm() { return stepperY.currentPosition() / STEPS_PER_MM; }

void printPos() {
  Serial.print(F("POSITION  X = "));
  Serial.print(posXmm(), 1);
  Serial.print(F(" mm   Y = "));
  Serial.print(posYmm(), 1);
  Serial.println(F(" mm"));
}

void printHelp() {
  Serial.println(F("a/d = X -/+   s/w = Y -/+   step N = jog size (mm)"));
  Serial.println(F("x+25 / y-3.5 = relative move (mm)"));
  Serial.println(F("p = position   r N = record tray N   go N = move to tray N"));
  Serial.println(F("list = print table   h = home   off/on = motors   speed N / accel N"));
}

// ---------------- HOMING (same logic as your tray_measurement.ino) ----------------
void homeAxes() {
  Serial.println("Homing both axes...");

  // Move both axes far in the negative direction
  stepperX.move(-1000000);
  stepperY.move(-1000000);

  // Run both until their respective limit switches are triggered
  while (digitalRead(Y_LIMIT_PIN) == LOW) {
    stepperY.run();
  }
  while (digitalRead(X_LIMIT_PIN) == HIGH) {
    stepperX.run();
  }

  // Stop motors and reset positions
  stepperX.setCurrentPosition(0);
  stepperY.setCurrentPosition(0);
  homed = true;

  Serial.println("Homing complete. Both axes at (0,0).");
}

// ---------------- MOVE (with soft limits + limit-switch safety) ----------------
void runMove(long tx, long ty) {
  if (!homed) {
    Serial.println(F("Not homed. Send 'on' (if off) then 'h'."));
    return;
  }
  long maxX = (long)(MAX_X_MM * STEPS_PER_MM);
  long maxY = (long)(MAX_Y_MM * STEPS_PER_MM);
  if (tx < 0 || ty < 0 || tx > maxX || ty > maxY) {
    Serial.println(F("BLOCKED: target outside 0..max range."));
    return;
  }

  bool negX = tx < stepperX.currentPosition();
  bool negY = ty < stepperY.currentPosition();

  stepperX.moveTo(tx);
  stepperY.moveTo(ty);

  while (stepperX.distanceToGo() != 0 || stepperY.distanceToGo() != 0) {
    // If we are moving toward home and the switch is hit, stop and re-zero that axis
    if (negX && limitX()) {
      stepperX.setCurrentPosition(0);
      negX = false;
      Serial.println(F("X limit switch hit -> X reset to 0"));
    }
    if (negY && limitY()) {
      stepperY.setCurrentPosition(0);
      negY = false;
      Serial.println(F("Y limit switch hit -> Y reset to 0"));
    }
    stepperX.run();
    stepperY.run();
  }
  printPos();
}

void jog(float dxMm, float dyMm) {
  runMove(stepperX.currentPosition() + lround(dxMm * STEPS_PER_MM),
          stepperY.currentPosition() + lround(dyMm * STEPS_PER_MM));
}

// ---------------- RECORD / LIST / GO ----------------
bool validSlot(int id) {
  if (id < 1 || id >= NUM_SLOTS) {
    Serial.print(F("Tray number must be 1.."));
    Serial.println(NUM_SLOTS - 1);
    return false;
  }
  return true;
}

void recordTray(int id) {
  if (!validSlot(id)) return;
  if (!homed) { Serial.println(F("Not homed.")); return; }
  recX[id] = posXmm();
  recY[id] = posYmm();
  recorded[id] = true;
  Serial.print(F("RECORDED tray "));
  Serial.print(id);
  Serial.print(F(":  X = "));
  Serial.print(recX[id], 1);
  Serial.print(F("  Y = "));
  Serial.print(recY[id], 1);
  Serial.print(F("   ->  { "));
  Serial.print(lround(recX[id]));
  Serial.print(F(", "));
  Serial.print(lround(recY[id]));
  Serial.println(F(" },"));
}

void goTray(int id) {
  if (!validSlot(id)) return;
  if (!recorded[id]) { Serial.println(F("That tray is not recorded yet.")); return; }
  Serial.print(F("Going to tray "));
  Serial.println(id);
  runMove(lround(recX[id] * STEPS_PER_MM), lround(recY[id] * STEPS_PER_MM));
}

void listTrays() {
  Serial.println(F("// ---- copy this into your dispenser code ----"));
  Serial.println(F("const long trayPositions[][2] = {"));
  for (int i = 0; i < NUM_SLOTS; i++) {
    Serial.print(F("  { "));
    if (recorded[i]) {
      Serial.print(lround(recX[i]));
      Serial.print(F(", "));
      Serial.print(lround(recY[i]));
      Serial.print(F(" },   // tray "));
      Serial.print(i);
      Serial.print(F("  (X="));
      Serial.print(recX[i], 1);
      Serial.print(F(" Y="));
      Serial.print(recY[i], 1);
      Serial.println(F(")"));
    } else {
      Serial.print(F("0, 0 },   // tray "));
      Serial.print(i);
      Serial.println(i == 0 ? F("  (unused)") : F("  NOT RECORDED"));
    }
  }
  Serial.println(F("};"));
}

// ---------------- COMMAND PARSER ----------------
void handleCommand(char* c) {
  while (*c == ' ') c++;
  if (*c == 0) return;

  if (!strcmp(c, "help") || !strcmp(c, "?")) { printHelp(); return; }
  if (!strcmp(c, "p"))    { printPos(); return; }
  if (!strcmp(c, "list")) { listTrays(); return; }
  if (!strcmp(c, "h"))    { homeAxes(); return; }

  if (!strcmp(c, "off")) {
    digitalWrite(ENABLE_PIN, HIGH);
    homed = false;
    Serial.println(F("Motors OFF (free to move by hand, no heat). Position is now UNKNOWN."));
    Serial.println(F("WARNING: a vertical axis may drop. Send 'on' then 'h' to continue."));
    return;
  }
  if (!strcmp(c, "on")) {
    digitalWrite(ENABLE_PIN, LOW);
    delay(2);
    homed = false;
    Serial.println(F("Motors ON. Send 'h' to home."));
    return;
  }

  if (!strcmp(c, "a")) { jog(-jogMm, 0); return; }
  if (!strcmp(c, "d")) { jog(+jogMm, 0); return; }
  if (!strcmp(c, "s")) { jog(0, -jogMm); return; }
  if (!strcmp(c, "w")) { jog(0, +jogMm); return; }

  if (!strncmp(c, "step ", 5)) {
    float v = atof(c + 5);
    if (v > 0 && v <= 100) {
      jogMm = v;
      Serial.print(F("Jog step = "));
      Serial.print(jogMm, 2);
      Serial.println(F(" mm"));
    } else {
      Serial.println(F("Use step between 0.1 and 100"));
    }
    return;
  }
  if (!strncmp(c, "speed ", 6)) {
    float v = atof(c + 6);
    if (v >= 50 && v <= 4000) {
      stepperX.setMaxSpeed(v);
      stepperY.setMaxSpeed(v);
      Serial.print(F("Max speed = "));
      Serial.println(v, 0);
    } else {
      Serial.println(F("Use speed 50..4000"));
    }
    return;
  }
  if (!strncmp(c, "accel ", 6)) {
    float v = atof(c + 6);
    if (v >= 50 && v <= 10000) {
      stepperX.setAcceleration(v);
      stepperY.setAcceleration(v);
      Serial.print(F("Acceleration = "));
      Serial.println(v, 0);
    } else {
      Serial.println(F("Use accel 50..10000"));
    }
    return;
  }
  if (!strncmp(c, "r ", 2))  { recordTray(atoi(c + 2)); return; }
  if (!strncmp(c, "go ", 3)) { goTray(atoi(c + 3)); return; }

  // relative move like x+25 or y-3.5
  if ((c[0] == 'x' || c[0] == 'y') && (c[1] == '+' || c[1] == '-')) {
    float mm = atof(c + 1);
    if (c[0] == 'x') jog(mm, 0);
    else             jog(0, mm);
    return;
  }

  Serial.println(F("Unknown command. Type 'help'."));
}

// ---------------- SETUP / LOOP ----------------
void setup() {
  Serial.begin(9600);
  Serial.println(F("Tray Teach/Record tool"));

  pinMode(ENABLE_PIN, OUTPUT);
  digitalWrite(ENABLE_PIN, LOW);   // motors ON (needed to hold position while teaching)

  pinMode(X_LIMIT_PIN, INPUT_PULLUP);
  pinMode(Y_LIMIT_PIN, INPUT_PULLUP);

  stepperX.setMaxSpeed(3000);
  stepperX.setAcceleration(3000);
  stepperX.setCurrentPosition(0);

  stepperY.setMaxSpeed(3000);
  stepperY.setAcceleration(3000);
  stepperY.setCurrentPosition(0);

  homeAxes();
  printHelp();
  printPos();
}

void loop() {
  while (Serial.available() > 0) {
    char ch = Serial.read();
    if (ch == '\n' || ch == '\r') {
      if (inLen > 0) {
        inBuf[inLen] = 0;
        inLen = 0;
        handleCommand(inBuf);
      }
    } else if (inLen < sizeof(inBuf) - 1) {
      inBuf[inLen++] = tolower(ch);
    }
  }
}