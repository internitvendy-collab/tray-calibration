import 'package:flutter_test/flutter_test.dart';
import 'package:vendroid_calibration/data/models.dart';
import 'package:vendroid_calibration/data/protocol.dart';
import 'package:vendroid_calibration/data/simulator.dart';

void main() {
  test(
    'reports actual movement and saves pickup points in the right order',
    () async {
      final simulator = Simulator(moveDelay: Duration.zero);
      final connection = simulator.open();
      addTearDown(connection.close);

      expect(
        (await _request(connection, MachineCommand.jog, {
          'axis': 'x',
          'delta': -1,
        })).error,
        MachineError.limitReached,
      );
      await _request(connection, MachineCommand.savePoint, {
        'point': 'pickup_floor',
      });
      expect(
        (await _request(connection, MachineCommand.savePoint, {
          'point': 'pickup_ceil',
        })).error,
        MachineError.limitReached,
      );

      final moved = connection.messages
          .where(
            (message) =>
                message is MachineEvent &&
                message.type == MachineEventType.position,
          )
          .cast<MachineEvent>()
          .first;
      await _request(connection, MachineCommand.jog, {'axis': 'y', 'delta': 5});
      expect((await moved).data, {'x': 0, 'y': 5});
      final saved = await _request(connection, MachineCommand.savePoint, {
        'point': 'pickup_ceil',
      });
      expect(
        MachineConfig.fromJson(saved.data).points[PointId.pickupCeiling]
            ?.toJson(),
        {'y': 5},
      );
    },
  );

  test(
    'mock pairing retries and a token authenticates a new connection',
    () async {
      final simulator = Simulator(pin: '123456');
      final first = simulator.open();
      addTearDown(first.close);
      expect(
        (await _request(first, MachineCommand.getConfig)).error,
        MachineError.badToken,
      );
      expect(
        (await _request(first, MachineCommand.pair, {'pin': '000000'})).error,
        MachineError.badPin,
      );
      final token = (await _request(first, MachineCommand.pair, {
        'pin': '123456',
      })).data['token'];
      expect(token, isA<String>());
      await first.close();

      final next = simulator.open();
      addTearDown(next.close);
      final reply = await _request(next, MachineCommand.auth, {'token': token});
      expect(reply.error, isNull);
      expect(MachineConfig.fromJson(reply.data).trayCount, 1);
    },
  );

  test('closing the connection cancels pending simulated motion', () async {
    final simulator = Simulator(moveDelay: const Duration(milliseconds: 15));
    final first = simulator.open();
    addTearDown(first.close);
    await _request(first, MachineCommand.jog, {'axis': 'x', 'delta': 5});
    await first.close();
    await Future<void>.delayed(const Duration(milliseconds: 30));

    final next = simulator.open();
    addTearDown(next.close);
    final position = next.messages
        .where(
          (message) =>
              message is MachineEvent &&
              message.type == MachineEventType.position,
        )
        .cast<MachineEvent>()
        .first;
    await _request(next, MachineCommand.getConfig);
    expect((await position).data, {'x': 0, 'y': 0});
  });
}

Future<MachineReply> _request(
  SimulatorConnection connection,
  MachineCommand command, [
  JsonMap args = const {},
]) {
  final reply = connection.messages
      .where((item) => item is MachineReply)
      .cast<MachineReply>()
      .first;
  connection.send(MachineRequest(1, command, args));
  return reply;
}
