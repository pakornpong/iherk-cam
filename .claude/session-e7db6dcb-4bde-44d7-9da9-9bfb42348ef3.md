# Claude Session e7db6dcb-4bde-44d7-9da9-9bfb42348ef3
Date: Fri Oct 30 11:03:24 +07 2026

## Final Commands

_The minimal commands this session needed (failed attempts & inspection removed):_

```bash
git status --short && find . -name "*.swift" -not -path "./.git/*" | xargs wc -l && grep -rn -i "grid\|orientation\|rotat" --include=*.swift . | head -60
python3 - <<'EOF'
p='iherk-cam/Views/ViewfinderOverlays.swift'
s=open(p).read()
s=s.replace("""    let flipV: Bool
    var body: some View {
        Canvas { context, size in
            let path = guide.path(in: CGRect(origin: .zero, size: size), flipH: flipH, flipV: flipV)
""","""    let flipV: Bool
    /// Same angle as the UI glyphs (multiple of 90°): the UI is portrait-locked, so the guide is
    /// drawn in the frame as the phone is actually held and rotated back onto the screen.
    var rotation: Double = 0
            let quarterTurn = Int((rotation / 90).rounded()).isMultiple(of: 2) == false
            let frame = quarterTurn ? CGSize(width: size.height, height: size.width) : size
            context.translateBy(x: size.width / 2, y: size.height / 2)
            context.rotate(by: .degrees(rotation))
            let rect = CGRect(x: -frame.width / 2, y: -frame.height / 2, width: frame.width, height: frame.height)
            let path = guide.path(in: rect, flipH: flipH, flipV: flipV)
""")
open(p,'w').write(s)
p='iherk-cam/ContentView.swift'
s=s.replace("""GuideOverlay(guide: model.guide, flipH: model.spiralFlipH, flipV: model.spiralFlipV)""","""GuideOverlay(guide: model.guide, flipH: model.spiralFlipH, flipV: model.spiralFlipV, rotation: model.motion.uiRotation)""")
EOF
S=/private/tmp/claude-501/-Users-dev3-Documents-IHERK-iherk-cam/e7db6dcb-4bde-44d7-9da9-9bfb42348ef3/scratchpad && mkdir -p $S/build && cat > $S/build/ExportOptions.plist <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>method</key><string>debugging</string>
<key>teamID</key><string>K23AM75B6F</string>
<key>signingStyle</key><string>automatic</string>
<key>compileBitcode</key><false/>
<key>thinning</key><string>&lt;none&gt;</string>
</dict></plist>
xcodebuild -project iherk-cam.xcodeproj -scheme iherk-cam -configuration Release -destination 'generic/platform=iOS' -archivePath $S/build/iherk-cam.xcarchive -allowProvisioningUpdates archive -quiet 2>&1 | grep -E "error|ARCHIVE" | head; xcodebuild -exportArchive -archivePath $S/build/iherk-cam.xcarchive -exportPath $S/build/ipa -exportOptionsPlist $S/build/ExportOptions.plist -allowProvisioningUpdates 2>&1 | tail -5; ls -la $S/build/ipa
S=/private/tmp/claude-501/-Users-dev3-Documents-IHERK-iherk-cam/e7db6dcb-4bde-44d7-9da9-9bfb42348ef3/scratchpad; cd $S/build && rm -rf x && mkdir x && cd x && unzip -q ../ipa/iherk-cam.ipa && security cms -D -i Payload/*.app/embedded.mobileprovision | grep -c "00008160-000975DA28834036"
S=/private/tmp/claude-501/-Users-dev3-Documents-IHERK-iherk-cam/e7db6dcb-4bde-44d7-9da9-9bfb42348ef3/scratchpad; cat > $S/build/airdrop.swift <<'EOF'
import AppKit
class D: NSObject, NSSharingServiceDelegate {
    func sharingService(_ s: NSSharingService, didShareItems items: [Any]) { print("SENT"); exit(0) }
    func sharingService(_ s: NSSharingService, didFailToShareItems items: [Any], error: Error) { print("FAIL \(error.localizedDescription)"); exit(1) }
}
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
let url = URL(fileURLWithPath: CommandLine.arguments[1])
let d = D()
let svc = NSSharingService(named: .sendViaAirDrop)!
svc.delegate = d
DispatchQueue.main.async { app.activate(ignoringOtherApps: true); svc.perform(withItems: [url]) }
app.run()
p='iherk-cam/Camera/MotionMonitor.swift'
s=s.replace("""    private(set) var deviation: Double = 0
""","""    private(set) var deviation: Double = 0
    /// Phone roll from portrait-upright, in degrees (−180...180).
    private(set) var roll: Double = 0
s=s.replace("""            deviation = roll - snapped
""","""            deviation = roll - snapped
            self.roll = roll
old=s[s.index("/// Horizon level"):s.index("struct FocusReticle")]
new='''/// Horizon level: a split line that stays parallel to the real horizon and turns yellow when level.
/// The whole indicator follows the UI rotation (so the degree label reads upright); the line then
/// tilts by the remaining roll relative to that orientation.
struct LevelIndicator: View {
    let deviation: Double
    let roll: Double
    let uiRotation: Double
    private var isLevel: Bool { abs(deviation) < 1 }
    /// Line angle inside the rotated indicator, normalised to −180...180.
    private var tilt: Double {
        var t = -(roll + uiRotation)
        t = t.truncatingRemainder(dividingBy: 360)
        if t > 180 { t -= 360 } else if t < -180 { t += 360 }
        return t
    }
        let color: Color = isLevel ? .yellow : .white
        HStack(spacing: 0) {
            Capsule().frame(width: 44, height: 1.5)
            Circle().stroke(lineWidth: 1.5).frame(width: 10, height: 10).padding(.horizontal, 6)
        }
        .foregroundStyle(color)
        .rotationEffect(.degrees(isLevel ? 0 : tilt))
        .animation(.easeOut(duration: 0.1), value: tilt)
        .overlay(alignment: .top) {
            Text(String(format: "%.0f°", abs(deviation)))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(color)
                .offset(y: 14)
                .opacity(isLevel ? 0 : 1)
        .rotationEffect(.degrees(uiRotation))
        .shadow(color: .black.opacity(0.5), radius: 1)
        .sensoryFeedback(.selection, trigger: isLevel) { _, new in new }
        .allowsHitTesting(false)
'''
s=s.replace(old,new)
s=s.replace("LevelIndicator(deviation: model.motion.deviation)","LevelIndicator(deviation: model.motion.deviation, roll: model.motion.roll, uiRotation: model.motion.uiRotation)")
S=/private/tmp/claude-501/-Users-dev3-Documents-IHERK-iherk-cam/e7db6dcb-4bde-44d7-9da9-9bfb42348ef3/scratchpad && rm -rf $S/build/iherk-cam.xcarchive $S/build/ipa && xcodebuild -project iherk-cam.xcodeproj -scheme iherk-cam -configuration Release -destination 'generic/platform=iOS' -archivePath $S/build/iherk-cam.xcarchive -allowProvisioningUpdates archive -quiet 2>&1 | grep -E "error" | head; xcodebuild -exportArchive -archivePath $S/build/iherk-cam.xcarchive -exportPath $S/build/ipa -exportOptionsPlist $S/build/ExportOptions.plist -allowProvisioningUpdates 2>&1 | grep -E "SUCCEEDED|FAILED|error"; $S/build/airdrop $S/build/ipa/iherk-cam.ipa
```


