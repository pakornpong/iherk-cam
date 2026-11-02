import Foundation
import ImageIO
import Network
import Observation
import Photos
import UIKit
import os

nonisolated private let log = Logger(subsystem: "com.pakornpongsuknak.iherkcam", category: "receiver")

/// One received shot: the viewable file plus the DNG when it was shot in RAW.
struct ReceivedShot: Identifiable, Equatable {
    let id: String          // base file name without extension
    var url: URL
    var rawURL: URL?
    var date: Date

    var name: String { url.lastPathComponent }
}

/// Turns an iPad into a receive-only tether target over Wi‑Fi. It advertises the same Bonjour
/// service as the Mac app (iHerk Tether), so iHerk Cam on the iPhone finds it unchanged, and
/// speaks the same wire format: "IHTK" · UInt32 BE header length · JSON {name, size} · payload,
/// answered with one byte (0x01) once the file is on disk.
///
/// The listener takes any free port; Bonjour carries the port to the phone.
@Observable final class TetherReceiver {
    enum State: Equatable { case starting, listening, denied, failed(String) }

    struct Incoming: Equatable {
        var name: String
        var received: Int
        var size: Int
        var fraction: Double { size > 0 ? Double(received) / Double(size) : 0 }
    }

    static let imageExtensions: Set<String> = ["heic", "heif", "jpg", "jpeg", "png", "dng"]

    private(set) var state: State = .starting
    private(set) var peers: [String] = []
    private(set) var incoming: Incoming?
    private(set) var shots: [ReceivedShot] = []   // oldest first
    var selection: ReceivedShot.ID?
    /// Bumped on every new shot so the screen can flash.
    private(set) var newShotCount = 0

    /// Also copy each received photo into the iPad's Photos library.
    var saveToPhotos: Bool = UserDefaults.standard.object(forKey: "receiverSaveToPhotos") as? Bool ?? true {
        didSet { UserDefaults.standard.set(saveToPhotos, forKey: "receiverSaveToPhotos") }
    }
    /// Jump to each new shot as it arrives.
    var follow: Bool = UserDefaults.standard.object(forKey: "receiverFollow") as? Bool ?? true {
        didSet { UserDefaults.standard.set(follow, forKey: "receiverFollow") }
    }

    let serviceName = UIDevice.current.name
    /// Received files live here; they are also visible in the Files app (On My iPad › iHerk Cam).
    let folder: URL = URL.documentsDirectory.appendingPathComponent("Received", isDirectory: true)

    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var sessions: [ObjectIdentifier: ReceiverSession] = [:]
    @ObservationIgnored private var thumbCache: [URL: UIImage] = [:]

