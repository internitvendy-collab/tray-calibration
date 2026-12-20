# Nasta Vendy — Arduino Nano Dispenser: সম্পূর্ণ গাইড (নতুনদের জন্য)

> এই ডকুমেন্টটি `nano_dispenser_driver_v6_usb_jig.ino` (banner: **Nano v6c**, `fw=6c`) ফার্মওয়্যার এবং
> এর হার্ডওয়্যারকে **একদম শূন্য থেকে** বুঝতে সাহায্য করে। কেউ আগে Arduino দেখেননি, তবুও
> পুরো সিস্টেমটা বুঝতে পারবেন — কী কী যন্ত্রাংশ, কোনটা কোন কাজ করে, তারগুলো কীভাবে চলে, ডেটা কোথায় যায়।

---

## ১. এক নজরে পুরো সিস্টেম

```
        ┌───────────────────────────────┐
        │        Android App            │
        │  (Flutter — Vendroid Calib.)  │
        └───────┬───────────────┬───────┘
                │ USB-OTG       │ Bluetooth SPP (Nasta)
                │ (FTDI)        │
                ▼               ▼
        ┌──────────────┐   ┌──────────────────┐
        │  FT232R USB  │   │  ESP32 (master)  │
        │  ↔ UART 0/1  │   │  BT "Vendroid…"  │
        └──────┬───────┘   └────────┬─────────┘
               │                    │ I2C (A4/A5, addr 0x01)
               ▼                    ▼
        ┌───────────────────────────────────────┐
        │   Arduino Nano (ATmega328P) — v6c      │
        │   • মস্তিষ্ক: কোন tray-তে যাবে, কখন      │
        │   • 2টা stepper চালায় (X, Y)           │
        │   • servo দিয়ে tray খোলে/বন্ধ করে       │
        │   • limit switch পড়ে (homing)          │
        └───────┬───────────────────┬────────────┘
                │ STEP/DIR/EN       │ PWM (D12)
                ▼                   ▼
        ┌──────────────┐     ┌──────────────┐
        │ CNC Shield v3│     │ Servo (SG90) │
        │ 2× A4988     │     │ tray gate    │
        │ 2× NEMA 17   │     └──────────────┘
        │ +12V motor   │
        └──────────────┘
```

**সহজ ভাষায়:** ফোন (বা ESP32) বলে "tray 5 আনো" → Nano হিসাব করে X/Y মোটর কত ধাপ ঘুরবে →
A4988 ড্রাইভার মোটর ঘোরায় → সঠিক জায়গায় পৌঁছে servo দিয়ে tray খুলে পণ্য বের করে →
আবার home-এ ফিরে যায়। ফোনের USB দিয়ে সরাসরি Nano-কে jog/position জিজ্ঞেসও করা যায় (calibration-এর জন্য)।

---

## ২. যন্ত্রাংশ (কী কী আছে)

### ২.১ Arduino Nano (ATmega328P) — "মস্তিষ্ক"
| বৈশিষ্ট্য | মান |
|---|---|
| MCU | ATmega328P, 8-bit AVR, **16 MHz** |
| Flash | 32 KB (bootloader ~2 KB সহ; আমাদের কোড ~59%) |
| RAM (SRAM) | 2 KB (আমাদের globals ~36%) |
| EEPROM | 1 KB (v6c এটি ব্যবহার করে না) |
| Logic voltage | 5V |
| Digital I/O | D0–D13 (D0/D1 = UART) |
| Analog | A0–A7 (A4 = SDA, A5 = SCL) |
| USB | Mini-B → **FT232RL** chip → UART D0/D1 |
| Clock | 16 MHz crystal |

**গুরুত্বপূর্ণ:** Nano-তে **দুইটা আলাদা "চিন্তা"** চলে:
1. **USB/FTDI (D0/D1)** — ফোন/PC-র সাথে 9600 baud serial console (calibration/jig)।
2. **I2C (A4/A5, slave address 1)** — ESP32 master-এর সাথে কথা বলে (production dispense)।

দুটো একসাথে চলে; একটি অন্যটিকে ব্লক করে না (শুধু dispense/home চলাকালীন AVR busy থাকে)।

