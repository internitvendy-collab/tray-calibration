# Vendroid Calibration — বাংলা ব্যবহার নির্দেশিকা

এই ডকুমেন্টে অ্যাপটি চালানো, মোবাইলের সাথে কানেক্ট করা, ট্রে ক্যালিব্রেট করা, টেস্ট করা এবং সমস্যা সমাধানের পুরো প্রসেস ধাপে ধাপে বাংলায় লেখা আছে।

---

## ১. সিস্টেম পরিচিতি

Vendroid Calibration একটি Android অ্যাপ (Flutter দিয়ে তৈরি)। এর একটাই কাজ: ভেন্ডিং মেশিনের ট্রে ক্যালিব্রেট করা। ব্যবহারকারীকে কোনো কোঅর্ডিনেট টাইপ করতে হয় না — শুধু পয়েন্ট বেছে নিয়ে তীর চেপে মেশিন সরায়, তারপর **Save position** দিয়ে সেভ করে এবং **Test** দিয়ে যাচাই করে।

মোট **২টি স্ক্রিন**:

| স্ক্রিন | কাজ |
|---|---|
| **Connect** | কীভাবে মেশিনে যুক্ত হবেন (Bluetooth / USB / Simulator) |
| **Calibrate** | পয়েন্ট সেট, সরানো, সেভ, টেস্ট |

তিন ধরনের কানেকশনই একই মেসেজ প্রোটোকল ব্যবহার করে, তাই স্ক্রিন জানে না কোন লিংক চালু আছে।

**গুরুত্বপূর্ণ:** আসল ক্যালিব্রেশন ডেটা মেশিন/কন্ট্রোলার নিজের কাছে রাখে। অ্যাপ শুধু কমান্ড পাঠায় এবং মেশিন যা জানায় তা দেখায়। Simulator-এর ডেটা কখনোই Bluetooth/USB ডিভাইসে কপি হয় না।

---

## ২. যা যা লাগবে

- Android 7.0 বা তার পরের ফোন।
- তিনটির যেকোনো একটি:
  - **Simulator** — কোনো হার্ডওয়্যার লাগে না, শেখা/পরীক্ষার জন্য।
  - **Bluetooth** — ESP32 কন্ট্রোলার (NUS সবচেয়ে ভালো; HM-10 বা কাস্টম BLE UART-ও চলবে)।
  - **USB** — Arduino/ESP32 + USB data cable + প্রয়োজনে OTG adapter।

> নোট: Wi-Fi এই অ্যাপে নেই। প্রোটোকলে `pair`/`auth` থাকলেও বর্তমান Bluetooth/USB লিংক PIN বা টোকেন ব্যবহার করে না।

---

## ৩. ইনস্টল ও বিল্ড

ফোনে USB debugging চালু থাকলে তৈরি করা APK ইনস্টল করুন:

```sh
adb install -r build/app/outputs/flutter-apk/app-release.apk
```

`--split-per-abi` দিয়ে বানালে আলাদা ফাইল তৈরি হয়; arm64 ফোনের জন্য:

```sh
adb install -r build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
```

সোর্স থেকে বিল্ড করতে (Flutter 3.50.3 / Dart 3.14.3 / Android SDK Platform 37.0 / JDK 21):

```sh
flutter pub get
flutter analyze
flutter test
flutter build apk --release
```

> রিলিজ APK-টি লোকাল টেস্টের জন্য Android debug key দিয়ে সাইন করা — বিতরণের জন্য নয়।

---

## ৪. অ্যাপের দুই স্ক্রিন

### Connect স্ক্রিন
- তিনটি কার্ড: **Bluetooth**, **USB**, **Simulator**।
- শুধু লিংক বেছে নিলে **Connect** বাটন চালু হয়।
- অ্যাপ শেষবারের পছন্দ ও ডিভাইস সেটিংস মনে রাখে, কিন্তু **নিজে থেকে কখনো কানেক্ট হয় না**।

### Calibrate স্ক্রিন
- উপরে স্ট্যাটাস: Connected / Machine busy / Disconnected এবং কত পয়েন্ট সেভ হয়েছে।
- **Point** ড্রপডাউন: Dispense, Pickup floor, Pickup ceiling, Tray 1…N।
- মেশিনের রিপোর্ট করা **X / Y** পজিশন।
- Stage map (পয়েন্টের ভিজ্যুয়াল ম্যাপ), তীর (Dpad), **STOP**, step size (Small / Medium / Big)।
- **Save position**, **Go to saved**, **Test ▾**।
- নিচে **Saved points** তালিকা + **Add tray**।
- উপরের ডানে: কানেকশন বদলানোর আইকন (swap), STOP আইকন (কানেক্ট থাকলে সবসময়, busy হলে ভরাট), এবং **Tray settings** (gear)।