## USER

grid ไม่rrotage ตามแนวของเรื่อง

## ASSISTANT

Grid กับเส้นช่วยจัดองค์ประกอบทั้งหมด (golden spiral, เส้น horizon, สามเหลี่ยม ฯลฯ) ตอนนี้หมุนตามทิศที่ถือเครื่องแล้ว build ผ่าน แต่ยังไม่ได้ลองบนเครื่องจริง

**สาเหตุ:** UI ล็อกไว้เป็นแนวตั้ง ปุ่มกับไอคอนหมุนตาม `motion.uiRotation` อยู่แล้ว แต่ `GuideOverlay` วาดเส้นตามกรอบแนวตั้งเสมอ พอถือเครื่องแนวนอน เส้นอย่าง horizon, golden spiral และสามเหลี่ยมจึงยังวางแบบแนวตั้ง ส่วน rule of thirds จะเห็นว่าดูเหมือนเดิม เพราะเส้นมันสมมาตร

**ที่แก้:**
- `Views/ViewfinderOverlays.swift`: `GuideOverlay` รับ `rotation` เพิ่ม ถ้าเครื่องหมุน 90° จะสลับกว้างกับสูงของกรอบก่อน แล้ววาดเส้นตามแนวที่ถือเครื่องจริง จากนั้นหมุนภาพกลับลงจอ เลยใช้ได้กับแนวนอนทั้งสองด้านและตอนถือกลับหัว
- `ContentView.swift`: ส่ง `model.motion.uiRotation` เข้าไป เป็นค่าเดียวกับที่ใช้หมุนไอคอน เส้นจะเปลี่ยนแนวพร้อมไอคอน

