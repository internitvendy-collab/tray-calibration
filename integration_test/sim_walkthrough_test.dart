// Walks the whole Simulator flow on a phone and shows every step on screen.

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:vendroid_calibration/data/connection_settings.dart';
import 'package:vendroid_calibration/data/links/simulator_link.dart';
import 'package:vendroid_calibration/data/models.dart';
import 'package:vendroid_calibration/data/simulator.dart';
import 'package:vendroid_calibration/data/storage.dart';
import 'package:vendroid_calibration/main.dart';
import 'package:vendroid_calibration/state/session.dart';
import 'package:vendroid_calibration/widgets/material.dart';
import 'package:vendroid_calibration/widgets/point_table.dart';

class _MemoryStore implements ConnectionStore {
  var settings = const ConnectionSettings();

  @override
  Future<ConnectionSettings> restore() async => settings;

  @override
  Future<void> remember(ConnectionSettings settings) async {
    this.settings = settings;
  }
}

enum _StepStatus { running, passed, failed }

class _WalkStep {
  const _WalkStep({
    required this.n,
    required this.total,
    required this.title,
    required this.detail,
    required this.history,
    required this.status,
  });

  final int n;
  final int total;
  final String title;
  final String detail;
  final List<String> history;
  final _StepStatus status;
}

class _StepBanner extends StatelessWidget {
  const _StepBanner({required this.steps, required this.total});

  final ValueListenable<_WalkStep?> steps;
  final int total;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<_WalkStep?>(
    valueListenable: steps,
    builder: (context, step, _) {
      if (step == null) return const SizedBox.shrink();
      final color = switch (step.status) {
        _StepStatus.running => const Color(0xfff2c14e),
        _StepStatus.passed => const Color(0xff7ee2b8),
        _StepStatus.failed => const Color(0xffff8a80),
      };
      final status = switch (step.status) {
        _StepStatus.running => 'RUNNING',
        _StepStatus.passed => 'PASS',
        _StepStatus.failed => 'FAILED',
      };
      final finished = step.history.reversed.skip(1).take(2).toList();
      return Container(
        decoration: BoxDecoration(
          color: const Color(0xf0000000),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: color, width: 1.2),
        ),
        padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  'STEP ${step.n}/${step.total}',
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.2,
                  ),
                ),
                const Spacer(),
                Text(
                  status,
                  style: TextStyle(
                    color: color,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.1,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 3),
            Text(
              step.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              step.detail,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: color, fontSize: 12, height: 1.2),
            ),
            for (final line in finished)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(
                  '\u2713 $line',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white54,
                    fontSize: 10.5,
                    height: 1.1,
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );
}

