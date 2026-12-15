// Lists the saved position and confirmed status of each calibration point.

import 'package:flutter/services.dart';

import '../data/models.dart';
import '../state/session.dart';
import 'material.dart';
import 'surface_card.dart';

String pointLabel(PointId point) => switch (point) {
  PointId.dispense => 'Dispense',
  PointId.pickupFloor => 'Pickup floor',
  PointId.pickupCeiling => 'Pickup ceiling',
  _ => 'Tray ${point.tray}',
};

IconData pointIcon(PointId point) => switch (point) {
  PointId.dispense => Icons.outbox_outlined,
  PointId.pickupFloor => Icons.vertical_align_bottom_rounded,
  PointId.pickupCeiling => Icons.vertical_align_top_rounded,
  _ => Icons.grid_view_rounded,
};

class PointStatus extends StatelessWidget {
  const PointStatus({
    super.key,
    required this.saved,
    this.selected = false,
    this.result,
  });

  final bool saved;
  final bool selected;
  final TrayResult? result;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final passed = result?.passed;
    final label = switch (passed) {
      true => 'Tested',
      false => 'Failed',
      null => saved ? 'Saved' : (selected ? 'Not saved' : 'Not set'),
    };
    final icon = switch (passed) {
      true => Icons.task_alt,
      false => Icons.error_outline,
      null => saved ? Icons.check_circle_outline : Icons.circle_outlined,
    };
    final (bg, fg, border) = switch (passed) {
      true => (
        colors.primary.withValues(alpha: 0.12),
        colors.primary,
        colors.primary.withValues(alpha: 0.25),
      ),
      false => (
        colors.errorContainer,
        colors.error,
        colors.error.withValues(alpha: 0.3),
      ),
      null when saved => (
        colors.primary.withValues(alpha: 0.1),
        colors.primary,
        colors.primary.withValues(alpha: 0.22),
      ),
      null => (
        colors.surfaceContainerLow,
        colors.onSurfaceVariant,
        colors.outlineVariant,
      ),
    };

    return StatusPill(
      label: label,
      icon: icon,
      background: bg,
      foreground: fg,
      borderColor: border,
    );
  }
}

class PointTable extends StatelessWidget {
  const PointTable({
    super.key,
    required this.config,
    this.points,
    required this.selected,
    required this.onSelect,
    required this.resultFor,
  });

  final MachineConfig config;
  final List<PointId>? points;
  final PointId? selected;
  final ValueChanged<PointId> onSelect;
  final TrayResult? Function(PointId) resultFor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final items = points ?? config.pointIds.toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
          child: DefaultTextStyle(
            style: theme.textTheme.labelMedium!.copyWith(
              color: colors.onSurfaceVariant,
              fontWeight: FontWeight.w700,
            ),
            child: _PointCells(
              name: const Text('Point'),
              coordinates: [
                for (final axis in config.axes) Text(axis.name.toUpperCase()),
              ],
              status: const Text('Status'),
            ),
          ),
        ),
        for (final point in items) ...[
          const Divider(height: 1),
          _PointRow(
            point: point,
            config: config,
            selected: point == selected,
            result: resultFor(point),
            onTap: () {
              HapticFeedback.selectionClick();
              onSelect(point);
            },
          ),
        ],
      ],
    );
  }
}

class _PointRow extends StatelessWidget {
  const _PointRow({
    required this.point,
    required this.config,
    required this.selected,
    required this.result,
    required this.onTap,
  });

  final PointId point;
  final MachineConfig config;
  final bool selected;
  final TrayResult? result;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final saved = config.points.containsKey(point);
    final coordStyle = theme.textTheme.bodyMedium?.copyWith(
      fontFeatures: const [FontFeature.tabularFigures()],
      fontWeight: FontWeight.w500,
      color: saved ? colors.onSurface : colors.onSurfaceVariant,
    );

    return Material(
      color: selected
          ? colors.primary.withValues(alpha: 0.08)
          : Colors.transparent,
      child: Semantics(
        selected: selected,
        child: InkWell(
          onTap: onTap,
          child: Container(
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(
                  color: selected ? colors.primary : Colors.transparent,
                  width: 3.5,
                ),
              ),
            ),
            constraints: const BoxConstraints(minHeight: 56),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _PointCells(
                  name: Text(
                    pointLabel(point),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected ? colors.primary : colors.onSurface,
                    ),
                  ),
                  coordinates: [
                    for (final axis in config.axes)
                      Text(
                        config.points[point]?[axis]?.toString() ?? '-',
                        style: coordStyle,
                      ),
                  ],
                  status: Align(
                    alignment: Alignment.centerLeft,
                    child: PointStatus(saved: saved, result: result),
                  ),
                ),
                if (result?.failure case final String failure)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: colors.errorContainer.withValues(alpha: 0.6),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        failure,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colors.error,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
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

class _PointCells extends StatelessWidget {
  const _PointCells({
    required this.name,
    required this.coordinates,
    required this.status,
  });

  final Widget name;
  final List<Widget> coordinates;
  final Widget status;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(flex: 5, child: name),
      for (final coordinate in coordinates)
        Expanded(
          flex: 2,
          child: Padding(
            padding: const EdgeInsets.only(left: 4),
            child: coordinate,
          ),
        ),
      Expanded(flex: 4, child: status),
    ],
  );
}