ตอนเปลี่ยนแนว ปุ่มจะหมุนแบบมี animation แต่ grid จะเด้งไปแนวใหม่ทันที

ลองถือเครื่องแนวนอนแล้วเปิด Horizon หรือ Golden Spiral ดูได้เลย เส้น horizon ควรขนานกับพื้นจริง และ spiral ควรวางตามแนวยาวของภาพ

## USER

เสร็จแล้วbuild ipa แล้ว air drop ให้ iherk iphone

## ASSISTANT

Profile รวม UDID ของ iPhone แล้ว ต่อไปเปิดหน้าต่าง AirDrop

## ASSISTANT

Build IPA เสร็จ และส่งผ่าน AirDrop แล้ว macOS ตอบกลับว่า `SENT` แต่ผมดูจากฝั่งนี้ไม่ได้ว่าเครื่องไหนกดรับ ช่วยเช็กบน iHerk's iPhone ว่าไฟล์เข้ามาแล้วนะครับ

- **ไฟล์ IPA:** `/private/tmp/claude-501/-Users-dev3-Documents-IHERK-iherk-cam/e7db6dcb-4bde-44d7-9da9-9bfb42348ef3/scratchpad/build/ipa/iherk-cam.ipa` (ประมาณ 1.2 MB)
- **ที่ build:** เป็น Release ที่มีการแก้ grid ให้หมุนตามแนวเครื่องแล้ว export แบบ development (`debugging`) ด้วย team `K23AM75B6F`
- **ติดตั้งได้ไหม:** provisioning profile ในไฟล์มี UDID ของ iHerk's iPhone (`00008160-000975DA28834036`) อยู่แล้ว ส่วนนี้ไม่ติด

ถ้ากดเปิดไฟล์ `.ipa` จาก AirDrop แล้วมันแค่เก็บเข้าแอป Files ไม่ติดตั้งให้ ผมสั่งติดตั้งตรงจาก Mac ได้ด้วย `xcrun devicectl device install app` ตอนนี้ iPhone เครื่องนั้นต่อกับ Mac อยู่ บอกได้เลยครับ

## USER

เส้นระดับตอนจอเป็นแนวนอนแต่มันยังเป็นแนวตั้ง

## ASSISTANT

แก้แล้ว build ผ่าน ต่อไปจะ build IPA ใหม่แล้วส่ง AirDrop ให้เหมือนรอบก่อน

## ASSISTANT

แก้เส้นระดับให้หมุนตามแนวเครื่องแล้ว build IPA ใหม่และส่ง AirDrop ไปอีกรอบ macOS ตอบกลับว่า `SENT` ช่วยเช็กบน iHerk's iPhone ว่าไฟล์เข้าแล้วนะครับ ผมยังไม่ได้ลองบนเครื่องจริง

**สาเหตุ:** เส้นระดับหมุนตามแค่องศาที่เอียงไปจากแนวที่ใกล้ที่สุด (`deviation`) แต่ไม่ได้หมุนตามแนวจอ (`uiRotation`) เหมือนปุ่มกับ grid พอถือเครื่องแนวนอน เส้นเลยยังวางแนวตั้งอยู่

**ที่แก้:**
- `MotionMonitor.swift`: เพิ่มค่า `roll` คือองศาที่เครื่องหมุนไปจากแนวตั้งปกติ
- `ViewfinderOverlays.swift`: `LevelIndicator` หมุนทั้งตัวตาม `uiRotation` ตัวเลของศาเลยอ่านได้ตรงเสมอ จากนั้นเส้นในตัวจะเอียงเพิ่มตามองศาที่เหลือ ผลคือเส้นขนานกับพื้นจริงทุกทิศ ทั้งแนวตั้ง แนวนอนสองด้าน และตอนถือกลับหัว
- `ContentView.swift`: ส่ง `roll` กับ `uiRotation` เข้าไปใน `LevelIndicator`

ตอนเปลี่ยนแนวจอ เส้นอาจกระตุกนิดหนึ่งราว 0.1 วินาที แล้วจะเข้าที่เอง

ไฟล์ IPA ทับไฟล์เดิมที่ `/private/tmp/claude-501/-Users-dev3-Documents-IHERK-iherk-cam/e7db6dcb-4bde-44d7-9da9-9bfb42348ef3/scratchpad/build/ipa/iherk-cam.ipa`
