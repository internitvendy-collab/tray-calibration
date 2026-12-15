# Vendroid Calibration — হার্ডওয়্যার সেটআপ ও টেস্ট গাইড

এই ফাইলটি অ্যাপের সোর্স কোড, `PLAN.md`, `NOTES.md` ও `README.md` বিশ্লেষণ করে তৈরি করা হয়েছে। রিপোজিটরিতে আগে আলাদা কোনো হার্ডওয়্যার সেটআপ/টেস্ট ডকুমেন্ট ছিল না — শুধু `NOTES.md`-এ অনুমান ও "এখনো টেস্ট হয়নি" তালিকা ছিল।

> গুরুত্বপূর্ণ: অ্যাপের দিকটি (Simulator + UI) স্বয়ংক্রিয়ভাবে যাচাই করা হয়েছে, কিন্তু **আসল হার্ডওয়্যার (ESP32 BLE, USB OTG, মোটর, লিমিট সুইচ, ই-স্টপ) এখনো এই রিপোতে বাস্তবে টেস্ট করা হয়নি**। এই গাইড সেই টেস্ট করার পদ্ধতি দেয়।

---

## ০. এক নজরে

- অ্যাপ নিজে মোটর চালায় না। এটি শুধু JSON কমান্ড পাঠায়; কন্ট্রোলার মোটর চালায়, নিজের পজিশন/লিমিট/ক্যালিব্রেশন রাখে এবং নিরাপত্তা মানে।
- দুটি আসল লিংক: **USB serial (OTG)** এবং **Bluetooth LE (Nordic UART Service)**। তৃতীয়টি **Simulator** — শুধু অ্যাপের ভেতরে।
- দুই লিংকেই একই মেসেজ: UTF-8 JSON, প্রতি লাইনে একটি object, LF (`\n`) দিয়ে শেষ।
- হার্ডওয়্যার টিমকে যা বানাতে হবে: একটি কন্ট্রোলার/ফার্মওয়্যার যা সেকশন ৬-এর প্রোটোকল মানে, এবং মেশিনের মোটর/সেন্সর নিরাপদভাবে চালায়।

---

## ১. সিস্টেম আর্কিটেকচার

```
┌──────────────────────────────┐
│ Android ফোন (Android 7+)      │
│  Connect স্ক্রিন              │
│  Calibrate স্ক্রিন            │
│  Session → MachineClient     │
└──────────────┬───────────────┘
               │
     ┌─────────┴──────────┐
     │                    │
 USB OTG              Bluetooth LE
 (USB serial)         (BLE UART: NUS/HM-10/custom)
     │                    │
┌────┴─────────┐   ┌──────┴────────┐
│ USB-UART /   │   │ ESP32/nRF     │
│ USB CDC      │   │ (BLE UART)     │
└────┬─────────┘   └──────┬────────┘
     │  UART 3.3V TTL     │ (ESP32 সরাসরি কন্ট্রোলার হলে UART নাও লাগতে পারে)
     └─────────┬──────────┘
               │
      ┌────────┴─────────┐
      │ মেশিন কন্ট্রোলার  │  ← ক্যালিব্রেশন, পজিশন, লিমিট, busy,
      │ (ফার্মওয়্যার)     │     pickup order, test, STOP এনফোর্স করে
      └────────┬─────────┘
               │
      ┌────────┴─────────┐
      │ মোটর ড্রাইভার,    │
      │ লিমিট সুইচ,       │
      │ ই-স্টপ/ইন্টারলক   │
      └──────────────────┘
```

অ্যাপের অনুমান (PLAN/NOTES অনুযায়ী):

- মুভমেন্ট X/Y; ধনাত্মক Y উপরে।
- Dispense (X/Y), pickup floor (Y) ও pickup ceiling (Y) পুরো মেশিনের জন্য একটাই। প্রতিটি ট্রের নিজস্ব X/Y পিকআপ পজিশন আছে; মেশিন বিভিন্ন ট্রে থেকে পণ্য তুলে এনে ওই একটিমাত্র `dispense` পজিশনে ডিসপেন্স করে। ট্রে ১ থেকে শুরু; ট্রের সংখ্যা মেশিন অনুযায়ী ৮–১০ বা তার কম-বেশি হতে পারে।
- ব্যবহার না করলে ট্রে কন্ট্রোলারের স্টেবল নিচের (down) অবস্থানে থাকে; অ্যাপ আলাদা home পয়েন্ট রাখে না।
- কন্ট্রোলার নিজেই `save_point`-এ তার বর্তমান পজিশন রেকর্ড করে।
- কন্ট্রোলার movement limit, pickup order, busy state এবং test flow মানে।
- লিংক/হার্টবিট কেটে গেলে কন্ট্রোলার **নিজে থেকেই** মোটর থামাবে।

