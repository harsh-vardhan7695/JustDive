// JustDive — Copyright (c) 2026 Harsh Vardhan. MIT License (see LICENSE).
//
// Builds an Observation: accessibility snapshot + screenshot, captured in parallel.

import AppKit
import ScreenCaptureKit
import ImageIO
import UniformTypeIdentifiers
import DiveCore

final class Observer: @unchecked Sendable {
    let refs = ElementRefs()
    private var cachedContent: SCShareableContent?
    private var cachedAt = Date.distantPast
    private let lock = NSLock()

    /// Capture what the user is looking at.
    func observe(screenshot: Bool, maxEdge: Int) async -> Observation {
        let canShoot = screenshot && CGPreflightScreenCaptureAccess()
        let oneScreen = NSScreen.screens.count <= 1
        // One display: screenshot and accessibility walk run at the same time.
        async let early: (ScreenMap, Data)? = (canShoot && oneScreen) ? capture(near: nil, maxEdge: maxEdge) : nil
        let snap = await Task.detached(priority: .userInitiated) { AXReader.snapshot() }.value
        var map: ScreenMap?
        var jpeg: Data?
        var shot = await early
        if canShoot && !oneScreen { shot = await capture(near: snap?.windowFrame, maxEdge: maxEdge) }
        if let shot { map = shot.0; jpeg = shot.1 }
        if map == nil, let display = displayFor(snap?.windowFrame) {
            // No pixels, but still map coordinates for the overlay.
            let g = AXReader.globalRect(display)
            map = ScreenMap(originX: g.minX, originY: g.minY, pointWidth: g.width, pointHeight: g.height,
                            imageWidth: Int(g.width), imageHeight: Int(g.height))
        }
        refs.set(snap?.refs ?? [:])
        return Observation(appName: snap?.appName ?? "Unknown", bundleID: snap?.bundleID ?? "",
                           windowTitle: snap?.windowTitle ?? "", url: snap?.url, windowFrame: snap?.windowFrame,
                           elements: snap?.elements ?? [], map: map, jpeg: jpeg)
    }

    func displayFor(_ window: Rect?) -> NSScreen? {
        guard let w = window else { return NSScreen.main ?? NSScreen.screens.first }
        let center = CGPoint(x: w.midX, y: w.midY)
        return NSScreen.screens.first { AXReader.globalRect($0).contains(center) } ?? NSScreen.main
    }

    private func shareable() async throws -> SCShareableContent {
        let (fresh, c) = lock.withLock { (cachedContent != nil && Date().timeIntervalSince(cachedAt) < 30, cachedContent) }
        if fresh, let c { return c }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        lock.withLock { cachedContent = content; cachedAt = Date() }
        return content
    }

    /// Screenshot of the display holding the front window, without JustDive's own windows.
    func capture(near window: Rect?, maxEdge: Int) async -> (ScreenMap, Data)? {
        do {
            let content = try await shareable()
            let screen = displayFor(window)
            let screenID = screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
            guard let display = content.displays.first(where: { $0.displayID == screenID }) ?? content.displays.first else { return nil }
            let own = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
            let filter = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])
            let scale = Double(screen?.backingScaleFactor ?? 2)
            let frame = display.frame
            let (w, h) = ScreenMap.fit(pointWidth: frame.width, pointHeight: frame.height, pixelScale: scale, maxEdge: maxEdge)
            let config = SCStreamConfiguration()
            config.width = w
            config.height = h
            config.showsCursor = false
            config.scalesToFit = true
            config.captureResolution = .automatic
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            guard let data = Observer.jpeg(image, quality: 0.72) else { return nil }
            let map = ScreenMap(originX: frame.minX, originY: frame.minY, pointWidth: frame.width, pointHeight: frame.height,
                                imageWidth: image.width, imageHeight: image.height)
            return (map, data)
        } catch {
            Log.write("capture failed: \(error.localizedDescription)")
            lock.withLock { cachedContent = nil }
            return nil
        }
    }

    static func jpeg(_ image: CGImage, quality: Double) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(dest) ? data as Data : nil
    }

    /// Forget cached window lists after the user switches apps or spaces.
    func invalidate() { lock.withLock { cachedContent = nil } }
}

enum Log {
    static let url: URL = {
        let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/JustDive", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("justdive.log")
    }()
    private static let queue = DispatchQueue(label: "justdive.log")
    static var echo = false

    static func write(_ s: String) {
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(s)\n"
        if echo { FileHandle.standardError.write(line.data(using: .utf8)!) }
        queue.async {
            if let h = try? FileHandle(forWritingTo: url) {
                h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close()
            } else {
                try? line.data(using: .utf8)?.write(to: url)
            }
        }
    }
}
