// JustDive — Copyright (c) 2026 Harsh Vardhan. MIT License (see LICENSE).
//
// Instant commands: requests simple enough to run without a model.
// They answer in milliseconds; anything not matched confidently goes to the planner.

import Foundation

public struct InstantMatch: Equatable, Sendable {
    public let actions: [Action]
    public let label: String          // what the HUD shows
}

public struct InstantMatcher: Sendable {
    /// Installed app names (e.g. "Safari", "Visual Studio Code").
    public var appNames: [String]
    public var browserFront: Bool     // a web browser is the frontmost app

    public init(appNames: [String], browserFront: Bool = false) {
        self.appNames = appNames
        self.browserFront = browserFront
    }

    public static let sites: [String: String] = [
        "youtube": "https://www.youtube.com", "gmail": "https://mail.google.com",
        "google": "https://www.google.com", "github": "https://github.com",
        "chatgpt": "https://chatgpt.com", "claude": "https://claude.ai",
        "google maps": "https://maps.google.com", "maps": "https://maps.google.com",
        "google drive": "https://drive.google.com", "drive": "https://drive.google.com",
        "google docs": "https://docs.google.com", "google calendar": "https://calendar.google.com",
        "calendar web": "https://calendar.google.com", "twitter": "https://x.com", "x": "https://x.com",
        "linkedin": "https://www.linkedin.com", "reddit": "https://www.reddit.com",
        "wikipedia": "https://www.wikipedia.org", "amazon": "https://www.amazon.com",
        "netflix": "https://www.netflix.com", "notion": "https://www.notion.so",
        "figma": "https://www.figma.com", "stack overflow": "https://stackoverflow.com",
        "hacker news": "https://news.ycombinator.com", "whatsapp web": "https://web.whatsapp.com",
        "instagram": "https://www.instagram.com", "facebook": "https://www.facebook.com",
    ]

    static let searchEngines: [String: String] = [
        "youtube": "https://www.youtube.com/results?search_query=",
        "google": "https://www.google.com/search?q=",
        "the web": "https://www.google.com/search?q=",
        "web": "https://www.google.com/search?q=",
        "github": "https://github.com/search?q=",
        "amazon": "https://www.amazon.com/s?k=",
        "wikipedia": "https://en.wikipedia.org/w/index.php?search=",
        "google maps": "https://www.google.com/maps/search/",
        "maps": "https://www.google.com/maps/search/",
        "reddit": "https://www.reddit.com/search/?q=",
    ]

    /// Fixed phrases → key presses. Matched against the whole normalized request.
    static let keyPhrases: [(phrases: [String], key: String, label: String)] = [
        (["new tab", "open a new tab", "open new tab"], "cmd+t", "New tab"),
        (["close tab", "close this tab", "close the tab"], "cmd+w", "Close tab"),
        (["reopen tab", "reopen closed tab", "reopen the tab", "reopen the closed tab", "reopen the last tab"], "cmd+shift+t", "Reopen tab"),
        (["next tab", "go to the next tab", "switch to the next tab"], "ctrl+tab", "Next tab"),
        (["previous tab", "last tab", "go to the previous tab", "prev tab"], "ctrl+shift+tab", "Previous tab"),
        (["go back", "back", "navigate back"], "cmd+[", "Back"),
        (["go forward", "forward", "navigate forward"], "cmd+]", "Forward"),
        (["refresh", "reload", "refresh the page", "reload the page", "refresh page", "reload page"], "cmd+r", "Reload"),
        (["zoom in"], "cmd+=", "Zoom in"),
        (["zoom out"], "cmd+-", "Zoom out"),
        (["reset zoom", "actual size"], "cmd+0", "Reset zoom"),
        (["copy", "copy that", "copy this"], "cmd+c", "Copy"),
        (["paste", "paste it", "paste that"], "cmd+v", "Paste"),
        (["cut"], "cmd+x", "Cut"),
        (["undo", "undo that"], "cmd+z", "Undo"),
        (["redo"], "cmd+shift+z", "Redo"),
        (["select all"], "cmd+a", "Select all"),
        (["save", "save it", "save the file"], "cmd+s", "Save"),
        (["new window", "open a new window"], "cmd+n", "New window"),
        (["close window", "close this window", "close the window"], "cmd+shift+w", "Close window"),
        (["minimize", "minimise", "minimize window", "minimize this window"], "cmd+m", "Minimize"),
        (["full screen", "fullscreen", "go full screen", "enter full screen", "exit full screen"], "ctrl+cmd+f", "Full screen"),
        (["find", "find on page", "open find"], "cmd+f", "Find"),
        (["address bar", "focus the address bar", "go to the address bar"], "cmd+l", "Address bar"),
        (["switch app", "switch apps", "previous app"], "cmd+tab", "Switch app"),
        (["hide", "hide this app", "hide app"], "cmd+h", "Hide app"),
        (["spotlight", "open spotlight"], "cmd+space", "Spotlight"),
        (["page down"], "pagedown", "Page down"),
        (["page up"], "pageup", "Page up"),
        (["top", "go to the top", "scroll to the top", "back to the top", "scroll back to the top"], "cmd+up", "Top"),
        (["bottom", "go to the bottom", "scroll to the bottom"], "cmd+down", "Bottom"),
    ]

