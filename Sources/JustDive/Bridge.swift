// JustDive — Copyright (c) 2026 Harsh Vardhan. MIT License (see LICENSE).
//
// MCP: lets AI tools (Claude Code, Cursor, any MCP client) use JustDive.
//
//   AI tool ──stdio JSON-RPC──▶ `JustDive --mcp` ──unix socket──▶ JustDive menu-bar app
//
// The tool starts `JustDive --mcp`, which only relays. The menu-bar app does the work, because
// macOS gives Accessibility and Screen Recording to it, not to processes other tools start.
// So the HUD shows every request, and risky steps wait for the user's own yes on screen.
//
// The bridge is off until the user turns it on in Settings → Behavior. The socket is only
// reachable by the same macOS user (file mode 0600, peer uid checked).

import Foundation
import Darwin

enum Bridge {
    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("JustDive", isDirectory: true)
    }
    static var socketPath: String { directory.appendingPathComponent("bridge.sock").path }
    static let maxMessage = 16 * 1024 * 1024

    static func address(_ path: String) -> sockaddr_un? {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &addr.sun_path) { buf in
            for (i, b) in bytes.enumerated() { buf[i] = b }
            buf[bytes.count] = 0
        }
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        return addr
    }

    /// Read until newline or EOF.
    static func readLine(_ fd: Int32) -> Data? {
        var data = Data()
        var buf = [UInt8](repeating: 0, count: 65536)
        while data.count < maxMessage {
            let n = read(fd, &buf, buf.count)
            if n <= 0 { break }
            data.append(buf, count: n)
            if buf[n - 1] == 0x0A { break }
        }
        return data.isEmpty ? nil : data
    }

    static func writeAll(_ fd: Int32, _ data: Data) {
        data.withUnsafeBytes { raw in
            var off = 0
            while off < raw.count {
                let n = write(fd, raw.baseAddress! + off, raw.count - off)
                if n <= 0 { return }
                off += n
            }
        }
    }

    /// Client side: send one JSON request to the app and wait for the reply.
    static func call(_ request: [String: Any], timeout: TimeInterval = 180) -> [String: Any]? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0, var addr = address(socketPath) else { return nil }
        defer { close(fd) }
        var tv = timeval(tv_sec: Int(timeout), tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        let ok = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard ok == 0, var body = try? JSONSerialization.data(withJSONObject: request) else { return nil }
        body.append(0x0A)
        writeAll(fd, body)
        guard let reply = readLine(fd) else { return nil }
        return try? JSONSerialization.jsonObject(with: reply) as? [String: Any]
    }
}

/// App side: accepts one request per connection and answers it.
final class BridgeServer: @unchecked Sendable {
    private var fd: Int32 = -1
    private let handler: @Sendable ([String: Any]) async -> [String: Any]

    init(handler: @escaping @Sendable ([String: Any]) async -> [String: Any]) { self.handler = handler }

    var running: Bool { fd >= 0 }

    func start() {
        guard fd < 0 else { return }
        try? FileManager.default.createDirectory(at: Bridge.directory, withIntermediateDirectories: true)
        let path = Bridge.socketPath
        unlink(path)
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        guard s >= 0, var addr = Bridge.address(path) else { return }
        let old = umask(0o077)
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(s, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        umask(old)
        guard bound == 0, chmod(path, 0o600) == 0, listen(s, 4) == 0 else {
            Log.write("bridge: could not listen (\(errno))"); close(s); return
        }
        fd = s
        Log.write("bridge: listening")
        let thread = Thread { [weak self] in self?.acceptLoop(s) }
        thread.name = "JustDive bridge"
        thread.start()
    }

    func stop() {
        guard fd >= 0 else { return }
        let s = fd
        fd = -1
        shutdown(s, SHUT_RDWR)
        close(s)
        unlink(Bridge.socketPath)
        Log.write("bridge: stopped")
    }

    private func acceptLoop(_ s: Int32) {
        while fd == s {
            let c = accept(s, nil, nil)
            if c < 0 { if fd != s { return }; continue }
            var uid: uid_t = 0, gid: gid_t = 0
            guard getpeereid(c, &uid, &gid) == 0, uid == getuid() else { close(c); continue }
            Task.detached { [handler] in
                defer { close(c) }
                guard let line = Bridge.readLine(c),
                      let req = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { return }
                let reply = await handler(req)
                if var data = try? JSONSerialization.data(withJSONObject: reply) {
                    data.append(0x0A)
                    Bridge.writeAll(c, data)
                }
            }
        }
    }
}

// MARK: - MCP over stdio

/// The `JustDive --mcp` process: speaks MCP (JSON-RPC 2.0, one message per line) on stdin/stdout
/// and relays tool calls to the running app.
enum MCPServer {
    static let tools: [[String: Any]] = [
        [
            "name": "justdive_do",
            "description": "Do something on the user's Mac. JustDive looks at the screen, then clicks and types to complete the request, for example \"reply to Prakash saying I'll join at 3\" or \"open the latest invoice in Finder\". It returns the steps it took and any answer. Steps that send, delete, buy or post wait for the user to confirm on screen.",
            "inputSchema": ["type": "object",
                            "properties": ["request": ["type": "string", "description": "What to do, in plain words, as you would say it to a person."]],
                            "required": ["request"]],
        ],
        [
            "name": "justdive_look",
            "description": "See what is on the user's screen right now: the frontmost app, its window, and the readable controls and text. Set screenshot to true to also get an image of the screen.",
            "inputSchema": ["type": "object",
                            "properties": ["screenshot": ["type": "boolean", "description": "Also return a screenshot (larger response)."]]],
        ],
        [
            "name": "justdive_stop",
            "description": "Stop whatever JustDive is doing right now.",
            "inputSchema": ["type": "object", "properties": [String: Any]()],
        ],
    ]

