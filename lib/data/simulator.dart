// Simulates a controller and keeps its calibration separate from real machines.

import 'dart:async';
import 'dart:math';

import 'models.dart';
import 'protocol.dart';

part 'simulator_activity.dart';

class Simulator {
  Simulator({
    this.pin,
    int trayCount = 1,
    this.moveDelay = const Duration(milliseconds: 140),
    this.testDelay = const Duration(milliseconds: 450),
  }) : _trayCount = trayCount;

  final String? pin;
  final Duration moveDelay;
  final Duration testDelay;
  static const _limits = {MachineAxis.x: 600, MachineAxis.y: 900};
  var _trayCount = 1;
  num _padding = 5;
  var _position = const Position(x: 0, y: 0);
  final _points = <PointId, Position>{};
  String? _token;
  SimulatorConnection? _connection;

  SimulatorConnection open() {
    if (_connection != null) throw StateError('The simulator is already open');
    return _connection = SimulatorConnection._(this);
  }

  JsonMap get _config => MachineConfig(
    unit: 'mm',
    axes: _limits.keys,
    trayCount: _trayCount,
    padding: _padding,
    limits: _limits,
    steps: const [1, 5, 20],
    points: _points,
  ).toJson();
}

class SimulatorConnection {
  SimulatorConnection._(this._device) : _authorized = _device.pin == null;

  final Simulator _device;
  final _messages = StreamController<MachineMessage>.broadcast();
  late final _activity = _SimulatorActivity(this);
  bool _authorized;
  bool _closed = false;

  Stream<MachineMessage> get messages => _messages.stream;

  void send(MachineRequest request) {
    if (_closed) return;
    try {
      final data = _handle(request.command, request.args);
      _messages.add(MachineReply.success(request.id, data));
      if (request.command == MachineCommand.auth ||
          request.command == MachineCommand.getConfig) {
        _emit(MachineEventType.position, _device._position.toJson());
        _emit(MachineEventType.busy, {'busy': _activity.busy});
      }
    } on MachineError catch (error) {
      _messages.add(MachineReply.failure(request.id, error));
    }
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _activity.cancel();
    _device._connection = null;
    await _messages.close();
  }

  JsonMap _handle(MachineCommand command, JsonMap args) {
    if (command == MachineCommand.pair) {
      if (_device.pin == null || args['pin'] != _device.pin) {
        throw MachineError.badPin;
      }
      final random = Random.secure();
      return {
        'token': _device._token ??= List.generate(
          24,
          (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
        ).join(),
      };
    }
    if (command == MachineCommand.auth) {
      if (_device._token == null || args['token'] != _device._token) {
        throw MachineError.badToken;
      }
      _authorized = true;
      return _device._config;
    }
    if (!_authorized) throw MachineError.badToken;
    if (command == MachineCommand.getConfig) return _device._config;
    if (command == MachineCommand.ping) return const {};
    if (command == MachineCommand.stop) {
      _activity.stop();
      return const {};
    }
    if (_activity.busy) throw MachineError.busy;

    switch (command) {
      case MachineCommand.saveSettings:
        if (args case {'tray_count': final int count, 'padding': final num pad}
            when count > 0 && pad.isFinite && pad >= 0) {
          _device._trayCount = count;
          _device._padding = pad;
          _device._points.removeWhere((id, _) => (id.tray ?? 0) > count);
          return _device._config;
        }
        throw MachineError.hardware;
      case MachineCommand.jog:
        _jog(args);
      case MachineCommand.goTo:
        final target = _device._points[_point(args)];
        if (target == null) throw MachineError.notSet;
        _activity.move(target);
      case MachineCommand.savePoint:
        return _savePoint(_point(args));
      case MachineCommand.test:
        _activity.test(args['tray']);
      default:
        throw MachineError.hardware;
    }
    return const {};
  }

  PointId _point(JsonMap args) {
    final wire = args['point'];
    final point = wire is String ? PointId.parse(wire) : null;
    if (point == null || (point.tray ?? 0) > _device._trayCount) {
      throw MachineError.hardware;
    }
    return point;
  }

  void _jog(JsonMap args) {
    final axis = switch (args['axis']) {
      'x' => MachineAxis.x,
      'y' => MachineAxis.y,
      _ => throw MachineError.hardware,
    };
    final delta = args['delta'];
    if (delta is! num || !delta.isFinite) throw MachineError.hardware;
    final next = _device._position[axis]! + delta;
    if (next < 0 || next > Simulator._limits[axis]!) {
      throw MachineError.limitReached;
    }
    _activity.move(
      axis == MachineAxis.x ? Position(x: next) : Position(y: next),
    );
  }

  JsonMap _savePoint(PointId point) {
    final y = _device._position.y!;
    final saved = _device._points;
    final floor = saved[PointId.pickupFloor]?.y;
    final ceiling = saved[PointId.pickupCeiling]?.y;
    if ((point == PointId.pickupFloor && ceiling != null && y >= ceiling) ||
        (point == PointId.pickupCeiling && floor != null && y <= floor)) {
      throw MachineError.limitReached;
    }
    saved[point] = point.isPickup ? Position(y: y) : _device._position;
    return _device._config;
  }

  void _emit(MachineEventType type, JsonMap data) =>
      _messages.add(MachineEvent(type, data));
}
