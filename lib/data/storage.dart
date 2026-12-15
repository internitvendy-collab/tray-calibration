// Remembers the last connection settings in secure storage.

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'connection_settings.dart';
import 'profiles/machine_profile.dart';

abstract interface class ConnectionStore {
  Future<ConnectionSettings> restore();
  Future<void> remember(ConnectionSettings settings);
}

class SecureConnectionStore implements ConnectionStore {
  const SecureConnectionStore([this._storage = const FlutterSecureStorage()]);

  final FlutterSecureStorage _storage;

  @override
  Future<ConnectionSettings> restore() async {
    try {
      final [
        kind,
        profile,
        usbDevice,
        sppDevice,
        sppName,
        baud,
        machineId,
        machineName,
        auth,
        bridgeUrl,
      ] = await Future.wait([
        _storage.read(key: 'connection_kind'),
        _storage.read(key: 'profile'),
        _storage.read(key: 'usb_device'),
        _storage.read(key: 'spp_device'),
        _storage.read(key: 'spp_name'),
        _storage.read(key: 'usb_baud'),
        _storage.read(key: 'machine_id'),
        _storage.read(key: 'machine_name'),
        _storage.read(key: 'auth_password'),
        _storage.read(key: 'compile_bridge_url'),
      ]);
      return ConnectionSettings(
        // Older builds stored `ble`; migrate that choice to Classic SPP.
        kind: switch (kind) {
          'ble' => ConnectionKind.classic,
          final name => ConnectionKind.values.asNameMap()[name],
        },
        profile:
            MachineProfile.values.asNameMap()[profile] ??
            MachineProfile.vendroidJson,
        usbDeviceId: usbDevice,
        sppDeviceId: sppDevice,
        sppDeviceName: sppName ?? '',
        baud: int.tryParse(baud ?? '') ?? const ConnectionSettings().baud,
        machineId: machineId ?? '',
        machineName: machineName ?? '',
        authPassword: auth ?? '1234',
        compileBridgeUrl:
            bridgeUrl ?? const ConnectionSettings().compileBridgeUrl,
      );
    } on Exception {
      return const ConnectionSettings();
    }
  }

  @override
  Future<void> remember(ConnectionSettings settings) async {
    await Future.wait([
      _storage.write(key: 'connection_kind', value: settings.kind?.name),
      _storage.write(key: 'profile', value: settings.profile.name),
      _storage.write(key: 'usb_device', value: settings.usbDeviceId),
      _storage.write(key: 'spp_device', value: settings.sppDeviceId),
      _storage.write(key: 'spp_name', value: settings.sppDeviceName),
      _storage.write(key: 'usb_baud', value: '${settings.baud}'),
      _storage.write(key: 'machine_id', value: settings.machineId),
      _storage.write(key: 'machine_name', value: settings.machineName),
      _storage.write(key: 'auth_password', value: settings.authPassword),
      _storage.write(
        key: 'compile_bridge_url',
        value: settings.compileBridgeUrl,
      ),
    ]);
  }
}
