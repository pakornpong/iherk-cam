import AppKit
import ImageIO
import Network
import Observation
import SwiftUI

/// Live view from iHerk Cam over the USB cable. Runs only while the Live window is open, so the
/// phone isn't encoding frames nobody watches.
///
/// Phone → Mac per frame: "IHLF" · UInt32 BE JSON length · JSON {size, info} · JPEG.
/// Mac → Phone: 'A' after each frame (flow control), 'S' to press the shutter.
@MainActor @Observable final class LiveClient {
    enum State: Equatable { case idle, noDevice, waitingForApp, live }

    private(set) var state: State = .idle
    private(set) var frame: CGImage?
    private(set) var info = ""
    private(set) var fps: Double = 0
    /// Bumped when a shutter command is sent, for a visual cue.
    private(set) var shutterCount = 0

    @ObservationIgnored var usb: () -> UsbmuxClient? = { nil }
    @ObservationIgnored private var connection: NWConnection?
    @ObservationIgnored private var active = false
    @ObservationIgnored private var retry: Task<Void, Never>?
    @ObservationIgnored private var frameTimes: [Date] = []

    /// Live window appeared.
    func activate() {
        guard !active else { return }
        active = true
        connect()
    }

    /// Live window closed: drop the tunnel so the phone stops streaming.
    func deactivate() {
        active = false
        retry?.cancel()
        connection?.cancel()
        connection = nil
        frame = nil
        state = .idle
    }

    func shutter() {
        guard let connection, state == .live else { return }
        connection.send(content: Data("S".utf8), completion: .contentProcessed { _ in })
        shutterCount += 1
    }

    private func connect() {
        guard active, connection == nil else { return }
        guard let usb = usb(), let device = usb.deviceIDs.first else {
            state = .noDevice
            return scheduleRetry()
        }
        usb.openTunnel(to: device, hello: "IHLV") { [weak self] connection in
            guard let self else { connection?.cancel(); return }
            guard self.active, let connection else {
                connection?.cancel()
                self.state = .waitingForApp
                return self.scheduleRetry()
            }
            self.connection = connection
            connection.stateUpdateHandler = { [weak self] state in
                MainActor.assumeIsolated {
                    guard let self, connection === self.connection else { return }
                    if case .failed = state { self.lost() } else if case .cancelled = state { self.lost() }
                }
            }
            self.readFrame(on: connection)
        }
    }

    private func lost() {
        connection?.cancel()
        connection = nil
        frame = nil
        guard active else { return }
        state = .waitingForApp
        scheduleRetry()
    }

    private func scheduleRetry() {
        retry?.cancel()
        retry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.connect()
        }
    }

    private func read(_ count: Int, on connection: NWConnection, _ done: @escaping @MainActor (Data) -> Void) {
        connection.receive(minimumIncompleteLength: count, maximumLength: count) { [weak self] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self, connection === self.connection else { return }
                if let data, data.count == count { return done(data) }
                if error != nil || isComplete { self.lost() }
            }
        }
    }

    private func readFrame(on connection: NWConnection) {
        read(8, on: connection) { [self] head in
            guard head.prefix(4) == Data("IHLF".utf8) else { return lost() }
            let length = head.suffix(4).reduce(0) { $0 << 8 | Int($1) }
            guard length > 0, length < 65_536 else { return lost() }
            read(length, on: connection) { [self] headerData in
                guard let header = try? JSONSerialization.jsonObject(with: headerData) as? [String: Any],
                      let size = header["size"] as? Int, size > 0, size < 20_000_000 else { return lost() }
                read(size, on: connection) { [self] jpeg in
                    connection.send(content: Data("A".utf8), completion: .contentProcessed { _ in })
                    show(jpeg, info: header["info"] as? String ?? "")
                    readFrame(on: connection)
                }
            }
        }
    }

    private func show(_ jpeg: Data, info: String) {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return }
        frame = image
        self.info = info
        state = .live
        let now = Date()
        frameTimes.append(now)
        frameTimes.removeAll { now.timeIntervalSince($0) > 1 }
        fps = Double(frameTimes.count)
    }
}

struct LiveWindow: View {
    let live: LiveClient
    @State private var flash = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color.black
                if let frame = live.frame {
                    Image(decorative: frame, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                } else {
                    placeholder
                }
                Color.white.opacity(flash ? 0.6 : 0).allowsHitTesting(false)
            }
            .overlay(alignment: .topTrailing) {
                if live.state == .live {
                    Text("● LIVE  \(Int(live.fps)) fps")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(.black.opacity(0.55), in: .capsule)
                        .foregroundStyle(.red)
                        .padding(12)
                }
            }
            bottomBar
        }
        .background(Color.black)
        .preferredColorScheme(.dark)
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(.space) { live.shutter(); return .handled }
        .onKeyPress(.return) { live.shutter(); return .handled }
        .onAppear { focused = true; live.activate() }
        .onDisappear { live.deactivate() }
        .onChange(of: live.shutterCount) {
            flash = true
            withAnimation(.easeOut(duration: 0.35)) { flash = false }
        }
    }

    private var bottomBar: some View {
        ZStack {
            HStack {
                Text(live.state == .live ? live.info : "")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                Text("Space = ถ่าย").font(.caption).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16)

            Button(action: live.shutter) {
                ZStack {
                    Circle().stroke(.white, lineWidth: 3).frame(width: 54, height: 54)
                    Circle().fill(live.state == .live ? .white : .gray).frame(width: 44, height: 44)
                }
            }
            .buttonStyle(.plain)
            .disabled(live.state != .live)
            .help("ถ่ายภาพ (Space)")
        }
        .frame(height: 74)
        .background(Color(white: 0.08))
    }

    private var placeholder: some View {
        VStack(spacing: 12) {
            Image(systemName: live.state == .noDevice ? "cable.connector" : "iphone.gen3.radiowaves.left.and.right")
                .font(.system(size: 48, weight: .thin))
                .foregroundStyle(.secondary)
            Text(placeholderText)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
    }

    private var placeholderText: String {
        switch live.state {
        case .noDevice: "เสียบสาย USB‑C ระหว่าง iPhone กับ Mac"
        case .waitingForApp: "เปิดแอป iHerk Cam บน iPhone\nกดไอคอน 💻 → เปิด \"ส่งรูปเข้า Mac\" → เลือก USB"
        case .idle, .live: "กำลังเชื่อมต่อ…"
        }
    }
}
