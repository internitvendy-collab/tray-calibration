// Wires the links into the app and provides the shared Material theme.

import 'package:path_provider/path_provider.dart';

import 'data/calibration_store.dart';
import 'data/connection_settings.dart';
import 'data/links/classic_spp_link.dart';
import 'data/links/simulator_link.dart';
import 'data/links/usb_link.dart';
import 'data/simulator.dart';
import 'data/storage.dart';
import 'screens/calibrate_screen.dart';
import 'screens/connect_screen.dart';
import 'state/session.dart';
import 'widgets/material.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const store = SecureConnectionStore();
  final simulator = Simulator();
  final calibrationStore = FileCalibrationStore(
    () async => getApplicationDocumentsDirectory(),
  );
  final session = Session(
    store: store,
    settings: await store.restore(),
    listUsbDevices: UsbLink.listDevices,
    classicScanner: ReactiveClassicScanner(),
    calibrationStore: calibrationStore,
    createLink: (settings) => switch (settings.kind) {
      ConnectionKind.simulator => SimulatorLink(simulator),
      ConnectionKind.usb => UsbLink(settings.usbDeviceId, settings.baud),
      ConnectionKind.classic => ClassicSppLink(
        settings.sppDeviceId ?? '',
        pin: settings.authPassword,
      ),
      null => throw ArgumentError('Choose a connection'),
    },
  );
  runApp(CalibrationApp(session: session));
}

class CalibrationApp extends StatefulWidget {
  const CalibrationApp({super.key, required this.session});

  final Session session;

  @override
  State<CalibrationApp> createState() => _CalibrationAppState();
}

class _CalibrationAppState extends State<CalibrationApp> {
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onStateChange: _setLifecycle);
    final state = WidgetsBinding.instance.lifecycleState;
    if (state != null && state != AppLifecycleState.detached)
      _setLifecycle(state);
  }

  void _setLifecycle(AppLifecycleState state) {
    widget.session.setForeground(state == AppLifecycleState.resumed);
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    const buttonSize = Size(56, 56);
    final buttonShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
    );
    final baseScheme = ColorScheme.fromSeed(
      seedColor: const Color(0xff00695b),
      error: const Color(0xffb42318),
    );
    final colors = baseScheme.copyWith(
      surface: const Color(0xfff3f5f4),
      surfaceContainerLowest: const Color(0xffffffff),
      surfaceContainerLow: const Color(0xffebeef0),
      surfaceContainer: const Color(0xffe4e9e7),
      outlineVariant: const Color(0xffd2dbd8),
    );
    return MaterialApp(
      title: 'Vendroid Calibration',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: colors,
        scaffoldBackgroundColor: colors.surface,
        appBarTheme: AppBarTheme(
          backgroundColor: colors.surfaceContainerLowest,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          shape: Border(bottom: BorderSide(color: colors.outlineVariant)),
        ),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            animationDuration: Duration.zero,
            minimumSize: buttonSize,
            shape: buttonShape,
            textStyle: const TextStyle(
              fontWeight: FontWeight.w600,
              letterSpacing: 0.2,
            ),
          ),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(
            animationDuration: Duration.zero,
            minimumSize: buttonSize,
            shape: buttonShape,
            side: BorderSide(color: colors.outlineVariant),
            backgroundColor: colors.surfaceContainerLowest,
            textStyle: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(
            animationDuration: Duration.zero,
            minimumSize: buttonSize,
            shape: buttonShape,
          ),
        ),
        iconButtonTheme: IconButtonThemeData(
          style: IconButton.styleFrom(
            animationDuration: Duration.zero,
            minimumSize: buttonSize,
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: colors.surfaceContainerLowest,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: colors.outlineVariant),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(color: colors.primary, width: 1.6),
          ),
        ),
        dividerTheme: DividerThemeData(
          color: colors.outlineVariant,
          thickness: 1,
          space: 1,
        ),
        dialogTheme: DialogThemeData(
          backgroundColor: colors.surfaceContainerLowest,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
        ),
        bottomSheetTheme: BottomSheetThemeData(
          backgroundColor: colors.surfaceContainerLowest,
          surfaceTintColor: Colors.transparent,
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          ),
        ),
      ),
      home: ListenableBuilder(
        listenable: session,
        builder: (context, _) => session.config == null
            ? ConnectScreen(session: session)
            : CalibrateScreen(session: session),
      ),
    );
  }
}
