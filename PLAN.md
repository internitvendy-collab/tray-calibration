# Vendroid Calibration: app plan (Flutter, Android)

## 1. Goal
One job only: calibrate vending machine trays. An ordinary person with no training can
pick a point, nudge with arrows, press Save and press Test.

## 2. Connection
The user picks one on the Connect screen and can change it at any time:

| Option | Link | Use |
|---|---|---|
| Bluetooth | BLE UART to ESP32 | real controller without a cable |
| USB | OTG cable to Arduino / ESP32 | real controller plugged into the phone |
| Simulator | inside the app | try and test with no hardware |

All three use the same messages (section 6), so screens never know which one is active.
Wi-Fi is not part of this app. The device stores its own calibration and enforces limits;
simulator data is never copied to a real device. The user can change the connection from
Calibrate at any time.

## 3. Scope
In: connect, add trays without a fixed limit, set padding, move, save points, return to a saved
point, STOP, and test one or all trays.
Out: everything else (sync, backup, user entry, admin dashboard, machine software, firmware).
Do not add screens or features for anything listed as out.

## 4. Screens (2 only)
### Connect
- Connect using: Bluetooth / USB / Simulator.
- Bluetooth: choosing the link starts a scan. Nearby BLE devices are listed with name and RSSI; select the ESP controller. Android asks for Nearby devices permission (plus Location on Android 11 or older). The connection requires the Nordic UART Service.
- USB: choosing the link refreshes the serial device list. Select a device and edit the baud rate (default 115200). Android asks for USB access when connecting.
- Simulation needs no permission or hardware.
- The last choice and its device settings are remembered but never auto-connected. Calibrate has a Change connection button (swap icon).

### Calibrate
    Calibrate  [Bluetooth]             [⇄] [■] [⚙]
    Connected                                N / M saved
    ─────────────────── progress ───────────────────
    TARGET POINT                                  Saved
    Point: [ Tray 3                         v ]
    X 220 mm        Y 250 mm
    Stage map [Hide]   (saved dots, pickup band, live head)
    JOG CONTROL                        1 tap = 1 step
                       [  ▲  ]
              [  ◀  ]  [ STOP ]  [  ▶  ]
                       [  ▼  ]
    MOVE BY   ( Small 1 )  ( Medium 5 )  ( Big 20 )
    [             Save position             ]
    [ Go to saved ]              [ Test ▾ ]
    Test complete: 9 passed, 1 failed.
    SAVED POINTS                          [ Add tray ]
    [ All (12) ]  [ Unset (0) ]  [ Issues ]
     Point            X     Y    Status
     Dispense        120   400   Saved
     Pickup floor      -     5   Saved
     Pickup ceiling    -    15   Saved
     Tray 1            5    15   Tested
     Tray 2           10    15   Saved
     Tray 3           15    15   Failed

- The top bar shows the active link, a Change connection (swap) button, a STOP icon while connected (filled while busy), and Tray settings (gear).
- The status strip shows Connected / Machine busy / Disconnected, the saved-point progress bar, and "N / M saved".
- The Target point card has the Point dropdown, the machine's reported X/Y, and a collapsible Stage map. Tapping a saved marker or a saved-points row selects that point. Failed points are marked red.
- Dispense, pickup floor, pickup ceiling and every tray are all "points", set the same way.
  The user never types a coordinate.
- Dispense, pickup floor, and pickup ceiling belong to the whole machine; every tray has its own
  X/Y pickup position, and the machine brings picked items to the single Dispense position. Tray
  count is variable (8-10 is typical) with no fixed limit in the app.
- One tap moves one step. No press-and-hold, so a dropped link cannot leave a motor running.
- After Save, the next unset point is selected automatically (wrapping to the first unset point; staying on the point if everything is set).
- The Saved points card has All / Unset / Issues filters, per-row Saved/Tested/Failed status, and the failure reason on the row.
- Test menu: "This tray" or "All trays" (all asks for confirmation). The test notice area shows live progress, the final summary, or "Test stopped."
- ⚙ opens a bottom sheet for tray count and pickup padding (buffer space). The count can be stepped or typed; the machine must confirm it.
- Add tray saves the next tray count; there is no fixed maximum in the app.

## 5. Bluetooth and USB
- Neither link uses a PIN or token. Select the device and connect.
- Bluetooth prefers the Nordic UART Service (NUS: `6e400001...` / RX `6e400002...` / TX
  `6e400003...`) but is not limited to it. The app discovers all services and auto-selects HM-10
  `FFE0/FFE1` or any service that provides one writable characteristic and one
  notifying/indicating characteristic. Writes use response when available and fall back to
  without response; the notification descriptor is allowed about 350 ms to settle before the
  first command. Connect timeout is about 12 seconds.
- The app scans all named BLE devices and devices that advertise any service, so a custom ESP
  UART appears in the list. The app requests MTU 247 and writes up to `MTU - 3` bytes per write (20-on-fallback); the ESP must join chunks
  until a message boundary and reply over a notifying/indicating characteristic.
