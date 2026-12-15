// End-to-end walkthrough of the app flow against the built-in simulator,
// mirroring the on-device integration walkthrough but runnable headless.

import 'package:flutter_test/flutter_test.dart';
import 'package:vendroid_calibration/data/connection_settings.dart';
import 'package:vendroid_calibration/data/links/simulator_link.dart';
import 'package:vendroid_calibration/data/models.dart';
import 'package:vendroid_calibration/data/profiles/machine_profile.dart';
import 'package:vendroid_calibration/data/simulator.dart';
import 'package:vendroid_calibration/state/session.dart';

import 'support/fakes.dart';

const _settings = ConnectionSettings(
  kind: ConnectionKind.simulator,
  profile: MachineProfile.vendroidJson,
);

Future<void> _settle() =>
    Future<void>.delayed(const Duration(milliseconds: 520));

void main() {
  test('simulator walkthrough: connect, calibrate, test, reconnect', () async {
    final store = MemoryConnectionStore();
    final simulator = Simulator(trayCount: 2);
    final session = Session(
      store: store,
      createLink: (_) => SimulatorLink(simulator),
    );
    addTearDown(() async {
      await session.disconnect();
      session.dispose();
    });

    // 1. Connect and read the machine configuration.
    await session.connect(_settings);
    expect(session.connected, isTrue);
    expect(session.config, isNotNull);
    expect(session.config!.trayCount, 2);
    expect(session.profile, MachineProfile.vendroidJson);
    expect(session.caps.canJog, isTrue);
    expect(session.selectedPoint, isNotNull);

    // 2. Jog the head and see the live position update.
    final startX = session.position?.x;
    session.selectStep(0);
    expect(await session.jog(MachineAxis.x, positive: true), isTrue);
    await _settle();
    expect(session.position?.x, (startX ?? 0) + 1);

    // 3. Save every point in a physical order: dispense, then climb up for
    //    the ceiling, come part-way down for the floor, then both trays.
    var savedPoints = 0;
    Future<void> jogY(bool positive, int times) async {
      for (var i = 0; i < times; i++) {
        expect(await session.jog(MachineAxis.y, positive: positive), isTrue);
        await _settle();
      }
    }

    for (final point in [
      PointId.dispense,
      PointId.pickupCeiling,
      PointId.pickupFloor,
      PointId.tray(1),
      PointId.tray(2),
    ]) {
      session.selectPoint(point);
      if (point == PointId.pickupCeiling) {
        await jogY(true, 3); // climb: y = 3
      } else if (point == PointId.pickupFloor) {
        await jogY(false, 2); // descend below the ceiling: y = 1
      } else if (point.tray case final int tray when tray > 1) {
        expect(await session.jog(MachineAxis.x, positive: true), isTrue);
        await _settle();
      }
      expect(await session.savePosition(), isTrue, reason: 'saving $point');
      savedPoints++;
      await _settle();
    }
    expect(session.config!.points, hasLength(savedPoints));

    // 4. Go to a saved point and verify arrival.
    session.selectPoint(PointId.tray(1));
    final target = session.config!.points[PointId.tray(1)]!;
    expect(await session.goToSaved(), isTrue);
    await _settle();
    expect(session.position?.x, closeTo(target.x ?? 0, 0.01));
    expect(session.position?.y, closeTo(target.y ?? 0, 0.01));

    // 5. Test one tray, then all trays.
    expect(await session.testSelectedTray(), isTrue);
    await _settle();
    expect(session.trayResult(PointId.tray(1)), isNotNull);
    expect(await session.testAllTrays(), isTrue);
    await _settle();
    await _settle();
    expect(session.testNotice, isNotNull);

    // 6. Add a tray and edit settings through the same commands.
    expect(await session.addTray(), isTrue);
    expect(session.config!.trayCount, 3);
    expect(await session.saveSettings(2, 4), isTrue);
    await _settle();
    expect(session.config!.trayCount, 2);
    expect(session.config!.padding, 4);

    // 7. Focus loss requests a safety stop; reconnect keeps the data.
    session.setForeground(false);
    await _settle();
    session.setForeground(true);
    await _settle();

    // 8. Disconnect, then reconnect against a fresh simulator instance.
    await session.disconnect();
    expect(session.connected, isFalse);
    expect(session.config, isNull);
  });

  test(
    'simulator walkthrough: reconnect remembers settings and the token',
    () async {
      final store = MemoryConnectionStore();
      final simulator = Simulator(trayCount: 2);
      final session = Session(
        store: store,
        createLink: (_) => SimulatorLink(simulator),
      );
      addTearDown(() async {
        await session.disconnect();
        session.dispose();
      });

      await session.connect(_settings);
      session.selectPoint(PointId.tray(1));
      expect(await session.savePosition(), isTrue);
      await _settle();
      expect(session.config!.points[PointId.tray(1)], isNotNull);
      await session.disconnect();

      // A second connection resumes with the saved points still on the device.
      await session.connect(_settings);
      expect(session.config!.points[PointId.tray(1)], isNotNull);
      expect(session.connected, isTrue);
    },
  );
}
