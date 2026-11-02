import Foundation
import Network
import Observation

/// Receives photos from iHerk Cam. Advertises "_iherktether._tcp" over Bonjour (Wi‑Fi and
/// peer-to-peer) on port 7150 — registered in MSV-Brain port-registry.md.
///
/// Wire format per file: "IHTK" · UInt32 BE header length · JSON {name, size} · payload.
/// Reply: one byte 0x01 once the file is on disk.
@MainActor @Observable final class TetherServer {
    enum State: Equatable { case starting, listening, failed(String) }

    struct Incoming: Equatable {
        var name: String
        var received: Int
        var size: Int
        var fraction: Double { size > 0 ? Double(received) / Double(size) : 0 }
    }

    static let port: UInt16 = 7150
    static let serviceType = "_iherktether._tcp"

    private(set) var state: State = .starting
    private(set) var peers: [String] = []
    private(set) var incoming: Incoming?
    let serviceName = Host.current().localizedName ?? "Mac"

    /// Where files are written; the callback gets the final URL of each saved file.
    var folder: () -> URL = { FileManager.default.temporaryDirectory }
    var onFile: (URL) -> Void = { _ in }

    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var sessions: [ObjectIdentifier: Session] = [:]
    @ObservationIgnored private(set) var usb: UsbmuxClient?

    func start() {
        startUSB()
        guard listener == nil else { return }
        state = .starting
        do {
            let params = NWParameters.tcp
            params.includePeerToPeer = true
            let listener = try NWListener(using: params, on: NWEndpoint.Port(rawValue: Self.port)!)
            listener.service = NWListener.Service(name: serviceName, type: Self.serviceType)
            listener.newConnectionHandler = { [weak self] connection in
                MainActor.assumeIsolated { self?.accept(connection) }
            }
            listener.stateUpdateHandler = { [weak self] state in
                MainActor.assumeIsolated { self?.listenerState(state) }
            }
            self.listener = listener
            listener.start(queue: .main)
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func restart() {
        listener?.cancel()
        listener = nil
        start()
    }

    private func listenerState(_ newState: NWListener.State) {
        switch newState {
        case .ready: state = .listening
        case .failed(let error):
            let inUse: Bool = if case .posix(.EADDRINUSE) = error { true } else { false }
            state = .failed(inUse ? "port \(Self.port) ถูกใช้อยู่ — ปิด iherk-tether ใน Terminal ก่อน" : error.localizedDescription)
            listener?.cancel()
            listener = nil
        default: break
        }
    }

    private func accept(_ connection: NWConnection) {
        let session = Session(connection: connection, server: self)
        sessions[ObjectIdentifier(session)] = session
        session.start()
    }

    /// USB: usbmuxd tunnels to the phone's loopback listener (the phone must be in USB mode).
    private func startUSB() {
        guard usb == nil else { return }
        let usb = UsbmuxClient(devicePort: Self.port)
        usb.onTunnel = { [weak self, weak usb] connection, deviceID, _ in
            guard let self else { connection.cancel(); return }
            let session = Session(connection: connection, server: self, label: "USB")
            session.onEnd = { usb?.tunnelEnded(deviceID: deviceID) }
            self.sessions[ObjectIdentifier(session)] = session
            self.sessionReady(session)   // a cable tunnel only exists when the phone app is listening
            session.start()
        }
        self.usb = usb
        usb.start()
    }

    fileprivate func sessionReady(_ session: Session) {
        peers.append(session.peer)
    }

    fileprivate func sessionEnded(_ session: Session) {
        sessions[ObjectIdentifier(session)] = nil
        if let i = peers.firstIndex(of: session.peer) { peers.remove(at: i) }
        if incoming != nil, sessions.isEmpty { incoming = nil }
    }

    fileprivate func progress(_ value: Incoming?) { incoming = value }

    fileprivate func save(_ data: Data, name: String) throws -> URL {
        let dir = folder()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = Self.uniqueURL(in: dir, for: name)
        try data.write(to: url, options: .atomic)
        onFile(url)
        return url
    }

    private static func uniqueURL(in dir: URL, for rawName: String) -> URL {
        var name = (rawName as NSString).lastPathComponent
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
        if name.isEmpty || name.hasPrefix(".") { name = "photo_\(Int(Date().timeIntervalSince1970))\(name)" }
        var url = dir.appendingPathComponent(name)
        let base = url.deletingPathExtension().lastPathComponent, ext = url.pathExtension
        var n = 1
        while FileManager.default.fileExists(atPath: url.path) {
            url = dir.appendingPathComponent("\(base)-\(n)").appendingPathExtension(ext)
            n += 1
        }
        return url
    }
}

@MainActor private final class Session {
    let connection: NWConnection
    let peer: String
    weak var server: TetherServer?
    var onEnd: (() -> Void)?
    private var announced = false

    init(connection: NWConnection, server: TetherServer, label: String? = nil) {
        self.connection = connection
        self.server = server
        if let label {
            self.peer = label
            announced = true
        } else if case .hostPort(let host, _) = connection.endpoint {
            var text = "\(host)"
            if let pct = text.firstIndex(of: "%") { text = String(text[..<pct]) }
            peer = text
        } else {
            peer = "\(connection.endpoint)"
        }
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                guard let self else { return }
                switch state {
                case .failed, .cancelled: self.end()
                default: break
                }
            }
        }
        if case .setup = connection.state { connection.start(queue: .main) }
        readFrame()
    }

