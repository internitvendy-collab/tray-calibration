import 'package:flutter_test/flutter_test.dart';
import 'package:vendroid_calibration/data/links/machine_link.dart';
import 'package:vendroid_calibration/data/links/simulator_link.dart';
import 'package:vendroid_calibration/data/models.dart';
import 'package:vendroid_calibration/data/protocol.dart';
import 'package:vendroid_calibration/data/simulator.dart';
import 'package:vendroid_calibration/main.dart';
import 'package:vendroid_calibration/state/session.dart';
import 'package:vendroid_calibration/widgets/material.dart';
import 'package:vendroid_calibration/widgets/point_table.dart';

import 'support/fakes.dart';

void main() {
  testWidgets(
    'sets all points, enforces pickup order, and edits tray settings',
    (tester) async {
      final simulator = Simulator();
      final session = await _open(tester, SimulatorLink(simulator));
      final save = find.widgetWithText(FilledButton, 'Save position');
      expect(session.selectedPoint, PointId.dispense);

      await _tap(tester, save);
      expect(session.selectedPoint, PointId.pickupFloor);
      await _tap(tester, save);
      expect(session.selectedPoint, PointId.pickupCeiling);
      await _tap(tester, save);
      expect(session.error, 'Pickup floor must be lower than pickup ceiling.');
      expect(session.config!.points[PointId.pickupCeiling], isNull);

      await _tap(tester, find.byTooltip('Move up'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(session.position?.y, 1);
      await _tap(tester, save);
      expect(session.config?.points[PointId.pickupCeiling]?.toJson(), {'y': 1});
      expect(session.selectedPoint, PointId.tray(1));
      await _tap(tester, save);
      expect(session.config?.points, hasLength(4));

      await _tap(tester, find.text('Add tray'));
      expect(session.config?.trayCount, 2);
      expect(session.selectedPoint, PointId.tray(2));
      await _tap(tester, save);
      await _tap(tester, find.text('Add tray'));
      expect(session.config?.trayCount, 3);
      await _tap(tester, save);
      expect(session.config?.points, hasLength(6));

      await _tap(tester, find.byTooltip('Tray settings'));
      final fields = find.byType(TextFormField);
      await tester.enterText(fields.first, '2');
      await tester.enterText(fields.last, '2.5');
      await _tap(tester, find.text('Save settings'));
      expect(session.config?.trayCount, 2);
      expect(session.config?.padding, 2.5);
      expect(session.config?.points.containsKey(PointId.tray(3)), isFalse);
      expect(find.text('Save settings'), findsNothing);

      await _tap(tester, _row('Dispense'));
      expect(session.selectedPoint, PointId.dispense);
      await _tap(tester, find.text('Go to saved'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(session.position?.y, 0);
      await _finish(tester, session);
    },
  );

  testWidgets(
    'fits a narrow layout, uses device steps, and hides unlisted arrows',
    (tester) async {
      final link = ScriptedLink((link, request) {
        if (request.command == MachineCommand.getConfig) {
          link.reply(request, {
            ...fixtureConfig,
            'axes': ['y'],
          });
        } else {
          link.reply(request);
        }
      });
      final session = await _open(tester, link, size: const Size(320, 680));
      expect(find.byTooltip('Move left'), findsNothing);
      expect(find.byTooltip('Move right'), findsNothing);
      expect(find.text('Y - cm'), findsOneWidget);
      expect(tester.getSize(find.byTooltip('Move up')), const Size(72, 72));
      await _tap(tester, find.text('Medium\n0.5 cm'));
      await _tap(tester, find.byTooltip('Move up'));
      final jog = link.sent.lastWhere(
        (request) => request.command == MachineCommand.jog,
      );
      expect(jog.args, {'axis': 'y', 'delta': 0.5});
      expect(session.position, isNull);
      expect(tester.takeException(), isNull);
      await _finish(tester, session);
    },
  );

  testWidgets('confirms all-tray tests and displays machine results per tray', (
    tester,
  ) async {
    final session = await _open(
      tester,
      SimulatorLink(
        Simulator(trayCount: 4, testDelay: const Duration(seconds: 1)),
      ),
      size: const Size(420, 1050),
    );
    for (final tray in [1, 3]) {
      session.selectPoint(PointId.tray(tray));
      await tester.pump();
      await _tap(tester, find.text('Save position'));
    }

    await _tap(tester, find.text('Test'));
    await _tap(tester, find.text('All trays'));
    expect(find.text('Test all trays?'), findsOneWidget);
    await _tap(tester, find.text('Cancel'));
    expect(session.busy, isFalse);

    await _tap(tester, find.text('Test'));
    await _tap(tester, find.text('All trays'));
    await _tap(tester, find.text('Test all trays'));
    expect(session.busy, isTrue);
    expect(session.trayResult(PointId.tray(1)), isNull);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Testing trays: 1 of 4 finished.'), findsOneWidget);
    expect(session.trayResult(PointId.tray(1))?.passed, isTrue);
    await tester.pump(const Duration(seconds: 3));
    expect(session.busy, isFalse);
    expect(find.text('Test complete: 1 passed, 3 failed.'), findsOneWidget);
    expect(
      session.trayResult(PointId.tray(3))?.failure,
      contains('reported a problem'),
    );
    expect(
      session.trayResult(PointId.tray(2))?.failure,
      contains('Save a position'),
    );
    expect(find.text('Tested'), findsWidgets);
    expect(find.text('Failed'), findsWidgets);

    session.selectPoint(PointId.tray(1));
    await tester.pump();
    await _tap(tester, find.text('Test'));
    await _tap(tester, find.text('This tray'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Test complete: 1 passed, 0 failed.'), findsOneWidget);
    expect(session.trayResult(PointId.tray(3))?.passed, isFalse);
    await _finish(tester, session);
  });

  testWidgets('explains why This tray is disabled', (tester) async {
    final session = await _open(
      tester,
      SimulatorLink(Simulator(trayCount: 2)),
      size: const Size(420, 1050),
    );
    expect(session.selectedPoint, PointId.dispense);
    await _tap(tester, find.text('Test'));
    expect(find.text('Select a tray first'), findsOneWidget);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();

    session.selectPoint(PointId.tray(1));
    await tester.pump();
    await _tap(tester, find.text('Test'));
    expect(find.text('Save this tray position first'), findsOneWidget);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();
    await _finish(tester, session);
  });

  testWidgets('adds a tray without a fixed tray limit', (tester) async {
    final link = ScriptedLink((link, request) {
      if (request.command == MachineCommand.getConfig) {
        link.reply(request, fixtureConfig);
      } else if (request.command == MachineCommand.saveSettings) {
        final count = request.args['tray_count'] as int;
        link.reply(request, {...fixtureConfig, 'tray_count': count});
      } else {
        link.reply(request);
      }
    });
    final session = await _open(tester, link);
    await _tap(tester, find.text('Add tray'));
    expect(link.sent.last.command, MachineCommand.saveSettings);
    expect(link.sent.last.args['tray_count'], 4);
    expect(session.config?.trayCount, 4);
    expect(session.selectedPoint, PointId.tray(4));
    await _finish(tester, session);
  });
}

Future<Session> _open(
  WidgetTester tester,
  MachineLink link, {
  Size size = const Size(400, 940),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final session = Session(
    store: MemoryConnectionStore(),
    createLink: (_) => link,
  );
  await tester.pumpWidget(CalibrationApp(session: session));
  await _tap(tester, find.text('Simulator'));
  await _tap(tester, find.widgetWithText(FilledButton, 'Connect'));
  expect(session.connected, isTrue);
  return session;
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  if (target.hitTestable().evaluate().isEmpty) {
    await _scrollTo(tester, target);
  }
  await tester.tap(target);
  await tester.pumpAndSettle();
}

Future<void> _scrollTo(WidgetTester tester, Finder target) async {
  final scrollable = find.byType(Scrollable).first;
  for (var i = 0; i < 14 && target.hitTestable().evaluate().isEmpty; i++) {
    await tester.drag(scrollable, const Offset(0, -180));
    await tester.pumpAndSettle();
  }
  for (var i = 0; i < 22 && target.hitTestable().evaluate().isEmpty; i++) {
    await tester.drag(scrollable, const Offset(0, 180));
    await tester.pumpAndSettle();
  }
  if (target.hitTestable().evaluate().isEmpty) {
    throw StateError('Could not reach $target');
  }
}

Finder _row(String label) =>
    find.descendant(of: find.byType(PointTable), matching: find.text(label));

Future<void> _finish(WidgetTester tester, Session session) async {
  await _tap(tester, find.byTooltip('Change connection'));
  await tester.pumpWidget(const SizedBox());
  session.dispose();
}
