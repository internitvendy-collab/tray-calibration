// Shows the calibration workspace and recovery options after a link drops.

import 'dart:async';

import 'package:flutter/services.dart';

import '../data/connection_settings.dart';
import '../data/models.dart';
import '../state/session.dart';
import '../widgets/dpad.dart';
import '../widgets/material.dart';
import '../widgets/notice.dart';
import '../widgets/point_table.dart';
import '../widgets/settings_sheet.dart';
import '../widgets/stage_preview.dart';
import '../widgets/surface_card.dart';
import '../widgets/test_menu.dart';
import 'data_screen.dart';

enum _PointFilter { all, unset, issues }

class CalibrateScreen extends StatefulWidget {
  const CalibrateScreen({super.key, required this.session});

  final Session session;

  @override
  State<CalibrateScreen> createState() => _CalibrateScreenState();
}

class _CalibrateScreenState extends State<CalibrateScreen> {
  static const _busyVisualDelay = Duration(milliseconds: 300);

  var _showStage = true;
  var _filter = _PointFilter.all;
  var _visualBusy = false;
  Timer? _busyTimer;

  @override
  void initState() {
    super.initState();
    widget.session.addListener(_syncBusyVisual);
    _syncBusyVisual();
  }

  @override
  void didUpdateWidget(covariant CalibrateScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.session, widget.session)) {
      oldWidget.session.removeListener(_syncBusyVisual);
      widget.session.addListener(_syncBusyVisual);
      _syncBusyVisual();
    }
  }

  @override
  void dispose() {
    _busyTimer?.cancel();
    widget.session.removeListener(_syncBusyVisual);
    super.dispose();
  }

  // Brief jogs finish in ~140ms; delaying the busy chrome avoids flashing every
  // unrelated button on the screen while still showing long-running moves/tests.
  void _syncBusyVisual() {
    final session = widget.session;
    final shouldShowBusy = session.connected && session.busy;
    if (!shouldShowBusy) {
      _busyTimer?.cancel();
      _busyTimer = null;
      if (_visualBusy && mounted) setState(() => _visualBusy = false);
      return;
    }
    if (session.testNotice != null) {
      _busyTimer?.cancel();
      _busyTimer = null;
      if (!_visualBusy && mounted) setState(() => _visualBusy = true);
      return;
    }
    if (_visualBusy || _busyTimer?.isActive == true) return;
    _busyTimer = Timer(_busyVisualDelay, () {
      if (!mounted) return;
      if (widget.session.connected && widget.session.busy) {
        setState(() => _visualBusy = true);
      }
    });
  }

  String _linkLabel(ConnectionKind? kind) => switch (kind) {
    ConnectionKind.usb => 'USB',
    ConnectionKind.classic => 'Bluetooth SPP',
    ConnectionKind.simulator => 'Simulator',
    null => 'Link',
  };

  List<PointId> _filteredPoints(MachineConfig config, Session session) {
    final all = config.pointIds.toList();
    return switch (_filter) {
      _PointFilter.all => all,
      _PointFilter.unset =>
        all.where((id) => !config.points.containsKey(id)).toList(),
      _PointFilter.issues =>
        all.where((id) => session.trayResult(id)?.passed == false).toList(),
    };
  }

  double? _testProgress(Session session, MachineConfig config) {
    final message = session.testNotice?.message;
    if (message == null || !message.startsWith('Testing trays:')) return null;
    final match = RegExp(r'(\d+) of (\d+)').firstMatch(message);
    if (match == null) return null;
    final done = int.tryParse(match.group(1)!) ?? 0;
    final total = int.tryParse(match.group(2)!) ?? config.trayCount;
    return total > 0 ? done / total : null;
  }

  Future<void> _setPointManually() async {
    final session = widget.session;
    final point = session.selectedPoint;
    final config = session.config;
    if (point == null || config == null) return;
    final position = await showDialog<Position>(
      context: context,
      builder: (_) =>
          _ManualPointDialog(point: point, initial: config.points[point]),
    );
    if (position == null) return;
    final saved = await session.setPointManually(point, position);
    if (!saved && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(session.error ?? 'Could not save the point.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final connecting = session.status == ConnectionStatus.connecting;
    final config = session.config!;
    final enabled = session.canOperate;
    final dimDisabled = !session.connected || _visualBusy;
    final selected = session.selectedPoint;
    final saved = config.points.containsKey(selected);
    final totalPoints = config.pointIds.length;
    final savedPoints = config.points.length;
    final filteredPoints = _filteredPoints(config, session);
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: AlignmentDirectional.centerStart,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Calibrate'),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: colors.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: colors.outlineVariant),
                ),
                child: Text(
                  _linkLabel(session.settings.kind),
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Machine data',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => DataScreen(session: session),
              ),
            ),
            icon: const Icon(Icons.storage_outlined),
          ),
          IconButton(
            tooltip: 'Change connection',
            onPressed: session.disconnect,
            icon: const Icon(Icons.swap_horiz),
          ),
          if (session.connected && session.caps.canStop)
            IconButton(
              tooltip: 'Stop machine',
              onPressed: session.stop,
              color: colors.error,
              icon: Icon(
                session.busy ? Icons.stop_circle : Icons.stop_circle_outlined,
              ),
            ),
          IconButton(
            tooltip: 'Tray settings',
            style: dimDisabled
                ? null
                : IconButton.styleFrom(
                    disabledForegroundColor: colors.onSurfaceVariant,
                  ),
            onPressed: enabled
                ? () => showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    sheetAnimationStyle: AnimationStyle.noAnimation,
                    builder: (_) =>
                        SettingsSheet(session: session, config: config),
                  )
                : null,
            icon: const Icon(Icons.settings_outlined),
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
              children: [
                _StatusStrip(
                  connected: session.connected,
                  busy: _visualBusy,
                  connecting: connecting,
                  savedPoints: savedPoints,
                  totalPoints: totalPoints,
                ),
                if (!session.connected && !connecting) ...[
                  const SizedBox(height: 10),
                  Notice(
                    message: session.error ?? 'The machine is disconnected.',
                    isError: true,
                    action: TextButton(
                      onPressed: session.retry,
                      child: const Text('Retry'),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                SurfaceCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SectionEyebrow(
                        label: 'Target point',
                        trailing: PointStatus(
                          saved: saved,
                          selected: true,
                          result: session.trayResult(selected),
                        ),
                      ),
                      const SizedBox(height: 10),
                      InputDecorator(
                        decoration: const InputDecoration(
                          labelText: 'Point',
                          contentPadding: EdgeInsets.symmetric(horizontal: 14),
                        ),
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<PointId>(
                            value: selected,
                            isExpanded: true,
                            itemHeight: 56,
                            onChanged: (point) {
                              if (point != null) {
                                HapticFeedback.selectionClick();
                                session.selectPoint(point);
                              }
                            },
                            items: [
                              for (final point in config.pointIds)
                                DropdownMenuItem(
                                  value: point,
                                  child: Row(
                                    children: [
                                      Icon(
                                        pointIcon(point),
                                        size: 18,
                                        color: colors.onSurfaceVariant,
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          pointLabel(point),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                      Container(
                                        width: 8,
                                        height: 8,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color:
                                              session
                                                      .trayResult(point)
                                                      ?.passed ==
                                                  false
                                              ? colors.error
                                              : (config.points.containsKey(
                                                      point,
                                                    )
                                                    ? colors.primary
                                                    : colors.outlineVariant),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: colors.surfaceContainerLow,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: colors.outlineVariant),
                        ),
                        child: Wrap(
                          spacing: 14,
                          runSpacing: 6,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            for (final axis in config.axes)
                              Text(
                                '${axis.name.toUpperCase()} ${session.position?[axis] ?? '-'} ${config.unit}',
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w700,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Stage map',
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: colors.onSurfaceVariant,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          TextButton.icon(
                            style: TextButton.styleFrom(
                              minimumSize: const Size(56, 40),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                            ),
                            onPressed: () =>
                                setState(() => _showStage = !_showStage),
                            icon: Icon(
                              _showStage
                                  ? Icons.expand_less
                                  : Icons.expand_more,
                              size: 18,
                            ),
                            label: Text(_showStage ? 'Hide' : 'Show'),
                          ),
                        ],
                      ),
                      if (_showStage) ...[
                        const SizedBox(height: 4),
                        StagePreview(
                          config: config,
                          position: session.position,
                          selected: selected,
                          resultFor: session.trayResult,
                          onSelect: session.selectPoint,
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                if (!session.caps.canJog) ...[
                  const Notice(
                    message:
                        'Live jog is not supported by the Nasta Bluetooth '
                        'firmware. It only accepts DISPENSE and RFID. Use '
                        '"Set point manually" to enter measured coordinates, '
                        'or use the measurement jig for live jog.',
                  ),
                  const SizedBox(height: 12),
                ],
                if (session.caps.canJog)
                  SurfaceCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SectionEyebrow(
                          label: 'Jog control',
                          trailing: Text(
                            'Tap or hold to move',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Center(
                          child: Dpad(
                            axes: config.axes,
                            connected: session.connected,
                            hasError: session.error != null,
                            onJog: enabled && session.caps.canJog
                                ? (axis, positive) =>
                                      session.jog(axis, positive: positive)
                                : null,
                            onStop: session.connected && session.caps.canStop
                                ? session.stop
                                : null,
                          ),
                        ),
                        const SizedBox(height: 16),
                        const SectionEyebrow(label: 'Move by'),
                        const SizedBox(height: 8),
                        StepPicker(
                          config: config,
                          selected: session.stepIndex,
                          dimWhenDisabled: dimDisabled,
                          onSelect: enabled ? session.selectStep : null,
                        ),
                      ],
                    ),
                  ),
                if (session.connected)
                  if (session.error case final String error) ...[
                    const SizedBox(height: 12),
                    Notice(message: error, isError: true),
                  ],
                const SizedBox(height: 12),
                if (session.caps.canSave)
                  FilledButton(
                    style: dimDisabled
                        ? null
                        : FilledButton.styleFrom(
                            disabledBackgroundColor: colors.primary,
                            disabledForegroundColor: colors.onPrimary,
                          ),
                    onPressed: enabled && session.caps.canSave
                        ? session.savePosition
                        : null,
                    child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.bookmark_add_outlined, size: 20),
                        SizedBox(width: 8),
                        Text('Save position'),
                      ],
                    ),
                  )
                else
                  OutlinedButton.icon(
                    onPressed: session.connected ? _setPointManually : null,
                    icon: const Icon(
                      Icons.edit_location_alt_outlined,
                      size: 20,
                    ),
                    label: const Text('Set point manually'),
                  ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    if (session.caps.canHome) ...[
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          disabledForegroundColor: !dimDisabled
                              ? colors.primary
                              : null,
                        ),
                        onPressed: enabled ? session.home : null,
                        child: const Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.home_outlined, size: 18),
                            SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                'Home',
                                textAlign: TextAlign.center,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                    Expanded(
                      child: OutlinedButton(
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          disabledForegroundColor: !dimDisabled && saved
                              ? colors.primary
                              : null,
                        ),
                        onPressed: enabled && saved && session.caps.canGoto
                            ? session.goToSaved
                            : null,
                        child: const Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.my_location_rounded, size: 18),
                            SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                'Go to saved',
                                textAlign: TextAlign.center,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TestMenu(
                        session: session,
                        dimWhenDisabled: dimDisabled,
                      ),
                    ),
                  ],
                ),
                if (session.testNotice case final result?) ...[
                  const SizedBox(height: 12),
                  Notice(
                    message: result.message,
                    isError: result.failed,
                    progress: _testProgress(session, config),
                  ),
                ],
                const SizedBox(height: 16),
                SurfaceCard(
                  padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Saved points',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                              ),
                              disabledForegroundColor: dimDisabled
                                  ? null
                                  : colors.primary,
                            ),
                            onPressed: enabled ? session.addTray : null,
                            icon: const Icon(Icons.add, size: 18),
                            label: const Text('Add tray'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          _FilterChipButton(
                            label: 'All ($totalPoints)',
                            selected: _filter == _PointFilter.all,
                            onTap: () =>
                                setState(() => _filter = _PointFilter.all),
                          ),
                          _FilterChipButton(
                            label: 'Unset (${totalPoints - savedPoints})',
                            selected: _filter == _PointFilter.unset,
                            onTap: () =>
                                setState(() => _filter = _PointFilter.unset),
                          ),
                          _FilterChipButton(
                            label: 'Issues',
                            selected: _filter == _PointFilter.issues,
                            onTap: () =>
                                setState(() => _filter = _PointFilter.issues),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      if (filteredPoints.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 20),
                          child: Text(
                            _filter == _PointFilter.unset
                                ? 'Every point has a saved position.'
                                : 'No tray issues reported.',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        )
                      else
                        PointTable(
                          config: config,
                          points: filteredPoints,
                          selected: selected,
                          onSelect: session.selectPoint,
                          resultFor: session.trayResult,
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

class _StatusStrip extends StatelessWidget {
  const _StatusStrip({
    required this.connected,
    required this.busy,
    required this.connecting,
    required this.savedPoints,
    required this.totalPoints,
  });

  final bool connected;
  final bool busy;
  final bool connecting;
  final int savedPoints;
  final int totalPoints;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final label = connected
        ? (busy ? 'Machine busy' : 'Connected')
        : (connecting ? 'Connecting...' : 'Disconnected');
    final icon = connected
        ? (busy ? Icons.hourglass_top : Icons.link)
        : Icons.link_off;
    final progress = totalPoints > 0 ? savedPoints / totalPoints : 0.0;

    return SurfaceCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      radius: 14,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                icon,
                size: 18,
                color: connected ? colors.primary : colors.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: connected
                        ? colors.onSurface
                        : colors.onSurfaceVariant,
                  ),
                ),
              ),
              Text(
                '$savedPoints / $totalPoints saved',
                style: theme.textTheme.labelMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(999),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 4,
              backgroundColor: colors.surfaceContainerLow,
              color: colors.primary,
            ),
          ),
        ],
      ),
    );
  }
}