    init() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        reload()
    }

    var selected: ReceivedShot? { shots.first { $0.id == selection } ?? shots.last }

    // MARK: - Listener

    func start() {
        guard listener == nil else { return }
        state = .starting
        do {
            let params = NWParameters.tcp
            params.includePeerToPeer = true
            let listener = try NWListener(using: params)
            listener.service = NWListener.Service(name: serviceName, type: tetherServiceType)
            listener.newConnectionHandler = { [weak self, weak listener] connection in
                Task { @MainActor in
                    guard let self, let listener, listener === self.listener else { connection.cancel(); return }
                    self.accept(connection)
                }
            }
            listener.stateUpdateHandler = { [weak self, weak listener] state in
                Task { @MainActor in
                    guard let self, let listener, listener === self.listener else { return }
                    self.listenerState(state)
                }
            }
            self.listener = listener
            listener.start(queue: .main)
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        for session in sessions.values { session.cancel() }
        sessions.removeAll()
        peers.removeAll()
        incoming = nil
    }

    func restart() {
        stop()
        start()
    }

    private func listenerState(_ newState: NWListener.State) {
        log.info("listener \(String(describing: newState))")
        switch newState {
        case .ready:
            state = .listening
        case .waiting(let error), .failed(let error):
            if case .dns(let code) = error, code == -65570 /* kDNSServiceErr_PolicyDenied */ {
                state = .denied
            } else {
                state = .failed(error.localizedDescription)
            }
            if case .failed = newState {
                listener?.cancel()
                listener = nil
            }
        default:
            break
        }
    }

    private func accept(_ connection: NWConnection) {
        let session = ReceiverSession(connection: connection, receiver: self)
        sessions[ObjectIdentifier(session)] = session
        session.start()
    }

    fileprivate func sessionReady(_ session: ReceiverSession) {
        peers.append(session.peer)
    }

    fileprivate func sessionEnded(_ session: ReceiverSession) {
        sessions[ObjectIdentifier(session)] = nil
        if let i = peers.firstIndex(of: session.peer) { peers.remove(at: i) }
        if sessions.isEmpty { incoming = nil }
    }

    fileprivate func progress(_ value: Incoming?) { incoming = value }

    fileprivate func save(_ data: Data, name: String) throws {
        let url = Self.uniqueURL(in: folder, for: name)
        try data.write(to: url, options: .atomic)
        add(url)
        if saveToPhotos, url.pathExtension.lowercased() != "dng" {
            Task { await Self.addToPhotos(url) }
        }
    }

    private static func addToPhotos(_ url: URL) async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: url, options: nil)
            }
        } catch {
            log.error("save to Photos failed: \(error.localizedDescription)")
        }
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

    // MARK: - Library

    func reload() {
        let keys: [URLResourceKey] = [.creationDateKey, .contentModificationDateKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
        var byID: [String: ReceivedShot] = [:]
        for url in files where Self.imageExtensions.contains(url.pathExtension.lowercased()) {
            let values = try? url.resourceValues(forKeys: Set(keys))
            merge(url, date: values?.creationDate ?? values?.contentModificationDate ?? .distantPast, into: &byID)
        }
        shots = byID.values.sorted { ($0.date, $0.id) < ($1.date, $1.id) }
        selection = shots.last?.id
    }

    private func add(_ url: URL) {
        var byID = Dictionary(uniqueKeysWithValues: shots.map { ($0.id, $0) })
        let id = Self.id(of: url)
        let isNew = byID[id] == nil
        merge(url, date: .now, into: &byID)
        shots = byID.values.sorted { ($0.date, $0.id) < ($1.date, $1.id) }
        if isNew {
            newShotCount += 1
            if follow { selection = id }
        }
    }

    func move(_ offset: Int) {
        guard !shots.isEmpty else { return }
        let current = shots.firstIndex { $0.id == selected?.id } ?? shots.count - 1
        selection = shots[min(max(current + offset, 0), shots.count - 1)].id
    }

    func delete(_ shot: ReceivedShot) {
        for url in [shot.url, shot.rawURL].compactMap({ $0 }) {
            try? FileManager.default.removeItem(at: url)
            thumbCache[url] = nil
        }
        let index = shots.firstIndex(of: shot)
        shots.removeAll { $0.id == shot.id }
        if let index, !shots.isEmpty { selection = shots[min(index, shots.count - 1)].id }
    }

    private static func id(of url: URL) -> String { url.deletingPathExtension().lastPathComponent }

    private func merge(_ url: URL, date: Date, into byID: inout [String: ReceivedShot]) {
        let id = Self.id(of: url)
        let isRaw = url.pathExtension.lowercased() == "dng"
        if var shot = byID[id] {
            if isRaw {
                shot.rawURL = url
            } else {
                if shot.url.pathExtension.lowercased() == "dng" { shot.rawURL = shot.url }
                shot.url = url
            }
            shot.date = min(shot.date, date)
            byID[id] = shot
        } else {
            byID[id] = ReceivedShot(id: id, url: url, rawURL: isRaw ? url : nil, date: date)
        }
    }

    // MARK: - Images

    func thumbnail(for url: URL) async -> UIImage? {
        if let cached = thumbCache[url] { return cached }
        let image = await Task.detached(priority: .utility) { Self.decode(url, maxPixel: 300) }.value
        thumbCache[url] = image
        return image
    }

    /// Screen-sized decode: full 48 MP frames would use ~200 MB each.
    func displayImage(for url: URL, maxPixel: Int) async -> UIImage? {
        await Task.detached(priority: .userInitiated) { Self.decode(url, maxPixel: maxPixel) }.value
    }

    nonisolated private static func decode(_ url: URL, maxPixel: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }

    nonisolated static func info(for url: URL) -> String {
        var parts: [String] = []
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] {
            if let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int {
                parts.append("\(w)×\(h)")
            }
            if let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] {
                if let t = exif[kCGImagePropertyExifExposureTime] as? Double, t > 0 {
                    parts.append(t >= 1 ? String(format: "%.1fs", t) : "1/\(Int((1 / t).rounded()))")
                }
                if let f = exif[kCGImagePropertyExifFNumber] as? Double { parts.append(String(format: "f/%.1f", f)) }
                if let iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [Int])?.first { parts.append("ISO \(iso)") }
                if let mm = exif[kCGImagePropertyExifFocalLenIn35mmFilm] as? Int { parts.append("\(mm)mm") }
            }
        }
        if let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
            parts.append(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
        }
        return parts.joined(separator: "  ·  ")
    }
}

