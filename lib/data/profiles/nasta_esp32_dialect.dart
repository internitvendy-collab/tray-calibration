// Speaks the production ESP32 master firmware (Bluetooth Classic SPP).
//
// Firmware facts (esp32_master_v2.ino):
//  * Every command must be JSON with an auth password: `{"auth":"1234","cmd":"DISPENSE","dispenser_no":3}`.
//  * Replies are single JSON lines with a `status` field:
//    success / complete / busy / error / timeout / access_denied / invalid_json /
//    unknown_command. Dispense replies also carry `dispenser_no` as a string.
//  * `DISPENSE` blocks the firmware loop for the whole dispense (up to 180 s) and
//    `READ_RFID` for about 25 s on the deployed firmware (flush + scan) — no
//    other command can be processed meanwhile.
//  * There is no jog/goto/stop capability and no calibration storage.

import 'dart:async';
import 'dart:convert';

import 'jig_ascii_dialect.dart';
import '../links/machine_link.dart';
import '../models.dart';
import '../protocol.dart';

class _DispenseRun {
  _DispenseRun(this.tray) : done = Completer<void>();

  final int tray;
  bool accepted = false;
  final Completer<void> done;
}

class NastaEsp32Dialect extends DeviceDialect {
  NastaEsp32Dialect(super.write, super.bus, {required this.authPassword});

  // The deployed firmware can spend roughly 25 s on READ_RFID before it replies.
  static const rfidReplyTimeout = Duration(seconds: 35);

  final String authPassword;

  Completer<JsonMap>? _pendingReply;
  _DispenseRun? _dispense;

  @override
  Position? get lastPosition => null;

  @override
  bool get homed => false;

  @override
  int get trayCapacity => 15;

  @override
  Future<void> connect() async {}

  @override
  void onLine(String line) {
    final text = line.trim();
    if (!text.startsWith('{')) return;
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      return;
    }
    if (json is! JsonMap) return;
    final status = json['status'];
    if (status is! String) return;

    switch (status) {
      case 'success':
        if (_dispense case final pending?) {
          bus.busy(true);
          pending.accepted = true;
        }
        _completeReply(json);
      case 'complete':
        _finishDispense(ok: true, error: null);
        _completeReply(json);
      case 'busy':
        _completeFailure(MachineError.busy);
      case 'error':
        _finishDispense(ok: false, error: MachineError.hardware);
        _completeFailure(MachineError.hardware);
      case 'timeout':
        _finishDispense(ok: false, error: MachineError.hardware);
        _completeFailure(MachineError.hardware);
      case 'access_denied':
        _completeFailure(MachineError.accessDenied);
      case 'invalid_json' || 'unknown_command':
        _completeFailure(MachineError.unknownCommand);
      default:
        _completeFailure(MachineError.unknown);
    }
  }

  void _completeReply(JsonMap data) {
    final pending = _pendingReply;
    _pendingReply = null;
    pending?.complete(data);
  }

  void _completeFailure(MachineError error) {
    final pending = _pendingReply;
    _pendingReply = null;
    pending?.completeError(error);
  }

  void _finishDispense({required bool ok, required MachineError? error}) {
    final pending = _dispense;
    if (pending == null) return;
    _dispense = null;
    bus.busy(false);
    if (ok) {
      bus.event(MachineEventType.testProgress, {
        'tray': pending.tray,
        'ok': true,
      });
      pending.done.complete();
    } else {
      // The caller of _dispenseOne reports the failure so every tray produces
      // exactly one progress event.
      pending.done.completeError(error ?? MachineError.hardware);
    }
  }

  Future<JsonMap> _awaitReply(Duration timeout) async {
    final pending = _pendingReply;
    if (pending == null) throw LinkIssue.timeout;
    try {
      return await pending.future.timeout(timeout);
    } on TimeoutException {
      _pendingReply = null;
      _finishDispense(ok: false, error: MachineError.hardware);
      rethrow;
    } finally {
      _pendingReply = null;
    }
  }

  JsonMap _command(String cmd, [Map<String, Object?> extra = const {}]) => {
    'auth': authPassword,
    'cmd': cmd,
    ...extra,
  };

  @override
  Future<void> jog(MachineAxis axis, num deltaMm) =>
      throw MachineError.unknownCommand;

  @override
  Future<void> home() => throw MachineError.unknownCommand;

  @override
  Future<void> goTo(Position target) => throw MachineError.unknownCommand;

  @override
  Future<void> stop() => throw MachineError.unknownCommand;

  @override
  Future<Position> queryPosition({
    Duration timeout = const Duration(seconds: 4),
  }) => throw MachineError.unknownCommand;

  @override
  Future<void> test(int? tray, {required int trayCount}) async {
    final total = tray ?? trayCount;
    var passed = 0;
    var failed = 0;
    bus.event(MachineEventType.busy, {'busy': true});
    try {
      for (var number = 1; number <= total; number++) {
        final single = tray != null && number != tray;
        if (single) continue;
        try {
          await _dispenseOne(number);
          passed++;
        } on MachineError catch (error) {
          failed++;
          bus.event(MachineEventType.testProgress, {
            'tray': number,
            'ok': false,
            'error': error.wire,
          });
        }
      }
      bus.event(MachineEventType.testDone, {
        'passed': passed,
        'failed': failed,
      });
    } finally {
      bus.event(MachineEventType.busy, {'busy': false});
    }
  }

  Future<void> _dispenseOne(int number) async {
    final run = _dispense = _DispenseRun(number);
    // A failure can arrive before we await this future; attach a listener so
    // the completer error is never reported as an unhandled async error.
    unawaited(run.done.future.catchError((Object _) {}));
    _pendingReply = Completer<JsonMap>();
    try {
      await write(
        '${jsonEncode(_command('DISPENSE', {'dispenser_no': number}))}\n',
      );
      final first = await _awaitReply(const Duration(seconds: 8));
      if (first['status'] != 'success') {
        throw MachineError.hardware;
      }
      // The firmware stops answering until the tray finishes (up to 180 s).
      await run.done.future.timeout(const Duration(seconds: 190));
    } on TimeoutException {
      if (identical(_dispense, run)) {
        _dispense = null;
        bus.busy(false);
      }
      throw LinkIssue.timeout;
    } catch (_) {
      if (identical(_dispense, run)) {
        _dispense = null;
        bus.busy(false);
      }
      rethrow;
    }
  }

  @override
  Future<JsonMap> rfid() async {
    _pendingReply = Completer<JsonMap>();
    await write('${jsonEncode(_command('READ_RFID'))}\n');
    try {
      final reply = await _awaitReply(rfidReplyTimeout);
      if (reply['rfid'] is String) return {'rfid': reply['rfid']};
      throw MachineError.unknown;
    } on TimeoutException {
      _pendingReply = null;
      rethrow;
    }
  }
}
