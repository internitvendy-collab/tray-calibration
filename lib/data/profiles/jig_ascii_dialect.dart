// Speaks the measurement-jig ASCII protocol (Tray_mesurement / STEP_COUNT_TEST /
// servo variants) and translates it into normalized app commands.
//
// Firmware facts this relies on (all verified in the jig sources):
//  * 9600 baud, newline-terminated commands, every move blocks the MCU.
//  * Tray_mesurement takes lowercase commands (`p`, `h`, `x+3.5`, `r 2`) and
//    prints `POSITION  X = 12.3 mm   Y = 45.6 mm`. It auto-homes at boot.
//  * STEP_COUNT_TEST/servo variants uppercase the input (`P`, `H`, `X+25`) and
//    print a `----- MEASURED POSITION -----` block. Motors enable on moves.
//  * Both print the position automatically after a relative move, so a move
//    future resolves from that print instead of a separate query.

import 'dart:async';

import '../links/machine_link.dart';
import '../models.dart';
import '../protocol.dart';

// Mutable event sink a dialect pushes into; the adapter attaches its real
// callbacks after construction so dialect events reach the app.
class DialectBus {
  void Function(MachineEventType type, JsonMap data)? emit;
  void Function(Position position)? onPosition;
  void Function(bool busy)? onBusy;

  void event(MachineEventType type, JsonMap data) => emit?.call(type, data);
  void position(Position position) => onPosition?.call(position);
  void busy(bool value) => onBusy?.call(value);
}

// The common interface ProfileAdapterLink drives. Transport writes go through
// `write` so dialects stay independent of USB/BLE/SPP.
abstract class DeviceDialect {
  DeviceDialect(this.write, this.bus);

  final Future<void> Function(String line) write;
  final DialectBus bus;

  Future<void> connect();
  Future<void> disconnect() async {}

  void onLine(String line);

  Position? get lastPosition;
  bool get homed;
  int get trayCapacity;
  String? get lastDiagnostic => null;

  Future<Position> queryPosition({
    Duration timeout = const Duration(seconds: 4),
  });
  Future<void> jog(MachineAxis axis, num deltaMm);
  Future<void> home();
  Future<void> goTo(Position target);
  Future<void> stop();
  Future<void> test(int? tray, {required int trayCount});
  Future<JsonMap> rfid() => throw MachineError.unknownCommand;
  Future<void> recordTray(int tray, Position position) async {}
}

class JigDialect extends DeviceDialect {
  JigDialect(super.write, super.bus);

  static final _inlinePosition = RegExp(
    r'POSITION\s+X\s*=\s*(-?\d+(?:\.\d+)?)\s*mm\s+Y\s*=\s*(-?\d+(?:\.\d+)?)\s*mm',
    caseSensitive: false,
  );
  static final _xValue = RegExp(r'X:\s*(-?\d+(?:\.\d+)?)\s*mm');
  static final _yValue = RegExp(r'Y:\s*(-?\d+(?:\.\d+)?)\s*mm');
  static final _homedLine = RegExp(r'homing complete', caseSensitive: false);
  static final _homingFailed = RegExp(r'homing timeout', caseSensitive: false);

  bool _uppercase = false;
  bool _isHomed = false;
  Position? _position;
  Completer<Position>? _pendingPosition;
  num? _pendingX;
  num? _pendingY;
  Completer<void>? _pendingHome;
  Completer<void>? _pendingRecord;
  var _motionActive = false;
  var _busyDepth = 0;
  var _cancelled = false;
  var _sawBanner = false;
  var _sawMoving = false;
  String? _lastDiagnostic;

  @override
  Position? get lastPosition => _position;

  @override
  bool get homed => _isHomed;

  @override
  String? get lastDiagnostic => _lastDiagnostic;

  // Tray_mesurement records slots 1..9 only; other variants record nothing.
  @override
  int get trayCapacity => _uppercase ? 0 : 9;

  String _fmt(num value) {
    final rounded = num.parse(value.toStringAsFixed(2));
    return '${rounded.abs()}';
  }

