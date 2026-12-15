// Generates the calibration artifacts that can be flashed or shared:
// the C `trayPositions` table in the exact Nano format, and a full JSON export.

import 'calibration_store.dart';
import 'models.dart';

String generateCTable(MachineRecord record) {
  final slots = 15; // The Nano dispenser accepts trays 1..15.
  final buffer = StringBuffer()
    ..writeln('// ---- copy this into your dispenser code ----')
    ..writeln('const int NUM_TRAYS = $slots;')
    ..writeln('const long trayPositions[NUM_TRAYS + 1][2] = {')
    ..writeln('  { 0, 0 },   // tray 0  (unused)');
  for (var tray = 1; tray <= slots; tray++) {
    final position = record.points[PointId.tray(tray)];
    if (position == null) {
      buffer.writeln('  { -1, -1 },   // tray $tray  NOT RECORDED');
    } else {
      buffer.writeln(
        '  { ${_mm(position.x)}, ${_mm(position.y)} },   // tray $tray'
        '  (X=${position.x} Y=${position.y})',
      );
    }
  }
  final dispense = record.points[PointId.dispense];
  buffer
    ..writeln('};')
    ..writeln('// Door (pickup) position, from the saved dispense point:');
  if (dispense == null) {
    buffer
      ..writeln('// NOT SET — keep the original DOOR_X_MM/DOOR_Y_MM values so')
      ..writeln('// the stock firmware door position is not overwritten.')
      ..writeln('// const long DOOR_X_MM = ...;')
      ..writeln('// const long DOOR_Y_MM = ...;');
  } else {
    buffer
      ..writeln('const long DOOR_X_MM = ${_mm(dispense.x)};')
      ..writeln('const long DOOR_Y_MM = ${_mm(dispense.y)};');
  }
  return buffer.toString();
}

// The Nano stores millimetres as integer `long` constants.
String _mm(num? value) => value == null ? '-1' : value.round().toString();

/// Injects the machine's calibrated `NUM_TRAYS`, `trayPositions`, `DOOR_X_MM`,
/// and `DOOR_Y_MM` into a copy of the Nano sketch template.
String generateNanoSketchSource(MachineRecord record, String templateSource) {
  const slots = 15;
  final rows = <String>['  { 0, 0 },        // 0  (unused)'];
  for (var tray = 1; tray <= slots; tray++) {
    final pos = record.points[PointId.tray(tray)];
    if (pos == null) {
      rows.add('  { -1, -1 },      // $tray  NOT RECORDED');
    } else {
      rows.add(
        '  { ${_mm(pos.x)}, ${_mm(pos.y)} },     // $tray'
        '  (X=${pos.x} Y=${pos.y})',
      );
    }
  }
  final dispense = record.points[PointId.dispense];
  var output = templateSource;
  output = output.replaceFirst(
    RegExp(r'const\s+int\s+NUM_TRAYS\s*=\s*\d+\s*;'),
    'const int NUM_TRAYS = $slots;',
  );
  output = output.replaceFirst(
    RegExp(r'const\s+long\s+trayPositions\[[^\]]*\]\[2\]\s*=\s*\{[\s\S]*?\};'),
    'const long trayPositions[NUM_TRAYS + 1][2] = {\n${rows.join('\n')}\n};',
  );
  if (dispense != null) {
    output = output.replaceFirst(
      RegExp(r'const\s+long\s+DOOR_X_MM\s*=\s*[^;]+;'),
      'const long DOOR_X_MM = ${_mm(dispense.x)};',
    );
    output = output.replaceFirst(
      RegExp(r'const\s+long\s+DOOR_Y_MM\s*=\s*[^;]+;'),
      'const long DOOR_Y_MM = ${_mm(dispense.y)};',
    );
  }
  return output;
}

JsonMap exportJson(MachineRecord record) => record.toJson();

// Instructions that travel with every exported points bundle.
String flashInstructions(String machineId) =>
    '''
Vendroid Calibration — points bundle for machine $machineId
===========================================================

The Nano dispenser keeps its tray table compiled into the firmware, so saved
calibration reaches the machine by reflashing a GENERATED COPY of the original
sketch. The original hardware code is never edited.

This Android build does not flash the Nano. Copy the C table into the Nano
sketch (or use the PC script below) and upload it with Arduino IDE / arduino-cli.

Files in this bundle:
  * calibration.json   — full saved calibration for this machine
  * c_table.txt        — the generated trayPositions block (for reference)

On a PC with Arduino CLI installed:

  1. Unzip this bundle.
  2. Run:
       powershell -ExecutionPolicy Bypass -File flash_nano.ps1 ^
         -Port COM7 ^
         -Export calibration.json ^
         -Sketch "path\\to\\nano_dispenser_driver_v5.ino"

     The script copies the original sketch, replaces only NUM_TRAYS,
     trayPositions and DOOR_X_MM/DOOR_Y_MM with the measured values, compiles
     and flashes it to the Nano.

First-time setup (once per PC):
  * Install Arduino CLI: https://arduino.github.io/arduino-cli/
  * arduino-cli core update-index
  * arduino-cli core install arduino:avr
''';
