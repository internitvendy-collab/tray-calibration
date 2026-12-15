// Lets the user choose a connection, device profile, and machine identity.

import 'dart:async';

import 'package:flutter/services.dart';

import '../data/connection_settings.dart';
import '../data/profiles/machine_profile.dart';
import '../state/session.dart';
import '../widgets/material.dart';
import '../widgets/notice.dart';
import '../widgets/surface_card.dart';
import '../widgets/usb_fields.dart';
import 'data_screen.dart';

class ConnectScreen extends StatefulWidget {
  const ConnectScreen({super.key, required this.session});

  final Session session;

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  static const _usbProfiles = [
    MachineProfile.jigAuto,
    MachineProfile.jigMeasurement,
    MachineProfile.jigStepTest,
    MachineProfile.jigServo,
    MachineProfile.vendroidJson,
  ];

  final _form = GlobalKey<FormState>();
  late ConnectionKind? _choice;
  late MachineProfile _profile = widget.session.settings.profile;
  late final _baud = TextEditingController(
    text: '${widget.session.settings.baud}',
  );
  late String? _usbDeviceId = widget.session.settings.usbDeviceId;
  late String? _sppDeviceId = widget.session.settings.sppDeviceId;
  late String _sppDeviceName = widget.session.settings.sppDeviceName;
  late String _machineId = widget.session.settings.machineId;
  late String _machineName = widget.session.settings.machineName;
  late String _auth = widget.session.settings.authPassword;

  ConnectionSettings get _settings => ConnectionSettings(
    kind: _choice,
    profile: _profile,
    usbDeviceId: _usbDeviceId,
    sppDeviceId: _sppDeviceId,
    sppDeviceName: _sppDeviceName,
    baud:
        int.tryParse(_baud.text.trim(), radix: 10) ??
        widget.session.settings.baud,
    machineId: _machineId.trim(),
    machineName: _machineName.trim(),
    authPassword: _auth.trim(),
  );