  String _moveCommand(MachineAxis axis, num delta) => delta == 0
      ? ''
      : '${_uppercase ? (axis == MachineAxis.x ? 'X' : 'Y') : (axis == MachineAxis.x ? 'x' : 'y')}'
            '${delta < 0 ? '-' : '+'}${_fmt(delta)}';

  Duration _estimate(num mm) {
    // Jigs run at up to 1500 steps/s during USB jog (40.4368 steps/mm);
    // STEP_COUNT_TEST drops the limit to 1000 steps/s during homing.
    final seconds = mm.abs() * 40.4368 / 800 + 4;
    return Duration(milliseconds: (seconds.clamp(4.0, 130.0) * 1000).round());
  }

  @override
  Future<void> connect() async {
    // One probe works on every variant: `P` is uppercased into `P`/`p` by the
    // firmware, so both families answer with their own position format. The
    // format also reveals which casing the dialect must use afterwards.
    // Arduino Nanos reset on serial open (~1.5-2 s bootloader), so re-probe
    // until a position banner arrives or timeout.
    _sawBanner = false;
    _pendingPosition = _newPositionCompleter();
    await write('P\n');
    final probeRetry = Timer.periodic(const Duration(milliseconds: 1200), (timer) {
      if (_pendingPosition == null || _pendingPosition!.isCompleted) {
        timer.cancel();
        return;
      }
      // Once v6c starts printing its boot banner it will emit POSITION at the
      // end of setup(); skip extra probes so stale replies don't queue up.
      if (_sawBanner) return;
      unawaited(write('P\n').catchError((Object _) => timer.cancel()));
    });
    try {
      // Arduino nanos spend ~2 s in the bootloader and many jig sketches add a
      // multi-second servo power-on delay before the first loop, so keep
      // probing well past both windows.
      await _pendingPosition!.future.timeout(const Duration(seconds: 12));
    } on TimeoutException {
      _pendingPosition = null;
      throw LinkIssue.timeout;
    } finally {
      probeRetry.cancel();
      _pendingPosition = null;
    }
  }

  Completer<Position> _newPositionCompleter() {
    final completer = Completer<Position>();
    _pendingX = null;
    _pendingY = null;
    return completer;
  }

