import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:vendroid_calibration/data/links/machine_link.dart';
import 'package:vendroid_calibration/data/models.dart';
import 'package:vendroid_calibration/data/profiles/jig_ascii_dialect.dart';
import 'package:vendroid_calibration/data/profiles/machine_profile.dart';
import 'package:vendroid_calibration/data/profiles/profile_adapter_link.dart';
import 'package:vendroid_calibration/data/protocol.dart';

class ScriptedTransport implements MachineLink {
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

class FakeBridge implements AdapterBridge {
  var trayCount = 3;
  final points = <PointId, Position>{};

  @override
  JsonMap configJson() => {
    'unit': 'mm',
    'axes': ['x', 'y'],
    'tray_count': trayCount,
    'padding': 5,
    'limits': const {'x_max': 300, 'y_max': 520},
    'steps': const [1, 5, 20],
    'points': {
      for (final entry in points.entries) entry.key.wire: entry.value.toJson(),
    },
  };

  @override
  Position? pointAt(PointId point) => points[point];

  @override
  void setPoint(PointId point, Position position) => points[point] = position;

  @override
  void applySettings(int count, num padding) => trayCount = count;
}

Future<ProfileAdapterLink> _connected(
  ScriptedTransport transport,
  FakeBridge bridge,
) async {
  final adapter = ProfileAdapterLink(
    transport: transport,
    dialect: JigDialect(transport.send, DialectBus()),
    bridge: bridge,
    profile: MachineProfile.jigMeasurement,
  );
  final connecting = adapter.connect();
  // Let the connect chain reach the position probe before answering it.
  await pumpEventQueue();
  transport.device('POSITION  X = 10.0 mm   Y = 20.0 mm');
  await connecting;
  return adapter;
}

// Mirrors the session flow: a fresh jig is never trusted as homed, so every
// motion test homes first through the adapter.
Future<void> _home(
  ScriptedTransport transport,
  ProfileAdapterLink adapter,
) async {
  final reply = adapter.send('{"id":98,"cmd":"home","args":{}}');
  await pumpEventQueue();
  transport.device('Homing complete. Both axes at (0,0).');
  await reply;
}

void main() {
  test('jig adapter probes the firmware and serves the app config', () async {
    final transport = ScriptedTransport();
    final adapter = await _connected(transport, FakeBridge());
    expect(transport.sent, contains('P\n'));

    final events = <String>[];
    final subscription = adapter.incoming.listen(events.add);
    addTearDown(subscription.cancel);

    await adapter.send('{"id":1,"cmd":"get_config","args":{}}');
    await pumpEventQueue();
    final messages = events
        .map(decodeMessage)
        .whereType<MachineReply>()
        .toList();
    expect(messages.first.id, 1);
    expect(messages.first.error, isNull);
    expect(messages.first.data['points'], isA<JsonMap>());
  });

  test(
    'jig adapter translates jog into a relative move and reports position',
    () async {
      final transport = ScriptedTransport();
      final adapter = await _connected(transport, FakeBridge());
      await _home(transport, adapter);
      final events = <String>[];
      final subscription = adapter.incoming.listen(events.add);
      addTearDown(subscription.cancel);

      final reply = adapter.send(
        '{"id":2,"cmd":"jog","args":{"axis":"x","delta":5}}',
      );
      await pumpEventQueue();
      // Answer the position print that follows the blocking move.
      transport.device('POSITION  X = 15.0 mm   Y = 20.0 mm');
      await reply;
      await pumpEventQueue();
      expect(transport.sent.last, contains('x+5'));
      final decoded = events.map(decodeMessage).toList();
      expect(
        decoded.whereType<MachineEvent>().any(
          (event) =>
              event.type == MachineEventType.position && event.data['x'] == 15,
        ),
        isTrue,
      );
      expect(decoded.whereType<MachineReply>().first.error, isNull);
    },
  );

  test('jig adapter homes on command and confirms the new origin', () async {
    final transport = ScriptedTransport();
    final adapter = await _connected(transport, FakeBridge());
    final events = <String>[];
    final subscription = adapter.incoming.listen(events.add);
    addTearDown(subscription.cancel);

    final reply = adapter.send('{"id":3,"cmd":"home","args":{}}');
    await pumpEventQueue();
    transport.device('Homing complete. Both axes at (0,0).');
    await reply;
    await pumpEventQueue();
    expect(transport.sent, contains('on\n'));
    expect(transport.sent, contains('h\n'));
    final decoded = events.map(decodeMessage).toList();
    expect(
      decoded.whereType<MachineEvent>().any(
        (event) =>
            event.type == MachineEventType.position &&
            event.data['x'] == 0 &&
            event.data['y'] == 0,
      ),
      isTrue,
    );
    expect(decoded.whereType<MachineReply>().first.error, isNull);
  });

  test('jig adapter goto moves by the delta toward a saved point', () async {
    final transport = ScriptedTransport();
    final bridge = FakeBridge()
      ..points[PointId.tray(1)] = const Position(x: 199, y: 56);
    final adapter = await _connected(transport, bridge);
    await _home(transport, adapter);
    final subscription = adapter.incoming.listen((_) {});
    addTearDown(subscription.cancel);

    final reply = adapter.send(
      '{"id":4,"cmd":"goto","args":{"point":"tray:1"}}',
    );
    await pumpEventQueue();
    transport.device('POSITION  X = 199.0 mm   Y = 0.0 mm');
    await pumpEventQueue();
    transport.device('POSITION  X = 199.0 mm   Y = 56.0 mm');
    await reply;
    // After homing the position is (0,0), so the deltas equal the target.
    expect(transport.sent, contains('x+199.0\n'));
    expect(transport.sent, contains('y+56.0\n'));
  });

  test('jig adapter moves only Y for a pickup point', () async {
    final transport = ScriptedTransport();
    final bridge = FakeBridge()
      ..points[PointId.pickupFloor] = const Position(y: 20);
    final adapter = await _connected(transport, bridge);
    await _home(transport, adapter);
    final subscription = adapter.incoming.listen((_) {});
    addTearDown(subscription.cancel);

    final reply = adapter.send(
      '{"id":41,"cmd":"goto","args":{"point":"pickup_floor"}}',
    );
    await pumpEventQueue();
    transport.device('POSITION  X = 0.0 mm   Y = 20.0 mm');
    await reply;
    expect(transport.sent.where((line) => line.startsWith('x+')), isEmpty);
    expect(transport.sent, contains('y+20.0\n'));
  });

  test('jig adapter refuses goto when the point is not saved', () async {
    final transport = ScriptedTransport();
    final adapter = await _connected(transport, FakeBridge());
    final events = <String>[];
    final subscription = adapter.incoming.listen(events.add);
    addTearDown(subscription.cancel);

    await adapter.send('{"id":5,"cmd":"goto","args":{"point":"tray:2"}}');
    await pumpEventQueue();
    final replies = events
        .map(decodeMessage)
        .whereType<MachineReply>()
        .toList();
    expect(replies.first.error, MachineError.notSet);
  });

  test('jig adapter save_point uses the last reported position', () async {
    final transport = ScriptedTransport();
    final bridge = FakeBridge();
    final adapter = await _connected(transport, bridge);
    final events = <String>[];
    final subscription = adapter.incoming.listen(events.add);
    addTearDown(subscription.cancel);

    final reply = adapter.send(
      '{"id":6,"cmd":"save_point","args":{"point":"tray:1"}}',
    );
    await pumpEventQueue();
    await reply;
    await pumpEventQueue();
    // The probe reported (10, 20); that is what gets saved.
    expect(bridge.points[PointId.tray(1)]?.x, 10);
    expect(bridge.points[PointId.tray(1)]?.y, 20);
    final replies = events
        .map(decodeMessage)
        .whereType<MachineReply>()
        .toList();
    expect(replies.first.data['points'], contains('tray:1'));
  });

  test('jig adapter lets the device reject motion before home', () async {
    final transport = ScriptedTransport();
    final bridge = FakeBridge()
      ..points[PointId.tray(1)] = const Position(x: 10, y: 10);
    final adapter = await _connected(transport, bridge);
    final events = <String>[];
    final subscription = adapter.incoming.listen(events.add);
    addTearDown(subscription.cancel);

    final reply = adapter.send(
      '{"id":7,"cmd":"goto","args":{"point":"tray:1"}}',
    );
    await pumpEventQueue();
    // The app no longer blocks jogging locally; the device enforces homing.
    expect(
      transport.sent
          .where(
            (line) =>
                line.startsWith('x+') ||
                line.startsWith('x-') ||
                line.startsWith('y+') ||
                line.startsWith('y-'),
          )
          .toList(),
      isNotEmpty,
    );
    transport.device('Please Home first');
    await reply;
    await pumpEventQueue();
    final replies = events
        .map(decodeMessage)
        .whereType<MachineReply>()
        .toList();
    expect(replies.first.error, MachineError.notHomed);
  });

  test('jig adapter rejects unsupported commands and answers pings', () async {
    final transport = ScriptedTransport();
    final adapter = await _connected(transport, FakeBridge());
    final events = <String>[];
    final subscription = adapter.incoming.listen(events.add);
    addTearDown(subscription.cancel);

    await adapter.send('{"id":8,"cmd":"rfid","args":{}}');
    await adapter.send('{"id":9,"cmd":"ping","args":{}}');
    await pumpEventQueue();
    final replies = events
        .map(decodeMessage)
        .whereType<MachineReply>()
        .toList();
    expect(replies.first.error, isNotNull);
    expect(replies.last.error, isNull);
    expect(replies.last.id, 9);
  });

  test('jig adapter sequences a tray test and reports progress', () async {
    final transport = ScriptedTransport();
    final bridge = FakeBridge()
      ..points[PointId.tray(1)] = const Position(x: 10, y: 10)
      ..points[PointId.tray(2)] = const Position(x: 20, y: 10)
      ..points[PointId.dispense] = const Position(x: 5, y: 5);
    final adapter = await _connected(transport, bridge);
    await _home(transport, adapter);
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

    final reply = adapter.send('{"id":10,"cmd":"test","args":{"tray":"all"}}');
    await pumpEventQueue();
    await reply;
    // Each axis move prints its own position; tray 2 already sits at Y=10.
    for (final line in [
      'POSITION  X = 10.0 mm   Y = 0.0 mm',
      'POSITION  X = 10.0 mm   Y = 10.0 mm',
      'POSITION  X = 20.0 mm   Y = 10.0 mm',
      'POSITION  X = 5.0 mm   Y = 10.0 mm',
      'POSITION  X = 5.0 mm   Y = 5.0 mm',
    ]) {
      transport.device(line);
      await pumpEventQueue();
    }
    await done.future.timeout(const Duration(seconds: 5));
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
            event.data['passed'] == 2 &&
            event.data['failed'] == 1,
      ),
      isTrue,
    );
  });

  test('jig dialect reports whether MOVING was received before timeout', () async {
    final transport = ScriptedTransport();
    final dialect = JigDialect(transport.send, DialectBus());
    final connecting = dialect.connect();
    await pumpEventQueue();
    dialect.onLine('POSITION  X = 0.00 mm   Y = 0.00 mm');
    await connecting;

    // Without MOVING: points to RX (D0) / no reply.
    final noEcho = dialect.jog(MachineAxis.x, 1.0);
    await expectLater(noEcho, throwsA(isA<TimeoutException>()));
    expect(dialect.lastDiagnostic, contains('no MOVING echo'));

    // With MOVING: points to power / driver / EMI during movement.
    final withEcho = dialect.jog(MachineAxis.x, 1.0);
    await pumpEventQueue();
    dialect.onLine('MOVING');
    await expectLater(withEcho, throwsA(isA<TimeoutException>()));
    expect(dialect.lastDiagnostic, contains('Nano received the move (MOVING)'));
  });
}
