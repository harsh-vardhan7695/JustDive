// JustDive — Copyright (c) 2026 Harsh Vardhan. MIT License (see LICENSE).
//
// Turns dive script actions into real input: accessibility presses where they
// are exact, synthesized mouse and keyboard events otherwise.

import AppKit
import ApplicationServices
import Carbon.HIToolbox
import DiveCore

struct ExecError: Error, CustomStringConvertible {
    var description: String
    init(_ s: String) { description = s }
}

final class Executor: @unchecked Sendable {
    let refs: ElementRefs
    let catalog: AppCatalog
    private let source = CGEventSource(stateID: .hidSystemState)

    init(refs: ElementRefs, catalog: AppCatalog) {
        self.refs = refs
        self.catalog = catalog
    }

    /// Run one action. Returns a short result for the planner's history.
    func run(_ action: Action, in obs: Observation?) async throws -> String {
        switch action {
        case .click(let t):
            if case .element(let id) = t, let el = refs.get(id), let e = obs?.element(id), Executor.pressable.contains(e.role),
               AXReader.actions(el).contains(kAXPressAction as String),
               AXUIElementPerformAction(el, kAXPressAction as CFString) == .success {
                if let p = obs?.point(for: t) { moveCursorQuietly(to: p) }
                return "ok"
            }
            let p = try point(t, obs)
            click(p, count: 1)
            return "ok"
        case .doubleClick(let t):
            click(try point(t, obs), count: 2)
            return "ok"
        case .rightClick(let t):
            click(try point(t, obs), count: 1, right: true)
            return "ok"
        case .hover(let t):
            move(to: try point(t, obs))
            return "ok"
        case .type(let t, let text):
            if let t {
                try await focus(t, obs)
                try await Task.sleep(nanoseconds: 90_000_000)
                // Typing into a named single-line field replaces what is there.
                if let e = obs?.elementAt(t), ["field", "combo", "password"].contains(e.role), !e.value.isEmpty {
                    try press("cmd+a")
                    try await Task.sleep(nanoseconds: 20_000_000)
                }
            }
            try await type(text)
            return "ok"
        case .key(let combo):
            try press(combo)
            return "ok"
        case .scroll(let dir, let amount, let t):
            var p: (Double, Double)?
            if let t { let c = try point(t, obs); p = (Double(c.x), Double(c.y)) }
            else if let w = obs?.windowFrame { p = (Double(w.midX), Double(w.y + w.h * 0.55)) }
            try await scroll(dir, amount: amount, at: p)
            return "ok"
        case .drag(let a, let b):
            try await drag(from: try point(a, obs), to: try point(b, obs))
            return "ok"
        case .openApp(let name):
            return try await openApp(name)
        case .openURL(let s):
            return try await openURL(s, frontBundle: obs?.bundleID)
        case .wait(let s):
            try await Task.sleep(nanoseconds: UInt64(s * 1_000_000_000))
            return "ok"
        case .say, .ask, .done:
            return "ok"
        }
    }

    static let pressable: Set<String> = ["button", "link", "check", "radio", "menuitem", "tab", "popup", "menubutton",
                                        "disclosure", "switch", "menubar", "dock"]

    private func point(_ t: Target, _ obs: Observation?) throws -> CGPoint {
        guard let obs, let (x, y) = obs.point(for: t) else {
            if case .element(let id) = t { throw ExecError("element \(id) is not on screen") }
            throw ExecError("no screen map for coordinates")
        }
        return CGPoint(x: x, y: y)
    }