---

## ৫. মোবাইলের সাথে কানেক্ট করার প্রসেস

### ৫.১ Simulator (হার্ডওয়্যার ছাড়া)

1. Connect স্ক্রিনে **Simulator** বাছুন।
2. **Connect** চাপুন। কোনো হার্ডওয়্যারে কিছু যায় না।
3. এবার ক্যালিব্রেশন ধাপগুলো অনুসরণ করুন।
4. শেখার জন্য **Add tray** দিয়ে ট্রে সংখ্যা Tray 3 পর্যন্ত বাড়িয়ে সেটি সেভ করুন; **Test → This tray** চালালে ইচ্ছাকৃতভাবে ফেল দেখাবে।
5. Simulator-এর পয়েন্ট শুধু অ্যাপ খোলা থাকা পর্যন্ত মেমরিতে থাকে; অ্যাপ বন্ধ হলে রিসেট হয়।

### ৫.২ Bluetooth (ESP32)

1. ফোনে **Bluetooth** চালু করুন এবং ESP32 কন্ট্রোলারে পাওয়ার দিন।
2. অ্যাপে **Bluetooth** বাছুন।
3. Android অনুমতি চাইলে **Nearby devices** অনুমতি দিন। Android 11 বা পুরোনো হলে **Location** অনুমতিও লাগবে এবং Location service চালু থাকতে হবে।
4. **Scan for devices** চাপুন।
5. তালিকা থেকে আপনার ESP কন্ট্রোলার বাছুন।
6. **Connect** চাপুন। কোনো PIN লাগে না।

ESP32-তে **Nordic UART Service (NUS)** থাকলে সবচেয়ে ভালো; না থাকলেও অ্যাপ নিজে থেকেই HM-10 (`FFE0/FFE1`) বা এমন যেকোনো সার্ভিস খুঁজে নেয় যেখানে একটি writable ও একটি notify/indicate characteristic আছে:

| অংশ | UUID |
|---|---|
| NUS Service (প্রস্তাবিত) | `6e400001-b5a3-f393-e0a9-e50e24dcca9e` |
| RX (অ্যাপ → ESP) | `6e400002-b5a3-f393-e0a9-e50e24dcca9e` |
| TX (ESP → অ্যাপ) | `6e400003-b5a3-f393-e0a9-e50e24dcca9e` |

- অ্যাপ সব সার্ভিস/ক্যারেক্টারিস্টিক ডিসকভার করে NUS, HM-10 বা কাস্টম UART অটো-সিলেক্ট করে; UUID একদম মিলতে হবে না।
- অ্যাপ MTU 247 চায় এবং পারলে `MTU - 3` বাইট পর্যন্ত এক write-এ পাঠায়; না পারলে ২০ বাইটের chunk-এ পাঠায়। write-with-response সম্ভব হলে সেটা, না হলে write-without-response ব্যবহার করে।
- কানেক্টের পর notification সেট হতে ~৩৫০ ms সময় দেওয়া হয়, তারপর `get_config` পাঠানো হয় (৮ সেকেন্ড পর্যন্ত retry)।
- ESP reply-এ LF (`\n`) দিলে ভালো; না দিলেও সম্পূর্ণ JSON object হলেই অ্যাপ পড়তে পারে। boot text উপেক্ষা করা হয়।
- শুধু নাম থাকা বা কোনো সার্ভিস অ্যাডভার্টাইজ করা BLE ডিভাইসগুলো scan তালিকায় আসে।
- ডিভাইসে writable + notify/indicate জোড়া না থাকলে অ্যাপ দেখাবে: "This device has no writable, notifying BLE UART characteristic. Check the ESP firmware."
- কানেক্ট হয় কিন্তু JSON reply না এলে অ্যাপ দেখাবে: "Connected to the Bluetooth device, but it sent no JSON reply…" — তখন ফার্মওয়্যার `get_config`-এর উত্তর দিচ্ছে না; nRF Connect/LightBlue বা serial terminal দিয়ে যাচাই করুন।

### ৫.৩ USB (OTG)

