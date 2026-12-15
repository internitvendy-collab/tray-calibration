# Vendroid Calibration — সিস্টেম আর্কিটেকচার ও ফাংশন কল ট্রি

এই ডকুমেন্টে পুরো `lib/` কোডবেস বিশ্লেষণ করে **কোন ফাইল থেকে কোন ফাইলে কল যাচ্ছে**, **কোন ফাংশনের কাজ কী**, এবং **পুরো অ্যাপের ডেটা ও সেফটি প্রবাহ (End-to-End Flow)** ট্রি আকারে ও বাংলা ব্যাখ্যাসহ সাজানো হয়েছে।

---

## ১. ৪-স্তরের সিস্টেম আর্কিটেকচার (Layer Map)

অ্যাপটি কঠোরভাবে ৪টি আলাদা স্তরে বিভক্ত। ওপরের স্তর কখনো নিচের স্তরকে এড়িয়ে হার্ডওয়্যারে কথা বলে না:

```
┌─────────────────────────────────────────────────────────────────────┐
│ স্তর ১: UI (Screens & Widgets)                                      │
│  main.dart ─▶ ConnectScreen / CalibrateScreen ─▶ widgets/*         │
│  (শুধুমাত্র Session-এর মেথড কল করে ও ChangeNotifier শোনে)          │
└───────────────────────────────┬─────────────────────────────────────┘
                                │
                                ▼
┌─────────────────────────────────────────────────────────────────────┐
│ স্তর ২: State Management (lib/state/)                               │
│  Session (ChangeNotifier)                                           │
│   ├─ session_connection.dart  (কানেক্ট, হার্টবিট লস, ক্লোজ)         │
│   ├─ session_calibration.dart (jog, stop, savePoint, goTo, settings)│
│   ├─ session_testing.dart     (testSelectedTray, testAllTrays)      │
│   └─ session_messages.dart    (raw error → বাংলা/সহজ ইংরেজি বার্তা) │
└───────────────────────────────┬─────────────────────────────────────┘
                                │
                                ▼
┌─────────────────────────────────────────────────────────────────────┐
│ স্তর ৩: Client, Protocol & Models (lib/data/)                       │
│  MachineClient (ID ম্যাচিং, ৫s টাইমআউট, ২s ping, ৫s silence লস)     │
│  protocol.dart (encodeMessage / decodeMessage — একমাত্র JSON জায়গা) │
│  models.dart   (PointId, Position, MachineConfig)                   │
│  storage.dart  (SecureConnectionStore — শেষ কানেকশন সেভ)           │
└───────────────────────────────┬─────────────────────────────────────┘
                                │
                                ▼
┌─────────────────────────────────────────────────────────────────────┐
│ স্তর ৪: Hardware & Simulator Links (lib/data/links/)                │
│  MachineLink (অ্যাবস্ট্রাক্ট ইন্টারফেস)                             │
│   ├─ BleLink       ─▶ ble_permissions.dart + FlutterReactiveBle     │
│   ├─ UsbLink       ─▶ UsbSerialPort (OTG 8N1) + line_frames.dart    │
│   └─ SimulatorLink ─▶ Simulator + _SimulatorActivity                │
└─────────────────────────────────────────────────────────────────────┘
```

```mermaid
flowchart TD
    Main["main.dart: main() & CalibrationApp"] --> Store["storage.dart: SecureConnectionStore"]
    Main --> Session["state/session.dart: Session"]
    Main --> Connect["screens/connect_screen.dart: ConnectScreen"]
    Main --> Calibrate["screens/calibrate_screen.dart: CalibrateScreen"]

    Connect --> BleFields["widgets/ble_fields.dart"]
    Connect --> UsbFields["widgets/usb_fields.dart"]
    Calibrate --> Stage["widgets/stage_preview.dart"]
    Calibrate --> Dpad["widgets/dpad.dart"]
    Calibrate --> TestMenu["widgets/test_menu.dart"]
    Calibrate --> Settings["widgets/settings_sheet.dart"]
    Calibrate --> Table["widgets/point_table.dart"]

    Session --> Client["data/machine_client.dart: MachineClient"]
    Client --> Protocol["data/protocol.dart"]
    Client --> Link["data/links/machine_link.dart: MachineLink"]

    Link --> BleLink["data/links/ble_link.dart: BleLink"]
    Link --> UsbLink["data/links/usb_link.dart: UsbLink"]
    Link --> SimLink["data/links/simulator_link.dart: SimulatorLink"]

    BleLink --> BlePerm["data/ble_permissions.dart"]
    BleLink --> Frames["data/links/line_frames.dart"]
    UsbLink --> Frames
    SimLink --> Sim["data/simulator.dart: Simulator"]
```

---

## ২. সম্পূর্ণ ফোল্ডার ও ফাইল ট্রি (`lib/`)

```text
lib/
├── main.dart                          # অ্যাপ এন্ট্রি, থিম, লাইফসাইকেল লিসেনার ও স্ক্রিন সুইচার
├── screens/
│   ├── connect_screen.dart            # Bluetooth / USB / Simulator বাছাই ও Connect ফর্ম
│   └── calibrate_screen.dart          # মূল ক্যালিব্রেশন ওয়ার্কস্পেস (স্ট্যাটাস, ম্যাপ, জগ, তালিকা)
├── widgets/
│   ├── material.dart                  # Flutter Material উইজেট রি-এক্সপোর্ট
│   ├── surface_card.dart              # SurfaceCard, SectionEyebrow, StatusPill (শেয়ার্ড UI)
│   ├── notice.dart                    # তথ্য/এরর ব্যানার ও প্রোগ্রেস বার
│   ├── ble_fields.dart                # BLE ডিভাইস ড্রপডাউন ও Scan বাটন
│   ├── usb_fields.dart                # USB ডিভাইস ড্রপডাউন, Refresh ও Baud rate ইনপুট
│   ├── stage_preview.dart             # ইন্টারঅ্যাক্টিভ ২ডি/১ডি স্টেজ ম্যাপ ও লাইভ হেড রেটিক্যাল
│   ├── dpad.dart                      # ৪-দিকের তীর (ট্যাপ + ক্লোজড-লুপ হোল্ড), STOP, StepPicker
│   ├── test_menu.dart                 # This tray / All trays মেনু ও কনফার্মেশন ডায়ালগ
│   ├── settings_sheet.dart            # Tray settings বটম শিট (ট্রে সংখ্যা ও পিকআপ প্যাডিং)
│   └── point_table.dart               # পয়েন্টের তালিকা, স্ট্যাটাস ব্যাজ ও ফেইলিওর কারণ
├── state/
│   ├── session.dart                   # মূল ChangeNotifier (স্ক্যান, ইভেন্ট, স্টেট হোল্ডার)
│   ├── session_connection.dart        # part of session.dart: কানেক্ট, রিকানেক্ট, লিংক লস হ্যান্ডলার
│   ├── session_calibration.dart       # part of session.dart: jog, stop, savePosition, goTo, addTray
│   ├── session_testing.dart           # part of session.dart: single/all tray test ট্র্যাকিং
│   └── session_messages.dart          # এরর কোড/এক্সসেপশন থেকে ইউজার-বান্ধব বাক্য তৈরি
└── data/
    ├── models.dart                    # PointId, Position, MachineConfig ও JSON পার্সিং
    ├── protocol.dart                  # Command/Event/Error enum এবং encodeMessage/decodeMessage
    ├── connection_settings.dart       # ConnectionKind, UsbDeviceOption, BleDeviceOption, ConnectionSettings
    ├── storage.dart                   # SecureConnectionStore (শেষ কানেকশন সেটিংস সেভ/লোড)
    ├── machine_client.dart            # রিকোয়েস্ট-রিপ্লাই ম্যাচিং, হার্টবিট (ping), সাইলেন্স টাইমার
    ├── ble_permissions.dart           # Android BLE পারমিশন (API 31+ ও API <=30 Location ফলব্যাক)
    ├── ble_scanner.dart               # আশেপাশের BLE ডিভাইস স্ক্যান ও নামবিহীন বীকন ফিল্টার
    ├── simulator.dart                 # ইন-অ্যাপ ভার্চুয়াল মেশিন কন্ট্রোলার
    ├── simulator_activity.dart        # part of simulator.dart: simulated move ও tray test টাইমার
    └── links/
        ├── machine_link.dart          # MachineLink ইন্টারফেস ও LinkIssue enum
        ├── line_frames.dart           # UTF-8 LF-টার্মিনেটেড লাইন ফ্রেমিং ও ২০-বাইট BLE চাংকিং
        ├── ble_link.dart              # BLE UART (NUS) লিংক ও সিরিয়ালাইজড রাইট কিউ
        ├── usb_link.dart              # USB OTG সিরিয়াল লিংক (8N1)
        └── simulator_link.dart        # Simulator-কে MachineLink-এ রূপান্তরকারী অ্যাডাপ্টার
```

