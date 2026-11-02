import CoreImage
import Foundation
import Network
import Observation
import os

nonisolated private let log = Logger(subsystem: "com.pakornpongsuknak.iherkcam", category: "live")

/// What the Mac's Live window shows: the graded viewfinder frame, turned the way the phone is
/// held and cropped to the selected aspect ratio — i.e. what the shot will look like.
nonisolated struct LiveSnapshot: @unchecked Sendable {
    var image: CIImage
    var settings: PreviewRenderer.Settings
    /// Clockwise degrees (multiple of 90) that make the frame upright for the viewer.
    var rotation: Double
    var aspect: AspectRatio
    var info: String
}

/// Streams the viewfinder to the Mac over a USB tunnel and takes shutter commands back.
///
/// Phone → Mac, per frame: "IHLF" · UInt32 BE JSON length · JSON `{size, info}` · JPEG.
/// Mac → Phone: 'A' = frame received (flow control, ≤2 in flight), 'S' = press the shutter.
@Observable final class LiveStreamer {
    @ObservationIgnored var snapshot: () -> LiveSnapshot? = { nil }
    @ObservationIgnored var onShutter: () -> Void = {}
    /// True while the Mac's Live window is receiving frames.
    private(set) var isStreaming = false

    @ObservationIgnored private var connection: NWConnection?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var inFlight = 0

    private static let maxInFlight = 2
    private static let fps: Double = 30
    private nonisolated static let maxDimension: CGFloat = 1280

    /// Takes over a tunnel the Mac opened with the "IHLV" hello (already started and ready).
    func adopt(_ connection: NWConnection) {
        stop()
        log.info("live: Mac opened Live view")
        self.connection = connection
        isStreaming = true
        inFlight = 0
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            Task { @MainActor in
                guard let self, let connection, connection === self.connection else { return }
                if case .failed = state { self.stop() } else if case .cancelled = state { self.stop() }
            }
        }
        readCommands(on: connection)
        loop = Task { [weak self] in await self?.run(on: connection) }
    }

    func stop() {
        loop?.cancel()
        loop = nil
        connection?.cancel()
        connection = nil
        if isStreaming { isStreaming = false }
    }

    private func readCommands(on connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64) { [weak self] data, _, isComplete, error in
            Task { @MainActor in
                guard let self, connection === self.connection else { return }
                for byte in data ?? Data() {
                    switch byte {
                    case UInt8(ascii: "A"): self.inFlight = max(0, self.inFlight - 1)
                    case UInt8(ascii: "S"): self.onShutter()
                    default: break
                    }
                }
                if error != nil || isComplete { self.stop(); return }
                self.readCommands(on: connection)
            }
        }
    }

    private func run(on connection: NWConnection) async {
        let interval = 1 / Self.fps
        while !Task.isCancelled, connection === self.connection {
            let started = Date()
            if inFlight < Self.maxInFlight, let snap = snapshot(),
               let frame = await Task.detached(priority: .userInitiated, operation: { Self.encode(snap) }).value {
                guard !Task.isCancelled, connection === self.connection else { return }
                inFlight += 1
                connection.send(content: frame, completion: .contentProcessed { _ in })
            }
            let wait = interval - Date().timeIntervalSince(started)
            try? await Task.sleep(for: .seconds(max(wait, 0.005)))
        }
    }

    private nonisolated static let context = CIContext(options: [.cacheIntermediates: false])

    private nonisolated static func encode(_ snap: LiveSnapshot) -> Data? {
        var image = snap.image
        // Scale first so grading runs on fewer pixels.
        let scale = min(1, maxDimension / max(image.extent.width, image.extent.height))
        image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        image = PreviewRenderer.process(image, settings: snap.settings)
        if snap.rotation != 0 {
            // Turn the portrait-locked frame back to how the phone is held (same angle the UI glyphs use).
            image = image.transformed(by: CGAffineTransform(rotationAngle: snap.rotation * .pi / 180))
        }
        image = image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
        image = snap.aspect.crop(image)

        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let jpeg = context.jpegRepresentation(of: image, colorSpace: colorSpace,
                                                    options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.7])
        else { return nil }

        let header = (try? JSONSerialization.data(withJSONObject: ["size": jpeg.count, "info": snap.info])) ?? Data()
        var frame = Data("IHLF".utf8)
        var length = UInt32(header.count).bigEndian
        frame.append(Data(bytes: &length, count: 4))
        frame.append(header)
        frame.append(jpeg)
        return frame
    }
}