- Replies may be newline-terminated or complete JSON objects without a newline; boot text is
  ignored. The first `get_config` waits up to 8 seconds and retries while the ESP boots.
- USB lists serial ports through the phone's USB host stack, requests access, and opens the
  selected baud. Serial settings are 8N1 with no flow control. The board may restart on connect,
  so retry `get_config` for up to 5 seconds.
- Invalid, blank, malformed-UTF-8, and over-256 KiB frames are ignored. A command reply is not a
  position report.
- If BLE connects but no JSON reply arrives, the app says so explicitly; that means the ESP
  firmware is not answering the protocol, not that the link failed.

## 6. Protocol (what the real device must support)
One JSON object per message. USB: one object per line. Bluetooth: the same objects over the
chosen write/notify characteristics, split into BLE-sized chunks. LF is preferred but a complete
JSON object is accepted without it.

    request   {"id":7,"cmd":"jog","args":{"axis":"x","delta":5}}
    success   {"id":7,"ok":true,"data":{}}
    failure   {"id":7,"ok":false,"error":"LIMIT_REACHED"}
    event     {"event":"position","data":{"x":220,"y":250}}

Success replies always carry `data` (default `{}`); failure replies carry `error`. A reply
must reuse the request `id`. Unknown event names are ignored; unknown error codes are treated
as a generic machine problem.

| cmd | args | returns |
|---|---|---|
| pair | pin | token (not used by USB/Bluetooth) |
| auth | token | config (not used by USB/Bluetooth) |
| get_config | | config |
| save_settings | tray_count, padding | config |
| jog | axis, delta | |
| goto | point | |
| stop | | |
| save_point | point | config (machine records its own current position) |
| test | tray (number or "all") | |
| ping | | |

`ping` and `stop` must be answered even while the machine is busy; movement commands are
rejected with `BUSY` while busy. `stop` cancels pending motion and the active test run.

Events: `position {x,y}`, `busy {busy}`, `test_progress {tray, ok, error}`, `test_done {passed, failed}`.
Point ids: `dispense`, `pickup_floor`, `pickup_ceil`, `tray:<n>`.
Errors: `BAD_PIN`, `BAD_TOKEN`, `BUSY`, `LIMIT_REACHED`, `NOT_SET`, `HARDWARE`.

The device should report `position` and `busy` as movement starts and finishes, including after
`stop`. Test progress/done events belong to the current run; do not send late events from a
stopped or completed run. The app can buffer progress that arrives before the test reply.

### Config
    {
      "unit": "mm", "axes": ["x", "y"], "tray_count": 12, "padding": 5,
      "limits": {"x_max": 600, "y_max": 900},
      "steps": [1, 5, 20],
      "points": {
        "dispense": {"x": 120, "y": 400},
        "pickup_floor": {"y": 20},
        "pickup_ceil": {"y": 300},
        "tray:1": {"x": 40, "y": 250},
        "tray:2": {"x": 80, "y": 250}
      }
    }
A missing point means "not set". Numbers are examples; real units, limits and step sizes
come from the device and are never hard-coded. Show arrows only for the listed axes.

- `unit` must be non-empty; `tray_count` at least 1; `padding` finite and at least 0.
- `axes` may be x, x+y, or y only; only listed axes get arrows.
- `steps` must be exactly three positive numbers (Small, Medium, Big order).
- `limits` must contain `x_max`/`y_max` for every advertised axis.
- Pickup points (`pickup_floor`, `pickup_ceil`) need only `y`; `dispense` and trays need every advertised axis.
- `save_point` and `save_settings` return the updated config. After a tray-count reduction,
  the device should drop points for removed trays; the app also ignores out-of-range points.

## 7. Project structure
    lib/
      main.dart               app entry, lifecycle wiring, theme
      data/
        models.dart           PointId, Position, MachineConfig, JSON parsing
        protocol.dart         command and message names, encode/decode (only place)
        machine_client.dart   request/reply, events, heartbeat; works on any MachineLink
        simulator.dart        fake device logic (pure Dart)
        simulator_activity.dart  cancellable simulated motion and tests
        storage.dart          last connection settings (secure storage)
        connection_settings.dart  link kind, device IDs, baud
        ble_permissions.dart  Android Bluetooth permissions
        ble_scanner.dart      nearby BLE device discovery
        links/
          machine_link.dart     abstract: connect, disconnect, send, incoming messages
          simulator_link.dart   in-app fake device
          ble_link.dart         BLE UART (NUS, HM-10 or any write/notify pair)
          ble_endpoints.dart    pure BLE UART service/characteristic selection
          usb_link.dart         USB serial
          line_frames.dart      LF or complete-object framing, UTF-8, BLE chunking
      state/
        session.dart          ChangeNotifier: status, config, position, busy
        session_connection.dart  connect, retry, link loss
        session_calibration.dart select, jog, save, settings, Add tray
        session_testing.dart  test run tracking and per-tray results
        session_messages.dart plain-language error messages
      screens/
        connect_screen.dart
        calibrate_screen.dart
      widgets/
        material.dart         Material export wrapper
        dpad.dart             arrows, STOP, step picker
        point_table.dart      point rows and status pills
        settings_sheet.dart   tray count and padding
        test_menu.dart        This tray / All trays
        stage_preview.dart    coordinate map
        notice.dart           inline status/error banners
        surface_card.dart     shared card, section label, status pill
        usb_fields.dart       USB device list and baud
        ble_fields.dart       BLE device list and scan
    test/                     models, protocol, simulator, client, session, links, screens
    integration_test/
      sim_walkthrough_test.dart  on-device Simulator walkthrough (35 steps, 8 to 10 trays)