---

## ৩. End-to-End ফাংশন কল ট্রি (কোন ফাংশন কোথায় যায়)

### প্রবাহ ১: অ্যাপ চালু হওয়া (App Boot & Screen Routing)

```text
main()  [lib/main.dart]
├── SecureConnectionStore.restore()  [lib/data/storage.dart]
│   └── সংরক্ষিত শেষ ConnectionKind, BLE/USB ID, baud পড়ে আনে
├── Session(...) তৈরি করে  [lib/state/session.dart]
│   └── createLink ফ্যাক্টরি সেট করে (SimulatorLink / BleLink / UsbLink)
└── CalibrationApp.build()  [lib/main.dart]
    ├── AppLifecycleListener._setLifecycle()  ← অ্যাপ background হলে Session.setForeground(false)
    └── ListenableBuilder(session)
        ├── session.config == null ─▶ ConnectScreen  [lib/screens/connect_screen.dart]
        └── session.config != null ─▶ CalibrateScreen [lib/screens/calibrate_screen.dart]
```

### প্রবাহ ২: কানেক্ট করা (Bluetooth / USB / Simulator)

```text
ConnectScreen._connect()  [lib/screens/connect_screen.dart]
└── Session.connect(settings)  [lib/state/session.dart]
    └── _SessionConnection._connect(settings)  [lib/state/session_connection.dart]
        ├── Session.stopBleScan()
        ├── createLink(settings) ─▶ BleLink / UsbLink / SimulatorLink
        ├── MachineClient(link) তৈরি ও client.events / client.losses শোনা শুরু
        ├── SecureConnectionStore.remember(settings)
        ├── MachineClient.connect()  [lib/data/machine_client.dart]
        │   ├── _link.incoming.listen(_receive)
        │   └── _link.connect()
        │       ├── [BLE] ReactiveBleUart.connect() ─▶ ensureBleReady() ─▶ connectToDevice ─▶ NUS RX/TX সাবস্ক্রাইব
        │       ├── [USB] UsbLink.connect() ─▶ UsbSerialPort.list() ─▶ requestAccess() ─▶ open(baud)
        │       └── [SIM] SimulatorLink.connect() ─▶ Simulator.open()
        ├── MachineClient.request(MachineCommand.getConfig, retryOnBoot: !simulator)
        │   └── USB/BLE-তে প্রতি ৭৫০ms-এ পুনঃচেষ্টা (সর্বোচ্চ ৫s) ─▶ MachineConfig.fromJson(data)
        ├── CalibrationActions._loadConfig(config)  [lib/state/session_calibration.dart]
        └── MachineClient.startHeartbeat()  [lib/data/machine_client.dart]
            └── প্রতি ২s-এ ping; ৫s কোনো উত্তর না পেলে _loseConnection()
```

### প্রবাহ ৩: D-pad জকিং (Single Tap ও Hold-to-Step) ও লাইভ স্টেজ আপডেট

```text
ব্যবহারকারী D-pad তীর চাপলেন  [lib/widgets/dpad.dart]
├── দ্রুত ট্যাপ (<350ms): IconButton.onPressed ─▶ _DpadState._triggerSingleJog(axis, positive)
└── ধরে রাখলে (>=350ms): RawGestureDetector ─▶ _DpadState._startHold()
    │   (পরের ধাপ শুধু তখনই যায় যখন widget.onJog আবার non-null হয়, অর্থাৎ আগের ধাপ শেষ)
    ▼
CalibrationActions.jog(axis, positive)  [lib/state/session_calibration.dart]
└── CalibrationActions._operate(MachineCommand.jog, {'axis', 'delta'})
    ├── _commandPending = true; _notify()  ← UI-তে Dpad/Save সাময়িকভাবে লক (onPressed = null)
    └── MachineClient.request(MachineCommand.jog)  [lib/data/machine_client.dart]
        └── encodeMessage() ─▶ _link.send()
            ├── [BLE] BleLink.send() ─▶ _writeChain কিউ ─▶ chunkBytes(20B) ─▶ _uart.write()
            ├── [USB] UsbLink.send() ─▶ encodeLineFrame() ─▶ port.write()
            └── [SIM] SimulatorLink.send() ─▶ SimulatorConnection._jog() ─▶ _SimulatorActivity.move()
                                                                                │
ফিরে আসা ইভেন্ট প্রবাহ (Controller ─▶ App):                                      ▼
কন্ট্রোলার পাঠায় {"event":"busy","data":{"busy":true/false}} ও {"event":"position",...}
└── decodeLineFrames() ─▶ MachineClient._receive() ─▶ decodeMessage()
    └── Session._onEvent(event)  [lib/state/session.dart]
        ├── Position.fromJson(data) ─▶ _position আপডেট ─▶ _notify()
        │   ├── CalibrateScreen কোঅর্ডিনেট টেক্সট আপডেট
        │   └── StagePreview / _StagePainter.paint() লাইভ হেড রেটিক্যাল সরায়
        └── busy: false ─▶ _deviceBusy = false ─▶ _notify()
            └── _DpadState.didUpdateWidget() ─▶ আঙুল ধরে রাখলে ৪৫ms পর পরের ধাপ পাঠায়
```

### প্রবাহ ৪: পজিশন সেভ, Pickup ক্রম যাচাই ও টেস্ট

