// DISABLED in this build: USB firmware flashing is Not Implemented and this
// screen is no longer reachable from the UI. The implementation is kept for a
// future USB build; the current app only connects over Bluetooth.
//
// Lets the user inspect, modify, and directly upload Nano dispenser firmware
// from calibrated machine records over USB OTG or via the optional PC bridge.

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../data/calibration_store.dart';
import '../data/connection_settings.dart';
import '../data/firmware_export.dart';
import '../data/models.dart';
import '../data/flasher/compile_bridge_client.dart';
import '../data/flasher/intel_hex.dart';
import '../data/flasher/nano_hex_patcher.dart';
import '../data/flasher/stk500v1_flasher.dart';
import '../state/session.dart';
import '../widgets/material.dart';
import '../widgets/notice.dart';
import '../widgets/surface_card.dart';

enum _BootloaderBaud {
  auto('Auto (115200 -> 57600)', [115200, 57600], 'arduino:avr:nano'),
  optiboot('New bootloader (115200)', [115200], 'arduino:avr:nano'),
  oldBoot('Old bootloader (57600)', [
    57600,
  ], 'arduino:avr:nano:cpu=atmega328old');

  const _BootloaderBaud(this.label, this.rates, this.fqbn);
  final String label;
  final List<int> rates;
  final String fqbn;
}

class FirmwareFlashScreen extends StatefulWidget {
  FirmwareFlashScreen({
    super.key,
    required this.session,
    required this.record,
    Stk500v1Flasher? flasher,
    CompileBridgeClient? bridgeClient,
  }) : flasher = flasher ?? Stk500v1Flasher(),
       bridgeClient = bridgeClient ?? CompileBridgeClient();

  final Session session;
  final MachineRecord record;
  final Stk500v1Flasher flasher;
  final CompileBridgeClient bridgeClient;

  @override
  State<FirmwareFlashScreen> createState() => _FirmwareFlashScreenState();
}

class _FirmwareFlashScreenState extends State<FirmwareFlashScreen> {
  final _codeController = TextEditingController();
  late final _bridgeUrl = TextEditingController(
    text: widget.session.settings.compileBridgeUrl,
  );
  final _logs = <String>[];

  String _templateSource = '';
  String _generatedSource = '';
  String? _usbDeviceId;
  _BootloaderBaud _bootloader = _BootloaderBaud.auto;
  var _verifyFlash = true;
  var _loadingTemplate = true;
  var _flashing = false;
  var _checkingBridge = false;
  double? _progress;
  String? _progressStage;
  String? _statusMessage;
  bool _statusError = false;
  BridgeHealth? _bridgeHealth;
  String? _pcPort;

  bool get _hasCustomEdits =>
      !_loadingTemplate && _codeController.text != _generatedSource;

  @override
  void initState() {
    super.initState();
    _usbDeviceId = widget.session.settings.usbDeviceId;
    widget.session.addListener(_onSessionChange);
    unawaited(_initAssetsAndUsb());
  }

  @override
  void dispose() {
    widget.session.removeListener(_onSessionChange);
    _codeController.dispose();
    _bridgeUrl.dispose();
    super.dispose();
  }

  void _onSessionChange() {
    if (mounted) setState(() {});
  }

  Future<void> _initAssetsAndUsb() async {
    try {
      final template = await rootBundle.loadString(
        'assets/firmware/nano_dispenser_driver_v5.ino',
      );
      final generated = generateNanoSketchSource(widget.record, template);
      final savedCustom = widget.record.customFirmware;
      if (!mounted) return;
      setState(() {
        _templateSource = template;
        _generatedSource = generated;
        _codeController.text = savedCustom ?? generated;
        _loadingTemplate = false;
      });
    } on Exception catch (error) {
      if (!mounted) return;
      setState(() {
        _loadingTemplate = false;
        _statusMessage = 'Could not load Nano firmware template: $error';
        _statusError = true;
      });
    }
    await widget.session.refreshUsbDevices();
    if (!mounted) return;
    final devices = widget.session.usbDevices;
    if (devices.isNotEmpty &&
        !devices.any((device) => device.id == _usbDeviceId)) {
      setState(() => _usbDeviceId = devices.first.id);
    }
  }

  void _appendLog(String line) {
    if (!mounted) return;
    setState(() {
      _logs.add(line);
      if (_logs.length > 120) _logs.removeAt(0);
    });
  }

