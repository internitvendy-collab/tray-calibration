import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:vendroid_calibration/data/links/machine_link.dart';
import 'package:vendroid_calibration/data/models.dart';
import 'package:vendroid_calibration/data/profiles/jig_ascii_dialect.dart';
import 'package:vendroid_calibration/data/profiles/machine_profile.dart';
import 'package:vendroid_calibration/data/profiles/nasta_esp32_dialect.dart';
import 'package:vendroid_calibration/data/profiles/profile_adapter_link.dart';
import 'package:vendroid_calibration/data/protocol.dart';

class _SppFake implements MachineLink {
  final _incoming = StreamController<String>.broadcast();
  final sent = <String>[];

  @override
  Stream<String> get incoming => _incoming.stream;

  @override
  Future<void> connect() async {}

  @override
  Future<void> send(String message) async => sent.add(message);

  @override
  Future<void> disconnect() => _incoming.close();

  void device(String line) => _incoming.add(line);
}

class _EmptyBridge implements AdapterBridge {
  @override
  int get trayCount => 2;

  @override
  JsonMap configJson() => {
    'unit': 'mm',
    'axes': ['x', 'y'],
    'tray_count': trayCount,
    'padding': 5,
    'limits': const {'x_max': 300, 'y_max': 520},
    'steps': const [1, 5, 20],
    'points': const <String, Object?>{},
  };

  @override
  Position? pointAt(PointId point) => null;

  @override
  void applySettings(int count, num padding) {}

  @override
  void setPoint(PointId point, Position position) {}
}

Future<ProfileAdapterLink> _connected(_SppFake transport) async {
  final adapter = ProfileAdapterLink(
    transport: transport,
    dialect: NastaEsp32Dialect(
      transport.send,
      DialectBus(),
      authPassword: '1234',
    ),
    bridge: _EmptyBridge(),
    profile: MachineProfile.nastaEsp32,
  );
  await adapter.connect();
  return adapter;
}

void main() {
  test('dispense sends the authenticated ESP32 command and reports results', () async {
    final transport = _SppFake();
    final adapter = await _connected(transport);
    final events = <String>[];
    final done = Completer<void>();
    final subscription = adapter.incoming.listen((line) {
      events.add(line);
      final message = decodeMessage(line);
      if (message is MachineEvent &&
          message.type == MachineEventType.testDone &&
          !done.isCompleted) {
        done.complete();
      }
    });
    addTearDown(subscription.cancel);

    final reply = adapter.send('{"id":1,"cmd":"test","args":{"tray":1}}');
    await pumpEventQueue();
    await reply;
    expect(
      transport.sent.last.trim(),
      '{"auth":"1234","cmd":"DISPENSE","dispenser_no":1}',
    );
    transport.device(
      '{"status":"success","message":"Dispensing started","dispenser_no":"1"}',
    );
    await pumpEventQueue();
    expect(
      events
          .map(decodeMessage)
          .whereType<MachineEvent>()
          .any((event) => event.data['busy'] == true),
      isTrue,
    );
    transport.device(
      '{"status":"complete","message":"Dispensing finished","dispenser_no":"1"}',
    );
    await done.future.timeout(const Duration(seconds: 5));
    await pumpEventQueue();
    final decoded = events.map(decodeMessage).toList();
    expect(
      decoded.whereType<MachineEvent>().any(
        (event) =>
            event.type == MachineEventType.testProgress &&
            event.data['tray'] == 1 &&
            event.data['ok'] == true,
      ),
      isTrue,
    );
    expect(
      decoded.whereType<MachineEvent>().any(
        (event) =>
            event.type == MachineEventType.testDone &&
            event.data['passed'] == 1 &&
            event.data['failed'] == 0,
      ),
      isTrue,
    );
    expect(decoded.whereType<MachineReply>().first.error, isNull);
  });

  test('wrong auth fails the tray with an access error', () async {
    final transport = _SppFake();
    final adapter = await _connected(transport);
    final events = <String>[];
    final done = Completer<void>();
    final subscription = adapter.incoming.listen((line) {
      events.add(line);
      final message = decodeMessage(line);
      if (message is MachineEvent &&
          message.type == MachineEventType.testDone &&
          !done.isCompleted) {
        done.complete();
      }
    });
    addTearDown(subscription.cancel);

    final reply = adapter.send('{"id":2,"cmd":"test","args":{"tray":1}}');
    await pumpEventQueue();
    await reply;
    transport.device('{"status":"access_denied"}');
    await done.future.timeout(const Duration(seconds: 5));
    await pumpEventQueue();
    final decoded = events.map(decodeMessage).toList();
    // The per-tray progress carries the reason; the run itself completes.
    expect(
      decoded.whereType<MachineEvent>().any(
        (event) =>
            event.type == MachineEventType.testProgress &&
            event.data['tray'] == 1 &&
            event.data['ok'] == false &&
            event.data['error'] == MachineError.accessDenied.wire,
      ),
      isTrue,
    );
    expect(
      decoded.whereType<MachineEvent>().any(
        (event) =>
            event.type == MachineEventType.testDone &&
            event.data['failed'] == 1,
      ),
      isTrue,
    );
  });

  test('a busy machine fails the tray without hanging', () async {
    final transport = _SppFake();
    final adapter = await _connected(transport);
    final events = <String>[];
    final done = Completer<void>();
    final subscription = adapter.incoming.listen((line) {
      events.add(line);
      final message = decodeMessage(line);
      if (message is MachineEvent &&
          message.type == MachineEventType.testDone &&
          !done.isCompleted) {
        done.complete();
      }
    });
    addTearDown(subscription.cancel);

    final reply = adapter.send('{"id":3,"cmd":"test","args":{"tray":2}}');
    await pumpEventQueue();
    await reply;
    transport.device(
      '{"status":"busy","message":"Machine is busy, try again"}',
    );
    await done.future.timeout(const Duration(seconds: 5));
    await pumpEventQueue();
    final decoded = events.map(decodeMessage).toList();
    expect(
      decoded.whereType<MachineEvent>().any(
        (event) =>
            event.type == MachineEventType.testProgress &&
            event.data['tray'] == 2 &&
            event.data['ok'] == false,
      ),
      isTrue,
    );
    expect(
      decoded.whereType<MachineEvent>().any(
        (event) =>
            event.type == MachineEventType.testDone &&
            event.data['failed'] == 1,
      ),
      isTrue,
    );
  });

  test('motion commands are refused on the dispense-only profile', () async {
    final transport = _SppFake();
    final adapter = await _connected(transport);
    final events = <String>[];
    final subscription = adapter.incoming.listen(events.add);
    addTearDown(subscription.cancel);

    await adapter.send('{"id":4,"cmd":"jog","args":{"axis":"x","delta":5}}');
    await pumpEventQueue();
    final replies = events
        .map(decodeMessage)
        .whereType<MachineReply>()
        .toList();
    expect(replies.first.error, MachineError.unknownCommand);
  });

  test('get_config is served by the adapter, not the device', () async {
    final transport = _SppFake();
    final adapter = await _connected(transport);
    final events = <String>[];
    final subscription = adapter.incoming.listen(events.add);
    addTearDown(subscription.cancel);

    await adapter.send('{"id":5,"cmd":"get_config","args":{}}');
    await pumpEventQueue();
    expect(
      transport.sent.where((line) => line.contains('cmd')).toList(),
      isEmpty,
    );
    final replies = events
        .map(decodeMessage)
        .whereType<MachineReply>()
        .toList();
    expect(replies.first.data['tray_count'], 2);
  });
}