```text
১) Save position:
CalibrateScreen ─▶ CalibrationActions.savePosition()  [lib/state/session_calibration.dart]
├── Y চেক: Pickup floor < Pickup ceiling না হলে লোকাল এরর দেয়, কমান্ড পাঠায় না
└── _operate(MachineCommand.savePoint, {'point': point.wire})
    └── রিপ্লাই পেলে: _loadConfig(updated) ─▶ পরের সেভ না হওয়া পয়েন্ট অটো-সিলেক্ট ─▶ PointTable ও StagePreview আপডেট

২) Test (This tray / All trays):
TestMenu ─▶ (All trays হলে AlertDialog কনফার্ম) ─▶ TrayTesting.testSelectedTray() / testAllTrays()
└── _startTest(tray)  [lib/state/session_testing.dart]
    └── _operate(MachineCommand.test, {'tray': tray ?? 'all'})
        └── _onTestEvent(event)
            ├── testProgress ─▶ _trayResults[number] = TrayResult(passed, failure)
            └── testDone     ─▶ _testSummary = 'Test complete: X passed, Y failed.'
```

### প্রবাহ ৫: সেফটি, STOP ও ব্যাকগ্রাউন্ড সুরক্ষা

```text
সুরক্ষা ট্রিগার ১: AppBar/Dpad-এর STOP বাটন
└── CalibrationActions.stop() ─▶ client.request(MachineCommand.stop, timeout: 2s)
    └── ২s-এ STOP কনফার্ম না করলে _linkLost() ─▶ সব কন্ট্রোল নিষ্ক্রিয় + এরর ব্যানার

সুরক্ষা ট্রিগার ২: ফোন লক বা অ্যাপ background-এ যাওয়া
└── _CalibrationAppState._setLifecycle() ─▶ Session.setForeground(false)
    └── connected থাকলে সাথে সাথে stop() পাঠায় এবং কন্ট্রোল ব্লক করে

সুরক্ষা ট্রিগার ৩: লিংক বা হার্টবিট লস
└── MachineClient._silenceTimer (৫s) বা স্ট্রিম বন্ধ ─▶ _loseConnection()
    └── _SessionConnection._linkLost() ─▶ ডিসকানেক্ট, ব্যানার ও Retry বাটন দেখায়
```

---

## ৪. ফাইলভিত্তিক ও ফাংশনভিত্তিক পূর্ণাঙ্গ বিবরণ (বাংলা ব্যাখ্যাসহ)

### স্তর ১: এন্ট্রি পয়েন্ট, স্ক্রিন ও উইজেট (`lib/`)

#### ৪.১ [`lib/main.dart`](file:///E:/Vendy%20Intern/vendroid_calibration/lib/main.dart)
অ্যাপ চালু করা, Material 3 থিম কনফিগার করা, অ্যাপ লাইফসাইকেল (background গেলে STOP) এবং `ConnectScreen` ও `CalibrateScreen`-এর মধ্যে সুইচ করা।

- **অ্যাপ শুরু করার আগে স্টোরেজ থেকে সেটিংস পড়ে, `Simulator` ও `Session` তৈরি করে এবং `CalibrationApp` চালু করে**
  `Future<void> main()`
- **অ্যাপের লাইফসাইকেল লিসেনার তৈরি করে ও ফোরগ্রাউন্ড অবস্থা সেট করে**
  `_CalibrationAppState.initState()`
- **অ্যাপ ব্যাকগ্রাউন্ড/পজ অবস্থায় গেলে `Session.setForeground(false)` কল করে মেশিন থামানোর নির্দেশ পাঠায়**
  `_CalibrationAppState._setLifecycle(AppLifecycleState state)`
- **লাইফসাইকেল লিসেনার মেমরি থেকে মুক্ত করে**
  `_CalibrationAppState.dispose()`
- **Material 3 লাইট থিম, `56dp` বাটন রুল ও `session.config` অনুযায়ী স্ক্রিন বাছাই করে**
  `_CalibrationAppState.build(BuildContext context)`

---

#### ৪.২ [`lib/screens/connect_screen.dart`](file:///E:/Vendy%20Intern/vendroid_calibration/lib/screens/connect_screen.dart)
ব্যবহারকারীকে Bluetooth, USB বা Simulator বেছে নিয়ে কানেক্ট করার UI।

- **ফর্মের বর্তমান মান (পছন্দ, BLE/USB আইডি, baud rate) দিয়ে একটি `ConnectionSettings` অবজেক্ট বানায়**
  `_ConnectScreenState._settings` (getter)
- **আগের সংরক্ষিত পছন্দ Bluetooth বা USB হলে স্ক্রিন খোলার সাথে সাথে স্ক্যান/রিফ্রেশ শুরু করে**
  `_ConnectScreenState.initState()`
- **ফর্ম ভ্যালিডেট করে কিবোর্ড বন্ধ করে এবং `session.connect(_settings)` চালায়**
  `Future<void> _ConnectScreenState._connect()`
- **নতুন কানেকশন ধরন বেছে নিলে পুরোনো এরর মুছে BLE স্ক্যান বা USB রিফ্রেশ শুরু/বন্ধ করে**
  `void _ConnectScreenState._choose(ConnectionKind? choice)`
- **তালিকা থেকে BLE ডিভাইস বেছে নিলে স্ক্যান থামায় ও আইডি-নাম স্টেটে সেট করে**
  `void _ConnectScreenState._selectBleDevice(BleDeviceOption device)`
- **স্ক্রিন বন্ধ হলে BLE স্ক্যান ও টেক্সট কন্ট্রোলার পরিষ্কার করে**
  `void _ConnectScreenState.dispose()`
- **Connect স্ক্রিনের হেডার, `_LinkOptionCard` (BLE/USB/SIM), লিংক-ভিত্তিক ফিল্ড ও Connect বাটন আঁকে**
  `Widget _ConnectScreenState.build(BuildContext context)`
- **তিনটি কানেকশন কার্ডের (Bluetooth, USB, Simulator) একক ট্যাপযোগ্য কার্ড রেন্ডার করে**
  `_LinkOptionCard.build(BuildContext context)`

---

#### ৪.৩ [`lib/screens/calibrate_screen.dart`](file:///E:/Vendy%20Intern/vendroid_calibration/lib/screens/calibrate_screen.dart)
মূল ক্যালিব্রেশন স্ক্রিন: কানেকশন স্ট্যাটাস, স্টেজ ম্যাপ, ডিপ্যাড, অ্যাকশন বাটন ও পয়েন্ট তালিকা।

- **`session` লিসেনার যুক্ত করে ও প্রাথমিক busy অবস্থা সিঙ্ক করে**
  `_CalibrateScreenState.initState()`
- **উইজেট আপডেট হলে নতুন `session`-এ লিসেনার বদলে দেয়**
  `_CalibrateScreenState.didUpdateWidget(...)`
- **ডিসপোজের সময় `_busyTimer` ও `session` লিসেনার সরায়**
  `_CalibrateScreenState.dispose()`
