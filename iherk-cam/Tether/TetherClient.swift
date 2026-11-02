import Foundation
import Network
import Observation
import os

nonisolated private let log = Logger(subsystem: "com.pakornpongsuknak.iherkcam", category: "tether")

/// Bonjour service the receivers advertise: the Mac app (iHerk Tether.app) and iPads in receiver mode.
nonisolated let tetherServiceType = "_iherktether._tcp"
/// Port the phone listens on (loopback only) in USB mode; the Mac reaches it through usbmuxd.
nonisolated let tetherUSBPort: UInt16 = 7150

nonisolated struct TetherFile: Sendable {
    let name: String
    let data: Data
}

enum TetherTransport: String, CaseIterable, Identifiable {
    case usb, wifi
    var id: String { rawValue }
    var title: String {
        switch self {
        case .usb: "USB"
        case .wifi: "Wi‑Fi"
        }
    }
}

/// Sends every photo to a Mac running iHerk Tether, or (Wi‑Fi only) an iPad in receiver mode.
///
/// - Wi‑Fi: finds receivers with Bonjour (same network or peer-to-peer AWDL) and connects to the
///   chosen one, or the first by name when none is chosen.
/// - USB: listens on 127.0.0.1:7150; the Mac app connects through usbmuxd over the cable
///   (the same channel Xcode uses), so no network is involved.
///
/// Either way the phone then sends, per file: "IHTK" · UInt32 BE header length ·
/// JSON `{name, size}` · payload, and the Mac replies one byte (0x01) once it is on disk.
@Observable final class TetherClient {
    enum Status: Equatable {
        case off, searching, waitingUSB, connecting(String), connected(String), denied, failed(String)
    }

    var enabled: Bool = UserDefaults.standard.bool(forKey: "tetherEnabled") {
        didSet {
            UserDefaults.standard.set(enabled, forKey: "tetherEnabled")
            enabled ? restart() : stop()
        }
    }
    var transport: TetherTransport = TetherTransport(rawValue: UserDefaults.standard.string(forKey: "tetherTransport") ?? "") ?? .usb {
        didSet {
            guard transport != oldValue else { return }
            UserDefaults.standard.set(transport.rawValue, forKey: "tetherTransport")
            if enabled { restart() }
        }
    }
    /// Also send the DNG when shooting RAW (much bigger files).
    var includeRAW: Bool = UserDefaults.standard.object(forKey: "tetherRAW") as? Bool ?? true {
        didSet { UserDefaults.standard.set(includeRAW, forKey: "tetherRAW") }
    }

    /// Wi‑Fi receiver to send to, by Bonjour name; nil = the first one found.
    var preferredReceiver: String? = UserDefaults.standard.string(forKey: "tetherReceiver") {
        didSet {
            guard preferredReceiver != oldValue else { return }
            UserDefaults.standard.set(preferredReceiver, forKey: "tetherReceiver")
            if enabled, transport == .wifi { restart() }
        }
    }
    /// Receivers currently visible over Wi‑Fi.
    private(set) var receivers: [String] = []

    private(set) var status: Status = .off
    private(set) var sentCount = 0
    private(set) var lastSent: String?
    private var pending: [TetherFile] = []
    var pendingCount: Int { pending.count }

    var isConnected: Bool { if case .connected = status { true } else { false } }

    @ObservationIgnored private var browser: NWBrowser?
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var connection: NWConnection?
    @ObservationIgnored private var sending = false
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var ackTimeout: Task<Void, Never>?
    @ObservationIgnored private var watchdog: Task<Void, Never>?
    /// Live view for the Mac (USB only).
    @ObservationIgnored let live = LiveStreamer()

    private static let maxPending = 60

    init() {
        if enabled { restart() }
    }

    /// Queues files for the Mac; they go out as soon as one is connected.
    func send(_ files: [TetherFile]) {
        guard enabled, !files.isEmpty else { return }
        pending.append(contentsOf: files)
        if pending.count > Self.maxPending { pending.removeFirst(pending.count - Self.maxPending) }
        pump()
    }

    /// Back in the foreground: sockets don't survive suspension reliably, so start fresh.
    func resume() {
        guard enabled else { return }
        restart()
    }

