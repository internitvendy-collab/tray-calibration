import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:skio_usb_serial/platform_interface.dart';
import 'package:skio_usb_serial/skio_usb_serial.dart';
import 'package:vendroid_calibration/data/links/machine_link.dart';
import 'package:vendroid_calibration/data/links/usb_link.dart';

void main() {
  late _UsbPlatform platform;
  setUp(() {
    final previous = UsbSerialPlatform.instance;
    addTearDown(() => UsbSerialPlatform.instance = previous);
    platform = _UsbPlatform();
    UsbSerialPlatform.instance = platform;
  });

  test(
    'USB lists adapters, opens the selected baud, and transfers frames',
    () async {
      expect(await UsbLink.listDevices(), [
        (id: 'port1', label: 'Arduino (port1)'),
      ]);
      final link = UsbLink('port1', 9600);
      addTearDown(link.disconnect);
      await link.connect();
      expect(platform.requested, _UsbPlatform.device);
      expect(platform.settings?.baudRate, 9600);
      expect(platform.settings?.dataBits, 8);

      const outgoing = '{"id":1,"cmd":"get_config","args":{}}';
      await link.send(outgoing);
      expect(platform.port.writes, ['$outgoing\n']);

      final messages = link.incoming.toList();
      platform.port.receive('booting\n{"id":1');
      platform.port.receive(',"ok":true,"data":{}}\r\n');
      await platform.port.close();
      expect(await messages, ['booting', '{"id":1,"ok":true,"data":{}}']);
    },
  );

  test('USB does not open a port after permission is declined', () async {
    platform.permission = AccessStatus.denied;
    final link = UsbLink('port1', 115200);
    addTearDown(link.disconnect);
    await expectLater(link.connect(), throwsA(LinkIssue.usbAccessDenied));
    expect(platform.settings, isNull);
  });
}

final class _UsbPlatform extends UsbSerialPlatform {
  static const device = DeviceHandle(id: 'port1', name: 'Arduino');
  final port = _SerialPort();
  AccessStatus permission = AccessStatus.granted;
  SerialConfig? settings;
  DeviceHandle? requested;

  @override
  Stream<DeviceEvent> get events => const Stream.empty();

  @override
  bool get requiresUserSelection => false;

  @override
  Future<List<DeviceHandle>> list() async => [device];

  @override
  Future<DeviceHandle?> request(List<DeviceFilter> filters) async => null;

  @override
  Future<AccessReport> checkAccess([DeviceHandle? device]) async =>
      AccessReport(permission);

  @override
  Future<AccessReport> requestAccess([DeviceHandle? device]) async {
    requested = device;
    return AccessReport(permission);
  }

  @override
  Future<bool> openSettings() async => false;

  @override
  Future<SerialConnection> open(
    DeviceHandle device,
    SerialConfig config,
  ) async {
    settings = config;
    return port;
  }
}

class _SerialPort implements SerialConnection {
  final _input = StreamController<Uint8List>();
  final writes = <String>[];

  @override
  Stream<Uint8List> get input => _input.stream;

  @override
  Future<void> write(Uint8List data, Duration timeout) async =>
      writes.add(utf8.decode(data));

  void receive(String chunk) =>
      _input.add(Uint8List.fromList(utf8.encode(chunk)));

  @override
  Future<void> setSignals({bool? dtr, bool? rts}) async {}

  @override
  Future<void> close() => _input.close();
}