  @override
  void initState() {
    super.initState();
    _choice = widget.session.settings.kind;
    // Bluetooth is always the Nasta machine over Classic SPP.
    if (_choice == ConnectionKind.classic) {
      _profile = MachineProfile.nastaEsp32;
    } else if (_choice == ConnectionKind.usb && !_isUsbProfile) {
      _profile = MachineProfile.jigAuto;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      switch (_choice) {
        case ConnectionKind.usb:
          unawaited(widget.session.refreshUsbDevices());
          widget.session.refreshMachineRecords();
        case ConnectionKind.classic:
          widget.session.startClassicScan();
        case ConnectionKind.simulator || null:
          break;
      }
    });
  }

  Future<void> _connect() async {
    if (!_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    unawaited(HapticFeedback.lightImpact());
    await widget.session.connect(_settings);
  }

  void _choose(ConnectionKind? choice) {
    if (choice == null) return;
    HapticFeedback.selectionClick();
    setState(() {
      _choice = choice;
      if (choice == ConnectionKind.classic) {
        _profile = MachineProfile.nastaEsp32;
      } else if (choice == ConnectionKind.simulator) {
        _profile = MachineProfile.vendroidJson;
      } else if (choice == ConnectionKind.usb &&
          (_profile == MachineProfile.nastaEsp32 ||
              _profile == MachineProfile.vendroidJson)) {
        _profile = MachineProfile.jigAuto;
      }
    });
    widget.session.clearConnectionError();
    widget.session.stopClassicScan();
    if (choice == ConnectionKind.classic) {
      widget.session.startClassicScan();
    } else if (choice == ConnectionKind.usb) {
      unawaited(widget.session.refreshUsbDevices());
      widget.session.refreshMachineRecords();
    }
    _syncBaud();
  }

  bool get _isUsbProfile => _usbProfiles.contains(_profile);

  void _selectProfile(MachineProfile profile) {
    setState(() => _profile = profile);
    _syncBaud();
  }

  // Jig firmware runs at 9600 baud; the JSON controllers default to 115200.
  void _syncBaud() {
    final defaultBaud = _profile.defaultBaud;
    final current = int.tryParse(_baud.text.trim(), radix: 10);
    if (current == null || current == defaultBaud) return;
    if (current == 115200 || current == 9600) {
      _baud.text = '$defaultBaud';
    }
  }

  void _selectSppDevice(SppDeviceOption device) {
    widget.session.stopClassicScan();
    setState(() {
      _sppDeviceId = device.id;
      _sppDeviceName = device.name;
    });
  }

  @override
  void dispose() {
    widget.session.stopClassicScan();
    _baud.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final connecting = session.status == ConnectionStatus.connecting;
    final editable = !connecting;
    final usbAvailable = session.usbDevices.any(
      (device) => device.id == _usbDeviceId,
    );
    final sppSelected = _sppDeviceId != null && _sppDeviceId!.isNotEmpty;
    final machineOk = _machineId.trim().isNotEmpty || !_needsMachineId;
    final canConnect =
        editable &&
        machineOk &&
        switch (_choice) {
          ConnectionKind.simulator => true,
          ConnectionKind.usb => usbAvailable && !session.scanningUsb,
          ConnectionKind.classic => sppSelected,
          null => false,
        };
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Form(
              key: _form,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 28, 20, 24),
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Vendroid Calibration',
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.3,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Image.asset(
                        'assets/images/vendy_logo.png',
                        width: 52,
                        height: 52,
                        fit: BoxFit.contain,
                        semanticLabel: 'Vendy logo',
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  SectionEyebrow(
                    label: 'Connection link',
                    trailing: TextButton.icon(
                      style: TextButton.styleFrom(
                        minimumSize: const Size(48, 36),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                      ),
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => DataScreen(session: session),
                        ),
                      ),
                      icon: const Icon(Icons.storage_outlined, size: 17),
                      label: const Text('Data & points'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  _LinkOptionCard(
                    selected: _choice == ConnectionKind.classic,
                    enabled: editable,
                    icon: Icons.bluetooth_rounded,
                    title: 'Bluetooth',
                    subtitle: 'Nasta machine over Bluetooth Classic (SPP)',
                    tag: 'BT',
                    onTap: () => _choose(ConnectionKind.classic),
                  ),
                  const SizedBox(height: 10),
                  _LinkOptionCard(
                    selected: _choice == ConnectionKind.usb,
                    enabled: editable,
                    icon: Icons.usb_rounded,
                    title: 'USB',
                    subtitle: 'Measurement jig or USB serial controller',
                    tag: 'OTG',
                    onTap: () => _choose(ConnectionKind.usb),
                  ),
                  const SizedBox(height: 10),
                  _LinkOptionCard(
                    selected: _choice == ConnectionKind.simulator,
                    enabled: editable,
                    icon: Icons.developer_board_rounded,
                    title: 'Simulator',
                    subtitle: 'Practice without a machine',
                    tag: 'SIM',
                    onTap: () => _choose(ConnectionKind.simulator),
                  ),
                  if (_choice == ConnectionKind.classic) ...[
                    const SizedBox(height: 16),
                    _SppFields(
                      session: session,
                      selectedId: _sppDeviceId,
                      selectedName: _sppDeviceName,
                      enabled: editable,
                      onSelect: _selectSppDevice,
                    ),
                  ] else if (_choice == ConnectionKind.usb) ...[
                    const SizedBox(height: 16),
                    const SectionEyebrow(label: 'Controller type'),
                    const SizedBox(height: 8),
                    InputDecorator(
                      decoration: const InputDecoration(
                        prefixIcon: Icon(Icons.memory_rounded),
                        contentPadding: EdgeInsets.symmetric(horizontal: 14),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: DropdownButton<MachineProfile>(
                          value: _profile,
                          isExpanded: true,
                          itemHeight: 56,
                          onChanged: editable
                              ? (profile) {
                                  if (profile != null) _selectProfile(profile);
                                }
                              : null,
                          items: [
                            for (final profile in _usbProfiles)
                              DropdownMenuItem(
                                value: profile,
                                child: Text(
                                  profile.label,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _profile.hint,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 14),
                    UsbFields(
                      session: session,
                      selected: usbAvailable ? _usbDeviceId : null,
                      baud: _baud,
                      enabled: editable,
                      onSelect: (device) =>
                          setState(() => _usbDeviceId = device),
                    ),
                  ],
                  if (_needsMachineId) ...[
                    const SizedBox(height: 14),
                    const SectionEyebrow(label: 'Machine identity'),
                    const SizedBox(height: 8),
                    TextFormField(
                      initialValue: _machineId,
                      enabled: editable,
                      decoration: const InputDecoration(
                        labelText: 'Machine ID',
                        prefixIcon: Icon(Icons.badge_outlined),
                        helperText:
                            'Unique ID for this physical machine (e.g. NV-001). '
                            'Calibration data is stored per machine.',
                      ),
                      onChanged: (value) => setState(() => _machineId = value),
                      validator: (value) => (value ?? '').trim().isEmpty
                          ? 'Enter a machine ID.'
                          : null,
                    ),
                    const SizedBox(height: 8),
                    TextFormField(
                      initialValue: _machineName,
                      enabled: editable,
                      decoration: const InputDecoration(
                        labelText: 'Machine name (optional)',
                        prefixIcon: Icon(Icons.label_outline),
                      ),
                      onChanged: (value) =>
                          setState(() => _machineName = value),
                    ),
                  ],
                  if (_choice == ConnectionKind.classic) ...[
                    const SizedBox(height: 8),
                    TextFormField(
                      initialValue: _auth,
                      enabled: editable,
                      decoration: const InputDecoration(
                        labelText: 'Auth password',
                        prefixIcon: Icon(Icons.password_rounded),
                      ),
                      onChanged: (value) => _auth = value,
                    ),
                  ],
                  if (session.error case final String error) ...[
                    const SizedBox(height: 16),
                    Notice(message: error, isError: true),
                  ],
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: canConnect ? _connect : null,
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (connecting) ...[
                          SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.2,
                              color: colors.onPrimary,
                            ),
                          ),
                          const SizedBox(width: 10),
                        ] else ...[
                          const Icon(Icons.link_rounded, size: 20),
                          const SizedBox(width: 8),
                        ],
                        Text(connecting ? 'Connecting...' : 'Connect'),
                      ],
                    ),
                  ),
                  if (connecting) ...[
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: session.disconnect,
                      child: const Text('Cancel'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  bool get _needsMachineId => switch (_choice) {
    ConnectionKind.usb => _profile.isJig,
    ConnectionKind.classic => _profile == MachineProfile.nastaEsp32,
    _ => false,
  };
}

class _SppFields extends StatelessWidget {
  const _SppFields({
    required this.session,
    required this.selectedId,
    required this.selectedName,
    required this.enabled,
    required this.onSelect,
  });

  final Session session;
  final String? selectedId;
  final String selectedName;
  final bool enabled;
  final ValueChanged<SppDeviceOption> onSelect;

  @override
  Widget build(BuildContext context) {
    final scanning = session.scanningClassic;
    final colors = Theme.of(context).colorScheme;
    final options = [...session.sppDevices];
    if (selectedId != null && !options.any((item) => item.id == selectedId)) {
      options.insert(0, (
        id: selectedId!,
        name: selectedName.isEmpty ? selectedId! : selectedName,
        rssi: null,
      ));
    }
    final value = options.any((item) => item.id == selectedId)
        ? selectedId
        : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InputDecorator(
          decoration: const InputDecoration(
            labelText: 'Nasta machine (Bluetooth SPP)',
            prefixIcon: Icon(Icons.bluetooth_audio_rounded),
            contentPadding: EdgeInsets.symmetric(horizontal: 14),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              value: value,
              isExpanded: true,
              itemHeight: 56,
              hint: const Text('Select a paired device'),
              onChanged: enabled && options.isNotEmpty
                  ? (id) {
                      final device = options
                          .where((item) => item.id == id)
                          .firstOrNull;
                      if (device != null) onSelect(device);
                    }
                  : null,
              items: [
                for (final device in options)
                  DropdownMenuItem(
                    value: device.id,
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            device.name,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        if (device.rssi != null)
                          Text(
                            '${device.rssi} dBm',
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(
                                  color: colors.onSurfaceVariant,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (scanning) ...[
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: const LinearProgressIndicator(minHeight: 3),
          ),
        ],
        if (session.classicScanError case final String error) ...[
          const SizedBox(height: 10),
          Notice(message: error, isError: true),
        ] else if (!scanning && options.isEmpty) ...[
          const SizedBox(height: 10),
          const Notice(
            message:
                'No Bluetooth devices found. Pair "VendroidMachine" in Android '
                'Bluetooth settings, then rescan.',
          ),
        ],
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: enabled && !scanning ? session.startClassicScan : null,
            icon: const Icon(Icons.bluetooth_searching),
            label: Text(scanning ? 'Scanning...' : 'Scan paired devices'),
          ),
        ),
      ],
    );
  }
}

class _LinkOptionCard extends StatelessWidget {
  const _LinkOptionCard({
    required this.selected,
    required this.enabled,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.tag,
    required this.onTap,
  });

  final bool selected;
  final bool enabled;
  final IconData icon;
  final String title;
  final String subtitle;
  final String tag;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final borderColor = selected ? colors.primary : colors.outlineVariant;
    final fillColor = selected
        ? colors.primary.withValues(alpha: 0.06)
        : colors.surfaceContainerLowest;

    return Material(
      color: fillColor,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: borderColor, width: selected ? 1.6 : 1),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: enabled ? onTap : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 68),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: selected
                        ? colors.primary
                        : colors.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(
                    icon,
                    size: 21,
                    color: selected
                        ? colors.onPrimary
                        : colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              title,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: selected
                                  ? colors.primary.withValues(alpha: 0.14)
                                  : colors.surfaceContainerLow,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              tag,
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.6,
                                color: selected
                                    ? colors.primary
                                    : colors.onSurfaceVariant,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