private final class ReceiverSession {
    let connection: NWConnection
    let peer: String
    weak var receiver: TetherReceiver?
    private var announced = false

    init(connection: NWConnection, receiver: TetherReceiver) {
        self.connection = connection
        self.receiver = receiver
        if case .hostPort(let host, _) = connection.endpoint {
            var text = "\(host)"
            if let pct = text.firstIndex(of: "%") { text = String(text[..<pct]) }
            peer = text
        } else {
            peer = "\(connection.endpoint)"
        }
    }

    func start() {
        connection.stateUpdateHandler = { [weak self] state in
            Task { @MainActor in
                switch state {
                case .failed, .cancelled: self?.end()
                default: break
                }
            }
        }
        connection.start(queue: .main)
        readFrame()
    }

    func cancel() {
        connection.stateUpdateHandler = nil
        connection.cancel()
        receiver = nil
    }

    private func end() {
        guard let receiver else { return }
        connection.stateUpdateHandler = nil
        connection.cancel()
        receiver.sessionEnded(self)
        self.receiver = nil
    }

    private func read(_ count: Int, _ done: @escaping (Data) -> Void) {
        connection.receive(minimumIncompleteLength: count, maximumLength: count) { [weak self] data, _, isComplete, error in
            Task { @MainActor in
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
            if !announced { announced = true; receiver?.sessionReady(self) }
            let length = head.suffix(4).reduce(0) { $0 << 8 | Int($1) }
            guard length > 0, length < 65_536 else { return end() }
            read(length) { [self] headerData in
                guard let header = try? JSONSerialization.jsonObject(with: headerData) as? [String: Any],
                      let name = header["name"] as? String,
                      let size = header["size"] as? Int, size > 0, size < 1_000_000_000 else { return end() }
                var payload = Data()
                payload.reserveCapacity(size)
                receiver?.progress(.init(name: name, received: 0, size: size))
                readPayload(into: payload, name: name, size: size)
            }
        }
    }

    private func readPayload(into payload: Data, name: String, size: Int) {
        let chunk = min(size - payload.count, 512 * 1024)
        connection.receive(minimumIncompleteLength: 1, maximumLength: chunk) { [weak self] data, _, isComplete, error in
            Task { @MainActor in
                guard let self else { return }
                guard let data, !data.isEmpty, error == nil else {
                    self.receiver?.progress(nil)
                    return self.end()
                }
                var payload = payload
                payload.append(data)
                if payload.count < size {
                    self.receiver?.progress(.init(name: name, received: payload.count, size: size))
                    if isComplete { self.receiver?.progress(nil); return self.end() }
                    self.readPayload(into: payload, name: name, size: size)
                } else {
                    self.finish(payload, name: name)
                }
            }
        }
    }

    private func finish(_ payload: Data, name: String) {
        receiver?.progress(nil)
        do {
            try receiver?.save(payload, name: name)
            connection.send(content: Data([1]), completion: .contentProcessed { _ in })
            readFrame()
        } catch {
            log.error("write failed: \(error.localizedDescription)")
            end()
        }
    }
}
