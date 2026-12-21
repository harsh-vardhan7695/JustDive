// JustDive — Copyright (c) 2026 Harsh Vardhan. MIT License (see LICENSE).
//
// Reads the front window's controls from the macOS accessibility tree.
// Element ids give the planner exact targets, which is faster and more
// accurate than guessing pixel positions from a screenshot.

import AppKit
import ApplicationServices
import DiveCore

/// AX references for the ids in the latest observation.
final class ElementRefs: @unchecked Sendable {
    private var refs: [Int: AXUIElement] = [:]
    private let lock = NSLock()
    func set(_ r: [Int: AXUIElement]) { lock.lock(); refs = r; lock.unlock() }
    func get(_ id: Int) -> AXUIElement? { lock.lock(); defer { lock.unlock() }; return refs[id] }
}

struct AXSnapshot {
    var appName: String
    var bundleID: String
    var pid: pid_t
    var windowTitle: String
    var windowFrame: Rect?
    var url: String?
    var elements: [UIElement]
    var refs: [Int: AXUIElement]
}

enum AXReader {
    static let browsers: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.canary", "com.apple.Safari", "company.thebrowser.Browser",
        "com.microsoft.edgemac", "com.brave.Browser", "org.mozilla.firefox", "com.operasoftware.Opera",
        "com.vivaldi.Vivaldi", "app.zen-browser.zen", "com.openai.atlas",
    ]

    private static var primed = Set<pid_t>()

    static let interactive: [String: String] = [
        "AXButton": "button", "AXLink": "link", "AXTextField": "field", "AXTextArea": "textarea",
        "AXSearchField": "field", "AXComboBox": "combo", "AXCheckBox": "check", "AXRadioButton": "radio",
        "AXPopUpButton": "popup", "AXMenuButton": "menubutton", "AXMenuItem": "menuitem", "AXTab": "tab",
        "AXSlider": "slider", "AXIncrementor": "stepper", "AXDisclosureTriangle": "disclosure",
        "AXMenuBarItem": "menubar", "AXCell": "cell", "AXRow": "row", "AXSwitch": "switch", "AXColorWell": "color",
        "AXDockItem": "dock",
    ]
    static let readable: [String: String] = ["AXStaticText": "text", "AXHeading": "heading", "AXImage": "image"]

    static let attrNames: [String] = [
        kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute,
        kAXPositionAttribute, kAXSizeAttribute, kAXChildrenAttribute, kAXFocusedAttribute, "AXPlaceholderValue",
        kAXEnabledAttribute, "AXURL", kAXHelpAttribute,
    ]

    /// The app the user is working in (never JustDive itself).
    static func targetApp(excluding own: pid_t = ProcessInfo.processInfo.processIdentifier) -> NSRunningApplication? {
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != own { return front }
        return AppTracker.shared.lastOther
    }

    /// Snapshot the front window. `budget` caps the walk so huge windows stay fast.
    static func snapshot(budget: TimeInterval = 0.35, maxElements: Int = 220) -> AXSnapshot? {
        guard let app = targetApp() else { return nil }
        let firstLook = !primed.contains(app.processIdentifier)
        let snap = walk(app, budget: budget, maxElements: maxElements)
        // Electron/Chromium build their tree lazily after being asked: look again once.
        if firstLook, let s = snap, s.elements.count < 8 {
            usleep(400_000)
            return walk(app, budget: budget, maxElements: maxElements)
        }
        return snap
    }

    private static func walk(_ app: NSRunningApplication, budget: TimeInterval, maxElements: Int) -> AXSnapshot? {
        let pid = app.processIdentifier
        let appEl = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appEl, 0.25)
        let bundle = app.bundleIdentifier ?? ""
        prime(appEl, pid: pid, bundle: bundle)

        var window: AnyObject?
        AXUIElementCopyAttributeValue(appEl, kAXFocusedWindowAttribute as CFString, &window)
        if window == nil { AXUIElementCopyAttributeValue(appEl, kAXMainWindowAttribute as CFString, &window) }
        var focused: AnyObject?
        AXUIElementCopyAttributeValue(appEl, kAXFocusedUIElementAttribute as CFString, &focused)

        var title = ""
        var winFrame: Rect?
        var roots: [AXUIElement] = []
        if let w = window, CFGetTypeID(w) == AXUIElementGetTypeID() {
            let win = w as! AXUIElement
            title = string(win, kAXTitleAttribute) ?? ""
            winFrame = frame(win)
            roots.append(win)
        }
        // Open menus and the menu bar's extras live on the app element, not the window.
        if let kids = children(appEl) {
            for k in kids where role(k) == "AXMenu" { roots.insert(k, at: 0) }
        }

        let deadline = Date().addingTimeInterval(budget)
        var collected: [(UIElement, AXUIElement)] = []
        var url: String?
        var seenText = Set<String>()
        var visited = 0
        // BFS with parent label so link text isn't listed twice.
        var queue: [(AXUIElement, Int, String)] = roots.map { ($0, 0, "") }
        var head = 0
        let screenBounds = NSScreen.screens.reduce(CGRect.null) { $0.union(globalRect($1)) }

        while head < queue.count, collected.count < maxElements * 2, visited < 6000 {
            if visited % 64 == 0, Date() > deadline { break }
            let (el, depth, parentLabel) = queue[head]; head += 1
            visited += 1
            guard let a = attributes(el) else { continue }
            let r = a.role
            if r == "AXWebArea", url == nil, let u = a.url { url = u }

            var labelForKids = parentLabel
            if let f = a.frame, f.w >= 2, f.h >= 2,
               screenBounds.intersects(CGRect(x: f.x, y: f.y, width: f.w, height: f.h)),
               winFrame.map({ CGRect(x: $0.x - 2, y: $0.y - 2, width: $0.w + 4, height: $0.h + 4).intersects(CGRect(x: f.x, y: f.y, width: f.w, height: f.h)) }) ?? true || r == "AXMenuItem" {
                var short = interactive[r]
                if r == "AXCheckBox" && a.subrole == "AXSwitch" { short = "switch" }
                if r == "AXRadioButton" && a.subrole == "AXTabButton" { short = "tab" }
                if r == "AXTextField" && a.subrole == "AXSecureTextField" { short = "password" }
                let label = a.label
                if let s = short {
                    let skipRow = (s == "row" || s == "cell") && label.isEmpty
                    if !skipRow {
                        var lbl = label
                        if lbl.isEmpty, s == "link" || s == "button" || s == "cell" || s == "row" { lbl = firstText(el) ?? "" }
                        let value = (s == "field" || s == "textarea" || s == "combo" || s == "password" || s == "check" || s == "switch" || s == "slider" || s == "popup") ? a.value : ""
                        let isFocused = a.focused || (focused.map { CFEqual($0, el) } ?? false)
                        if !(lbl.isEmpty && value.isEmpty && s != "field" && s != "textarea" && s != "button") || isFocused {
                            collected.append((UIElement(id: 0, role: s, label: lbl, value: value, frame: f,
                                                        secure: s == "password", focused: isFocused), el))
                            labelForKids = lbl
                        }
                    }
                } else if let s = readable[r] {
                    let text = (r == "AXStaticText" ? a.value : label).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty, text != parentLabel, text.count > 1, !seenText.contains(text) {
                        seenText.insert(text)
                        collected.append((UIElement(id: 0, role: s, label: text, frame: f), el))
                    }
                }
            }
            if depth < 60, let kids = a.children {
                for k in kids.prefix(400) { queue.append((k, depth + 1, labelForKids)) }
            }
        }

        // Chromium often exposes the same control twice (e.g. Gmail checkboxes): keep one.
        var seenKeys = Set<String>()
        collected = collected.filter { pair in
            let e = pair.0
            let key = "\(e.role)|\(e.label)|\(Int(e.frame.x / 4))|\(Int(e.frame.y / 4))"
            return seenKeys.insert(key).inserted
        }

        // Interactive controls first, then readable text, each in reading order; cap the list.
        let textRoles = Set(readable.values)
        let controls = collected.filter { !textRoles.contains($0.0.role) }
        let texts = collected.filter { textRoles.contains($0.0.role) }
        var kept = Array(controls.prefix(maxElements))
        kept += texts.prefix(max(0, maxElements - kept.count))
        kept.sort { a, b in
            let ay = (a.0.frame.y / 8).rounded(), by = (b.0.frame.y / 8).rounded()
            return ay == by ? a.0.frame.x < b.0.frame.x : ay < by
        }
        var elements: [UIElement] = []
        var refs: [Int: AXUIElement] = [:]
        for (i, pair) in kept.enumerated() {
            var e = pair.0
            e.id = i + 1
            elements.append(e)
            refs[i + 1] = pair.1
        }
        return AXSnapshot(appName: app.localizedName ?? bundle, bundleID: bundle, pid: pid, windowTitle: title,
                          windowFrame: winFrame, url: url, elements: elements, refs: refs)
    }

    /// Chromium and Electron apps only build their accessibility tree when asked.
    private static func prime(_ appEl: AXUIElement, pid: pid_t, bundle: String) {
        guard !primed.contains(pid) else { return }
        primed.insert(pid)
        AXUIElementSetAttributeValue(appEl, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        if bundle == "com.google.Chrome" || bundle.hasPrefix("com.google.Chrome") || bundle == "com.brave.Browser" || bundle == "com.microsoft.edgemac" {
            AXUIElementSetAttributeValue(appEl, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
            usleep(150_000) // first build of the web tree
        }
    }

    // MARK: attribute helpers

    struct Attrs {
        var role: String
        var subrole: String?
        var label: String
        var value: String
        var frame: Rect?
        var children: [AXUIElement]?
        var focused: Bool
        var url: String?
    }

    static func attributes(_ el: AXUIElement) -> Attrs? {
        var values: CFArray?
        let err = AXUIElementCopyMultipleAttributeValues(el, attrNames as CFArray, AXCopyMultipleAttributeOptions(rawValue: 0), &values)
        guard err == .success, let arr = values as? [AnyObject], arr.count == attrNames.count else { return nil }
        func str(_ i: Int) -> String? {
            let v = arr[i]
            if let s = v as? String { return s }
            if let n = v as? NSNumber, i == 4 { return n.stringValue }
            return nil
        }
        let role = str(0) ?? ""
        let title = str(2) ?? ""
        let desc = str(3) ?? ""
        let placeholder = str(9) ?? ""
        let help = str(12) ?? ""
        var label = !title.isEmpty ? title : (!desc.isEmpty ? desc : placeholder)
        if label.isEmpty, role == "AXButton" || role == "AXImage" { label = help }
        var f: Rect?
        if let p = point(arr[5]), let s = size(arr[6]) { f = Rect(x: p.x, y: p.y, w: s.width, h: s.height) }
        var url: String?
        if let u = arr[11] as? URL { url = u.absoluteString } else if let u = arr[11] as? String { url = u }
        return Attrs(role: role, subrole: str(1), label: label, value: str(4) ?? "", frame: f,
                     children: arr[7] as? [AXUIElement], focused: (arr[8] as? Bool) ?? false, url: url)
    }

    static func firstText(_ el: AXUIElement, depth: Int = 0) -> String? {
        guard depth < 3, let kids = children(el) else { return nil }
        for k in kids.prefix(6) {
            if let a = attributes(k) {
                if a.role == "AXStaticText", !a.value.isEmpty { return a.value }
                if !a.label.isEmpty, a.role == "AXImage" { return a.label }
            }
            if let t = firstText(k, depth: depth + 1) { return t }
        }
        return nil
    }

    static func string(_ el: AXUIElement, _ attr: String) -> String? {
        var v: AnyObject?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success else { return nil }
        return v as? String
    }

    static func role(_ el: AXUIElement) -> String? { string(el, kAXRoleAttribute) }

    static func children(_ el: AXUIElement) -> [AXUIElement]? {
        var v: AnyObject?
        guard AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &v) == .success else { return nil }
        return v as? [AXUIElement]
    }

    static func frame(_ el: AXUIElement) -> Rect? {
        var p: AnyObject?, s: AnyObject?
        AXUIElementCopyAttributeValue(el, kAXPositionAttribute as CFString, &p)
        AXUIElementCopyAttributeValue(el, kAXSizeAttribute as CFString, &s)
        guard let pt = point(p), let sz = size(s) else { return nil }
        return Rect(x: pt.x, y: pt.y, w: sz.width, h: sz.height)
    }

    static func point(_ v: AnyObject?) -> CGPoint? {
        guard let v, CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero
        return AXValueGetValue(v as! AXValue, .cgPoint, &p) ? p : nil
    }

    static func size(_ v: AnyObject?) -> CGSize? {
        guard let v, CFGetTypeID(v) == AXValueGetTypeID() else { return nil }
        var s = CGSize.zero
        return AXValueGetValue(v as! AXValue, .cgSize, &s) ? s : nil
    }

    static func actions(_ el: AXUIElement) -> [String] {
        var names: CFArray?
        guard AXUIElementCopyActionNames(el, &names) == .success else { return [] }
        return (names as? [String]) ?? []
    }

    /// NSScreen frame converted to global top-left coordinates.
    static func globalRect(_ screen: NSScreen) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? screen.frame.height
        let f = screen.frame
        return CGRect(x: f.minX, y: primaryHeight - f.maxY, width: f.width, height: f.height)
    }
}