---

## ২. কোন লিংক বেছে নেবেন

| বিষয় | USB (OTG) | Bluetooth LE |
|---|---|---|
| তার | লাগে (data cable + OTG adapter) | লাগে না |
| ফোনের সাপোর্ট | USB host/OTG থাকতে হবে | BLE 4.0+ (বেশিরভাগ ফোন) |
| কন্ট্রোলার | Arduino/ESP32 + USB-UART/CDC | ESP32/nRF (NUS/HM-10/custom BLE UART) |
| পারমিশন | Android USB access prompt | Nearby devices; Android 11-এ Location service |
| সাধারণ সমস্যা | cable/baud/OTG/power | UART service/properties, range, 20-byte chunking |
| উপযোগী | বেঞ্চ টেস্ট, স্থায়ী ইনস্টল | চলমান মেশিন, বারবার ব্যবহার |

---

## ৩. সাধারণ প্রয়োজন

অ্যাপে ইতিমধ্যে ডিক্লেয়ার করা আছে (AndroidManifest):

- `android.hardware.usb.host` (optional)
- `android.hardware.bluetooth_le` (optional)
- `BLUETOOTH_SCAN`, `BLUETOOTH_CONNECT` এবং পুরোনো Android-এর জন্য `BLUETOOTH`, `BLUETOOTH_ADMIN`, `ACCESS_FINE_LOCATION`

কন্ট্রোলারকে অবশ্যই:

1. সেকশন ৬-এর JSON প্রোটোকল মানতে হবে।
2. প্রতি ২ সেকেন্ডের `ping`-এর উত্তর দিতে হবে (মুভমেন্ট/টেস্ট চলাকালীনও)।
3. `stop` সবসময় প্রসেস করতে হবে, busy থাকলেও।
4. লিংক/হার্টবিট হারালে মোটর থামাতে হবে।

---

## ৪. অপশন A — USB (OTG) সেটআপ

### ৪.১ যা লাগবে

- Android ফোন (USB host/OTG সাপোর্ট)।
- USB **data cable** (চার্জিং-only নয়)।
- ফোনের পোর্ট অনুযায়ী OTG adapter (USB-C→USB-A বা micro-USB→USB-A)।
- কন্ট্রোলার বোর্ড: নেটিভ USB CDC (ESP32-S3/STM32 ইত্যাদি) অথবা Arduino/ESP32 + USB-UART bridge (CH340/CP2102/FTDI জাতীয়)।
- প্রয়োজনে powered USB hub (বোর্ডের current spike ফোনের OTG limit ছাড়ালে)।
- মেশিন পাশে: মোটর ড্রাইভার, আলাদা মোটর পাওয়ার, লিমিট সুইচ, হার্ডওয়্যার ই-স্টপ।

### ৪.২ ওয়্যারিং

```
ফোন (USB-C/micro-USB)
   │
 OTG adapter
   │
 USB data cable
   │
কন্ট্রোলার বোর্ড (USB port)
   │  UART (যদি আলাদা মেশিন কন্ট্রোলার থাকে)
   ├─ TX  → মেশিন কন্ট্রোলার RX
   ├─ RX  ← মেশিন কন্ট্রোলার TX
   └─ GND ↔ GND (অবশ্যই কমন)
```

নিয়ম:

- UART **3.3V TTL** হতে হবে; RS-232 ভোল্টেজ কখনো নয়।
- 5V লজিক (যেমন Arduino Uno/Nano) ↔ 3.3V ESP32 হলে **level shifter** বা অন্তত 5V→3.3V divider ব্যবহার করুন; সরাসরি 5V TX ESP32-এর RX-এ দেবেন না।
- **TX/RX ক্রস** করতে হবে; GND কমন না হলে ফ্রেম নষ্ট হবে।
- USB 5V এবং আলাদা পাওয়ার সাপ্লাই একসাথে back-feed করবেন না; ডিভাইসের ডেটাশিট দেখুন।
- মোটর পাওয়ার আলাদা রাখুন; ড্রাইভারের রেটিং, ফিউজ, flyback protection ও হার্ডওয়্যার ই-স্টপ মেশিন প্রস্তুতকারকের নিয়ম অনুযায়ী।

### ৪.৩ সিরিয়াল সেটিংস

