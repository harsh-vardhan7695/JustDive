// JustDive — Copyright (c) 2026 Harsh Vardhan. MIT License (see LICENSE).
//
// The "splash": a ring that drops onto each target just before JustDive acts,
// so you always see where it is about to click. Click-through, never captured.

import AppKit
import AVFoundation

@MainActor
final class Overlay {
    private var windows: [NSWindow] = []
    private var layers: [CALayer] = []

    init() { rebuild() }

    func rebuild() {
        windows.forEach { $0.orderOut(nil) }
        windows = NSScreen.screens.map { screen in
            let w = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.isOpaque = false
            w.backgroundColor = .clear
            w.ignoresMouseEvents = true
            w.level = .screenSaver
            w.hasShadow = false
            w.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            w.sharingType = .none
            let v = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
            v.wantsLayer = true
            w.contentView = v
            w.setFrame(screen.frame, display: false)
            w.orderFrontRegardless()
            return w
        }
    }

    /// Mark a global (top-left origin) point.
    func mark(_ p: CGPoint, label: String? = nil) {
        guard let primary = NSScreen.screens.first else { return }
        let cocoa = CGPoint(x: p.x, y: primary.frame.height - p.y)
        guard let window = windows.first(where: { $0.frame.contains(cocoa) }) ?? windows.first,
              let root = window.contentView?.layer else { return }
        let local = CGPoint(x: cocoa.x - window.frame.minX, y: cocoa.y - window.frame.minY)

        let ring = CAShapeLayer()
        let r: CGFloat = 22
        ring.path = CGPath(ellipseIn: CGRect(x: -r, y: -r, width: r * 2, height: r * 2), transform: nil)
        ring.position = local
        ring.fillColor = NSColor(calibratedRed: 0.10, green: 0.85, blue: 0.95, alpha: 0.18).cgColor
        ring.strokeColor = NSColor(calibratedRed: 0.20, green: 0.95, blue: 1.0, alpha: 0.95).cgColor
        ring.lineWidth = 3
        ring.shadowColor = NSColor.cyan.cgColor
        ring.shadowRadius = 8
        ring.shadowOpacity = 0.8
        ring.shadowOffset = .zero

        let dot = CAShapeLayer()
        dot.path = CGPath(ellipseIn: CGRect(x: -4, y: -4, width: 8, height: 8), transform: nil)
        dot.position = local
        dot.fillColor = NSColor.white.cgColor

        root.addSublayer(ring)
        root.addSublayer(dot)
        var added: [CALayer] = [ring, dot]

        if let label {
            let t = CATextLayer()
            t.string = label
            t.fontSize = 12
            t.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
            t.foregroundColor = NSColor.white.cgColor
            t.backgroundColor = NSColor(calibratedRed: 0.02, green: 0.20, blue: 0.30, alpha: 0.9).cgColor
            t.cornerRadius = 6
            t.alignmentMode = .center
            t.contentsScale = window.backingScaleFactor
            t.frame = CGRect(x: local.x - 50, y: local.y + r + 6, width: 100, height: 18)
            root.addSublayer(t)
            added.append(t)
        }
        layers.append(contentsOf: added)

        // Drop in: shrink from wide to tight, then fade.
        let shrink = CABasicAnimation(keyPath: "transform.scale")
        shrink.fromValue = 2.6
        shrink.toValue = 1.0
        shrink.duration = 0.16
        shrink.timingFunction = CAMediaTimingFunction(name: .easeOut)
        ring.add(shrink, forKey: "drop")

        let linger = label == nil ? 0.55 : 30
        DispatchQueue.main.asyncAfter(deadline: .now() + linger) { [weak self] in
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.25)
            added.forEach { $0.opacity = 0 }
            CATransaction.commit()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                added.forEach { $0.removeFromSuperlayer() }
                self?.layers.removeAll { l in added.contains { $0 === l } }
            }
        }
    }

    func clear() {
        layers.forEach { $0.removeFromSuperlayer() }
        layers.removeAll()
    }
}
