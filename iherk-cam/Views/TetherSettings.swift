import SwiftUI

/// Tethering to a Mac: every shot is copied to the Mac receiver as soon as it is saved.
struct TetherSettings: View {
    @Bindable var tether: TetherClient
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle(isOn: $tether.enabled) {
                        Label("ส่งรูปเข้า Mac", systemImage: "laptopcomputer")
                    }
                    if tether.enabled {
                        Picker("เชื่อมต่อผ่าน", selection: $tether.transport) {
                            ForEach(TetherTransport.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        HStack(spacing: 10) {
                            Circle().fill(statusColor).frame(width: 9, height: 9)
                            Text(statusText).font(.subheadline)
                            Spacer()
                            if !tether.isConnected {
                                Button("ต่อใหม่") { tether.reconnect() }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                            }
                        }
                    }
                }

                if tether.enabled {
                    Section {
                        Toggle("ส่งไฟล์ DNG ด้วย (โหมด RAW)", isOn: $tether.includeRAW)
                        LabeledContent("ส่งแล้ว", value: "\(tether.sentCount) ไฟล์")
                        if tether.pendingCount > 0 {
                            LabeledContent("รอส่ง", value: "\(tether.pendingCount) ไฟล์")
                        }
                        if let last = tether.lastSent {
                            LabeledContent("ล่าสุด", value: last).font(.footnote.monospaced())
                        }
                    }
                }

                Section("วิธีใช้") {
                    Text("1. บน Mac เปิดแอป iHerk Tether (อยู่ใน Applications)")
                    Text("2. USB: เสียบสาย USB‑C กับ Mac (ต้องกด Trust แล้ว) เร็วและเสถียรที่สุด")
                    Text("   Wi‑Fi: ใช้ Wi‑Fi เดียวกัน หรือเชื่อมตรงแบบ AirDrop (เปิด Wi‑Fi กับ Bluetooth ไว้)")
                    Text("3. กดถ่ายแล้วรูปจะขึ้นในแอปบน Mac ทันที และเก็บไว้ที่ ~/Pictures/iHerk Tether")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            .navigationTitle("Tether")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var statusText: String {
        switch tether.status {
        case .off: "ปิดอยู่"
        case .searching: "กำลังค้นหา Mac ผ่าน Wi‑Fi…"
        case .waitingUSB: "รอ Mac ผ่านสาย USB — เปิดแอป iHerk Tether บน Mac"
        case .connecting(let name): "กำลังเชื่อมต่อ \(name)…"
        case .connected(let name): "เชื่อมต่อกับ \(name) แล้ว"
        case .denied: "ยังไม่ได้อนุญาต Local Network — เปิดใน Settings › iHerk Cam"
        case .failed(let reason): "เชื่อมต่อไม่ได้: \(reason)"
        }
    }

    private var statusColor: Color {
        switch tether.status {
        case .connected: .green
        case .connecting, .searching, .waitingUSB: .yellow
        case .denied, .failed: .red
        case .off: .secondary
        }
    }
}
