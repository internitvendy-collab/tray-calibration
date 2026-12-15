// Shows tap-and-hold closed-loop movement arrows and a separate STOP.

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';

import '../data/models.dart';
import 'material.dart';

class Dpad extends StatefulWidget {
  const Dpad({
    super.key,
    required this.axes,
    this.connected = true,
    this.hasError = false,
    this.onJog,
    this.onStop,
  });

  final List<MachineAxis> axes;
  final bool connected;
  final bool hasError;
  final void Function(MachineAxis axis, bool positive)? onJog;
  final VoidCallback? onStop;

  @override
  State<Dpad> createState() => _DpadState();
}

class _DpadState extends State<Dpad> {
  static const _holdDelay = Duration(milliseconds: 350);
  static const _repeatGap = Duration(milliseconds: 45);

  MachineAxis? _activeAxis;
  bool? _activePositive;
  ({MachineAxis axis, bool positive})? _holding;
  Timer? _holdTimer;

  @override
  void didUpdateWidget(covariant Dpad oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.connected || widget.hasError) {
      _stopHold(clearActive: true);
      return;
    }
    if (widget.onJog != null) {
      final target = _holding;
      if (target != null) {
        _scheduleNextHoldStep(target);
      } else {
        _activeAxis = null;
        _activePositive = null;
      }
    }
  }

  void _scheduleNextHoldStep(({MachineAxis axis, bool positive}) target) {
    if (_holdTimer?.isActive == true) return;
    _holdTimer = Timer(_repeatGap, () {
      if (!mounted || _holding != target) return;
      final jog = widget.onJog;
      if (jog == null || !widget.connected || widget.hasError) return;
      setState(() {
        _activeAxis = target.axis;
        _activePositive = target.positive;
      });
      HapticFeedback.selectionClick();
      jog(target.axis, target.positive);
    });
  }

  void _triggerSingleJog(MachineAxis axis, bool positive) {
    final jog = widget.onJog;
    if (jog == null || _holding != null) return;
    setState(() {
      _activeAxis = axis;
      _activePositive = positive;
    });
    HapticFeedback.selectionClick();
    jog(axis, positive);
  }

  void _startHold(MachineAxis axis, bool positive) {
    if (!widget.connected || widget.hasError) return;
    final target = (axis: axis, positive: positive);
    _holdTimer?.cancel();
    _holdTimer = null;
    setState(() {
      _holding = target;
      _activeAxis = axis;
      _activePositive = positive;
    });
    final jog = widget.onJog;
    if (jog != null) {
      HapticFeedback.selectionClick();
      jog(axis, positive);
    }
  }

  void _stopHold({bool clearActive = false}) {
    _holdTimer?.cancel();
    _holdTimer = null;
    if (_holding != null || (clearActive && _activeAxis != null)) {
      setState(() {
        _holding = null;
        if (clearActive || widget.onJog != null) {
          _activeAxis = null;
          _activePositive = null;
        }
      });
    } else {
      _holding = null;
    }
  }

  @override
  void dispose() {
    _holdTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final hasX = widget.axes.contains(MachineAxis.x);
    final hasY = widget.axes.contains(MachineAxis.y);
    final enabled = widget.onJog != null;

    Widget arrow(MachineAxis axis, bool positive, IconData icon, String label) {
      final isHoldingThis =
          _holding?.axis == axis && _holding?.positive == positive;
      final isActive =
          isHoldingThis ||
          (!enabled &&
              widget.connected &&
              _activeAxis == axis &&
              _activePositive == positive);
      final bgColor = !widget.connected
          ? colors.surfaceContainer
          : (isActive
                ? colors.primary.withValues(alpha: 0.14)
                : colors.surfaceContainerLowest);
      final fgColor = !widget.connected
          ? colors.onSurfaceVariant.withValues(alpha: 0.45)
          : colors.primary;
      final borderColor = !widget.connected
          ? colors.outlineVariant.withValues(alpha: 0.5)
          : (isActive ? colors.primary : colors.outlineVariant);

      return RawGestureDetector(
        gestures: {
          LongPressGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<LongPressGestureRecognizer>(
                () => LongPressGestureRecognizer(duration: _holdDelay),
                (instance) {
                  instance.onLongPressStart = widget.connected
                      ? (_) {
                          _startHold(axis, positive);
                        }
                      : null;
                  instance.onLongPressMoveUpdate = (details) {
                    final p = details.localPosition;
                    if (p.dx < -16 || p.dx > 88 || p.dy < -16 || p.dy > 88) {
                      _stopHold();
                    }
                  };
                  instance.onLongPressEnd = (_) {
                    _stopHold();
                  };
                  instance.onLongPressCancel = () {
                    _stopHold();
                  };
                },
              ),
        },
        child: SizedBox.square(
          dimension: 72,
          child: IconButton.filledTonal(
            tooltip: label,
            style: IconButton.styleFrom(
              animationDuration: Duration.zero,
              backgroundColor: bgColor,
              disabledBackgroundColor: bgColor,
              foregroundColor: fgColor,
              disabledForegroundColor: fgColor,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
                side: BorderSide(color: borderColor, width: isActive ? 1.6 : 1),
              ),
            ),
            onPressed: enabled ? () => _triggerSingleJog(axis, positive) : null,
            icon: Icon(icon, size: 30),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hasY)
            arrow(MachineAxis.y, true, Icons.arrow_upward_rounded, 'Move up'),
          if (hasY) const SizedBox(height: 8),
          Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (hasX)
                arrow(
                  MachineAxis.x,
                  false,
                  Icons.arrow_back_rounded,
                  'Move left',
                ),
              if (hasX) const SizedBox(width: 8),
              SizedBox.square(
                dimension: 72,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    animationDuration: Duration.zero,
                    backgroundColor: colors.error,
                    foregroundColor: colors.onError,
                    padding: EdgeInsets.zero,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(18),
                    ),
                  ),
                  onPressed: widget.onStop == null
                      ? null
                      : () {
                          _stopHold(clearActive: true);
                          HapticFeedback.heavyImpact();
                          widget.onStop!();
                        },
                  child: const Text(
                    'STOP',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      letterSpacing: 0.8,
                    ),
                  ),
                ),
              ),
              if (hasX) const SizedBox(width: 8),
              if (hasX)
                arrow(
                  MachineAxis.x,
                  true,
                  Icons.arrow_forward_rounded,
                  'Move right',
                ),
            ],
          ),
          if (hasY) const SizedBox(height: 8),
          if (hasY)
            arrow(
              MachineAxis.y,
              false,
              Icons.arrow_downward_rounded,
              'Move down',
            ),
        ],
      ),
    );
  }
}

