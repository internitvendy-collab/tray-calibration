// Opens a selected USB serial adapter and exchanges newline-framed messages.

import 'dart:async';

import 'package:skio_usb_serial/skio_usb_serial.dart';

import '../connection_settings.dart';
import 'line_frames.dart';
import 'machine_link.dart';

class UsbLink implements MachineLink {
  UsbLink(this._deviceId, this._baud);

  final String? _deviceId;
  final int _baud;
  final _incoming = StreamController<String>.broadcast();
  UsbSerialPort? _port;
  StreamSubscription<String>? _messages;
  var _closed = false;

  static Future<List<UsbDeviceOption>> listDevices() async => [
    for (final device in await UsbSerialPort.list())
      (
        id: device.id,
        label: device.name == null
            ? device.id
            : '${device.name} (${device.id.split('/').last})',
      ),
  ];

  @override
  Stream<String> get incoming => _incoming.stream;

  @override
  Future<void> connect() async {
    try {
      final devices = await UsbSerialPort.list();
      final device = devices.where((item) => item.id == _deviceId).firstOrNull;
      if (_closed) throw LinkIssue.disconnected;
      if (device == null) throw LinkIssue.usbNotFound;
      final access = await UsbSerialPort.access.requestAccess(device);
      if (_closed) throw LinkIssue.disconnected;
      if (!access.isUsable) throw LinkIssue.usbAccessDenied;

      final port = await UsbSerialPort.open(
        device,
        config: SerialConfig(baudRate: _baud),
      );
      if (_closed) {
        await port.close();
        throw LinkIssue.disconnected;
      }
      _port = port;
      _messages = decodeLineFrames(port.input).listen(
        _incoming.add,
        onError: (Object error, StackTrace trace) {
          if (!_incoming.isClosed) _incoming.addError(error, trace);
        },
        onDone: () => unawaited(_incoming.close()),
      );
    } on AccessDenied {
      throw LinkIssue.usbAccessDenied;
    } on DeviceNotFound {
      throw LinkIssue.usbNotFound;
    } on DeviceBusy {
      throw LinkIssue.usbBusy;
    }
  }

  @override
  Future<void> send(String message) async {
    final port = _port;
    if (port == null || !port.isOpen) throw LinkIssue.disconnected;
    await port.write(encodeLineFrame(message));
  }

  @override
  Future<void> disconnect() async {
    _closed = true;
    final port = _port;
    _port = null;
    try {
      await port?.close();
    } finally {
      await _messages?.cancel();
      if (!_incoming.isClosed) await _incoming.close();
    }
  }
}