- Baud: ফার্মওয়্যারের সাথে ঠিক মিলতে হবে; অ্যাপে ডিফল্ট `115200` (এডিটেবল)।
- ফরম্যাট: **8N1**, no flow control।
- প্রতি লাইনে UTF-8 JSON; `\n` (CRLF-ও গ্রহণযোগ্য)।
- বোর্ড পোর্ট খোলার সময় reset হতে পারে — অ্যাপ ৫ সেকেন্ড পর্যন্ত `get_config` আবার পাঠায়, তাই ফার্মওয়্যার boot শেষে দ্রুত পড়া শুরু করলেই হবে।
- invalid/অসম্পূর্ণ লাইন অ্যাপ উপেক্ষা করে; ২৫৬ KiB-এর বেশি লাইন ফেলে দেয়।

### ৪.৪ ফোনে কানেক্ট করার ধাপ

1. USB host/OTG সাপোর্ট আছে এমন ফোনে data cable + OTG দিয়ে বোর্ড লাগান।
2. অ্যাপ → **USB** → **Refresh devices**।
3. তালিকায় বোর্ড/অ্যাডাপ্টার দেখুন; না দেখালে সেকশন ৯ দেখুন।
4. বোর্ড বাছুন, baud মিলিয়ে দিন, **Connect**।
5. Android USB access চাইলে **Allow** (প্রয়োজনে "Always") দিন।
6. Connected হলে X/Y পজিশন ও পয়েন্ট তালিকা আসবে।

---

## ৫. অপশন B — Bluetooth LE (ESP32) সেটআপ

### ৫.১ যা লাগবে

- ESP32 dev board (BLE সাপোর্ট; Wi-Fi বন্ধ রাখলে current কম হয়)।
- ESP32 ↔ মেশিন কন্ট্রোলার UART (যদি ESP শুধু bridge হয়), অথবা ESP32 নিজেই কন্ট্রোলার।
- 3.3V TTL ওয়ারিং, কমন GND, দরকারে level shifter।
- ফোনে Bluetooth চালু; Android 11 বা পুরোনো হলে Location service চালু।

### ৫.২ BLE UART: NUS (প্রস্তাবিত) বা যেকোনো write/notify জোড়া

| অংশ | UUID | বৈশিষ্ট্য |
|---|---|---|
| NUS Service (প্রস্তাবিত) | `6e400001-b5a3-f393-e0a9-e50e24dcca9e` | — |
| RX (ফোন → ESP) | `6e400002-b5a3-f393-e0a9-e50e24dcca9e` | Write with response (বা without response) |
| TX (ESP → ফোন) | `6e400003-b5a3-f393-e0a9-e50e24dcca9e` | Notify (বা Indicate) |

- অ্যাপ scan-এ নাম থাকা BLE ডিভাইস এবং যেকোনো সার্ভিস অ্যাডভার্টাইজ করা ডিভাইস দেখায়; তালিকা থেকে নাম/ID দেখে বাছতে হবে।
- কানেক্ট করার পর অ্যাপ **সব সার্ভিস** ডিসকভার করে। NUS থাকলে সেটি প্রাধান্য পায়; না থাকলে HM-10 `FFE0/FFE1` অথবা এমন যেকোনো সার্ভিস বেছে নেয় যেখানে একটি writable ও একটি notify/indicate characteristic আছে। UUID একদম মিলতে হবে না।
- কোন PIN/pairing নেই; bonding ছাড়াই কাজ করতে হবে।
- অ্যাপ inbound characteristic-এ **subscribe** করে; তাই ফার্মওয়্যারে notify বা indicate থাকতে হবে।
- অ্যাপ MTU 247 চায় এবং পারলে `MTU - 3` বাইট পর্যন্ত এক write-এ পাঠায়; না পারলে **২০ বাইটের chunk**-এ পাঠায়। write-with-response সাপোর্ট করলে সেটি ব্যবহার করে; না করলে write-without-response-এ ফলব্যাক করে। ESP-কে এক বা একাধিক write জোড়া লাগিয়ে সম্পূর্ণ JSON বানাতে হবে।
- কানেক্টের পর notification সেট হতে ~৩৫০ ms অপেক্ষা করে প্রথম কমান্ড পাঠায়; `get_config` ৮ সেকেন্ড পর্যন্ত retry করে।
- ESP reply-এ LF (`\n`) দিলে ভালো; না দিলেও সম্পূর্ণ JSON object পাঠালে অ্যাপ পড়তে পারে। boot text উপেক্ষা করা হয়।
- ডিভাইসে writable + notify/indicate জোড়া না থাকলে অ্যাপ দেখায় "This device has no writable, notifying BLE UART characteristic."
- কানেক্ট হয় কিন্তু JSON reply না এলে অ্যাপ দেখায় "Connected to the Bluetooth device, but it sent no JSON reply." — তখন ফার্মওয়্যার `get_config`-এর উত্তর দিচ্ছে না; nRF Connect/LightBlue বা serial terminal দিয়ে যাচাই করুন।
- কানেকশন টাইমআউট: প্রায় ১২–১৫ সেকেন্ড; range ও পাওয়ার ঠিক রাখুন।

