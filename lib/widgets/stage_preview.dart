// Renders an interactive coordinate bed showing saved points, pickup zone, and live head.

import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../data/models.dart';
import '../state/session.dart';
import 'material.dart';

class StagePreview extends StatelessWidget {
  const StagePreview({
    super.key,
    required this.config,
    required this.position,
    required this.selected,
    required this.resultFor,
    required this.onSelect,
  });

  final MachineConfig config;
  final Position? position;
  final PointId? selected;
  final TrayResult? Function(PointId) resultFor;
  final ValueChanged<PointId> onSelect;

  static const _pad = EdgeInsets.fromLTRB(14, 14, 14, 14);

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final hasX = config.axes.contains(MachineAxis.x);
    final hasY = config.axes.contains(MachineAxis.y);
    final xMax = config.limits[MachineAxis.x];
    final yMax = config.limits[MachineAxis.y];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: 138,
          decoration: BoxDecoration(
            color: const Color(0xfff7f9f8),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: colors.outlineVariant),
          ),
          clipBehavior: Clip.antiAlias,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final size = Size(constraints.maxWidth, constraints.maxHeight);
              final failedPoints = {
                for (final point in config.pointIds)
                  if (resultFor(point)?.passed == false) point,
              };
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (details) => _handleTap(details.localPosition, size),
                child: Stack(
                  children: [
                    CustomPaint(
                      size: size,
                      painter: _StagePainter(
                        config: config,
                        position: position,
                        selected: selected,
                        failedPoints: failedPoints,
                        colors: colors,
                        padding: _pad,
                      ),
                    ),
                    if (hasY && yMax != null)
                      Positioned(
                        left: 8,
                        top: 5,
                        child: _ScaleTag('$yMax ${config.unit}'),
                      ),
                    if (hasX && xMax != null)
                      Positioned(
                        right: 8,
                        bottom: 4,
                        child: _ScaleTag('$xMax ${config.unit}'),
                      ),
                    Positioned(
                      left: 8,
                      bottom: 4,
                      child: _ScaleTag('0 ${config.unit}'),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 4,
          children: [
            _LegendItem(color: colors.onSurface, label: 'Head', hollow: true),
            _LegendItem(color: colors.primary, label: 'Saved'),
            if (config.points.containsKey(PointId.dispense))
              _LegendItem(color: colors.tertiary, label: 'Dispense'),
            if (config.points.containsKey(PointId.pickupFloor) ||
                config.points.containsKey(PointId.pickupCeiling))
              _LegendItem(
                color: colors.primary.withValues(alpha: 0.35),
                label: 'Pickup band',
              ),
          ],
        ),
      ],
    );
  }

  void _handleTap(Offset tap, Size size) {
    final plot = _plotRect(size, _pad);
    PointId? closest;
    var bestDistance = 26.0;

    for (final point in config.pointIds) {
      final pos = config.points[point];
      if (pos == null) continue;
      final pt = _mapPoint(point, pos, plot);
      if (pt == null) continue;
      final distance = (tap - pt).distance;
      if (distance < bestDistance) {
        bestDistance = distance;
        closest = point;
      }
    }
    if (closest != null) {
      HapticFeedback.selectionClick();
      onSelect(closest);
    }
  }

  Offset? _mapPoint(PointId point, Position pos, Rect plot) {
    final hasX = config.axes.contains(MachineAxis.x);
    final hasY = config.axes.contains(MachineAxis.y);
    final xMax = (config.limits[MachineAxis.x] ?? 1).toDouble();
    final yMax = (config.limits[MachineAxis.y] ?? 1).toDouble();

    final dx = hasX && !point.isPickup && pos.x != null
        ? plot.left +
              (pos.x!.toDouble() / math.max(xMax, 1e-6)).clamp(0.0, 1.0) *
                  plot.width
        : plot.center.dx;
    final dy = hasY && pos.y != null
        ? plot.bottom -
              (pos.y!.toDouble() / math.max(yMax, 1e-6)).clamp(0.0, 1.0) *
                  plot.height
        : plot.center.dy;
    return Offset(dx, dy);
  }
}

Rect _plotRect(Size size, EdgeInsets pad) => Rect.fromLTWH(
  pad.left,
  pad.top,
  math.max(1, size.width - pad.horizontal),
  math.max(1, size.height - pad.vertical),
);

class _ScaleTag extends StatelessWidget {
  const _ScaleTag(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: Theme.of(context).textTheme.labelSmall?.copyWith(
      fontSize: 10,
      color: Theme.of(context).colorScheme.onSurfaceVariant
          .withValues(alpha: 0.8),
      fontFeatures: const [FontFeature.tabularFigures()],
    ),
  );
}

class _LegendItem extends StatelessWidget {
  const _LegendItem({
    required this.color,
    required this.label,
    this.hollow = false,
  });

  final Color color;
  final String label;
  final bool hollow;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 9,
        height: 9,
        decoration: BoxDecoration(
          color: hollow ? Colors.transparent : color,
          shape: BoxShape.circle,
          border: Border.all(color: color, width: hollow ? 1.8 : 1),
        ),
      ),
      const SizedBox(width: 5),
      Text(
        label,
        style: Theme.of(context).textTheme.labelSmall
            ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    ],
  );
}

class _StagePainter extends CustomPainter {
  const _StagePainter({
    required this.config,
    required this.position,
    required this.selected,
    required this.failedPoints,
    required this.colors,
    required this.padding,
  });

  final MachineConfig config;
  final Position? position;
  final PointId? selected;
  final Set<PointId> failedPoints;
  final ColorScheme colors;
  final EdgeInsets padding;