    static func run() {
        setvbuf(stdout, nil, _IOLBF, 0)
        while let line = Swift.readLine(strippingNewline: true) {
            guard !line.isEmpty, let data = line.data(using: .utf8),
                  let msg = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            if let reply = handle(msg) { send(reply) }
        }
    }

    static func send(_ obj: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: obj), let s = String(data: data, encoding: .utf8) else { return }
        print(s)
    }

    /// One JSON-RPC message in, at most one reply out (none for notifications).
    static func handle(_ msg: [String: Any]) -> [String: Any]? {
        guard let method = msg["method"] as? String else { return nil }
        guard let id = msg["id"] else { return nil }   // notifications need no reply
        let params = msg["params"] as? [String: Any] ?? [:]
        func result(_ r: [String: Any]) -> [String: Any] { ["jsonrpc": "2.0", "id": id, "result": r] }
        switch method {
        case "initialize":
            let version = params["protocolVersion"] as? String ?? "2025-06-18"
            let appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
            return result([
                "protocolVersion": version,
                "capabilities": ["tools": ["listChanged": false]],
                "serverInfo": ["name": "justdive", "version": appVersion],
                "instructions": "JustDive operates the user's Mac with the mouse and keyboard. Use justdive_look to see the screen and justdive_do to act. The user watches and approves risky steps on screen.",
            ])
        case "ping":
            return result([:])
        case "tools/list":
            return result(["tools": tools])
        case "tools/call":
            let name = params["name"] as? String ?? ""
            let args = params["arguments"] as? [String: Any] ?? [:]
            return result(call(name, args))
        default:
            return ["jsonrpc": "2.0", "id": id, "error": ["code": -32601, "message": "Method not found: \(method)"]]
        }
    }

    static func call(_ name: String, _ args: [String: Any]) -> [String: Any] {
        func text(_ s: String, error: Bool = false) -> [String: Any] {
            ["content": [["type": "text", "text": s]], "isError": error]
        }
        var request: [String: Any]
        switch name {
        case "justdive_do":
            guard let r = args["request"] as? String, !r.trimmingCharacters(in: .whitespaces).isEmpty else {
                return text("Missing \"request\".", error: true)
            }
            request = ["op": "do", "request": r]
        case "justdive_look":
            request = ["op": "look", "screenshot": args["screenshot"] as? Bool ?? false]
        case "justdive_stop":
            request = ["op": "stop"]
        default:
            return text("Unknown tool \(name).", error: true)
        }
        guard let reply = callApp(request) else {
            return text("JustDive isn't reachable. Open the JustDive app and turn on Settings → Behavior → \"Let AI tools use JustDive (MCP)\".", error: true)
        }
        var content: [[String: Any]] = [["type": "text", "text": reply["text"] as? String ?? ""]]
        if let jpeg = reply["jpeg"] as? String { content.append(["type": "image", "data": jpeg, "mimeType": "image/jpeg"]) }
        return ["content": content, "isError": !(reply["ok"] as? Bool ?? false)]
    }

    /// Reach the app, starting it if it isn't running.
    static func callApp(_ request: [String: Any]) -> [String: Any]? {
        if let r = Bridge.call(request) { return r }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-g", "-b", "app.justdive.mac"]
        try? p.run()
        p.waitUntilExit()
        for _ in 0..<20 {
            Thread.sleep(forTimeInterval: 0.4)
            if FileManager.default.fileExists(atPath: Bridge.socketPath), let r = Bridge.call(request) { return r }
        }
        return nil
    }
}