    private func focus(_ t: Target, _ obs: Observation?) async throws {
        if case .element(let id) = t, let el = refs.get(id) {
            // Setting focus directly works for native and web fields and avoids misclicks.
            let ok = AXUIElementSetAttributeValue(el, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success
            if ok, let p = obs?.point(for: t) {
                click(CGPoint(x: p.0, y: p.1), count: 1)
                return
            }
        }
        click(try point(t, obs), count: 1)
    }

    // MARK: mouse

    func move(to p: CGPoint) {
        CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
    }

    private func moveCursorQuietly(to p: (Double, Double)) {
        move(to: CGPoint(x: p.0, y: p.1))
    }

    func click(_ p: CGPoint, count: Int, right: Bool = false) {
        move(to: p)
        usleep(12_000)
        let down: CGEventType = right ? .rightMouseDown : .leftMouseDown
        let up: CGEventType = right ? .rightMouseUp : .leftMouseUp
        let button: CGMouseButton = right ? .right : .left
        for i in 1...max(1, count) {
            let d = CGEvent(mouseEventSource: source, mouseType: down, mouseCursorPosition: p, mouseButton: button)
            let u = CGEvent(mouseEventSource: source, mouseType: up, mouseCursorPosition: p, mouseButton: button)
            d?.setIntegerValueField(.mouseEventClickState, value: Int64(i))
            u?.setIntegerValueField(.mouseEventClickState, value: Int64(i))
            d?.post(tap: .cghidEventTap)
            usleep(8_000)
            u?.post(tap: .cghidEventTap)
            if i < count { usleep(40_000) }
        }
    }

    func drag(from a: CGPoint, to b: CGPoint) async throws {
        move(to: a)
        try await Task.sleep(nanoseconds: 30_000_000)
        CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: a, mouseButton: .left)?.post(tap: .cghidEventTap)
        let steps = 14
        for i in 1...steps {
            let t = Double(i) / Double(steps)
            let p = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            CGEvent(mouseEventSource: source, mouseType: .leftMouseDragged, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
            try await Task.sleep(nanoseconds: 12_000_000)
        }
        CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: b, mouseButton: .left)?.post(tap: .cghidEventTap)
    }

