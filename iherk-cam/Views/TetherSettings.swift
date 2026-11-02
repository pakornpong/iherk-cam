import SwiftUI

/// Tethering to a Mac or iPad: every shot is copied to the receiver as soon as it is saved.
struct TetherSettings: View {
    @Bindable var tether: TetherClient
    @Environment(\.dismiss) private var dismiss
    @AppStorage("deviceRole") private var role = DeviceRole.camera

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle(isOn: $tether.enabled) {
                        Label("ส่งรูปเข้า Mac / iPad", systemImage: "laptopcomputer")
                    }
                    if tether.enabled {
                        Picker("เชื่อมต่อผ่าน", selection: $tether.transport) {
                            ForEach(TetherTransport.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        if tether.transport == .wifi {
                            Picker("ส่งไปที่", selection: $tether.preferredReceiver) {
                                Text("เครื่องแรกที่เจอ").tag(String?.none)
                                ForEach(receiverChoices, id: \.self) { name in
                                    Text(tether.receivers.contains(name) ? name : "\(name) (ไม่พบ)").tag(Optional(name))
                                }
                            }
                        }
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

                if UIDevice.current.userInterfaceIdiom == .pad {
                    Section {
                        Button {
                            role = .receiver
                        } label: {
                            Label("ใช้ iPad เครื่องนี้เป็นเครื่องรับรูป", systemImage: "ipad.landscape.and.iphone")
                        }
                    } footer: {
                        Text("iPad จะเลิกใช้กล้อง แล้วรอรับรูปที่ถ่ายจาก iPhone ผ่าน Wi‑Fi กดปุ่ม \"กล้อง\" มุมซ้ายบนเพื่อกลับมา")
                    }
                }

                Section("วิธีใช้") {
                    Text("1. บน Mac เปิดแอป iHerk Tether (อยู่ใน Applications)")
                    Text("   iPad: เปิด iHerk Cam บน iPad › 💻 › \"ใช้ iPad เครื่องนี้เป็นเครื่องรับรูป\" (Wi‑Fi เท่านั้น)")
                    Text("2. USB: เสียบสาย USB‑C กับ Mac (ต้องกด Trust แล้ว) เร็วและเสถียรที่สุด")
                    Text("   Wi‑Fi: ใช้ Wi‑Fi เดียวกัน หรือเชื่อมตรงแบบ AirDrop (เปิด Wi‑Fi กับ Bluetooth ไว้) แล้วเลือกเครื่องใน \"ส่งไปที่\"")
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

    /// Visible receivers plus the chosen one even when it is offline, so the picker keeps showing it.
    private var receiverChoices: [String] {
        var names = tether.receivers
        if let preferred = tether.preferredReceiver, !names.contains(preferred) { names.append(preferred) }
        return names
    }

    private var statusText: String {
        switch tether.status {
        case .off: "ปิดอยู่"
        case .searching: tether.preferredReceiver.map { "กำลังรอ \($0) ผ่าน Wi‑Fi…" } ?? "กำลังค้นหา Mac / iPad ผ่าน Wi‑Fi…"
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
