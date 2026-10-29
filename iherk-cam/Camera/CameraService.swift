import AVFoundation
import CoreImage
import CoreImage.CIFilterBuiltins
import Synchronization

nonisolated struct Lens: Identifiable, Hashable, Sendable {
    let id: String
    let label: String
    let position: AVCaptureDevice.Position
    /// Field of view relative to the main 1× camera (0.5 for ultra-wide, 4 for tele…).
    var base: Double = 1
    /// iPhone multi-camera device that switches lenses automatically while zooming.
    var isVirtual = false
}

nonisolated struct ExposureReadout: Equatable, Sendable {
    var iso: Float = 100
    var shutter: Double = 1.0 / 60
    var lensPosition: Float = 0.5
    var temperature: Float = 5500
    var bias: Float = 0
    var aperture: Float = 1.8
}

nonisolated struct DeviceRanges: Equatable, Sendable {
    var iso: ClosedRange<Float> = 50...3200
    var shutter: ClosedRange<Double> = (1.0 / 8000)...1
    var bias: ClosedRange<Float> = -3...3
    var supportsManualFocus = true
    var supportsRAW = false
    /// Selectable f-numbers. One entry (or none) means the aperture is fixed.
    var apertureStops: [Float] = []
    /// Zoom limits and lens switch points, in displayed "×" units (1× = main camera).
    var minZoom: Double = 1
    var maxZoom: Double = 1
    var zoomPresets: [Double] = []
}

nonisolated struct Histogram: Equatable, Sendable {
    static let bins = 64
    var red = [Float](repeating: 0, count: bins)
    var green = [Float](repeating: 0, count: bins)
    var blue = [Float](repeating: 0, count: bins)
    var luma = [Float](repeating: 0, count: bins)
}

/// Manual exposure request. `nil` means automatic for that parameter.
nonisolated struct ManualSettings: Equatable, Sendable {
    var shutter: Double?
    var iso: Float?
    var focus: Float?
    var temperature: Float?
    var bias: Float = 0
    /// f-number; nil = auto. Only used on cameras with a variable aperture (iOS 27+).
    var aperture: Float?
}

nonisolated struct CapturedPhoto: @unchecked Sendable {
    var image: CIImage
    var rawData: Data?
}

nonisolated enum CameraError: LocalizedError {
    case captureFailed

    var errorDescription: String? { "ถ่ายภาพไม่สำเร็จ" }
}

