# Vendroid Calibration: Copilot rules

Flutter (Android) app with one job: calibrating vending machine trays by Bluetooth, USB or the
in-app Simulator. `PLAN.md` is the specification. Follow it.

## Scope
- Build only the calibration app: Connect and Calibrate screens.
- No sync, backup, user entry, dashboard, machine software or firmware.
- The in-app Simulator and the on-device walkthrough in `integration_test/` are for testing this
  app only. The repository has no mock machine or firmware.

## Stay open for real hardware
- The simulator is just one connection option. Never make it the default path in code,
  and never remove or bypass the real links because they cannot be tested yet.
- No hard-coded address, port, PIN, baud rate, tray count, axes, limits or steps in screens,
  Session, or links. Editable defaults (such as baud 115200) are fine. The Simulator may keep
  fixed sample device values (`mm`, 600/900 limits, 1/5/20 steps, tray 3 fails by design);
  every other path must read these from the machine.
- Dispense, pickup floor, and pickup ceiling belong to the whole machine; every tray owns its own
  X/Y pickup position, and the machine brings picked items to the single `dispense` point. Tray
  count is variable (8-10 is typical) with no fixed cap in the app.
- Keep Bluetooth universal. Prefer NUS, but never require its UUIDs: auto-select HM-10
  `FFE0/FFE1` or any service with a writable characteristic and a notifying/indicating one.
  Keep the write-with-response fallback, the notification settle delay, and acceptance of both
  newline and complete-object JSON replies. `test/ble_endpoints_test.dart` covers this chooser.
- The user can always disconnect and choose another device. No lockout, no one-time setup.

## Code
- Follow the folder structure, protocol and dependency list in PLAN.md. Add no other packages
  without asking. Add packages with `flutter pub add` so versions are current. The only extra
  dev dependency is `integration_test` (Flutter SDK) for on-device runs.
- Null-safe Dart, `const` where possible, small focused widgets. Split a file when it grows past
  roughly 700 lines or mixes concerns; the largest existing file is
  `lib/screens/calibrate_screen.dart` (about 680 lines), so keep it from growing further.
- Screens call `Session`; only `Session` (and its part files) calls `MachineClient`.
- State with `ChangeNotifier` and `ListenableBuilder`. `Session` is split into parts for
  connection, calibration, testing, and messages.
- Protocol names, JSON encode/decode, and error codes live only in `lib/data/protocol.dart`.
- Comments: one line at the top of each file saying what it does, then comments only to explain
  why (safety, protocol). The repo currently keeps roughly 1% comment lines, so do not pad them.

## UI
- Material 3, light theme, one accent color; red is used only for STOP and errors.
- Touch targets at least 56 dp; arrows at least 72 dp.
- Plain words ("Save position", not "Commit calibration"). Status is text plus icon.
- No sidebar or charts. Use standard Material motion and the existing stage map; dialogs and
  sheets open without custom animation.

## Safety
- One tap sends one `jog`. No press-and-hold or auto-repeat.
- Never assume a movement or save succeeded; wait for the machine's reply.
- Never hard-code units, limits or step sizes outside the Simulator's sample device values.
- Send `stop` on background/focus loss and treat an unknown command outcome as link loss.

## Working method
- Build the phases in PLAN.md in order.
- After each change run `dart format .`, `flutter analyze` and `flutter test`; fix all issues
  before moving on.
- For the full app flow on a phone, run the Simulator walkthrough:
  `flutter test integration_test/sim_walkthrough_test.dart -d <device-id>` (step banner on the
  phone, 35 steps, 8 trays grown to 10). This covers the app only, not real Bluetooth/USB/motor
  hardware.
- When asked to build the whole app, continue through all phases without waiting for approval.
- If a detail is unclear, pick the simplest safe option and record it in `NOTES.md`.
  Stop and ask only if you cannot continue.
- Never delete or weaken a test to make it pass. If a host widget test fails on a narrow test
  viewport, fix the layout or the scroll handling, not the assertions.
- Never claim something works unless you ran it. List untested items in `NOTES.md`.
- Real Bluetooth, USB, motor, limit-switch, and emergency-stop checks are not covered by the
  automated tests; follow `HARDWARE_SETUP_BN.md` before operating hardware.