1. USB **data cable** (চার্জিং-only নয়) এবং প্রয়োজনে OTG adapter দিয়ে কন্ট্রোলার ফোনে লাগান।
2. অ্যাপে **USB** বাছুন।
3. দরকার হলে **Refresh devices** চাপুন, তারপর কন্ট্রোলার বাছুন।
4. **Baud rate** ফার্মওয়্যারের সাথে মিলিয়ে দিন (ডিফল্ট ও এডিটেবল: `115200`)। সেটিংস: **8N1**, no flow control।
5. **Connect** চাপুন; Android USB access চাইলে **Allow** দিন। PIN লাগে না।
6. কন্ট্রোলার কানেক্টে restart হতে পারে — অ্যাপ ৫ সেকেন্ড পর্যন্ত প্রথম `get_config` আবার চেষ্টা করে।
7. USB মেসেজও UTF-8 JSON, প্রতি লাইনে একটি object (LF-terminated; CRLF-ও গ্রহণযোগ্য)।

### ৫.৪ কানেকশন বদলানো / আবার কানেক্ট করা

- Calibrate স্ক্রিনের উপরে **swap (Change connection)** আইকনে চাপলে Connect স্ক্রিনে ফিরে যাবেন।
- লিংক disconnect হলে নিচে লাল ব্যানার আসে; **Retry** চাপলে একই সেটিংসে আবার চেষ্টা হয়, অথবা **Change connection** দিয়ে অন্য ডিভাইস বাছুন।
- একই সময়ে একটাই কানেকশন চলে; পুরোনো লিংক বন্ধ না হওয়া পর্যন্ত নতুন লিংক খোলে না।

---

## ৬. ক্যালিব্রেশন — ধাপে ধাপে

1. **Tray settings (gear)** খুলে ট্রের সংখ্যা ও **pickup padding** (পিকআপের অতিরিক্ত বাফার দূরত্ব) দিন, তারপর **Save settings**। মেশিন কনফার্ম করলেই মান বসে।
2. **Saved points**-এর নিচে **Add tray** চাপলে মেশিনের ট্রে সংখ্যা এক করে বাড়ে (বর্তমান সংখ্যা + ১ পাঠানো হয়)। অ্যাপে নির্দিষ্ট কোনো সর্বোচ্চ সীমা নেই; তবে মেশিন বেশি সংখ্যা reject করতে পারে। সাধারণত ৮ থেকে ১০টি ট্রে থাকে; একবারে একটি করে বাড়ানোই ভালো।
3. **Point** ড্রপডাউন থেকে পয়েন্ট বাছুন, অথবা নিচের তালিকায় সারিতে চাপুন।
4. **Move by** থেকে **Small / Medium / Big** বাছুন (এই step মানগুলো মেশিন থেকেই আসে)।
5. তীরে **একবার চাপ = এক ধাপ** সরানো। তবে কোনো তীর **চেপে ধরে থাকলে** মেশিন আগের ধাপটি শেষ করে `busy: false` জানানোর পরই স্বয়ংক্রিয়ভাবে পরের ধাপ পাঠাবে (একসাথে কমান্ড জমা করে না); আঙুল তুললে, error এলে বা লিংক কেটে গেলে সঙ্গে সঙ্গেই থেমে যায়।
6. মেশিন যে পজিশন রিপোর্ট করে, স্ক্রিনে শুধু সেটাই দেখাবে।
7. **Save position** চাপলে মেশিন নিজের বর্তমান পজিশন সেভ করে এবং অ্যাপ পরের সেভ না হওয়া পয়েন্টটি নিজে থেকে বেছে নেয়।
8. **Pickup floor অবশ্যই Pickup ceiling-এর নিচে** হতে হবে। উল্টো হলে অ্যাপ সেভ আটকে দিয়ে বার্তা দেখায়: "Pickup floor must be lower than pickup ceiling."
9. **Go to saved** চাপলে মেশিন বাছা পয়েন্টের সেভ করা পজিশনে ফিরে যায়।
10. নিচের তালিকায় প্রতিটি পয়েন্টের অবস্থা দেখাবে: **Not saved / Saved / Tested / Failed**।

### পয়েন্টগুলোর অর্থ

| পয়েন্ট | অর্থ |
|---|---|
| Dispense | পুরো মেশিনের জন্য একটিমাত্র প্রোডাক্ট ডিসপেন্স পজিশন (X, Y) |
| Pickup floor | পিকআপ জোনের নিচের সীমা (শুধু Y), পুরো মেশিনের জন্য একটাই |
| Pickup ceiling | পিকআপ জোনের উপরের সীমা (শুধু Y), পুরো মেশিনের জন্য একটাই |
| Tray 1…N | প্রতিটি ট্রের নিজস্ব পিকআপ পজিশন (X, Y) |

