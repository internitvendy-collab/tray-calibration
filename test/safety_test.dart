import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:vendroid_calibration/data/connection_settings.dart';
import 'package:vendroid_calibration/data/protocol.dart';
import 'package:vendroid_calibration/main.dart';
import 'package:vendroid_calibration/state/session.dart';
import 'package:vendroid_calibration/widgets/material.dart';

import 'support/fakes.dart';

const simulatorSettings = ConnectionSettings(kind: ConnectionKind.simulator);

void main() {
  testWidgets(
    'one jog per tap, hold waits for idle, STOP works while busy, and link loss disables actions',
    (tester) async {
      final link = ScriptedLink((link, request) {
        switch (request.command) {
          case MachineCommand.getConfig:
            link.reply(request, fixtureConfig);
          case MachineCommand.jog:
            link.emit(
              const MachineEvent(MachineEventType.busy, {'busy': true}),
            );
            link.reply(request);
          case MachineCommand.stop:
            link.emit(
              const MachineEvent(MachineEventType.busy, {'busy': false}),
            );
            link.reply(request);
          default:
            link.reply(request);
        }
      });
      final session = await _open(tester, link);
      final arrow = find.byTooltip('Move right');
      final gesture = await tester.startGesture(tester.getCenter(arrow));
      await tester.pump(const Duration(milliseconds: 900));
      final jogs = link.sent.where(
        (request) => request.command == MachineCommand.jog,
      );
      // Holding never queues another jog while the controller is still busy.
      expect(jogs, hasLength(1));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(jogs, hasLength(1));
      expect(session.busy, isTrue);

      Future<bool> enabled(String label) async {
        final target = find.ancestor(
          of: find.text(label),
          matching: find.byWidgetPredicate(
            (widget) => widget is ButtonStyleButton,
          ),
        );
        await _reveal(tester, target);
        return tester.widget<ButtonStyleButton>(target).onPressed != null;
      }

      Future<bool> iconEnabled(String tooltip) async {
        final target = find.byWidgetPredicate(
          (widget) => widget is IconButton && widget.tooltip == tooltip,
        );
        await _reveal(tester, target);
        return tester.widget<IconButton>(target).onPressed != null;
      }

      expect(await iconEnabled('Move right'), isFalse);
      expect(await iconEnabled('Tray settings'), isFalse);
      expect(await enabled('Save position'), isFalse);
      expect(await enabled('Go to saved'), isFalse);
      expect(await enabled('Test'), isFalse);
      expect(await enabled('STOP'), isTrue);
      expect(await iconEnabled('Stop machine'), isTrue);
      await tester.tap(find.byTooltip('Stop machine'));
      await tester.pumpAndSettle();
      expect(
        link.sent
            .lastWhere((request) => request.command == MachineCommand.stop)
            .command,
        MachineCommand.stop,
      );
      expect(await iconEnabled('Move right'), isTrue);

      unawaited(link.disconnect());
      await tester.pumpAndSettle();
      await _reveal(tester, find.text('Retry'));
      expect(find.text('Retry'), findsOneWidget);
      expect(await iconEnabled('Move right'), isFalse);
      expect(await enabled('STOP'), isFalse);
      expect(await enabled('Save position'), isFalse);
      await tester.pumpWidget(const SizedBox());
      session.dispose();
    },
  );

  testWidgets(
    'holding an arrow steps sequentially after idle and stops on release',
    (tester) async {
      final link = ScriptedLink((link, request) {
        if (request.command == MachineCommand.getConfig) {
          link.reply(request, fixtureConfig);
        } else {
          link.reply(request);
        }
      });
      final session = await _open(tester, link);
      final arrow = find.byTooltip('Move right');
      final jogs = link.sent.where(
        (request) => request.command == MachineCommand.jog,
      );

      // Quick tap sends exactly one jog.
      await tester.tap(arrow);
      await tester.pumpAndSettle();
      expect(jogs, hasLength(1));

      // Holding sends another step only after the previous step completes.
      final gesture = await tester.startGesture(tester.getCenter(arrow));
      await tester.pump(const Duration(milliseconds: 360));
      expect(jogs, hasLength(2));
      await tester.pump(const Duration(milliseconds: 80));
      expect(jogs, hasLength(3));

      // Releasing stops auto-repeat immediately.
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 200));
      expect(jogs, hasLength(3));

      await tester.tap(find.byTooltip('Change connection'));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      session.dispose();
    },
  );

  testWidgets(
    'the app sends STOP on focus loss and waits for confirmation on resume',
    (tester) async {
      final link = ScriptedLink((link, request) {
        if (request.command == MachineCommand.getConfig)
          link.reply(request, fixtureConfig);
      });
      final binding = tester.binding;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final session = await _open(tester, link);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      final stops = link.sent.where(
        (request) => request.command == MachineCommand.stop,
      );
      expect(stops, hasLength(1));
      expect(session.canOperate, isFalse);

      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(session.canOperate, isFalse);
      link.reply(stops.single);
      await tester.pump();
      expect(session.canOperate, isTrue);

      await tester.tap(find.byTooltip('Change connection'));
      link.reply(link.sent.last);
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      session.dispose();
    },
  );

  test(
    'a missing STOP reply disconnects instead of re-enabling movement',
    () async {
      final link = ScriptedLink((link, request) {
        if (request.command == MachineCommand.getConfig) {
          link.reply(request, fixtureConfig);
        } else if (request.command == MachineCommand.ping) {
          link.reply(request);
        }
      });
      final session = _session(link);
      await session.connect(simulatorSettings);
      final stopped = session.stop();
      expect(session.canOperate, isFalse);
      await stopped;
      expect(session.connected, isFalse);
      expect(session.error, contains('did not confirm STOP'));
      expect(session.canOperate, isFalse);
    },
  );

  test('saved status changes only with controller confirmation', () async {
    final link = ScriptedLink((link, request) {
      if (request.command == MachineCommand.getConfig) {
        link.reply(request, fixtureConfig);
      } else if (request.command == MachineCommand.stop) {
        link.reply(request);
      }
    });
    final session = _session(link);
    await session.connect(simulatorSettings);
    final failed = session.savePosition();
    expect(session.config?.points, isEmpty);
    link.emit(MachineReply.failure(link.sent.last.id, MachineError.hardware));
    expect(await failed, isFalse);
    expect(session.config?.points, isEmpty);
    final saved = session.savePosition();
    expect(session.config?.points, isEmpty);
    link.reply(link.sent.last, {
      ...fixtureConfig,
      'points': {
        'dispense': {'x': 7, 'y': 8},
      },
    });
    expect(await saved, isTrue);
    expect(session.config?.points, hasLength(1));
    expect(session.position, isNull);
  });
}

