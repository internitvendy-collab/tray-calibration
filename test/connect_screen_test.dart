import 'package:flutter_test/flutter_test.dart';
import 'package:vendroid_calibration/data/connection_settings.dart';
import 'package:vendroid_calibration/data/links/simulator_link.dart';
import 'package:vendroid_calibration/data/models.dart';
import 'package:vendroid_calibration/data/simulator.dart';
import 'package:vendroid_calibration/main.dart';
import 'package:vendroid_calibration/state/session.dart';
import 'package:vendroid_calibration/widgets/material.dart';

import 'support/fakes.dart';

void main() {
  testWidgets(
    'a first launch makes the user choose, and the connection can change later',
    (tester) async {
      final session = Session(
        store: MemoryConnectionStore(),
        createLink: (_) => SimulatorLink(Simulator()),
      );
      await tester.pumpWidget(CalibrationApp(session: session));

      final connect = find.widgetWithText(FilledButton, 'Connect');
      expect(tester.widget<FilledButton>(connect).onPressed, isNull);
      await tester.tap(find.text('Simulator'));
      await tester.pump();
      await tester.tap(connect);
      await tester.pumpAndSettle();
      expect(find.text('Calibrate'), findsOneWidget);
      expect(find.text('Connected'), findsOneWidget);

      await tester.tap(find.byTooltip('Change connection'));
      await tester.pumpAndSettle();
      expect(connect, findsOneWidget);
      expect(find.text('Bluetooth'), findsOneWidget);
      expect(find.text('USB'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      session.dispose();
    },
  );

  testWidgets('Nasta machine connects over Bluetooth Classic SPP, not BLE', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final scanner = FakeClassicScanner();
    addTearDown(scanner.close);
    ConnectionSettings? chosen;
    final session = Session(
      store: MemoryConnectionStore(),
      classicScanner: scanner,
      calibrationStore: MemoryCalibrationStore(),
      createLink: (settings) {
        chosen = settings;
        return ScriptedLink();
      },
    );
    await tester.pumpWidget(CalibrationApp(session: session));
    await tester.tap(find.text('Bluetooth'));
    // Bluetooth is always the Nasta SPP profile in this build. Do not settle
    // while the indeterminate scan progress is on screen: the fake clock would
    // advance past the scan timeout.
    await tester.pump();
    expect(scanner.scans, 1);
    scanner.emit((id: 'AA:BB:CC', name: 'VendroidMachine', rssi: null));
    await tester.pump();
    expect(session.sppDevices, hasLength(1));
    session.stopClassicScan();
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('VendroidMachine').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Machine ID'),
      'NV-001',
    );
    await tester.pump();
    expect(find.text('NV-001'), findsOneWidget);
    final dropdown = tester.widget<DropdownButton<String>>(
      find.byType(DropdownButton<String>),
    );
    expect(dropdown.value, 'AA:BB:CC');
    final connect = find.widgetWithText(FilledButton, 'Connect');
    await _reveal(tester, connect);
    expect(tester.widget<FilledButton>(connect).onPressed, isNotNull);
    await tester.tap(connect);
    await tester.pumpAndSettle();

    expect(chosen?.kind, ConnectionKind.classic);
    expect(chosen?.profile.name, 'nastaEsp32');
    expect(chosen?.sppDeviceId, 'AA:BB:CC');
    expect(session.connected, isTrue);
    expect(
      await session.setPointManually(
        PointId.tray(1),
        const Position(x: 199, y: 56),
      ),
      isTrue,
    );
    expect(session.config?.points[PointId.tray(1)]?.x, 199);
    await tester.pumpWidget(const SizedBox());
    session.dispose();
  });

  testWidgets('USB uses the measurement jig protocol automatically', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final session = Session(
      store: MemoryConnectionStore(),
      calibrationStore: MemoryCalibrationStore(),
      listUsbDevices: () async => const [
        (id: '/dev/bus/usb/001/002', label: 'USB Serial (002)'),
      ],
      createLink: (_) => SimulatorLink(Simulator()),
    );
    await tester.pumpWidget(CalibrationApp(session: session));
    await tester.tap(find.text('USB'));
    await tester.pump();
    await tester.pumpAndSettle();

    expect(
      find.text('Measurement jig or USB serial controller'),
      findsOneWidget,
    );
    expect(find.text('CONTROLLER TYPE'), findsNothing);
    expect(
      find.text('USB uses the measurement-jig protocol at 9600 baud.'),
      findsOneWidget,
    );
    expect(session.usbDevices, hasLength(1));
    final baud = tester.widget<TextFormField>(find.byType(TextFormField).first);
    expect(baud.controller?.text, '9600');

    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('USB Serial (002)').last);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<DropdownButton<String>>(find.byType(DropdownButton<String>))
          .value,
      '/dev/bus/usb/001/002',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Machine ID'),
      'JIG-001',
    );
    await tester.pump();

    final connect = find.widgetWithText(FilledButton, 'Connect');
    await _reveal(tester, connect);
    expect(tester.widget<FilledButton>(connect).onPressed, isNotNull);
    await tester.pumpWidget(const SizedBox());
    session.dispose();
  });

  testWidgets('restoring USB with stale 115200 baud syncs to 9600', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final session = Session(
      store: MemoryConnectionStore(),
      calibrationStore: MemoryCalibrationStore(),
      settings: const ConnectionSettings(kind: ConnectionKind.usb, baud: 115200),
      listUsbDevices: () async => const [],
      createLink: (_) => SimulatorLink(Simulator()),
    );
    await tester.pumpWidget(CalibrationApp(session: session));
    await tester.pumpAndSettle();

    final baud = tester.widget<TextFormField>(find.byType(TextFormField).first);
    expect(baud.controller?.text, '9600');
    await tester.pumpWidget(const SizedBox());
    session.dispose();
  });

  testWidgets('Bluetooth uses the jig protocol for non-Nasta SPP devices', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 1300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final scanner = FakeClassicScanner();
    addTearDown(scanner.close);
    final session = Session(
      store: MemoryConnectionStore(),
      classicScanner: scanner,
      calibrationStore: MemoryCalibrationStore(),
      createLink: (_) => ScriptedLink(),
    );
    await tester.pumpWidget(CalibrationApp(session: session));
    await tester.tap(find.text('Bluetooth'));
    await tester.pump();
    expect(scanner.scans, 1);
    scanner.emit((id: 'AA:BB:CC', name: 'TrayMeasurer', rssi: null));
    await tester.pump();
    session.stopClassicScan();
    await tester.pumpAndSettle();

    await _reveal(tester, find.byType(DropdownButton<String>));
    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('TrayMeasurer').last);
    await tester.pumpAndSettle();

    expect(find.text('CONTROLLER TYPE'), findsNothing);
    expect(find.text('Auth password'), findsNothing);

    await tester.enterText(
      find.widgetWithText(TextFormField, 'Machine ID'),
      'JIG-001',
    );
    await tester.pump();
    final connect = find.widgetWithText(FilledButton, 'Connect');
    await _reveal(tester, connect);
    expect(tester.widget<FilledButton>(connect).onPressed, isNotNull);
    await tester.pumpWidget(const SizedBox());
    session.dispose();
  });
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
