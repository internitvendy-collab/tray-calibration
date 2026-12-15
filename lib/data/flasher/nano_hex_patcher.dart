// Patches calibrated tray and door coordinates directly into the bundled
// pre-compiled Nano dispenser HEX binary so Android devices can flash offline.

import 'dart:convert';

import '../calibration_store.dart';
import '../models.dart';
import 'intel_hex.dart';

class NanoHexMeta {
  const NanoHexMeta({
    required this.trayPositionsOffset,
    required this.doorXOffset,
    required this.doorYOffset,
    required this.traySlots,
  });

  factory NanoHexMeta.fromJson(Map<String, Object?> json) {
    final trayPositionsOffset = json['trayPositionsOffset'];
    final doorXOffset = json['doorXOffset'];
    final doorYOffset = json['doorYOffset'];
    final traySlots = json['traySlots'];
    if (trayPositionsOffset is! int ||
        doorXOffset is! int ||
        doorYOffset is! int ||
        traySlots is! int) {
      throw const FormatException('Invalid Nano HEX metadata');
    }
    return NanoHexMeta(
      trayPositionsOffset: trayPositionsOffset,
      doorXOffset: doorXOffset,
      doorYOffset: doorYOffset,
      traySlots: traySlots,
    );
  }

  factory NanoHexMeta.fromJsonString(String raw) =>
      NanoHexMeta.fromJson(jsonDecode(raw) as Map<String, Object?>);

  final int trayPositionsOffset;
  final int doorXOffset;
  final int doorYOffset;
  final int traySlots;
}

IntelHexImage patchNanoCalibrationHex({
  required String templateHex,
  required NanoHexMeta meta,
  required MachineRecord record,
}) {
  final image = IntelHexImage.parse(templateHex);

  // Guard against mismatched template assets before touching flash bytes.
  if (image.readInt32Le(meta.doorXOffset) != 202 ||
      image.readInt32Le(meta.doorYOffset) != 452 ||
      image.readInt32Le(meta.trayPositionsOffset) != 0 ||
      image.readInt32Le(meta.trayPositionsOffset + 4) != 0) {
    throw const FormatException(
      'Bundled Nano HEX template does not match its metadata offsets.',
    );
  }

  final dispense = record.points[PointId.dispense];
  // With no dispense point, keep the stock door position. Writing -1 would
  // make the Nano drive the door axis to its negative limit on every dispense.
  if (dispense != null) {
    image.writeInt32Le(meta.doorXOffset, dispense.x?.round() ?? 202);
    image.writeInt32Le(meta.doorYOffset, dispense.y?.round() ?? 452);
  }

  // Slot 0 stays {0, 0}; slots 1..15 store calibrated positions or {-1, -1}.
  for (var tray = 1; tray < meta.traySlots; tray++) {
    final slotOffset = meta.trayPositionsOffset + tray * 8;
    final point = record.points[PointId.tray(tray)];
    image.writeInt32Le(slotOffset, point?.x?.round() ?? -1);
    image.writeInt32Le(slotOffset + 4, point?.y?.round() ?? -1);
  }

  return image;
}
