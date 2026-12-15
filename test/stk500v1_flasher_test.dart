import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:vendroid_calibration/data/calibration_store.dart';
import 'package:vendroid_calibration/data/flasher/intel_hex.dart';
import 'package:vendroid_calibration/data/flasher/nano_hex_patcher.dart';
import 'package:vendroid_calibration/data/flasher/stk500v1_flasher.dart';
import 'package:vendroid_calibration/data/models.dart';
import 'package:vendroid_calibration/data/profiles/machine_profile.dart';

class _FakeStk500Port implements Stk500Port {
  _FakeStk500Port({required this.failSync, this.corruptVerify = false});

  final bool failSync;
  final bool corruptVerify;
  final _input = StreamController<Uint8List>.broadcast();
  final flash = Uint8List(30720)..fillRange(0, 30720, 0xFF);
  final signalHistory = <String>[];

  var _wordAddr = 0;
  var _inProgMode = false;
  var _closed = false;

  @override
  Stream<Uint8List> get input => _input.stream;

  @override
  Future<void> setSignals({bool? dtr, bool? rts}) async {
    signalHistory.add('dtr=$dtr,rts=$rts');
  }

  @override
  Future<void> write(List<int> data) async {
    if (_closed || data.isEmpty) return;
    final cmd = data[0];
    switch (cmd) {
      case 0x30: // STK_GET_SYNC
        if (!failSync) {
          _input.add(Uint8List.fromList([0x14, 0x10]));
        }
      case 0x75: // STK_READ_SIGN
        _input.add(Uint8List.fromList([0x14, 0x1E, 0x95, 0x0F, 0x10]));
      case 0x50: // STK_ENTER_PROGMODE
        _inProgMode = true;
        _input.add(Uint8List.fromList([0x14, 0x10]));
      case 0x51: // STK_LEAVE_PROGMODE
        _inProgMode = false;
        _input.add(Uint8List.fromList([0x14, 0x10]));
      case 0x55: // STK_LOAD_ADDRESS
        _wordAddr = data[1] | (data[2] << 8);
        _input.add(Uint8List.fromList([0x14, 0x10]));
      case 0x64: // STK_PROG_PAGE
        if (_inProgMode) {
          final size = (data[1] << 8) | data[2];
          final byteAddr = _wordAddr << 1;
          flash.setRange(byteAddr, byteAddr + size, data.sublist(4, 4 + size));
        }
        _input.add(Uint8List.fromList([0x14, 0x10]));
      case 0x74: // STK_READ_PAGE
        final size = (data[1] << 8) | data[2];
        final byteAddr = _wordAddr << 1;
        final page = Uint8List.fromList(
          flash.sublist(byteAddr, byteAddr + size),
        );
        if (corruptVerify && byteAddr == 0) {
          page[0] ^= 0xFF;
        }
        _input.add(Uint8List.fromList([0x14, ...page, 0x10]));
    }
  }

  @override
  Future<void> close() async {
    _closed = true;
    await _input.close();
  }
}

