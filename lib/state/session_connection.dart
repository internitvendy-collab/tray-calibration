// Opens the selected link, reads the machine configuration, and retires old links.

part of 'session.dart';

extension _SessionConnection on Session {
  Future<void> _connect(ConnectionSettings settings) async {
    final kind = settings.kind;
    if (kind == null || _disposed || _status != ConnectionStatus.disconnected) {
      return;
    }
    final attempt = ++_attempt;
    _settings = settings;
    _status = ConnectionStatus.connecting;
    _position = null;
    _deviceBusy = false;
    _clearTests();
    _error = null;
    _notify();

    try {
      stopClassicScan();
      if (attempt != _attempt) return;
      await _closing;
      if (attempt != _attempt) return;
      // Legacy devices cannot store calibration data; the app owns it, keyed
      // by machine id, and the adapter serves it as the machine config.
      StoreBackedBridge? bridge;
      if (settings.profile.isLegacy) {
        final machineId = settings.machineId.trim();
        final store = _calibrationStore;
        if (machineId.isEmpty) {
          throw ArgumentError('machineId');
        }
        if (store == null) {
          throw StateError('calibrationStore');
        }
        bridge = StoreBackedBridge(
          store: store,
          profile: settings.profile,
          machineId: machineId,
          machineName: settings.machineName.trim().isEmpty
              ? machineId
              : settings.machineName.trim(),
        );
        await bridge.ensure(
          machineName: settings.machineName.trim().isEmpty
              ? machineId
              : settings.machineName.trim(),
        );
        if (attempt != _attempt) return;
      }
      final transport = _createLink(settings);
      final link = bridge == null
          ? transport
          : ProfileAdapterLink(
              transport: transport,
              dialect: switch (settings.profile) {
                MachineProfile.nastaEsp32 => NastaEsp32Dialect(
                  transport.send,
                  DialectBus(),
                  authPassword: settings.authPassword.trim().isEmpty
                      ? '1234'
                      : settings.authPassword.trim(),
                ),
                _ => JigDialect(transport.send, DialectBus()),
              },
              bridge: bridge,
              profile: settings.profile,
            );
      final client = _client = MachineClient(link);
      _diagnostic = link is ProfileAdapterLink
          ? () => link.dialect.lastDiagnostic
          : null;
      _events = client.events.listen((event) {
        if (identical(client, _client)) _onEvent(event);
      });
      _losses = client.losses.listen((_) => _linkLost(client));
      try {
        await _store.remember(settings);
      } on Exception {
        // A storage error should not prevent a new connection.
      }
      if (attempt != _attempt) return;
      await client.connect();
      final config = MachineConfig.fromJson(
        await client.request(
          MachineCommand.getConfig,
          retryOnBoot: settings.kind != ConnectionKind.simulator,
          timeout: const Duration(seconds: 5),
        ),
      );
      if (attempt != _attempt) return;
      if (!client.isOpen) throw LinkIssue.disconnected;
      _bridge = bridge;
      _loadConfig(config);
      _status = ConnectionStatus.connected;
      client.startHeartbeat();
      if (!_foreground) unawaited(stop());
      // Profiles that opt in home once the link is up; the USB Nano/jig path
      // leaves this off so nothing moves until the operator uses the D-pad.
      if (settings.profile.isJig && caps.autoHomeOnConnect) {
        unawaited(home());
      }
      _notify();
    } on Exception catch (error) {
      if (attempt != _attempt) return;
      debugPrint('[CONNECT] $kind failed: $error');
      unawaited(_release());
      _position = null;
      _status = ConnectionStatus.disconnected;
      _error = switch (error) {
        ArgumentError() =>
          'Enter a machine ID first. Saved calibration is stored per machine.',
        StateError() =>
          'Enter a machine ID first. Saved calibration is stored per machine.',
        MachineError.badPin =>
          'That PIN did not match. Check it and try again.',
        MachineError.badToken => 'Reconnect and enter the machine PIN.',
        LinkIssue.usbNotFound => 'Plug in the USB device and refresh the list.',
        LinkIssue.usbAccessDenied =>
          'Allow USB access when Android asks, then try again.',
        LinkIssue.usbBusy => 'Another connection is using this USB device. Close it and try again.',
        LinkIssue.timeout when kind == ConnectionKind.usb =>
          'The USB adapter opened but the Nano sent no data. Check D13 (3 blinks once = booted, repeating = 5V brown-out reset, off = held in reset/no power), ensure nothing on the board loads D0/D1, and confirm v6c firmware at 9600 8N1.',
        LinkIssue.timeout when kind == ConnectionKind.classic => 'Connected to the device, but it sent no reply. Check that the Nasta machine is powered and paired.',
        LinkIssue.bluetoothUnsupported =>
          'This phone does not support Bluetooth.',
        LinkIssue.bluetoothPermission =>
          'Allow Nearby devices permission, then try again.',
        LinkIssue.bluetoothDisabled => 'Turn on Bluetooth, then try again.',
        LinkIssue.bluetoothLocationDisabled =>
          'Turn on Location services, then try again.',
        LinkIssue.bluetoothNotFound =>
          'That Bluetooth device was not found. Scan and pair it first.',
        LinkIssue.bluetoothConnectFailed => 'Could not connect to the Bluetooth device. Move closer and try again.',
        LinkIssue.timeout =>
          'The machine did not reply. Check the connection and try again.',
        FormatException() =>
          'The machine sent information this app could not read.',
        _ => 'Could not connect. Check the device and try again.',
      };
      _notify();
    }
  }

  void _linkLost(
    MachineClient client, {
    String message = 'The connection to the machine was lost.',
    bool tryStop = false,
  }) {
    if (!identical(client, _client) || !connected) return;
    debugPrint('[SESSION] link lost: $message (tryStop=$tryStop)');
    unawaited(_release(stop: tryStop));
    _status = ConnectionStatus.disconnected;
    _position = null;
    _deviceBusy = false;
    _commandPending = false;
    _stopsPending = 0;
    _testRun = null;
    _testSummary = null;
    _error = message;
    _notify();
  }

  Future<void> _closeClient(
    MachineClient client,
    Future<void>? events,
    Future<void>? losses,
    bool stop,
  ) async {
    client.stopHeartbeat();
    if (stop && caps.canStop && client.isOpen) {
      try {
        await client.request(
          MachineCommand.stop,
          timeout: const Duration(milliseconds: 400),
        );
      } on Exception {
        // The controller must stop independently when the connection drops.
      }
    }
    await client.close();
    await events;
    await losses;
  }
}