### ৫.৩ ওয়্যারিং (ESP bridge হলে)

```
ESP32                   মেশিন কন্ট্রোলার
GPIO TX  ────────────→  RX
GPIO RX  ←────────────  TX
GND      ↔────────────  GND
(3.3V TTL; দরকারে level shifter)
```

ESP32 যদি নিজেই কন্ট্রোলার হয়, তাহলে মোটর ড্রাইভার/লিমিট সুইচ/ই-স্টপ সরাসরি ESP32-এর নির্ধারিত পিনে, মেশিনের ইলেকট্রিক্যাল স্পেক অনুযায়ী।

### ৫.৪ ফোনে কানেক্ট করার ধাপ

1. ফোনে Bluetooth চালু করুন; ESP32-তে পাওয়ার দিন।
2. অ্যাপ → **Bluetooth**।
3. **Nearby devices** অনুমতি দিন; Android 11 বা পুরোনো হলে Location service চালু রাখুন।
4. **Scan for devices** → তালিকা থেকে ESP বাছুন।
5. **Connect** → Connected হলে পজিশন/কনফিগ আসবে।

---

## ৬. কন্ট্রোলার ফার্মওয়্যার চুক্তি (সবচেয়ে গুরুত্বপূর্ণ)

### ৬.১ মেসেজ ফরম্যাট

```json
{"id":7,"cmd":"jog","args":{"axis":"x","delta":5}}
{"id":7,"ok":true,"data":{}}
{"id":7,"ok":false,"error":"LIMIT_REACHED"}
{"event":"position","data":{"x":220,"y":250}}
```

- `id` সংখ্যা; reply-এ **একই id** ফেরত দিতে হবে।
- Reply কোনো পজিশন রিপোর্ট নয়; পজিশন আলাদা `position` event।
- লাইন শেষে `\n`; প্রতি লাইনে একটাই JSON object।

### ৬.২ কমান্ড

| cmd | args | সফল reply-এর data |
|---|---|---|
| `get_config` | `{}` | সম্পূর্ণ config |
| `save_settings` | `tray_count`, `padding` | নতুন config |
| `jog` | `axis` (`"x"`/`"y"`), `delta` | `{}` |
| `goto` | `point` | `{}` |
| `stop` | `{}` | `{}` |
| `save_point` | `point` | নতুন config |
| `test` | `tray` (নম্বর বা `"all"`) | `{}` |
| `ping` | `{}` | `{}` |

`pair`/`auth` প্রোটোকলে আছে, কিন্তু বর্তমান USB/Bluetooth লিংক এগুলো ব্যবহার করে না।

### ৬.৩ ইভেন্ট

| event | data |
|---|---|
| `position` | `{"x": num, "y": num}` (যেটা রিপোর্ট করবেন) |
| `busy` | `{"busy": true/false}` |
| `test_progress` | `{"tray": n, "ok": true}` অথবা `{"tray": n, "ok": false, "error": "NOT_SET"}` |
| `test_done` | `{"passed": n, "failed": n}` |

Movement শুরু/শেষে এবং `stop`-এর পরেও `position` ও `busy` রিপোর্ট করুন। অ্যাপ শুধু মেশিনের রিপোর্ট করা পজিশন দেখায়।

### ৬.৪ Config

```json
{
  "unit": "mm",
  "axes": ["x", "y"],
  "tray_count": 8,
  "padding": 5,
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
```

- `unit` খালি নয়; `tray_count` ≥ ১; `padding` ≥ ০।
- `axes`-এ শুধু `x`/`y`; যতগুলো axis দেবেন, ততগুলোর তীরই অ্যাপ দেখাবে।
- `steps` ঠিক **৩টি ধনাত্মক সংখ্যা** (Small, Medium, Big)।
- `limits`-এ ব্যবহৃত axis-এর `x_max`/`y_max`।
- পয়েন্ট না থাকলে "not set"। pickup পয়েন্টে শুধু `y` লাগে; `dispense` ও ট্রেতে সব axis লাগে।
- `dispense` পুরো মেশিনের জন্য একটিমাত্র ডিসপেন্স পজিশন; প্রতিটি `tray:<n>` ওই ট্রের পিকআপ পজিশন।
- `point` id: `dispense`, `pickup_floor`, `pickup_ceil`, `tray:<n>`।