    static let pressNames: [String: String] = [
        "enter": "enter", "return": "enter", "escape": "escape", "esc": "escape",
        "tab": "tab", "space": "space", "spacebar": "space", "delete": "delete",
        "backspace": "delete", "up": "up", "down": "down", "left": "left", "right": "right",
        "up arrow": "up", "down arrow": "down", "left arrow": "left", "right arrow": "right",
        "home": "home", "end": "end",
    ]

    public func match(_ request: String) -> InstantMatch? {
        let n = InstantMatcher.normalize(request)
        guard !n.isEmpty else { return nil }

        // Scrolling, with "a lot", "a little", "more" and repeats.
        if let m = scroll(n) { return m }

        for entry in InstantMatcher.keyPhrases where entry.phrases.contains(n) {
            return InstantMatch(actions: [.key(entry.key)], label: entry.label)
        }

        // "press enter", "hit escape", "press command k"
        for verb in ["press ", "hit "] where n.hasPrefix(verb) {
            let rest = String(n.dropFirst(verb.count))
            if let k = InstantMatcher.pressNames[rest] { return InstantMatch(actions: [.key(k)], label: "Press \(rest)") }
            if let combo = InstantMatcher.combo(rest) { return InstantMatch(actions: [.key(combo)], label: "Press \(rest)") }
        }

        // "search youtube for jazz", "google cheap flights", "search for X"
        if let m = search(n, original: request) { return m }

        // "type hello world" — dictation into the focused field. Keep original casing.
        for verb in ["type ", "dictate "] where n.hasPrefix(verb) {
            let text = InstantMatcher.tail(of: request, afterWords: 1)
            if !text.isEmpty, !text.lowercased().contains(" and then "), !text.lowercased().hasPrefix("in ") && !text.lowercased().hasPrefix("into ") {
                return InstantMatch(actions: [.type(nil, text)], label: "Type")
            }
        }

        // "open safari", "launch notes", "go to youtube", "open github.com"
        if let m = open(n) { return m }

        return nil
    }

    // MARK: pieces

    private func scroll(_ n: String) -> InstantMatch? {
        let dirs: [(String, ScrollDirection)] = [("down", .down), ("up", .up), ("left", .left), ("right", .right)]
        let simple = n.replacingOccurrences(of: "please ", with: "")
        for (word, dir) in dirs {
            let forms = ["scroll \(word)", "scroll \(word) more", "scroll \(word) a bit", "scroll \(word) a little",
                         "scroll \(word) a lot", "scroll \(word) a little bit", "keep scrolling \(word)", "scroll more \(word)",
                         "scroll \(word) please", "scroll \(word) again", "scroll the page \(word)"]
            if forms.contains(simple) {
                var amount = 5
                if simple.contains("a little") || simple.contains("a bit") { amount = 2 }
                if simple.contains("a lot") { amount = 12 }
                return InstantMatch(actions: [.scroll(dir, amount, nil)], label: "Scroll \(word)")
            }
        }
        if ["keep scrolling", "scroll", "scroll more", "continue scrolling", "more"].contains(simple) {
            return InstantMatch(actions: [.scroll(.down, 5, nil)], label: "Scroll down")
        }
        return nil
    }

    private func search(_ n: String, original: String) -> InstantMatch? {
        // search <engine> for <q>
        if n.hasPrefix("search ") {
            let body = String(n.dropFirst("search ".count))
            for (engine, base) in InstantMatcher.searchEngines.sorted(by: { $0.key.count > $1.key.count }) {
                for form in ["\(engine) for ", "on \(engine) for ", "the \(engine) for "] where body.hasPrefix(form) {
                    let q = String(body.dropFirst(form.count))
                    guard !q.isEmpty else { return nil }
                    return InstantMatch(actions: [.openURL(base + InstantMatcher.encode(q))], label: "Search \(engine)")
                }
            }
            if body.hasPrefix("for ") && !browserFront {
                let q = String(body.dropFirst(4))
                guard !q.isEmpty else { return nil }
                return InstantMatch(actions: [.openURL(InstantMatcher.searchEngines["google"]! + InstantMatcher.encode(q))], label: "Search the web")
            }
        }
        if n.hasPrefix("google ") {
            let q = String(n.dropFirst("google ".count))
            if !q.isEmpty && !q.hasPrefix("for ") {
                return InstantMatch(actions: [.openURL(InstantMatcher.searchEngines["google"]! + InstantMatcher.encode(q))], label: "Search Google")
            }
        }
        return nil
    }

