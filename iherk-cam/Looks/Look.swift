import CoreImage
import CoreImage.CIFilterBuiltins
import Synchronization

/// Real-time color looks. Each look is a 3D LUT baked once from a color
/// function, plus optional vignette and grain, so preview and capture match.
nonisolated enum Look: String, CaseIterable, Identifiable, Sendable {
    case natural, film, cinematic, portrait, landscape, chrome, mono, noir

    var id: String { rawValue }

    var title: String {
        switch self {
        case .natural: "Natural"
        case .film: "Film"
        case .cinematic: "Cinematic"
        case .portrait: "Portrait"
        case .landscape: "Landscape"
        case .chrome: "Chrome"
        case .mono: "B&W"
        case .noir: "Noir"
        }
    }

    func apply(to image: CIImage, intensity: Double) -> CIImage {
        guard self != .natural, intensity > 0 else { return image }
        let extent = image.extent

        let cube = CIFilter.colorCubeWithColorSpace()
        cube.cubeDimension = Float(Self.cubeSize)
        cube.cubeData = Self.cubeData(for: self)
        cube.colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
        cube.inputImage = image
        var graded = cube.outputImage ?? image

        if let vignette = vignetteIntensity {
            let filter = CIFilter.vignette()
            filter.inputImage = graded
            filter.intensity = vignette
            filter.radius = Float(max(extent.width, extent.height)) / 1000 * 1.2
            graded = filter.outputImage ?? graded
        }
        if let grain = grainAmount {
            graded = Self.addGrain(to: graded, amount: grain, extent: extent)
        }
        graded = graded.cropped(to: extent)

        guard intensity < 1 else { return graded }
        let mix = CIFilter.dissolveTransition()
        mix.inputImage = image
        mix.targetImage = graded
        mix.time = Float(intensity)
        return mix.outputImage?.cropped(to: extent) ?? graded
    }

    private var vignetteIntensity: Float? {
        switch self {
        case .film: 0.6
        case .cinematic: 0.5
        case .noir: 0.9
        default: nil
        }
    }

    private var grainAmount: Float? {
        switch self {
        case .film: 0.06
        case .noir: 0.08
        default: nil
        }
    }

    // MARK: - Color functions (gamma-encoded sRGB in, out)

    private func transform(_ r: Float, _ g: Float, _ b: Float) -> (Float, Float, Float) {
        func luma(_ r: Float, _ g: Float, _ b: Float) -> Float { 0.2126 * r + 0.7152 * g + 0.0722 * b }
        func saturate(_ c: (Float, Float, Float), _ amount: Float) -> (Float, Float, Float) {
            let l = luma(c.0, c.1, c.2)
            return (l + (c.0 - l) * amount, l + (c.1 - l) * amount, l + (c.2 - l) * amount)
        }
        // Smooth S-curve around mid grey; strength 0 = identity.
        func contrast(_ v: Float, _ k: Float) -> Float {
            let s = v * v * (3 - 2 * v)
            return v + (s - v) * k
        }
        func lift(_ v: Float, black: Float, white: Float) -> Float { black + v * (white - black) }

        var c = (r, g, b)
        switch self {
        case .natural:
            break
        case .film:
            c = (contrast(c.0, 0.35), contrast(c.1, 0.35), contrast(c.2, 0.35))
            c = (lift(c.0, black: 0.07, white: 0.97), lift(c.1, black: 0.06, white: 0.95), lift(c.2, black: 0.08, white: 0.90))
            c = (c.0 * 1.04, c.1 * 1.0, c.2 * 0.94)
            c = saturate(c, 0.85)
        case .cinematic:
            c = (contrast(c.0, 0.5), contrast(c.1, 0.5), contrast(c.2, 0.5))
            let l = luma(c.0, c.1, c.2)
            c = (c.0 + 0.08 * l - 0.06 * (1 - l), c.1 + 0.01 * l + 0.02 * (1 - l), c.2 - 0.07 * l + 0.08 * (1 - l))
            c = saturate(c, 0.9)
        case .portrait:
            c = (contrast(c.0, -0.15), contrast(c.1, -0.15), contrast(c.2, -0.15))
            c = (lift(c.0, black: 0.03, white: 1), lift(c.1, black: 0.025, white: 0.99), lift(c.2, black: 0.03, white: 0.97))
            c = (c.0 * 1.03, c.1 * 1.01, c.2 * 0.98)
            c = saturate(c, 0.95)
        case .landscape:
            c = (contrast(c.0, 0.3), contrast(c.1, 0.3), contrast(c.2, 0.3))
            c = saturate(c, 1.3)
            c = (c.0, c.1 * 1.02, c.2 * 1.04)
        case .chrome:
            c = (contrast(c.0, 0.6), contrast(c.1, 0.6), contrast(c.2, 0.6))
            let l = luma(c.0, c.1, c.2)
            c = (c.0 - 0.03 * (1 - l), c.1 + 0.01 * (1 - l), c.2 + 0.03 * (1 - l))
            c = saturate(c, 0.72)
        case .mono:
            let l = contrast(luma(c.0, c.1, c.2), 0.3)
            c = (l, l, l)
        case .noir:
            var l = luma(c.0 * 1.1, c.1, c.2 * 0.8)
            l = contrast(contrast(l, 1), 0.6)
            l = lift(l, black: -0.03, white: 1.02)
            c = (l, l, l)
        }
        return (min(max(c.0, 0), 1), min(max(c.1, 0), 1), min(max(c.2, 0), 1))
    }

    // MARK: - LUT cache

    private static let cubeSize = 32
    private static let cache = Mutex<[Look: Data]>([:])

    private static func cubeData(for look: Look) -> Data {
        if let data = cache.withLock({ $0[look] }) { return data }
        let n = cubeSize
        var values = [Float]()
        values.reserveCapacity(n * n * n * 4)
        let scale = 1 / Float(n - 1)
        for bi in 0..<n {
            for gi in 0..<n {
                for ri in 0..<n {
                    let out = look.transform(Float(ri) * scale, Float(gi) * scale, Float(bi) * scale)
                    values.append(out.0)
                    values.append(out.1)
                    values.append(out.2)
                    values.append(1)
                }
            }
        }
        let data = values.withUnsafeBufferPointer { Data(buffer: $0) }
        cache.withLock { $0[look] = data }
        return data
    }

    private static func addGrain(to image: CIImage, amount: Float, extent: CGRect) -> CIImage {
        guard let noise = CIFilter.randomGenerator().outputImage else { return image }
        let mono = noise
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0, y: 1, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 1, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 1, z: 0, w: 0),
                "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(amount)),
            ])
            .transformed(by: CGAffineTransform(scaleX: 1.5, y: 1.5))
            .cropped(to: extent)
        let blend = CIFilter.softLightBlendMode()
        blend.inputImage = mono
        blend.backgroundImage = image
        return blend.outputImage ?? image
    }
}
