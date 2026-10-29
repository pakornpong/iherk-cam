import SwiftUI

/// Mirrors the FotorGear app's "Retro Bar" screen: status, battery and per-control functions.
struct RetroBarSettings: View {
    @Bindable var bar: RetroBar
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        Image(systemName: "camera.badge.ellipsis")
                            .font(.title2)
                            .foregroundStyle(statusColor)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(bar.name ?? "Retro Bar").font(.headline)
                            Text(statusText).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if let battery = bar.battery {
                            Label("\(battery)%", systemImage: batterySymbol(battery))
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(battery <= 15 ? .red : .green)
                        }
                    }
                }

                Section("Functional settings") {
                    Picker(selection: $bar.shutterMode) {
                        ForEach(RetroBarShutterMode.allCases) { Text($0.title).tag($0) }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Shutter")
                            Text(bar.shutterMode.detail).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    ForEach(RetroBarControl.allCases) { control in
                        Picker(control.title, selection: Binding(
                            get: { bar.function(for: control) },
                            set: { bar.setFunction($0, for: control) }
                        )) {
                            ForEach(RetroBarFunction.allCases) { Text($0.title).tag($0) }
                        }
                    }
                }

                Section {
                    LabeledContent("Last signals", value: bar.recentRaw.isEmpty ? "–" : bar.recentRaw.map { String(format: "%02X", $0) }.joined(separator: " "))
                        .font(.footnote.monospaced())
                } footer: {
                    Text("Dial = ซ้ายสุด · Knob1 = ข้างชัตเตอร์ · Knob2 = ขวาสุด")
                }
            }
            .navigationTitle("Retro Bar")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .preferredColorScheme(.dark)
    }

    private var statusText: String {
        switch bar.state {
        case .connected: "เชื่อมต่อแล้ว"
        case .connecting: "กำลังเชื่อมต่อ…"
        case .searching: "กำลังค้นหา — เปิด Retro Bar แล้วจับคู่ใน Settings › Bluetooth"
        case .unauthorized: "ยังไม่ได้อนุญาต Bluetooth — เปิดใน Settings › iHerk Cam"
        case .off: "Bluetooth ปิดอยู่"
        }
    }

    private var statusColor: Color { bar.state == .connected ? .green : .secondary }

    private func batterySymbol(_ level: Int) -> String {
        switch level {
        case ..<13: "battery.0percent"
        case ..<38: "battery.25percent"
        case ..<63: "battery.50percent"
        case ..<88: "battery.75percent"
        default: "battery.100percent"
        }
    }
}
