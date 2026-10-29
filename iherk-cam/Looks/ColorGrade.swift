import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import Synchronization

/// The eight HSL / Color Mixer bands, Lightroom-style.
nonisolated enum HSLBand: String, CaseIterable, Identifiable, Codable, Sendable {
    case red, orange, yellow, green, aqua, blue, purple, magenta

    var id: String { rawValue }

    var title: String { rawValue.capitalized }

    /// Centre hue in degrees.
    var hue: Float {
        switch self {
        case .red: 0
        case .orange: 30
        case .yellow: 60
        case .green: 120
        case .aqua: 180
        case .blue: 240
        case .purple: 270
        case .magenta: 300
        }
    }
}

nonisolated struct HSLAdjust: Codable, Equatable, Sendable {
    var hue: Double = 0         // -100...100
    var saturation: Double = 0  // -100...100
    var luminance: Double = 0   // -100...100

    var isZero: Bool { hue == 0 && saturation == 0 && luminance == 0 }
}

/// One colour-grading wheel: hue angle, saturation (distance from centre) and luminance.
nonisolated struct GradeWheel: Codable, Equatable, Sendable {
    var hue: Double = 0         // 0...360
    var saturation: Double = 0  // 0...100
    var luminance: Double = 0   // -100...100
}

/// Lightroom-style develop settings. Colour work is baked into a 3D LUT; clarity, vignette and grain
/// are applied as image filters so they scale with the picture.
nonisolated struct ColorGrade: Codable, Equatable, Sendable {
    // Light
    var exposure: Double = 0    // -3...3 EV
    var contrast: Double = 0    // -100...100
    var highlights: Double = 0
    var shadows: Double = 0
    var whites: Double = 0
    var blacks: Double = 0
    // Colour
    var temperature: Double = 0 // -100...100
    var tint: Double = 0
    var vibrance: Double = 0
    var saturation: Double = 0
    // Colour mixer
    var hsl: [HSLBand: HSLAdjust] = [:]
    // Colour grading
    var shadowWheel = GradeWheel()
    var midtoneWheel = GradeWheel()
    var highlightWheel = GradeWheel()
    var globalWheel = GradeWheel()
    var blending: Double = 50   // 0...100
    var balance: Double = 0     // -100...100
    // Effects
    var clarity: Double = 0     // 0...100
    var vignette: Double = 0    // -100...100 (negative darkens edges, like Lightroom)
    var grain: Double = 0       // 0...100

    static let identity = ColorGrade()

    var isIdentity: Bool { self == .identity }

    subscript(band: HSLBand) -> HSLAdjust {
        get { hsl[band] ?? HSLAdjust() }
        set { hsl[band] = newValue.isZero ? nil : newValue }
    }

    // MARK: - Rendering

    func apply(to image: CIImage) -> CIImage {
        guard !isIdentity else { return image }
        let extent = image.extent
        var out = image

        if clarity > 0 {
            // Large-radius, low-amount unsharp mask = local contrast.
            let filter = CIFilter.unsharpMask()
            filter.inputImage = out.clampedToExtent()
            filter.radius = Float(max(extent.width, extent.height) / 60)
            filter.intensity = Float(clarity / 100 * 0.8)
            out = filter.outputImage?.cropped(to: extent) ?? out
        }

        if needsCube {
            let cube = CIFilter.colorCubeWithColorSpace()
            cube.cubeDimension = Float(Self.cubeSize)
            cube.cubeData = Self.cubeData(for: self)
            cube.colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
            cube.inputImage = out
            out = cube.outputImage ?? out
        }

        if vignette != 0 {
            let filter = CIFilter.vignetteEffect()
            filter.inputImage = out
            filter.center = CGPoint(x: extent.midX, y: extent.midY)
            filter.radius = Float(max(extent.width, extent.height)) * 0.35
            filter.falloff = 0.6
            // CIVignetteEffect darkens with positive intensity; Lightroom darkens with negative amount.
            filter.intensity = Float(-vignette / 100)
            out = filter.outputImage ?? out
        }

        if grain > 0 {
            out = Look.addGrain(to: out, amount: Float(grain / 100 * 0.18), extent: extent)
        }
        return out.cropped(to: extent)
    }

    private var needsCube: Bool {
        var colourOnly = self
        colourOnly.clarity = 0
        colourOnly.vignette = 0
        colourOnly.grain = 0
        return !colourOnly.isIdentity
    }

    // MARK: - LUT

    private static let cubeSize = 33
    private static let cache = Mutex<(ColorGrade, Data)?>(nil)

    private static func cubeData(for grade: ColorGrade) -> Data {
        if let hit = cache.withLock({ $0 }), hit.0 == grade { return hit.1 }
        let n = cubeSize
        var values = [Float]()
        values.reserveCapacity(n * n * n * 4)
        let scale = 1 / Float(n - 1)
        let prepared = Prepared(grade)
        for bi in 0..<n {
            for gi in 0..<n {
                for ri in 0..<n {
                    let c = prepared.transform(Float(ri) * scale, Float(gi) * scale, Float(bi) * scale)
                    values.append(c.0)
                    values.append(c.1)
                    values.append(c.2)
                    values.append(1)
                }
            }
        }
        let data = values.withUnsafeBufferPointer { Data(buffer: $0) }
        cache.withLock { $0 = (grade, data) }
        return data
    }

    /// Parameters converted once to the units the per-pixel transform uses.
    private struct Prepared {
        let exposureGain: Float
        let contrast: Float
        let highlights: Float, shadows: Float
        let blackPoint: Float, whitePoint: Float
        let wb: (Float, Float, Float)
        let vibrance: Float, saturation: Float
        let hsl: [(center: Float, hue: Float, sat: Float, lum: Float)]
        let wheels: (shadow: (Float, Float, Float), mid: (Float, Float, Float), high: (Float, Float, Float), global: (Float, Float, Float))
        let wheelLum: (shadow: Float, mid: Float, high: Float, global: Float)
        let pivotLow: Float, pivotHigh: Float

        init(_ g: ColorGrade) {
            exposureGain = pow(2, Float(g.exposure))
            contrast = Float(g.contrast / 100)
            highlights = Float(g.highlights / 100)
            shadows = Float(g.shadows / 100)
            blackPoint = Float(-g.blacks / 100) * 0.12
            whitePoint = 1 - Float(g.whites / 100) * 0.15
            let t = Float(g.temperature / 100) * 0.25, ti = Float(g.tint / 100) * 0.2
            wb = (1 + t, 1 - ti, 1 - t)
            vibrance = Float(g.vibrance / 100)
            saturation = Float(g.saturation / 100)
            hsl = HSLBand.allCases.compactMap { band in
                let a = g[band]
                guard !a.isZero else { return nil }
                return (band.hue, Float(a.hue / 100) * 30, Float(a.saturation / 100), Float(a.luminance / 100) * 0.3)
            }
            func tintOf(_ w: GradeWheel) -> (Float, Float, Float) {
                guard w.saturation > 0 else { return (0, 0, 0) }
                let rgb = Prepared.hueRGB(Float(w.hue))
                let s = Float(w.saturation / 100) * 0.2
                // Zero-mean so the wheel shifts colour without changing brightness.
                let mean = (rgb.0 + rgb.1 + rgb.2) / 3
                return ((rgb.0 - mean) * s, (rgb.1 - mean) * s, (rgb.2 - mean) * s)
            }
            wheels = (tintOf(g.shadowWheel), tintOf(g.midtoneWheel), tintOf(g.highlightWheel), tintOf(g.globalWheel))
            wheelLum = (Float(g.shadowWheel.luminance / 100) * 0.2, Float(g.midtoneWheel.luminance / 100) * 0.2,
                        Float(g.highlightWheel.luminance / 100) * 0.2, Float(g.globalWheel.luminance / 100) * 0.2)
            // Balance moves the split between shadows and highlights; blending widens the overlap.
            let centre = 0.5 - Float(g.balance / 100) * 0.25
            let width = 0.1 + Float(g.blending / 100) * 0.35
            pivotLow = max(centre - width, 0.01)
            pivotHigh = min(centre + width, 0.99)
        }

        static func hueRGB(_ degrees: Float) -> (Float, Float, Float) {
            let h = (degrees.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 60
            let x = 1 - abs(h.truncatingRemainder(dividingBy: 2) - 1)
            switch Int(h) {
            case 0: return (1, x, 0)
            case 1: return (x, 1, 0)
            case 2: return (0, 1, x)
            case 3: return (0, x, 1)
            case 4: return (x, 0, 1)
            default: return (1, 0, x)
            }
        }

        private func smoothstep(_ e0: Float, _ e1: Float, _ x: Float) -> Float {
            let t = min(max((x - e0) / (e1 - e0), 0), 1)
            return t * t * (3 - 2 * t)
        }

        private func luma(_ c: (Float, Float, Float)) -> Float { 0.2126 * c.0 + 0.7152 * c.1 + 0.0722 * c.2 }

        func transform(_ r: Float, _ g: Float, _ b: Float) -> (Float, Float, Float) {
            // White balance + exposure in (approximately) linear light.
            func lin(_ v: Float) -> Float { pow(max(v, 0), 2.2) }
            func gam(_ v: Float) -> Float { pow(max(v, 0), 1 / 2.2) }
            var c = (gam(lin(r) * wb.0 * exposureGain), gam(lin(g) * wb.1 * exposureGain), gam(lin(b) * wb.2 * exposureGain))

            // Whites / blacks: move the end points.
            func levels(_ v: Float) -> Float { (v - blackPoint) / (whitePoint - blackPoint) }
            c = (levels(c.0), levels(c.1), levels(c.2))

            // Highlights / shadows: tone-weighted gain on luminance.
            let l0 = min(max(luma(c), 0), 1)
            // Shadows act on the lower tones but leave pure black alone; highlights mirror that at the top.
            let shadowW = smoothstep(0, 0.12, l0) * (1 - smoothstep(0.12, 0.6, l0))
            let highW = smoothstep(0.4, 0.88, l0) * (1 - 0.5 * smoothstep(0.88, 1, l0))
            var target = l0 + shadows * 0.22 * shadowW + highlights * 0.22 * highW
            // Contrast: S-curve around mid grey.
            if contrast != 0 {
                let t = min(max(target, 0), 1)
                let s = t * t * (3 - 2 * t)
                target = contrast > 0 ? t + (s - t) * contrast * 1.4 : t + (t - 0.5) * contrast * 0.6
            }
            // Scale colour to the new luminance (keeps saturation); near black, add instead so noise
            // in dark pixels isn't amplified into colour.
            let delta = target - l0
            let k = l0 > 0.0001 ? max(target, 0) / l0 : 1
            let scaleMix = smoothstep(0.02, 0.1, l0)
            c = (c.0 + (c.0 * (k - 1)) * scaleMix + delta * (1 - scaleMix),
                 c.1 + (c.1 * (k - 1)) * scaleMix + delta * (1 - scaleMix),
                 c.2 + (c.2 * (k - 1)) * scaleMix + delta * (1 - scaleMix))

            // Colour grading wheels, weighted by tone.
            let l1 = min(max(luma(c), 0), 1)
            let ws = 1 - smoothstep(0, pivotHigh, l1)
            let wh = smoothstep(pivotLow, 1, l1)
            let wm = max(0, 1 - ws - wh) + 0.25 * (1 - abs(l1 - 0.5) * 2)
            c.0 += wheels.shadow.0 * ws + wheels.mid.0 * wm + wheels.high.0 * wh + wheels.global.0
            c.1 += wheels.shadow.1 * ws + wheels.mid.1 * wm + wheels.high.1 * wh + wheels.global.1
            c.2 += wheels.shadow.2 * ws + wheels.mid.2 * wm + wheels.high.2 * wh + wheels.global.2
            let lumShift = wheelLum.shadow * ws + wheelLum.mid * wm + wheelLum.high * wh + wheelLum.global
            c = (c.0 + lumShift, c.1 + lumShift, c.2 + lumShift)

            // HSL mixer, vibrance and saturation in HSL space.
            if !hsl.isEmpty || vibrance != 0 || saturation != 0 {
                var (h, s, l) = Prepared.toHSL(c)
                if !hsl.isEmpty, s > 0.0001 {
                    var dh: Float = 0, ds: Float = 0, dl: Float = 0
                    for band in hsl {
                        var d = abs(h - band.center)
                        if d > 180 { d = 360 - d }
                        let w = max(0, 1 - d / 45)
                        guard w > 0 else { continue }
                        dh += band.hue * w
                        ds += band.sat * w
                        dl += band.lum * w
                    }
                    h += dh
                    s *= max(0, 1 + ds)
                    l += dl * min(s * 2, 1)
                }
                if vibrance != 0 { s *= max(0, 1 + vibrance * (1 - s) * 1.2) }
                if saturation != 0 { s *= max(0, 1 + saturation) }
                c = Prepared.fromHSL(h, min(max(s, 0), 1), min(max(l, 0), 1))
            }

            return (min(max(c.0, 0), 1), min(max(c.1, 0), 1), min(max(c.2, 0), 1))
        }

        static func toHSL(_ c: (Float, Float, Float)) -> (Float, Float, Float) {
            let r = min(max(c.0, 0), 1), g = min(max(c.1, 0), 1), b = min(max(c.2, 0), 1)
            let mx = max(r, g, b), mn = min(r, g, b)
            let l = (mx + mn) / 2
            let d = mx - mn
            guard d > 0.00001 else { return (0, 0, l) }
            let s = d / (1 - abs(2 * l - 1))
            var h: Float
            if mx == r { h = ((g - b) / d).truncatingRemainder(dividingBy: 6) }
            else if mx == g { h = (b - r) / d + 2 }
            else { h = (r - g) / d + 4 }
            h *= 60
            if h < 0 { h += 360 }
            return (h, s, l)
        }

        static func fromHSL(_ h: Float, _ s: Float, _ l: Float) -> (Float, Float, Float) {
            let c = (1 - abs(2 * l - 1)) * s
            let rgb = hueRGB(h)
            let m = l - c / 2
            return (rgb.0 * c + m, rgb.1 * c + m, rgb.2 * c + m)
        }
    }
}

/// A saved look: optional built-in base look plus a full colour grade.
nonisolated struct GradePreset: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var name: String
    var look: Look
    var lookIntensity: Double
    var grade: ColorGrade
}

extension Look: Codable {}

/// Persists user presets as JSON in Application Support.
nonisolated enum PresetStore {
    private static var url: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("grade-presets.json")
    }

    static func load() -> [GradePreset] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([GradePreset].self, from: data)) ?? []
    }

    static func save(_ presets: [GradePreset]) {
        guard let data = try? JSONEncoder().encode(presets) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