Session _session(ScriptedLink link) {
  final session = Session(
    store: MemoryConnectionStore(),
    createLink: (_) => link,
  );
  addTearDown(() async {
    await session.disconnect();
    session.dispose();
  });
  return session;
}

Future<void> _reveal(WidgetTester tester, Finder target) async {
  if (target.hitTestable().evaluate().isNotEmpty) return;
  final scrollable = find.byType(Scrollable).first;
  for (var i = 0; i < 16; i++) {
    if (target.hitTestable().evaluate().isNotEmpty) return;
    await tester.drag(scrollable, const Offset(0, -160));
    await tester.pumpAndSettle();
  }
  for (var i = 0; i < 20; i++) {
    if (target.hitTestable().evaluate().isNotEmpty) return;
    await tester.drag(scrollable, const Offset(0, 160));
    await tester.pumpAndSettle();
  }
  throw StateError('Could not reach $target');
}

Future<Session> _open(WidgetTester tester, ScriptedLink link) async {
  tester.view.physicalSize = const Size(420, 960);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final session = Session(
    store: MemoryConnectionStore(),
    createLink: (_) => link,
    settings: simulatorSettings,
  );
  await tester.pumpWidget(CalibrationApp(session: session));
  await tester.tap(find.widgetWithText(FilledButton, 'Connect'));
  await tester.pumpAndSettle();
  expect(session.canOperate, isTrue);
  return session;
}
