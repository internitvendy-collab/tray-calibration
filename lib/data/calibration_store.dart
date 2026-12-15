// Persists per-machine calibration records as JSON files on the device.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import 'models.dart';
import 'profiles/machine_profile.dart';
import 'profiles/profile_adapter_link.dart';

class MachineRecord {
  MachineRecord({
    required this.id,
    required this.name,
    required this.profile,
    this.trayCount = 9,
    this.padding = 5,
    Map<MachineAxis, num>? limits,
    this.steps = const [1, 5, 20],
    Map<PointId, Position>? points,
    Map<int, TrayRecord>? testResults,
    this.testSummary,
    this.customFirmware,
    DateTime? updatedAt,
  }) : limits = limits ?? const {MachineAxis.x: 300, MachineAxis.y: 520},
       points = points ?? {},
       testResults = testResults ?? {},
       updatedAt = updatedAt ?? DateTime.now().toUtc();

  final String id;
  String name;
  final MachineProfile profile;
  int trayCount;
  num padding;
  Map<MachineAxis, num> limits;
  List<num> steps;
  Map<PointId, Position> points;
  Map<int, TrayRecord> testResults;
  ({String message, bool failed})? testSummary;
  String? customFirmware;
  DateTime updatedAt;

  Position? point(PointId id) => points[id];

  void setPoint(PointId id, Position position) {
    points[id] = Position(
      x: id.isPickup ? points[id]?.x ?? position.x : position.x,
      y: position.y,
    );
    updatedAt = DateTime.now().toUtc();
  }

  void applySettings(int count, num newPadding) {
    trayCount = count;
    padding = newPadding;
    points.removeWhere((point, _) => (point.tray ?? 0) > count);
    updatedAt = DateTime.now().toUtc();
  }

  void recordTest(TrayRecord result, int tray) {
    testResults[tray] = result;
    updatedAt = DateTime.now().toUtc();
  }

  JsonMap configJson() => {
    'unit': 'mm',
    'axes': ['x', 'y'],
    'tray_count': trayCount,
    'padding': padding,
    'limits': {'x_max': limits[MachineAxis.x], 'y_max': limits[MachineAxis.y]},
    'steps': steps,
    'points': {
      for (final entry in points.entries) entry.key.wire: entry.value.toJson(),
    },
  };

  MachineConfig config() => MachineConfig.fromJson(configJson());

  JsonMap toJson() => {
    'machine_id': id,
    'name': name,
    'profile': profile.wire,
    'tray_count': trayCount,
    'padding': padding,
    'limits': {'x_max': limits[MachineAxis.x], 'y_max': limits[MachineAxis.y]},
    'steps': steps,
    'points': {
      for (final entry in points.entries) entry.key.wire: entry.value.toJson(),
    },
    'test_results': {
      for (final entry in testResults.entries)
        '${entry.key}': entry.value.toJson(),
    },
    if (testSummary != null)
      'test_summary': {
        'message': testSummary!.message,
        'failed': testSummary!.failed,
      },
    if (customFirmware != null) 'custom_firmware': customFirmware,
    'updated_at': updatedAt.toIso8601String(),
  };

  factory MachineRecord.fromJson(JsonMap json) {
    final id = json['machine_id'];
    final profileWire = json['profile'];
    if (id is! String || id.isEmpty || profileWire is! String) {
      throw const FormatException('Invalid machine record');
    }
    final rawPoints = json['points'];
    final rawLimits = json['limits'];
    final rawResults = json['test_results'];
    final rawSummary = json['test_summary'];
    final limitsJson = rawLimits is Map<String, Object?>
        ? rawLimits
        : const <String, Object?>{};
    final resultsJson = rawResults is Map<String, Object?>
        ? rawResults
        : const <String, Object?>{};
    final summaryJson = rawSummary is JsonMap ? rawSummary : null;
    return MachineRecord(
      id: id,
      name: json['name'] is String ? json['name'] as String : id,
      profile: MachineProfile.parse(profileWire),
      trayCount: json['tray_count'] is int && json['tray_count'] as int > 0
          ? json['tray_count'] as int
          : 9,
      padding: json['padding'] is num ? json['padding'] as num : 5,
      limits: {
        MachineAxis.x: (limitsJson['x_max'] as num?) ?? 300,
        MachineAxis.y: (limitsJson['y_max'] as num?) ?? 520,
      },
      steps: json['steps'] is List
          ? List<num>.unmodifiable(
              (json['steps'] as List<Object?>).whereType<num>(),
            )
          : const [1, 5, 20],
      points: {
        if (rawPoints is JsonMap)
          for (final MapEntry(key: wire, value: value) in rawPoints.entries)
            if (PointId.parse(wire) case final PointId point?
                when value is JsonMap)
              point: Position.fromJson(value),
      },
      testResults: {
        for (final MapEntry(key: key, value: value) in resultsJson.entries)
          if (int.tryParse(key) case final int tray? when value is JsonMap)
            tray: TrayRecord.fromJson(value),
      },
      testSummary: summaryJson == null
          ? null
          : (
              message: summaryJson['message'] is String
                  ? summaryJson['message'] as String
                  : '',
              failed: summaryJson['failed'] == true,
            ),
      customFirmware: json['custom_firmware'] is String
          ? json['custom_firmware'] as String
          : null,
      updatedAt:
          DateTime.tryParse('${json['updated_at']}') ?? DateTime.now().toUtc(),
    );
  }
}

