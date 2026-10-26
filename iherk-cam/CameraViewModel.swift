import AVFoundation
import Observation
import SwiftUI

enum ToolPanel: String, CaseIterable, Identifiable {
    case guides, looks, pro

    var id: String { rawValue }

    var title: String {
        switch self {
        case .guides: "Guides"
        case .looks: "Looks"
        case .pro: "Pro"
        }
    }
}

enum ManualParam: String, CaseIterable, Identifiable {
    case ev, shutter, iso, focus, whiteBalance

    var id: String { rawValue }

    var label: String {
        switch self {
        case .ev: "EV"
        case .shutter: "S"
        case .iso: "ISO"
        case .focus: "F"
        case .whiteBalance: "WB"
        }
    }
}

@Observable final class CameraViewModel {
    // Composition (Aurea-style)
    var guide: CompositionGuide = .thirds
    var spiralFlipH = false
    var spiralFlipV = false
    var aspect: AspectRatio = .fourThree
    var showLevel = true

    // Look & assist (FotorGear-style)
    var look: Look = .natural { didSet { pushRenderSettings() } }
    var lookIntensity: Double = 1 { didSet { pushRenderSettings() } }
    var peaking = false { didSet { pushRenderSettings() } }
    var showHistogram = true
    var raw = false
    var flash: AVCaptureDevice.FlashMode = .off
    var timerSeconds = 0

    // Manual controls
    var panel: ToolPanel? = .guides
    var manualParam: ManualParam = .shutter
    private(set) var manual = ManualSettings()
    private(set) var readout = ExposureReadout()
    private(set) var ranges = DeviceRanges()

    // Camera state
    private(set) var histogram = Histogram()
    private(set) var lenses: [Lens] = []
    private(set) var currentLens: Lens?
    private(set) var isDemo = false
    private(set) var authorization: AVAuthorizationStatus = .notDetermined
    private(set) var countdown: Int?
    private(set) var isCapturing = false
    private(set) var shutterFlash = false
    private(set) var thumbnail: UIImage?
    var message: String?

    @ObservationIgnored let renderer = PreviewRenderer()
    @ObservationIgnored let motion = MotionMonitor()
    @ObservationIgnored private let service = CameraService()
    @ObservationIgnored private var started = false

    static let shutterStops: [Double] = [
        1.0 / 8000, 1.0 / 4000, 1.0 / 2000, 1.0 / 1000, 1.0 / 500, 1.0 / 250, 1.0 / 125,
        1.0 / 60, 1.0 / 30, 1.0 / 15, 1.0 / 8, 1.0 / 4, 1.0 / 2, 1,
    ]

    var availableShutterStops: [Double] {
        let stops = Self.shutterStops.filter { ranges.shutter.contains($0) }
        return stops.isEmpty ? Self.shutterStops : stops
    }

    func start() async {
        guard !started else { return }
        started = true

        authorization = AVCaptureDevice.authorizationStatus(for: .video)
        if authorization == .notDetermined {
            authorization = await AVCaptureDevice.requestAccess(for: .video) ? .authorized : .denied
        }

        let renderer = renderer
        service.onFrame = { renderer.push($0) }
        service.onHistogram = { [weak self] histogram in
            Task { @MainActor in self?.histogram = histogram }
        }
        service.onReadout = { [weak self] readout in
            Task { @MainActor in self?.readout = readout }
        }
        service.onConfigured = { [weak self] lenses, lens, ranges, isDemo in
            Task { @MainActor in
                guard let self else { return }
                self.lenses = lenses
                self.currentLens = lens
                self.ranges = ranges
                self.isDemo = isDemo
                if !ranges.supportsRAW { self.raw = false }
                self.service.apply(self.manual)
            }
        }
        // Without permission the service still falls back to the demo feed if no device is usable.
        if authorization == .authorized || AVCaptureDevice.default(for: .video) == nil {
            service.start()
        }
        motion.start()
        pushRenderSettings()
    }

    func resume() {
        guard started, authorization == .authorized else { return }
        service.start()
        motion.start()
    }

    func suspend() {
        service.stop()
        motion.stop()
    }

    private func pushRenderSettings() {
        renderer.update(.init(look: look, intensity: lookIntensity, peaking: peaking))
    }

    // MARK: - Lens

    func select(_ lens: Lens) {
        guard lens != currentLens else { return }
        currentLens = lens
        manual.focus = nil
        service.switchLens(lens)
    }

    // MARK: - Manual

    func isAuto(_ param: ManualParam) -> Bool {
        switch param {
        case .ev: manual.bias == 0
        case .shutter: manual.shutter == nil
        case .iso: manual.iso == nil
        case .focus: manual.focus == nil
        case .whiteBalance: manual.temperature == nil
        }
    }

    func setAuto(_ param: ManualParam) {
        switch param {
        case .ev: manual.bias = 0
        case .shutter: manual.shutter = nil
        case .iso: manual.iso = nil
        case .focus: manual.focus = nil
        case .whiteBalance: manual.temperature = nil
        }
        service.apply(manual)
    }

