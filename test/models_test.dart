import 'package:flutter_test/flutter_test.dart';
import 'package:vendroid_calibration/data/models.dart';
import 'package:vendroid_calibration/data/protocol.dart';

void main() {
  final configJson = <String, Object?>{
    'unit': 'cm',
    'axes': ['y'],
    'tray_count': 2,
    'padding': 0.75,
    'limits': {'y_max': 90},
    'steps': [0.1, 0.5, 2],
    'points': {
      'pickup_floor': {'y': 2},
      'tray:1': {'y': 25.5},
    },
  };

  test('reads dynamic units, axes, steps and coordinates from the wire', () {
    final reply = decodeMessage(
      encodeMessage(MachineReply.success(7, configJson)),
    ) as MachineReply;
    final config = MachineConfig.fromJson(reply.data);
    expect(config.unit, 'cm');
    expect(config.axes, [MachineAxis.y]);
    expect(config.limits, {MachineAxis.y: 90});
    expect(config.steps, [0.1, 0.5, 2]);
    expect(config.padding, 0.75);
    expect(config.points[PointId.tray(1)]?.x, isNull);
    expect(config.points[PointId.tray(1)]?.y, 25.5);
    expect(config.points[PointId.tray(2)], isNull);
    expect(config.pointIds.map((id) => id.wire), [
      'dispense',
      'pickup_floor',
      'pickup_ceil',
      'tray:1',
      'tray:2',
    ]);
    expect(config.toJson(), configJson);
  });

  test('shares one machine-wide dispense point across trays', () {
    final config = MachineConfig.fromJson({
      ...configJson,
      'axes': ['x', 'y'],
      'limits': {'x_max': 60, 'y_max': 90},
      'points': {
        'dispense': {'x': 1, 'y': 2},
        'tray:1': {'x': 7, 'y': 20},
        'tray:2': {'x': 14, 'y': 40},
      },
    });
    expect(config.points.containsKey(PointId.pickupFloor), isFalse);
    expect(config.points[PointId.dispense]?.toJson(), {'x': 1, 'y': 2});
    expect(config.points[PointId.tray(1)]?.toJson(), {'x': 7, 'y': 20});
    expect(config.points[PointId.tray(2)]?.toJson(), {'x': 14, 'y': 40});
    expect(config.pointIds.length, 5);
    expect(PointId.parse('dispense'), PointId.dispense);
  });

  test('rejects malformed configuration and point IDs', () {
    expect(
      () => MachineConfig.fromJson({
        ...configJson,
        'steps': [1, 0, 10],
      }),
      throwsFormatException,
    );
    expect(
      () => MachineConfig.fromJson({
        ...configJson,
        'limits': <String, Object?>{},
      }),
      throwsFormatException,
    );
    expect(PointId.parse('tray:0'), isNull);
    expect(PointId.parse('tray:01'), isNull);
    expect(PointId.parse('pickup_ceil'), PointId.pickupCeiling);
  });
}