/// Remembers the last app the user was in, for when JustDive's own panel has focus.
final class AppTracker {
    static let shared = AppTracker()
    private(set) var lastOther: NSRunningApplication?

    func start() {
        let own = ProcessInfo.processInfo.processIdentifier
        if let f = NSWorkspace.shared.frontmostApplication, f.processIdentifier != own { lastOther = f }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            if let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication, app.processIdentifier != own {
                self?.lastOther = app
            }
        }
    }
}

extension AXReader {
    /// Cheap observation for instant commands: front app, window frame, focused field. No tree walk.
    static func quickObservation() -> Observation? {
        guard let app = targetApp() else { return nil }
        let appEl = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(appEl, 0.15)
        var window: AnyObject?
        AXUIElementCopyAttributeValue(appEl, kAXFocusedWindowAttribute as CFString, &window)
        var winFrame: Rect?
        var title = ""
        if let w = window, CFGetTypeID(w) == AXUIElementGetTypeID() {
            winFrame = frame(w as! AXUIElement)
            title = string(w as! AXUIElement, kAXTitleAttribute) ?? ""
        }
        var elements: [UIElement] = []
        var focused: AnyObject?
        if AXUIElementCopyAttributeValue(appEl, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
           let f = focused, CFGetTypeID(f) == AXUIElementGetTypeID(), let a = attributes(f as! AXUIElement) {
            let secure = a.subrole == "AXSecureTextField"
            elements.append(UIElement(id: 1, role: secure ? "password" : (interactive[a.role] ?? "element"), label: a.label,
                                      frame: a.frame ?? Rect(x: 0, y: 0, w: 0, h: 0), secure: secure, focused: true))
        }
        return Observation(appName: app.localizedName ?? "", bundleID: app.bundleIdentifier ?? "", windowTitle: title,
                           windowFrame: winFrame, elements: elements, map: nil, jpeg: nil)
    }
}