Dependencies: `flutter_reactive_ble`, `permission_handler`, `flutter_secure_storage`,
`skio_usb_serial`; dev dependency `integration_test` (SDK) for on-device runs.
Screens call `Session`; only `Session` (and its parts) calls `MachineClient`; only links touch
hardware APIs. `main.dart` wires links and handles app lifecycle.

## 8. Behaviour rules
- Arrows, Save, Go to saved, Test and ⚙ require a connected, foreground app with an open link
  and no busy state. STOP stays enabled while connected, even while busy; the app-bar stop icon
  is always shown while connected and fills while busy. Short jogs delay the busy chrome by
  about 300 ms so the controls do not flash on every step.
- Show only the position reported by the machine. Command replies never set the position.
- Show "Saved" or "Tested" only after the machine confirms it; failures come from test events,
  never from guessing.
- After Save, select the next unset point automatically (or stay if all points are set).
- One test run at a time. The app tracks the run because events have no run id; progress that
  arrives before the reply is buffered, and events from a stopped/finished run are ignored.
- Ping every 10 s; no reply for 25 s means disconnected, with a banner and Retry. A command whose
  reply times out or is unreadable is treated as a lost link, with a best-effort stop.
- Send `stop` when the app goes to the background or loses focus (first non-resumed state).
- The machine must also stop all movement if the connection or heartbeat drops, even if a USB or
  BLE board stays powered.
- Pickup floor must be lower than ceiling.
- Tray count, padding, save results, and tests only change after the machine confirms them.
- Errors are shown as plain sentences, never raw codes.

## 9. Phases
| # | Build | Done when | Current status |
|---|---|---|---|
| 1 | Project, models, protocol, simulator | model and protocol tests pass | Implemented |
| 2 | Links (simulator, Bluetooth), client, session, Connect | connects, switches and reconnects | Implemented |
| 3 | Calibrate screen, settings sheet, Add tray | points can be set and trays added | Implemented |
| 4 | Test one / all | progress and failures are shown per tray | Implemented |
| 5 | USB link | device list and baud work; message framing has tests | Implemented |
| 6 | Safety check, release APK | app-side section 8 behaviour verified; APK installs on a real phone | App-side behaviour verified on device; release build produced (debug-signed); real-hardware safety still pending |

Simulator details:

- Sample device config: unit `mm`, limits x 600 / y 900, steps 1/5/20, padding 5, one tray.
- Tray 3 fails its test on purpose; unset trays also fail during an all-tray run.
- Each saved tray point is tested and returned to at that tray's own X/Y position, while
  dispensing uses the single machine-wide `dispense` point. The on-device walkthrough starts with
  8 trays, saves dispense/floor/ceiling and each tray at a different X, then adds trays to 10.
- Simulated motion is about 140 ms per step and tests are about 450 ms per tray by default; the
  on-device walkthrough uses slower timings so each step is visible.
- State is memory-only and starts at one tray; Add tray grows it. Simulator points are never
  copied to a real device, and no real data is copied into the Simulator.

Verification coverage:

- `test/` covers models, protocol, simulator, machine client, line framing, BLE endpoint
  selection, BLE/USB links, session, and screens.
- `integration_test/sim_walkthrough_test.dart` drives the full Simulator flow on a phone
  (Connect to reconnect, 35 steps, 8 trays grown to 10) and prints each step.
- Core logic tests, the host widget tests, and the on-device Simulator walkthrough were run. Real Bluetooth, USB,
  motor, limit-switch, and emergency-stop behaviour still needs the hardware checks recorded
  in `NOTES.md`.
- Bluetooth and USB host permissions/features are declared in
  `android/app/src/main/AndroidManifest.xml`.

## 10. Confirm with the hardware team (assumptions)
1. Movement is X and Y only; Y increases upward.
2. Pickup floor and ceiling are Y positions; padding is a distance.
3. Dispense, pickup floor, and pickup ceiling are one per machine; each tray has its own X/Y
   pickup position. The machine picks from a tray and moves to the single `dispense` position to
   dispense. Idle trays are kept in the controller's stable down position; the app does not model a
   separate home point.
4. The real device (firmware or machine software) implements section 6. If it already has
   its own commands, translate them inside its link and leave the screens unchanged.
5. The Simulator's numbers are sample device values (`mm`, 600/900 limits, 1/5/20 steps), not
   app defaults. Screens and links always take these values from the connected device.
