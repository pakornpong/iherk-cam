import SwiftUI
import UIKit

/// iPad as a receive-only tether screen: photos shot on the iPhone appear here over Wi‑Fi.
struct ReceiverView: View {
    let onExit: () -> Void
    @State private var receiver = TetherReceiver()
    @State private var image: UIImage?
    @State private var info = ""
    @State private var flash = false
    @State private var confirmDelete = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        VStack(spacing: 0) {
            topBar
            GeometryReader { geo in
                viewer
                    .task(id: TaskKey(url: receiver.selected?.url, width: geo.size.width)) {
                        await load(maxPixel: Int(max(geo.size.width, geo.size.height) * displayScale * 2))
                    }
            }
            statusBar
            filmstrip
        }
        .background(Color(white: 0.06))
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .onAppear {
            receiver.start()
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .onDisappear {
            receiver.stop()
            UIApplication.shared.isIdleTimerDisabled = false
        }
        .onChange(of: scenePhase) { _, phase in
            UIApplication.shared.isIdleTimerDisabled = phase == .active
            // Sockets don't survive suspension; listen again when back in front.
            if phase == .active { receiver.restart() } else if phase == .background { receiver.stop() }
        }
        .onChange(of: receiver.newShotCount) {
            flash = true
            withAnimation(.easeOut(duration: 0.6)) { flash = false }
        }
        .confirmationDialog("ลบรูปนี้?", isPresented: $confirmDelete) {
            Button("ลบ", role: .destructive) { if let shot = receiver.selected { receiver.delete(shot) } }
        } message: {
            Text("ลบเฉพาะไฟล์ในแอปบน iPad ส่วนที่บันทึกลง Photos แล้วยังอยู่")
        }
    }

    private struct TaskKey: Equatable {
        var url: URL?
        var width: CGFloat
    }

    // MARK: - Top bar

    private var topBar: some View {
        HStack(spacing: 18) {
            Button(action: onExit) {
                Label("กล้อง", systemImage: "camera")
            }
            Spacer()
            Text(receiver.selected?.name ?? "iHerk Tether")
                .font(.headline.monospaced())
                .lineLimit(1)
            Spacer()
            toggle("pin", active: receiver.follow, help: "แสดงรูปใหม่ทันที") { receiver.follow.toggle() }
            toggle("photo.badge.plus", active: receiver.saveToPhotos, help: "บันทึกลง Photos") { receiver.saveToPhotos.toggle() }
            Button { confirmDelete = true } label: { Image(systemName: "trash") }
                .disabled(receiver.selected == nil)
        }
        .font(.title3)
        .padding(.horizontal, 20)
        .frame(height: 52)
        .background(Color(white: 0.1))
    }

    private func toggle(_ symbol: String, active: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .foregroundStyle(active ? .yellow : .white.opacity(0.6))
        }
        .accessibilityLabel(help)
        .accessibilityValue(active ? "on" : "off")
    }

    // MARK: - Viewer

    private var viewer: some View {
        ZStack {
            if let image {
                ZoomableImage(image: image)
                    .id(receiver.selected?.id)
            } else if receiver.shots.isEmpty {
                emptyState
            }
            Color.white.opacity(flash ? 0.25 : 0).allowsHitTesting(false)
        }
        .overlay(alignment: .bottomLeading) {
            if let shot = receiver.selected, image != nil {
                HStack(spacing: 8) {
                    if shot.rawURL != nil {
                        Text("RAW").font(.caption2.weight(.heavy))
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(.yellow, in: .rect(cornerRadius: 3))
                            .foregroundStyle(.black)
                    }
                    Text(info).font(.caption.monospacedDigit())
                }
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(.black.opacity(0.55), in: .capsule)
                .padding(14)
                .allowsHitTesting(false)
            }
        }
        .overlay {
            if receiver.shots.count > 1 {
                HStack {
                    pageButton("chevron.left") { receiver.move(-1) }
                    Spacer()
                    pageButton("chevron.right") { receiver.move(1) }
                }
                .padding(.horizontal, 12)
            }
        }
    }

    private func pageButton(_ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.title2.weight(.semibold))
                .frame(width: 44, height: 64)
                .background(.black.opacity(0.35), in: .rect(cornerRadius: 10))
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "camera.on.rectangle")
                .font(.system(size: 56, weight: .thin))
                .foregroundStyle(.secondary)
            Text("รอรูปจาก iHerk Cam").font(.title2.weight(.medium))
            Text("บน iPhone กดไอคอน 💻 ในแอป เปิด \"ส่งรูปเข้า Mac / iPad\"\nเลือก Wi‑Fi แล้วเลือก \"\(receiver.serviceName)\"\nกดถ่ายเมื่อไร รูปจะขึ้นที่นี่ทันที")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Status

    private var statusBar: some View {
        HStack(spacing: 10) {
            Circle().fill(statusColor).frame(width: 8, height: 8)
            Text(statusText).font(.callout)
            if let incoming = receiver.incoming {
                ProgressView(value: incoming.fraction).frame(width: 160).tint(.yellow)
                Text("กำลังรับ \(incoming.name)").font(.caption.monospaced()).foregroundStyle(.secondary)
            }
            Spacer()
            Text("\(receiver.shots.count) รูป").font(.callout).foregroundStyle(.secondary)
            if case .failed = receiver.state {
                Button("ลองใหม่") { receiver.restart() }
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 34)
        .background(Color(white: 0.1))
    }

    private var statusText: String {
        switch receiver.state {
        case .starting: "กำลังเปิดตัวรับ…"
        case .denied: "ยังไม่ได้อนุญาต Local Network — เปิดใน Settings › iHerk Cam"
        case .failed(let reason): "เปิดตัวรับไม่ได้: \(reason)"
        case .listening:
            receiver.peers.isEmpty
                ? "รอ iPhone ผ่าน Wi‑Fi (\"\(receiver.serviceName)\")"
                : "iPhone เชื่อมต่อแล้ว (\(receiver.peers.joined(separator: ", ")))"
        }
    }

    private var statusColor: Color {
        switch receiver.state {
        case .denied, .failed: .red
        case .starting: .yellow
        case .listening: receiver.peers.isEmpty ? .yellow : .green
        }
    }

    // MARK: - Filmstrip

    private var filmstrip: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 6) {
                    ForEach(receiver.shots) { shot in
                        ReceivedThumb(receiver: receiver, shot: shot, selected: shot.id == receiver.selected?.id)
                            .id(shot.id)
                            .onTapGesture { receiver.selection = shot.id }
                    }
                }
                .padding(.horizontal, 10)
            }
            .scrollIndicators(.never)
            .frame(height: 96)
            .background(Color(white: 0.04))
            .onChange(of: receiver.selected?.id) { _, id in
                guard let id else { return }
                withAnimation { proxy.scrollTo(id, anchor: .center) }
            }
            .onAppear { if let id = receiver.selected?.id { proxy.scrollTo(id, anchor: .trailing) } }
        }
    }

    private func load(maxPixel: Int) async {
        guard let shot = receiver.selected else { image = nil; info = ""; return }
        // Thumbnail first so a new shot appears instantly, then the sharp version.
        if let thumb = await receiver.thumbnail(for: shot.url), receiver.selected?.url == shot.url {
            image = thumb
        }
        let sharp = await receiver.displayImage(for: shot.url, maxPixel: maxPixel)
        let text = await Task.detached { TetherReceiver.info(for: shot.url) }.value
        guard !Task.isCancelled, receiver.selected?.url == shot.url else { return }
        image = sharp ?? image
        info = text
    }
}

