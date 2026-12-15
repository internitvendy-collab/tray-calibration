#include <AccelStepper.h>
#include <Servo.h>

// CNC Shield V3 Pin Configuration
#define X_STEP_PIN 5
#define X_DIR_PIN  2
#define Y_STEP_PIN 6
#define Y_DIR_PIN  3
#define ENABLE_PIN 8

#define X_LIMIT_PIN 10
#define Y_LIMIT_PIN 9

// Servo (same pin and angles as the dispenser code)
#define SERVO_PIN 12
#define SERVO_OPEN_ANGLE   20
#define SERVO_CLOSED_ANGLE 165

#define STEPS_PER_MM 40.4368

AccelStepper stepperX(AccelStepper::DRIVER, X_STEP_PIN, X_DIR_PIN);
AccelStepper stepperY(AccelStepper::DRIVER, Y_STEP_PIN, Y_DIR_PIN);
Servo dispenserServo;

float jogMM = 1.0;
bool homed = false;

int servoAngle = SERVO_CLOSED_ANGLE;
int servoStep = 5;

void motorsOn() {
  digitalWrite(ENABLE_PIN, LOW);
}

void motorsOff() {
  digitalWrite(ENABLE_PIN, HIGH);
}

void moveServo(int angle) {
  angle = constrain(angle, 0, 180);
  servoAngle = angle;
  dispenserServo.write(servoAngle);

  Serial.print("Servo Angle: ");
  Serial.print(servoAngle);
  Serial.println(" deg");
}

void printPosition() {
  float xMM = stepperX.currentPosition() / STEPS_PER_MM;
  float yMM = stepperY.currentPosition() / STEPS_PER_MM;

  Serial.println();
  Serial.println("----- MEASURED POSITION -----");
  Serial.print("X Steps: ");
  Serial.println(stepperX.currentPosition());
  Serial.print("Y Steps: ");
  Serial.println(stepperY.currentPosition());

  Serial.print("X: ");
  Serial.print(xMM, 2);
  Serial.println(" mm");

  Serial.print("Y: ");
  Serial.print(yMM, 2);
  Serial.println(" mm");

  Serial.print("Servo: ");
  Serial.print(servoAngle);
  Serial.println(" deg");
  Serial.println("-----------------------------");
}

bool homeAxes() {
  Serial.println("Homing started...");
  motorsOn();

  stepperX.setMaxSpeed(1000);
  stepperY.setMaxSpeed(1000);

  stepperX.moveTo(-1000000);
  stepperY.moveTo(-1000000);

  unsigned long startTime = millis();

  while (digitalRead(X_LIMIT_PIN) == HIGH ||
         digitalRead(Y_LIMIT_PIN) == LOW) {

    if (millis() - startTime > 120000UL) {
      Serial.println("ERROR: Homing timeout!");
      motorsOff();
      homed = false;
      return false;
    }

    if (digitalRead(X_LIMIT_PIN) == HIGH) {
      stepperX.run();
    }

    if (digitalRead(Y_LIMIT_PIN) == LOW) {
      stepperY.run();
    }
  }

  stepperX.setCurrentPosition(0);
  stepperY.setCurrentPosition(0);

  homed = true;

  Serial.println("Homing Complete!");
  printPosition();

  return true;
}

void moveAxis(AccelStepper &motor, long steps) {
  if (!homed) {
    Serial.println("Please Home first! Type H");
    return;
  }

  motorsOn();

  motor.move(steps);

  while (motor.distanceToGo() != 0) {
    motor.run();
  }
}