    private func open(_ n: String) -> InstantMatch? {
        var name: String?
        for verb in ["open up ", "open ", "launch ", "start ", "go to ", "visit ", "switch to ", "bring up "] where n.hasPrefix(verb) {
            name = String(n.dropFirst(verb.count))
            break
        }
        guard var target = name, !target.isEmpty else { return nil }
        for suffix in [" app", " application", " website", " site", " please", " for me"] where target.hasSuffix(suffix) {
            target = String(target.dropLast(suffix.count))
        }
        for prefix in ["the ", "my "] where target.hasPrefix(prefix) { target = String(target.dropFirst(prefix.count)) }
        // A compound request ("open notes and write ...") is the planner's job.
        if target.contains(" and ") || target.contains(" then ") || target.split(separator: " ").count > 4 { return nil }

        // Explicit host: "github.com", "example dot org"
        let host = target.replacingOccurrences(of: " dot ", with: ".").replacingOccurrences(of: " ", with: "")
        if host.range(of: #"^[a-z0-9-]+(\.[a-z0-9-]+)*\.(com|org|net|io|ai|dev|app|co|in|edu|gov|me|tv|uk|us)(/\S*)?$"#, options: .regularExpression) != nil {
            return InstantMatch(actions: [.openURL("https://" + host)], label: "Open \(host)")
        }

        // Installed app, exact (case-insensitive) or unique prefix.
        let lower = appNames.map { ($0, InstantMatcher.normalize($0)) }
        if let exact = lower.first(where: { $0.1 == target }) {
            return InstantMatch(actions: [.openApp(exact.0)], label: "Open \(exact.0)")
        }
        // A site name wins over fuzzy app matches ("open youtube" with no YouTube app).
        if let url = InstantMatcher.sites[target] {
            return InstantMatch(actions: [.openURL(url)], label: "Open \(target.capitalized)")
        }
        let starts = lower.filter { $0.1.hasPrefix(target + " ") || $0.1.replacingOccurrences(of: " ", with: "") == target.replacingOccurrences(of: " ", with: "") }
        if starts.count == 1 { return InstantMatch(actions: [.openApp(starts[0].0)], label: "Open \(starts[0].0)") }
        let aliases: [String: String] = ["vs code": "Visual Studio Code", "vscode": "Visual Studio Code", "code": "Visual Studio Code",
                                         "chrome": "Google Chrome", "settings": "System Settings", "system preferences": "System Settings",
                                         "word": "Microsoft Word", "excel": "Microsoft Excel", "powerpoint": "Microsoft PowerPoint",
                                         "outlook": "Microsoft Outlook", "teams": "Microsoft Teams", "terminal": "Terminal",
                                         "app store": "App Store", "facetime": "FaceTime", "whatsapp": "WhatsApp"]
        if let alias = aliases[target], appNames.contains(alias) {
            return InstantMatch(actions: [.openApp(alias)], label: "Open \(alias)")
        }
        return nil
    }

    // MARK: helpers

    public static func normalize(_ s: String) -> String {
        var t = s.lowercased()
        t = t.replacingOccurrences(of: "’", with: "'")
        t = t.trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.whitespacesAndNewlines))
        t = t.replacingOccurrences(of: #"[.!?,]+$"#, with: "", options: .regularExpression)
        t = t.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        for lead in ["please ", "can you ", "could you ", "hey ", "ok ", "okay ", "now ", "just ", "and "] where t.hasPrefix(lead) {
            t = String(t.dropFirst(lead.count))
        }
        for trail in [" please", " for me", " now"] where t.hasSuffix(trail) { t = String(t.dropLast(trail.count)) }
        return t.trimmingCharacters(in: .whitespaces)
    }

    static func combo(_ spoken: String) -> String? {
        let map = ["command": "cmd", "cmd": "cmd", "control": "ctrl", "ctrl": "ctrl", "option": "alt", "alt": "alt",
                   "shift": "shift", "function": "fn"]
        let words = spoken.replacingOccurrences(of: "+", with: " ").replacingOccurrences(of: "-", with: " ").split(separator: " ").map(String.init)
        guard words.count >= 2 else { return nil }
        var mods: [String] = []
        for w in words.dropLast() {
            guard let m = map[w] else { return nil }
            mods.append(m)
        }
        let last = words.last!
        let key = pressNames[last] ?? (last.count == 1 ? last : nil)
        guard let k = key else { return nil }
        return (mods + [k]).joined(separator: "+")
    }

    static func encode(_ q: String) -> String {
        q.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? q
    }

    /// The original text after the first `n` words (keeps casing and punctuation).
    static func tail(of s: String, afterWords n: Int) -> String {
        var rest = Substring(s.trimmingCharacters(in: .whitespaces))
        for _ in 0..<n {
            guard let space = rest.firstIndex(of: " ") else { return "" }
            rest = rest[rest.index(after: space)...]
        }
        var out = String(rest).trimmingCharacters(in: .whitespaces)
        if out.hasSuffix(".") && !out.hasSuffix("..") { out.removeLast() }
        return out
    }
}