private struct ReceivedThumb: View {
    let receiver: TetherReceiver
    let shot: ReceivedShot
    let selected: Bool
    @State private var image: UIImage?

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let image {
                    Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Color(white: 0.15)
                }
            }
            .frame(width: 104, height: 78)
            .clipShape(.rect(cornerRadius: 4))
            if shot.rawURL != nil {
                Text("RAW").font(.system(size: 8, weight: .heavy))
                    .padding(.horizontal, 3).padding(.vertical, 1)
                    .background(.yellow, in: .rect(cornerRadius: 2))
                    .foregroundStyle(.black)
                    .padding(4)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 5).stroke(selected ? Color.yellow : .clear, lineWidth: 2.5).padding(-2))
        .opacity(selected ? 1 : 0.75)
        .padding(.vertical, 9)
        .task(id: shot.url) { image = await receiver.thumbnail(for: shot.url) }
    }
}

/// Pinch / double-tap zoom for checking focus, backed by UIScrollView.
private struct ZoomableImage: UIViewRepresentable {
    let image: UIImage

    func makeUIView(context: Context) -> ZoomView { ZoomView() }

    func updateUIView(_ view: ZoomView, context: Context) { view.setImage(image) }

    final class ZoomView: UIScrollView, UIScrollViewDelegate {
        private let imageView = UIImageView()

        override init(frame: CGRect) {
            super.init(frame: frame)
            delegate = self
            maximumZoomScale = 6
            showsVerticalScrollIndicator = false
            showsHorizontalScrollIndicator = false
            contentInsetAdjustmentBehavior = .never
            imageView.contentMode = .scaleAspectFit
            addSubview(imageView)
            let doubleTap = UITapGestureRecognizer(target: self, action: #selector(toggleZoom(_:)))
            doubleTap.numberOfTapsRequired = 2
            addGestureRecognizer(doubleTap)
        }

        required init?(coder: NSCoder) { fatalError() }

        func setImage(_ image: UIImage) {
            // Swapping thumbnail → sharp version keeps the current zoom.
            imageView.image = image
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            if zoomScale == minimumZoomScale {
                imageView.frame = bounds.insetBy(dx: 16, dy: 16)
                contentSize = bounds.size
            }
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

        @objc private func toggleZoom(_ gesture: UITapGestureRecognizer) {
            if zoomScale > minimumZoomScale {
                setZoomScale(minimumZoomScale, animated: true)
            } else {
                let point = gesture.location(in: imageView)
                let size = CGSize(width: bounds.width / 3, height: bounds.height / 3)
                zoom(to: CGRect(origin: CGPoint(x: point.x - size.width / 2, y: point.y - size.height / 2), size: size), animated: true)
            }
        }
    }
}
