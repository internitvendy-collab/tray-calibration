// Flashes Intel HEX images to ATmega328P (Arduino Nano) via STK500v1 over USB.

import 'dart:async';
import 'dart:typed_data';

import 'package:skio_usb_serial/skio_usb_serial.dart';

import 'intel_hex.dart';

class FlashProgress {
  const FlashProgress({
    required this.stage,
    required this.fraction,
    this.detail,
  });

  final String stage;
  final double fraction;
  final String? detail;
}

class Stk500Exception implements Exception {
  const Stk500Exception(this.message);
  final String message;

  @override
  String toString() => message;
}

// Abstracts a serial port so STK500v1 protocol logic is fully unit-testable.
abstract interface class Stk500Port {
  Stream<Uint8List> get input;
  Future<void> write(List<int> data);
  Future<void> setSignals({bool? dtr, bool? rts});
  Future<void> close();
}

class SerialStk500Port implements Stk500Port {
  SerialStk500Port(this._port);

  final UsbSerialPort _port;

  static Future<SerialStk500Port> open(String deviceId, int baudRate) async {
    final devices = await UsbSerialPort.list();
    final device = devices.where((item) => item.id == deviceId).firstOrNull;
    if (device == null) {
      throw const Stk500Exception('USB device not found. Refresh the list.');
    }
    final access = await UsbSerialPort.access.requestAccess(device);
    if (!access.isUsable) {
      throw const Stk500Exception(
        'USB access denied. Allow USB permission when Android prompts.',
      );
    }
    final port = await UsbSerialPort.open(
      device,
      config: SerialConfig(baudRate: baudRate),
      writeTimeout: const Duration(seconds: 4),
    );
    return SerialStk500Port(port);
  }

  @override
  Stream<Uint8List> get input => _port.input;

  @override
  Future<void> write(List<int> data) => _port.write(data);

  @override
  Future<void> setSignals({bool? dtr, bool? rts}) =>
      _port.setSignals(dtr: dtr, rts: rts);

  @override
  Future<void> close() => _port.close();
}

class _ByteReader {
  _ByteReader(Stream<Uint8List> stream) {
    _sub = stream.listen(
      (chunk) {
        _buffer.addAll(chunk);
        _wakeWaiters();
      },
      onError: (Object error) {
        _error = error;
        _closed = true;
        _wakeWaiters();
      },
      onDone: () {
        _closed = true;
        _wakeWaiters();
      },
    );
  }

  final _buffer = <int>[];
  late final StreamSubscription<Uint8List> _sub;
  Completer<void>? _waiter;
  Object? _error;
  var _closed = false;

  void clear() => _buffer.clear();

  void _wakeWaiters() {
    final waiter = _waiter;
    if (waiter != null && !waiter.isCompleted) {
      _waiter = null;
      waiter.complete();
    }
  }

  Future<List<int>> readExact(
    int count, {
    Duration timeout = const Duration(milliseconds: 600),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (_buffer.length < count) {
      if (_error != null) throw Stk500Exception('Serial read error: $_error');
      if (_closed) throw const Stk500Exception('USB connection closed.');
      final remaining = deadline.difference(DateTime.now());
      if (remaining <= Duration.zero) {
        throw Stk500Exception(
          'Timed out waiting for $count byte(s) from bootloader '
          '(received ${_buffer.length}).',
        );
      }
      final waiter = _waiter ??= Completer<void>();
      try {
        await waiter.future.timeout(remaining);
      } on TimeoutException {
        // Loop checks remaining and throws a descriptive Stk500Exception.
      }
    }
    final out = _buffer.sublist(0, count);
    _buffer.removeRange(0, count);
    return out;
  }

  Future<void> dispose() => _sub.cancel();
}

typedef PortOpener = Future<Stk500Port> Function(String deviceId, int baudRate);

class Stk500v1Flasher {
  Stk500v1Flasher({PortOpener? openPort})
    : _openPort = openPort ?? SerialStk500Port.open;

