// Exposes connection and machine state to the two screens.

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/calibration_store.dart';
import '../data/connection_settings.dart';
import '../data/links/classic_spp_link.dart';
import '../data/links/machine_link.dart';
import '../data/machine_client.dart';
import '../data/models.dart';
import '../data/profiles/jig_ascii_dialect.dart';
import '../data/profiles/machine_profile.dart';
import '../data/profiles/nasta_esp32_dialect.dart';
import '../data/profiles/profile_adapter_link.dart';
import '../data/protocol.dart';
import '../data/storage.dart';
import 'session_messages.dart';

part 'session_calibration.dart';
part 'session_connection.dart';
part 'session_machines.dart';
part 'session_testing.dart';

enum ConnectionStatus { disconnected, connecting, connected }

class Session extends ChangeNotifier {
  Session({
    required ConnectionStore store,
    required MachineLink Function(ConnectionSettings) createLink,
    Future<List<UsbDeviceOption>> Function()? listUsbDevices,
    CalibrationStore? calibrationStore,
    ClassicScanner? classicScanner,
    ConnectionSettings settings = const ConnectionSettings(),
  }) : _store = store,
       _createLink = createLink,
       _listUsbDevices = listUsbDevices,
       _calibrationStore = calibrationStore,
       _classicScanner = classicScanner,
       _settings = settings;

  final ConnectionStore _store;
  final MachineLink Function(ConnectionSettings) _createLink;
  final Future<List<UsbDeviceOption>> Function()? _listUsbDevices;
  final CalibrationStore? _calibrationStore;
  final ClassicScanner? _classicScanner;
  MachineClient? _client;
  String? Function()? _diagnostic;
  StreamSubscription<MachineEvent>? _events;
  StreamSubscription<void>? _losses;
  Future<void> _closing = Future<void>.value();
  var _attempt = 0;
  var _disposed = false;

  ConnectionSettings _settings;
  var _status = ConnectionStatus.disconnected;
  MachineConfig? _config;
  Position? _position;
  var _deviceBusy = false;
  var _commandPending = false;
  var _foreground = true;
  var _stopsPending = 0;
  var _stepIndex = 0;
  PointId? _selectedPoint;
  String? _error;
  _TrayRun? _testRun;
  final _trayResults = <int, TrayResult>{};
  ({String message, bool failed})? _testSummary;
  var _usbDevices = const <UsbDeviceOption>[];
  var _scanningUsb = false;
  String? _usbScanError;
  StoreBackedBridge? _bridge;
  var _machineRecords = const <MachineRecord>[];
  var _loadingRecords = false;
  var _scanningClassic = false;
  var _sppDevices = const <SppDeviceOption>[];
  String? _classicScanError;
  // ignore: cancel_subscriptions
  StreamSubscription<SppDeviceOption>? _classicScan;
  Timer? _classicScanTimer;
  String? _lastRfid;

  ConnectionSettings get settings => _settings;
  ConnectionStatus get status => _status;
  MachineConfig? get config => _config;
  Position? get position => _position;
  bool get connected => _status == ConnectionStatus.connected;
  bool get busy =>
      _deviceBusy || _commandPending || _testRun != null || _stopsPending > 0;
  bool get canOperate =>
      connected && _foreground && _client?.isOpen == true && !busy;
  PointId? get selectedPoint => _selectedPoint;
  int get stepIndex => _stepIndex;
  String? get error => _error;
  List<UsbDeviceOption> get usbDevices => _usbDevices;
  bool get scanningUsb => _scanningUsb;
  String? get usbScanError => _usbScanError;

  void setForeground(bool foreground) {
    if (_disposed || _foreground == foreground) return;
    _foreground = foreground;
    // Stop on the first loss of focus, before Android can suspend the app.
    if (!foreground && connected) unawaited(stop());
    _notify();
  }

  Future<void> refreshUsbDevices() async {
    if (_scanningUsb || _disposed) return;
    _scanningUsb = true;
    _usbScanError = null;
    _notify();
    try {
      _usbDevices = List.unmodifiable(
        await _listUsbDevices?.call() ?? const <UsbDeviceOption>[],
      );
    } on Exception {
      _usbDevices = const [];
      _usbScanError =
          'Could not list USB devices. Check the cable and try again.';
    } finally {
      _scanningUsb = false;
      _notify();
    }
  }

  void clearConnectionError() {
    if (_error == null || connected) return;
    _error = null;
    _notify();
  }

  Future<void> connect(ConnectionSettings settings) => _connect(settings);

  Future<void> retry() => connect(_settings);

  Future<void> disconnect() {
    _attempt++;
    stopClassicScan();
    final closing = _release(stop: connected);
    _status = ConnectionStatus.disconnected;
    _config = null;
    _selectedPoint = null;
    _stepIndex = 0;
    _position = null;
    _deviceBusy = false;
    _commandPending = false;
    _stopsPending = 0;
    _bridge = null;
    _lastRfid = null;
    _clearTests();
    _error = null;
    _notify();
    return closing;
  }

  void _onEvent(MachineEvent event) {
    if (event.type == MachineEventType.position) {
      try {
        final report = Position.fromJson(event.data);
        if (report.x == null && report.y == null) return;
        _position = Position(
          x: report.x ?? _position?.x,
          y: report.y ?? _position?.y,
        );
        _notify();
      } on FormatException {
        // A position is only usable if its coordinates were reported correctly.
      }
    } else if (event case MachineEvent(
      type: MachineEventType.busy,
      data: {'busy': final bool moving},
    )) {
      _deviceBusy = moving;
      _notify();
    } else if (event.type == MachineEventType.testProgress ||
        event.type == MachineEventType.testDone) {
      _onTestEvent(event);
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> _release({bool stop = false}) {
    final client = _client;
    _client = null;
    _diagnostic = null;
    final events = _events?.cancel();
    final losses = _losses?.cancel();
    _events = null;
    _losses = null;
    if (client == null) return _closing;
    return _closing = _closeClient(client, events, losses, stop);
  }

  @override
  void dispose() {
    _disposed = true;
    _attempt++;
    stopClassicScan();
    unawaited(_release(stop: connected));
    super.dispose();
  }
}
