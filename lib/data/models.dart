// Represents the machine's configuration, point IDs, and reported positions.

typedef JsonMap = Map<String, Object?>;

enum MachineAxis { x, y }

class PointId {
  const PointId._(this.wire, [this.tray]);

  factory PointId.tray(int number) => PointId._('tray:$number', number);

  static const dispense = PointId._('dispense');
  static const pickupFloor = PointId._('pickup_floor');
  static const pickupCeiling = PointId._('pickup_ceil');

  final String wire;
  final int? tray;

  bool get isPickup => this == pickupFloor || this == pickupCeiling;

  static PointId? parse(String wire) {
    switch (wire) {
      case 'dispense':
        return dispense;
      case 'pickup_floor':
        return pickupFloor;
      case 'pickup_ceil':
        return pickupCeiling;
    }
    const prefix = 'tray:';
    if (!wire.startsWith(prefix)) return null;
    final number = int.tryParse(wire.substring(prefix.length));
    if (number == null || number <= 0 || 'tray:$number' != wire) return null;
    return PointId.tray(number);
  }

  @override
  bool operator ==(Object other) => other is PointId && other.wire == wire;

  @override
  int get hashCode => wire.hashCode;
}

class Position {
  const Position({this.x, this.y});

  factory Position.fromJson(JsonMap json) => Position(
    x: json['x'] == null ? null : _finiteNumber(json['x']),
    y: json['y'] == null ? null : _finiteNumber(json['y']),
  );

  final num? x;
  final num? y;

  num? operator [](MachineAxis axis) => axis == MachineAxis.x ? x : y;

  JsonMap toJson() => {if (x != null) 'x': x, if (y != null) 'y': y};
}

class MachineConfig {
  MachineConfig({
    required this.unit,
    required Iterable<MachineAxis> axes,
    required this.trayCount,
    required this.padding,
    required Map<MachineAxis, num> limits,
    required Iterable<num> steps,
    required Map<PointId, Position> points,
  }) : axes = List.unmodifiable(axes),
       limits = Map.unmodifiable(limits),
       steps = List.unmodifiable(steps),
       points = Map.unmodifiable(points);

  factory MachineConfig.fromJson(JsonMap json) {
    if (json
        case {
          'unit': final String unit,
          'axes': final List<Object?> rawAxes,
          'tray_count': final int count,
          'padding': final num padding,
          'limits': final JsonMap rawLimits,
          'steps': final List<Object?> rawSteps,
          'points': final JsonMap rawPoints,
        }
        when unit.isNotEmpty && count > 0 && padding.isFinite && padding >= 0) {
      final axes = rawAxes.map((value) {
        return switch (value) {
          'x' => MachineAxis.x,
          'y' => MachineAxis.y,
          _ => throw const FormatException('Unsupported axis'),
        };
      }).toList();
      final steps = rawSteps.map(_finiteNumber).toList();
      if (axes.isEmpty ||
          axes.toSet().length != axes.length ||
          steps.length != 3 ||
          steps.any((step) => step <= 0)) {
        throw const FormatException('Invalid axes or steps');
      }

      final limits = {
        for (final axis in axes)
          axis: _finiteNumber(rawLimits['${axis.name}_max']),
      };
      if (limits.values.any((limit) => limit < 0)) {
        throw const FormatException('Invalid movement limit');
      }
      final points = <PointId, Position>{};
      for (final MapEntry(key: wire, value: value) in rawPoints.entries) {
        final point = PointId.parse(wire);
        if (point == null || (point.tray ?? 0) > count) continue;
        if (value is! JsonMap) throw const FormatException('Invalid point');
        final position = Position.fromJson(value);
        final requiredAxes = point.isPickup ? const [MachineAxis.y] : axes;
        if (requiredAxes.any((axis) => position[axis] == null)) {
          throw const FormatException('Incomplete point');
        }
        points[point] = position;
      }
      return MachineConfig(
        unit: unit,
        axes: axes,
        trayCount: count,
        padding: padding,
        limits: limits,
        steps: steps,
        points: points,
      );
    }
    throw const FormatException('Invalid machine configuration');
  }

  final String unit;
  final List<MachineAxis> axes;
  final int trayCount;
  final num padding;
  final Map<MachineAxis, num> limits;
  final List<num> steps;
  final Map<PointId, Position> points;

  Iterable<PointId> get pointIds sync* {
    yield PointId.dispense;
    yield PointId.pickupFloor;
    yield PointId.pickupCeiling;
    for (var number = 1; number <= trayCount; number++) {
      yield PointId.tray(number);
    }
  }

  JsonMap toJson() => {
    'unit': unit,
    'axes': [for (final axis in axes) axis.name],
    'tray_count': trayCount,
    'padding': padding,
    'limits': {
      for (final axis in limits.keys) '${axis.name}_max': limits[axis],
    },
    'steps': steps,
    'points': {
      for (final entry in points.entries) entry.key.wire: entry.value.toJson(),
    },
  };
}

num _finiteNumber(Object? value) {
  if (value is num && value.isFinite) return value;
  throw const FormatException('Expected a finite number');
}
