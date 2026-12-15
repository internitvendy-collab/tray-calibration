import 'dart:async';

import 'package:vendroid_calibration/data/calibration_store.dart';
import 'package:vendroid_calibration/data/connection_settings.dart';
import 'package:vendroid_calibration/data/links/classic_spp_link.dart';
import 'package:vendroid_calibration/data/links/machine_link.dart';
import 'package:vendroid_calibration/data/models.dart';
import 'package:vendroid_calibration/data/protocol.dart';
import 'package:vendroid_calibration/data/storage.dart';

class MemoryConnectionStore implements ConnectionStore {
  var settings = const ConnectionSettings();

  @override
  Future<ConnectionSettings> restore() async => settings;

  @override
  Future<void> remember(ConnectionSettings settings) async {
    this.settings = settings;
  }
}

class ScriptedLink implements MachineLink {
  ScriptedLink([this.onRequest]);

  final void Function(ScriptedLink link, MachineRequest request)? onRequest;
  final sent = <MachineRequest>[];
  final _incoming = StreamController<String>.broadcast();

  @override
  Stream<String> get incoming => _incoming.stream;

  @override
  Future<void> connect() async {}

  @override
  Future<void> send(String message) async {
    final request = decodeMessage(message) as MachineRequest;
    sent.add(request);
    onRequest?.call(this, request);
  }

  void emit(MachineMessage message) => _incoming.add(encodeMessage(message));

  void reply(MachineRequest request, [JsonMap data = const {}]) =>
      emit(MachineReply.success(request.id, data));

  @override
  Future<void> disconnect() => _incoming.close();
}

class FakeClassicScanner implements ClassicScanner {
  final _devices = StreamController<SppDeviceOption>.broadcast();
  var scans = 0;

  @override
  Stream<SppDeviceOption> scan() {
    scans++;
    return _devices.stream;
  }

  void emit(SppDeviceOption device) => _devices.add(device);

  Future<void> close() => _devices.close();
}

class MemoryCalibrationStore implements CalibrationStore {
  final records = <String, MachineRecord>{};

  @override
  Future<List<MachineRecord>> list() async => records.values.toList();

  @override
  Future<MachineRecord?> load(String machineId) async => records[machineId];

  @override
  Future<void> save(MachineRecord record) async {
    records[record.id] = record;
  }

  @override
  Future<void> delete(String machineId) async {
    records.remove(machineId);
  }

  @override
  Future<void> deleteAll() async => records.clear();
}

const fixtureConfig = <String, Object?>{
  'unit': 'cm',
  'axes': ['x', 'y'],
  'tray_count': 3,
  'padding': 0.5,
  'limits': {'x_max': 60, 'y_max': 90},
  'steps': [0.1, 0.5, 2],
  'points': <String, Object?>{},
};