> **Dispense**, **Pickup floor** ও **Pickup ceiling** পুরো মেশিনের জন্য একটাই: যেকোনো ট্রে (`Tray 1…N`) থেকে পণ্য তুলে এনে ওই একটিমাত্র **Dispense** পজিশনেই ডিসপেন্স করে। ট্রে নম্বর ১ থেকে শুরু; ট্রের সংখ্যা মেশিন অনুযায়ী কম-বেশি হতে পারে (সাধারণত ৮–১০)। ব্যবহার না করলে ট্রে কন্ট্রোলারের স্টেবল নিচের (down) অবস্থানে থাকে — এটি কন্ট্রোলারের দায়িত্ব, অ্যাপ আলাদা home পয়েন্ট রাখে না। Y ধনাত্মক মানে উপরে।

---

## ৭. টেস্ট ও ফলাফল

1. টেস্টের আগে সংশ্লিষ্ট পয়েন্ট **সেভ করা থাকতে হবে**।
2. **Test ▾** চেপে:
   - **This tray** — বাছা ট্রে একা টেস্ট।
   - **All trays** — সব ট্রে টেস্ট; নিরাপত্তার জন্য "Test all trays?" কনফার্মেশন ডায়ালগ আসে ("The machine will move. Keep the area clear.")।
3. অ্যাপ শুধু মেশিনের পাঠানো অগ্রগতি ও ফল দেখায়:
   - প্রতিটি ট্রে তার নিজের সেভ করা পিকআপ পজিশন ও কমন Dispense পজিশন অনুযায়ী টেস্ট হয়।
   - All trays চলাকালীন: "Testing trays: X of N finished."
   - শেষে: "Test complete: X passed, Y failed."
   - মাঝপথে STOP: "Test stopped."
4. প্রতিটি ট্রের রো-তে **Tested** বা **Failed** ও ব্যর্থতার কারণ দেখায় (যেমন "The machine reported a problem. Check the machine." বা "Save a position for this point first.")।
5. **Issues** ফিল্টার চাপলে শুধু ব্যর্থ ট্রেগুলো দেখা যায়।
6. Simulator-এ **Tray 3** ইচ্ছাকৃতভাবে ফেল করে, যাতে ব্যর্থতার UI পরীক্ষা করা যায়; সেভ না করা ট্রেও all-tray টেস্টে ফেল করে।

---

## ৮. STOP ও নিরাপত্তা

- কানেক্ট থাকলে **STOP সবসময় চালু**, এমনকি মেশিন busy থাকলেও।
- মেশিন busy থাকলে উপরের অ্যাপবারেও আলাদা Stop আইকন আসে।
- অ্যাপ background-এ গেলে বা ফোকাস হারালে স্বয়ংক্রিয়ভাবে `stop` পাঠানো হয়।
- অ্যাপ link loss বা heartbeat loss-এ নিজে থেকেই মেশিন বন্ধ করবে — এটা ফার্মওয়্যারের দায়িত্ব, অ্যাপের STOP শুধু best-effort অনুরোধ।
- STOP-এর নিশ্চিতকরণ না এলে অ্যাপ "The machine did not confirm STOP…" দেখিয়ে কানেকশন বিচ্ছিন্ন করে দেয়, যাতে ভুল করে আর নড়াচড়া না হয়।
- মেশিনের **ফিজিক্যাল emergency stop/interlock**-ই আসল নিরাপত্তা; অ্যাপের STOP তার বিকল্প নয়। মেশিনের চারপাশ পরিষ্কার রাখুন।

---

## ৯. অ্যাপের আচরণের নিয়ম

- প্রতি ২ সেকেন্ডে `ping`; ৫ সেকেন্ড কোনো উত্তর না এলে কানেকশন lost ধরে নিয়ে controls বন্ধ করে, ব্যানার ও **Retry** দেখায়।
- কানেক্টেড ও busy না থাকলে এবং অ্যাপ foreground-এ থাকলে তবেই তীর, Save, Go to saved, Test ও gear চালু।
- কমান্ড পাঠানোর পর মেশিনের reply না আসা পর্যন্ত সফল ধরা হয় না।
- ত্রুটি সবসময় সহজ বাক্যে দেখানো হয়, raw error code নয়।
- মেশিন যে অক্ষগুলো (axes) রিপোর্ট করে, শুধু সেগুলোর তীর দেখানো হয়।