### ৬.৫ আচরণের নিয়ম

- ইউনিট, limit, step হার্ডকোড নয় — config থেকেই অ্যাপ দেখায়।
- `jog`/`goto` limit ছাড়ালে `LIMIT_REACHED`; সেভ না থাকা পয়েন্টে `goto`/single test দিলে `NOT_SET`।
- `save_point`-এ কন্ট্রোলার **নিজের বর্তমান পজিশন** সেভ করে এবং আপডেটেড config ফেরত দেয়।
- Pickup floor অবশ্যই pickup ceiling-এর নিচে; উল্টো হলে `LIMIT_REACHED` (অ্যাপও ক্লায়েন্ট সাইডে আটকায়)।
- `save_settings`-এ ট্রে সংখ্যা কমালে সেই ট্রের পুরোনো পয়েন্ট বাদ দিন (অ্যাপ সীমার বাইরের পয়েন্ট উপেক্ষা করে)।
- busy থাকলে নতুন movement কমান্ড `BUSY`; কিন্তু `ping` ও `stop` **সবসময়** reply করবে।
- Test: `test` reply-এর আগে/পরে `test_progress` আসতে পারে; শেষে `test_done`, তারপর `busy:false`। `stop` করলে আর কোনো পুরোনো রান-এর event পাঠাবেন না।
- পিং: প্রতি ২ সেকেন্ড; ৫ সেকেন্ড কোনো reply না এলে অ্যাপ link lost ধরে কন্ট্রোল বন্ধ করে। তাই দীর্ঘ কাজেও reply দিতে হবে।
- ক্যালিব্রেশন কন্ট্রোলারের নন-ভোলাটাইল স্টোরেজে থাকা উচিত (পাওয়ার সাইকেলের পরও)।
- লিংক/হার্টবিট কেটে গেলে মোটর থামানো ও `busy:false` — কন্ট্রোলারের দায়িত্ব।

### ৬.৬ Errors

`BAD_PIN`, `BAD_TOKEN`, `BUSY`, `LIMIT_REACHED`, `NOT_SET`, `HARDWARE`

অজানা/অপ্রত্যাশিত অভ্যন্তরীণ সমস্যায় `HARDWARE` দিন; অ্যাপ ব্যবহারকারীকে সহজ বাক্যে দেখাবে।

### ৬.৭ ফ্রেমিং ও সীমা

- USB: 8N1, no flow control; UTF-8 JSON + LF; ২৫৬ KiB-এর বড় লাইন বাদ।
- BLE: JSON; LF দিলে ভালো, না দিলেও সম্পূর্ণ JSON object গ্রহণযোগ্য; এক/একাধিক write-এর chunk reassembly; inbound notify/indicate।
- অসম্পূর্ণ/ভুল UTF-8 ফ্রেম অ্যাপ উপেক্ষা করে; boot-এর সময় ফার্মওয়্যার যা খুশি প্রিন্ট করতে পারে (JSON নয় এমন লেখা বাদ যাবে)।

### ৬.৮ উদাহরণ সিকোয়েন্স

Connect:

```
→ {"id":1,"cmd":"get_config","args":{}}
← {"id":1,"ok":true,"data":{...config...}}
← {"event":"position","data":{"x":0,"y":0}}
← {"event":"busy","data":{"busy":false}}
```

Jog:

```
→ {"id":2,"cmd":"jog","args":{"axis":"y","delta":5}}
← {"id":2,"ok":true,"data":{}}
← {"event":"busy","data":{"busy":true}}
← {"event":"position","data":{"x":0,"y":5}}
← {"event":"busy","data":{"busy":false}}
```

Test all:

```
→ {"id":3,"cmd":"test","args":{"tray":"all"}}
← {"id":3,"ok":true,"data":{}}
← {"event":"busy","data":{"busy":true}}
← {"event":"test_progress","data":{"tray":1,"ok":true}}
← {"event":"test_progress","data":{"tray":2,"ok":false,"error":"NOT_SET"}}
← {"event":"test_progress","data":{"tray":3,"ok":false,"error":"HARDWARE"}}
← {"event":"test_done","data":{"passed":1,"failed":2}}
← {"event":"busy","data":{"busy":false}}
```

Stop:

```
→ {"id":4,"cmd":"stop","args":{}}
← {"id":4,"ok":true,"data":{}}
← {"event":"position","data":{"x":0,"y":5}}
← {"event":"busy","data":{"busy":false}}
```

---

## ৭. টেস্ট পরিকল্পনা (ধাপে ধাপে)