### ২.২ CNC Shield v3 + 2× A4988 + 2× NEMA 17
- **CNC Shield v3** — Nano-র উপরে স্ট্যাক করা বোর্ড; stepper driver-এর সকেট ও pin রাউটিং দেয়।
- **A4988** — stepper driver। প্রতিটি **STEP** pulse-এ মোটর 1 microstep ঘোরে; **DIR** দিক ঠিক করে; **ENABLE** (active LOW) driver ON/OFF করে।
- **NEMA 17** — 2-phase stepper মোটর (X আর Y অক্ষ)। VMOT = **12V** (মোটরের জন্য), logic = 5V (Nano থেকে)।

### ২.৩ Servo (tray gate)
- 5V-powered hobby servo (SG90 জাতীয়), **D12**-এ সংযুক্ত, PWM দিয়ে angle নিয়ন্ত্রণ (20° = open, 165° = closed)।
- **v6c-তে servo boot-এ নড়ে না** — শুধু প্রথম dispense-এ attach হয় (কারণ নিচে §৬.৫)।

### ২.৪ Limit switch (homing)
- দুইটা micro-switch (X, Y)। home করতে মোটর ঋণাত্মক দিকে চালিয়ে limit-এ ধাক্কা দেয়, তারপর সেখানেই 0 ধরে নেয়।
- **v6c-তে wiring অনুযায়ী logic ভিন্ন:**
  - **X limit (D10):** LOW = চাপা (switch triggered); home-এ মোটর চলে যতক্ষণ **HIGH** থাকে।
  - **Y limit (D9):** HIGH = চাপা; home-এ মোটর চলে যতক্ষণ **LOW** থাকে।
  - দুটোই `INPUT_PULLUP` — অর্থাৎ খোলা থাকলে D10=HIGH, D9=LOW (প্রথমে পড়ে)। ⚠️ এই অসম polarity ভুল হলে homing কাজ করবে না — §৭ দেখুন।

### ২.৫ FT232R USB-UART
- Nano-র Mini-B USB পোর্টের পেছনের চিপ (আমাদের বোর্ডে serial `A5069RR4A`)।
- PC-তে COM পোর্ট (যেমন `COM11`), ফোনে USB-OTG-তে `/dev/bus/usb/...` হিসেবে দেখা যায়।
- 9600 baud, 8N1।

### ২.৬ ESP32 (master, আলাদা বোর্ড)
- Bluetooth SPP (`VendroidMachine`) + WiFi; **I2C master** হয়ে Nano-কে tray/step নির্দেশ দেয়।
- পুরোনো ESP32 v2 শুধু **legacy** 1-byte protocol বোঝে; নতুন v3 **framed** protocol-ও বোঝে। Nano দুটোই auto-detect করে।

---

## ৩. Pin map (v6c — `v6.ino:79-91`)

| কাজ | Nano pin | CNC Shield-এ | নোট |
|---|---|---|---|
| X STEP | **D5** | X.STEP | pulse = মোটর ঘোরে |
| X DIR | **D2** | X.DIR | দিক |
| Y STEP | **D6** | Y.STEP | |
| Y DIR | **D3** | Y.DIR | |
| ENABLE (দুই driver) | **D8** | EN | **active LOW** (HIGH = বন্ধ) |
| Servo PWM | **D12** | Servo | 20° open / 165° closed |
| X limit | **D10** | limit header | `INPUT_PULLUP`; চাপলে **LOW** |
| Y limit | **D9** | limit header | `INPUT_PULLUP`; চাপলে **HIGH** |
| UART TX/RX (FTDI) | **D1/D0** | USB | 9600 baud console |
| I2C SDA/SCL | **A4/A5** | — | slave addr **0x01** |
| Onboard LED (L) | **D13** | — | boot marker (৩ বার blink) |

> ⚠️ CNC Shield v3-এর অনেক সাধারণ pinout-এ X=D9, Y=D10 — কিন্তু **এই মেশিনে X=D10, Y=D9**
> (tray measurement tool-এর সাথে matched)। Shield/তার বদলালে এই mapping মিলিয়ে নিতে হবে।

---

## ৪. ফার্মওয়্যার কাঠামো (কোডের মানচিত্র)