---

## ১০. সমস্যা ও সমাধান

| সমস্যা / বার্তা | কারণ ও সমাধান |
|---|---|
| Connect বাটন নিষ্ক্রিয় | আগে Bluetooth/USB/Simulator লিংক বাছুন; USB-তে ডিভাইস ও baud ঠিক করুন |
| "Could not list USB devices…" | কেবল ঠিক করুন, আবার **Refresh devices** চাপুন |
| "Plug in the USB device and refresh the list." | ডিভাইস নেই/খুলে গেছে — লাগিয়ে refresh করুন |
| "Allow USB access when Android asks…" | USB permission দেননি — আবার Connect করে Allow দিন |
| "Another connection is using this USB device…" | অন্য অ্যাপ/সেশন পোর্টটি ধরে আছে — সেটি বন্ধ করুন |
| "The USB device did not reply…" | cable বা baud ভুল; সঠিক data cable ও baud দিন |
| "This phone does not support Bluetooth LE." | ফোনে BLE নেই |
| "Allow Nearby devices permission…" | Settings থেকে Nearby devices অনুমতি দিন |
| "Turn on Bluetooth…" | ফোনের Bluetooth চালু করুন |
| "Turn on Location services…" | Android 11 বা পুরোনো হলে Location service চালু করুন |
| Scan-এ ডিভাইস নেই | ESP32 পাওয়ার/রেঞ্জ/অ্যাডভার্টাইজিং চেক করুন; আবার scan করুন |
| "Could not connect to the Bluetooth device…" | কাছে আসুন, আবার চেষ্টা করুন |
| "…no writable, notifying BLE UART characteristic…" | সার্ভিসে write + notify/indicate ক্যারেক্টারিস্টিক যোগ করুন |
| "Connected to the Bluetooth device, but it sent no JSON reply…" | লিংক ঠিক, কিন্তু ফার্মওয়্যার `get_config`-এ JSON reply দিচ্ছে না — নিচের ধাপ দেখুন |
| "The machine did not reply…" | USB/Simulator-এ লিংক বা reply চেক করুন, Retry দিন |
| "The machine sent information this app could not read." | ফার্মওয়্যারে প্রোটোকল/JSON ফরম্যাট ঠিক করুন |
| "The machine is busy…" | মেশিন শেষ হওয়া পর্যন্ত অপেক্ষা করুন বা STOP দিন |
| "That position is outside the allowed range." | মেশিনের limit-এর বাইরে যাচ্ছেন; উল্টো দিকে সরান |
| "Save a position for this point first." | আগে ওই পয়েন্ট সেভ করুন |
| "The machine reported a problem…" | মেশিন/হার্ডওয়্যার চেক করুন |
| "Pickup floor must be lower than pickup ceiling." | ceiling-এর নিচে floor সেভ করুন |
| "The connection to the machine was lost." | কেবল/পাওয়ার/রেঞ্জ চেক করে **Retry** বা **Change connection** |

---

## ১১. ফার্মওয়্যার/হার্ডওয়্যার টিমের জন্য প্রোটোকল

প্রতি মেসেজ একটি JSON object। USB: প্রতি লাইনে একটি object (LF-terminated)। Bluetooth: একই JSON NUS বা অটো-ডিটেক্টেড UART-এ `MTU - 3` (সর্বনিম্ন ২০) বাইটের chunk করে; reply-এ LF থাকা বাধ্যতামূলক নয়, সম্পূর্ণ JSON object হলেই চলে।

```json
{"id":7,"cmd":"jog","args":{"axis":"x","delta":5}}
{"id":7,"ok":true,"data":{}}
{"id":7,"ok":false,"error":"LIMIT_REACHED"}
{"event":"position","data":{"x":220,"y":250}}
```

### কমান্ড

| cmd | args | returns |
|---|---|---|
| `get_config` | — | config |
| `save_settings` | `tray_count`, `padding` | config |
| `jog` | `axis`, `delta` | — |
| `goto` | `point` | — |
| `stop` | — | — |
| `save_point` | `point` | config (মেশিন নিজের পজিশন রেকর্ড করে) |
| `test` | `tray` (নম্বর বা `"all"`) | — |
| `ping` | — | — |
| `pair` / `auth` | pin / token | বর্তমান USB/Bluetooth-এ ব্যবহৃত হয় না |