class _ManualPointDialog extends StatefulWidget {
  const _ManualPointDialog({required this.point, this.initial});

  final PointId point;
  final Position? initial;

  @override
  State<_ManualPointDialog> createState() => _ManualPointDialogState();
}

class _ManualPointDialogState extends State<_ManualPointDialog> {
  final _form = GlobalKey<FormState>();
  late final _x = TextEditingController(
    text: widget.initial?.x?.toString() ?? '',
  );
  late final _y = TextEditingController(
    text: widget.initial?.y?.toString() ?? '',
  );

  @override
  void dispose() {
    _x.dispose();
    _y.dispose();
    super.dispose();
  }

  String? _numberError(String? value, {required bool requiredValue}) {
    final text = value?.trim() ?? '';
    if (text.isEmpty) return requiredValue ? 'Enter a value.' : null;
    final parsed = num.tryParse(text);
    if (parsed == null) return 'Enter a number.';
    if (parsed < 0) return 'Use zero or a positive value.';
    return null;
  }

  void _save() {
    if (_form.currentState?.validate() != true) return;
    Navigator.of(context).pop(
      Position(
        x: num.tryParse(_x.text.trim()),
        y: num.tryParse(_y.text.trim()),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pickup = widget.point.isPickup;
    return AlertDialog(
      title: Text('Set ${pointLabel(widget.point)}'),
      content: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Enter the measured position in millimetres. It is saved in '
                'the app only; no motor or firmware command is sent.',
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _x,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: pickup ? 'X (mm, optional)' : 'X (mm)',
                ),
                validator: (value) =>
                    _numberError(value, requiredValue: !pickup),
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: _y,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(labelText: 'Y (mm)'),
                validator: (value) => _numberError(value, requiredValue: true),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _save, child: const Text('Save point')),
      ],
    );
  }
}

class _FilterChipButton extends StatelessWidget {
  const _FilterChipButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: selected
          ? colors.primary.withValues(alpha: 0.12)
          : colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(999),
        side: BorderSide(
          color: selected ? colors.primary : colors.outlineVariant,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Text(
            label,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: selected ? colors.primary : colors.onSurfaceVariant,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    );
  }
}
