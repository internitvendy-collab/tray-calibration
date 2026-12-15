import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:vendroid_calibration/data/calibration_store.dart';
import 'package:vendroid_calibration/data/models.dart';
import 'package:vendroid_calibration/data/profiles/machine_profile.dart';

void main() {
  late Directory temp;
  late FileCalibrationStore store;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('vendroid_cal');
    store = FileCalibrationStore(() async => temp);
  });

  tearDown(() {
    temp.deleteSync(recursive: true);
  });

  MachineRecord sample(String id) {
    final record =
        MachineRecord(
            id: id,
            name: 'Line 2 machine',
            profile: MachineProfile.jigMeasurement,
            trayCount: 3,
          )
          ..setPoint(PointId.dispense, const Position(x: 202.9, y: 452.9))
          ..setPoint(PointId.tray(1), const Position(x: 199, y: 56));
    record.recordTest(const TrayRecord(passed: true), 1);
    record.recordTest(
      const TrayRecord(passed: false, failure: 'Tray failed.'),
      2,
    );
    return record;
  }

  test(
    'save and load round-trips a record with points and test results',
    () async {
      await store.save(sample('NV-001'));
      final loaded = await store.load('NV-001');
      expect(loaded, isNotNull);
      expect(loaded!.name, 'Line 2 machine');
      expect(loaded.profile, MachineProfile.jigMeasurement);
      expect(loaded.trayCount, 3);
      expect(loaded.points[PointId.dispense]?.x, 202.9);
      expect(loaded.points[PointId.dispense]?.y, 452.9);
      expect(loaded.points[PointId.tray(1)]?.y, 56);
      expect(loaded.testResults[1]!.passed, isTrue);
      expect(loaded.testResults[2]!.passed, isFalse);
      expect(loaded.testResults[2]!.failure, 'Tray failed.');
    },
  );

  test('records are isolated per machine id', () async {
    final first = sample('NV-001');
    final second = sample('NV-002');
    await store.save(first);
    await store.save(second);
    final loaded = await store.load('NV-002');
    expect(loaded!.id, 'NV-002');
    expect((await store.list()).length, 2);
  });

  test(
    'load returns null for unknown machines and files stay sanitized',
    () async {
      expect(await store.load('NOPE'), isNull);
      await store.save(sample('machine with spaces/../evil'));
      final records = await store.list();
      expect(records, hasLength(1));
    },
  );

  test('delete removes one record; deleteAll clears everything', () async {
    await store.save(sample('NV-001'));
    await store.save(sample('NV-002'));
    await store.delete('NV-001');
    expect(await store.load('NV-001'), isNull);
    expect((await store.list()).length, 1);
    await store.deleteAll();
    expect(await store.list(), isEmpty);
  });

  test('pickup points keep only the y axis authoritative', () async {
    final record = sample('NV-001');
    record.setPoint(PointId.pickupFloor, const Position(x: 99, y: 20));
    expect(record.points[PointId.pickupFloor]?.y, 20);
  });
}
