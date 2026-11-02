import AppKit
import ImageIO
import Observation

/// One shot: the viewable file (HEIC/JPEG) plus the DNG when it was shot in RAW.
struct Shot: Identifiable, Equatable {
    let id: String          // base file name without extension
    var url: URL            // file to display
    var rawURL: URL?
    var date: Date

    var name: String { url.lastPathComponent }
}

@MainActor @Observable final class PhotoLibrary {
    static let imageExtensions: Set<String> = ["heic", "heif", "jpg", "jpeg", "png", "tif", "tiff", "dng"]

    private(set) var shots: [Shot] = []   // oldest first
    var selection: Shot.ID?
    private(set) var newestID: Shot.ID?
    /// Set by the Preview window so a new shot can reopen it after it was closed.
    @ObservationIgnored var isPreviewOpen = false

    var folder: URL {
        didSet {
            UserDefaults.standard.set(folder.path, forKey: "folder")
            reload()
        }
    }

    @ObservationIgnored private var thumbCache: [URL: NSImage] = [:]

    init() {
        let saved = UserDefaults.standard.string(forKey: "folder")
        folder = saved.map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/iHerk Tether")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        reload()
    }

    var selected: Shot? { shots.first { $0.id == selection } ?? shots.last }

    func reload() {
        let keys: [URLResourceKey] = [.creationDateKey, .contentModificationDateKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
        var byID: [String: Shot] = [:]
        for url in files where Self.imageExtensions.contains(url.pathExtension.lowercased()) {
            let values = try? url.resourceValues(forKeys: Set(keys))
            let date = values?.creationDate ?? values?.contentModificationDate ?? .distantPast
            merge(url, date: date, into: &byID)
        }
        shots = byID.values.sorted { ($0.date, $0.id) < ($1.date, $1.id) }
        selection = shots.last?.id
        newestID = nil
    }

    /// A file just arrived from the phone. Returns true if it created a new shot.
    @discardableResult func add(_ url: URL) -> Bool {
        guard url.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL else { return false }
        var byID = Dictionary(uniqueKeysWithValues: shots.map { ($0.id, $0) })
        let isNew = byID[Self.id(of: url)] == nil
        merge(url, date: .now, into: &byID)
        shots = byID.values.sorted { ($0.date, $0.id) < ($1.date, $1.id) }
        if isNew { newestID = Self.id(of: url) }
        return isNew
    }

    func move(_ offset: Int) {
        guard !shots.isEmpty else { return }
        let current = shots.firstIndex { $0.id == selected?.id } ?? shots.count - 1
        let next = min(max(current + offset, 0), shots.count - 1)
        selection = shots[next].id
    }

    func delete(_ shot: Shot) {
        for url in [shot.url, shot.rawURL].compactMap({ $0 }) {
            try? FileManager.default.trashItem(at: url, resultingItemURL: nil)
        }
        let index = shots.firstIndex(of: shot)
        shots.removeAll { $0.id == shot.id }
        if let index, !shots.isEmpty { selection = shots[min(index, shots.count - 1)].id }
    }

    private static func id(of url: URL) -> String { url.deletingPathExtension().lastPathComponent }

    private func merge(_ url: URL, date: Date, into byID: inout [String: Shot]) {
        let id = Self.id(of: url)
        let isRaw = url.pathExtension.lowercased() == "dng"
        if var shot = byID[id] {
            if isRaw { shot.rawURL = url } else { if shot.url.pathExtension.lowercased() == "dng" { shot.rawURL = shot.url }; shot.url = url }
            shot.date = min(shot.date, date)
            byID[id] = shot
        } else {
            byID[id] = Shot(id: id, url: url, rawURL: isRaw ? url : nil, date: date)
        }
    }

    // MARK: - Images

    func thumbnail(for url: URL) async -> NSImage? {
        if let cached = thumbCache[url] { return cached }
        let image = await Task.detached(priority: .utility) { Self.decode(url, maxPixel: 320) }.value
        thumbCache[url] = image
        return image
    }

    func fullImage(for url: URL) async -> NSImage? {
        await Task.detached(priority: .userInitiated) { Self.decode(url, maxPixel: nil) }.value
    }

    nonisolated private static func decode(_ url: URL, maxPixel: Int?) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        var options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        if let maxPixel {
            options[kCGImageSourceThumbnailMaxPixelSize] = maxPixel
        } else {
            let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            let w = props?[kCGImagePropertyPixelWidth] as? Int ?? 8000
            let h = props?[kCGImagePropertyPixelHeight] as? Int ?? 8000
            options[kCGImageSourceThumbnailMaxPixelSize] = max(w, h)
        }
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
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
