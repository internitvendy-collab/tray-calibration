// Translates the app's JSON protocol into legacy device dialects.
//
// The app keeps talking get_config/jog/goto/save_point/test, but for legacy
// hardware (measurement jigs, the Nasta ESP32) the device cannot answer those:
// the adapter answers configuration requests from the app-owned calibration
// record and forwards motion/dispense commands to a DeviceDialect.

import 'dart:async';
import 'dart:convert';

import 'jig_ascii_dialect.dart';
import 'machine_profile.dart';
import '../links/machine_link.dart';
import '../models.dart';
import '../protocol.dart';

// Bridge to the app-owned machine record. Implemented against the
// CalibrationStore so every legacy machine keeps its own calibration data.
abstract class AdapterBridge {
  JsonMap configJson();
  int get trayCount;
  Position? pointAt(PointId point);
  void applySettings(int trayCount, num padding);
  void setPoint(PointId point, Position position);
}

class ProfileAdapterLink implements MachineLink {
  ProfileAdapterLink({
    required MachineLink transport,
    required this.dialect,
    required this.bridge,
    required this.profile,
  }) : _transport = transport {
    // The dialect pushes through this shared bus; the adapter forwards those
    // events onto its JSON incoming stream.
    final bus = dialect.bus;
    bus.emit = (type, data) {
      if (type == MachineEventType.busy) _busy = data['busy'] == true;
      _emit(type, data);
    };
    bus.onPosition = (position) =>
        _emit(MachineEventType.position, position.toJson());
    bus.onBusy = (busy) {
      _busy = busy;
      _emit(MachineEventType.busy, {'busy': busy});
    };
  }

  final MachineLink _transport;
  final DeviceDialect dialect;
  final AdapterBridge bridge;
  final MachineProfile profile;

  final _incoming = StreamController<String>.broadcast();
  StreamSubscription<String>? _transportLines;
  var _busy = false;
  var _closing = false;

  @override
  Stream<String> get incoming => _incoming.stream;

  void _emit(MachineEventType type, JsonMap data) =>
      _incoming.add(encodeMessage(MachineEvent(type, data)));

  void _reply(int id, JsonMap data) =>
      _incoming.add(encodeMessage(MachineReply.success(id, data)));

  void _fail(int id, MachineError error) =>
      _incoming.add(encodeMessage(MachineReply.failure(id, error)));

  @override
  Future<void> connect() async {
    await _transport.connect();
    if (_closing) throw LinkIssue.disconnected;
    _transportLines = _transport.incoming.listen(
      dialect.onLine,
      onDone: () => _incoming.close(),
      onError: (Object _) => _incoming.close(),
    );
    try {
      await dialect.connect();
    } on Exception {
      await _transportLines?.cancel();
      _transportLines = null;
      await _transport.disconnect();
      rethrow;
    }
  }

  @override
  Future<void> send(String message) async {
    final Object? json;
    try {
      json = jsonDecode(message);
    } on FormatException {
      return;
    }
    if (json is! JsonMap) return;
    final id = json['id'];
    final command = json['cmd'];
    final args = json['args'];
    if (id is! int || command is! String) return;
    if (args is! JsonMap) return;
    final match = MachineCommand.values
        .where((item) => item.wire == command)
        .firstOrNull;
    if (match == null) {
      _fail(id, MachineError.unknownCommand);
      return;
    }
    final request = MachineRequest(id, match, args);
    final handler = _handlers[request.command];
    if (handler == null) {
      _fail(id, MachineError.unknownCommand);
      return;
    }
    if (_busy && _isMotion(request.command)) {
      _fail(id, MachineError.busy);
      return;
    }
    try {
      final data = await handler(request);
      _reply(id, data);
    } on MachineError catch (error) {
      _fail(id, error);
    } on LinkIssue catch (issue) {
      // Link-level timeouts leave the outcome unknown: do not answer, so the
      // client times out and the session treats the link as lost.
      if (issue != LinkIssue.timeout) _fail(id, MachineError.hardware);
    } on TimeoutException {
      // A timed-out motion leaves the position unknown: do not answer, so the
      // client times out cleanly instead of leaking an unhandled exception.
      assert(() {
        // ignore: avoid_print
        print('[ADAPTER] timeout on ${request.command.wire}');
        return true;
      }());
    }
  }

