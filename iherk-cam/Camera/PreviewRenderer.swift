import CoreImage
import MetalKit
import SwiftUI
import Synchronization

/// Draws the newest camera frame into an MTKView: aspect-fill crop, then the
/// selected look, then the focus-peaking highlight.
final class PreviewRenderer: NSObject, MTKViewDelegate {
    nonisolated struct Settings: Sendable {
        var look: Look = .natural
        var intensity: Double = 1
        var grade = ColorGrade()
        var peaking = false
    }

    let metalDevice: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let context: CIContext
    private nonisolated let latest = Mutex<CIImage?>(nil)
    private nonisolated let settings = Mutex(Settings())

    override init() {
        metalDevice = MTLCreateSystemDefaultDevice()!
        commandQueue = metalDevice.makeCommandQueue()!
        context = CIContext(mtlDevice: metalDevice, options: [.cacheIntermediates: false])
    }

    /// Called from the camera's video queue.
    nonisolated func push(_ image: CIImage) {
        latest.withLock { $0 = image }
    }

    nonisolated func update(_ newSettings: Settings) {
        settings.withLock { $0 = newSettings }
    }

    /// Newest camera frame (ungraded) plus the look/grade settings to apply to it.
    nonisolated func currentFrame() -> (CIImage, Settings)? {
        guard let frame = latest.withLock({ $0 }) else { return nil }
        return (frame, settings.withLock { $0 })
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let frame = latest.withLock({ $0 }),
              let drawable = view.currentDrawable,
              let buffer = commandQueue.makeCommandBuffer() else { return }
        let size = view.drawableSize
        let settings = settings.withLock { $0 }

        let image = Self.process(Self.aspectFill(frame, into: size), settings: settings)
        let destination = CIRenderDestination(
            width: Int(size.width), height: Int(size.height),
            pixelFormat: view.colorPixelFormat, commandBuffer: buffer
        ) { drawable.texture }
        destination.isFlipped = true
        _ = try? context.startTask(toRender: image, to: destination)
        buffer.present(drawable)
        buffer.commit()
    }

    nonisolated static func aspectFill(_ image: CIImage, into size: CGSize) -> CIImage {
        let extent = image.extent
        let scale = max(size.width / extent.width, size.height / extent.height)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let dx = (scaled.extent.width - size.width) / 2 - scaled.extent.minX
        let dy = (scaled.extent.height - size.height) / 2 - scaled.extent.minY
        return scaled
            .transformed(by: CGAffineTransform(translationX: -dx, y: -dy))
            .cropped(to: CGRect(origin: .zero, size: size))
    }

    nonisolated static func process(_ image: CIImage, settings: Settings) -> CIImage {
        let graded = settings.grade.apply(to: settings.look.apply(to: image, intensity: settings.intensity))
        guard settings.peaking else { return graded }
        // Edge magnitude becomes the alpha of a solid red layer.
        // Clamp first so the frame border doesn't register as an edge; dilate so lines read on 3× screens.
        let mask = image.clampedToExtent()
            .applyingFilter("CIEdges", parameters: [kCIInputIntensityKey: 8])
            .applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputAVector": CIVector(x: 3, y: 3, z: 3, w: 0),
                "inputBiasVector": CIVector(x: 1, y: 0.15, z: 0.2, w: -0.45),
            ])
            .applyingFilter("CIColorClamp")
            .applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: 2])
        return mask.composited(over: graded).cropped(to: image.extent)
    }
}

struct CameraPreview: UIViewRepresentable {
    let renderer: PreviewRenderer

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: renderer.metalDevice)
        view.delegate = renderer
        view.framebufferOnly = false
        view.colorPixelFormat = .bgra8Unorm
        view.preferredFramesPerSecond = 30
        view.isOpaque = true
        view.backgroundColor = .black
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {}
}
