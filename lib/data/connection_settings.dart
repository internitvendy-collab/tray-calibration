// Holds the remembered connection choice and its editable device settings.

import 'profiles/machine_profile.dart';

enum ConnectionKind { simulator, usb, classic }

typedef UsbDeviceOption = ({String id, String label});
typedef SppDeviceOption = ({String id, String name, int? rssi});

class ConnectionSettings {
  const ConnectionSettings({
    this.kind,
    this.profile = MachineProfile.vendroidJson,
    this.usbDeviceId,
    this.sppDeviceId,
    this.sppDeviceName = '',
    this.baud = 115200,
    this.machineId = '',
    this.machineName = '',
    this.authPassword = '1234',
    this.compileBridgeUrl = 'http://192.168.0.100:8765',
  });

  final ConnectionKind? kind;
  final MachineProfile profile;
  final String? usbDeviceId;
  final String? sppDeviceId;
  final String sppDeviceName;
  final int baud;
  final String machineId;
  final String machineName;
  final String authPassword;
  final String compileBridgeUrl;

  ConnectionSettings copyWith({String? compileBridgeUrl}) => ConnectionSettings(
    kind: kind,
    profile: profile,
    usbDeviceId: usbDeviceId,
    sppDeviceId: sppDeviceId,
    sppDeviceName: sppDeviceName,
    baud: baud,
    machineId: machineId,
    machineName: machineName,
    authPassword: authPassword,
    compileBridgeUrl: compileBridgeUrl ?? this.compileBridgeUrl,
  );

  bool get needsMachineId =>
      profile == MachineProfile.nastaEsp32 || profile.isJig;
}