class StepPicker extends StatelessWidget {
  const StepPicker({
    super.key,
    required this.config,
    required this.selected,
    this.dimWhenDisabled = true,
    this.onSelect,
  });

  final MachineConfig config;
  final int selected;
  final bool dimWhenDisabled;
  final ValueChanged<int>? onSelect;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      width: double.infinity,
      child: SegmentedButton<int>(
        showSelectedIcon: false,
        style: ButtonStyle(
          animationDuration: Duration.zero,
          minimumSize: const WidgetStatePropertyAll(Size(0, 56)),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 6),
          ),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          side: WidgetStatePropertyAll(
            BorderSide(color: colors.outlineVariant),
          ),
          backgroundColor: dimWhenDisabled
              ? null
              : WidgetStateProperty.resolveWith((states) {
                  if (states.contains(WidgetState.selected)) {
                    return colors.secondaryContainer;
                  }
                  return colors.surfaceContainerLowest;
                }),
          foregroundColor: dimWhenDisabled
              ? null
              : WidgetStateProperty.resolveWith((states) {
                  if (states.contains(WidgetState.selected)) {
                    return colors.onSecondaryContainer;
                  }
                  return colors.onSurface;
                }),
          textStyle: const WidgetStatePropertyAll(
            TextStyle(
              fontWeight: FontWeight.w600,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
        segments: [
          for (final (index, name) in const ['Small', 'Medium', 'Big'].indexed)
            ButtonSegment(
              value: index,
              label: Text(
                '$name\n${config.steps[index]} ${config.unit}',
                textAlign: TextAlign.center,
              ),
            ),
        ],
        selected: {selected},
        onSelectionChanged: onSelect == null
            ? null
            : (steps) {
                HapticFeedback.selectionClick();
                onSelect!(steps.single);
              },
      ),
    );
  }
}