`nano_dispenser_driver_v6_usb_jig.ino` মোট ~923 লাইন। বড় ভাগগুলো:

| অংশ | লাইন (আনুমানিক) | কাজ |
|---|---|---|
| Header comment | 1–69 | protocol-এর সংক্ষিপ্ত ডকুমেন্ট |
| Pin/constant/state | 79–181 | pin, tray table, error code, shared flags |
| Helpers | 186–291 | mm↔steps, limit check, status print |
| Motion | 296–400 | `homeAxes`, `startMove`, `runMotion`, `stopNow` |
| Dispense sequence | 405–487 | ১০-ধাপের পণ্য বের করার কাজ |
| I2C | 492–626 | `receiveEvent` (master লেখে), `requestEvent` (master পড়ে) |
| Dispatch | 631–686 | ISR-এ জমানো 명령 loop-এ চালানো |
| USB console | 691–861 | `P/H/J/G/S/D/x±/r/?` কমান্ড |
| setup / loop | 866–923 | শুরু ও চিরকালীন লুপ |

### ৪.১ `setup()` কী করে (একবার, পাওয়ার/রিসেটে) — `v6.ino:866-917`
1. **ENABLE HIGH** — সবার আগে driver বন্ধ (D8 float হলে A4988 ON হয়ে মোটর গরম করত)।
2. **LED_BUILTIN ৩ বার blink** — boot marker। বারবার blink = বোর্ড reset-loop-এ (পাওয়ার সমস্যা)।
3. `Serial.begin(9600)` + banner (`Nano v6c…`)।
4. `Wire.begin(0x01)` + `onReceive`/`onRequest` callback রেজিস্টার।
5. Limit pin `INPUT_PULLUP`।
6. `stepperX/Y.setMaxSpeed(3000)`, `setAcceleration(3000)`, `setCurrentPosition(0)`।
7. **servo attach করা হয় না** (v6c)।
8. flags initialize: `i2cStatus=READY`, `homed=false`, `motionActive=false`।
9. help + status + **POSITION line** প্রিন্ট (app যেন setup শেষে ডেটা পায়)।

### ৪.২ `loop()` — `v6.ino:919-923`
```cpp
void loop() {
  pollSerial();     // USB console-এর কমান্ড লাইন পড়ে চালায়
  processPending(); // I2C master-এর পাঠানো 명령 চালায় (dispense/home/jog...)
  runMotion();      // framed non-blocking move এগিয়ে নেয় + keepalive দেখে
}
```
AVR-তে multitasking নেই — তাই loop দ্রুত ঘোরে আর প্রতিটি কাজ ছোট ছোট ধাপে করে।
**Blocking কাজ** (dispense, home, jog) চলাকালীন loop আটকে থাকে; তখন নতুন 명령 দেরিতে পাবে।

---

## ৫. ডেটা-ফ্লো: তিনটি আলাদা "ভাষা"

Nano একই সাথে **তিনটি ইন্টারফেস** বোঝে:

### ৫.১ USB Serial Console (9600 baud) — ফোন/PC (calibration jig)
লাইন-ভিত্তিক ASCII কমান্ড (`\n` বা `\r` দিয়ে শেষ)। প্রথম অক্ষর case-insensitive (`toupper`)।

| কমান্ড | কাজ | উত্তর |
|---|---|---|
| `P` / `p` | position + status জিজ্ঞেস | `POSITION  X = .. mm   Y = .. mm` + `status=..` |
| `?` | help | কমান্ড লিস্ট |
| `H` / `h` | home (limit switch দরকার) | POSITION + status |
| `x+3.5`, `x-2`, `y+10`, `y-0.5` | relative jog (ভগ্নাংশ mm) | POSITION + status |
| `J dx dy` | relative move (homed লাগে) | status |
| `G x y` | absolute move (homed লাগে) | status |
| `S` | এখনই থামাও | `Stopped.` + POSITION |
| `D 5` | tray 5 dispense (নিজেই home করে) | ১০-ধাপের লগ + status |
| `on` | motor enable | `Motors on.` |
| `r 5` | app-এর calibration record (Nano কিছু সেভ করে না) | `RECORDED` |

