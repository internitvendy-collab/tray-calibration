// Connects to the production ESP32 master over Bluetooth Classic SPP.

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_bluetooth_serial_plus/flutter_bluetooth_serial_plus.dart';

import '../connection_settings.dart';
import 'line_frames.dart';
import 'machine_link.dart';

class ClassicSppLink implements MachineLink {
  ClassicSppLink(this._address, {this.pin = '1234'});

  final String _address;

  // The ESP32 BluetoothSerial default pairing PIN; the JSON `auth` password is
  // separate and is injected by NastaEsp32Dialect.
  final String pin;
  final _incoming = StreamController<String>.broadcast();
  BluetoothConnection? _connection;
  StreamSubscription<String>? _reader;
  var _closed = false;

  @override
  Stream<String> get incoming => _incoming.stream;

  @override
  Future<void> connect() async {
    if (_address.isEmpty) throw LinkIssue.bluetoothNotFound;
    final serial = FlutterBluetoothSerial.instance;
    try {
      if (!await serial.ensurePermissions())
        throw LinkIssue.bluetoothPermission;
      if (await serial.isEnabled != true) throw LinkIssue.bluetoothDisabled;
    } on LinkIssue {
      rethrow;
    } catch (_) {
      throw LinkIssue.bluetoothDisabled;
    }
    if (_closed) throw LinkIssue.disconnected;
    // Best-effort pairing. Android may already have bonded the device, and
    // some modules connect without bonding; failures are not fatal.
    try {
      final bonded = await serial.getBondedDevices();
      final alreadyBonded = bonded.any((device) => device.address == _address);
      if (!alreadyBonded) {
        await serial.bondDeviceAtAddress(
          _address,
          pin: pin.trim().isEmpty ? null : pin,
        );
      }
    } catch (_) {
      // Continue: Android can still connect or prompt during the connection.
    }
    if (_closed) throw LinkIssue.disconnected;
    try {
      final connection = await BluetoothConnection.toAddress(_address)
          .timeout(const Duration(seconds: 15));
      if (_closed) {
        unawaited(connection.finish());
        throw LinkIssue.disconnected;
      }
      _connection = connection;
      _reader = decodeLineFrames(connection.input).listen(
        _incoming.add,
        onDone: () => _incoming.close(),
        onError: (Object _) => _incoming.close(),
      );
    } on LinkIssue {
      rethrow;
    } catch (_) {
      throw LinkIssue.bluetoothConnectFailed;
    }
  }

  @override
  Future<void> send(String message) async {
    final connection = _connection;
    if (connection == null || _closed) throw LinkIssue.disconnected;
    try {
      connection.output.add(Uint8List.fromList(encodeLineFrame(message)));
      await connection.output.allSent;
    } on Exception {
      throw LinkIssue.disconnected;
    }
  }

  @override
  Future<void> disconnect() async {
    _closed = true;
    final connection = _connection;
    _connection = null;
    try {
      await _reader?.cancel();
    } finally {
      _reader = null;
      try {
        await connection?.finish();
      } catch (_) {
        // The remote end may already have closed the socket.
      }
      if (!_incoming.isClosed) await _incoming.close();
    }
  }
}

// Lists already-paired devices and discovers nearby ones for the connect form.
abstract interface class ClassicScanner {
  Stream<SppDeviceOption> scan();
}

class ReactiveClassicScanner implements ClassicScanner {
  ReactiveClassicScanner([FlutterBluetoothSerial? serial])
    : _serial = serial ?? FlutterBluetoothSerial.instance;

  final FlutterBluetoothSerial _serial;

  @override
  Stream<SppDeviceOption> scan() async* {
    bool enabled;
    try {
      if (!await _serial.ensurePermissions()) {
        throw LinkIssue.bluetoothPermission;
      }
      enabled = await _serial.isEnabled ?? false;
    } on LinkIssue {
      rethrow;
    } on Exception {
      enabled = false;
    }
    if (!enabled) throw LinkIssue.bluetoothDisabled;

    // Bonded devices need no discovery and respond instantly, so surface them
    // first, then stream anything discovered nearby on top.
    try {
      final bonded = await _serial.getBondedDevices();
      for (final device in bonded) {
        final name = device.name?.trim() ?? '';
        if (name.isEmpty || !_isSppDevice(device)) continue;
        yield (id: device.address, name: name, rssi: null);
      }
    } on Exception {
      // Discovery can still find the device even if the bonded list fails.
    }

    await for (final result in _serial.startDiscovery()) {
      final device = result.device;
      final name = device.name?.trim() ?? '';
      if (name.isEmpty || !_isSppDevice(device)) continue;
      yield (id: device.address, name: name, rssi: result.rssi);
    }
  }

  // SPP is a Classic service. Hide BLE-only devices (for example the old BLE
  // test controller) so they cannot be selected by mistake.
  static bool _isSppDevice(BluetoothDevice device) =>
      device.type != BluetoothDeviceType.le;
}