### ইভেন্ট

`position {x,y}`, `busy {busy}`, `test_progress {tray, ok, error}`, `test_done {passed, failed}`

### Point ID

`dispense`, `pickup_floor`, `pickup_ceil`, `tray:<n>`

### Config উদাহরণ

```json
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
```

- ইউনিট, limit, step — সব মেশিন থেকে আসে; অ্যাপে হার্ডকোড করা নয়।
- `dispense` পুরো মেশিনের একটাই ডিসপেন্স পজিশন (`x`, `y`); বিভিন্ন ট্রে থেকে পণ্য এনে এখানেই ডিসপেন্স করা হয়। প্রতিটি `tray:<n>` হলো ওই ট্রের নিজস্ব পিকআপ পজিশন।
- কোনো পয়েন্ট বাদ থাকলে ধরা হবে "not set"।
- Movement শুরুর/শেষের `position` ও `busy`, এবং `stop`-এর পরও দুটোই রিপোর্ট করা উচিত।
- Command reply কোনো পজিশন রিপোর্ট নয়।

### Error codes

`BAD_PIN`, `BAD_TOKEN`, `BUSY`, `LIMIT_REACHED`, `NOT_SET`, `HARDWARE`

### ফ্রেমিং নিয়ম

- USB: UTF-8 JSON, LF (`\n`) দিয়ে শেষ; CRLF-ও গ্রহণযোগ্য; 8N1, no flow control। ২৫৬ KiB-এর বড় লাইন অ্যাপ ফেলে দেয়।
- Bluetooth: NUS/HM-10/কাস্টম UART; অ্যাপ `MTU - 3` বা ২০-বাইট chunk লিখে; ESP chunk জোড়া লাগায়; reply-এ LF দিলে ভালো, না দিলেও সম্পূর্ণ JSON object গ্রহণযোগ্য।

---

## ১২. Simulator-এর আচরণ

- ডিফল্টভাবে **১টি ট্রে (`Tray 1`)** থাকে; **Add tray** বা **Tray settings** দিয়ে যত খুশি ট্রে বাড়ানো যায়।
- পয়েন্ট শুধু মেমরিতে; process বন্ধ হলে রিসেট।
- Tray 3 যোগ/সেভ করা থাকলে টেস্টে ইচ্ছাকৃতভাবে ফেল করে।
- সেভ না করা ট্রে all-tray টেস্টে ফেল করে।
- Simulator-এর ক্যালিব্রেশন কখনো আসল ডিভাইসে যায় না, এবং আসল ডিভাইসের ডেটাও Simulator-এ আসে না।

---

## ১৩. স্বয়ংক্রিয় যাচাই (ঐচ্ছিক)

ফোন কানেক্ট থাকলে সম্পূর্ণ Simulator ফ্লো ফোনেই চালানো যায়। স্ক্রিনের উপরে `STEP n/35` ব্যানারে প্রতি ধাপ দেখায়:

```sh
flutter devices
flutter test integration_test/sim_walkthrough_test.dart -d <device-id>
```

এটি ৮টি ট্রে দিয়ে শুরু করে ১০টি পর্যন্ত বাড়িয়ে Connect → jog → Dispense/Floor/Ceiling/Tray সেভ → Add tray → single/all-tray test → STOP → Go to saved → settings → background STOP → reconnect পর্যন্ত যাচাই করে (মোট ৩৫ ধাপ)।

---

## ১৪. দ্রুত চেকলিস্ট

1. ফোনে অ্যাপ ইনস্টল ও খুলুন।
2. Connect স্ক্রিনে লিংক বাছুন (Bluetooth / USB / Simulator)।
3. প্রয়োজনীয় অনুমতি দিন, ডিভাইস বাছুন, Connect চাপুন।
4. Tray settings-এ ট্রে সংখ্যা ও padding দিন।
5. প্রতিটি পয়েন্টে তীর দিয়ে সঠিক জায়গায় নিয়ে **Save position**।
6. Pickup floor যেন ceiling-এর নিচে থাকে।
7. প্রতিটি ট্রে তার নিজের ডিসপেন্স পজিশনে সেভ করুন; দরকারে **Add tray**।
8. **Test → This tray** বা **All trays** দিয়ে যাচাই করুন।
9. ফল **Tested/Failed** দেখুন; ব্যর্থ হলে কারণ অনুযায়ী ঠিক করুন।
10. সমস্যা হলে **STOP**, তারপর **Retry** বা **Change connection**।