void main() {
  test('IntelHexImage parses, patches, pages, and re-encodes', () {
    final original = Uint8List.fromList([
      0x01,
      0x02,
      0x03,
      0x04,
      0xAA,
      0xBB,
      0xCC,
      0xDD,
    ]);
    final hex = IntelHexImage.fromBytes(original).toHexString();
    final parsed = IntelHexImage.parse(hex);
    expect(parsed.bytes, original);
    parsed.writeInt32Le(4, 123456);
    expect(parsed.readInt32Le(4), 123456);
    final pages = parsed.toPages(pageSize: 128);
    expect(pages, hasLength(1));
    expect(pages.first[0], 0x01);
    expect(pages.first[127], 0xFF);
  });

  test(
    'patchNanoCalibrationHex patches real bundled Nano template offsets',
    () {
      final hexText = File('assets/firmware/nano_dispenser_v5.hex')
          .readAsStringSync();
      final metaText = File('assets/firmware/nano_dispenser_v5.meta.json')
          .readAsStringSync();
      final meta = NanoHexMeta.fromJsonString(metaText);

      final record =
          MachineRecord(
              id: 'NV-100',
              name: 'Hallway',
              profile: MachineProfile.jigMeasurement,
              trayCount: 4,
            )
            ..setPoint(PointId.dispense, const Position(x: 215.6, y: 460.2))
            ..setPoint(PointId.tray(1), const Position(x: 180.4, y: 72.1))
            ..setPoint(PointId.tray(2), const Position(x: 50, y: 120));

      final patched = patchNanoCalibrationHex(
        templateHex: hexText,
        meta: meta,
        record: record,
      );

      expect(patched.readInt32Le(meta.doorXOffset), 216);
      expect(patched.readInt32Le(meta.doorYOffset), 460);
      // Slot 0 remains {0, 0}.
      expect(patched.readInt32Le(meta.trayPositionsOffset), 0);
      expect(patched.readInt32Le(meta.trayPositionsOffset + 4), 0);
      // Slot 1 & 2 match measured coordinates; unrecorded slots become -1.
      expect(patched.readInt32Le(meta.trayPositionsOffset + 8), 180);
      expect(patched.readInt32Le(meta.trayPositionsOffset + 12), 72);
      expect(patched.readInt32Le(meta.trayPositionsOffset + 16), 50);
      expect(patched.readInt32Le(meta.trayPositionsOffset + 20), 120);
      expect(patched.readInt32Le(meta.trayPositionsOffset + 24), -1);
      expect(patched.readInt32Le(meta.trayPositionsOffset + 28), -1);
    },
  );

  test(
    'patchNanoCalibrationHex keeps the stock door when dispense is unset',
    () {
      final hexText = File('assets/firmware/nano_dispenser_v5.hex')
          .readAsStringSync();
      final meta = NanoHexMeta.fromJsonString(
        File('assets/firmware/nano_dispenser_v5.meta.json').readAsStringSync(),
      );
      final record =
          MachineRecord(
              id: 'NV-101',
              name: 'Hallway',
              profile: MachineProfile.jigMeasurement,
              trayCount: 1,
            )
            ..setPoint(PointId.tray(1), const Position(x: 180, y: 72));

      final patched = patchNanoCalibrationHex(
        templateHex: hexText,
        meta: meta,
        record: record,
      );

      expect(patched.readInt32Le(meta.doorXOffset), 202);
      expect(patched.readInt32Le(meta.doorYOffset), 452);
      expect(patched.readInt32Le(meta.trayPositionsOffset + 8), 180);
      expect(patched.readInt32Le(meta.trayPositionsOffset + 12), 72);
    },
  );

  test(
    'Stk500v1Flasher falls back from 115200 to 57600 and verifies pages',
    () async {
      final baudAttempts = <int>[];
      late _FakeStk500Port activePort;
      final flasher = Stk500v1Flasher(
        openPort: (_, baud) async {
          baudAttempts.add(baud);
          activePort = _FakeStk500Port(failSync: baud == 115200);
          return activePort;
        },
      );

      final payload = Uint8List.fromList(List.generate(300, (i) => i & 0xFF));
      final logs = <String>[];
      final stages = <String>[];
      await flasher.flash(
        deviceId: 'usb-1',
        image: IntelHexImage.fromBytes(payload),
        onProgress: (p) => stages.add(p.stage),
        onLog: logs.add,
      );

      expect(baudAttempts, [115200, 57600]);
      expect(activePort.flash.sublist(0, 300), payload);
      expect(activePort.signalHistory, contains('dtr=true,rts=true'));
      expect(stages.last, 'Flash complete');
      expect(logs.any((line) => line.contains('1E 95 0F')), isTrue);
    },
  );

  test(
    'Stk500v1Flasher fails when read-back verification detects a mismatch',
    () async {
      final flasher = Stk500v1Flasher(
        openPort: (_, _) async =>
            _FakeStk500Port(failSync: false, corruptVerify: true),
      );
      await expectLater(
        flasher.flash(
          deviceId: 'usb-1',
          image: IntelHexImage.fromBytes(Uint8List.fromList([1, 2, 3, 4])),
          baudRates: const [115200],
        ),
        throwsA(isA<Stk500Exception>()),
      );
    },
  );
}