- **১৪০ms-এর ছোট জগে যেন পুরো স্ক্রিনের বাটন ফ্ল্যাশ না করে, সেজন্য ৩০০ms পর `_visualBusy` চালু করে (টেস্ট চললে সাথে সাথে চালু করে)**
  `void _CalibrateScreenState._syncBusyVisual()`
- **বর্তমান লিংকের ধরন অনুযায়ী AppBar ব্যাজের টেক্সট (`Bluetooth` / `USB` / `Simulator`) দেয়**
  `String _CalibrateScreenState._linkLabel(ConnectionKind? kind)`
- **`All / Unset / Issues` ফিল্টার অনুযায়ী `PointTable`-এ দেখানোর পয়েন্ট তালিকা ছেঁকে দেয়**
  `List<PointId> _CalibrateScreenState._filteredPoints(MachineConfig config, Session session)`
- **`Testing trays: X of Y finished.` বার্তা থেকে প্রোগ্রেস বারের `0.0–1.0` মান বের করে**
  `double? _CalibrateScreenState._testProgress(Session session, MachineConfig config)`
- **AppBar, `_StatusStrip`, টার্গেট পয়েন্ট ও `StagePreview` কার্ড, `Dpad` ও `StepPicker` কার্ড, অ্যাকশন বাটন ও ফিল্টারসহ `PointTable` রেন্ডার করে**
  `Widget _CalibrateScreenState.build(BuildContext context)`
- **উপরে কানেকশন স্ট্যাটাস (Connected/Busy/Disconnected) এবং কতটি পয়েন্ট সেভ হয়েছে তার প্রোগ্রেস দেখায়**
  `_StatusStrip.build(BuildContext context)`
- **`Saved points` কার্ডের `All / Unset / Issues` ফিল্টার চিপ রেন্ডার করে**
  `_FilterChipButton.build(BuildContext context)`

---

#### ৪.৪ [`lib/widgets/surface_card.dart`](file:///E:/Vendy%20Intern/vendroid_calibration/lib/widgets/surface_card.dart)
পুরো অ্যাপে ব্যবহৃত শেয়ার্ড কার্ড, সেকশন লেবেল ও স্ট্যাটাস পিল।

- **১px বর্ডার ও রাউন্ডেড কর্নারসহ সাদা কার্ড কনটেইনার বানায়**
  `SurfaceCard.build(BuildContext context)`
- **ছোট বড়হাতের সেকশন টাইটেল ও ডানপাশের ঐচ্ছিক উইজেট দেখায়**
  `SectionEyebrow.build(BuildContext context)`
- **আইকন ও টেক্সটসহ রাউন্ডেড স্ট্যাটাস ব্যাজ রেন্ডার করে**
  `StatusPill.build(BuildContext context)`

#### ৪.৫ [`lib/widgets/notice.dart`](file:///E:/Vendy%20Intern/vendroid_calibration/lib/widgets/notice.dart)
সাধারণ তথ্য বা এরর বার্তা, রিকভারি বাটন (যেমন Retry) ও প্রোগ্রেস বার দেখায়।

- **স্ক্রিন রিডার `liveRegion` সহ এরর/ইনফো ব্যানার ও প্রোগ্রেস বার আঁকে**
  `Notice.build(BuildContext context)`

#### ৪.৬ [`lib/widgets/ble_fields.dart`](file:///E:/Vendy%20Intern/vendroid_calibration/lib/widgets/ble_fields.dart)
Bluetooth ডিভাইস বাছাইয়ের ড্রপডাউন, RSSI মান, স্ক্যান প্রোগ্রেস ও `Scan for devices` বাটন।

- **স্ক্যান করা ও আগের সংরক্ষিত BLE ডিভাইসের তালিকা ড্রপডাউনে দেখায় ও স্ক্যান এরর হ্যান্ডেল করে**
  `BleFields.build(BuildContext context)`

#### ৪.৭ [`lib/widgets/usb_fields.dart`](file:///E:/Vendy%20Intern/vendroid_calibration/lib/widgets/usb_fields.dart)
USB OTG ডিভাইস বাছাই, `Refresh devices` ও `Baud rate` ইনপুট।

- **যুক্ত USB ডিভাইসের তালিকা, রিফ্রেশ বাটন ও পূর্ণসংখ্যা Baud rate ভ্যালিডেশন রেন্ডার করে**
  `UsbFields.build(BuildContext context)`

#### ৪.৮ [`lib/widgets/dpad.dart`](file:///E:/Vendy%20Intern/vendroid_calibration/lib/widgets/dpad.dart)
১-ট্যাপ ও ক্লোজড-লুপ হোল্ড-টু-স্টেপ তীর, `STOP` বাটন এবং `StepPicker`।

- **লিংক বিচ্ছিন্ন/এরর হলে হোল্ড থামায়; অথবা মেশিন রেডি (`onJog != null`) হলে ধরে রাখা দিকের পরের ধাপ শিডিউল করে**
  `void _DpadState.didUpdateWidget(...)`
- **আঙুল ধরে রাখলে ৪৫ms বিরতি দিয়ে পরের একটি `jog` কমান্ড পাঠায় (মেশিন ফ্রি থাকলে)**
  `void _DpadState._scheduleNextHoldStep(...)`
- **একবার ট্যাপ করলে ওই তীরটিকে সক্রিয় দেখিয়ে ১টি `jog` পাঠায়**
  `void _DpadState._triggerSingleJog(MachineAxis axis, bool positive)`
- **৩৫০ms ধরে রাখলে হোল্ড মোড চালু করে ও মেশিন রেডি থাকলে প্রথম `jog` পাঠায়**
  `void _DpadState._startHold(MachineAxis axis, bool positive)`
- **আঙুল তোলা বা বাটনের বাইরে সরে গেলে হোল্ড টাইমার বাতিল করে অটো-রিপিট থামায়**
  `void _DpadState._stopHold({bool clearActive = false})`
- **উইজেট ধ্বংস হলে টাইমার বাতিল করে**
  `void _DpadState.dispose()`
- **মেশিনের অক্ষ (`x`, `y`) অনুযায়ী `72x72` তীর ও মাঝখানে লাল `STOP` বাটন আঁকে**
  `Widget _DpadState.build(BuildContext context)`
- **ডিভাইস থেকে আসা ৩টি ধাপের (`Small`, `Medium`, `Big`) সেগমেন্টেড বাটন দেখায়**
  `StepPicker.build(BuildContext context)`

#### ৪.৯ [`lib/widgets/stage_preview.dart`](file:///E:/Vendy%20Intern/vendroid_calibration/lib/widgets/stage_preview.dart)
মেশিনের কোঅর্ডিনেট বেডের ইন্টারঅ্যাক্টিভ ম্যাপ।

- **১৩৮px ক্যানভাস, লিমিট লেবেল (`0`, `x_max`, `y_max`) ও লেজেন্ড তৈরি করে**
  `StagePreview.build(BuildContext context)`
- **ম্যাপের ভেতর ট্যাপ করলে ২৬px ব্যাসার্ধের মধ্যে থাকা নিকটতম সেভ করা পয়েন্ট খুঁজে `onSelect` কল করে**
  `void StagePreview._handleTap(Offset tap, Size size)`