    func reconnect() {
        guard enabled else { return }
        restart()
    }

    // MARK: - Lifecycle

    private func tearDown() {
        receivers = []
        retryTask?.cancel()
        ackTimeout?.cancel()
        watchdog?.cancel()
        browser?.cancel()
        browser = nil
        live.stop()
        listener?.cancel()
        listener = nil
        connection?.cancel()
        connection = nil
        sending = false
    }

    private func stop() {
        tearDown()
        pending.removeAll()
        status = .off
    }

    private func restart() {
        tearDown()
        guard enabled else { status = .off; return }
        log.info("start \(self.transport.rawValue)")
        switch transport {
        case .wifi: startBrowsing()
        case .usb: startListening()
        }
        startWatchdog()
    }

    private func scheduleRetry(after seconds: Double = 2) {
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, self.enabled else { return }
            self.restart()
        }
    }

    /// Wi‑Fi: while not connected, rebuild discovery every few seconds — a browser can sit in
    /// `.waiting` after a network change, or hold a stale Bonjour result that never re-fires.
    private func startWatchdog() {
        guard transport == .wifi else { return }
        watchdog = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(8))
                guard let self, !Task.isCancelled, self.enabled else { return }
                if self.connection == nil {
                    log.info("watchdog: still not connected → restart")
                    self.restart()
                    return
                }
            }
        }
    }

    // MARK: - Wi‑Fi (Bonjour)

    private func startBrowsing() {
        status = .searching
        let params = NWParameters()
        params.includePeerToPeer = true
        let browser = NWBrowser(for: .bonjour(type: tetherServiceType, domain: nil), using: params)
        browser.stateUpdateHandler = { [weak self, weak browser] state in
            Task { @MainActor in
                guard let self, let browser, browser === self.browser else { return }
                self.browserState(state)
            }
        }
        browser.browseResultsChangedHandler = { [weak self, weak browser] results, _ in
            Task { @MainActor in
                guard let self, let browser, browser === self.browser else { return }
                self.found(results)
            }
        }
        self.browser = browser
        browser.start(queue: .main)
    }

    private func browserState(_ state: NWBrowser.State) {
        log.info("browser \(String(describing: state))")
        switch state {
        case .waiting(let error), .failed(let error):
            if case .dns(let code) = error, code == -65570 /* kDNSServiceErr_PolicyDenied */ {
                status = .denied
            } else if connection == nil {
                status = .failed(error.localizedDescription)
            }
            scheduleRetry(after: 3)
        default:
            break
        }
    }

    private func found(_ results: Set<NWBrowser.Result>) {
        log.info("found \(results.count) receiver(s)")
        let sorted = results.sorted { Self.name(of: $0.endpoint) < Self.name(of: $1.endpoint) }
        receivers = sorted.map { Self.name(of: $0.endpoint) }
        guard connection == nil else { return }
        let pick = preferredReceiver.map { name in sorted.first { Self.name(of: $0.endpoint) == name } } ?? sorted.first
        guard let result = pick else {
            status = .searching
            return
        }
        let name = Self.name(of: result.endpoint)
        let tcp = NWProtocolTCP.Options()
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 5
        tcp.keepaliveInterval = 2
        tcp.keepaliveCount = 3
        tcp.connectionTimeout = 6
        let params = NWParameters(tls: nil, tcp: tcp)
        params.includePeerToPeer = true
        status = .connecting(name)
        adopt(NWConnection(to: result.endpoint, using: params), name: name)
    }

    private static func name(of endpoint: NWEndpoint) -> String {
        if case .service(let name, _, _, _) = endpoint { return name }
        return endpoint.debugDescription
    }

    // MARK: - USB (usbmuxd → loopback listener)

    private func startListening() {
        status = .waitingUSB
        do {
            let params = NWParameters.tcp
            params.requiredInterfaceType = .loopback   // only reachable through the cable, no Local Network prompt
            params.allowLocalEndpointReuse = true
            let listener = try NWListener(using: params, on: NWEndpoint.Port(rawValue: tetherUSBPort)!)
            listener.newConnectionHandler = { [weak self, weak listener] connection in
                Task { @MainActor in
                    guard let self, let listener, listener === self.listener else { connection.cancel(); return }
                    self.handshake(connection)
                }
            }
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                Task { @MainActor in
                    guard let self, let listener, listener === self.listener else { return }
                    log.info("listener \(String(describing: state))")
                    if case .failed(let error) = state {
                        self.status = .failed(error.localizedDescription)
                        self.scheduleRetry(after: 2)
                    }
                }
            }
            self.listener = listener
            listener.start(queue: .main)
        } catch {
            status = .failed(error.localizedDescription)
            scheduleRetry(after: 2)
        }
    }

    /// The Mac opens one tunnel per channel and says which with a 4-byte hello:
    /// "IHPH" = photos (phone sends files), "IHLV" = live view.
    private func handshake(_ connection: NWConnection) {
        connection.start(queue: .main)
        connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { [weak self] data, _, _, error in
            Task { @MainActor in
                guard let self, self.enabled, self.transport == .usb, let data, error == nil else { connection.cancel(); return }
                switch String(decoding: data, as: UTF8.self) {
                case "IHPH":
                    log.info("USB: Mac connected (photos)")
                    // A new cable session replaces any old one.
                    self.ackTimeout?.cancel()
                    self.connection?.cancel()
                    self.connection = nil
                    self.sending = false
                    self.adopt(connection, name: "Mac (USB)", started: true)
                case "IHLV":
                    self.live.adopt(connection)
                default:
                    connection.cancel()
                }
            }
        }
    }

    // MARK: - Connection

    private func adopt(_ connection: NWConnection, name: String, started: Bool = false) {
        self.connection = connection
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            Task { @MainActor in
                guard let self, let connection, connection === self.connection else { return }
                log.info("connection \(name): \(String(describing: state))")
                switch state {
                case .ready:
                    self.status = .connected(name)
                    self.pump()
                case .waiting, .failed:
                    self.dropConnection()
                default:
                    break
                }
            }
        }
        if started {
            // Already ready (we read the hello on it), so no .ready event will come.
            status = .connected(name)
            pump()
        } else {
            connection.start(queue: .main)
        }
    }

    private func dropConnection() {
        log.info("drop connection")
        ackTimeout?.cancel()
        connection?.cancel()
        connection = nil
        sending = false
        guard enabled else { return }
        switch transport {
        case .wifi:
            status = .searching
            scheduleRetry()
        case .usb:
            // Keep listening; the Mac reconnects through the cable by itself.
            status = listener == nil ? .failed("listener stopped") : .waitingUSB
            if listener == nil { scheduleRetry() }
        }
    }

    // MARK: - Sending

    private func pump() {
        guard !sending, isConnected, let connection, let file = pending.first else { return }
        sending = true

        let header = (try? JSONSerialization.data(withJSONObject: ["name": file.name, "size": file.data.count])) ?? Data()
        var frame = Data("IHTK".utf8)
        var length = UInt32(header.count).bigEndian
        frame.append(Data(bytes: &length, count: 4))
        frame.append(header)
        frame.append(file.data)

        // No reply in time (the Mac went away without closing the socket) → reconnect and resend.
        let seconds = 10 + Double(file.data.count) / 1_000_000
        ackTimeout?.cancel()
        ackTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, connection === self.connection, self.sending else { return }
            log.error("ack timeout for \(file.name)")
            self.dropConnection()
        }

        connection.send(content: frame, completion: .contentProcessed { [weak self] error in
            guard let error else { return }
            Task { @MainActor in
                guard let self, connection === self.connection else { return }
                log.error("send failed: \(error.localizedDescription)")
                self.dropConnection()
            }
        })
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1) { [weak self] data, _, _, error in
            Task { @MainActor in
                guard let self, connection === self.connection else { return }
                if error == nil, data?.first == 1 {
                    self.ackTimeout?.cancel()
                    if self.pending.first?.name == file.name { self.pending.removeFirst() }
                    self.sentCount += 1
                    self.lastSent = file.name
                    self.sending = false
                    self.pump()
                } else {
                    self.dropConnection()
                }
            }
        }
    }
}
