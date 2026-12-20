// Matches commands to replies and monitors the selected link for silence.

import 'dart:async';

import 'package:flutter/foundation.dart';

import 'links/machine_link.dart';
import 'models.dart';
import 'protocol.dart';

class MachineClient {
  MachineClient(this._link);

  static const _heartbeatInterval = Duration(seconds: 10);
  static const _silenceTimeout = Duration(seconds: 15);

  final MachineLink _link;
  final _events = StreamController<MachineEvent>.broadcast();
  final _losses = StreamController<void>.broadcast();
  final _pending = <int, Completer<JsonMap>>{};
  StreamSubscription<String>? _incoming;
  Future<void>? _closing;
  Timer? _pingTimer;
  Timer? _silenceTimer;
  var _nextId = 0;
  var _isOpen = false;

  Stream<MachineEvent> get events => _events.stream;
  Stream<void> get losses => _losses.stream;
  bool get isOpen => _isOpen;

  Future<void> connect() async {
    _incoming = _link.incoming.listen(
      _receive,
      onError: (Object error) => _loseConnection('incoming error: $error'),
      onDone: () => _loseConnection('incoming closed'),
    );
    await _link.connect();
    if (_closing != null) throw LinkIssue.disconnected;
    _isOpen = true;
  }

  Future<JsonMap> request(
    MachineCommand command, {
    JsonMap args = const {},
    Duration timeout = const Duration(seconds: 5),
    bool retryOnBoot = false,
  }) {
    if (!_isOpen) return Future.error(LinkIssue.disconnected);
    final id = ++_nextId;
    final reply = _pending[id] = Completer<JsonMap>();
    final message = MachineRequest(id, command, args);
    // USB startup retries reuse the read request so a late reply still matches.
    final retries = retryOnBoot && command == MachineCommand.getConfig
        ? Timer.periodic(const Duration(milliseconds: 750), (_) {
            if (_isOpen && _pending.containsKey(id)) unawaited(_send(message));
          })
        : null;
    final result = reply.future
        .timeout(timeout, onTimeout: () => throw LinkIssue.timeout)
        .whenComplete(() {
          retries?.cancel();
          _pending.remove(id);
        });
    unawaited(_send(message));
    return result;
  }

  void startHeartbeat() {
    if (!_isOpen || _pingTimer != null) return;
    _resetSilenceTimer();
    _pingTimer = Timer.periodic(_heartbeatInterval, (_) async {
      try {
        await request(MachineCommand.ping);
        if (_pingTimer != null) _resetSilenceTimer();
      } on Exception {
        // Only a successful ping resets the silence deadline.
      }
    });
  }

  void stopHeartbeat() {
    _pingTimer?.cancel();
    _pingTimer = null;
    _silenceTimer?.cancel();
  }

  Future<void> close() => _closing ??= _close();

  Future<void> _send(MachineRequest request) async {
    final message = encodeMessage(request);
    try {
      await _link.send(message);
    } catch (error) {
      _loseConnection('send failed (${request.command.wire}): $error');
    }
  }

  void _receive(String text) {
    if (_closing != null) return;
    try {
      switch (decodeMessage(text)) {
        case MachineReply(:final id, :final data, :final error):
          final reply = _pending.remove(id);
          if (error == null) {
            reply?.complete(data);
          } else {
            reply?.completeError(error);
          }
        case final MachineEvent event:
          _events.add(event);
        case MachineRequest():
          break;
      }
    } on FormatException {
      // USB controllers may write boot text before starting the protocol.
    }
  }

  void _resetSilenceTimer() {
    _silenceTimer?.cancel();
    _silenceTimer = Timer(
      _silenceTimeout,
      () => _loseConnection('heartbeat silence timeout'),
    );
  }

  void _loseConnection([String reason = 'unknown']) {
    if (_closing != null) return;
    debugPrint('[LINK LOST] $reason');
    _losses.add(null);
    unawaited(close());
  }

  Future<void> _close() async {
    _isOpen = false;
    stopHeartbeat();
    for (final reply in _pending.values) {
      reply.completeError(LinkIssue.disconnected);
    }
    _pending.clear();
    try {
      try {
        await _incoming?.cancel();
      } finally {
        await _link.disconnect();
      }
    } catch (_) {
      // Nothing on a failed link can be used to recover the old session.
    } finally {
      await _events.close();
      await _losses.close();
    }
  }
}