- **পয়েন্টের মেশিন কোঅর্ডিনেটকে ক্যানভাসের পিক্সেল অফসেটে রূপান্তর করে**
  `Offset? StagePreview._mapPoint(PointId point, Position pos, Rect plot)`
- **প্যাডিং বাদ দিয়ে ভেতরের মূল প্লটিং আয়তক্ষেত্র হিসাব করে**
  `Rect _plotRect(Size size, EdgeInsets pad)`
- **কোণের স্কেল ট্যাগ ও নিচের লেজেন্ড আইটেম রেন্ডার করে**
  `_ScaleTag.build(...)` ও `_LegendItem.build(...)`
- **গ্রিড/১ডি রেল, Pickup floor–ceiling জোন, একটি `Dispense` মার্কার (স্কয়ার), প্রতিটি ট্রের ডট এবং লাইভ হেড ক্রসহেয়ার আঁকে**
  `void _StagePainter.paint(Canvas canvas, Size size)`
- **কনফিগ, লাইভ পজিশন, সিলেকশন বা টেস্ট ফেইলিওর বদলালে ক্যানভাস পুনরায় আঁকার সিদ্ধান্ত নেয়**
  `bool _StagePainter.shouldRepaint(covariant _StagePainter old)`

#### ৪.১০ [`lib/widgets/point_table.dart`](file:///E:/Vendy%20Intern/vendroid_calibration/lib/widgets/point_table.dart)
পয়েন্টের নাম, আইকন, কোঅর্ডিনেট ও স্ট্যাটাস তালিকা।

- **`PointId` থেকে ব্যবহারকারীর বোঝার মতো নাম (`Dispense`, `Pickup floor`, `Pickup ceiling`, `Tray N`) দেয়**
  `String pointLabel(PointId point)`
- **পয়েন্টের ধরন অনুযায়ী আইকন রিটার্ন করে**
  `IconData pointIcon(PointId point)`
- **সেভ ও টেস্টের ফলাফল অনুযায়ী `Tested / Failed / Saved / Not saved / Not set` পিল দেখায়**
  `PointStatus.build(BuildContext context)`
- **টেবিলের হেডার ও প্রতিটি পয়েন্টের `_PointRow` তৈরি করে**
  `PointTable.build(BuildContext context)`
- **প্রতিটি পয়েন্টের রো, বাম পাশের অ্যাকটিভ বার, X/Y মান এবং ব্যর্থতার কারণ দেখায়**
  `_PointRow.build(BuildContext context)`
- **নাম, প্রতিটি অক্ষের মান ও স্ট্যাটাস কলামকে নির্দিষ্ট অনুপাতে (`5:2:4`) সাজায়**
  `_PointCells.build(BuildContext context)`

#### ৪.১১ [`lib/widgets/settings_sheet.dart`](file:///E:/Vendy%20Intern/vendroid_calibration/lib/widgets/settings_sheet.dart)
`Tray settings` বটম শিট: ট্রে সংখ্যা ও পিকআপ প্যাডিং এডিট।

- **`+/-` বাটন চাপলে ট্রের সংখ্যা ১ করে বাড়ায়/কমায়**
  `void _SettingsSheetState._stepCount(int delta)`
- **ফর্ম যাচাই করে `session.saveSettings(...)` কল করে ও মেশিন কনফার্ম করলে শিট বন্ধ করে**
  `Future<void> _SettingsSheetState._save()`
- **টেক্সট কন্ট্রোলার মুক্ত করে**
  `void _SettingsSheetState.dispose()`
- **হ্যান্ডেল, ট্রে সংখ্যা ইনপুট ও স্টেপার, পিকআপ প্যাডিং ফিল্ড ও সেভ বাটন রেন্ডার করে**
  `Widget _SettingsSheetState.build(BuildContext context)`

#### ৪.১২ [`lib/widgets/test_menu.dart`](file:///E:/Vendy%20Intern/vendroid_calibration/lib/widgets/test_menu.dart)
একক ট্রে বা সব ট্রে টেস্ট করার মেনু ও সতর্কতা ডায়ালগ।

- **`All trays` বাছলে `"Test all trays?"` সতর্কতা ডায়ালগ দেখিয়ে কনফার্ম পেলে `session.testAllTrays()` চালায়**
  `Future<void> TestMenu._confirmAll(BuildContext context)`
- **`Test` বাটন ও `This tray` / `All trays` মেনু আইটেম রেন্ডার করে**
  `Widget TestMenu.build(BuildContext context)`

---

### স্তর ২: অ্যাপ স্টেট ও কমান্ড অর্কেস্ট্রেশন (`lib/state/`)

#### ৪.১৩ [`lib/state/session.dart`](file:///E:/Vendy%20Intern/vendroid_calibration/lib/state/session.dart)
পুরো অ্যাপের কেন্দ্রীয় `ChangeNotifier` — UI কেবল এই ক্লাসের গেটার ও মেথড ব্যবহার করে।

- **অ্যাপ ব্যাকগ্রাউন্ডে গেলে `connected` অবস্থায় `stop()` পাঠায় ও অপারেশন লক করে**
  `void Session.setForeground(bool foreground)`
- **যুক্ত USB ডিভাইসের তালিকা `_listUsbDevices` দিয়ে রিফ্রেশ করে**
  `Future<void> Session.refreshUsbDevices()`
- **`_bleScanner` ব্যবহার করে BLE ডিভাইস স্ক্যান শুরু করে (১০ সেকেন্ড টাইমারসহ)**
  `void Session.startBleScan()`
- **চলমান BLE স্ক্যান ও টাইমার বন্ধ করে**
  `void Session.stopBleScan()`
- **স্ক্যান স্ট্রিম শেষ বা এরর হলে স্ক্যান স্টেট পরিষ্কার করে**
  `void Session._finishBleScan(...)`
- **স্ক্যানে পাওয়া BLE ডিভাইস লিস্টে যোগ বা আপডেট করে**
  `void Session._upsertBleDevice(BleDeviceOption device)`
- **BLE স্ক্যান এরর (`LinkIssue`) থেকে সহজ নির্দেশনামূলক বাক্য তৈরি করে**
  `String Session._bleMessage(Object error)`
- **কানেক্ট না থাকা অবস্থায় পুরোনো কানেকশন এরর মুছে দেয়**
  `void Session.clearConnectionError()`
- **নির্বাচিত `settings` দিয়ে মেশিনে কানেক্ট শুরু করে**
  `Future<void> Session.connect(ConnectionSettings settings)`
- **আগের সেটিংস দিয়েই পুনরায় কানেক্ট চেষ্টা করে**
  `Future<void> Session.retry()`
- **চলমান কানেকশন নিরাপদভাবে বন্ধ করে Connect স্ক্রিনে ফিরে যায়**
  `Future<void> Session.disconnect()`
- **মেশিন থেকে আসা `position`, `busy`, `testProgress`, `testDone` ইভেন্ট প্রসেস করে স্টেট আপডেট করে**
  `void Session._onEvent(MachineEvent event)`