    func scroll(_ dir: ScrollDirection, amount: Int, at p: (Double, Double)?) async throws {
        if let p { move(to: CGPoint(x: p.0, y: p.1)) }
        let total = Double(amount) * 70     // pixels
        let ticks = max(4, min(amount * 2, 24))
        let per = Int32((total / Double(ticks)).rounded())
        for _ in 0..<ticks {
            let (dy, dx): (Int32, Int32)
            switch dir {
            case .down: (dy, dx) = (-per, 0)
            case .up: (dy, dx) = (per, 0)
            case .left: (dy, dx) = (0, per)
            case .right: (dy, dx) = (0, -per)
            }
            CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2, wheel1: dy, wheel2: dx, wheel3: 0)?.post(tap: .cghidEventTap)
            try await Task.sleep(nanoseconds: 9_000_000)
        }
    }

    // MARK: keyboard

    func type(_ text: String) async throws {
        // Long text: paste, then restore the clipboard. Short text: type it.
        if text.count > 160 && !text.contains("\t") {
            try await paste(text)
            return
        }
        let pieces = text.components(separatedBy: "\n")
        for (i, piece) in pieces.enumerated() {
            var chunk: [UniChar] = []
            for u in piece.utf16 {
                chunk.append(u)
                if chunk.count == 18 { postUnicode(chunk); chunk.removeAll(); try await Task.sleep(nanoseconds: 4_000_000) }
            }
            if !chunk.isEmpty { postUnicode(chunk) }
            if i < pieces.count - 1 {
                // Shift+Return makes a line break in chat boxes instead of sending.
                try press("shift+enter")
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            try Task.checkCancellation()
        }
    }

    private func postUnicode(_ chars: [UniChar]) {
        let down = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: false)
        chars.withUnsafeBufferPointer { buf in
            down?.keyboardSetUnicodeString(stringLength: buf.count, unicodeString: buf.baseAddress)
            up?.keyboardSetUnicodeString(stringLength: buf.count, unicodeString: buf.baseAddress)
        }
        down?.flags = []
        up?.flags = []
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }

    private func paste(_ text: String) async throws {
        let pb = NSPasteboard.general
        let saved = pb.string(forType: .string)
        pb.clearContents()
        pb.setString(text, forType: .string)
        try press("cmd+v")
        try await Task.sleep(nanoseconds: 250_000_000)
        pb.clearContents()
        if let saved { pb.setString(saved, forType: .string) }
    }

    func press(_ combo: String) throws {
        let parts = combo.lowercased().split(separator: "+").map(String.init).filter { !$0.isEmpty }
        // "cmd++" style: a trailing plus means the plus key.
        var keyName = parts.last ?? ""
        if combo.hasSuffix("++") { keyName = "=" }
        var flags: CGEventFlags = []
        for m in parts.dropLast() {
            switch m {
            case "cmd", "command", "meta", "super", "win": flags.insert(.maskCommand)
            case "ctrl", "control": flags.insert(.maskControl)
            case "alt", "option", "opt": flags.insert(.maskAlternate)
            case "shift": flags.insert(.maskShift)
            case "fn": flags.insert(.maskSecondaryFn)
            default: throw ExecError("unknown modifier \(m)")
            }
        }
        guard let code = Executor.keyCodes[keyName] else { throw ExecError("unknown key \(keyName)") }
        if ["up", "down", "left", "right", "home", "end", "pageup", "pagedown"].contains(keyName) { flags.insert(.maskNumericPad); flags.insert(.maskSecondaryFn) }
        let down = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: false)
        down?.flags = flags
        up?.flags = flags
        down?.post(tap: .cghidEventTap)
        usleep(6_000)
        up?.post(tap: .cghidEventTap)
    }

    static let keyCodes: [String: CGKeyCode] = {
        var m: [String: CGKeyCode] = [
            "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12,
            "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23,
            "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34,
            "p": 35, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46,
            ".": 47, "`": 50,
            "enter": 36, "return": 36, "tab": 48, "space": 49, "delete": 51, "backspace": 51, "escape": 53, "esc": 53,
            "forwarddelete": 117, "home": 115, "end": 119, "pageup": 116, "pagedown": 121,
            "left": 123, "right": 124, "down": 125, "up": 126,
            "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101,
            "f10": 109, "f11": 103, "f12": 111,
        ]
        m["plus"] = 24; m["equal"] = 24; m["minus"] = 27; m["comma"] = 43; m["period"] = 47; m["slash"] = 44
        m["arrowup"] = 126; m["arrowdown"] = 125; m["arrowleft"] = 123; m["arrowright"] = 124; m["spacebar"] = 49
        return m
    }()

    // MARK: apps and URLs

    func openApp(_ name: String) async throws -> String {
        guard let url = catalog.find(name) else { throw ExecError("no app named \(name)") }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        _ = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
        // Wait until it is frontmost (or 2 s), so the next action lands in it.
        let bundle = Bundle(url: url)?.bundleIdentifier
        for _ in 0..<40 {
            if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundle { break }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        try await Task.sleep(nanoseconds: 150_000_000)
        return "opened \(url.deletingPathExtension().lastPathComponent)"
    }

    func openURL(_ s: String, frontBundle: String?) async throws -> String {
        guard let url = URL(string: s), url.scheme == "https" || url.scheme == "http" || url.scheme == "mailto" else {
            throw ExecError("not a web address: \(s)")
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        // Keep using the browser the user is already in.
        if let b = frontBundle, AXReader.browsers.contains(b), let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: b) {
            _ = try await NSWorkspace.shared.open([url], withApplicationAt: app, configuration: config)
        } else {
            NSWorkspace.shared.open(url)
        }
        try await Task.sleep(nanoseconds: 300_000_000)
        return "opened \(url.host ?? s)"
    }
}

/// Installed apps by name.
final class AppCatalog: @unchecked Sendable {
    private(set) var apps: [String: URL] = [:]

    init() { refresh() }

    func refresh() {
        var found: [String: URL] = [:]
        let fm = FileManager.default
        let dirs = ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
                    fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path,
                    "/System/Library/CoreServices/Applications", "/Applications/Setapp"]
        for dir in dirs {
            guard let items = try? fm.contentsOfDirectory(atPath: dir) else { continue }
            for item in items where item.hasSuffix(".app") {
                let name = String(item.dropLast(4))
                if found[name] == nil { found[name] = URL(fileURLWithPath: dir).appendingPathComponent(item) }
            }
        }
        if found["Finder"] == nil { found["Finder"] = URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app") }
        apps = found
    }

    var names: [String] { Array(apps.keys).sorted() }

    func find(_ name: String) -> URL? {
        if let u = apps[name] { return u }
        let n = InstantMatcher.normalize(name)
        if let hit = apps.first(where: { InstantMatcher.normalize($0.key) == n }) { return hit.value }
        let starts = apps.filter { InstantMatcher.normalize($0.key).hasPrefix(n) }
        if starts.count == 1 { return starts.first?.value }
        let contains = apps.filter { InstantMatcher.normalize($0.key).contains(n) }
        return contains.count == 1 ? contains.first?.value : nil
    }
}
