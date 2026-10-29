import CoreBluetooth
import Foundation
import Observation

/// Physical controls on the Fotorgear Retro Bar II (names match the FotorGear app).
enum RetroBarControl: String, CaseIterable, Identifiable {
    case dial, knob1, knob2

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dial: "Dial"
        case .knob1: "Knob1"
        case .knob2: "Knob2"
        }
    }

    var defaultFunction: RetroBarFunction {
        switch self {
        case .dial: .zoom
        case .knob1: .ev
        case .knob2: .filter
        }
    }
}

/// What a dial/knob click does in the app.
enum RetroBarFunction: String, CaseIterable, Identifiable {
    case zoom, ev, aperture, shutterSpeed, iso, focus, whiteBalance, filter, aspect, none

    var id: String { rawValue }

    var title: String {
        switch self {
        case .zoom: "Zoom"
        case .ev: "EV"
        case .aperture: "Aperture"
        case .shutterSpeed: "Shutter Speed"
        case .iso: "ISO"
        case .focus: "Focus"
        case .whiteBalance: "White Balance"
        case .filter: "Filter"
        case .aspect: "Aspect Ratio"
        case .none: "Off"
        }
    }
}

enum RetroBarShutterMode: String, CaseIterable, Identifiable {
    case focusShutter, shutter

    var id: String { rawValue }

    var title: String {
        switch self {
        case .focusShutter: "Focus+Shutter"
        case .shutter: "Shutter"
        }
    }

    var detail: String {
        switch self {
        case .focusShutter: "2 จังหวะ: กดครึ่งเดียว = โฟกัส/วัดแสง, กดสุด = ถ่าย"
        case .shutter: "1 จังหวะ: แตะปุ่มก็ถ่ายทันที"
        }
    }
}

enum RetroBarEvent: Equatable {
    /// Shutter half-press (first stage). The full press arrives separately as a HID volume key.
    case halfPress
    case rotate(RetroBarControl, step: Int)
}

/// Talks to the Retro Bar over its vendor GATT service.
///
/// Protocol (captured from the FotorGear app via iOS Bluetooth HCI log, 2026-10-29):
/// - Service `FFE0`, characteristic `FFE1` (read + notify), one byte per event. No handshake;
///   subscribing is enough.
///   - `0x01` shutter half-press (stage 1, confirmed on device). Full press (stage 2) is only sent as a HID
///     Volume Up/Down key, which reaches the app through `onCameraCaptureEvent`.
///   - `0x05` / `0x06` Dial    left / right
///   - `0x08` / `0x09` Knob1   left / right
///   - `0x10` / `0x11` Knob2   left / right
///   - `>= 0x80` battery: percent = value − 0x80 (matches FotorGear app)
@Observable final class RetroBar: NSObject {
    enum State: Equatable { case off, searching, connecting, connected, unauthorized }

    private(set) var state: State = .off
    private(set) var name: String?
    private(set) var battery: Int?
    private(set) var lastRaw: UInt8?
    /// Most recent signals, newest first — shown in settings to verify the mapping.
    private(set) var recentRaw: [UInt8] = []

    var shutterMode: RetroBarShutterMode {
        didSet { defaults.set(shutterMode.rawValue, forKey: "retroBar.shutterMode") }
    }
    private(set) var functions: [RetroBarControl: RetroBarFunction]

    @ObservationIgnored var onEvent: ((RetroBarEvent) -> Void)?

    @ObservationIgnored private var central: CBCentralManager?
    @ObservationIgnored private var peripheral: CBPeripheral?
    @ObservationIgnored private let defaults = UserDefaults.standard

    static let service = CBUUID(string: "FFE0")
    static let eventChar = CBUUID(string: "FFE1")

    override init() {
        shutterMode = RetroBarShutterMode(rawValue: UserDefaults.standard.string(forKey: "retroBar.shutterMode") ?? "") ?? .focusShutter
        var fns: [RetroBarControl: RetroBarFunction] = [:]
        for control in RetroBarControl.allCases {
            let saved = UserDefaults.standard.string(forKey: "retroBar.\(control.rawValue)") ?? ""
            fns[control] = RetroBarFunction(rawValue: saved) ?? control.defaultFunction
        }
        functions = fns
        super.init()
    }

    func function(for control: RetroBarControl) -> RetroBarFunction {
        functions[control] ?? control.defaultFunction
    }

    func setFunction(_ function: RetroBarFunction, for control: RetroBarControl) {
        functions[control] = function
        defaults.set(function.rawValue, forKey: "retroBar.\(control.rawValue)")
    }

    func start() {
        if central == nil {
            central = CBCentralManager(delegate: self, queue: .main)
        } else {
            connectIfNeeded()
        }
    }

    private func connectIfNeeded() {
        guard let central, central.state == .poweredOn else { return }
        if let peripheral, peripheral.state == .connected || peripheral.state == .connecting { return }

        // The bar is normally already connected to iOS as a HID accessory, so it no longer advertises.
        if let known = central.retrieveConnectedPeripherals(withServices: [Self.service]).first {
            attach(known)
            return
        }
        state = .searching
        central.scanForPeripherals(withServices: [Self.service])
    }

    private func attach(_ p: CBPeripheral) {
        central?.stopScan()
        peripheral = p
        p.delegate = self
        name = p.name
        state = .connecting
        central?.connect(p)
    }

    fileprivate func handle(_ value: UInt8) {
        lastRaw = value
        if value < 0x80 {
            recentRaw.insert(value, at: 0)
            if recentRaw.count > 10 { recentRaw.removeLast() }
            print("[RetroBar] 0x" + String(format: "%02X", value))
        }
        switch value {
        case 0x80...: battery = Int(value) - 0x80
        case 0x01: onEvent?(.halfPress)
        case 0x05: onEvent?(.rotate(.dial, step: -1))
        case 0x06: onEvent?(.rotate(.dial, step: 1))
        case 0x08: onEvent?(.rotate(.knob1, step: -1))
        case 0x09: onEvent?(.rotate(.knob1, step: 1))
        case 0x10: onEvent?(.rotate(.knob2, step: -1))
        case 0x11: onEvent?(.rotate(.knob2, step: 1))
        default: break
        }
    }
}

extension RetroBar: CBCentralManagerDelegate {
    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn: connectIfNeeded()
        case .unauthorized: state = .unauthorized
        default: state = .off
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover p: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
        if peripheral == nil { attach(p) }
    }

    func centralManager(_ central: CBCentralManager, didConnect p: CBPeripheral) {
        state = .connected
        name = p.name
        p.discoverServices([Self.service])
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        peripheral = nil
        connectIfNeeded()
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        state = .searching
        battery = nil
        // Re-arm: CoreBluetooth reconnects as soon as the bar comes back in range.
        central.connect(p)
    }
}

extension RetroBar: CBPeripheralDelegate {
    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        for service in p.services ?? [] where service.uuid == Self.service {
            p.discoverCharacteristics([Self.eventChar], for: service)
        }
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        for char in service.characteristics ?? [] where char.uuid == Self.eventChar {
            p.setNotifyValue(true, for: char)
            p.readValue(for: char)
        }
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor char: CBCharacteristic, error: Error?) {
        guard char.uuid == Self.eventChar, let byte = char.value?.first else { return }
        handle(byte)
    }
}