- **ডিসপোজ না হয়ে থাকলে UI লিসেনারদের নোটিফাই করে**
  `void Session._notify()`
- **পুরোনো `MachineClient`, স্ট্রিম সাবস্ক্রিপশন ও ক্লোজিং ফিউচার পরিষ্কার করে**
  `Future<void> Session._release({bool stop = false})`
- **সেশন বন্ধ হলে স্ক্যান থামায় ও কানেকশন রিলিজ করে**
  `void Session.dispose()`

#### ৪.১৪ [`lib/state/session_connection.dart`](file:///E:/Vendy%20Intern/vendroid_calibration/lib/state/session_connection.dart) (`part of 'session.dart'`)
কানেকশন খোলা, `get_config` পড়া, হার্টবিট চালু এবং লিংক হারালে রিকভারি।

- **পুরোনো লিংক বন্ধ হওয়ার অপেক্ষা করে, নতুন লিংক ও `MachineClient` খোলে, কনফিগ আনে ও হার্টবিট শুরু করে**
  `Future<void> _SessionConnection._connect(ConnectionSettings settings)`
- **লিংক কেটে গেলে বা হার্টবিট হারালে স্টেট ডিসকানেক্টেড করে ও Retry-এর জন্য এরর সেট করে**
  `void _SessionConnection._linkLost(MachineClient client, ...)`
- **হার্টবিট থামিয়ে সম্ভব হলে দ্রুত `stop` পাঠায় ও ক্লায়েন্ট/সাবস্ক্রিপশন বন্ধ করে**
  `Future<void> _SessionConnection._closeClient(...)`

#### ৪.১৫ [`lib/state/session_calibration.dart`](file:///E:/Vendy%20Intern/vendroid_calibration/lib/state/session_calibration.dart) (`part of 'session.dart'`)
সব ক্যালিব্রেশন কমান্ড পাঠানো ও কনফার্মেশন ছাড়া কিছু ধরে না নেওয়া।

- **নির্বাচিত `PointId` বদলে UI আপডেট করে**
  `void CalibrationActions.selectPoint(PointId point)`
- **Small / Medium / Big ধাপের ইনডেক্স নির্বাচন করে**
  `void CalibrationActions.selectStep(int index)`
- **বাছা অক্ষ ও দিক অনুযায়ী বর্তমান step দিয়ে `MachineCommand.jog` পাঠায়**
  `Future<bool> CalibrationActions.jog(MachineAxis axis, {required bool positive})`
- **চলমান কাজ/টেস্ট থামাতে ২s টাইমআউটসহ `stop` পাঠায়; কনফার্ম না পেলে `_linkLost` করে**
  `Future<void> CalibrationActions.stop()`
- **Pickup floor < ceiling চেক করে `save_point` পাঠায় ও রিপ্লাই পেলে পরের unset পয়েন্ট বেছে নেয়**
  `Future<bool> CalibrationActions.savePosition()`
- **নির্বাচিত সেভ করা পয়েন্টে মেশিন পাঠাতে `MachineCommand.goTo` চালায়**
  `Future<bool> CalibrationActions.goToSaved()`
- **বর্তমান `trayCount + 1` দিয়ে `saveSettings` পাঠায় ও নতুন ট্রেটি সিলেক্ট করে**
  `Future<bool> CalibrationActions.addTray()`
- **`tray_count` ও `padding` পাঠিয়ে মেশিনের নতুন কনফিগ গ্রহণ করে**
  `Future<bool> CalibrationActions.saveSettings(int count, num padding)`
- **নতুন কনফিগ সেট করে এবং বর্তমান সিলেকশন বৈধ না থাকলে প্রথম unset পয়েন্ট বেছে নেয়**
  `void CalibrationActions._loadConfig(MachineConfig config)`
- **এক সময়ে একটিই কমান্ড পাঠানোর লক (`_commandPending`) সামলায়; timeout/FormatException হলে `_linkLost` করে**
  `Future<bool> CalibrationActions._operate(...)`

#### ৪.১৬ [`lib/state/session_testing.dart`](file:///E:/Vendy%20Intern/vendroid_calibration/lib/state/session_testing.dart) (`part of 'session.dart'`)
একটি ট্রে বা সব ট্রে টেস্টের অবস্থা ও ফলাফল ট্র্যাক করা।

- **নির্বাচিত পয়েন্টটি সেভ করা ট্রে কি না তা যাচাই করে (`canTestSelected` getter)**
  `bool TrayTesting.canTestSelected`
- **কোনো পয়েন্টের সর্বশেষ `TrayResult` দেয়**
  `TrayResult? TrayTesting.trayResult(PointId? point)`
- **চলমান বা সমাপ্ত টেস্টের সারসংক্ষেপ বার্তা (`testNotice` getter) দেয়**
  `({String message, bool failed})? TrayTesting.testNotice`
- **বর্তমানে সিলেক্ট করা ট্রের ওপর টেস্ট শুরু করে**
  `Future<bool> TrayTesting.testSelectedTray()`
- **সব ট্রের ওপর টেস্ট শুরু করে**
  `Future<bool> TrayTesting.testAllTrays()`
- **`MachineCommand.test` পাঠায় ও কমান্ড ACK হওয়ার আগে আসা `earlyEvents` ধরে রেখে রিপ্লে করে**
  `Future<bool> TrayTesting._startTest(int? tray)`
- **`testProgress` ও `testDone` ইভেন্ট পড়ে প্রতি ট্রের ফল ও চূড়ান্ত সামারি আপডেট করে**
  `void TrayTesting._onTestEvent(MachineEvent event)`
- **কানেকশন বদলালে বা সেটিংস পাল্টালে টেস্টের ফলাফল মুছে দেয়**
  `void TrayTesting._clearTests()`

#### ৪.১৭ [`lib/state/session_messages.dart`](file:///E:/Vendy%20Intern/vendroid_calibration/lib/state/session_messages.dart)
প্রোটোকল ও লিংক এররকে সহজ ইংরেজি নির্দেশনায় রূপান্তর করে।

- **`MachineError`, `LinkIssue`, ও `FormatException` থেকে ব্যবহারকারীর জন্য plain sentence রিটার্ন করে**
  `String machineMessage(Object error)`

---

### স্তর ৩: ডেটা মডেল, প্রোটোকল, স্টোরেজ ও ক্লায়েন্ট (`lib/data/`)

#### ৪.১৮ [`lib/data/models.dart`](file:///E:/Vendy%20Intern/vendroid_calibration/lib/data/models.dart)
ক্যালিব্রেশনের মূল ডেটা কাঠামো।

- **`PointId` ক্লাস: `dispense` (পুরো মেশিনের একমাত্র ডিসপেন্স পয়েন্ট), `pickup_floor`, `pickup_ceil`, `tray:<n>` তৈরি ও `parse(String wire)` দিয়ে যাচাই করে**
  `PointId.dispense`, `PointId.tray(int number)`, `PointId.parse(String wire)`, `PointId.isPickup`