/// Owns the AVCaptureSession. All configuration runs on `sessionQueue`; frames arrive on `videoQueue`.
/// When no camera exists (Simulator) it renders a synthetic scene so the whole pipeline still runs.
nonisolated final class CameraService: NSObject, @unchecked Sendable {
    var onFrame: ((CIImage) -> Void)?
    var onHistogram: ((Histogram) -> Void)?
    var onReadout: ((ExposureReadout) -> Void)?
    var onConfigured: (([Lens], Lens?, DeviceRanges, Bool) -> Void)?

    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "iherk.cam.session")
    private let videoQueue = DispatchQueue(label: "iherk.cam.video", qos: .userInteractive)
    private let videoOutput = AVCaptureVideoDataOutput()
    private let photoOutput = AVCapturePhotoOutput()
    private var device: AVCaptureDevice?
    private var input: AVCaptureDeviceInput?
    private var lenses: [Lens] = []
    private var activeLens: Lens?
    /// Connection rotation that makes this camera's frames upright in portrait (90° for the back
    /// cameras; the iPhone 18 Pro's square front sensor needs 0°).
    private var portraitAngle: CGFloat = 90
    private var frameIndex = 0
    private let pendingCaptures = Mutex<[Int64: PhotoCaptureDelegate]>([:])

    // Demo source state (videoQueue only, except `demoManual`).
    private var demoTimer: DispatchSourceTimer?
    private var demoStart = Date()
    private var demoPool: CVPixelBufferPool?
    private let demoContext = CIContext()
    private let demoManual = Mutex(ManualSettings())
    private let latestDemoFrame = Mutex<CIImage?>(nil)

    var isDemo: Bool { device == nil }

    func start(autoLens: Bool) {
        sessionQueue.async { [self] in
            if session.isRunning || demoTimer != nil { return }
            lenses = Self.discoverLenses()
            let main = lenses.first { $0.label == "1×" } ?? lenses.first
            let initial = autoLens ? (lenses.first { $0.isVirtual } ?? main) : main
            guard let initial, let dev = AVCaptureDevice(uniqueID: initial.id) else {
                startDemo()
                onConfigured?([], nil, DeviceRanges(), true)
                return
            }
            session.beginConfiguration()
            session.sessionPreset = .photo
            videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            videoOutput.alwaysDiscardsLateVideoFrames = true
            videoOutput.setSampleBufferDelegate(self, queue: videoQueue)
            if session.canAddOutput(videoOutput) { session.addOutput(videoOutput) }
            if session.canAddOutput(photoOutput) { session.addOutput(photoOutput) }
            attach(dev, lens: initial)
            session.commitConfiguration()
            session.startRunning()
            onConfigured?(lenses, initial, ranges(for: dev), false)
        }
    }

    func stop() {
        sessionQueue.async { [self] in
            if session.isRunning { session.stopRunning() }
        }
    }

    func switchLens(_ lens: Lens) {
        sessionQueue.async { [self] in
            guard let dev = AVCaptureDevice(uniqueID: lens.id), dev != device else { return }
            session.beginConfiguration()
            attach(dev, lens: lens)
            session.commitConfiguration()
            onConfigured?(lenses, lens, ranges(for: dev), false)
        }
    }

    private func attach(_ dev: AVCaptureDevice, lens: Lens) {
        if let input { session.removeInput(input) }
        guard let newInput = try? AVCaptureDeviceInput(device: dev), session.canAddInput(newInput) else { return }
        session.addInput(newInput)
        input = newInput
        device = dev
        activeLens = lens
        if (try? dev.lockForConfiguration()) != nil {
            // Virtual devices start on the ultra-wide; open at the main camera's 1× like the system app.
            let start = dev.isVirtualDevice ? 1 / zoomMultiplier(dev) : 1
            dev.videoZoomFactor = CGFloat(start).clamped(to: dev.minAvailableVideoZoomFactor...dev.maxAvailableVideoZoomFactor)
            dev.unlockForConfiguration()
        }

        portraitAngle = Self.portraitRotationAngle(for: dev)
        let mirrored = dev.position == .front
        for connection in [videoOutput.connection(with: .video), photoOutput.connection(with: .video)] {
            guard let connection else { continue }
            if connection.isVideoRotationAngleSupported(portraitAngle) { connection.videoRotationAngle = portraitAngle }
            if connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = mirrored
            }
        }
        if let largest = dev.activeFormat.supportedMaxPhotoDimensions.max(by: { $0.width * $0.height < $1.width * $1.height }) {
            photoOutput.maxPhotoDimensions = largest
        }
        photoOutput.isAppleProRAWEnabled = photoOutput.isAppleProRAWSupported
        photoOutput.maxPhotoQualityPrioritization = .quality
    }

    private func ranges(for dev: AVCaptureDevice) -> DeviceRanges {
        let format = dev.activeFormat
        return DeviceRanges(
            iso: format.minISO...format.maxISO,
            shutter: format.minExposureDuration.seconds...min(format.maxExposureDuration.seconds, 1),
            bias: dev.minExposureTargetBias...dev.maxExposureTargetBias,
            supportsManualFocus: dev.isLockingFocusWithCustomLensPositionSupported,
            supportsRAW: !photoOutput.availableRawPhotoPixelFormatTypes.isEmpty,
            apertureStops: Self.apertureStops(dev),
            minZoom: Double(dev.minAvailableVideoZoomFactor) * zoomMultiplier(dev),
            maxZoom: min(Double(dev.maxAvailableVideoZoomFactor) * zoomMultiplier(dev), Self.maxDisplayZoom),
            zoomPresets: zoomPresets(dev)
        )
    }

    static let maxDisplayZoom = 15.0

    private static func apertureStops(_ dev: AVCaptureDevice) -> [Float] {
        if #available(iOS 27.0, *) {
            let stops = dev.activeFormat.recommendedLensApertureStops
            if !stops.isEmpty { return stops }
        }
        return [dev.lensAperture]
    }

    /// Converts the device's `videoZoomFactor` into displayed "×" units.
    private func zoomMultiplier(_ dev: AVCaptureDevice) -> Double {
        if dev.isVirtualDevice { return Double(dev.displayVideoZoomFactorMultiplier) }
        return activeLens?.base ?? 1
    }

    private func zoomPresets(_ dev: AVCaptureDevice) -> [Double] {
        guard dev.isVirtualDevice else { return [] }
        let m = zoomMultiplier(dev)
        var presets = [Double(dev.minAvailableVideoZoomFactor) * m]
        presets += dev.virtualDeviceSwitchOverVideoZoomFactors.map { $0.doubleValue * m }
        if !presets.contains(where: { abs($0 - 2) < 0.2 }), let last = presets.last, last > 2.5 { presets.append(2) }
        return presets.map { ($0 * 10).rounded() / 10 }.sorted()
    }

    private static func discoverLenses() -> [Lens] {
        let back = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInUltraWideCamera, .builtInWideAngleCamera, .builtInTelephotoCamera],
            mediaType: .video, position: .back
        ).devices
        let wideFOV = back.first { $0.deviceType == .builtInWideAngleCamera }?.activeFormat.videoFieldOfView ?? 70
        func zoom(of dev: AVCaptureDevice) -> String {
            let factor = tan(Double(wideFOV) * .pi / 360) / tan(Double(dev.activeFormat.videoFieldOfView) * .pi / 360)
            if dev.deviceType == .builtInWideAngleCamera { return "1×" }
            let rounded = (factor * 10).rounded() / 10
            return rounded == rounded.rounded() ? "\(Int(rounded))×" : "\(rounded)×"
        }
        func base(of dev: AVCaptureDevice) -> Double {
            tan(Double(wideFOV) * .pi / 360) / tan(Double(dev.activeFormat.videoFieldOfView) * .pi / 360)
        }
        var lenses = back.map { Lens(id: $0.uniqueID, label: zoom(of: $0), position: .back, base: $0.deviceType == .builtInWideAngleCamera ? 1 : base(of: $0)) }
        let virtual = [AVCaptureDevice.DeviceType.builtInTripleCamera, .builtInDualWideCamera, .builtInDualCamera]
            .lazy.compactMap { AVCaptureDevice.default($0, for: .video, position: .back) }.first
        if let virtual {
            lenses.append(Lens(id: virtual.uniqueID, label: "Auto", position: .back, isVirtual: true))
        }
        if let front = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) {
            lenses.append(Lens(id: front.uniqueID, label: "Front", position: .front))
        }
        return lenses
    }

    // MARK: - Zoom

    /// Smoothly ramps to `display` zoom ("×" units). On a virtual device iOS switches lenses on its own.
    func setZoom(_ display: Double) {
        sessionQueue.async { [self] in
            guard let dev = device, (try? dev.lockForConfiguration()) != nil else { return }
            let upper = min(dev.maxAvailableVideoZoomFactor, CGFloat(Self.maxDisplayZoom / zoomMultiplier(dev)))
            let target = CGFloat(display / zoomMultiplier(dev)).clamped(to: dev.minAvailableVideoZoomFactor...upper)
            dev.ramp(toVideoZoomFactor: target, withRate: 24)
            dev.unlockForConfiguration()
        }
    }

    // MARK: - Manual controls

    func apply(_ manual: ManualSettings) {
        if isDemo {
            demoManual.withLock { $0 = manual }
            return
        }
        sessionQueue.async { [self] in
            guard let dev = device, (try? dev.lockForConfiguration()) != nil else { return }
            defer { dev.unlockForConfiguration() }

            let bias = manual.bias.clamped(to: dev.minExposureTargetBias...dev.maxExposureTargetBias)
            if manual.shutter == nil && manual.iso == nil && manual.aperture == nil {
                if dev.isExposureModeSupported(.continuousAutoExposure) { dev.exposureMode = .continuousAutoExposure }
                dev.setExposureTargetBias(bias)
            } else if Self.applyApertureExposure(manual, to: dev) {
                // Priority mode (A / S / ISO); the auto parameters still follow EV bias.
                dev.setExposureTargetBias(bias)
            } else if dev.isExposureModeSupported(.custom) {
                let format = dev.activeFormat
                let currentSeconds = dev.exposureDuration.seconds
                let currentISO = dev.iso
                // Hold overall exposure when only one of shutter/ISO is set manually.
                let seconds = (manual.shutter ?? currentSeconds * Double(currentISO / (manual.iso ?? currentISO)))
                    .clamped(to: format.minExposureDuration.seconds...format.maxExposureDuration.seconds)
                let iso = (manual.iso ?? currentISO * Float(currentSeconds / seconds))
                    .clamped(to: format.minISO...format.maxISO)
                dev.setExposureModeCustom(duration: CMTime(seconds: seconds, preferredTimescale: 1_000_000), iso: iso)
            }

            if let focus = manual.focus, dev.isLockingFocusWithCustomLensPositionSupported {
                dev.setFocusModeLocked(lensPosition: focus.clamped(to: 0...1))
            } else if manual.focus == nil, dev.isFocusModeSupported(.continuousAutoFocus) {
                dev.focusMode = .continuousAutoFocus
            }

            if let temperature = manual.temperature, dev.isWhiteBalanceModeSupported(.locked) {
                var gains = dev.deviceWhiteBalanceGains(for: .init(temperature: temperature, tint: 0))
                let maxGain = dev.maxWhiteBalanceGain
                gains.redGain = gains.redGain.clamped(to: 1...maxGain)
                gains.greenGain = gains.greenGain.clamped(to: 1...maxGain)
                gains.blueGain = gains.blueGain.clamped(to: 1...maxGain)
                dev.setWhiteBalanceModeLocked(with: gains)
            } else if manual.temperature == nil, dev.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                dev.whiteBalanceMode = .continuousAutoWhiteBalance
            }
        }
    }

    /// Variable-aperture cameras (iOS 27): lock whichever of aperture / shutter / ISO is manual and let
    /// auto-exposure drive the rest ("priority" modes). Returns false when not applicable or unsupported.
    private static func applyApertureExposure(_ manual: ManualSettings, to dev: AVCaptureDevice) -> Bool {
        guard #available(iOS 27.0, *), apertureStops(dev).count > 1, dev.isExposureModeSupported(.custom) else { return false }
        let format = dev.activeFormat
        let aperture = manual.aperture.map { $0.clamped(to: format.minLensAperture...format.maxLensAperture) } ?? AVCaptureDevice.autoLensAperture
        let duration = manual.shutter.map {
            CMTime(seconds: $0.clamped(to: format.minExposureDuration.seconds...format.maxExposureDuration.seconds), preferredTimescale: 1_000_000)
        } ?? AVCaptureDevice.autoExposureDuration
        let iso = manual.iso.map { $0.clamped(to: format.minISO...format.maxISO) } ?? AVCaptureDevice.autoISO
        if format.supportsExposureModeCustom(lensAperture: aperture, duration: duration, iso: iso) {
            dev.setExposureModeCustom(lensAperture: aperture, duration: duration, iso: iso)
            return true
        }
        // Combination not supported as a priority mode: lock everything, holding current values for the rest.
        let fixedAperture = manual.aperture == nil ? AVCaptureDevice.currentLensAperture : aperture
        let fixedDuration = manual.shutter == nil ? AVCaptureDevice.currentExposureDuration : duration
        let fixedISO = manual.iso == nil ? AVCaptureDevice.currentISO : iso
        guard format.supportsExposureModeCustom(lensAperture: fixedAperture, duration: fixedDuration, iso: fixedISO) else { return false }
        dev.setExposureModeCustom(lensAperture: fixedAperture, duration: fixedDuration, iso: fixedISO)
        return true
    }

    /// `point` is normalized (0...1) in the upright preview image.
    func focus(at point: CGPoint, lockFocus: Bool, lockExposure: Bool) {
        sessionQueue.async { [self] in
            guard let dev = device, (try? dev.lockForConfiguration()) != nil else { return }
            defer { dev.unlockForConfiguration() }
            // Preview is rotated 90° from the sensor; front preview is also mirrored.
            let poi = dev.position == .front ? CGPoint(x: point.y, y: point.x) : CGPoint(x: point.y, y: 1 - point.x)
            if !lockFocus, dev.isFocusPointOfInterestSupported, dev.isFocusModeSupported(.autoFocus) {
                dev.focusPointOfInterest = poi
                dev.focusMode = .autoFocus
            }
            if !lockExposure, dev.isExposurePointOfInterestSupported, dev.isExposureModeSupported(.continuousAutoExposure) {
                dev.exposurePointOfInterest = poi
                dev.exposureMode = .continuousAutoExposure
            }
        }
    }

    // MARK: - Capture

    func capture(raw: Bool, flash: AVCaptureDevice.FlashMode, completion: @escaping @Sendable (Result<CapturedPhoto, Error>) -> Void) {
        if isDemo {
            videoQueue.async { [self] in
                if let frame = latestDemoFrame.withLock({ $0 }) {
                    completion(.success(CapturedPhoto(image: frame)))
                } else {
                    completion(.failure(CameraError.captureFailed))
                }
            }
            return
        }
        sessionQueue.async { [self] in
            let settings: AVCapturePhotoSettings
            let rawFormats = photoOutput.availableRawPhotoPixelFormatTypes
            let processed: [String: Any] = photoOutput.availablePhotoCodecTypes.contains(.hevc) ? [AVVideoCodecKey: AVVideoCodecType.hevc] : [:]
            if raw, let rawFormat = rawFormats.first(where: AVCapturePhotoOutput.isAppleProRAWPixelFormat) ?? rawFormats.first {
                settings = AVCapturePhotoSettings(rawPixelFormatType: rawFormat, processedFormat: processed)
            } else {
                settings = processed.isEmpty ? AVCapturePhotoSettings() : AVCapturePhotoSettings(format: processed)
            }
            settings.flashMode = photoOutput.supportedFlashModes.contains(flash) ? flash : .off
            settings.maxPhotoDimensions = photoOutput.maxPhotoDimensions
            if let connection = photoOutput.connection(with: .video), let angle = captureAngle(), connection.isVideoRotationAngleSupported(angle) {
                connection.videoRotationAngle = angle
            }

            let id = settings.uniqueID
            let delegate = PhotoCaptureDelegate { [weak self] result in
                self?.pendingCaptures.withLock { _ = $0.removeValue(forKey: id) }
                completion(result)
            }
            pendingCaptures.withLock { $0[id] = delegate }
            photoOutput.capturePhoto(with: settings, delegate: delegate)
        }
    }

    /// Rotation for a horizon-level photo, fed by the motion sensor (the UI itself is portrait-locked).
    static let deviceRotationAngle = Mutex<CGFloat>(90)

    private func captureAngle() -> CGFloat? {
        // How far the phone is turned from portrait. The front sensor faces the other way, so turns are reversed.
        let turn = Self.deviceRotationAngle.withLock { $0 } - 90
        let angle = device?.position == .front ? portraitAngle - turn : portraitAngle + turn
        return (angle.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
    }

    /// Upright-in-portrait rotation for `dev`. iOS 27 reports it directly; before that, the coordinator's
    /// horizon-level angle (which follows the phone's physical orientation) is normalised against a
    /// back camera, whose portrait angle is always 90°.
    private static func portraitRotationAngle(for dev: AVCaptureDevice) -> CGFloat {
        let coordinator = AVCaptureDevice.RotationCoordinator(device: dev, previewLayer: nil)
        if #available(iOS 27.0, *) {
            let angle = coordinator.videoRotationAngleRelative(toDeviceOrientation: .portrait)
            return angle
        }
        guard dev.position == .front,
              let back = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else { return 90 }
        let front = coordinator.videoRotationAngleForHorizonLevelCapture
        let turn = AVCaptureDevice.RotationCoordinator(device: back, previewLayer: nil).videoRotationAngleForHorizonLevelCapture - 90
        let angle = front + turn
        return (angle.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
    }

    // MARK: - Demo source

    private func startDemo() {
        videoQueue.async { [self] in
            let timer = DispatchSource.makeTimerSource(queue: videoQueue)
            timer.schedule(deadline: .now(), repeating: .milliseconds(33))
            timer.setEventHandler { [weak self] in self?.renderDemoFrame() }
            timer.resume()
            demoTimer = timer
        }
    }

    private func renderDemoFrame() {
        let width = 1080, height = 1440
        if demoPool == nil {
            let attrs: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:],
            ]
            CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &demoPool)
        }
        guard let demoPool else { return }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, demoPool, &buffer)
        guard let buffer else { return }

        let manual = demoManual.withLock { $0 }
        let scene = DemoScene.image(width: CGFloat(width), height: CGFloat(height), time: Date().timeIntervalSince(demoStart), manual: manual)
        demoContext.render(scene, to: buffer)
        let image = CIImage(cvPixelBuffer: buffer)
        latestDemoFrame.withLock { $0 = image }
        deliver(image, buffer: buffer)

        var readout = ExposureReadout()
        readout.iso = manual.iso ?? 100
        readout.shutter = manual.shutter ?? 1.0 / 60
        readout.lensPosition = manual.focus ?? 0.5
        readout.temperature = manual.temperature ?? 5500
        readout.bias = manual.bias
        if frameIndex % 10 == 0 { onReadout?(readout) }
    }

    private func deliver(_ image: CIImage, buffer: CVPixelBuffer) {
        frameIndex += 1
        onFrame?(image)
        if frameIndex % 4 == 0 { onHistogram?(Self.histogram(of: buffer)) }
    }

    static func histogram(of buffer: CVPixelBuffer) -> Histogram {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return Histogram() }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
        let pixels = base.assumingMemoryBound(to: UInt8.self)
        var r = [UInt32](repeating: 0, count: Histogram.bins), g = r, b = r, l = r
        let step = 6
        for y in stride(from: 0, to: height, by: step) {
            let row = pixels + y * rowBytes
            for x in stride(from: 0, to: width, by: step) {
                let px = row + x * 4
                let bv = Int(px[0]), gv = Int(px[1]), rv = Int(px[2])
                r[rv >> 2] += 1
                g[gv >> 2] += 1
                b[bv >> 2] += 1
                l[(rv * 54 + gv * 183 + bv * 19) >> 10] += 1
            }
        }
        func normalized(_ bins: [UInt32]) -> [Float] {
            // Normalize against a high percentile so one spike doesn't flatten the rest.
            let peak = Float(max(bins.sorted()[bins.count - 3], 1))
            return bins.map { min(Float($0) / peak, 1) }
        }
        return Histogram(red: normalized(r), green: normalized(g), blue: normalized(b), luma: normalized(l))
    }
}

