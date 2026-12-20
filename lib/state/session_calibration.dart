// Sends calibration actions without guessing the outcome or the live position.

part of 'session.dart';

extension CalibrationActions on Session {
  void selectPoint(PointId point) {
    if (_config?.pointIds.contains(point) != true) return;
    _selectedPoint = point;
    _notify();
  }

  void selectStep(int index) {
    if (!canOperate || index < 0 || index >= (_config?.steps.length ?? 0))
      return;
    _stepIndex = index;
    _notify();
  }

  Future<bool> jog(MachineAxis axis, {required bool positive}) async {
    final config = _config;
    if (config == null || !config.axes.contains(axis)) return false;
    if (!caps.canJog) return false;
    final step = config.steps[_stepIndex];
    return _operate(MachineCommand.jog, {
      'axis': axis.name,
      'delta': positive ? step : -step,
    }, timeout: _timeoutFor(MachineCommand.jog));
  }

  Future<bool> home() {
    if (!caps.canHome) return Future.value(false);
    return _operate(
      MachineCommand.home,
      const {},
      timeout: _timeoutFor(MachineCommand.home),
    );
  }

  Future<void> stop() async {
    // Profiles without a stop command (the Nasta SPP master) must not send one:
    // that would be reported as a link failure when the app backgrounds.
    if (!caps.canStop) return;
    final client = _client;
    if (!connected || client == null || !client.isOpen) return;
    final run = _testRun;
    _stopsPending++;
    _notify();
    try {
      await client.request(
        MachineCommand.stop,
        timeout: const Duration(seconds: 2),
      );
      if (identical(client, _client) &&
          run != null &&
          identical(_testRun, run)) {
        _testRun = null;
        _testSummary = (message: 'Test stopped.', failed: false);
      }
    } on Exception {
      _linkLost(
        client,
        message: 'The machine did not confirm STOP. Check the machine before reconnecting.',
      );
    } finally {
      if (identical(client, _client)) {
        _stopsPending--;
        _notify();
      }
    }
  }

  Future<bool> savePosition() async {
    final point = _selectedPoint;
    final config = _config;
    if (!canOperate || point == null || config == null) return false;
    if (!caps.canSave) return false;
    final y = _position?.y;
    final floor = config.points[PointId.pickupFloor]?.y;
    final ceiling = config.points[PointId.pickupCeiling]?.y;
    if (y != null &&
        ((point == PointId.pickupFloor && ceiling != null && y >= ceiling) ||
            (point == PointId.pickupCeiling && floor != null && y <= floor))) {
      _error = 'Pickup floor must be lower than pickup ceiling.';
      _notify();
      return false;
    }
    return _operate(
      MachineCommand.savePoint,
      {'point': point.wire},
      timeout: _timeoutFor(MachineCommand.savePoint),
      onReply: (data) {
        final updated = MachineConfig.fromJson(data);
        if (!updated.points.containsKey(point)) {
          throw const FormatException('The saved point is missing');
        }
        _loadConfig(updated);
        _testSummary = null;
        if (point.tray case final int tray) {
          _trayResults.remove(tray);
        } else {
          _clearTests();
        }
        if (_selectedPoint == point) {
          bool unset(PointId id) => !updated.points.containsKey(id);
          _selectedPoint =
              updated.pointIds
                  .skipWhile((id) => id != point)
                  .skip(1)
                  .where(unset)
                  .firstOrNull ??
              updated.pointIds.where(unset).firstOrNull ??
              point;
        }
      },
    );
  }

  // Saves a point that was measured elsewhere and typed into the app. This is
  // app-side only: it never sends a motion or firmware command to the machine.
  Future<bool> setPointManually(PointId point, Position position) async {
    final config = _config;
    final record = currentRecord;
    if (config == null || record == null) return false;
    if (!config.pointIds.contains(point)) return false;
    final y = position.y;
    if (y == null) return false;
    if (!point.isPickup && position.x == null) return false;
    final floor = config.points[PointId.pickupFloor]?.y;
    final ceiling = config.points[PointId.pickupCeiling]?.y;
    if ((point == PointId.pickupFloor && ceiling != null && y >= ceiling) ||
        (point == PointId.pickupCeiling && floor != null && y <= floor)) {
      _error = 'Pickup floor must be lower than pickup ceiling.';
      _notify();
      return false;
    }
    record.setPoint(point, position);
    await saveMachineRecord(record);
    _error = null;
    _testSummary = null;
    if (point.tray case final int tray) {
      _trayResults.remove(tray);
    } else {
      _clearTests();
    }
    _notify();
    return true;
  }

  Future<bool> goToSaved() async {
    final point = _selectedPoint;
    if (point == null || _config?.points.containsKey(point) != true)
      return false;
    if (!caps.canGoto) return false;
    return _operate(MachineCommand.goTo, {
      'point': point.wire,
    }, timeout: _timeoutFor(MachineCommand.goTo));
  }

  Future<bool> addTray() async {
    final config = _config;
    if (!canOperate || config == null) return false;
    final next = config.trayCount + 1;
    final saved = await saveSettings(next, config.padding);
    if (saved && _config?.pointIds.contains(PointId.tray(next)) == true) {
      selectPoint(PointId.tray(next));
    }
    return saved;
  }

  Future<bool> saveSettings(int count, num padding) async {
    if (count <= 0 || !padding.isFinite || padding < 0) return false;
    return _operate(
      MachineCommand.saveSettings,
      {'tray_count': count, 'padding': padding},
      onReply: (data) {
        _loadConfig(MachineConfig.fromJson(data));
        _clearTests();
      },
    );
  }

  void _loadConfig(MachineConfig config) {
    _config = config;
    if (!config.pointIds.contains(_selectedPoint)) {
      _selectedPoint =
          config.pointIds
              .where((id) => !config.points.containsKey(id))
              .firstOrNull ??
          config.pointIds.first;
    }
  }

  Future<bool> _operate(
    MachineCommand command,
    JsonMap args, {
    void Function()? beforeSend,
    void Function(JsonMap)? onReply,
    Duration? timeout,
  }) async {
    final client = _client;
    if (!canOperate || client == null) return false;
    _commandPending = true;
    _error = null;
    beforeSend?.call();
    _notify();
    try {
      if (!identical(client, _client) || !_foreground) return false;
      final reply = await client.request(
        command,
        args: args,
        timeout: timeout ?? _timeoutFor(command),
      );
      if (!identical(client, _client)) return false;
      onReply?.call(reply);
      return true;
    } on Exception catch (error) {
      if (identical(client, _client)) {
        if (error == LinkIssue.timeout || error is FormatException) {
          // A command with an unknown outcome must not be followed by another move.
          final message =
              (error == LinkIssue.timeout ? _diagnostic?.call() : null) ??
              machineMessage(error);
          _linkLost(client, message: message, tryStop: true);
        } else {
          _error = machineMessage(error);
        }
      }
      return false;
    } finally {
      if (identical(client, _client)) {
        _commandPending = false;
        _notify();
      }
    }
  }
}
