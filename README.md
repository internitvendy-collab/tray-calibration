# Vendroid Calibration

Calibrate vending machine trays from Android 7.0 or newer. Choose a connection, select a point, move with the arrows, then save and test. No coordinates need to be typed.

## Install or build

The [release APK](build/app/outputs/flutter-apk/app-release.apk) is a release-mode build signed with the Android debug key for local testing, not for distribution. With a phone authorized for USB debugging:

```sh
adb install -r build/app/outputs/flutter-apk/app-release.apk
```

To build from source, use Flutter 3.50.3 with Dart 3.14.3 (the verified SDK), an Android SDK with Platform 37.0, and JDK 21. The USB and Bluetooth packages require Dart 3.13 or newer.

```sh
flutter pub get
flutter test
flutter build apk --release
```

## Choose a connection

The app remembers the last choice and its device settings but never connects automatically. To switch later, open **Calibrate** and tap **Change connection** (the swap icon in the top bar). USB and Bluetooth are the two real hardware links; Simulator is for practice.

### Bluetooth (ESP32)

1. Turn on Bluetooth on the phone and power the ESP32 controller.
2. Select **Bluetooth**, allow **Nearby devices** when Android asks, then tap **Scan for devices**. Select your ESP controller from the list.
3. Tap **Connect**. No PIN is needed.

The app prefers the Nordic UART Service (NUS: service `6e400001-b5a3-f393-e0a9-e50e24dcca9e`, RX `6e400002-b5a3-f393-e0a9-e50e24dcca9e`, TX `6e400003-b5a3-f393-e0a9-e50e24dcca9e`), but it is not limited to it. It also auto-detects HM-10 `FFE0/FFE1` and any service that has one writable characteristic and one notifying/indicating characteristic. Writes use response when available and fall back to without response. The app requests MTU 247 and writes up to `MTU - 3` bytes (20-byte chunks as a fallback); the ESP may reply with newline-terminated JSON or a complete JSON object. If the app connects but reports no JSON reply, the ESP firmware is not answering the protocol; check its UART service and its `get_config` reply.

On Android 11 or older, scanning also needs Location permission and Location services. The app requests the permission it needs; if scanning still finds nothing, check that Location is on.

### USB

1. Attach the controller to an Android phone that supports USB host/OTG. Use a USB data cable and an OTG adapter if needed.
2. Select **USB**, choose the controller type, then select the controller. **Measurement jig (auto)** is the default at 9600 baud and detects the jig variant on connect; the other jig variants and the **Vendroid controller** JSON profile (115200) are also available. The baud is filled from the controller type and stays editable. Serial settings are 8N1, with no flow control.
3. Tap **Connect** and allow USB access if Android asks. No PIN is needed. Jig profiles ask for a machine ID so points are stored per jig. The app retries the initial configuration read for up to five seconds after opening the serial port. The JSON controller uses UTF-8 JSON with one object per line; jig profiles use their ASCII firmware protocol.

### Simulator

1. Select **Simulator**, then tap **Connect**. Nothing is sent to hardware.
2. Follow the calibration steps below. Add trays until **Tray 3** exists, save a position for it, and run **Test > This tray** to see the sample failure.
3. Simulator points stay in memory while the app is open. They are never copied to Bluetooth or USB devices.

## Calibrate and test

1. Use **Tray settings** (gear icon) to set the number of trays and pickup padding. You can also tap **Add tray** under **Saved points** to add one tray at a time; there is no fixed tray limit in the app, and the machine confirms every change. Most machines have 8 to 10 trays.
2. Choose a point from the **Point** list or tap its row. Use **Small**, **Medium**, or **Big** to select the step size, then tap an arrow once per step. The coordinates on screen come from the machine.
3. Tap **Save position** to record the machine's current position. The app selects the next unset point. Set the pickup floor lower than the pickup ceiling.
4. Use **Go to saved** to return to a recorded point. Select a saved tray for **Test > This tray**, or use **Test > All trays** and confirm. The point list shows confirmed results and failure reasons.
5. Use **STOP** to request a stop, including while the machine is busy. If the link drops, the controls turn off; check the machine and use **Retry**, or tap **Change connection** to switch devices. Keep the area clear and use the machine's physical safety controls if needed.

Dispense, pickup floor, and pickup ceiling belong to the whole machine: the controller picks an item from a tray's X/Y position and moves it to the single `Dispense` position to dispense. Idle trays are kept in the controller's stable down position; the app does not model a separate home point.

See [NOTES.md](NOTES.md) for verification results and the physical hardware checks still required.
"# tray-calibration" 
