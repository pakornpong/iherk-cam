import AppKit
import SwiftUI

@main
struct TetherApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var library: PhotoLibrary
    @State private var server: TetherServer
    @State private var live: LiveClient

    init() {
        let library = PhotoLibrary()
        let server = TetherServer()
        let live = LiveClient()
        server.folder = { [library] in library.folder }
        server.onFile = { [library] url in
            let isNew = library.add(url)
            if isNew, UserDefaults.standard.object(forKey: "follow") as? Bool ?? true {
                library.selection = library.newestID
            }
            if isNew, UserDefaults.standard.bool(forKey: "bringToFront") {
                NSApp.activate()
            }
        }
        server.start()
        live.usb = { [weak server] in server?.usb }
        _library = State(initialValue: library)
        _server = State(initialValue: server)
        _live = State(initialValue: live)
    }

    var body: some Scene {
        Window("Preview", id: "main") {
            ContentView(library: library, server: server)
                .frame(minWidth: 720, minHeight: 520)
        }
        .defaultSize(width: 1200, height: 860)
        .defaultLaunchBehavior(.presented)
        .windowToolbarStyle(.unified(showsTitle: true))
        .commands {
            CommandGroup(replacing: .newItem) {}
            WindowCommands()
        }

        Window("Live", id: "live") {
            LiveWindow(live: live)
                .frame(minWidth: 480, minHeight: 420)
                .modifier(ReopenPreviewOnNewShot(library: library))
        }
        .defaultSize(width: 900, height: 900)
        .defaultLaunchBehavior(.presented)

        MenuBarExtra("iHerk Tether", systemImage: "camera.aperture") {
            StatusMenu(library: library, server: server)
        }
    }
}

/// Menu bar icon: reopen the windows from anywhere, even when the app isn't in front.
struct StatusMenu: View {
    let library: PhotoLibrary
    let server: TetherServer
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(status)
        Text("\(library.shots.count) รูป")
        Divider()
        Button("เปิด Preview") { show("main") }.keyboardShortcut("1")
        Button("เปิด Live") { show("live") }.keyboardShortcut("2")
        Button("เปิดโฟลเดอร์รูป") { NSWorkspace.shared.open(library.folder) }
        Divider()
        Button("ออกจาก iHerk Tether") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }

    private var status: String {
        switch server.state {
        case .starting: "กำลังเปิดตัวรับ…"
        case .failed(let reason): "เปิดตัวรับไม่ได้: \(reason)"
        case .listening: server.peers.isEmpty ? "รอ iPhone" : "เชื่อมต่อ: \(server.peers.joined(separator: ", "))"
        }
    }

    private func show(_ id: String) {
        openWindow(id: id)
        NSApp.activate()
    }
}

struct WindowCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(before: .windowList) {
            Button("Preview") { openWindow(id: "main") }.keyboardShortcut("1")
            Button("Live") { openWindow(id: "live") }.keyboardShortcut("2")
            Divider()
        }
    }
}

