// Defines the supported hardware profiles and what each one can actually do.

enum MachineProfile {
  vendroidJson('vendroid_json'),
  jigAuto('jig_auto'),
  jigMeasurement('jig_measurement'),
  jigStepTest('jig_step_test'),
  jigServo('jig_servo'),
  nastaEsp32('nasta_esp32');

  const MachineProfile(this.wire);
  final String wire;

  static MachineProfile parse(String wire) => values.firstWhere(
    (profile) => profile.wire == wire,
    orElse: () => vendroidJson,
  );

  bool get isJig => switch (this) {
    jigAuto || jigMeasurement || jigStepTest || jigServo => true,
    _ => false,
  };

  bool get isLegacy => this != vendroidJson;
}

// What a hardware profile lets the app do. The adapter layer answers
// `get_config`/`save_point` itself for legacy profiles, so those flags drive
// which actions the screens offer.
class ProfileCaps {
  const ProfileCaps({
    required this.canJog,
    required this.canHome,
    required this.canSave,
    required this.canGoto,
    required this.canTest,
    required this.canStop,
    required this.canRfid,
    required this.autoHomeOnConnect,
  });

  const ProfileCaps.full()
    : this(
        canJog: true,
        canHome: true,
        canSave: true,
        canGoto: true,
        canTest: true,
        canStop: true,
        canRfid: false,
        // Auto-homing on connect moves the machine before the operator asks.
        // The jig screens expose a Home action; the D-pad works without it.
        autoHomeOnConnect: false,
      );

  static const none = ProfileCaps(
    canJog: false,
    canHome: false,
    canSave: false,
    canGoto: false,
    canTest: true,
    canStop: false,
    canRfid: false,
    autoHomeOnConnect: false,
  );

  final bool canJog;
  final bool canHome;
  final bool canSave;
  final bool canGoto;
  final bool canTest;
  final bool canStop;
  final bool canRfid;
  final bool autoHomeOnConnect;
}

extension MachineProfileInfo on MachineProfile {
  String get label => switch (this) {
    MachineProfile.vendroidJson => 'Vendroid controller',
    MachineProfile.jigAuto => 'Measurement jig',
    MachineProfile.jigMeasurement => 'Measurement jig (Tray_mesurement)',
    MachineProfile.jigStepTest => 'Measurement jig (step test)',
    MachineProfile.jigServo => 'Measurement jig (servo)',
    MachineProfile.nastaEsp32 => 'Nasta Vendy machine',
  };

  String get hint => switch (this) {
    MachineProfile.vendroidJson =>
      'Runs the app JSON protocol over BLE or USB.',
    MachineProfile.jigAuto =>
      'Classic SPP or USB; jig baud 9600; the variant is detected on connect.',
    MachineProfile.jigMeasurement =>
      'Records and teaches tray positions over SPP or USB.',
    MachineProfile.jigStepTest => 'Jog-only measurement tool over SPP or USB.',
    MachineProfile.jigServo => 'Measurement tool with a servo over SPP or USB.',
    MachineProfile.nastaEsp32 =>
      'Bluetooth Classic SPP; dispense and RFID only.',
  };

  ProfileCaps get caps {
    if (this == MachineProfile.nastaEsp32) {
      return const ProfileCaps(
        canJog: false,
        canHome: false,
        canSave: false,
        canGoto: false,
        canTest: true,
        canStop: false,
        canRfid: true,
        autoHomeOnConnect: false,
      );
    }
    if (isJig) return const ProfileCaps.full();
    return const ProfileCaps(
      canJog: true,
      canHome: false,
      canSave: true,
      canGoto: true,
      canTest: true,
      canStop: true,
      canRfid: false,
      autoHomeOnConnect: false,
    );
  }

  int get defaultBaud => isJig ? 9600 : 115200;

  int get defaultTrayCount {
    if (this == MachineProfile.nastaEsp32) return 15;
    if (isJig) return 9;
    return 8;
  }
}
