#!/usr/bin/env swift
// iHerk Tether — Mac receiver for iHerk Cam.
//
//   swift Tools/iherk-tether.swift [--dir PATH] [--open] [--port N]
//
// Advertises "_iherktether._tcp" over Bonjour (Wi‑Fi + peer-to-peer). Every photo shot in
// iHerk Cam with Tether on lands in ~/Pictures/iHerk Tether (or --dir). --open shows each
// new photo in Preview. Port 7150 is registered in MSV-Brain port-registry.md.
//
// Wire format per file: "IHTK" · UInt32 BE header length · JSON {name, size} · payload.
// Reply: one byte 0x01 after the file is written.

import Foundation
import Network

var outDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Pictures/iHerk Tether")
var openEach = false
var port: UInt16 = 7150

var args = CommandLine.arguments.dropFirst().makeIterator()
while let arg = args.next() {
    switch arg {
    case "--dir": if let p = args.next() { outDir = URL(fileURLWithPath: (p as NSString).expandingTildeInPath) }
    case "--open": openEach = true
    case "--port": if let p = args.next().flatMap(UInt16.init) { port = p }
    case "-h", "--help":
        print("usage: swift iherk-tether.swift [--dir PATH] [--open] [--port N]")
        exit(0)
    default:
        print("unknown option \(arg)")
        exit(2)
    }
}

try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

func log(_ text: String) {
    let f = DateFormatter()
    f.dateFormat = "HH:mm:ss"
    print("[\(f.string(from: Date()))] \(text)")
    fflush(stdout)
}

func uniqueURL(for rawName: String) -> URL {
    var name = (rawName as NSString).lastPathComponent
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: ":", with: "_")
    if name.isEmpty || name.hasPrefix(".") { name = "photo_\(Int(Date().timeIntervalSince1970))\(name)" }
    var url = outDir.appendingPathComponent(name)
    let base = url.deletingPathExtension().lastPathComponent, ext = url.pathExtension
    var n = 1
    while FileManager.default.fileExists(atPath: url.path) {
        url = outDir.appendingPathComponent("\(base)-\(n)").appendingPathExtension(ext)
        n += 1
    }
    return url
}

final class Session {
    let connection: NWConnection
    let peer: String
    var received = 0

    init(_ connection: NWConnection) {
        self.connection = connection
        self.peer = "\(connection.endpoint)"
    }

    func start() {
        connection.stateUpdateHandler = { [self] state in
            switch state {
            case .ready: log("📱 connected: \(peer)")
            case .failed(let e): log("⚠️  \(peer) failed: \(e)"); finish()
            case .cancelled: log("👋 disconnected: \(peer) (\(received) files)"); sessions.removeAll { $0 === self }
            default: break
            }
        }
        connection.start(queue: .main)
        readFrame()
    }

    func finish() { connection.cancel() }

    func read(_ count: Int, _ done: @escaping (Data) -> Void) {
        connection.receive(minimumIncompleteLength: count, maximumLength: count) { [self] data, _, isComplete, error in
            if let data, data.count == count { done(data); return }
            if error != nil || isComplete { finish() }
        }
    }

    func readFrame() {
        read(8) { [self] head in
            guard head.prefix(4) == Data("IHTK".utf8) else { log("⚠️  bad frame from \(peer)"); return finish() }
            let length = head.suffix(4).reduce(0) { $0 << 8 | Int($1) }
            guard length > 0, length < 65_536 else { return finish() }
            read(length) { [self] headerData in
                guard let header = try? JSONSerialization.jsonObject(with: headerData) as? [String: Any],
                      let name = header["name"] as? String,
                      let size = header["size"] as? Int, size > 0, size < 1_000_000_000 else { return finish() }
                read(size) { [self] payload in save(payload, name: name) }
            }
        }
    }

    func save(_ payload: Data, name: String) {
        let url = uniqueURL(for: name)
        do {
            try payload.write(to: url, options: .atomic)
            received += 1
            log("✅ \(url.lastPathComponent)  \(ByteCountFormatter.string(fromByteCount: Int64(payload.count), countStyle: .file))")
            if openEach, url.pathExtension.lowercased() != "dng" {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
                p.arguments = ["-g", "-a", "Preview", url.path]
                try? p.run()
            }
            connection.send(content: Data([1]), completion: .contentProcessed { _ in })
            readFrame()
        } catch {
            log("❌ write \(url.path): \(error.localizedDescription)")
            finish()
        }
    }
}

var sessions: [Session] = []

let params = NWParameters.tcp
params.includePeerToPeer = true
let listener = try NWListener(using: params, on: NWEndpoint.Port(rawValue: port)!)
let serviceName = Host.current().localizedName ?? "Mac"
listener.service = NWListener.Service(name: serviceName, type: "_iherktether._tcp")
listener.newConnectionHandler = { connection in
    let session = Session(connection)
    sessions.append(session)
    session.start()
}
listener.stateUpdateHandler = { state in
    switch state {
    case .ready:
        log("📡 iHerk Tether พร้อมรับรูปในชื่อ \"\(serviceName)\" (port \(port))")
        log("📁 บันทึกที่ \(outDir.path)")
    case .failed(let error):
        log("❌ listener: \(error)")
        exit(1)
    default: break
    }
}
listener.start(queue: .main)
signal(SIGINT) { _ in print("\nbye"); exit(0) }
dispatchMain()
