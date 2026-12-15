// Runs cancellable motion and tray tests for the simulated controller.

part of 'simulator.dart';

class _SimulatorActivity {
  _SimulatorActivity(this._connection);

  final SimulatorConnection _connection;
  Timer? _timer;

  Simulator get _device => _connection._device;
  bool get busy => _timer != null;

  void move(Position target) {
    _timer = Timer(_device.moveDelay, () {
      _reportPosition(target);
      stop();
    });
    _reportBusy();
  }

  void test(Object? tray) {
    final int first;
    final int last;
    if (tray == 'all') {
      first = 1;
      last = _device._trayCount;
    } else if (tray is int && tray > 0 && tray <= _device._trayCount) {
      if (!_device._points.containsKey(PointId.tray(tray))) {
        throw MachineError.notSet;
      }
      first = last = tray;
    } else {
      throw MachineError.hardware;
    }

    var current = first;
    var passed = 0;
    var failed = 0;
    _timer = Timer.periodic(_device.testDelay, (_) {
      final target = _device._points[PointId.tray(current)];
      final error = target == null
          ? MachineError.notSet
          : (current == 3 ? MachineError.hardware : null);
      if (error == null) {
        passed++;
        _reportPosition(target!);
      } else {
        failed++;
      }
      _connection._emit(MachineEventType.testProgress, {
        'tray': current,
        'ok': error == null,
        if (error != null) 'error': error.wire,
      });
      if (current == last) {
        _connection._emit(MachineEventType.testDone, {
          'passed': passed,
          'failed': failed,
        });
        stop();
      }
      current++;
    });
    _reportBusy();
  }

  void stop() {
    cancel();
    _reportBusy();
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
  }

  void _reportPosition(Position target) {
    final position = _device._position = Position(
      x: target.x ?? _device._position.x,
      y: target.y ?? _device._position.y,
    );
    _connection._emit(MachineEventType.position, position.toJson());
  }

  void _reportBusy() =>
      _connection._emit(MachineEventType.busy, {'busy': busy});
}
