<div align="center">

<img src="iherk-cam/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="128" alt="iHerk Cam icon" />

# iHerk Cam

**กล้องมือโปรบน iPhone ที่มีเส้นช่วยจัดองค์ประกอบครบ และคุมกล้องเองได้ทุกค่า**

เส้นช่วยจัดองค์ประกอบแบบ **Aurea Cam** · ปุ่มคุมกล้องแบบ **FotorGear** · ส่งรูปเข้า **Mac / iPad** ทันทีที่กดถ่าย

![iOS](https://img.shields.io/badge/iOS-26.0+-000?logo=apple&logoColor=white)
![iPadOS](https://img.shields.io/badge/iPadOS-26.0+-000?logo=apple&logoColor=white)
![macOS](https://img.shields.io/badge/macOS-15.0+-000?logo=apple&logoColor=white)
![Swift](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
![SwiftUI](https://img.shields.io/badge/UI-SwiftUI-0A84FF)
![Metal](https://img.shields.io/badge/Render-Core%20Image%20%2B%20Metal-8E8E93)

</div>

<p align="center">
  <img src="docs/screenshots/iphone-golden-spiral.webp" width="280" alt="Golden Spiral guide with histogram and horizon level" />
  &nbsp;&nbsp;
  <img src="docs/screenshots/iphone-thirds.webp" width="280" alt="Rule of thirds grid with lens picker" />
</p>
<p align="center"><sub>Golden Spiral และ Rule of Thirds พร้อม histogram, เส้นระดับ และตัวเลือกเลนส์ AUTO / .5× / 1× / 2× / 4×</sub></p>

---

## ✨ ภาพรวม

iHerk Cam มี 3 ส่วนที่ใช้ร่วมกัน:

```
┌──────────────────┐   USB‑C / Wi‑Fi    ┌──────────────────────┐
│  📱 iHerk Cam    │ ─────────────────▶ │  💻 iHerk Tether     │
│  (iPhone)        │ ◀── Live view ──── │  (Mac)               │
│                  │                    └──────────────────────┘
│  ถ่าย · grade ·  │      Wi‑Fi         ┌──────────────────────┐
│  ส่งรูปทันที      │ ─────────────────▶ │  📲 iHerk Cam        │
└──────────────────┘                    │  โหมดรับรูป (iPad)    │
        ▲                               └──────────────────────┘
        │ Bluetooth
┌──────────────────┐
│ 🎛 Retro Bar II   │
└──────────────────┘
```

| ส่วน | ทำอะไร |
|---|---|
| **iHerk Cam** (iPhone / iPad) | แอปกล้อง มีเส้นช่วยจัดองค์ประกอบ คุมกล้องเองได้ทุกค่า มี look และ color grade ให้เลือก ส่งรูปออกได้ |
| **iHerk Tether** (Mac) | รับรูปจาก iPhone ทันทีที่กดถ่าย มีหน้าต่าง Live view และกดชัตเตอร์จาก Mac ได้ |
| **โหมดรับรูปบน iPad** | iPad ใช้แอปตัวเดียวกับ iPhone แค่สลับเป็นจอรับรูปผ่าน Wi‑Fi ไว้เช็กโฟกัสกับดูรูปบนจอใหญ่ |

---

## 📐 เส้นช่วยจัดองค์ประกอบ

มีเส้นช่วยประมาณ **30 แบบ แบ่งเป็น 4 หมวด** และหมุนตามทิศที่ถือเครื่องเสมอ ทั้งแนวตั้ง แนวนอน และตอนถือกลับหัว

| หมวด | Guides |
|---|---|
| **GRID** | Thirds · Phi Grid · V‑Thirds · H‑Thirds · Grid · Quadrant · Center · Split |
| **GOLDEN** | Spiral · Spiral Sec. · Triangle · Harmonious · Dynamic Symmetry |
| **LINES** | X · Diagonal · Horizon · Lead Lines · Radiating · Side V · Inverted Y |
| **SHAPES** | Cross · Focal Mass · V · L · S‑Curve · Pyramid · Circular · Radial · Diamond |

- Golden Spiral ใช้สัดส่วน **φ : 1** จริง เส้นโค้งจึงเป็นวงกลม ไม่ยืดตามกรอบภาพ
- เส้นแบบไม่สมมาตร เช่น spiral, triangle และ S‑curve **พลิกซ้ายขวาและบนล่างได้**
- **เส้นระดับ (Horizon level)** ขนานกับพื้นจริงเสมอ เปลี่ยนเป็นสีเหลืองและสั่นเบาๆ เมื่อเครื่องได้ระดับ

---

## 🎛 คุมกล้องเอง

ตั้งค่าแต่ละตัวด้วย **วงหมุนแบบแหวนเลนส์** และแต่ละค่ามีปุ่ม AUTO ของตัวเอง

| ค่า | |
|---|---|
| **EV** | ชดเชยแสงทีละ 0.1 stop |
| **A** | รูรับแสง (บนรุ่นที่ปรับรูรับแสงได้) |
| **S** | ความเร็วชัตเตอร์ 1/8000 – 1 วินาที |
| **ISO** | ตามช่วงที่เซ็นเซอร์รองรับ |
| **F** | หมุนโฟกัสเอง |
| **WB** | สมดุลแสงขาว 2500 – 9000 K |

> ถ้าตั้งเองแค่ชัตเตอร์หรือแค่ ISO ค่าอีกตัวจะปรับให้เองเพื่อให้แสงเท่าเดิม

**ตัวช่วย:** focus peaking · RGB histogram · แตะเพื่อโฟกัส · ซูมแบบ **AUTO** (สลับเลนส์ 0.5× → 1× → tele ให้เองตอนซูม) หรือ **FIX** (ใช้เลนส์เดียว)

---

## 🎨 Looks และ Color Grading

**8 Looks แบบเห็นผลสด** ปรับความแรงได้ และรูปที่บันทึกจะออกมาตรงกับที่เห็นบนจอ

`Natural` · `Film` · `Cinematic` · `Portrait` · `Landscape` · `Chrome` · `B&W` · `Noir`

**Color Grade แบบ Lightroom** ซ้อนทับบน look ได้อีกชั้น บันทึกเป็น preset ไว้ใช้ซ้ำได้

---

## 📸 การถ่าย

- **RAW / ProRAW**: บันทึกรูปที่ปรับแล้วคู่กับไฟล์ DNG เป็นรูปเดียวกันใน Photos
- **สัดส่วนภาพ**: `4:3` · `3:2` · `16:9` · `1:1` · `2.35:1`
- แฟลช (Off / Auto / On) · ตั้งเวลา 3s / 10s · กล้องหน้า
- ไอคอนและปุ่มหมุนตามทิศที่ถือเครื่อง
- บน Simulator ซึ่งไม่มีกล้อง แอปจะใช้ **ภาพ demo** แทน ลองทุกฟีเจอร์ได้

---

## 🎚 Fotorgear Retro Bar II

ต่อกับ grip **Retro Bar II** ผ่าน Bluetooth (GATT `FFE0/FFE1`)

- ชัตเตอร์ 2 จังหวะ กดครึ่งเพื่อโฟกัส กดสุดเพื่อถ่าย
- ตั้งได้ว่า Dial, Knob 1 และ Knob 2 จะคุมค่าไหน (EV, ซูม, look ฯลฯ) และมี HUD แสดงค่าตอนหมุน
- แสดงแบตเตอรี่ของ grip

---

## 🔗 Tethering

### 💻 ส่งเข้า Mac ด้วย iHerk Tether

| ช่องทาง | |
|---|---|
| **USB‑C** | เร็วและเสถียรที่สุด ส่งผ่าน `usbmuxd` และมี **Live view** บน Mac ที่กดชัตเตอร์จาก Mac ได้ |
| **Wi‑Fi** | หากันเองผ่าน Bonjour (`_iherktether._tcp`) หรือต่อตรงแบบ AirDrop (AWDL) |

- รูปขึ้นในหน้าต่าง **Preview** ทันทีที่กดถ่าย และบันทึกไว้ที่ `~/Pictures/iHerk Tether`
- ถ่ายเป็น RAW ก็ส่งไฟล์ `.dng` ไปด้วยได้
- ถ้าการเชื่อมต่อหลุด รูปจะรอในคิวแล้วส่งเองตอนต่อกลับมา
- มีเมนูใน menu bar สำหรับเปิดหน้าต่าง Preview (⌘1) และ Live (⌘2) อีกครั้ง

### 📲 ส่งเข้า iPad (โหมดรับรูป)

iPad ไม่ต้องลงแอปแยก ใช้ **iHerk Cam ตัวเดียวกัน** แล้วสลับเป็นจอรับรูป

<p align="center">
  <img src="docs/screenshots/ipad-receiver.webp" width="720" alt="iPad receiver mode showing a photo sent from the iPhone" />
</p>
<p align="center"><sub>iPad ในโหมดรับรูป: รูปจาก iPhone พร้อมข้อมูล EXIF, สถานะการเชื่อมต่อ และ filmstrip</sub></p>

1. บน iPad: 💻 → **"ใช้ iPad เครื่องนี้เป็นเครื่องรับรูป"** แล้วกด Allow สิทธิ์ Local Network
2. บน iPhone: 💻 → เปิดการส่งรูป → **Wi‑Fi** → เลือกชื่อ iPad ใน "ส่งไปที่"
3. กดถ่าย รูปจะขึ้นบน iPad ทันที

บน iPad มี pinch / double‑tap เพื่อซูมดูโฟกัส, filmstrip, ข้อมูล EXIF, บันทึกลง Photos และลบรูปได้

> โหมดรับรูปบน iPad ใช้ได้ผ่าน **Wi‑Fi เท่านั้น** ส่วน USB tether ใช้ได้เฉพาะ iPhone → Mac

---

## 🗂 โครงสร้างโปรเจกต์

```
iherk-cam/
├── iherk-cam/                  แอป iOS / iPadOS
│   ├── MyApp.swift             entry point และตัวสลับบทบาท กล้อง ↔ จอรับรูป
│   ├── ContentView.swift       หน้าจอกล้องหลัก
│   ├── CameraViewModel.swift   ตัวกลางระหว่าง UI กับ engine
│   ├── Camera/                 CameraService · PreviewRenderer · MotionMonitor · PhotoSaver
│   ├── Looks/                  Look · ColorGrade · Framing (guides + aspect)
│   ├── Hardware/               RetroBar (BLE)
│   ├── Tether/                 TetherClient · LiveStreamer · TetherReceiver
│   └── Views/                  ToolPanels · overlays · GradeEditor · Tether / RetroBar settings · ReceiverView
├── iherk-tether-mac/           แอป Mac (build ด้วย build.sh ไม่ต้องมี Xcode project)
│   └── Sources/                TetherApp · TetherServer · UsbmuxClient · LiveView · PhotoLibrary
└── Tools/
    └── iherk-tether.swift      ตัวรับรูปแบบ CLI (รุ่นแรกก่อนทำเป็นแอป)
```

---

## 🛠 Build

### แอป iOS / iPadOS

ต้องใช้ **Xcode 26+** และ iOS / iPadOS **26.0** ขึ้นไป

```bash
open iherk-cam.xcodeproj
```

หรือ build จาก command line:

```bash
xcodebuild -project iherk-cam.xcodeproj -scheme iherk-cam \
  -destination 'generic/platform=iOS' -allowProvisioningUpdates build
```

> ถ้าเจอ `xcodebuild requires Xcode` ให้ตั้ง `export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` ก่อน

### แอป Mac (iHerk Tether)

ต้องใช้ macOS **15.0** ขึ้นไป บน Apple Silicon

```bash
cd iherk-tether-mac
./build.sh            # ได้ build/iHerk Tether.app
./build.sh --install  # ติดตั้งลง /Applications แล้วเปิดแอปให้
```

---

## 🔐 สิทธิ์ที่แอปขอ

| สิทธิ์ | ใช้ทำอะไร |
|---|---|
| Camera | ถ่ายภาพ |
| Photo Library (Add) | บันทึกรูปที่ถ่ายลง Photos |
| Local Network | ส่งรูปเข้า Mac / iPad และรับรูปบน iPad |
| Bluetooth | ต่อกับ Retro Bar II |

---

<div align="center">

ได้แรงบันดาลใจจาก [Aurea Cam](https://chrome-stats.com/d/id6756518412) และ [FotorGear](https://apps.apple.com/app/id1459953293)

Made with ☕ by **Pakornpong Suknak**

</div>