  Future<void> _saveCustomCode({bool silent = false}) async {
    final text = _codeController.text;
    widget.record.customFirmware = text == _generatedSource ? null : text;
    await widget.session.saveMachineRecord(widget.record);
    if (!mounted || silent) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          widget.record.customFirmware == null
              ? 'Firmware matches calibrated points.'
              : 'Saved custom firmware code for ${widget.record.id}.',
        ),
      ),
    );
  }

  void _syncFromCalibration() {
    if (_templateSource.isEmpty) return;
    final fresh = generateNanoSketchSource(widget.record, _templateSource);
    setState(() {
      _generatedSource = fresh;
      _codeController.text = fresh;
    });
    unawaited(_saveCustomCode(silent: true));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Updated code with latest calibrated tray coordinates.'),
      ),
    );
  }

  Future<void> _releaseActiveUsbIfNeeded() async {
    final session = widget.session;
    if (session.connected && session.settings.kind == ConnectionKind.usb) {
      _appendLog('Disconnecting active calibration USB session first...');
      await session.disconnect();
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
  }

  Future<void> _flashPatchedBinary() async {
    final deviceId = _usbDeviceId;
    if (deviceId == null || deviceId.isEmpty) {
      setState(() {
        _statusMessage = 'Select a USB OTG Arduino Nano device first.';
        _statusError = true;
      });
      return;
    }

    setState(() {
      _flashing = true;
      _progress = 0.02;
      _progressStage = 'Preparing calibrated HEX';
      _statusMessage = null;
      _statusError = false;
      _logs.clear();
    });

    try {
      await _saveCustomCode(silent: true);
      await _releaseActiveUsbIfNeeded();

      final templateHex = await rootBundle.loadString(
        'assets/firmware/nano_dispenser_v5.hex',
      );
      final metaJson = await rootBundle.loadString(
        'assets/firmware/nano_dispenser_v5.meta.json',
      );
      final meta = NanoHexMeta.fromJsonString(metaJson);
      final image = patchNanoCalibrationHex(
        templateHex: templateHex,
        meta: meta,
        record: widget.record,
      );
      _appendLog(
        'Patched trayPositions & DOOR coordinates (${image.length} bytes).',
      );

      await widget.flasher.flash(
        deviceId: deviceId,
        image: image,
        baudRates: _bootloader.rates,
        verify: _verifyFlash,
        onProgress: (progress) {
          if (!mounted) return;
          setState(() {
            _progress = progress.fraction;
            _progressStage = progress.detail == null
                ? progress.stage
                : '${progress.stage} — ${progress.detail}';
          });
        },
        onLog: _appendLog,
      );
      if (!mounted) return;
      setState(() {
        _statusMessage =
            'Successfully flashed calibrated firmware onto Arduino Nano!';
        _statusError = false;
      });
    } on Exception catch (error) {
      _appendLog('ERROR: $error');
      if (!mounted) return;
      setState(() {
        _statusMessage = '$error';
        _statusError = true;
      });
    } finally {
      if (mounted) setState(() => _flashing = false);
    }
  }

  Future<void> _checkBridge() async {
    final url = _bridgeUrl.text.trim();
    if (url.isEmpty) return;
    setState(() => _checkingBridge = true);
    await widget.session.rememberCompileBridgeUrl(url);
    final health = await widget.bridgeClient.health(url);
    if (!mounted) return;
    setState(() {
      _checkingBridge = false;
      _bridgeHealth = health;
      if (health.ports.isNotEmpty && !health.ports.contains(_pcPort)) {
        _pcPort = health.ports.first;
      }
    });
  }

  Future<void> _compileAndFlashUsb() async {
    final deviceId = _usbDeviceId;
    if (deviceId == null || deviceId.isEmpty) {
      setState(() {
        _statusMessage = 'Select a USB OTG Arduino Nano device first.';
        _statusError = true;
      });
      return;
    }
    final url = _bridgeUrl.text.trim();
    if (url.isEmpty) return;

    setState(() {
      _flashing = true;
      _progress = 0.05;
      _progressStage = 'Compiling modified .ino via bridge';
      _statusMessage = null;
      _statusError = false;
      _logs.clear();
    });

    try {
      await _saveCustomCode(silent: true);
      await widget.session.rememberCompileBridgeUrl(url);
      _appendLog('Sending edited sketch to $url...');
      final compiled = await widget.bridgeClient.compile(
        baseUrl: url,
        sketchSource: _codeController.text,
        fqbn: _bootloader.fqbn,
      );
      if (compiled.log.isNotEmpty) {
        for (final line in compiled.log.split('\n')) {
          if (line.trim().isNotEmpty) _appendLog(line);
        }
      }
      if (!compiled.ok || compiled.hex == null) {
        throw const Stk500Exception(
          'Compile failed. Check the console log for syntax errors.',
        );
      }

      final image = IntelHexImage.parse(compiled.hex!);
      _appendLog('Compiled ${image.length} bytes. Starting USB OTG upload...');
      await _releaseActiveUsbIfNeeded();

      await widget.flasher.flash(
        deviceId: deviceId,
        image: image,
        baudRates: _bootloader.rates,
        verify: _verifyFlash,
        onProgress: (progress) {
          if (!mounted) return;
          setState(() {
            _progress = progress.fraction;
            _progressStage = progress.detail == null
                ? progress.stage
                : '${progress.stage} — ${progress.detail}';
          });
        },
        onLog: _appendLog,
      );
      if (!mounted) return;
      setState(() {
        _statusMessage = 'Custom code compiled and flashed via USB OTG!';
        _statusError = false;
      });
    } on Exception catch (error) {
      _appendLog('ERROR: $error');
      if (!mounted) return;
      setState(() {
        _statusMessage = '$error';
        _statusError = true;
      });
    } finally {
      if (mounted) setState(() => _flashing = false);
    }
  }

  Future<void> _compileAndFlashPc() async {
    final port = _pcPort;
    final url = _bridgeUrl.text.trim();
    if (port == null || port.isEmpty || url.isEmpty) return;

    setState(() {
      _flashing = true;
      _progress = 0.25;
      _progressStage = 'Compiling and flashing on PC ($port)';
      _statusMessage = null;
      _statusError = false;
      _logs.clear();
    });

    try {
      await _saveCustomCode(silent: true);
      await widget.session.rememberCompileBridgeUrl(url);
      final result = await widget.bridgeClient.flashViaPc(
        baseUrl: url,
        sketchSource: _codeController.text,
        port: port,
        fqbn: _bootloader.fqbn,
      );
      if (result.log.isNotEmpty) {
        for (final line in result.log.split('\n')) {
          if (line.trim().isNotEmpty) _appendLog(line);
        }
      }
      if (!mounted) return;
      setState(() {
        _progress = result.ok ? 1.0 : null;
        _progressStage = result.ok ? 'PC flash complete' : null;
        _statusMessage = result.ok
            ? 'Compiled and uploaded to $port via PC bridge!'
            : 'PC compile/upload failed. See log below.';
        _statusError = !result.ok;
      });
    } on Exception catch (error) {
      _appendLog('ERROR: $error');
      if (!mounted) return;
      setState(() {
        _statusMessage = '$error';
        _statusError = true;
      });
    } finally {
      if (mounted) setState(() => _flashing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final usbDevices = widget.session.usbDevices;
    final selectedUsb = usbDevices.any((item) => item.id == _usbDeviceId)
        ? _usbDeviceId
        : null;

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text('Firmware · ${widget.record.name}'),
          bottom: const TabBar(
            tabs: [
              Tab(icon: Icon(Icons.code_rounded), text: 'Code editor'),
              Tab(icon: Icon(Icons.flash_on_rounded), text: 'Upload to Nano'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            // Tab 1: Firmware code viewer + editor
            SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 680),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Chip(
                              avatar: Icon(
                                _hasCustomEdits
                                    ? Icons.edit_note_rounded
                                    : Icons.verified_outlined,
                                size: 18,
                                color: _hasCustomEdits
                                    ? colors.tertiary
                                    : colors.primary,
                              ),
                              label: Text(
                                _hasCustomEdits
                                    ? 'Custom code edits'
                                    : 'Synced with calibrated points',
                              ),
                            ),
                            OutlinedButton.icon(
                              onPressed: _loadingTemplate
                                  ? null
                                  : _syncFromCalibration,
                              icon: const Icon(Icons.sync_rounded, size: 18),
                              label: const Text('Sync points'),
                            ),
                            OutlinedButton.icon(
                              onPressed: _loadingTemplate
                                  ? null
                                  : _saveCustomCode,
                              icon: const Icon(Icons.save_outlined, size: 18),
                              label: const Text('Save code'),
                            ),
                            IconButton(
                              tooltip: 'Copy code',
                              onPressed: _loadingTemplate
                                  ? null
                                  : () {
                                      Clipboard.setData(
                                        ClipboardData(
                                          text: _codeController.text,
                                        ),
                                      );
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                            const SnackBar(
                                              content: Text(
                                                'Code copied to clipboard.',
                                              ),
                                            ),
                                          );
                                    },
                              icon: const Icon(Icons.copy_rounded),
                            ),
                            IconButton(
                              tooltip: 'Share .ino code',
                              onPressed: _loadingTemplate
                                  ? null
                                  : () => unawaited(
                                      SharePlus.instance.share(
                                        ShareParams(
                                          title:
                                              '${widget.record.id}_nano_v5.ino',
                                          text: _codeController.text,
                                        ),
                                      ),
                                    ),
                              icon: const Icon(Icons.ios_share_rounded),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        Expanded(
                          child: _loadingTemplate
                              ? const Center(child: CircularProgressIndicator())
                              : SurfaceCard(
                                  padding: const EdgeInsets.all(10),
                                  child: TextField(
                                    controller: _codeController,
                                    maxLines: null,
                                    expands: true,
                                    textAlignVertical: TextAlignVertical.top,
                                    onChanged: (_) => setState(() {}),
                                    style: const TextStyle(
                                      fontFamily: 'monospace',
                                      fontSize: 12.5,
                                      height: 1.4,
                                    ),
                                    decoration: const InputDecoration(
                                      border: InputBorder.none,
                                      enabledBorder: InputBorder.none,
                                      focusedBorder: InputBorder.none,
                                      filled: false,
                                      contentPadding: EdgeInsets.all(6),
                                    ),
                                  ),
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

            // Tab 2: Direct hardware upload / flasher
            SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 620),
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                    children: [
                      SurfaceCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const SectionEyebrow(
                              label: 'Direct USB OTG Upload (No PC needed)',
                            ),
                            const SizedBox(height: 10),
                            InputDecorator(
                              decoration: const InputDecoration(
                                labelText: 'Arduino Nano (USB OTG)',
                                prefixIcon: Icon(Icons.usb_rounded),
                                contentPadding: EdgeInsets.symmetric(
                                  horizontal: 14,
                                ),
                              ),
                              child: DropdownButtonHideUnderline(
                                child: DropdownButton<String>(
                                  value: selectedUsb,
                                  isExpanded: true,
                                  hint: const Text('Select a USB device'),
                                  onChanged: _flashing || usbDevices.isEmpty
                                      ? null
                                      : (value) => setState(
                                          () => _usbDeviceId = value,
                                        ),
                                  items: [
                                    for (final device in usbDevices)
                                      DropdownMenuItem(
                                        value: device.id,
                                        child: Text(
                                          device.label,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 4,
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                TextButton.icon(
                                  onPressed:
                                      _flashing || widget.session.scanningUsb
                                      ? null
                                      : widget.session.refreshUsbDevices,
                                  icon: const Icon(Icons.refresh, size: 18),
                                  label: Text(
                                    widget.session.scanningUsb
                                        ? 'Scanning USB...'
                                        : 'Refresh USB',
                                  ),
                                ),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Checkbox(
                                      value: _verifyFlash,
                                      onChanged: _flashing
                                          ? null
                                          : (val) => setState(
                                              () => _verifyFlash = val ?? true,
                                            ),
                                    ),
                                    const Text('Verify flash'),
                                  ],
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            InputDecorator(
                              decoration: const InputDecoration(
                                labelText: 'Bootloader baud rate',
                                prefixIcon: Icon(Icons.speed_rounded),
                                contentPadding: EdgeInsets.symmetric(
                                  horizontal: 14,
                                ),
                              ),
                              child: DropdownButtonHideUnderline(
                                child: DropdownButton<_BootloaderBaud>(
                                  value: _bootloader,
                                  isExpanded: true,
                                  onChanged: _flashing
                                      ? null
                                      : (value) {
                                          if (value != null) {
                                            setState(() => _bootloader = value);
                                          }
                                        },
                                  items: [
                                    for (final opt in _BootloaderBaud.values)
                                      DropdownMenuItem(
                                        value: opt,
                                        child: Text(opt.label),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                            if (widget.record.points[PointId.dispense] ==
                                null) ...[
                              const SizedBox(height: 10),
                              const Notice(
                                message:
                                    'No dispense (door) position is saved. '
                                    'The original stock door position will be '
                                    'kept; calibrate Dispense for best results.',
                              ),
                            ],
                            if (_hasCustomEdits) ...[
                              const SizedBox(height: 10),
                              const Notice(
                                message:
                                    'Note: Offline binary flash updates tray '
                                    'and door coordinates inside the stock '
                                    'Nano firmware. To include custom C++ '
                                    'code edits, use Compile & Flash below.',
                              ),
                            ],
                            const SizedBox(height: 12),
                            FilledButton.icon(
                              onPressed:
                                  _flashing ||
                                      _loadingTemplate ||
                                      selectedUsb == null
                                  ? null
                                  : _flashPatchedBinary,
                              icon: const Icon(Icons.flash_on_rounded),
                              label: const Text(
                                'Flash calibrated binary to Nano',
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      SurfaceCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const SectionEyebrow(
                              label: 'Custom C++ Compiler Bridge (Optional)',
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'Run tool/flash/start_compile_bridge.bat on a PC '
                              'with arduino-cli to compile any custom C++ '
                              'edits from the Code Editor before uploading.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                            const SizedBox(height: 10),
                            TextField(
                              controller: _bridgeUrl,
                              enabled: !_flashing,
                              decoration: const InputDecoration(
                                labelText: 'Compiler bridge URL',
                                prefixIcon: Icon(Icons.dns_outlined),
                                hintText: 'http://192.168.0.100:8765',
                              ),
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                OutlinedButton.icon(
                                  onPressed: _flashing || _checkingBridge
                                      ? null
                                      : _checkBridge,
                                  icon: const Icon(
                                    Icons.health_and_safety_outlined,
                                    size: 18,
                                  ),
                                  label: Text(
                                    _checkingBridge
                                        ? 'Checking...'
                                        : 'Check bridge',
                                  ),
                                ),
                                const SizedBox(width: 10),
                                if (_bridgeHealth case final health?)
                                  Expanded(
                                    child: Text(
                                      health.ok
                                          ? 'Ready (${health.ports.length} PC port)'
                                          : 'Offline / missing arduino:avr',
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: health.ok
                                                ? colors.primary
                                                : colors.error,
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            OutlinedButton.icon(
                              onPressed:
                                  _flashing ||
                                      _loadingTemplate ||
                                      selectedUsb == null
                                  ? null
                                  : _compileAndFlashUsb,
                              icon: const Icon(Icons.build_circle_outlined),
                              label: const Text(
                                'Compile edited code & flash (USB OTG)',
                              ),
                            ),
                            if (_bridgeHealth != null &&
                                _bridgeHealth!.ports.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              InputDecorator(
                                decoration: const InputDecoration(
                                  labelText: 'PC COM port',
                                  prefixIcon: Icon(Icons.cable_rounded),
                                  contentPadding: EdgeInsets.symmetric(
                                    horizontal: 14,
                                  ),
                                ),
                                child: DropdownButtonHideUnderline(
                                  child: DropdownButton<String>(
                                    value:
                                        _bridgeHealth!.ports.contains(_pcPort)
                                        ? _pcPort
                                        : null,
                                    isExpanded: true,
                                    onChanged: _flashing
                                        ? null
                                        : (val) =>
                                              setState(() => _pcPort = val),
                                    items: [
                                      for (final port in _bridgeHealth!.ports)
                                        DropdownMenuItem(
                                          value: port,
                                          child: Text(port),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(height: 8),
                              OutlinedButton.icon(
                                onPressed:
                                    _flashing ||
                                        _loadingTemplate ||
                                        _pcPort == null
                                    ? null
                                    : _compileAndFlashPc,
                                icon: const Icon(Icons.upload_rounded),
                                label: const Text(
                                  'Compile & flash via PC COM port',
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      if (_progress != null ||
                          _statusMessage != null ||
                          _logs.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        SurfaceCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const SectionEyebrow(label: 'Upload status'),
                              if (_progress != null) ...[
                                const SizedBox(height: 8),
                                if (_progressStage != null)
                                  Text(
                                    _progressStage!,
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                const SizedBox(height: 6),
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(999),
                                  child: LinearProgressIndicator(
                                    value: _progress,
                                    minHeight: 6,
                                  ),
                                ),
                              ],
                              if (_statusMessage case final msg?) ...[
                                const SizedBox(height: 10),
                                Notice(message: msg, isError: _statusError),
                              ],
                              if (_logs.isNotEmpty) ...[
                                const SizedBox(height: 10),
                                Container(
                                  constraints: const BoxConstraints(
                                    maxHeight: 200,
                                  ),
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: colors.surfaceContainerLow,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: colors.outlineVariant,
                                    ),
                                  ),
                                  child: SingleChildScrollView(
                                    child: SelectableText(
                                      _logs.join('\n'),
                                      style: const TextStyle(
                                        fontFamily: 'monospace',
                                        fontSize: 11.5,
                                        height: 1.35,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