  static bool _isMotion(MachineCommand command) => switch (command) {
    MachineCommand.jog ||
    MachineCommand.goTo ||
    MachineCommand.home ||
    MachineCommand.test ||
    MachineCommand.savePoint => true,
    _ => false,
  };

  late final Map<MachineCommand, Future<JsonMap> Function(MachineRequest)>
  _handlers = {
    MachineCommand.getConfig: (_) async {
      final data = bridge.configJson();
      if (dialect.lastPosition case final Position position) {
        _emit(MachineEventType.position, position.toJson());
      }
      _emit(MachineEventType.busy, {'busy': _busy});
      return data;
    },
    MachineCommand.saveSettings: (request) async {
      final count = request.args['tray_count'];
      final padding = request.args['padding'];
      if (count is! int || padding is! num) {
        throw MachineError.unknown;
      }
      bridge.applySettings(count, padding);
      return bridge.configJson();
    },
    MachineCommand.savePoint: (request) async {
      final wire = request.args['point'];
      if (wire is! String) throw MachineError.unknown;
      final point = PointId.parse(wire);
      if (point == null) throw MachineError.unknown;
      final position =
          dialect.lastPosition ??
          await dialect.queryPosition(timeout: const Duration(seconds: 4));
      bridge.setPoint(point, position);
      await dialect.recordTray(point.tray ?? 0, position);
      return bridge.configJson();
    },
    MachineCommand.jog: (request) async {
      final axis = request.args['axis'] == 'y' ? MachineAxis.y : MachineAxis.x;
      final delta = request.args['delta'];
      if (delta is! num) throw MachineError.unknown;
      await dialect.jog(axis, delta);
      return const {};
    },
    MachineCommand.goTo: (request) async {
      final wire = request.args['point'];
      if (wire is! String) throw MachineError.unknown;
      final point = PointId.parse(wire);
      if (point == null) throw MachineError.unknown;
      final target = bridge.pointAt(point);
      if (target == null) throw MachineError.notSet;
      await dialect.goTo(target);
      return const {};
    },
    MachineCommand.home: (_) async {
      await dialect.home();
      return const {};
    },
    MachineCommand.stop: (_) async {
      await dialect.stop();
      return const {};
    },
    MachineCommand.test: (request) async {
      final tray = request.args['tray'];
      final number = tray is int ? tray : null;
      final jig = dialect;
      if (jig is JigDialect) {
        final targets = <int, Position>{};
        final wire = bridge.configJson()['points'];
        if (wire is JsonMap) {
          for (final MapEntry(key: key, value: value) in wire.entries) {
            if (value is! JsonMap) continue;
            if (key == 'dispense') {
              targets[0] = Position.fromJson(value);
            } else if (PointId.parse(key) case final PointId point?
                when point.tray != null) {
              targets[point.tray!] = Position.fromJson(value);
            }
          }
        }
        jig.prepareTestTargets(targets);
      }
      // Reply immediately, like the Vendroid JSON firmware: busy and test
      // progress events then stream live while the run continues.
      unawaited(
        dialect
            .test(number, trayCount: bridge.trayCount)
            .catchError((Object _) {
              _emit(MachineEventType.busy, {'busy': false});
              _emit(MachineEventType.testDone, {
                'passed': 0,
                'failed': number == null ? bridge.trayCount : 1,
              });
            }),
      );
      return const {};
    },
    MachineCommand.rfid: (_) => dialect.rfid(),
    MachineCommand.ping: (_) async => const {},
    MachineCommand.pair: (_) async => const {},
    MachineCommand.auth: (_) async => const {},
  };

  @override
  Future<void> disconnect() async {
    _closing = true;
    try {
      await _transportLines?.cancel();
    } finally {
      _transportLines = null;
      await dialect.disconnect();
      await _transport.disconnect();
      await _incoming.close();
    }
  }
}
