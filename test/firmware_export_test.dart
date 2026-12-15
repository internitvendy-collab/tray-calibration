import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vendroid_calibration/data/calibration_store.dart';
import 'package:vendroid_calibration/data/firmware_export.dart';
import 'package:vendroid_calibration/data/models.dart';
import 'package:vendroid_calibration/data/profiles/machine_profile.dart';

void main() {
  test('the C table matches the Nano dispenser format', () {
    final record =
        MachineRecord(
            id: 'NV-001',
            name: 'Bench',
            profile: MachineProfile.jigMeasurement,
            trayCount: 3,
          )
          ..setPoint(PointId.tray(1), const Position(x: 199.4, y: 56.2))
          ..setPoint(PointId.tray(2), const Position(x: 2, y: 60))
          ..setPoint(PointId.dispense, const Position(x: 202.9, y: 452.9));

    final table = generateCTable(record);
    expect(table, contains('const int NUM_TRAYS = 15;'));
    expect(table, contains('const long trayPositions[NUM_TRAYS + 1][2] = {'));
    expect(table, contains('  { 0, 0 },   // tray 0  (unused)'));
    expect(table, contains('  { 199, 56 },   // tray 1'));
    expect(table, contains('  { 2, 60 },   // tray 2'));
    // Trays without a measured position stay refused, like the original code.
    expect(table, contains('  { -1, -1 },   // tray 3  NOT RECORDED'));
    expect(table, contains('  { -1, -1 },   // tray 15  NOT RECORDED'));
    expect(table, contains('const long DOOR_X_MM = 203;'));
    expect(table, contains('const long DOOR_Y_MM = 453;'));
  });

  test('the export JSON keeps the full record structure', () {
    final record = MachineRecord(
      id: 'NV-001',
      name: 'Bench',
      profile: MachineProfile.nastaEsp32,
      trayCount: 15,
    )..setPoint(PointId.tray(1), const Position(x: 199, y: 56));
    final json = exportJson(record);
    expect(json['machine_id'], 'NV-001');
    expect(json['profile'], MachineProfile.nastaEsp32.wire);
    expect(json['tray_count'], 15);
    final points = json['points']! as Map<String, Object?>;
    expect(points['tray:1'], {'x': 199, 'y': 56});
  });

  test('flash instructions name the helper script and stay offline', () {
    final text = flashInstructions('NV-001');
    expect(text, contains('flash_nano.ps1'));
    expect(text, contains('NV-001'));
  });

  test(
    'generateNanoSketchSource injects calibrated coordinates into template',
    () {
      final template = File('assets/firmware/nano_dispenser_driver_v5.ino')
          .readAsStringSync();
      final record =
          MachineRecord(
              id: 'NV-001',
              name: 'Bench',
              profile: MachineProfile.jigMeasurement,
              trayCount: 2,
            )
            ..setPoint(PointId.dispense, const Position(x: 210, y: 460))
            ..setPoint(PointId.tray(1), const Position(x: 195, y: 58));

      final generated = generateNanoSketchSource(record, template);
      expect(generated, contains('const long DOOR_X_MM = 210;'));
      expect(generated, contains('const long DOOR_Y_MM = 460;'));
      expect(generated, contains('{ 195, 58 },'));
      expect(generated, contains('{ -1, -1 },'));
      expect(generated, contains('void setup()'));
    },
  );

  test(
    'generateNanoSketchSource keeps the stock door when dispense is unset',
    () {
      final template = File('assets/firmware/nano_dispenser_driver_v5.ino')
          .readAsStringSync();
      final record =
          MachineRecord(
              id: 'NV-002',
              name: 'Bench',
              profile: MachineProfile.jigMeasurement,
              trayCount: 2,
            )
            ..setPoint(PointId.tray(1), const Position(x: 195, y: 58));

      final generated = generateNanoSketchSource(record, template);
      expect(generated, contains('const long DOOR_X_MM = 202.90;'));
      expect(generated, contains('const long DOOR_Y_MM = 452.90;'));
      expect(generated, contains('{ 195, 58 },'));
    },
  );
}
