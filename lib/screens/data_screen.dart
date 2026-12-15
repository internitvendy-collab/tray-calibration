// Displays every piece of calibration data collected for the machine, lets the
// user edit coordinates directly, and opens the firmware code & flash tools.

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../data/calibration_store.dart';
import '../data/firmware_export.dart';
import '../data/models.dart';
import '../data/profiles/machine_profile.dart';
import '../state/session.dart';
import '../widgets/material.dart';
import '../widgets/notice.dart';
import '../widgets/point_table.dart';
import '../widgets/surface_card.dart';

class DataScreen extends StatefulWidget {
  const DataScreen({super.key, required this.session});

  final Session session;

  @override
  State<DataScreen> createState() => _DataScreenState();
}

class _DataScreenState extends State<DataScreen> {
  String? _selectedRecordId;

  @override
  void initState() {
    super.initState();
    widget.session.addListener(_refresh);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(widget.session.refreshMachineRecords());
    });
  }

  @override
  void didUpdateWidget(covariant DataScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.session, widget.session)) {
      oldWidget.session.removeListener(_refresh);
      widget.session.addListener(_refresh);
    }
  }

  @override
  void dispose() {
    widget.session.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  MachineRecord? _activeRecord(Session session) {
    if (_selectedRecordId != null) {
      for (final item in session.machineRecords) {
        if (item.id == _selectedRecordId) return item;
      }
    }
    if (session.currentRecord case final current?) return current;
    if (session.machineRecords.isNotEmpty) return session.machineRecords.first;
    return null;
  }

  void _share(String subject, String text) {
    unawaited(
      SharePlus.instance.share(ShareParams(title: subject, text: text)),
    );
  }

  Future<void> _saveSessionSnapshot() async {
    final session = widget.session;
    final config = session.config;
    if (config == null) return;
    final saved = await showDialog<({String id, String name})>(
      context: context,
      builder: (_) => _SnapshotDialog(
        initialId: session.settings.machineId.isNotEmpty
            ? session.settings.machineId
            : 'NV-001',
        initialName: session.settings.machineName.isNotEmpty
            ? session.settings.machineName
            : 'Vendroid machine',
      ),
    );
    if (saved == null || saved.id.isEmpty) return;

    final record = MachineRecord(
      id: saved.id,
      name: saved.name.isEmpty ? saved.id : saved.name,
      profile: session.profile,
      trayCount: config.trayCount,
      padding: config.padding,
      limits: config.limits,
      steps: config.steps,
      points: Map.of(config.points),
      testSummary: session.testNotice,
      testResults: {
        for (var t = 1; t <= config.trayCount; t++)
          if (session.trayResult(PointId.tray(t)) case final res?)
            t: TrayRecord(passed: res.passed, failure: res.failure),
      },
    );
    await session.saveMachineRecord(record);
    if (mounted) setState(() => _selectedRecordId = record.id);
  }

  Future<void> _editPointDialog(MachineRecord record, PointId point) async {
    final result = await showDialog<({bool remove, num? x, num? y})>(
      context: context,
      builder: (_) =>
          _PointEditDialog(point: point, existing: record.points[point]),
    );
    if (result == null) return;
    if (result.remove) {
      record.points.remove(point);
      await widget.session.saveMachineRecord(record);
      return;
    }
    final yVal = result.y;
    final xVal = result.x;
    if (yVal != null && (point.isPickup || xVal != null)) {
      if (point.tray case final int tray when tray > record.trayCount) {
        record.trayCount = tray;
      }
      record.setPoint(
        point,
        Position(x: point.isPickup ? null : xVal, y: yVal),
      );
      await widget.session.saveMachineRecord(record);
    }
  }

  Future<void> _addPointPicker(MachineRecord record) async {
    final choices = <PointId>[
      PointId.dispense,
      PointId.pickupFloor,
      PointId.pickupCeiling,
      for (var t = 1; t <= 15; t++) PointId.tray(t),
    ];
    final picked = await showDialog<PointId>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Choose point to add or edit'),
        children: [
          for (final point in choices)
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(point),
              child: Row(
                children: [
                  Expanded(child: Text(pointLabel(point))),
                  if (record.points[point] case final pos?)
                    Text(
                      'X ${pos.x ?? '-'} / Y ${pos.y ?? '-'}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                ],
              ),
            ),
        ],
      ),
    );
    if (picked != null && mounted) {
      await _editPointDialog(record, picked);
    }
  }

  Future<void> _confirmClearAll() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear all machine data?'),
        content: const Text(
          'Every saved machine record, including all measured tray positions '
          'and test results, will be deleted. This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete all'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      _selectedRecordId = null;
      await widget.session.clearAllMachineRecords();
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final record = _activeRecord(session);
    final config = session.config;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Machine data'),
        actions: [
          IconButton(
            tooltip: 'Delete all saved data',
            onPressed: _confirmClearAll,
            icon: const Icon(Icons.delete_sweep_outlined),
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
                if (record == null && config == null)
                  const Notice(
                    message:
                        'Connect a machine first. Calibration data appears '
                        'here once it is measured and saved.',
                  ),
                if (record != null)
                  _RecordCard(
                    record: record,
                    onShare: _share,
                    onEditPoint: (point) => _editPointDialog(record, point),
                    onAddPoint: () => _addPointPicker(record),
                  )
                else if (config != null)
                  SurfaceCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const SectionEyebrow(label: 'Connected session'),
                        const SizedBox(height: 8),
                        Text(
                          '${config.trayCount} trays · padding '
                          '${config.padding} ${config.unit}',
                          style: theme.textTheme.bodyMedium,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          'This session stores points on the controller. Save '
                          'a snapshot to edit firmware code or flash a Nano.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                        if (config.points.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          for (final entry in config.points.entries)
                            _PointRow(
                              label: pointLabel(entry.key),
                              position: entry.value,
                            ),
                        ],
                        const SizedBox(height: 12),
                        FilledButton.icon(
                          onPressed: _saveSessionSnapshot,
                          icon: const Icon(Icons.save_alt_rounded, size: 18),
                          label: const Text('Save snapshot as machine'),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 12),
                if (session.caps.canRfid && session.connected)
                  FilledButton.icon(
                    onPressed: session.rfidScan,
                    icon: const Icon(Icons.nfc_outlined, size: 20),
                    label: const Text('Scan RFID tag'),
                  ),
                if (session.lastRfid case final String tag) ...[
                  const SizedBox(height: 8),
                  Notice(message: 'Last RFID tag: $tag'),
                ],
                if (session.error case final String error) ...[
                  const SizedBox(height: 8),
                  Notice(message: error, isError: true),
                ],
                const SizedBox(height: 16),
                _SavedMachinesCard(
                  session: session,
                  selectedId: record?.id,
                  onSelect: (id) => setState(() => _selectedRecordId = id),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RecordCard extends StatelessWidget {
  const _RecordCard({
    required this.record,
    required this.onShare,
    required this.onEditPoint,
    required this.onAddPoint,
  });

  final MachineRecord record;
  final void Function(String subject, String text) onShare;
  final void Function(PointId point) onEditPoint;
  final VoidCallback onAddPoint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final points = record.points;
    final tests = record.testResults;

    return SurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SectionEyebrow(label: 'Machine ${record.id}'),
          const SizedBox(height: 8),
          Text(
            record.name,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Wrap(
            spacing: 10,
            runSpacing: 4,
            children: [
              _MetaPill(label: record.profile.label),
              _MetaPill(label: '${record.trayCount} trays'),
              _MetaPill(label: 'Padding ${record.padding} mm'),
              _MetaPill(
                label:
                    'Limits ${record.limits[MachineAxis.x]}/'
                    '${record.limits[MachineAxis.y]} mm',
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Updated ${_formatTime(record.updatedAt)}',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          if (record.testSummary != null) ...[
            Notice(
              message: record.testSummary!.message,
              isError: record.testSummary!.failed,
            ),
            const SizedBox(height: 8),
          ],
          if (tests.isNotEmpty) ...[
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final entry in tests.entries)
                  _MetaPill(
                    label:
                        'Tray ${entry.key}: '
                        '${entry.value.passed ? 'OK' : 'FAIL'}'
                        '${entry.value.failure == null ? '' : ' — ${entry.value.failure}'}',
                    isError: !entry.value.passed,
                  ),
              ],
            ),
            const SizedBox(height: 10),
          ],
          Row(
            children: [
              const Expanded(child: SectionEyebrow(label: 'Saved points')),
              TextButton.icon(
                onPressed: onAddPoint,
                icon: const Icon(Icons.edit_location_alt_outlined, size: 17),
                label: const Text('Add / edit point'),
              ),
            ],
          ),
          const SizedBox(height: 4),
          if (points.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(
                'No positions saved yet. Calibrate the machine or tap '
                '"Add / edit point" to enter coordinates.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            )
          else
            Column(
              children: [
                for (final point in _orderedPoints(record))
                  _PointRow(
                    label: pointLabel(point),
                    position: points[point]!,
                    onEdit: () => onEditPoint(point),
                  ),
              ],
            ),
          const SizedBox(height: 14),
          // USB firmware flashing is disabled in this build. Keep the data
          // export path so the measured points can be placed in the Nano code.
          const Notice(
            message:
                'USB firmware flashing is disabled in this build. Use '
                'Copy C table, then place the points in the Nano hardware code.',
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: null,
            icon: const Icon(Icons.flash_on_rounded, size: 20),
            label: const Text('Firmware flash (USB) — NOT IMPLEMENTED'),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () {
                  Clipboard.setData(
                    ClipboardData(text: generateCTable(record)),
                  );
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('C table copied to clipboard.'),
                    ),
                  );
                },
                icon: const Icon(Icons.copy_rounded, size: 18),
                label: const Text('Copy C table'),
              ),
              OutlinedButton.icon(
                onPressed: () => onShare(
                  'Calibration ${record.id}',
                  exportJson(record).toString(),
                ),
                icon: const Icon(Icons.ios_share, size: 18),
                label: const Text('Export JSON'),
              ),
              OutlinedButton.icon(
                onPressed: () => onShare(
                  'Firmware table ${record.id}',
                  generateCTable(record),
                ),
                icon: const Icon(Icons.data_object, size: 18),
                label: const Text('Export C table'),
              ),
              OutlinedButton.icon(
                onPressed: () => onShare(
                  'Points bundle ${record.id}',
                  '${flashInstructions(record.id)}\n\n'
                      'CALIBRATION JSON:\n${exportJson(record)}\n\n'
                      'GENERATED TABLE:\n${generateCTable(record)}',
                ),
                icon: const Icon(Icons.folder_zip_outlined, size: 18),
                label: const Text('Export points bundle'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Use Copy C table, then place these points in the Nano hardware '
            'code. USB flashing is disabled in this build.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  List<PointId> _orderedPoints(MachineRecord record) {
    final points = record.points;
    final ids = <PointId>[
      PointId.dispense,
      PointId.pickupFloor,
      PointId.pickupCeiling,
      for (var tray = 1; tray <= 15; tray++) PointId.tray(tray),
    ];
    return ids.where(points.containsKey).toList();
  }
}

class _PointRow extends StatelessWidget {
  const _PointRow({required this.label, required this.position, this.onEdit});

  final String label;
  final Position position;
  final VoidCallback? onEdit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          SizedBox(
            width: 140,
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium,
            ),
          ),
          Expanded(
            child: Text(
              'X ${position.x ?? '-'}   Y ${position.y ?? '-'} mm',
              textAlign: TextAlign.end,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          if (onEdit != null)
            IconButton(
              tooltip: 'Edit $label',
              visualDensity: VisualDensity.compact,
              onPressed: onEdit,
              icon: const Icon(Icons.edit_outlined, size: 18),
            ),
        ],
      ),
    );
  }
}

class _MetaPill extends StatelessWidget {
  const _MetaPill({required this.label, this.isError = false});

  final String label;
  final bool isError;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: isError
            ? colors.error.withValues(alpha: 0.10)
            : colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: isError ? colors.error : colors.outlineVariant,
        ),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: isError ? colors.error : colors.onSurfaceVariant,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _SavedMachinesCard extends StatelessWidget {
  const _SavedMachinesCard({
    required this.session,
    required this.selectedId,
    required this.onSelect,
  });

  final Session session;
  final String? selectedId;
  final ValueChanged<String> onSelect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final records = session.machineRecords;

    return SurfaceCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Saved machines',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              TextButton.icon(
                onPressed: session.loadingRecords
                    ? null
                    : session.refreshMachineRecords,
                icon: const Icon(Icons.refresh, size: 18),
                label: const Text('Refresh'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          if (records.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Text(
                'No machines saved yet. Connect a jig or the Nasta machine '
                'with a machine ID to create the first record.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colors.onSurfaceVariant,
                ),
              ),
            )
          else
            Material(
              type: MaterialType.transparency,
              child: Column(
                children: [
                  for (final record in records)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      selected: record.id == selectedId,
                      onTap: () => onSelect(record.id),
                      leading: Icon(
                        record.id == selectedId
                            ? Icons.radio_button_checked
                            : Icons.radio_button_unchecked,
                        size: 18,
                        color: record.id == selectedId
                            ? colors.primary
                            : colors.onSurfaceVariant,
                      ),
                      title: Text(
                        '${record.name} (${record.id})',
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        '${record.profile.label} · '
                        '${record.points.length} points · '
                        'updated ${_formatTime(record.updatedAt)}',
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: IconButton(
                        tooltip: 'Delete record',
                        icon: Icon(Icons.delete_outline, color: colors.error),
                        onPressed: () => session.deleteMachineRecord(record.id),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

String _formatTime(DateTime time) {
  final local = time.toLocal();
  return '${local.year}-${local.month.toString().padLeft(2, '0')}-'
      '${local.day.toString().padLeft(2, '0')} '
      '${local.hour.toString().padLeft(2, '0')}:'
      '${local.minute.toString().padLeft(2, '0')}';
}

class _SnapshotDialog extends StatefulWidget {
  const _SnapshotDialog({required this.initialId, required this.initialName});

  final String initialId;
  final String initialName;

  @override
  State<_SnapshotDialog> createState() => _SnapshotDialogState();
}

class _SnapshotDialogState extends State<_SnapshotDialog> {
  late final _id = TextEditingController(text: widget.initialId);
  late final _name = TextEditingController(text: widget.initialName);

  @override
  void dispose() {
    _id.dispose();
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Save calibration snapshot'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _id,
            decoration: const InputDecoration(labelText: 'Machine ID'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _name,
            decoration: const InputDecoration(labelText: 'Machine name'),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () =>
              Navigator.of(context)
                  .pop((id: _id.text.trim(), name: _name.text.trim())),
          child: const Text('Save'),
        ),
      ],
    );
  }
}

class _PointEditDialog extends StatefulWidget {
  const _PointEditDialog({required this.point, required this.existing});

  final PointId point;
  final Position? existing;

  @override
  State<_PointEditDialog> createState() => _PointEditDialogState();
}

class _PointEditDialogState extends State<_PointEditDialog> {
  late final _x = TextEditingController(
    text: widget.existing?.x?.toString() ?? '',
  );
  late final _y = TextEditingController(
    text: widget.existing?.y?.toString() ?? '',
  );

  @override
  void dispose() {
    _x.dispose();
    _y.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Edit ${pointLabel(widget.point)}'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!widget.point.isPickup) ...[
            TextField(
              controller: _x,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
                signed: true,
              ),
              decoration: const InputDecoration(labelText: 'X (mm)'),
            ),
            const SizedBox(height: 10),
          ],
          TextField(
            controller: _y,
            keyboardType: const TextInputType.numberWithOptions(
              decimal: true,
              signed: true,
            ),
            decoration: const InputDecoration(labelText: 'Y (mm)'),
          ),
        ],
      ),
      actions: [
        if (widget.existing != null)
          TextButton(
            onPressed: () =>
                Navigator.of(context).pop((remove: true, x: null, y: null)),
            child: const Text('Clear'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop((
            remove: false,
            x: num.tryParse(_x.text.trim()),
            y: num.tryParse(_y.text.trim()),
          )),
          child: const Text('Save'),
        ),
      ],
    );
  }
}