extension CameraService: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let buffer = sampleBuffer.imageBuffer else { return }
        deliver(CIImage(cvPixelBuffer: buffer), buffer: buffer)
        if frameIndex % 10 == 0, let dev = device {
            let temp = dev.temperatureAndTintValues(for: dev.deviceWhiteBalanceGains).temperature
            onReadout?(ExposureReadout(
                iso: dev.iso, shutter: dev.exposureDuration.seconds, lensPosition: dev.lensPosition,
                temperature: temp, bias: dev.exposureTargetBias, aperture: dev.lensAperture
            ))
        }
    }
}

nonisolated final class PhotoCaptureDelegate: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    private let completion: (Result<CapturedPhoto, Error>) -> Void
    private var processedData: Data?
    private var rawData: Data?
    private var error: Error?

    init(completion: @escaping (Result<CapturedPhoto, Error>) -> Void) {
        self.completion = completion
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if let error { self.error = error; return }
        if photo.isRawPhoto { rawData = photo.fileDataRepresentation() } else { processedData = photo.fileDataRepresentation() }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings, error: Error?) {
        if let error = error ?? self.error {
            completion(.failure(error))
        } else if let data = processedData ?? rawData,
                  let image = CIImage(data: data, options: [.applyOrientationProperty: true]) {
            completion(.success(CapturedPhoto(image: image, rawData: rawData)))
        } else {
            completion(.failure(CameraError.captureFailed))
        }
    }
}