> **App কেন `P` পাঠায়?** App connect করার সময় `P` পাঠিয়ে `POSITION` লাইনের অপেক্ষা করে —
> এই লাইনটা পেলেই "connected"। তাই `P` কাজ না করলে app-এ "controller sent no data" দেখায়।

### ৫.২ I2C — Legacy (পুরোনো ESP32 v2) — `v6.ino:508-528, 595-599`
```
Master WRITE: [tray]          (এক byte, 1..15)
Master READ : [status]        (এক byte: 0 READY, 1 BUSY, 2 DONE, 3 ERROR)
```
`first != 0xA5` হলে Nano ধরে নেয় এটা legacy। v5-এর সাথে **হুবহু compatible**।

### ৫.৩ I2C — Framed (নতুন ESP32 v3 / bridge) — `v6.ino:530-592, 601-625`
```
Master WRITE: [0xA5, opcode, args...]
Master READ : 12 bytes
  [0]     status (0..3)
  [1]     flags: bit0 homed, bit1 X-limit, bit2 Y-limit
  [2..5]  X position (int32 LE, steps)
  [6..9]  Y position (int32 LE, steps)
  [10..11] last error (uint16 LE)
```
| opcode | কাজ |
|---|---|
| `0x01` PING | keepalive |
| `0x02` STATUS | state পড়া |
| `0x10` HOME | home |
| `0x11` JOG_X + int16 | X relative (steps) |
| `0x12` JOG_Y + int16 | Y relative (steps) |
| `0x13` GOTO + int16 X + int16 Y | absolute |
| `0x14` STOP | থামাও |
| `0x20` DISPENSE + tray | dispense |

**Keepalive:** framed move চলাকালীন master প্রতি ≤5s `PING` না পাঠালে Nano নিজে থেমে যায় (`ERR_HEARTBEAT`) — master মরে গেলে মেশিন দৌড়াবে না।

> **কেন দুই protocol?** পুরোনো মেশিনের ESP32 v2 ভাঙা যাবে না, আবার নতুন bridge-এর
> position/limit/error দরকার — তাই prefix `0xA5` (tray 1..15-এর সাথে conflict করে না) দিয়ে auto-detect।

---

## ৬. Dispense কীভাবে হয় (১০ ধাপ) — `v6.ino:405-487`

কেউ `D 5` (USB) বা legacy tray byte বা framed `OP_DISPENSE` দিলে:

| ধাপ | কাজ | কোড |
|---|---|---|
| 0 | tray number যাচাই; না থাকলে `ERROR` | 406-411 |
| — | motor enable; servo attach+closed (প্রথমবার); 800ms | 413-419 |
| 1 | **Home** (limit পর্যন্ত) | 421-427 |
| 2 | tray-র (X, Y) target হিসাব; **pre-pull** = (X, Y−250 steps) | 429-443 |
| 3 | servo **open** (20°), 3s | 445-447 |
| 4 | **clear** = Y+250 steps | 449-451 |
| 5 | servo **close** (165°), 3s | 453-455 |
| 6 | **door** = (202, 452+250 steps) | 457-461 |
| 7 | servo **open** (20°), 3s (পণ্য বের হয়) | 463-465 |
| 8 | door থেকে **retract** = Y−250 steps | 467-469 |
| 9 | servo **close** (165°), 3s | 471-473 |
| 10 | **Home** আবার | 475-481 |
| — | motor disable; `STATUS_DONE` | 483-486 |

**Tray table (compiled-in):** `v6.ino:103-120`
```
tray:  1        2      3         4       5        6       7       8
X,Y : 199,56  2,60  245,195   43,202  207,312  2,327   3,458   205,588
tray 9–15 = -1,-1 (recorded নয় → dispense করলে ERROR)
```
**গণিত:** `STEPS_PER_MM = 40.4368` (মোটর+lead screw অনুযায়ী)। ১ mm = ~40.44 step।
`verticalOffset = 250` steps ≈ 6.2 mm (tray-র উপরে/নিচে clearance)।
`MAX_X_MM=300`, `MAX_Y_MM=620` — soft limit।

---

## ৭. Homing — `v6.ino:296-333`