  static const _pageSize = 128;
  static const _maxFlashBytes = 30720; // Safe floor for ATmega328P Nano

  static const _cmndGetSync = 0x30;
  static const _cmndEnterProgmode = 0x50;
  static const _cmndLeaveProgmode = 0x51;
  static const _cmndLoadAddress = 0x55;
  static const _cmndProgPage = 0x64;
  static const _cmndReadPage = 0x74;
  static const _cmndReadSign = 0x75;
  static const _syncCrcEop = 0x20;
  static const _respInSync = 0x14;
  static const _respOk = 0x10;

  final PortOpener _openPort;

  Future<void> flash({
    required String deviceId,
    required IntelHexImage image,
    List<int> baudRates = const [115200, 57600],
    bool verify = true,
    void Function(FlashProgress progress)? onProgress,
    void Function(String line)? onLog,
  }) async {
    if (image.length == 0) {
      throw const Stk500Exception('Intel HEX image is empty.');
    }
    if (image.length > _maxFlashBytes) {
      throw Stk500Exception(
        'Firmware (${image.length} bytes) exceeds ATmega328P flash budget '
        '($_maxFlashBytes bytes).',
      );
    }

    final pages = image.toPages(pageSize: _pageSize);
    Stk500Exception? lastError;

    for (final baud in baudRates) {
      onLog?.call('Opening USB device at $baud baud...');
      onProgress?.call(
        FlashProgress(stage: 'Connecting ($baud baud)', fraction: 0.04),
      );
      final port = await _openPort(deviceId, baud);
      final reader = _ByteReader(port.input);
      try {
        await _syncWithReset(port, reader, onLog);
        await _programPages(
          port: port,
          reader: reader,
          pages: pages,
          verify: verify,
          onProgress: onProgress,
          onLog: onLog,
        );
        onProgress?.call(
          const FlashProgress(stage: 'Flash complete', fraction: 1.0),
        );
        onLog?.call('Upload and verification succeeded.');
        return;
      } on Stk500Exception catch (error) {
        lastError = error;
        onLog?.call('Attempt at $baud baud failed: ${error.message}');
      } finally {
        await reader.dispose();
        await port.close();
      }
    }

    throw lastError ?? const Stk500Exception('Bootloader sync failed.');
  }

