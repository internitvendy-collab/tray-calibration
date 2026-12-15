// Profile awareness, Classic Bluetooth scanning, and saved-machine data.

part of 'session.dart';

extension MachineData on Session {
  MachineProfile get profile => _settings.profile;
  ProfileCaps get caps => profile.caps;
  StoreBackedBridge? get machineBridge => _bridge;
  MachineRecord? get currentRecord => _bridge?.record;
  List<MachineRecord> get machineRecords => _machineRecords;
  bool get loadingRecords => _loadingRecords;
  bool get scanningClassic => _scanningClassic;
  List<SppDeviceOption> get sppDevices => _sppDevices;
  String? get classicScanError => _classicScanError;
  String? get lastRfid => _lastRfid;

  Future<void> refreshMachineRecords() async {
    if (_loadingRecords) return;
    _loadingRecords = true;
    _notify();
    try {
      _machineRecords = List.unmodifiable(
        await _calibrationStore?.list() ?? const [],
      );
    } finally {
      _loadingRecords = false;
      _notify();
    }
  }

  Future<void> saveMachineRecord(MachineRecord record) async {
    record.updatedAt = DateTime.now().toUtc();
    await _calibrationStore?.save(record);
    if (_bridge case final StoreBackedBridge bridge
        when bridge.record.id == record.id) {
      bridge.record = record;
      _loadConfig(record.config());
    }
    await refreshMachineRecords();
  }

  Future<void> rememberCompileBridgeUrl(String url) async {
    final trimmed = url.trim();
    if (trimmed.isEmpty || trimmed == _settings.compileBridgeUrl) return;
    _settings = _settings.copyWith(compileBridgeUrl: trimmed);
    await _store.remember(_settings);
    _notify();
  }

  Future<void> deleteMachineRecord(String machineId) async {
    await _calibrationStore?.delete(machineId);
    await refreshMachineRecords();
  }

  Future<void> clearAllMachineRecords() async {
    await _calibrationStore?.deleteAll();
    await refreshMachineRecords();
  }

  // Starts discovery for SPP devices; bonded devices arrive first.
  void startClassicScan() {
    if (_scanningClassic || _disposed) return;
    _classicScanTimer?.cancel();
    _classicScanError = null;
    final scanner = _classicScanner;
    if (scanner == null) {
      _classicScanError =
          'Bluetooth Classic scanning is not available on this device.';
      _notify();
      return;
    }
    _scanningClassic = true;
    _sppDevices = const [];
    _notify();
    late final StreamSubscription<SppDeviceOption> subscription;
    subscription = scanner.scan().listen(
      (device) {
        if (!identical(subscription, _classicScan)) return;
        if (_sppDevices.any((item) => item.id == device.id)) return;
        _sppDevices = List.unmodifiable([..._sppDevices, device]);
        _notify();
      },
      onError: (Object error) {
        if (!identical(subscription, _classicScan)) return;
        _classicScanError = switch (error) {
          LinkIssue.bluetoothPermission =>
            'Allow Nearby devices permission, then scan again.',
          LinkIssue.bluetoothDisabled => 'Turn on Bluetooth, then scan again.',
          _ => 'Could not scan for Bluetooth devices. Try again.',
        };
        _finishClassicScan();
      },
      onDone: _finishClassicScan,
    );
    _classicScan = subscription;
    // Classic discovery has no natural end on every device; stop it after a
    // sensible window so the connect form never spins forever.
    _classicScanTimer = Timer(const Duration(seconds: 12), stopClassicScan);
  }

  void stopClassicScan() {
    _classicScanTimer?.cancel();
    _classicScanTimer = null;
    final subscription = _classicScan;
    _classicScan = null;
    if (subscription != null) unawaited(subscription.cancel());
    if (_scanningClassic) {
      _scanningClassic = false;
      _notify();
    }
  }

  void _finishClassicScan() {
    if (_classicScan == null) return;
    _classicScanTimer?.cancel();
    _classicScanTimer = null;
    _classicScan = null;
    _scanningClassic = false;
    _notify();
  }

  Future<bool> rfidScan() {
    if (!caps.canRfid || !canOperate) return Future.value(false);
    return _operate(
      MachineCommand.rfid,
      const {},
      timeout: _timeoutFor(MachineCommand.rfid),
      onReply: (data) {
        if (data['rfid'] case final String tag) _lastRfid = tag;
      },
    );
  }

  // How long a legacy device may take per command. The jigs move at their own
  // speed and the production ESP32 blocks its loop for whole dispenses.
  Duration _timeoutFor(MachineCommand command, {int? tray}) =>
      switch (command) {
        MachineCommand.home => const Duration(seconds: 135),
        MachineCommand.goTo when profile.isJig => const Duration(seconds: 150),
        MachineCommand.jog when profile.isJig => const Duration(seconds: 20),
        MachineCommand.savePoint when profile.isJig => const Duration(
          seconds: 15,
        ),
        MachineCommand.rfid => const Duration(seconds: 38),
        MachineCommand.test when profile == MachineProfile.nastaEsp32 =>
          Duration(seconds: tray == null ? _config!.trayCount * 200 : 200),
        MachineCommand.test when profile.isJig => Duration(
          seconds: tray == null ? (_config!.trayCount + 1) * 130 : 150,
        ),
        _ => const Duration(seconds: 5),
      };
}