  @override
  void paint(Canvas canvas, Size size) {
    final plot = _plotRect(size, padding);
    final hasX = config.axes.contains(MachineAxis.x);
    final hasY = config.axes.contains(MachineAxis.y);
    final xMax = math.max((config.limits[MachineAxis.x] ?? 1).toDouble(), 1e-6);
    final yMax = math.max((config.limits[MachineAxis.y] ?? 1).toDouble(), 1e-6);

    double mapX(num x) =>
        plot.left + (x.toDouble() / xMax).clamp(0.0, 1.0) * plot.width;
    double mapY(num y) =>
        plot.bottom - (y.toDouble() / yMax).clamp(0.0, 1.0) * plot.height;

    final gridPaint = Paint()
      ..color = colors.outlineVariant.withValues(alpha: 0.55)
      ..strokeWidth = 1;

    if (hasX && hasY) {
      for (var i = 0; i <= 4; i++) {
        final gx = plot.left + plot.width * (i / 4);
        final gy = plot.top + plot.height * (i / 4);
        canvas.drawLine(
          Offset(gx, plot.top),
          Offset(gx, plot.bottom),
          gridPaint,
        );
        canvas.drawLine(
          Offset(plot.left, gy),
          Offset(plot.right, gy),
          gridPaint,
        );
      }
    } else if (hasY) {
      canvas.drawLine(
        Offset(plot.center.dx, plot.top),
        Offset(plot.center.dx, plot.bottom),
        Paint()
          ..color = colors.outlineVariant
          ..strokeWidth = 3,
      );
    } else if (hasX) {
      canvas.drawLine(
        Offset(plot.left, plot.center.dy),
        Offset(plot.right, plot.center.dy),
        Paint()
          ..color = colors.outlineVariant
          ..strokeWidth = 3,
      );
    }

    // Draw pickup floor/ceiling horizontal bands when configured.
    final floorY = config.points[PointId.pickupFloor]?.y;
    final ceilY = config.points[PointId.pickupCeiling]?.y;
    if (hasY && floorY != null && ceilY != null) {
      final top = math.min(mapY(ceilY), mapY(floorY));
      final bottom = math.max(mapY(ceilY), mapY(floorY));
      canvas.drawRect(
        Rect.fromLTRB(plot.left, top, plot.right, bottom),
        Paint()..color = colors.primary.withValues(alpha: 0.08),
      );
    }
    for (final id in const [PointId.pickupFloor, PointId.pickupCeiling]) {
      final y = config.points[id]?.y;
      if (hasY && y != null) {
        final py = mapY(y);
        final isSelected = selected == id;
        canvas.drawLine(
          Offset(plot.left, py),
          Offset(plot.right, py),
          Paint()
            ..color = isSelected
                ? colors.primary
                : colors.primary.withValues(alpha: 0.45)
            ..strokeWidth = isSelected ? 2 : 1.2,
        );
      }
    }

    // Draw saved dispense and tray markers.
    for (final point in config.pointIds) {
      if (point.isPickup) continue;
      final pos = config.points[point];
      if (pos == null) continue;
      final cx = hasX && pos.x != null ? mapX(pos.x!) : plot.center.dx;
      final cy = hasY && pos.y != null ? mapY(pos.y!) : plot.center.dy;
      final center = Offset(cx, cy);
      final failed = failedPoints.contains(point);
      final isSelected = selected == point;
      final isDispense = point == PointId.dispense;
      final dotColor = failed
          ? colors.error
          : (isDispense ? colors.tertiary : colors.primary);

      if (isSelected) {
        canvas.drawCircle(
          center,
          10,
          Paint()..color = dotColor.withValues(alpha: 0.18),
        );
      }
      if (isDispense) {
        final half = isSelected ? 5.5 : 4.5;
        final rect = RRect.fromRectAndRadius(
          Rect.fromCenter(center: center, width: half * 2, height: half * 2),
          const Radius.circular(2.5),
        );
        canvas.drawRRect(rect, Paint()..color = dotColor);
        canvas.drawRRect(
          rect,
          Paint()
            ..color = colors.surfaceContainerLowest
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5,
        );
      } else {
        canvas.drawCircle(
          center,
          isSelected ? 5.5 : 4.2,
          Paint()..color = dotColor,
        );
        canvas.drawCircle(
          center,
          isSelected ? 5.5 : 4.2,
          Paint()
            ..color = colors.surfaceContainerLowest
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5,
        );
      }
    }

    // Draw live machine head reticle when position is reported.
    if (position case final Position head) {
      final hx = hasX && head.x != null ? mapX(head.x!) : plot.center.dx;
      final hy = hasY && head.y != null ? mapY(head.y!) : plot.center.dy;
      final target = Offset(hx, hy);
      final reticlePaint = Paint()
        ..color = colors.onSurface
        ..strokeWidth = 1.6
        ..style = PaintingStyle.stroke;

      canvas.drawCircle(target, 7.5, reticlePaint);
      canvas.drawLine(Offset(hx - 12, hy), Offset(hx - 4, hy), reticlePaint);
      canvas.drawLine(Offset(hx + 4, hy), Offset(hx + 12, hy), reticlePaint);
      canvas.drawLine(Offset(hx, hy - 12), Offset(hx, hy - 4), reticlePaint);
      canvas.drawLine(Offset(hx, hy + 4), Offset(hx, hy + 12), reticlePaint);
      canvas.drawCircle(target, 2.2, Paint()..color = colors.onSurface);
    }
  }

  @override
  bool shouldRepaint(covariant _StagePainter old) =>
      old.config != config ||
      old.position?.x != position?.x ||
      old.position?.y != position?.y ||
      old.selected != selected ||
      !setEquals(old.failedPoints, failedPoints) ||
      old.colors != colors;
}
