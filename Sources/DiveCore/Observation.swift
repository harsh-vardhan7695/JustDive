// JustDive — Copyright (c) 2026 Harsh Vardhan. MIT License (see LICENSE).

import Foundation

public struct Rect: Equatable, Sendable, Codable {
    public var x, y, w, h: Double
    public init(x: Double, y: Double, w: Double, h: Double) { self.x = x; self.y = y; self.w = w; self.h = h }
    public var midX: Double { x + w / 2 }
    public var midY: Double { y + h / 2 }
    public func contains(_ px: Double, _ py: Double) -> Bool { px >= x && px <= x + w && py >= y && py <= y + h }
}

/// One control from the accessibility tree.
public struct UIElement: Equatable, Sendable, Codable {
    public var id: Int
    public var role: String          // short role: button, link, field, check, menu, tab, text, ...
    public var label: String
    public var value: String
    public var frame: Rect           // global screen points (top-left origin)
    public var secure: Bool          // password field
    public var focused: Bool

    public init(id: Int, role: String, label: String, value: String = "", frame: Rect, secure: Bool = false, focused: Bool = false) {
        self.id = id; self.role = role; self.label = label; self.value = value
        self.frame = frame; self.secure = secure; self.focused = focused
    }
}

/// Maps between global screen points and screenshot pixels.
public struct ScreenMap: Equatable, Sendable, Codable {
    public var origin: (x: Double, y: Double) { (originX, originY) }
    public var originX: Double      // display origin, global points
    public var originY: Double
    public var pointWidth: Double   // display size in points
    public var pointHeight: Double
    public var imageWidth: Int      // screenshot size sent to the model
    public var imageHeight: Int

    public init(originX: Double, originY: Double, pointWidth: Double, pointHeight: Double, imageWidth: Int, imageHeight: Int) {
        self.originX = originX; self.originY = originY
        self.pointWidth = pointWidth; self.pointHeight = pointHeight
        self.imageWidth = imageWidth; self.imageHeight = imageHeight
    }

    public var scale: Double { Double(imageWidth) / pointWidth }

    public func toImage(_ gx: Double, _ gy: Double) -> (Double, Double) {
        ((gx - originX) * scale, (gy - originY) * scale)
    }

    /// Screenshot pixel → global screen point, clamped to the display.
    public func toScreen(_ ix: Double, _ iy: Double) -> (Double, Double) {
        let cx = min(max(ix, 0), Double(imageWidth - 1))
        let cy = min(max(iy, 0), Double(imageHeight - 1))
        return (originX + cx / scale, originY + cy / scale)
    }

    public static func == (a: ScreenMap, b: ScreenMap) -> Bool {
        a.originX == b.originX && a.originY == b.originY && a.pointWidth == b.pointWidth &&
        a.pointHeight == b.pointHeight && a.imageWidth == b.imageWidth && a.imageHeight == b.imageHeight
    }

    /// The image size to send for a display: long edge capped at `maxEdge`, never upscaled.
    public static func fit(pointWidth: Double, pointHeight: Double, pixelScale: Double, maxEdge: Int) -> (Int, Int) {
        let pw = pointWidth * pixelScale, ph = pointHeight * pixelScale
        let s = min(1.0, Double(maxEdge) / max(pw, ph))
        return (max(1, Int((pw * s).rounded())), max(1, Int((ph * s).rounded())))
    }
}

public struct Observation: Sendable {
    public var appName: String
    public var bundleID: String
    public var windowTitle: String
    public var url: String?
    public var windowFrame: Rect?    // front window, global points
    public var elements: [UIElement]
    public var map: ScreenMap?
    public var jpeg: Data?           // screenshot, nil when capture is unavailable
    public var capturedAt: Date

    public init(appName: String, bundleID: String, windowTitle: String, url: String? = nil, windowFrame: Rect? = nil,
                elements: [UIElement], map: ScreenMap?, jpeg: Data?, capturedAt: Date = Date()) {
        self.appName = appName; self.bundleID = bundleID; self.windowTitle = windowTitle; self.url = url
        self.windowFrame = windowFrame
        self.elements = elements; self.map = map; self.jpeg = jpeg; self.capturedAt = capturedAt
    }

    public func element(_ id: Int) -> UIElement? { elements.first { $0.id == id } }

    /// Resolve a target to a global screen point.
    public func point(for target: Target) -> (Double, Double)? {
        switch target {
        case .element(let id):
            guard let e = element(id) else { return nil }
            return (e.frame.midX, e.frame.midY)
        case .point(let x, let y):
            guard let map else { return nil }
            return map.toScreen(x, y)
        }
    }

    /// The element under a target (for safety checks on coordinate clicks).
    public func elementAt(_ target: Target) -> UIElement? {
        switch target {
        case .element(let id): return element(id)
        case .point:
            guard let (gx, gy) = point(for: target) else { return nil }
            // Smallest element containing the point.
            return elements.filter { $0.frame.contains(gx, gy) }.min { $0.frame.w * $0.frame.h < $1.frame.w * $1.frame.h }
        }
    }

    /// Compact text table for the planner. Positions are screenshot pixels (element centers).
    public func describe(maxElements: Int = 160) -> String {
        var lines: [String] = []
        var head = "App: \(appName)"
        if !windowTitle.isEmpty { head += " | Window: \(windowTitle.prefix(120))" }
        if let url { head += " | URL: \(url.prefix(200))" }
        lines.append(head)
        if let map, jpeg != nil { lines.append("Screenshot: \(map.imageWidth)x\(map.imageHeight) px") }
        else { lines.append("Screenshot: not attached — use element ids") }
        if elements.isEmpty {
            lines.append("Elements: none readable — use screenshot coordinates.")
        } else {
            lines.append("Elements (id role \"label\" [value] @x,y center px):")
            for e in elements.prefix(maxElements) {
                var l = "\(e.id) \(e.role)"
                let label = Observation.clip(e.label, 70)
                if !label.isEmpty { l += " \"\(label)\"" }
                let value = Observation.clip(e.value, 50)
                if !value.isEmpty && value != label { l += " [\(e.secure ? "•••" : value)]" }
                if e.focused { l += " *focused*" }
                if let map {
                    let (ix, iy) = map.toImage(e.frame.midX, e.frame.midY)
                    l += " @\(Int(ix)),\(Int(iy))"
                }
                lines.append(l)
            }
            if elements.count > maxElements { lines.append("(\(elements.count - maxElements) more not listed)") }
        }
        return lines.joined(separator: "\n")
    }

    static func clip(_ s: String, _ n: Int) -> String {
        let one = s.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\"", with: "'")
            .trimmingCharacters(in: .whitespaces)
        return one.count > n ? String(one.prefix(n)) + "…" : one
    }
}