- **`Position` ক্লাস: JSON থেকে X/Y পড়ে (`fromJson`), `pos[axis]` দেয় এবং JSON-এ রূপান্তর করে (`toJson`)**
  `Position.fromJson(...)`, `Position.operator [](...)`, `Position.toJson()`
- **`MachineConfig` ক্লাস: ইউনিট, অক্ষ, ট্রে সংখ্যা, প্যাডিং, লিমিট, ৩টি ধাপ ও সেভ করা পয়েন্ট পার্স/ভ্যালিডেট করে**
  `MachineConfig.fromJson(...)`, `MachineConfig.pointIds`, `MachineConfig.toJson()`
- **মানটি সসীম সংখ্যা কি না নিশ্চিত করে, নাহলে `FormatException` ছুড়ে দেয়**
  `num _finiteNumber(Object? value)`

#### ৪.১৯ [`lib/data/protocol.dart`](file:///E:/Vendy%20Intern/vendroid_calibration/lib/data/protocol.dart)
পুরো অ্যাপে JSON মেসেজ তৈরি ও পড়ার একমাত্র জায়গা।

- **wire স্ট্রিং থেকে `MachineError` enum বের করে**
  `MachineError.parse(String wire)`
- **`MachineRequest`, `MachineReply`, বা `MachineEvent`-কে JSON স্ট্রিং-এ রূপান্তর করে**
  `String encodeMessage(MachineMessage message)`
- **ইনকামিং JSON স্ট্রিং পার্স করে `MachineRequest`, `MachineReply`, বা `MachineEvent` বানায়**
  `MachineMessage decodeMessage(String text)`

#### ৪.২০ [`lib/data/connection_settings.dart`](file:///E:/Vendy%20Intern/vendroid_calibration/lib/data/connection_settings.dart)
কানেকশনের ধরন (`simulator`, `ble`, `usb`) ও ডিভাইস অপশনের টাইপ সংজ্ঞা।

#### ৪.২১ [`lib/data/storage.dart`](file:///E:/Vendy%20Intern/vendroid_calibration/lib/data/storage.dart)
শেষ ব্যবহৃত কানেকশন সেটিংস এনক্রিপ্টেড স্টোরেজে সংরক্ষণ।

- **`FlutterSecureStorage` থেকে শেষ সংরক্ষিত কানেকশন সেটিংস পড়ে আনে**
  `Future<ConnectionSettings> SecureConnectionStore.restore()`
- **বর্তমান `ConnectionSettings` স্টোরেজে লিখে রাখে**
  `Future<void> SecureConnectionStore.remember(ConnectionSettings settings)`

#### ৪.২২ [`lib/data/machine_client.dart`](file:///E:/Vendy%20Intern/vendroid_calibration/lib/data/machine_client.dart)
যেকোনো `MachineLink`-এর ওপর নির্ভরযোগ্য RPC, ইভেন্ট ও হার্টবিট লেয়ার।

- **`_link.incoming` শোনা শুরু করে ও লিংক কানেক্ট করে**
  `Future<void> MachineClient.connect()`
- **ইউনিক `id` দিয়ে কমান্ড পাঠায়, ৫s টাইমআউট রাখে এবং `retryOnBoot` চালু থাকলে ৭৫০ms পরপর `get_config` পুনরায় পাঠায়**
  `Future<JsonMap> MachineClient.request(...)`
- **প্রতি ২ সেকেন্ডে `ping` পাঠায় এবং ৫ সেকেন্ড উত্তর না এলে `_loseConnection()` ট্রিগার করে**
  `void MachineClient.startHeartbeat()`
- **হার্টবিট ও সাইলেন্স টাইমার বন্ধ করে**
  `void MachineClient.stopHeartbeat()`
- **ক্লায়েন্ট বন্ধ করার একক ফিউচার চালায়**
  `Future<void> MachineClient.close()`
- **রিকোয়েস্ট এনকোড করে `_link.send` দিয়ে পাঠায়; ব্যর্থ হলে লিংক লস ডাকে**
  `Future<void> MachineClient._send(MachineRequest request)`
- **লিংক থেকে আসা প্রতিটি লাইন ডিকোড করে পেন্ডিং `Completer` পূরণ করে অথবা `_events`-এ পাঠায়**
  `void MachineClient._receive(String text)`
- **৫ সেকেন্ডের সাইলেন্স টাইমার রিসেট করে**
  `void MachineClient._resetSilenceTimer()`
- **`_losses` ইভেন্ট পাঠায় এবং ক্লায়েন্ট বন্ধ করে**
  `void MachineClient._loseConnection()`
- **সব পেন্ডিং রিপ্লাইকে `LinkIssue.disconnected` দিয়ে শেষ করে ও `_link.disconnect()` চালায়**
  `Future<void> MachineClient._close()`

#### ৪.২৩ [`lib/data/ble_permissions.dart`](file:///E:/Vendy%20Intern/vendroid_calibration/lib/data/ble_permissions.dart)
Android Bluetooth পারমিশন ও অ্যাডাপ্টার প্রস্তুতি।

- **Android 12+ এর জন্য `bluetoothScan` ও `bluetoothConnect` পারমিশন চায়**
  `Future<bool> ensureBlePermissions()`
- **পারমিশন নিশ্চিত করে BLE অ্যাডাপ্টারের অবস্থা দেখে; Android <=11-এ `unauthorized` হলে `locationWhenInUse` চায় এবং সমস্যা থাকলে `LinkIssue` ছুড়ে দেয়**
  `Future<void> ensureBleReady(FlutterReactiveBle ble)`
- **`ble.statusStream` থেকে প্রথম সুনির্দিষ্ট অ্যাডাপ্টার স্ট্যাটাস পড়ে (৮s টাইমআউট)**
  `Future<BleStatus> _readAdapterStatus(FlutterReactiveBle ble)`

#### ৪.২৪ [`lib/data/ble_scanner.dart`](file:///E:/Vendy%20Intern/vendroid_calibration/lib/data/ble_scanner.dart)
আশেপাশের BLE কন্ট্রোলার খুঁজে বের করা।

- **BLE রেডি কি না চেক করে low-latency স্ক্যান চালায় এবং নামযুক্ত বা NUS UUID-যুক্ত ডিভাইস স্ট্রিম করে**
  `Stream<BleDeviceOption> ReactiveBleScanner.scan()`

#### ৪.২৫ [`lib/data/simulator.dart`](file:///E:/Vendy%20Intern/vendroid_calibration/lib/data/simulator.dart) ও [`lib/data/simulator_activity.dart`](file:///E:/Vendy%20Intern/vendroid_calibration/lib/data/simulator_activity.dart)
হার্ডওয়্যার ছাড়া প্র্যাকটিস ও টেস্টের জন্য ইন-মেমরি ভার্চুয়াল কন্ট্রোলার (ডিফল্ট `trayCount = 1`)।

- **একটি `SimulatorConnection` সেশন খোলে**
  `SimulatorConnection Simulator.open()`
- **বর্তমান সিমুলেটর কনফিগারেশন JSON হিসেবে তৈরি করে**
  `JsonMap Simulator._config` (getter)
