import Foundation
import Network

/// Reaches iHerk Cam over the USB cable through usbmuxd (the daemon Xcode/Finder use to talk to
/// iPhones). Watches for attached devices and keeps a tunnel open to the phone's loopback port
/// 7150; each open tunnel is handed to `onTunnel` as a ready-to-use NWConnection.
///
/// usbmux packet: UInt32 LE total length · version 1 · type 8 (plist) · tag, then an XML plist.
@MainActor final class UsbmuxClient {
    var onTunnel: (NWConnection, _ deviceID: Int, _ serial: String) -> Void = { _, _, _ in }

    private let devicePort: UInt16
    private var listenConnection: NWConnection?
    private var devices: [Int: String] = [:]          // DeviceID → serial
    /// USB-attached iPhones, in attach order.
    private(set) var deviceIDs: [Int] = []
    private var busy: Set<Int> = []                   // connecting or tunnel open
    private var retryTasks: [Int: Task<Void, Never>] = [:]
    private var tag: UInt32 = 1

    private static let socketPath = "/var/run/usbmuxd"

    init(devicePort: UInt16) {
        self.devicePort = devicePort
    }

    func start() {
        listenConnection?.cancel()
        let connection = Self.openMux()
        listenConnection = connection
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            MainActor.assumeIsolated {
                guard let self, let connection, connection === self.listenConnection else { return }
                switch state {
                case .ready:
                    self.send(["MessageType": "Listen"], on: connection)
                    self.readMessages(on: connection)
                case .failed, .cancelled:
                    self.listenConnection = nil
                    self.devices.removeAll()
                    self.deviceIDs.removeAll()
                    Task { try? await Task.sleep(for: .seconds(3)); self.start() }
                default: break
                }
            }
        }
        connection.start(queue: .main)
    }

    /// Called when a tunnel for `deviceID` closes, so it is retried.
    func tunnelEnded(deviceID: Int) {
        busy.remove(deviceID)
        scheduleConnect(deviceID, after: 1)
    }

    // MARK: - Device events

    private func readMessages(on connection: NWConnection) {
        Self.readPacket(on: connection) { [weak self] message in
            guard let self, connection === self.listenConnection else { return }
            guard let message else { connection.cancel(); return }
            self.handle(message)
            self.readMessages(on: connection)
        }
    }

    private func handle(_ message: [String: Any]) {
        switch message["MessageType"] as? String {
        case "Attached":
            guard let id = message["DeviceID"] as? Int,
                  let props = message["Properties"] as? [String: Any],
                  props["ConnectionType"] as? String == "USB" else { return }
            devices[id] = props["SerialNumber"] as? String ?? "\(id)"
            if !deviceIDs.contains(id) { deviceIDs.append(id) }
            scheduleConnect(id, after: 0.5)
        case "Detached":
            guard let id = message["DeviceID"] as? Int else { return }
            devices[id] = nil
            deviceIDs.removeAll { $0 == id }
            retryTasks[id]?.cancel()
            retryTasks[id] = nil
        default:
            break
        }
    }

    // MARK: - Tunnels

    private func scheduleConnect(_ id: Int, after seconds: Double) {
        retryTasks[id]?.cancel()
        retryTasks[id] = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            self.connect(id)
        }
    }

    /// Photo channel: kept open automatically for every attached phone.
    private func connect(_ id: Int) {
        guard let serial = devices[id], !busy.contains(id) else { return }
        busy.insert(id)
        openTunnel(to: id, hello: "IHPH") { [weak self] connection in
            guard let self else { connection?.cancel(); return }
            if let connection {
                self.onTunnel(connection, id, serial)
            } else {
                self.busy.remove(id)
                // Phone app not running / not in USB mode yet: keep trying quietly.
                self.scheduleConnect(id, after: 2)
            }
        }
    }

    /// Opens a tunnel to the phone's port and sends the 4-byte channel hello.
    /// Completes with a ready connection, or nil if the phone isn't listening.
    func openTunnel(to id: Int, hello: String, completion: @escaping @MainActor (NWConnection?) -> Void) {
        let connection = Self.openMux()
        var done = false
        let finish: @MainActor (NWConnection?) -> Void = { result in
            guard !done else { return }
            done = true
            if result == nil { connection.cancel() }
            connection.stateUpdateHandler = nil
            completion(result)
        }
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                guard let self, !done else { return }
                switch state {
                case .ready:
                    // PortNumber is in network byte order, as an integer.
                    let port = Int((self.devicePort >> 8) | ((self.devicePort & 0xff) << 8))
                    self.send(["MessageType": "Connect", "DeviceID": id, "PortNumber": port], on: connection)
                    Self.readPacket(on: connection) { reply in
                        guard reply?["MessageType"] as? String == "Result", reply?["Number"] as? Int == 0 else { return finish(nil) }
                        connection.send(content: Data(hello.utf8), completion: .contentProcessed { _ in })
                        finish(connection)
                    }
                case .failed, .cancelled:
                    finish(nil)
                default: break
                }
            }
        }
        connection.start(queue: .main)
    }

    // MARK: - Wire

    private static func openMux() -> NWConnection {
        NWConnection(to: .unix(path: socketPath), using: .tcp)
    }

    private func send(_ body: [String: Any], on connection: NWConnection) {
        var message = body
        message["ClientVersionString"] = "iherk-tether"
        message["ProgName"] = "iHerkTether"
        guard let plist = try? PropertyListSerialization.data(fromPropertyList: message, format: .xml, options: 0) else { return }
        var packet = Data()
        for value in [UInt32(16 + plist.count), 1, 8, tag] {
            withUnsafeBytes(of: value.littleEndian) { packet.append(contentsOf: $0) }
        }
        tag &+= 1
        packet.append(plist)
        connection.send(content: packet, completion: .contentProcessed { _ in })
    }

    private static func readPacket(on connection: NWConnection, _ done: @escaping @MainActor ([String: Any]?) -> Void) {
        connection.receive(minimumIncompleteLength: 16, maximumLength: 16) { header, _, _, error in
            MainActor.assumeIsolated {
                guard let header, header.count == 16, error == nil else { return done(nil) }
                let length = header.prefix(4).enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }
                let bodyLength = length - 16
                guard bodyLength > 0, bodyLength < 1_000_000 else { return done(nil) }
                connection.receive(minimumIncompleteLength: bodyLength, maximumLength: bodyLength) { body, _, _, error in
                    MainActor.assumeIsolated {
                        guard let body, error == nil,
                              let plist = try? PropertyListSerialization.propertyList(from: body, format: nil) as? [String: Any]
                        else { return done(nil) }
                        done(plist)
                    }
                }
            }
        }
    }
}