### Stage 0 — অ্যাপ শুধু (হার্ডওয়্যার ছাড়া)

1. `flutter test` চালান (কোর লজিক টেস্ট)।
2. ফোনে অ্যাপ খুলে **Simulator** দিয়ে পুরো ফ্লো করুন: jog, সব পয়েন্ট সেভ, Add tray, single/all-tray test, STOP, Go to saved, settings।
3. চাইলে সম্পূর্ণ স্বয়ংক্রিয় ফোন-ওয়াকথ্রু:

```sh
flutter devices
flutter test integration_test/sim_walkthrough_test.dart -d <device-id>
```

এটি ফোনের স্ক্রিনে `STEP n/35` ব্যানার দেখিয়ে ৩৫টি ধাপ যাচাই করে: ৮টি ট্রে দিয়ে শুরু, dispense/floor/ceiling ও প্রতিটি ট্রে আলাদা X পজিশনে সেভ, তারপর ১০টি ট্রে পর্যন্ত বাড়ানো।

Stage 0 পাস = অ্যাপ, UI, Session, Simulator ঠিক আছে; হার্ডওয়্যার নয়।

### Stage 1 — লিংক বেঞ্চ টেস্ট (মোটর বিচ্ছিন্ন)

ফার্মওয়্যার এমনভাবে বানান যাতে মোটর আউটপুট বন্ধ থাকে, শুধু প্রোটোকল ও সিমুলেটেড পজিশন চলে।

USB:

1. বোর্ড ফোন/PC-তে লাগিয়ে serial terminal দিয়ে প্রথমে যাচাই করুন:
   পাঠান `{"id":1,"cmd":"get_config","args":{}}`
   আশা: এক লাইনে `{"id":1,"ok":true,"data":{...}}`।
2. ফোনে অ্যাপ → USB → ডিভাইস বাছাই → baud → Connect।
3. যাচাই করুন: Connected, config থেকে unit/axes/steps/limits/trays এসেছে, error banner নেই।
4. ৩০ সেকেন্ড অপেক্ষা করুন — ping-এর কারণে কানেকশন টিকে থাকবে; কেটে গেলে heartbeat/blocking সমস্যা।
5. প্রতিটি axis-এ ± এক ধাপ jog; `position` event-এ মান পাল্টাচ্ছে কি না দেখুন।
6. limit-এর বাইরে jog → `LIMIT_REACHED` বার্তা।
7. `dispense`, pickup floor/ceiling ও প্রতিটি ট্রে সেভ করুন; config-এ `dispense` ও প্রতিটি ট্রের পজিশন ঠিকভাবে আছে কি না দেখুন।
8. `Go to saved`; সিমুলেটেড পজিশন ফিরছে কি না দেখুন।
9. Test single/all; `test_progress` ও `test_done` ঠিকভাবে UI-তে দেখাচ্ছে কি না দেখুন।
10. Busy চলাকালীন STOP; reply ও `busy:false`।
11. বোর্ড unplug/replug → Retry; অথবা Change connection → আবার Connect।

BLE:

1. ESP32 ফ্ল্যাশ করুন (BLE UART + প্রোটোকল, মোটর আউটপুট বন্ধ)।
2. প্রথমে **nRF Connect / LightBlue** দিয়ে দেখুন: কোনো UART-like service-এ write characteristic এবং notify/indicate characteristic আছে কি না। NUS হলে `6e400002` write, `6e400003` notify/indicate।
3. RX/write characteristic-এ লিখুন `{"id":1,"cmd":"get_config","args":{}}`; TX notification-এ JSON reply আসছে কি না দেখুন (LF থাকা/না থাকা দুটোই চলবে, তবে সম্পূর্ণ JSON হতে হবে)।
4. ফোনে অ্যাপ → Bluetooth → Scan → ESP বাছাই → Connect।
5. USB-এর ৩–১১ ধাপ একইভাবে করুন।
6. Range/পাওয়ার যাচাই: কয়েক মিটার দূরত্ব, দেয়াল/মোটর চালু অবস্থায় সংযোগ স্থিতিশীল কি না।

Stage 1 পাস = লিংক + প্রোটোকল ঠিক; মোটর এখনো নয়।

### Stage 2 — মোটর ড্রাই রান (লোড ছাড়া)