```
homeAxes():
  stepperX.move(-1000000); stepperY.move(-1000000);   // ঋণাত্মক দিকে চলতে থাকে
  যতক্ষণ (X_limit == HIGH  OR  Y_limit == LOW):
      যেটা এখনো limit-এ পৌঁছায়নি, সেটা run() করাও
      60s পেরোলে → timeout, homed=false, ERR_HOMING_TIMEOUT
  দুটোই limit-এ পৌঁছালে → currentPosition(0,0), homed=true
```
- **কেন এই polarity?** বাস্তব switch-এর তার Normally-Open/NC অনুযায়ী: X switch চাপলে pin LOW হয় (তাই HIGH মানে "এখনো হয়নি"), আর Y switch চাপলে pin HIGH হয় (তাই LOW মানে "এখনো হয়নি")।
- **সমস্যা হলে:** limit-এর তার/switch উল্টো থাকলে homing-এ মোটর সীমাহীন দিকে ছুটবে — কিন্তু 60s timeout রক্ষা করে। `[HOMING]` লগে X_LIMIT/Y_LIMIT মান দেখে ঠিক করা যায়।

**v5-এর সাথে পার্থক্য:** v5 power-up-এ নিজেই home করত এবং timeout ছিল না (limit নষ্ট হলে অসীম loop)। v6c-তে boot-এ home হয় না (bench-safe) এবং 60s timeout আছে।

---

## ৮. Soft limit ও jog — `v6.ino:194-211`

- **homed হলে:** target অবশ্যই `0..MAX` এর ভিতরে (`validTarget`) — homed `0`-কে ভিত্তি ধরে।
- **homed না হলে (jog):** symmetric `-MAX..+MAX` (`validJigTarget`) — কারণ home ছাড়া আসল 0 অজানা, তাই operator দেখে দেখে অল্প অল্প jog করে origin খোঁজে।
- **limit-এর বাইরে গেলে:** `BLOCKED outside soft limits.` + POSITION (app এটাকে `LIMIT_REACHED` ধরে)।

---

## ৯. Status ও Error — `v6.ino:129-143`

**Status (0–3):** `0 READY`, `1 BUSY`, `2 DONE`, `3 ERROR`

**Error (`err=`):**
| কোড | মানে |
|---|---|
| 0 | OK |
| 1 | INVALID_TRAY — tray নেই/recorded নয় |
| 2 | HOMING_TIMEOUT — 60s-এ limit পায়নি |
| 3 | NOT_HOMED — home ছাড়া J/G |
| 4 | LIMIT — soft limit-এর বাইরে |
| 5 | BAD_FRAME — I2C frame ছোট/ভুল |
| 6 | BAD_COMMAND — অজানা opcode |
| 7 | HEARTBEAT — keepalive হারিয়ে motion থেমেছে |

**Serial status line উদাহরণ:**
```
status=0 (READY) homed=0 X_steps=0 Y_steps=0 X_mm=0.0 Y_mm=0.0 fw=6c err=0
POSITION  X = 0.00 mm   Y = 0.00 mm
```

---

## ১০. Boot-এ কী ঘটে (ধাপে ধাপে) ও সমস্যা চেনা

| লক্ষণ | মানে |
|---|---|
| `LED_BUILTIN` ৩ বার blink → থামে | স্বাভাবিক boot |
| প্রতি কয়েক সেকেন্ডে আবার ৩ blink | **Nano reset-loop-এ** → 5V দুর্বল/brown-out (servo/মোটর/OTG power) |
| Driver গরম | AVR চলছে না (D8 float → A4988 ON) বা `ENABLE` wiring ভুল |
| App "controller sent no data" | Nano `P`-তে `POSITION` দিচ্ছে না — বোর্ড reset-এ/মৃত, D0/D1 লোড, বা ভুল baud |
| Homing 60s-এ timeout | limit switch তার/polarity ভুল |
| `BLOCKED outside soft limits.` | soft limit-এর বাইরে যেতে চাওয়া |

