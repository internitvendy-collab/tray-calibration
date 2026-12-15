import 'package:flutter_test/flutter_test.dart';
import 'package:vendroid_calibration/data/connection_settings.dart';
import 'package:vendroid_calibration/data/links/simulator_link.dart';
import 'package:vendroid_calibration/data/machine_client.dart';
import 'package:vendroid_calibration/data/models.dart';
import 'package:vendroid_calibration/data/protocol.dart';
import 'package:vendroid_calibration/data/simulator.dart';
import 'package:vendroid_calibration/state/session.dart';

import 'support/fakes.dart';

const simulatorSettings = ConnectionSettings(kind: ConnectionKind.simulator);

void main() {
  test('connects the simulator and adds trays without a fixed limit', () async {
    final store = MemoryConnectionStore();
    final simulator = Simulator();
    final session = Session(
      store: store,
      createLink: (_) => SimulatorLink(simulator),
    );
    addTearDown(() async {
      await session.disconnect();
      session.dispose();
    });

    await session.connect(simulatorSettings);
    expect(session.connected, isTrue);
    expect(store.settings.kind, ConnectionKind.simulator);
    expect(session.config?.trayCount, 1);

    expect(await session.addTray(), isTrue);
    expect(session.config?.trayCount, 2);
    expect(session.selectedPoint, PointId.tray(2));
  });

  testWidgets('pings every ten seconds and drops a silent link', (
    tester,
  ) async {
    var pingCount = 0;
    final link = ScriptedLink((link, request) {
      if (request.command == MachineCommand.ping && pingCount++ == 0) {
        link.reply(request);
      }
    });
    final client = MachineClient(link);
    await client.connect();
    client.startHeartbeat();

    await tester.pump(const Duration(seconds: 9));
    expect(client.isOpen, isTrue);
    expect(
      link.sent.where((request) => request.command == MachineCommand.ping),
      isEmpty,
    );
    await tester.pump(const Duration(seconds: 1));
    expect(client.isOpen, isTrue);
    expect(
      link.sent.where((request) => request.command == MachineCommand.ping),
      hasLength(1),
    );

    await tester.pump(const Duration(seconds: 14));
    expect(client.isOpen, isTrue);
    expect(
      link.sent.where((request) => request.command == MachineCommand.ping),
      hasLength(2),
    );
    await tester.pump(const Duration(seconds: 1));
    expect(client.isOpen, isFalse);
  });

  test('retries the last connection after a disconnect', () async {
    final links = <ScriptedLink>[];
    final session = Session(
      store: MemoryConnectionStore(),
      createLink: (_) {
        final link = ScriptedLink((link, request) {
          if (request.command == MachineCommand.getConfig) {
            link.reply(request, fixtureConfig);
          }
        });
        links.add(link);
        return link;
      },
    );
    addTearDown(() async {
      await session.disconnect();
      session.dispose();
    });

    await session.connect(simulatorSettings);
    await session.disconnect();
    await session.retry();

    expect(links, hasLength(2));
    expect(session.connected, isTrue);
  });

  test('USB reads config again while the serial controller boots', () async {
    final link = ScriptedLink((link, request) {
      if (request.command == MachineCommand.getConfig) {
        if (link.sent.length > 1) link.reply(request, fixtureConfig);
      } else if (request.command == MachineCommand.stop) {
        link.reply(request);
      }
    });
    final session = Session(
      store: MemoryConnectionStore(),
      createLink: (_) => link,
    );
    addTearDown(() async {
      await session.disconnect();
      session.dispose();
    });
    await session.connect(
      const ConnectionSettings(
        kind: ConnectionKind.usb,
        usbDeviceId: 'adapter',
      ),
    );
    expect(session.connected, isTrue);
    expect(link.sent.map((request) => request.command), [
      MachineCommand.getConfig,
      MachineCommand.getConfig,
    ]);
    expect(link.sent.first.id, link.sent.last.id);
  });

}