    private func end() {
        guard let server else { return }
        connection.stateUpdateHandler = nil
        connection.cancel()
        server.sessionEnded(self)
        self.server = nil
        onEnd?()
        onEnd = nil
    }

    private func read(_ count: Int, _ done: @escaping (Data) -> Void) {
        connection.receive(minimumIncompleteLength: count, maximumLength: count) { [weak self] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                if let data, data.count == count { done(data); return }
                if error != nil || isComplete { self.end() }
            }
        }
    }

    private func readFrame() {
        read(8) { [self] head in
            guard head.prefix(4) == Data("IHTK".utf8) else { return end() }
            // The first valid frame marks this as a real phone (iOS opens a spare connection too).
            if !announced { announced = true; server?.sessionReady(self) }
            let length = head.suffix(4).reduce(0) { $0 << 8 | Int($1) }
            guard length > 0, length < 65_536 else { return end() }
            read(length) { [self] headerData in
                guard let header = try? JSONSerialization.jsonObject(with: headerData) as? [String: Any],
                      let name = header["name"] as? String,
                      let size = header["size"] as? Int, size > 0, size < 1_000_000_000 else { return end() }
                var payload = Data()
                payload.reserveCapacity(size)
                server?.progress(.init(name: name, received: 0, size: size))
                readPayload(into: payload, name: name, size: size)
            }
        }
    }

    private func readPayload(into payload: Data, name: String, size: Int) {
        let chunk = min(size - payload.count, 512 * 1024)
        connection.receive(minimumIncompleteLength: 1, maximumLength: chunk) { [weak self] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self else { return }
                guard let data, !data.isEmpty, error == nil else {
                    self.server?.progress(nil)
                    return self.end()
                }
                var payload = payload
                payload.append(data)
                if payload.count < size {
                    self.server?.progress(.init(name: name, received: payload.count, size: size))
                    if isComplete { self.server?.progress(nil); return self.end() }
                    self.readPayload(into: payload, name: name, size: size)
                } else {
                    self.finish(payload, name: name)
                }
            }
        }
    }

    private func finish(_ payload: Data, name: String) {
        server?.progress(nil)
        do {
            _ = try server?.save(payload, name: name)
            connection.send(content: Data([1]), completion: .contentProcessed { _ in })
            readFrame()
        } catch {
            NSLog("iHerk Tether: write failed \(error)")
            end()
        }
    }
}