> **Power টিপ:** ফোনের USB-OTG VBUS দুর্বল হলে servo/মোটর চালু হওয়ার মুহূর্তে Nano brown-out
> করে reset-loop-এ পড়তে পারে। সমাধান: **powered USB hub**, বা servo-কে আলাদা 5V, বা
> মেশিনের নিজের 5V supply (common GND সহ)।
>
> **D8 safety:** `setup()`-এর প্রথম কাজই `ENABLE HIGH` — তাই reset-এর সময়ও driver বন্ধ থাকে।
> তবু সম্পূর্ণ নিরাপদ করতে **D8 (ENABLE) থেকে 5V-তে 10kΩ pull-up** লাগানো ভালো।

---

## ১১. v5 → v6c: কী যোগ/বদল হয়েছে (সংক্ষেপ)

| বিষয় | v5 | v6c |
|---|---|---|
| Boot-এ homing | হ্যাঁ | **না** (প্রথম dispense/home-এ) |
| Homing timeout | নেই (অসীম) | **60s** |
| USB console | নেই (শুধু debug print) | **P/H/J/G/S/D/on/x±/r/?** |
| I2C | শুধু legacy | legacy + **framed (0xA5)** |
| Position/error | নেই | status line + error code + 12-byte frame |
| Keepalive | — | framed move-এ **5s** |
| Soft limit | নেই | jog/goto-তে 0..300/620 |
| Servo at boot | attach+move+3s | **প্রথম dispense-এ attach** (brown-out এড়াতে) |
| Boot marker | — | **D13 ৩ blink** |
| Boot-এ POSITION | — | setup শেষে একবার print |
| ENABLE first | setup-এর মাঝে | **একদম শুরুতে** |
| Tray table/pins/sequence | — | **একই** (legacy compatible) |

---

## ১২. নতুনদের জন্য ধাপে ধাপে প্রথম পরীক্ষা

1. Nano-কে USB দিয়ে PC/ফোনে লাগাও। **LED ৩ বার blink** দেখো (না হলে power/board সমস্যা)।
2. Serial monitor খোলো **9600 baud, 8N1**, line ending `\n`।
3. `P` পাঠাও → `POSITION  X = 0.00 mm   Y = 0.00 mm` আর `status=... fw=6c` আসবে।
4. `x+5` পাঠাও → POSITION-এ X বাড়বে (মোটর তখনো নাও ঘুরতে পারে যদি 12V/motor বন্ধ থাকে — position counter তখনো বদলাবে)।
5. `H` পাঠাও → homing শুরু হবে; `[HOMING]` লগে limit মান দেখো। 60s-এ timeout হলে limit switch/তার ঠিক করো।
6. App-এ **Connect** → Calibrate স্ক্রিন → D-pad দিয়ে jog → `Save position`।
7. `Machine data` → `Copy C table` → `trayPositions[]`-এ বসিয়ে reflash করলে production dispense-এ নতুন tray ব্যবহার হবে।

---

## ১৩. রেফারেন্স (অফিসিয়াল/দরকারি লিংক)

- Arduino Nano (pinout, datasheet, schematic): https://docs.arduino.cc/hardware/nano/
- Arduino Nano pinout PDF: https://docs.arduino.cc/resources/pinouts/A000005-full-pinout.pdf
- Arduino Wire (I2C) লাইব্রেরি: https://www.arduino.cc/reference/en/language/functions/communication/wire/
- AccelStepper লাইব্রেরি: https://www.airspayce.com/mikem/arduino/AccelStepper/
- Arduino Servo লাইব্রেরি: https://www.arduino.cc/reference/en/libraries/servo/
- A4988 stepper driver (Pololu): https://www.pololu.com/product/1182
- CNC Shield v3 pinout: https://blog.protoneer.co.nz/arduino-cnc-shield/ (সাইটটি মাঝে মাঝে বন্ধ থাকে; pinout ছবি সার্চ করলেই পাওয়া যায়)
- ATmega328P datasheet: https://ww1.microchip.com/downloads/en/DeviceDoc/Atmel-7810-Automotive-Microcontrollers-ATmega328P_Datasheet.pdf

---

*এই নোটটি কোডের বর্তমান অবস্থা (`v6c`, `fw=6c`) অনুযায়ী লেখা। কোড বদলালে §১১-এর টেবিল আর pin map আপডেট করবেন।*
