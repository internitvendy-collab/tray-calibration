// Opens a selected USB serial adapter and exchanges newline-framed messages.

import 'dart:async';

import 'package:flutter/foundation.dart';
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

  // Enable with `--dart-define=USB_TRACE=true` to log raw serial traffic.
  static const _trace = bool.fromEnvironment('USB_TRACE');

  static String _hex(List<int> bytes, {int max = 128}) {
    final shown = bytes.length > max ? bytes.sublist(0, max) : bytes;
    final text = shown
        .map((byte) => (byte & 0xff).toRadixString(16).padLeft(2, '0'))
        .join(' ');
    return bytes.length > max ? '$text ... (+${bytes.length - max})' : text;
  }

  static Future<List<UsbDeviceOption>> listDevices() async => [
    for (final device in await UsbSerialPort.list())
      (
        id: device.id,
        label: device.name == null
            ? device.id
            : '${device.name} (${device.id.split('/').last})',
      ),
  ];

  // A PC serial monitor leaves DTR asserted after opening the port; many USB
  // serial bridges drive the controller reset from that line. Android's driver
  // opens with both lines deasserted, which can leave a controller held in
  // reset or never rebooted, so the sketch never answers. Release, then assert
  // DTR/RTS to reproduce the PC reset pulse.
  Future<void> _resetController(UsbSerialPort port) async {
    try {
      await port.setSignals(dtr: false, rts: false);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      await port.setSignals(dtr: true, rts: true);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      if (_trace) debugPrint('[USB] DTR/RTS asserted (controller reset)');
    } on Object catch (error) {
      // Adapters without modem control still work; the probe is the fallback.
      if (_trace) debugPrint('[USB] DTR/RTS unavailable: $error');
    }
  }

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
      if (_trace) {
        debugPrint('[USB] opened ${device.id} at $_baud baud');
      }
      await _resetController(port);
      final input = _trace
          ? port.input.map((chunk) {
              debugPrint('[USB RX ${chunk.length}] ${_hex(chunk)}');
              return chunk;
            })
          : port.input;
      _messages = decodeLineFrames(input).listen(
        (line) {
          if (_trace) debugPrint('[USB LINE] $line');
          _incoming.add(line);
        },
        onError: (Object error, StackTrace trace) {
          if (_trace) debugPrint('[USB ERROR] $error');
          if (!_incoming.isClosed) _incoming.addError(error, trace);
        },
        onDone: () {
          if (_trace) debugPrint('[USB DONE] input stream closed');
          unawaited(_incoming.close());
        },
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
    if (_trace) debugPrint('[USB TX] ${message.trimRight()}');
    try {
      await port.write(encodeLineFrame(message));
    } catch (error) {
      if (_trace) debugPrint('[USB TX ERR] $error');
      rethrow;
    }
  }

  @override
  Future<void> disconnect() async {
    if (_trace) debugPrint('[USB CLOSE] disconnecting');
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