    func resetAllManual() {
        manual = ManualSettings()
        service.apply(manual)
    }

    /// Dial position (0...1) for the parameter: manual value if set, otherwise the live auto reading.
    func dialValue(_ param: ManualParam) -> Double {
        switch param {
        case .ev:
            return Double((manual.bias - ranges.bias.lowerBound) / (ranges.bias.upperBound - ranges.bias.lowerBound))
        case .shutter:
            let stops = availableShutterStops
            let seconds = manual.shutter ?? readout.shutter
            let index = stops.indices.min { abs(log2(stops[$0] / seconds)) < abs(log2(stops[$1] / seconds)) } ?? 0
            return stops.count > 1 ? Double(index) / Double(stops.count - 1) : 0
        case .iso:
            let iso = Double(manual.iso ?? readout.iso)
            let lo = log2(Double(ranges.iso.lowerBound)), hi = log2(Double(ranges.iso.upperBound))
            return (log2(iso) - lo) / max(hi - lo, 0.001)
        case .focus:
            return Double(manual.focus ?? readout.lensPosition)
        case .whiteBalance:
            return (Double(manual.temperature ?? readout.temperature) - 2500) / 6500
        }
    }

    func setDial(_ param: ManualParam, to value: Double) {
        let v = value.clamped(to: 0...1)
        switch param {
        case .ev:
            let raw = ranges.bias.lowerBound + Float(v) * (ranges.bias.upperBound - ranges.bias.lowerBound)
            manual.bias = (raw * 3).rounded() / 3
        case .shutter:
            let stops = availableShutterStops
            manual.shutter = stops[Int((v * Double(stops.count - 1)).rounded())]
        case .iso:
            let lo = log2(Double(ranges.iso.lowerBound)), hi = log2(Double(ranges.iso.upperBound))
            manual.iso = Float(pow(2, lo + v * (hi - lo))).rounded()
        case .focus:
            guard ranges.supportsManualFocus else { return }
            manual.focus = Float((v * 100).rounded() / 100)
        case .whiteBalance:
            manual.temperature = Float((2500 + v * 6500) / 50).rounded() * 50
        }
        service.apply(manual)
    }

    func displayValue(_ param: ManualParam) -> String {
        switch param {
        case .ev:
            return manual.bias == 0 ? "±0" : String(format: "%+.1f", manual.bias)
        case .shutter:
            return Self.formatShutter(manual.shutter ?? readout.shutter)
        case .iso:
            return "\(Int((manual.iso ?? readout.iso).rounded()))"
        case .focus:
            return String(format: "%.2f", manual.focus ?? readout.lensPosition)
        case .whiteBalance:
            return "\(Int((manual.temperature ?? readout.temperature) / 50) * 50)K"
        }
    }

    static func formatShutter(_ seconds: Double) -> String {
        if seconds >= 0.5 { return String(format: "%.1f\"", seconds) }
        return "1/\(Int((1 / seconds).rounded()))"
    }

    // MARK: - Focus

    func tapToFocus(at point: CGPoint) {
        service.focus(at: point, lockFocus: manual.focus != nil, lockExposure: manual.shutter != nil || manual.iso != nil)
    }

    // MARK: - Capture

    func cycleFlash() {
        flash = switch flash {
        case .off: .auto
        case .auto: .on
        default: .off
        }
    }

    func cycleTimer() {
        timerSeconds = switch timerSeconds {
        case 0: 3
        case 3: 10
        default: 0
        }
    }

    func shutterPressed() {
        guard !isCapturing, countdown == nil else {
            countdown = nil
            return
        }
        if timerSeconds == 0 {
            capture()
            return
        }
        Task {
            countdown = timerSeconds
            while let remaining = countdown, remaining > 0 {
                try? await Task.sleep(for: .seconds(1))
                guard countdown != nil else { return }
                countdown = remaining - 1
            }
            countdown = nil
            capture()
        }
    }

    private func capture() {
        isCapturing = true
        withAnimation(.easeOut(duration: 0.08)) { shutterFlash = true }
        Task {
            try? await Task.sleep(for: .milliseconds(120))
            withAnimation(.easeIn(duration: 0.2)) { shutterFlash = false }
        }

        let look = look, intensity = lookIntensity, aspect = aspect
        service.capture(raw: raw, flash: flash) { [weak self] result in
            Task { @MainActor in
                guard let self else { return }
                do {
                    let photo = try result.get()
                    let thumb = try await Task.detached {
                        try await PhotoSaver.save(photo, look: look, intensity: intensity, aspect: aspect)
                    }.value
                    withAnimation(.spring) { self.thumbnail = thumb }
                } catch {
                    self.message = error.localizedDescription
                }
                self.isCapturing = false
            }
        }
    }

    func openPhotos() {
        if let url = URL(string: "photos-redirect://") {
            UIApplication.shared.open(url)
        }
    }
}