Widget _host(Widget app, ValueListenable<_WalkStep?> steps, int total) => Stack(
  fit: StackFit.expand,
  textDirection: TextDirection.ltr,
  children: [
    app,
    Positioned(
      top: 0,
      left: 0,
      right: 0,
      child: IgnorePointer(
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 40, 8, 0),
            child: _StepBanner(steps: steps, total: total),
          ),
        ),
      ),
    ),
  ],
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Simulator walkthrough on the phone', (tester) async {
    const total = 35;
    const trayCount = 8;
    final steps = ValueNotifier<_WalkStep?>(null);
    final history = <String>[];
    var number = 0;
    var currentTitle = 'Starting';

    final simulator = Simulator(
      trayCount: trayCount,
      moveDelay: const Duration(milliseconds: 200),
      testDelay: const Duration(milliseconds: 800),
    );
    final session = Session(
      store: _MemoryStore(),
      createLink: (_) => SimulatorLink(simulator),
    );

    Future<void> pause([int milliseconds = 800]) async {
      await tester.pump();
      await Future<void>.delayed(Duration(milliseconds: milliseconds));
      await tester.pump();
    }

    Future<void> until(
      bool Function() condition,
      String label, {
      Duration timeout = const Duration(seconds: 12),
    }) async {
      final deadline = DateTime.now().add(timeout);
      while (!condition()) {
        if (DateTime.now().isAfter(deadline)) {
          throw StateError('Timed out waiting for $label');
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await tester.pump();
      }
      await tester.pump();
    }

    Future<void> begin(String title) async {
      number++;
      currentTitle = title;
      history.add(title);
      steps.value = _WalkStep(
        n: number,
        total: total,
        title: title,
        detail: 'Running...',
        history: List.unmodifiable(history),
        status: _StepStatus.running,
      );
      debugPrint('[WALK $number/$total] >>> $title');
      await tester.pump();
    }

    Future<void> done(String detail) async {
      steps.value = _WalkStep(
        n: number,
        total: total,
        title: currentTitle,
        detail: detail,
        history: List.unmodifiable(history),
        status: _StepStatus.passed,
      );
      debugPrint('[WALK $number/$total] PASS | $detail');
      await pause();
    }

    Future<void> reveal(Finder target) async {
      final scrollable = find.byType(Scrollable).first;
      for (var i = 0; i < 14; i++) {
        if (target.hitTestable().evaluate().isNotEmpty) return;
        await tester.drag(scrollable, const Offset(0, -180));
        await tester.pumpAndSettle();
      }
      for (var i = 0; i < 22; i++) {
        if (target.hitTestable().evaluate().isNotEmpty) return;
        await tester.drag(scrollable, const Offset(0, 180));
        await tester.pumpAndSettle();
      }
      throw StateError('Could not reach the target: $target');
    }

    Future<void> tap(Finder target) async {
      await reveal(target);
      await tester.tap(target);
      await tester.pumpAndSettle();
    }

    Finder row(String label) => find.descendant(
      of: find.byType(PointTable),
      matching: find.text(label),
    );

    Finder button(String label) => find.widgetWithText(FilledButton, label);

    try {
      await tester.pumpWidget(
        _host(CalibrationApp(session: session), steps, total),
      );
      await tester.pumpAndSettle();

      await begin('Open app on the Connect screen');
      expect(find.bySemanticsLabel('Vendy logo'), findsOneWidget);
      expect(find.text('Vendroid Calibration'), findsOneWidget);
      expect(find.text('Connect'), findsOneWidget);
      expect(find.text('Simulator'), findsOneWidget);
      expect(tester.widget<FilledButton>(button('Connect')).onPressed, isNull);
      await done(
        'Connect screen shown; Connect stays disabled until a link is picked.',
      );

      await begin('Pick the Simulator link');
      await tap(find.text('Simulator'));
      expect(
        tester.widget<FilledButton>(button('Connect')).onPressed,
        isNotNull,
      );
      await done('Simulator selected; Connect is now enabled.');

      await begin('Connect to the Simulator');
      await tap(button('Connect'));
      await until(() => session.connected, 'connected');
      expect(find.text('Calibrate'), findsOneWidget);
      expect(find.text('Connected'), findsOneWidget);
      expect(find.text('0 / 11 saved'), findsOneWidget);
      await done('Connected. Position X 0 / Y 0, 0 of 11 points saved.');

      await begin('Read the machine configuration');
      final config = session.config!;
      expect(config.unit, 'mm');
      expect(config.axes, [MachineAxis.x, MachineAxis.y]);
      expect(config.trayCount, trayCount);
      expect(config.pointIds.length, 11);
      expect(config.steps, [1, 5, 20]);
      expect(config.limits[MachineAxis.x], 600);
      expect(config.limits[MachineAxis.y], 900);
      await done(
        'unit mm, axes X+Y, limit X 600 / Y 900, steps 1/5/20, 8 trays.',
      );

      await begin('Choose the Medium step');
      await tap(find.text('Medium\n5 mm'));
      expect(session.stepIndex, 1);
      await done('Step size 5 mm selected for the arrows.');

      await begin('Jog X one step to the right');
      await tap(find.byTooltip('Move right'));
      await until(() => session.position?.x == 5, 'X to reach 5');
      await done('X moved 0 to 5 mm (one 5 mm step).');

      await begin('Jog Y one step up');
      await tap(find.byTooltip('Move up'));
      await until(() => session.position?.y == 5, 'Y to reach 5');
      await done('Y moved 0 to 5 mm (one 5 mm step).');

      await begin('Save the Dispense position');
      await tap(button('Save position'));
      await until(
        () => session.config!.points.containsKey(PointId.dispense),
        'Dispense to be saved',
      );
      expect(session.config!.points[PointId.dispense]?.toJson(), {
        'x': 5,
        'y': 5,
      });
      expect(session.selectedPoint, PointId.pickupFloor);
      await done('Dispense saved at X 5 / Y 5; next point is Pickup floor.');

      await begin('Save the Pickup floor');
      await tap(button('Save position'));
      await until(
        () => session.config!.points.containsKey(PointId.pickupFloor),
        'Pickup floor to be saved',
      );
      expect(session.config!.points[PointId.pickupFloor]?.y, 5);
      expect(session.selectedPoint, PointId.pickupCeiling);
      await done('Pickup floor saved at Y 5; next point is Pickup ceiling.');

      await begin('Try the ceiling at floor level');
      await tap(button('Save position'));
      await pause(400);
      const guard = 'Pickup floor must be lower than pickup ceiling.';
      expect(session.error, guard);
      expect(
        session.config!.points.containsKey(PointId.pickupCeiling),
        isFalse,
      );
      await reveal(find.text(guard));
      expect(find.text(guard), findsOneWidget);
      await done(
        'The app blocked the save and showed the pickup order warning.',
      );

      await begin('Raise the head to Y 10');
      await tap(find.byTooltip('Move up'));
      await until(() => session.position?.y == 10, 'Y to reach 10');
      await done('Y moved 5 to 10 mm.');

      await begin('Raise the head to Y 15');
      await tap(find.byTooltip('Move up'));
      await until(() => session.position?.y == 15, 'Y to reach 15');
      await done('Y moved 10 to 15 mm, above the floor.');

      await begin('Save the Pickup ceiling');
      await tap(button('Save position'));
      await until(
        () => session.config!.points.containsKey(PointId.pickupCeiling),
        'Pickup ceiling to be saved',
      );
      expect(session.config!.points[PointId.pickupCeiling]?.y, 15);
      expect(session.selectedPoint, PointId.tray(1));
      await done('Pickup ceiling saved at Y 15; next point is Tray 1.');

      await begin('Save Tray 1');
      await tap(button('Save position'));
      await until(
        () => session.config!.points.containsKey(PointId.tray(1)),
        'Tray 1 to be saved',
      );
      expect(session.config!.points[PointId.tray(1)]?.toJson(), {
        'x': 5,
        'y': 15,
      });
      expect(session.selectedPoint, PointId.tray(2));
      await done('Tray 1 saved at X 5 / Y 15 (pickup point).');

      for (var tray = 2; tray <= trayCount; tray++) {
        final targetX = tray * 5;
        await begin('Calibrate Tray $tray at X $targetX');
        await tap(find.byTooltip('Move right'));
        await until(
          () => session.position?.x == targetX,
          'X to reach $targetX',
        );
        await tap(button('Save position'));
        await until(
          () => session.config!.points.containsKey(PointId.tray(tray)),
          'Tray $tray to be saved',
        );
        expect(session.config!.points[PointId.tray(tray)]?.toJson(), {
          'x': targetX,
          'y': 15,
        });
        if (tray < trayCount) {
          expect(session.selectedPoint, PointId.tray(tray + 1));
        }
        await done('Tray $tray saved at X $targetX / Y 15.');
      }

      await begin('Add Tray 9');
      await tap(find.text('Add tray'));
      await until(() => session.config?.trayCount == 9, 'Tray 9 to be added');
      expect(session.selectedPoint, PointId.tray(9));
      expect(session.config!.pointIds.length, 12);
      await done('The machine confirmed 9 trays; Tray 9 is selected.');

      await begin('Save Tray 9');
      await tap(find.byTooltip('Move right'));
      await until(() => session.position?.x == 45, 'X to reach 45');
      await tap(button('Save position'));
      await until(
        () => session.config!.points.containsKey(PointId.tray(9)),
        'Tray 9 to be saved',
      );
      expect(session.config!.points[PointId.tray(9)]?.toJson(), {
        'x': 45,
        'y': 15,
      });
      await done('Tray 9 saved at X 45 / Y 15.');

      await begin('Add Tray 10');
      await tap(find.text('Add tray'));
      await until(() => session.config?.trayCount == 10, 'Tray 10 to be added');
      expect(session.selectedPoint, PointId.tray(10));
      expect(session.config!.pointIds.length, 13);
      expect(session.config!.points.length, 12);
      await done('The machine confirmed 10 trays; Tray 10 is selected.');

      await begin('Save Tray 10');
      await tap(find.byTooltip('Move right'));
      await until(() => session.position?.x == 50, 'X to reach 50');
      await tap(button('Save position'));
      await until(
        () => session.config!.points.containsKey(PointId.tray(10)),
        'Tray 10 to be saved',
      );
      expect(session.config!.points.length, 13);
      await done(
        'Dispense, floor, ceiling, and all 10 trays saved; 13 of 13 saved.',
      );

      await begin('Test Tray 1 alone');
      await tap(row('Tray 1'));
      expect(session.selectedPoint, PointId.tray(1));
      await tap(find.text('Test'));
      await tap(find.text('This tray'));
      await until(
        () =>
            session.testNotice?.message == 'Test complete: 1 passed, 0 failed.',
        'Tray 1 result',
      );
      expect(session.trayResult(PointId.tray(1))?.passed, isTrue);
      expect(session.position?.x, 5);
      await done('Tray 1 passed at X 5 / Y 15.');

      await begin('Test Tray 3 alone');
      await tap(row('Tray 3'));
      await tap(find.text('Test'));
      await tap(find.text('This tray'));
      await until(
        () =>
            session.testNotice?.message == 'Test complete: 0 passed, 1 failed.',
        'Tray 3 result',
      );
      expect(
        session.trayResult(PointId.tray(3))?.failure,
        'The machine reported a problem. Check the machine.',
      );
      await done('Tray 3 failed as designed; its own position was not used.');

      await begin('Test Tray 10 alone');
      await tap(row('Tray 10'));
      await tap(find.text('Test'));
      await tap(find.text('This tray'));
      await until(
        () =>
            session.testNotice?.message == 'Test complete: 1 passed, 0 failed.',
        'Tray 10 result',
      );
      expect(session.trayResult(PointId.tray(10))?.passed, isTrue);
      expect(session.position?.x, 50);
      await done('Tray 10 passed at X 50 / Y 15.');

      await begin('Run all trays together');
      await tap(find.text('Test'));
      await tap(find.text('All trays'));
      await tap(find.text('Test all trays'));
      await until(
        () =>
            session.testNotice?.message == 'Test complete: 9 passed, 1 failed.',
        'all-tray result',
        timeout: const Duration(seconds: 30),
      );
      expect(session.trayResult(PointId.tray(1))?.passed, isTrue);
      expect(session.trayResult(PointId.tray(3))?.passed, isFalse);
      expect(session.trayResult(PointId.tray(10))?.passed, isTrue);
      await done('All-tray run checked all 10 trays: 9 passed, 1 failed.');

      await begin('Press STOP during a test');
      await tap(find.text('Test'));
      await tap(find.text('All trays'));
      await tap(find.text('Test all trays'));
      await until(() => session.busy, 'the all-tray test to start');
      expect(
        tester.widget<FilledButton>(button('Save position')).onPressed,
        isNull,
      );
      await tester.tap(find.byTooltip('Stop machine'));
      await tester.pump();
      await until(
        () => session.testNotice?.message == 'Test stopped.',
        'the STOP confirmation',
      );
      expect(session.busy, isFalse);
      await pause(1200);
      expect(session.testNotice?.message, 'Test stopped.');
      await done(
        'STOP was confirmed; the run stopped and no later results arrived.',
      );

      await begin('Go back to saved Tray 5');
      await tap(row('Tray 5'));
      expect(session.selectedPoint, PointId.tray(5));
      await tap(find.text('Go to saved'));
      await until(
        () => session.position?.x == 25 && session.position?.y == 15,
        'the machine to return to Tray 5',
      );
      await done('Machine returned to Tray 5 at X 25 / Y 15.');

      await begin('Change pickup padding');
      await tap(find.byTooltip('Tray settings'));
      final fields = find.byType(TextFormField);
      expect(fields, findsNWidgets(2));
      await tester.enterText(fields.last, '7');
      await tester.pump();
      await tap(find.text('Save settings'));
      await until(() => session.config?.padding == 7, 'padding to reach 7');
      expect(session.config?.trayCount, 10);
      expect(find.text('Save settings'), findsNothing);
      await done('Padding is now 7 mm and the machine confirmed the setting.');

      await begin('Send STOP when the app is backgrounded');
      await tap(find.text('Test'));
      await tap(find.text('All trays'));
      await tap(find.text('Test all trays'));
      await until(() => session.busy, 'the all-tray test to start');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      await until(
        () => session.testNotice?.message == 'Test stopped.',
        'the background STOP',
      );
      expect(session.canOperate, isFalse);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await until(() => session.canOperate, 'controls to return after resume');
      await done(
        'Losing focus sent STOP; controls were restored after resume.',
      );

      await begin('Change connection and reconnect');
      await tap(find.byTooltip('Change connection'));
      await until(() => session.config == null, 'the Connect screen');
      expect(find.text('Simulator'), findsOneWidget);
      await tap(button('Connect'));
      await until(() => session.connected, 'reconnecting');
      expect(session.config!.trayCount, 10);
      expect(session.config!.points, hasLength(13));
      expect(find.text('13 / 13 saved'), findsOneWidget);
      await done(
        'Reconnected; dispense, floor, ceiling, and all 10 trays are saved.',
      );

      await begin('Walkthrough finished');
      await done('All $total steps ran and passed on the Redmi Note 8 Pro.');
    } catch (error, stack) {
      steps.value = _WalkStep(
        n: number,
        total: total,
        title: currentTitle,
        detail: 'FAILED: $error',
        history: List.unmodifiable(history),
        status: _StepStatus.failed,
      );
      debugPrint('[WALK] FAILED at step $number ($currentTitle): $error');
      await pause(4000);
      await tester.pumpWidget(const SizedBox());
      session.dispose();
      Error.throwWithStackTrace(error, stack);
    }

    await tester.pumpWidget(const SizedBox());
    session.dispose();
  });
}
