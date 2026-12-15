import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:vendroid_calibration/data/calibration_store.dart';
import 'package:vendroid_calibration/data/flasher/stk500v1_flasher.dart';
import 'package:vendroid_calibration/data/links/simulator_link.dart';
import 'package:vendroid_calibration/data/models.dart';
import 'package:vendroid_calibration/data/profiles/machine_profile.dart';
import 'package:vendroid_calibration/data/simulator.dart';
import 'package:vendroid_calibration/main.dart';
import 'package:vendroid_calibration/screens/firmware_flash_screen.dart';
import 'package:vendroid_calibration/state/session.dart';
import 'package:vendroid_calibration/widgets/material.dart';

import 'support/fakes.dart';

class _MemoryCalibrationStore implements CalibrationStore {
  final _records = <String, MachineRecord>{};

  @override
  Future<List<MachineRecord>> list() async => _records.values.toList();

  @override
  Future<MachineRecord?> load(String machineId) async => _records[machineId];

  @override
  Future<void> save(MachineRecord record) async {
    _records[record.id] = record;
  }

  @override
  Future<void> delete(String machineId) async {
    _records.remove(machineId);
  }

  @override
  Future<void> deleteAll() async => _records.clear();
}

class _UiFakeStk500Port implements Stk500Port {
  final _input = StreamController<Uint8List>.broadcast();
  final flash = Uint8List(30720)..fillRange(0, 30720, 0xFF);
  var _wordAddr = 0;

  @override
  Stream<Uint8List> get input => _input.stream;

  @override
  Future<void> setSignals({bool? dtr, bool? rts}) async {}

  @override
  Future<void> write(List<int> data) async {
    if (data.isEmpty) return;
    switch (data[0]) {
      case 0x30 || 0x50 || 0x51:
        _input.add(Uint8List.fromList([0x14, 0x10]));
      case 0x75:
        _input.add(Uint8List.fromList([0x14, 0x1E, 0x95, 0x0F, 0x10]));
      case 0x55:
        _wordAddr = data[1] | (data[2] << 8);
        _input.add(Uint8List.fromList([0x14, 0x10]));
      case 0x64:
        final size = (data[1] << 8) | data[2];
        final byteAddr = _wordAddr << 1;
        flash.setRange(byteAddr, byteAddr + size, data.sublist(4, 4 + size));
        _input.add(Uint8List.fromList([0x14, 0x10]));
      case 0x74:
        final size = (data[1] << 8) | data[2];
        final byteAddr = _wordAddr << 1;
        _input.add(
          Uint8List.fromList([
            0x14,
            ...flash.sublist(byteAddr, byteAddr + size),
            0x10,
          ]),
        );
    }
  }

  @override
  Future<void> close() => _input.close();
}

void main() {
  testWidgets(
    'Data & flash is accessible offline, edits coordinates, and uploads to Nano',
    (tester) async {
      tester.view.physicalSize = const Size(430, 920);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final calibrationStore = _MemoryCalibrationStore();
      final record =
          MachineRecord(
              id: 'NV-202',
              name: 'Lobby Nano',
              profile: MachineProfile.jigMeasurement,
              trayCount: 2,
            )
            ..setPoint(PointId.dispense, const Position(x: 205, y: 450))
            ..setPoint(PointId.tray(1), const Position(x: 199, y: 56));
      await calibrationStore.save(record);

      final session = Session(
        store: MemoryConnectionStore(),
        calibrationStore: calibrationStore,
        listUsbDevices: () async => const [
          (id: '/dev/bus/usb/001/002', label: 'FT232R USB UART (002)'),
        ],
        createLink: (_) => SimulatorLink(Simulator()),
      );
      addTearDown(session.dispose);

      await tester.pumpWidget(CalibrationApp(session: session));
      await tester.tap(find.text('Data & points'));
      await tester.pumpAndSettle();

      expect(find.text('Lobby Nano'), findsOneWidget);
      expect(find.text('X 199   Y 56 mm'), findsOneWidget);

      // Edit Tray 1 coordinates right in the UI.
      await tester.tap(find.byTooltip('Edit Tray 1'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'X (mm)'), '188');
      await tester.enterText(find.widgetWithText(TextField, 'Y (mm)'), '64');
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();

      expect(find.text('X 188   Y 64 mm'), findsOneWidget);

      // Open FirmwareFlashScreen with an injected STK500v1 fake port.
      final loaded = (await calibrationStore.load('NV-202'))!;
      late _UiFakeStk500Port fakePort;
      await tester.pumpWidget(
        MaterialApp(
          home: FirmwareFlashScreen(
            session: session,
            record: loaded,
            flasher: Stk500v1Flasher(
              openPort: (_, _) async => fakePort = _UiFakeStk500Port(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tab 1 shows generated sketch with edited Tray 1 coordinates.
      final codeField = tester.widget<TextField>(find.byType(TextField).first);
      expect(codeField.controller!.text, contains('{ 188, 64 }'));

      // Modify C++ code and save.
      final updatedCode = codeField.controller!.text.replaceFirst(
        'SERVO_OPEN_ANGLE = 20;',
        'SERVO_OPEN_ANGLE = 25;',
      );
      codeField.controller!.text = updatedCode;
      await tester.tap(find.text('Save code'));
      await tester.pumpAndSettle();
      expect(
        (await calibrationStore.load('NV-202'))!.customFirmware,
        contains('SERVO_OPEN_ANGLE = 25;'),
      );

      // Switch to Upload tab and flash patched binary directly to Nano.
      await tester.tap(find.text('Upload to Nano'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Flash calibrated binary to Nano'));
      await tester.tap(find.text('Flash calibrated binary to Nano'));
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump(const Duration(milliseconds: 150));
      }
      await tester.pumpAndSettle();
      await tester.ensureVisible(
        find.text(
          'Successfully flashed calibrated firmware onto Arduino Nano!',
        ),
      );

      expect(
        find.text(
          'Successfully flashed calibrated firmware onto Arduino Nano!',
        ),
        findsOneWidget,
      );
      expect(fakePort.flash.take(10), isNot(everyElement(0xFF)));
      await tester.pumpWidget(const SizedBox());
    },
  );
}