/// When a photo arrives while the Preview window is closed, open it again so the shot shows up.
struct ReopenPreviewOnNewShot: ViewModifier {
    let library: PhotoLibrary
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.onChange(of: library.newestID) { _, id in
            if id != nil, !library.isPreviewOpen { openWindow(id: "main") }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

struct ContentView: View {
    @Bindable var library: PhotoLibrary
    let server: TetherServer
    @AppStorage("follow") private var follow = true
    @AppStorage("bringToFront") private var bringToFront = false
    @State private var image: NSImage?
    @State private var info = ""
    @State private var zoomed = false
    @State private var flash = false
    @FocusState private var focused: Bool
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(spacing: 0) {
            viewer
            statusBar
            Filmstrip(library: library)
        }
        .background(Color(white: 0.08))
        .preferredColorScheme(.dark)
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onAppear {
            focused = true
            library.isPreviewOpen = true
        }
        .onDisappear { library.isPreviewOpen = false }
        .onKeyPress(.leftArrow) { library.move(-1); return .handled }
        .onKeyPress(.rightArrow) { library.move(1); return .handled }
        .onKeyPress(.space) { zoomed.toggle(); return .handled }
        .onKeyPress(keys: [.delete, .deleteForward]) { _ in
            if let shot = library.selected { library.delete(shot) }
            return .handled
        }
        .task(id: library.selected?.url) { await load() }
        .onChange(of: library.newestID) { _, id in
            guard id != nil, id == library.selection else { return }
            flash = true
            withAnimation(.easeOut(duration: 0.6)) { flash = false }
        }
        .toolbar { toolbar }
        .navigationTitle(library.selected?.name ?? "iHerk Tether")
        .navigationSubtitle("\(library.shots.count) รูป · \(library.folder.lastPathComponent)")
    }

    // MARK: Viewer

    private var viewer: some View {
        GeometryReader { geo in
            ZStack {
                if let image {
                    if zoomed {
                        ScrollView([.horizontal, .vertical]) {
                            Image(nsImage: image)
                                .resizable()
                                .interpolation(.high)
                                .frame(width: image.size.width / (NSScreen.main?.backingScaleFactor ?? 2),
                                       height: image.size.height / (NSScreen.main?.backingScaleFactor ?? 2))
                        }
                        .defaultScrollAnchor(.center)
                    } else {
                        Image(nsImage: image)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .padding(16)
                            .shadow(color: .black.opacity(0.5), radius: 12)
                    }
                } else if library.shots.isEmpty {
                    emptyState
                }
                Color.white.opacity(flash ? 0.25 : 0).allowsHitTesting(false)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { zoomed.toggle() }
            .overlay(alignment: .bottomLeading) {
                if let shot = library.selected, image != nil {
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
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "camera.on.rectangle")
                .font(.system(size: 56, weight: .thin))
                .foregroundStyle(.secondary)
            Text("รอรูปจาก iHerk Cam").font(.title2.weight(.medium))
            Text("บน iPhone กดไอคอน 💻 ในแอป แล้วเปิด \"ส่งรูปเข้า Mac\"\nกดถ่ายเมื่อไร รูปจะขึ้นที่นี่ทันที")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
    }

    private var statusBar: some View {
        HStack(spacing: 10) {
            Circle().fill(statusColor).frame(width: 8, height: 8)
            Text(statusText).font(.callout)
            if let incoming = server.incoming {
                ProgressView(value: incoming.fraction)
                    .frame(width: 160)
                Text("กำลังรับ \(incoming.name)").font(.caption.monospaced()).foregroundStyle(.secondary)
            }
            Spacer()
            if case .failed = server.state {
                Button("ลองใหม่") { server.restart() }
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 30)
        .background(Color(white: 0.12))
    }

    private var statusText: String {
        switch server.state {
        case .starting: return "กำลังเปิดตัวรับ…"
        case .failed(let reason): return "เปิดตัวรับไม่ได้: \(reason)"
        case .listening:
            if server.peers.isEmpty { return "รอ iPhone — เสียบสาย USB หรือใช้ Wi‑Fi (\"\(server.serviceName)\")" }
            if server.peers.isEmpty { return "" }
            return "iPhone เชื่อมต่อแล้ว ผ่าน " + server.peers.map { $0 == "USB" ? "สาย USB" : "Wi‑Fi (\($0))" }.joined(separator: ", ")
        }
    }

    private var statusColor: Color {
        switch server.state {
        case .failed: .red
        case .starting: .yellow
        case .listening: server.peers.isEmpty ? .yellow : .green
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItemGroup {
            Button { openWindow(id: "live") } label: { Label("Live", systemImage: "video") }
                .help("เปิดหน้าต่าง Live (⌘2)")
            Toggle(isOn: $follow) { Label("แสดงรูปใหม่ทันที", systemImage: "pin") }
                .help("เลือกรูปใหม่ทันทีที่ถ่าย")
            Toggle(isOn: $bringToFront) { Label("ดึงหน้าต่างขึ้นมาหน้าสุด", systemImage: "macwindow.on.rectangle") }
                .help("ดึงหน้าต่างขึ้นมาหน้าสุดเมื่อมีรูปใหม่")
            Button { zoomed.toggle() } label: {
                Label("ขนาดจริง", systemImage: zoomed ? "arrow.down.right.and.arrow.up.left" : "1.magnifyingglass")
            }
            .help("สลับพอดีจอ / 100% (Space หรือดับเบิลคลิก)")
            .disabled(image == nil)
            Button {
                if let shot = library.selected { NSWorkspace.shared.open(shot.url) }
            } label: { Label("เปิดในแอปอื่น", systemImage: "arrow.up.forward.app") }
                .disabled(library.selected == nil)
            Menu {
                Button("แสดงใน Finder") {
                    if let shot = library.selected {
                        NSWorkspace.shared.activateFileViewerSelecting([shot.url])
                    } else {
                        NSWorkspace.shared.open(library.folder)
                    }
                }
                Button("เปลี่ยนโฟลเดอร์…") { chooseFolder() }
                Divider()
                Button("ย้ายรูปนี้ไปถังขยะ") { if let shot = library.selected { library.delete(shot) } }
                    .disabled(library.selected == nil)
            } label: {
                Label("โฟลเดอร์", systemImage: "folder")
            }
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = library.folder
        panel.prompt = "ใช้โฟลเดอร์นี้"
        if panel.runModal() == .OK, let url = panel.url { library.folder = url }
    }

    private func load() async {
        guard let shot = library.selected else { image = nil; info = ""; return }
        // Show the thumbnail first so a new shot appears instantly, then swap in full resolution.
        if let thumb = await library.thumbnail(for: shot.url), library.selected?.url == shot.url, image == nil || !zoomed {
            image = thumb
        }
        let full = await library.fullImage(for: shot.url)
        let text = await Task.detached { PhotoLibrary.info(for: shot.url) }.value
        guard !Task.isCancelled, library.selected?.url == shot.url else { return }
        image = full ?? image
        info = text
    }
}

struct Filmstrip: View {
    let library: PhotoLibrary

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 6) {
                    ForEach(library.shots) { shot in
                        Thumb(library: library, shot: shot, selected: shot.id == library.selected?.id)
                            .id(shot.id)
                            .onTapGesture { library.selection = shot.id }
                            .contextMenu {
                                Button("แสดงใน Finder") { NSWorkspace.shared.activateFileViewerSelecting([shot.url]) }
                                Button("ย้ายไปถังขยะ") { library.delete(shot) }
                            }
                    }
                }
                .padding(.horizontal, 10)
            }
            .scrollIndicators(.never)
            .frame(height: 96)
            .background(Color(white: 0.05))
            .onChange(of: library.selected?.id) { _, id in
                guard let id else { return }
                withAnimation { proxy.scrollTo(id, anchor: .center) }
            }
            .onAppear { if let id = library.selected?.id { proxy.scrollTo(id, anchor: .trailing) } }
        }
    }
}

struct Thumb: View {
    let library: PhotoLibrary
    let shot: Shot
    let selected: Bool
    @State private var image: NSImage?

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Group {
                if let image {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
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
        .task(id: shot.url) { image = await library.thumbnail(for: shot.url) }
    }
}