  @override
  void onLine(String line) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) return;
    if (trimmed == 'MOVING') {
      _sawMoving = true;
      return;
    }
    if (line.contains('Nano v6') || line.startsWith('status=')) {
      _sawBanner = true;
    }
    if (_homedLine.hasMatch(line)) {
      _isHomed = true;
      _uppercase = line.contains('Homing Complete!');
      _setPosition(const Position(x: 0, y: 0));
      if (_pendingHome != null) {
        final pending = _pendingHome!;
        _pendingHome = null;
        pending.complete();
      } else if (_pendingPosition != null && !_pendingPosition!.isCompleted) {
        // Tray_mesurement auto-homes on boot before reading serial commands.
        final pending = _pendingPosition!;
        _pendingPosition = null;
        pending.complete(_position);
      }
    }
    if (_homingFailed.hasMatch(line) && _pendingHome != null) {
      final pending = _pendingHome!;
      _pendingHome = null;
      _isHomed = false;
      pending.completeError(MachineError.hardware);
    }
    _reportMotionErrors(line);
    if (_pendingPosition != null) _collectPosition(line);
    if (_pendingRecord != null && line.contains('RECORDED')) {
      final pending = _pendingRecord!;
      _pendingRecord = null;
      pending.complete();
    }
  }

  void _reportMotionErrors(String line) {
    if (!_motionActive) return;
    final text = line.trim();
    MachineError? error;
    if (text.contains('Please Home first') ||
        text.startsWith('Not homed') ||
        text.startsWith('Not homed.')) {
      error = MachineError.notHomed;
    } else if (text.startsWith('BLOCKED')) {
      error = MachineError.limitReached;
    } else if (text.contains('Invalid Command') ||
        text.startsWith('Unknown command')) {
      error = MachineError.unknownCommand;
    }
    if (error != null) {
      _isHomed = error == MachineError.notHomed ? false : _isHomed;
      _pendingPosition?.completeError(error);
      _pendingPosition = null;
    }
  }

  void _collectPosition(String line) {
    final inline = _inlinePosition.firstMatch(line);
    if (inline case final RegExpMatch match) {
      // Tray_mesurement prints one inline POSITION line; its commands are
      // lowercase and it can record trays.
      _uppercase = false;
      _finishPosition(
        num.tryParse(match.group(1)!),
        num.tryParse(match.group(2)!),
      );
      return;
    }
    final xMatch = _xValue.firstMatch(line);
    final yMatch = _yValue.firstMatch(line);
    if (xMatch != null || yMatch != null) {
      // STEP_COUNT_TEST and the servo variant print an uppercase block and
      // have no tray recording command.
      _uppercase = true;
    }
    if (xMatch != null) _pendingX = num.tryParse(xMatch.group(1)!);
    if (yMatch != null) _pendingY = num.tryParse(yMatch.group(1)!);
    if (_pendingX != null && _pendingY != null) {
      _finishPosition(_pendingX, _pendingY);
    }
  }

  void _finishPosition(num? x, num? y) {
    final pending = _pendingPosition;
    _pendingPosition = null;
    if (x == null || y == null) return;
    _lastDiagnostic = null;
    _setPosition(Position(x: x, y: y));
    pending?.complete(_position);
  }

  void _setPosition(Position position) {
    _position = position;
    bus.position(position);
  }

  Future<Position> _awaitPosition(Duration timeout) async {
    final pending = _pendingPosition;
    if (pending == null) throw LinkIssue.timeout;
    try {
      return await pending.future.timeout(timeout);
    } on TimeoutException {
      _pendingPosition = null;
      assert(() {
        // ignore: avoid_print
        print('[JIG] position timeout after ${timeout.inMilliseconds}ms');
        return true;
      }());
      rethrow;
    } finally {
      _pendingPosition = null;
    }
  }

  @override
  Future<Position> queryPosition({
    Duration timeout = const Duration(seconds: 4),
  }) async {
    _pendingPosition = _newPositionCompleter();
    await write(_uppercase ? 'P\n' : 'p\n');
    return _awaitPosition(timeout);
  }

  // Nested motions (a test runs many gotos) must keep the machine BUSY until
  // the whole test ends, so count the nesting instead of toggling per move.
  void _setBusy(bool busy) {
    if (busy) {
      _busyDepth++;
      if (_busyDepth == 1) bus.busy(true);
    } else {
      if (_busyDepth > 0) _busyDepth--;
      if (_busyDepth == 0) bus.busy(false);
    }
  }

  Future<void> _runMotion(Future<void> Function() action) async {
    _setBusy(true);
    _motionActive = true;
    try {
      await action();
    } finally {
      _motionActive = false;
      _setBusy(false);
    }
  }

  Future<Position> _relativeMove(MachineAxis axis, num delta) async {
    // Do not gate on the app-side homed flag: relative jogging is useful before
    // homing (the USB Nano accepts it), and real jigs reject it themselves with
    // "Please Home first", which _reportMotionErrors turns into notHomed.
    final command = _moveCommand(axis, delta);
    if (command.isEmpty) {
      return _position ?? const Position(x: 0, y: 0);
    }
    _sawMoving = false;
    _lastDiagnostic = null;
    _pendingPosition = _newPositionCompleter();
    await write('$command\n');
    try {
      return await _awaitPosition(_estimate(delta));
    } catch (error) {
      if (error is MachineError) rethrow;
      if (error is TimeoutException) {
        _lastDiagnostic = _sawMoving
            ? 'Nano received the move (MOVING) but did not finish. Check 12V/5V power, A4988 driver, or EMI reset.'
            : 'Nano did not reply (no MOVING echo). Check board RX (D0) pin for shorts/loads and verify 9600 8N1.';
      }
      // A move with an unknown result leaves the position unknown.
      _isHomed = false;
      rethrow;
    }
  }

  @override
  Future<void> jog(MachineAxis axis, num deltaMm) =>
      _runMotion(() => _relativeMove(axis, deltaMm));

  @override
  Future<void> home() => _runMotion(() async {
    // `on`/`ON` exists on every variant, re-enables motors and only resets
    // the homing flag we are about to clear anyway.
    await write('on\n');
    _pendingHome = Completer<void>();
    await write(_uppercase ? 'H\n' : 'h\n');
    try {
      await _pendingHome!.future.timeout(const Duration(seconds: 130));
    } on TimeoutException {
      _pendingHome = null;
      _isHomed = false;
      rethrow;
    } finally {
      _pendingHome = null;
    }
  });

  @override
  Future<void> goTo(Position target) => _runMotion(() async {
    var current = _position ?? await queryPosition();
    for (var attempt = 0; attempt < 2; attempt++) {
      // Pickup floor/ceiling carry only Y: leave X where it is.
      final targetX = target.x;
      final targetY = target.y;
      if (targetX != null) {
        final dx = targetX - (current.x ?? 0);
        if (dx.abs() >= 0.05) {
          current = await _relativeMove(MachineAxis.x, dx);
        }
      }
      if (targetY != null) {
        final dy = targetY - (current.y ?? 0);
        if (dy.abs() >= 0.05) {
          current = await _relativeMove(MachineAxis.y, dy);
        }
      }
      final offX = targetX == null ? 0.0 : (current.x ?? 0) - targetX;
      final offY = targetY == null ? 0.0 : (current.y ?? 0) - targetY;
      if (offX.abs() < 1.0 && offY.abs() < 1.0) return;
    }
    throw MachineError.hardware;
  });

  // The jigs cannot abort a blocking move; STOP asks the current test loop to
  // stop after the move that is already running.
  @override
  Future<void> stop() async {
    _cancelled = true;
  }

  @override
  Future<void> test(int? tray, {required int trayCount}) async {
    _cancelled = false;
    _setBusy(true);
    try {
      var passed = 0;
      var failed = 0;
      final total = tray ?? trayCount;
      for (var number = 1; number <= total; number++) {
        if (_cancelled) break;
        if (tray != null && number != tray) continue;
        final target = _testTargets[number];
        if (target == null) {
          failed++;
          bus.event(MachineEventType.testProgress, {
            'tray': number,
            'ok': false,
            'error': MachineError.notSet.wire,
          });
          continue;
        }
        try {
          await goTo(target);
          if (_cancelled) break;
          passed++;
          bus.event(MachineEventType.testProgress, {
            'tray': number,
            'ok': true,
          });
        } on MachineError catch (error) {
          if (_cancelled) break;
          failed++;
          bus.event(MachineEventType.testProgress, {
            'tray': number,
            'ok': false,
            'error': error.wire,
          });
        }
      }
      if (!_cancelled) {
        if (_testTargets[0] case final Position dispense) {
          try {
            await goTo(dispense);
          } on Exception {
            // Returning to the dispense point is a courtesy, not a result.
          }
        }
      }
      bus.event(MachineEventType.testDone, {
        'passed': passed,
        'failed': failed,
      });
    } finally {
      _setBusy(false);
    }
  }

  // Filled by the adapter before `test` runs; index 0 is the dispense point.
  final Map<int, Position> _testTargets = {};
  void prepareTestTargets(Map<int, Position> targets) {
    _testTargets
      ..clear()
      ..addAll(targets);
  }

  @override
  Future<void> recordTray(int tray, Position position) async {
    if (_uppercase || tray <= 0 || tray > trayCapacity) return;
    _pendingRecord = Completer<void>();
    await write('r $tray\n');
    try {
      await _pendingRecord!.future.timeout(const Duration(seconds: 2));
    } on Exception {
      // The app owns the calibration data; the on-device record is a bonus.
      _pendingRecord = null;
    }
  }
}