1. মোটর যান্ত্রিক লোড থেকে বিচ্ছিন্ন করুন; লিমিট সুইচ ও হার্ডওয়্যার ই-স্টপ সংযুক্ত করুন।
2. ছোট step ও কম গতিতে jog করুন; দিক ঠিক আছে কি না (Y ধনাত্মক = উপরে) দেখুন।
3. প্রতিটি limit-এ পৌঁছে মেশিন থামছে ও অ্যাপ `LIMIT_REACHED`/সঠিক পজিশন দেখাচ্ছে কি না দেখুন।
4. টেস্ট চলাকালীন STOP, লিংক কেটে দেওয়া, অ্যাপ background/ফোন lock — প্রতিটি ক্ষেত্রে মোটর থামছে কি না যাচাই করুন।
5. বোর্ড পাওয়ার সাইকেল → আবার connect → সেভ করা পয়েন্ট টিকে আছে কি না দেখুন।

### Stage 3 — আসল মেশিনে ক্যালিব্রেশন

1. এরিয়া খালি রাখুন; ই-স্টপ হাতের কাছে; একজন দ্বিতীয় পর্যবেক্ষক রাখুন।
2. Tray settings-এ ট্রে সংখ্যা ও padding দিন।
3. `Dispense` (একটাই কমন ড্রপ-অফ পজিশন), Pickup floor (নিচে), pickup ceiling (উপরে), তারপর প্রতিটি ট্রে সেভ করুন।
4. Go to saved দিয়ে প্রতিটি পজিশন যাচাই করুন।
5. Single tray → All trays; ফল ও ব্যর্থতার কারণ দেখুন।
6. STOP, background, cable/power cut — নিরাপত্তা আচরণ যাচাই করুন।
7. বোর্ড রিবুটের পর ক্যালিব্রেশন ও ট্রে সংখ্যা একই আছে কি না দেখুন।

### ৭.৬ Acceptance checklist

- [ ] লিংক কানেক্ট/ডিসকানেক্ট ও Retry কাজ করে
- [ ] `get_config` সঠিক unit/axes/limits/steps/trays দেয়
- [ ] jog-এ এক ট্যাপ = এক ধাপ; position event আসে
- [ ] limit ছাড়ালে `LIMIT_REACHED`
- [ ] save_point reply-এ পয়েন্টসহ config আসে; পাওয়ার সাইকেলে টেকে
- [ ] `dispense` ও প্রতিটি ট্রের পজিশন সেভ হয় এবং বিভিন্ন ট্রে থেকে পণ্য এনে ওই একটি `dispense` পজিশনে ডিসপেন্স করে
- [ ] goto সেভ করা পজিশনে ফেরে; না থাকলে `NOT_SET`
- [ ] pickup floor < ceiling নিয়ম দুদিকেই মানা হয়
- [ ] Add tray/save_settings মেশিন কনফার্ম করে
- [ ] test single/all: progress, done, ব্যর্থতার কারণ
- [ ] busy-তে STOP; reply; busy:false; নতুন মুভমেন্ট বন্ধ
- [ ] ২ সেকেন্ড ping-এ উত্তর; ৫ সেকেন্ড নীরবতায় অ্যাপ disconnect
- [ ] লিংক কেটে দিলে কন্ট্রোলার নিজে মোটর থামায়
- [ ] background/ফোন lock-এ অ্যাপ stop পাঠায়
- [ ] reconnect-এ আগের ক্যালিব্রেশন অটুট
- [ ] দীর্ঘ টেস্টে (১০+ মিনিট) কানেকশন ও ফ্রেমিং স্থিতিশীল

---

## ৮. নিরাপত্তা

- অ্যাপের STOP ও background STOP **best-effort**; আসল সুরক্ষা **হার্ডওয়্যার ই-স্টপ/ইন্টারলক**।
- কন্ট্রোলারকে লিংক/হার্টবিট হারালে স্বাধীনভাবে মোটর থামাতে হবে — USB/BLE বোর্ড পাওয়ার থাকলেও।
- একবারে এক ধাপ মুভমেন্ট; press-and-hold নেই; তবুও হাত/শরীর মেশিনের চলার পথে রাখবেন না।
- মোটর সাপ্লাই, ফিউজ, current limit, flyback diode, তারের gauge — মেশিনের স্পেক অনুযায়ী।
- কমন গ্রাউন্ড ও level shifting ছাড়া 3.3V/5V মিশাবেন না; USB back-feed নয়।
- ফোন চার্জিং অবস্থায় OTG behavior ভিন্ন হতে পারে; টেস্টে ব্যাটারি/পাওয়ার স্ট্যাবিলিটি দেখুন।
- মোটর চালুর সময় ফোনের USB cable নাড়াবেন না; vibration-এ কানেকশন কেটে গেলে কন্ট্রোলার থামছে কি না নিশ্চিত করুন।

---

## ৯. সমস্যা ও সমাধান (হার্ডওয়্যার)