class TrayRecord {
  const TrayRecord({required this.passed, this.failure});

  factory TrayRecord.fromJson(JsonMap json) => TrayRecord(
    passed: json['passed'] == true,
    failure: json['failure'] is String ? json['failure'] as String : null,
  );

  final bool passed;
  final String? failure;

  JsonMap toJson() => {
    'passed': passed,
    if (failure != null) 'failure': failure,
  };
}

abstract interface class CalibrationStore {
  Future<List<MachineRecord>> list();
  Future<MachineRecord?> load(String machineId);
  Future<void> save(MachineRecord record);
  Future<void> delete(String machineId);
  Future<void> deleteAll();
}

class FileCalibrationStore implements CalibrationStore {
  FileCalibrationStore(this._directory);

  // Injected so tests can point at a temporary directory.
  final Future<Directory> Function() _directory;

  static const _extension = '.json';

  Future<Directory> _dir() async {
    final root = await _directory();
    final dir = Directory('${root.path}${Platform.pathSeparator}calibrations');
    await dir.create(recursive: true);
    return dir;
  }

  File _file(Directory dir, String machineId) {
    final safe = machineId
        .replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_')
        .toLowerCase();
    return File('${dir.path}${Platform.pathSeparator}$safe$_extension');
  }

  @override
  Future<List<MachineRecord>> list() async {
    try {
      final dir = await _dir();
      final records = <MachineRecord>[];
      await for (final file in dir.list()) {
        if (file is! File || !file.path.endsWith(_extension)) continue;
        try {
          final json = jsonDecode(await file.readAsString()) as JsonMap;
          records.add(MachineRecord.fromJson(json));
        } on Exception {
          // Skip unreadable files instead of failing the whole list.
        }
      }
      records.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      return records;
    } on Exception {
      return const [];
    }
  }

  @override
  Future<MachineRecord?> load(String machineId) async {
    try {
      final dir = await _dir();
      final file = _file(dir, machineId);
      if (!await file.exists()) return null;
      final json = jsonDecode(await file.readAsString()) as JsonMap;
      return MachineRecord.fromJson(json);
    } on Exception {
      return null;
    }
  }

  @override
  Future<void> save(MachineRecord record) async {
    try {
      final dir = await _dir();
      final file = _file(dir, record.id);
      final temp = File('${file.path}.tmp');
      await temp.writeAsString(jsonEncode(record.toJson()));
      await temp.rename(file.path);
    } on Exception catch (error) {
      debugPrint('[CALIBRATION] save failed: $error');
    }
  }

  @override
  Future<void> delete(String machineId) async {
    try {
      final dir = await _dir();
      final file = _file(dir, machineId);
      if (await file.exists()) await file.delete();
    } on Exception {
      // Nothing to clean up if the record never existed.
    }
  }

  @override
  Future<void> deleteAll() async {
    try {
      final dir = await _dir();
      await for (final file in dir.list()) {
        if (file is File && file.path.endsWith(_extension)) {
          await file.delete();
        }
      }
    } on Exception {
      // The directory may not exist yet.
    }
  }
}

// AdapterBridge backed by a persisted MachineRecord, so the app owns the
// calibration data of legacy devices that cannot store it themselves.
class StoreBackedBridge implements AdapterBridge {
  StoreBackedBridge({
    required CalibrationStore store,
    required this.profile,
    required String machineId,
    required String machineName,
  }) : _store = store,
       record = MachineRecord(
         id: machineId,
         name: machineName,
         profile: profile,
         trayCount: profile.defaultTrayCount,
       );

  final CalibrationStore _store;
  final MachineProfile profile;
  MachineRecord record;

  // Loads the persisted record before the first adapter request; keeps the
  // entered identity up to date so every connect refreshes the record header.
  Future<void> ensure({required String machineName}) async {
    final stored = await _store.load(record.id);
    if (stored != null) {
      record = stored;
    }
    record.name = machineName;
    await _store.save(record);
  }

  @override
  JsonMap configJson() => record.configJson();

  @override
  int get trayCount => record.trayCount;

  @override
  Position? pointAt(PointId point) => record.point(point);

  @override
  void applySettings(int trayCount, num padding) {
    record.applySettings(trayCount, padding);
    unawaited(_store.save(record));
  }

  @override
  void setPoint(PointId point, Position position) {
    record.setPoint(point, position);
    unawaited(_store.save(record));
  }

  void recordTest(int tray, TrayRecord result) {
    record.recordTest(result, tray);
    unawaited(_store.save(record));
  }

  void recordSummary(({String message, bool failed}) summary) {
    record.testSummary = summary;
    unawaited(_store.save(record));
  }
}
