// Defines the connection failure a link can report to the client.
abstract interface class MachineLink {
  Stream<String> get incoming;
  Future<void> connect();
  Future<void> send(String message);
  Future<void> disconnect();
}

enum LinkIssue implements Exception {
  disconnected,
  timeout,
  usbNotFound,
  usbAccessDenied,
  usbBusy,
  bluetoothUnsupported,
  bluetoothPermission,
  bluetoothDisabled,
  bluetoothLocationDisabled,
  bluetoothNotFound,
  bluetoothConnectFailed,
}