| লক্ষণ | সম্ভাব্য কারণ | সমাধান |
|---|---|---|
| USB ডিভাইস তালিকায় নেই | OTG/data cable সমস্যা; ফোনে USB host নেই; অ্যাডাপ্টার unsupported | data cable + OTG বদলান; অন্য ফোনে দেখুন; powered hub |
| USB access denied | permission দেননি | আবার Connect → Allow; Android settings-এ permission |
| "Another connection is using this USB device" | অন্য অ্যাপ/পুরোনো সেশন পোর্ট ধরে আছে | অ্যাপ/সিরিয়াল টার্মিনাল বন্ধ করে আবার চেষ্টা |
| Connected কিন্তু garbage/কোনো reply নেই | baud ভুল; TX/RX উল্টো; GND নেই; 5V/3.3V mismatch | baud মেলান; TX/RX ক্রস; কমন GND; level shifter |
| বোর্ড reset হয়ে config আসে না | port খোলার সময় reset; firmware দেরিতে ready | দ্রুত boot/read শুরু করুন; অ্যাপ ৫ সেকেন্ড retry করে |
| BLE scan-এ ডিভাইস নেই | ESP advertise করছে না; permission/Location বন্ধ; range | advertising চালু; অনুমতি/Location; কাছে আসুন |
| BLE service/properties missing | writable বা notify/indicate characteristic নেই, বা ভুল property | write + notify/indicate জোড়া আছে কি না যাচাই; NUS হলে RX/TX UUID দেখুন |
| Connected কিন্তু JSON reply নেই | লিংক ঠিক, ফার্মওয়্যার `get_config`-এর উত্তর দিচ্ছে না | nRF Connect/serial-এ একই JSON পাঠিয়ে reply যাচাই; firmware handler যোগ করুন |
| কানেক্ট হয়েই কেটে যায় | ২০-বাইট write ব্যর্থ; MTU/power | write with/without response যাচাই; power/range; notification নিশ্চিত |
| JSON ভাঙা/অর্ধেক | chunk reassembly নেই; ভুল UTF-8 | write/notify chunk জোড়া লাগান; সম্পূর্ণ JSON object পাঠান |
| মুভমেন্টের সময় কানেকশন drop | ping reply ব্লক হচ্ছে | motion loop-এ ping/stop প্রসেস করুন |
| STOP-এর পরও নড়ছে | hardware stop নয়, শুধু software | কন্ট্রোলারে watchdog/hardware interlock; মোটর পাওয়ার কাট |
| সব টেস্ট ফেল | পয়েন্ট সেভ নেই; limit/order ভুল | পয়েন্ট সেভ; নিয়ম মেনে config যাচাই |

---

## ১০. টেস্ট রেকর্ড টেমপ্লেট

| তারিখ | ফোন/Android | ফার্মওয়্যার সংস্করণ | লিংক | টেস্ট (Stage) | ফলাফল | মন্তব্য |
|---|---|---|---|---|---|---|
|  |  |  | USB / BLE | 0/1/2/3 | PASS/FAIL |  |

প্রতিটি FAIL-এর জন্য: কোন ধাপ, কোন কমান্ড, পাঠানো JSON, পাওয়া reply/event, সময় — লিখে রাখুন।

---

## ১১. রিপোর বর্তমান অবস্থা ও সীমাবদ্ধতা

- অ্যাপের ২ স্ক্রিন, Session, MachineClient, Simulator, USB/BLE লিংক কোড রিপোতে আছে।
- **কোনো ফার্মওয়্যার, ওয়্যারিং ডায়াগ্রাম বা `tool/mock_machine.dart` এই মুহূর্তে রিপোতে নেই** (`tool/` খালি), যদিও কোড-কমেন্টে এর উল্লেখ আছে। এই গাইড সেই ফাঁক পূরণের চুক্তি ও টেস্ট-প্ল্যান দেয়।
- `NOTES.md` অনুযায়ী এখনো বাস্তবে টেস্ট হয়নি: APK ইনস্টল/প্রথম লঞ্চ, Android vendor পার্থক্য, ESP32 BLE UART (NUS/HM-10/custom) scanning/bonding/reconnect, USB OTG enumeration/permission/baud, আসল মোটর, limit switch, pickup clearance, STOP timing, watchdog, পাওয়ার সাইকেল।
- অ্যাপের Simulator, UI ফ্লো, প্রোটোকল পার্সিং, framing, session/heartbeat — এগুলো অটোমেটেড টেস্ট ও ফোনের on-device walkthrough-এ যাচাই করা হয়েছে।