  Future<void> _syncWithReset(
    Stk500Port port,
    _ByteReader reader,
    void Function(String line)? onLog,
  ) async {
    // Assert DTR/RTS (low on TTL) then release to discharge the 100nF reset cap.
    await port.setSignals(dtr: false, rts: false);
    await Future<void>.delayed(const Duration(milliseconds: 80));
    await port.setSignals(dtr: true, rts: true);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    await port.setSignals(dtr: false, rts: false);
    await Future<void>.delayed(const Duration(milliseconds: 120));
    reader.clear();

    for (var attempt = 1; attempt <= 8; attempt++) {
      reader.clear();
      await port.write(const [_cmndGetSync, _syncCrcEop]);
      try {
        await _expectSyncOk(reader, timeout: const Duration(milliseconds: 220));
        onLog?.call('Synced with Arduino Nano bootloader (attempt $attempt).');
        return;
      } on Stk500Exception {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
    throw const Stk500Exception(
      'Arduino Nano bootloader did not respond to STK500 sync.',
    );
  }

  Future<void> _programPages({
    required Stk500Port port,
    required _ByteReader reader,
    required List<Uint8List> pages,
    required bool verify,
    void Function(FlashProgress progress)? onProgress,
    void Function(String line)? onLog,
  }) async {
    await port.write(const [_cmndReadSign, _syncCrcEop]);
    final signReply = await reader.readExact(5);
    if (signReply[0] != _respInSync || signReply[4] != _respOk) {
      throw const Stk500Exception('Failed to read AVR chip signature.');
    }
    final sigHex = signReply
        .sublist(1, 4)
        .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
        .join(' ');
    onLog?.call('AVR signature: $sigHex');
    if (signReply[1] != 0x1E || signReply[2] != 0x95 || signReply[3] != 0x0F) {
      throw Stk500Exception(
        'Unexpected chip signature $sigHex (expected ATmega328P: 1E 95 0F).',
      );
    }

    await port.write(const [_cmndEnterProgmode, _syncCrcEop]);
    await _expectSyncOk(reader);

    final writeWeight = verify ? 0.55 : 0.85;
    for (var i = 0; i < pages.length; i++) {
      final page = pages[i];
      final wordAddr = (i * _pageSize) >> 1;
      await _loadAddress(port, reader, wordAddr);
      final packet = <int>[
        _cmndProgPage,
        (_pageSize >> 8) & 0xFF,
        _pageSize & 0xFF,
        0x46, // 'F' = Flash
        ...page,
        _syncCrcEop,
      ];
      await port.write(packet);
      await _expectSyncOk(reader, timeout: const Duration(milliseconds: 1200));
      onProgress?.call(
        FlashProgress(
          stage: 'Writing flash',
          fraction: 0.1 + writeWeight * ((i + 1) / pages.length),
          detail: 'Page ${i + 1} / ${pages.length}',
        ),
      );
    }
    onLog?.call(
      'Wrote ${pages.length} flash page(s) (${pages.length * _pageSize} bytes).',
    );

    if (verify) {
      for (var i = 0; i < pages.length; i++) {
        final expected = pages[i];
        final wordAddr = (i * _pageSize) >> 1;
        await _loadAddress(port, reader, wordAddr);
        await port.write(const [
          _cmndReadPage,
          (_pageSize >> 8) & 0xFF,
          _pageSize & 0xFF,
          0x46,
          _syncCrcEop,
        ]);
        final reply = await reader.readExact(
          _pageSize + 2,
          timeout: const Duration(milliseconds: 1200),
        );
        if (reply.first != _respInSync || reply.last != _respOk) {
          throw Stk500Exception('Verification framing error at page ${i + 1}.');
        }
        for (var j = 0; j < _pageSize; j++) {
          if (reply[1 + j] != expected[j]) {
            final byteAddr = i * _pageSize + j;
            throw Stk500Exception(
              'Flash mismatch at 0x${byteAddr.toRadixString(16)}: '
              'wrote 0x${expected[j].toRadixString(16)}, '
              'read 0x${reply[1 + j].toRadixString(16)}.',
            );
          }
        }
        onProgress?.call(
          FlashProgress(
            stage: 'Verifying flash',
            fraction: 0.65 + 0.30 * ((i + 1) / pages.length),
            detail: 'Page ${i + 1} / ${pages.length}',
          ),
        );
      }
      onLog?.call('Verified ${pages.length} flash page(s).');
    }

    await port.write(const [_cmndLeaveProgmode, _syncCrcEop]);
    await _expectSyncOk(reader);
  }

  Future<void> _loadAddress(
    Stk500Port port,
    _ByteReader reader,
    int wordAddress,
  ) async {
    await port.write([
      _cmndLoadAddress,
      wordAddress & 0xFF,
      (wordAddress >> 8) & 0xFF,
      _syncCrcEop,
    ]);
    await _expectSyncOk(reader);
  }

  Future<void> _expectSyncOk(
    _ByteReader reader, {
    Duration timeout = const Duration(milliseconds: 600),
  }) async {
    final reply = await reader.readExact(2, timeout: timeout);
    if (reply[0] != _respInSync || reply[1] != _respOk) {
      throw Stk500Exception(
        'Unexpected STK500 response: '
        '[0x${reply[0].toRadixString(16)}, 0x${reply[1].toRadixString(16)}]',
      );
    }
  }
}