/// Synthetic viewfinder content for the Simulator. Manual settings visibly affect it.
nonisolated enum DemoScene {
    static func image(width: CGFloat, height: CGFloat, time: Double, manual: ManualSettings) -> CIImage {
        let extent = CGRect(x: 0, y: 0, width: width, height: height)
        let sky = CIFilter.linearGradient()
        sky.point0 = CGPoint(x: 0, y: height)
        sky.point1 = CGPoint(x: 0, y: height * 0.35)
        sky.color0 = CIColor(red: 0.18, green: 0.35, blue: 0.75)
        sky.color1 = CIColor(red: 0.98, green: 0.72, blue: 0.45)

        let sunX = width * (0.5 + 0.3 * sin(time * 0.4))
        let sun = CIFilter.radialGradient()
        sun.center = CGPoint(x: sunX, y: height * 0.55)
        sun.radius0 = 60
        sun.radius1 = 220
        sun.color0 = CIColor(red: 1, green: 0.95, blue: 0.8)
        sun.color1 = CIColor(red: 1, green: 0.8, blue: 0.5, alpha: 0)

        let ground = CIFilter.checkerboardGenerator()
        ground.center = CGPoint(x: width / 2 + CGFloat(time * 20).truncatingRemainder(dividingBy: 160), y: 0)
        ground.color0 = CIColor(red: 0.2, green: 0.38, blue: 0.2)
        ground.color1 = CIColor(red: 0.12, green: 0.26, blue: 0.14)
        ground.width = 80
        ground.sharpness = 1

        let label = CIFilter.textImageGenerator()
        label.text = "iHerk Cam · DEMO"
        label.fontName = "HelveticaNeue-Bold"
        label.fontSize = 72
        let text = label.outputImage.map {
            $0.transformed(by: CGAffineTransform(translationX: (width - $0.extent.width) / 2, y: height * 0.22))
        }

        var image = sun.outputImage!.composited(over: sky.outputImage!)
        image = ground.outputImage!.cropped(to: CGRect(x: 0, y: 0, width: width, height: height * 0.35)).composited(over: image)
        if let text { image = text.composited(over: image) }
        image = image.cropped(to: extent)

        let ev = log2((manual.shutter ?? 1.0 / 60) * 60) + log2(Double(manual.iso ?? 100) / 100) + Double(manual.bias)
        if ev != 0 { image = image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: ev]) }
        if let temperature = manual.temperature {
            let filter = CIFilter.temperatureAndTint()
            filter.inputImage = image
            filter.neutral = CIVector(x: 5500, y: 0)
            filter.targetNeutral = CIVector(x: CGFloat(temperature), y: 0)
            image = filter.outputImage ?? image
        }
        if let focus = manual.focus {
            let blur = abs(Double(focus) - 0.5) * 30
            if blur > 0.5 { image = image.clampedToExtent().applyingGaussianBlur(sigma: blur) }
        }
        return image.cropped(to: extent)
    }
}

nonisolated extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self { min(max(self, range.lowerBound), range.upperBound) }
}