- **অ্যাপ থেকে আসা রিকোয়েস্ট হ্যান্ডেল করে রিপ্লাই ও প্রাথমিক `position`/`busy` ইভেন্ট পাঠায়**
  `void SimulatorConnection.send(MachineRequest request)`
- **সিমুলেটর কানেকশন বন্ধ করে ও চলমান অ্যাক্টিভিটি বাতিল করে**
  `Future<void> SimulatorConnection.close()`
- **প্রতিটি কমান্ড (`pair`, `auth`, `getConfig`, `ping`, `stop`, `saveSettings`, `jog`, `goTo`, `savePoint`, `test`) প্রসেস করে**
  `JsonMap SimulatorConnection._handle(MachineCommand command, JsonMap args)`
- **পয়েন্ট আইডি বৈধ ও বর্তমান `trayCount`-এর মধ্যে আছে কি না যাচাই করে**
  `PointId SimulatorConnection._point(JsonMap args)`
- **ধাপ যোগ করে মেশিনের `limits`-এর মধ্যে থাকলে `_activity.move` চালায়, নাহলে `LIMIT_REACHED` দেয়**
  `void SimulatorConnection._jog(JsonMap args)`
- **`floor < ceiling` যাচাই করে পয়েন্ট সেভ করে ও আপডেটেড কনফিগ ফেরত দেয়**
  `JsonMap SimulatorConnection._savePoint(PointId point)`
- **অ্যাপের দিকে `MachineEvent` পাঠায়**
  `void SimulatorConnection._emit(MachineEventType type, JsonMap data)`
- **`moveDelay` (১৪০ms) পরে পজিশন রিপোর্ট করে ও `busy: false` করে**
  `void _SimulatorActivity.move(Position target)`
- **`testDelay` (৪৫০ms) পরপর প্রতিটি ট্রের টেস্ট ফলাফল পাঠায় (Tray 3 ইচ্ছাকৃতভাবে `HARDWARE` এররে ফেল করে)**
  `void _SimulatorActivity.test(Object? tray)`
- **টাইমার থামিয়ে `busy: false` ইভেন্ট পাঠায়**
  `void _SimulatorActivity.stop()`
- **চলমান টাইমার বাতিল করে**
  `void _SimulatorActivity.cancel()`
- **সিমুলেটরের পজিশন আপডেট করে `position` ইভেন্ট পাঠায়**
  `void _SimulatorActivity._reportPosition(Position target)`
- **বর্তমান `busy` অবস্থা ইভেন্ট হিসেবে পাঠায়**
  `void _SimulatorActivity._reportBusy()`

---

### স্তর ৪: কমিউনিকেশন লিংক (`lib/data/links/`)

#### ৪.২৬ [`lib/data/links/machine_link.dart`](file:///E:/Vendy%20Intern/vendroid_calibration/lib/data/links/machine_link.dart)
- **সব লিংকের (BLE, USB, Simulator) অভিন্ন চুক্তি (`incoming`, `connect`, `send`, `disconnect`) ও `LinkIssue` এরর সংজ্ঞা দেয়**
  `abstract interface class MachineLink`, `enum LinkIssue`

#### ৪.২৭ [`lib/data/links/line_frames.dart`](file:///E:/Vendy%20Intern/vendroid_calibration/lib/data/links/line_frames.dart)
- **মেসেজের শেষে `\n` যোগ করে UTF-8 বাইট বানায়**
  `List<int> encodeLineFrame(String message)`
- **টুকরো টুকরো বাইট স্ট্রিম থেকে `\n` (LF/CRLF) পর্যন্ত জোড়া লাগিয়ে এক একটি পূর্ণাঙ্গ স্ট্রিং বার্তা বের করে (২৫৬ KiB সীমা)**
  `Stream<String> decodeLineFrames(...)`
- **বাইট অ্যারে-কে BLE-র জন্য সর্বোচ্চ ২০ বাইটের খণ্ডে ভাগ করে**
  `List<List<int>> chunkBytes(List<int> bytes, int maxChunk)`

#### ৪.২৮ [`lib/data/links/ble_link.dart`](file:///E:/Vendy%20Intern/vendroid_calibration/lib/data/links/ble_link.dart)
Nordic UART Service (NUS) দিয়ে ESP32-এর সাথে BLE যোগাযোগ।

- **BLE UART-এ কানেক্ট করে ও ইনকামিং লাইন ফ্রেম ডিকোডার চালু করে**
  `Future<void> BleLink.connect()`
- **`_writeChain` দিয়ে মেসেজগুলো সিরিয়ালাইজ করে ২০-বাইট chunk-এ পাঠায় যেন `ping` অন্য মেসেজের মাঝে না ঢোকে**
  `Future<void> BleLink.send(String message)`
- **BLE UART ও স্ট্রিম বন্ধ করে**
  `Future<void> BleLink.disconnect()`
- **ESP32-তে BLE কানেক্ট করে, NUS service (`6e400001...`) ও RX/TX যাচাই করে এবং TX নোটিফিকেশনে সাবস্ক্রাইব করে**
  `Future<void> ReactiveBleUart.connect(String deviceId)`
- **RX ক্যারেক্টারিস্টিকে রেসপন্সসহ এক একটি বাইট খণ্ড লেখে**
  `Future<void> ReactiveBleUart.write(List<int> bytes)`
- **নোটিফিকেশন ও BLE কানেকশন বাতিল করে**
  `Future<void> ReactiveBleUart.disconnect()`

#### ৪.২৯ [`lib/data/links/usb_link.dart`](file:///E:/Vendy%20Intern/vendroid_calibration/lib/data/links/usb_link.dart)
Android USB OTG সিরিয়াল পোর্ট যোগাযোগ।

- **সংযুক্ত USB সিরিয়াল ডিভাইসগুলোর আইডি ও নাম তালিকাভুক্ত করে**
  `Future<List<UsbDeviceOption>> UsbLink.listDevices()`
- **নির্বাচিত ডিভাইসের USB পারমিশন চেয়ে নির্ধারিত baud rate-এ পোর্ট খোলে ও লাইন ডিকোডার যুক্ত করে**
  `Future<void> UsbLink.connect()`
- **LF-টার্মিনেটেড UTF-8 ফ্রেম USB সিরিয়াল পোর্টে লেখে**
  `Future<void> UsbLink.send(String message)`
- **সিরিয়াল পোর্ট ও স্ট্রিম বন্ধ করে**
  `Future<void> UsbLink.disconnect()`

#### ৪.৩০ [`lib/data/links/simulator_link.dart`](file:///E:/Vendy%20Intern/vendroid_calibration/lib/data/links/simulator_link.dart)
- **সিমুলেটর সেশন খুলে মেসেজ স্ট্রিম এনকোড করে শোনে**
  `Future<void> SimulatorLink.connect()`
- **স্ট্রিং মেসেজ ডিকোড করে `SimulatorConnection.send`-এ পাঠায়**
  `Future<void> SimulatorLink.send(String message)`
- **সিমুলেটর সেশন ও স্ট্রিম বন্ধ করে**
  `Future<void> SimulatorLink.disconnect()`