void showHelp() {
  Serial.println();
  Serial.println("===== TRAY MEASUREMENT TOOL =====");
  Serial.println("H       = Home");
  Serial.println("A       = X Negative");
  Serial.println("D       = X Positive");
  Serial.println("W       = Y Positive");
  Serial.println("S       = Y Negative");
  Serial.println("P       = Print Position");
  Serial.println("STEP 1  = Set Jog Distance (mm)");
  Serial.println("X+25    = Move X +25 mm");
  Serial.println("X-25    = Move X -25 mm");
  Serial.println("Y+25    = Move Y +25 mm");
  Serial.println("Y-25    = Move Y -25 mm");
  Serial.println("--- SERVO ---");
  Serial.println("OPEN    = Servo to open angle (20)");
  Serial.println("CLOSE   = Servo to closed angle (165)");
  Serial.println("SERVO 90 = Servo to exact angle (0-180)");
  Serial.println("Q       = Servo angle -  (by SSTEP)");
  Serial.println("E       = Servo angle +  (by SSTEP)");
  Serial.println("SSTEP 5 = Set servo jog step (degrees)");
  Serial.println("--- MOTORS ---");
  Serial.println("ON      = Motors ON");
  Serial.println("OFF     = Motors OFF");
  Serial.println("HELP    = Show Commands");
  Serial.println("================================");
}

void setup() {
  Serial.begin(9600);

  pinMode(ENABLE_PIN, OUTPUT);
  pinMode(X_LIMIT_PIN, INPUT_PULLUP);
  pinMode(Y_LIMIT_PIN, INPUT_PULLUP);

  motorsOff();

  stepperX.setMaxSpeed(3000);
  stepperX.setAcceleration(1500);

  stepperY.setMaxSpeed(3000);
  stepperY.setAcceleration(1500);

  dispenserServo.attach(SERVO_PIN);
  dispenserServo.write(servoAngle);   // start at closed angle

  Serial.println("Tray Measurement Tool Ready");
  showHelp();
}

void loop() {
  if (!Serial.available()) return;

  String command = Serial.readStringUntil('\n');
  command.trim();
  command.toUpperCase();

  if (command == "H") {
    homeAxes();
  }

  else if (command == "P") {
    printPosition();
  }

  else if (command == "A") {
    moveAxis(stepperX, -(long)(jogMM * STEPS_PER_MM));
    printPosition();
  }

  else if (command == "D") {
    moveAxis(stepperX, (long)(jogMM * STEPS_PER_MM));
    printPosition();
  }

  else if (command == "W") {
    moveAxis(stepperY, (long)(jogMM * STEPS_PER_MM));
    printPosition();
  }

  else if (command == "S") {
    moveAxis(stepperY, -(long)(jogMM * STEPS_PER_MM));
    printPosition();
  }

  else if (command.startsWith("STEP ")) {
    jogMM = command.substring(5).toFloat();

    if (jogMM > 0) {
      Serial.print("Jog Distance Set: ");
      Serial.print(jogMM);
      Serial.println(" mm");
    }
  }

  else if (command.startsWith("X+") || command.startsWith("X-")) {
    float mm = command.substring(1).toFloat();
    long steps = (long)(mm * STEPS_PER_MM);
    moveAxis(stepperX, steps);
    printPosition();
  }

  else if (command.startsWith("Y+") || command.startsWith("Y-")) {
    float mm = command.substring(1).toFloat();
    long steps = (long)(mm * STEPS_PER_MM);
    moveAxis(stepperY, steps);
    printPosition();
  }

  // ---------------- SERVO COMMANDS ----------------
  else if (command == "OPEN") {
    moveServo(SERVO_OPEN_ANGLE);
  }

  else if (command == "CLOSE") {
    moveServo(SERVO_CLOSED_ANGLE);
  }

  else if (command.startsWith("SERVO ")) {
    moveServo(command.substring(6).toInt());
  }

  else if (command == "Q") {
    moveServo(servoAngle - servoStep);
  }

  else if (command == "E") {
    moveServo(servoAngle + servoStep);
  }

  else if (command.startsWith("SSTEP ")) {
    int v = command.substring(6).toInt();

    if (v > 0 && v <= 90) {
      servoStep = v;
      Serial.print("Servo Jog Step Set: ");
      Serial.print(servoStep);
      Serial.println(" deg");
    } else {
      Serial.println("Use SSTEP between 1 and 90");
    }
  }

  else if (command == "ON") {
    motorsOn();
    Serial.println("Motors Enabled");
  }

  else if (command == "OFF") {
    motorsOff();
    Serial.println("Motors Disabled");
  }

  else if (command == "HELP") {
    showHelp();
  }

  else {
    Serial.println("Invalid Command! Type HELP");
  }
}
