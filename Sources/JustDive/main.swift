// JustDive — Copyright (c) 2026 Harsh Vardhan. MIT License (see LICENSE).
//
// Entry point. With no arguments: the menu bar app.
// Command line (for testing and scripting):
//   JustDive --run "open safari and search for tides" [--dry] [--provider anthropic] [--model claude-sonnet-5-5] [--text-only]
//   JustDive --observe [out.jpg]     print what the planner would see
//   JustDive --doctor                permissions, provider and key status
//   JustDive --mcp                   MCP server on stdio for AI tools (relays to the running app)
//   JustDive --practice              open the demo practice page;  add --demo to --run to use the scripted brain

import AppKit
import DiveCore

let args = CommandLine.arguments

func argValue(_ name: String) -> String? {
    guard let i = args.firstIndex(of: name), i + 1 < args.count else { return nil }
    return args[i + 1]
}

if args.contains("--mcp") {
    MCPServer.run()
    exit(0)
} else if args.contains("--run") || args.contains("--observe") || args.contains("--doctor") || args.contains("--practice") {
    Log.echo = args.contains("--verbose")
    Task { @MainActor in
        await CLI.main()
        exit(0)
    }
    dispatchMain()
} else {
    let app = NSApplication.shared
    let controller = MainActor.assumeIsolated { AppController() }
    app.delegate = controller
    app.setActivationPolicy(.accessory)
    app.run()
}

// MARK: - Command line

@MainActor
enum CLI {
    static func main() async {
        AppTracker.shared.start()
        let settings = SettingsStore.shared
        if args.contains("--doctor") { doctor(settings); return }
        if args.contains("--practice") { print(DemoMode.openPracticePage()?.path ?? "could not write the practice page"); return }

        let observer = Observer()
        var cfg = settings.prefs.brain
        if let p = argValue("--provider"), let kind = ProviderKind(rawValue: p) { cfg.kind = kind; cfg.baseURL = kind.defaultBaseURL; cfg.model = kind.suggestedModels.first ?? cfg.model }
        if let m = argValue("--model") { cfg.model = m }
        if let u = argValue("--base-url") { cfg.baseURL = u }
        if args.contains("--text-only") { cfg.sendScreenshot = false }
        if args.contains("--think") { cfg.thinking = true }

        if args.contains("--observe") {
            let t = Date()
            let obs = await observer.observe(screenshot: cfg.sendScreenshot, maxEdge: cfg.maxEdge)
            print(obs.describe())
            print(String(format: "\nobserved in %.0f ms · %d elements · screenshot %@", Date().timeIntervalSince(t) * 1000,
                         obs.elements.count, obs.jpeg.map { "\($0.count / 1024) KB" } ?? "none"))
            if let out = argValue("--observe"), !out.hasPrefix("--"), let jpeg = obs.jpeg {
                try? jpeg.write(to: URL(fileURLWithPath: out))
                print("saved \(out)")
            }
            return
        }

        guard let request = argValue("--run") else { print("usage: --run \"request\""); return }
        let state = DiveState()
        let agent = Agent(state: state, settings: settings, observer: observer, catalog: AppCatalog(), overlay: args.contains("--overlay") ? Overlay() : nil)
        agent.brainOverride = cfg
        agent.modeOverride = args.contains("--dry") ? .showMe : nil
        agent.speakOverride = args.contains("--speak")
        agent.autoConfirm = args.contains("--yes")
        agent.demo = args.contains("--demo")
        print("brain: \(agent.demo ? "demo" : cfg.kind.rawValue) \(agent.demo ? "scripted" : cfg.model) · screenshot \(cfg.sendScreenshot ? "\(cfg.maxEdge)px" : "off") · mode \(agent.prefs.mode.rawValue)")
        let start = Date()
        await agent.runAndWait(request)
        for s in state.steps { print("  • \(s)") }
        if let a = state.answer { print("answer: \(a)") }
        print("status: \(state.status)")
        print("phase: \(state.phase) · \(state.timing) · wall \(String(format: "%.2fs", Date().timeIntervalSince(start)))")
    }

    static func doctor(_ settings: SettingsStore) {
        let p = settings.prefs
        func mark(_ b: Bool) -> String { b ? "yes" : "NO" }
        print("JustDive doctor (permissions belong to the process that runs this)")
        print("  Accessibility:      \(mark(Permissions.accessibility))")
        print("  Screen Recording:   \(mark(Permissions.screen))")
        print("  Microphone:         \(mark(Permissions.microphone))")
        print("  Speech Recognition: \(mark(Permissions.speech))")
        print("  Brain: \(p.brain.kind.title) · \(p.brain.model) · \(p.brain.baseURL)")
        for k in ProviderKind.allCases where k.needsKey {
            print("  key \(k.rawValue): \(settings.key(for: k) == nil ? "missing" : "present")")
        }
        print("  Log: \(Log.url.path)")
    }
}

// MARK: - Menu bar app

@MainActor
final class AppController: NSObject, NSApplicationDelegate {
    let settings = SettingsStore.shared
    let state = DiveState()
    let observer = Observer()
    let catalog = AppCatalog()
    var overlay: Overlay!
    var agent: Agent!
    var hud: HUDController!
    var ears: Ears!
    var hotkeys: Hotkeys!
    var settingsWindow: SettingsWindow!
    var statusItem: NSStatusItem!
    private var talkDownAt = Date.distantPast
    private var pushToTalk = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        AppTracker.shared.start()
        installEditMenu()
        overlay = Overlay()
        agent = Agent(state: state, settings: settings, observer: observer, catalog: catalog, overlay: overlay)
        agent.onStopListening = { [weak self] in self?.setHandsFree(false) }
        settingsWindow = SettingsWindow(store: settings)

        ears = Ears()
        configureEars()
        ears.onPartial = { [weak self] t in
            guard let self else { return }
            if self.agent.speaker.isSpeaking {
                // Only the user's own words cut JustDive off; its voice coming back does not.
                guard self.agent.speaker.isBargeIn(t) else { return }
                Log.write("interrupted by user: \(t)")
                self.agent.speaker.interrupt()
            }
            self.state.transcript = t
            if self.state.phase == .idle || self.state.phase == .answered || self.state.phase == .failed { self.state.phase = .listening }
        }
        ears.onLevel = { [weak self] l in self?.state.level = l }
        agent.speaker.onSpeakingChanged = { [weak self] talking in
            // Finished on its own: forget whatever the mic caught of JustDive's voice.
            guard let self, !talking, !self.agent.speaker.recentlyInterrupted else { return }
            self.ears.flush()
        }
        NotificationCenter.default.addObserver(forName: .justDivePreviewVoice, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.agent.speaker.say("Hi, I'm JustDive. Tell me what you'd like to do, and I'll take care of it.") }
        }
        NotificationCenter.default.addObserver(forName: .justDiveStartDemo, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.startDemo() }
        }
        ears.onSpeechStart = { [weak self] in self?.agent.warm() }
        ears.onError = { [weak self] e in self?.state.status = e; self?.state.phase = .failed }
        ears.onNothingHeard = { [weak self] in
            guard let self, !self.state.handsFree, self.state.phase == .listening else { return }
            self.state.phase = .idle
            self.state.transcript = ""
            self.state.micOn = false
        }
        ears.onUtterance = { [weak self] raw in
            guard let self else { return }
            let end = Date()
            let text = self.agent.speaker.stripEcho(raw)
            if text.isEmpty { return }
            if self.agent.speaker.isEcho(text) {
                Log.write("ignored echo: \(text)")
                if self.state.phase == .listening { self.state.phase = .idle }
                return
            }
            // Hands-free: a stray word ("okay", "hmm") while a task runs would cancel it.
            let busy = self.state.phase == .thinking || self.state.phase == .acting
            let words = text.split(whereSeparator: { $0 == " " }).count
            let n = InstantMatcher.normalize(text)
            if self.state.handsFree, busy, words < 2, !["stop", "cancel", "abort", "yes", "no"].contains(n) {
                Log.write("ignored stray speech while busy: \(text)")
                return
            }
            if !self.pushToTalk && !self.state.handsFree { self.state.micOn = false }
            self.agent.handle(text, endOfSpeech: end)
        }

        hud = HUDController(state: state, actions: HUDActions(
            toggleMic: { [weak self] in self?.toggleHandsFree() },
            stop: { [weak self] in self?.agent.stop() },
            confirm: { [weak self] yes in self?.agent.confirm(yes) },
            submitTyped: { [weak self] t in self?.endTyping(); self?.agent.handle(t) },
            cancelTyping: { [weak self] in self?.endTyping() },
            openSettings: { [weak self] in self?.settingsWindow.show() }
        ))

        hotkeys = Hotkeys()
        hotkeys.onTalkDown = { [weak self] in self?.talkDown() }
        hotkeys.onTalkUp = { [weak self] in self?.talkUp() }
        hotkeys.onType = { [weak self] in self?.beginTyping() }
        hotkeys.onConfirm = { [weak self] yes in self?.agent.confirm(yes, via: "key") }
        hotkeys.onEscapeTwice = { [weak self] in
            self?.agent.stop()
            self?.setHandsFree(false)
            self?.state.status = "Stopped"
        }
        hotkeys.install()

        // Return/Escape answer confirmations only while one is showing.
        stateWatcher = state.$confirmText.sink { [weak self] text in self?.hotkeys.captureConfirmKeys(text != nil) }
        prefsWatcher = settings.$prefs.sink { [weak self] _ in DispatchQueue.main.async { self?.configureEars(); self?.configureBridge() } }
        configureBridge()

        buildStatusItem()
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.overlay.rebuild(); self?.hud.relayout(); self?.observer.invalidate() }
        }

        if !settings.prefs.onboarded || !Permissions.allGranted || settings.key(for: settings.prefs.brain.kind) == nil && settings.prefs.brain.kind.needsKey {
            settings.prefs.onboarded = true
            Task { _ = await Ears.requestPermissions() }
            if !Permissions.accessibility { Permissions.requestAccessibility() }
            if !Permissions.screen { _ = CGRequestScreenCaptureAccess() }
            settingsWindow.show(tab: Permissions.allGranted ? .brain : .permissions)
        }
        agent.warm()
        warnAboutShortcutClashes()
        Log.write("JustDive started · brain \(settings.prefs.brain.kind.rawValue) \(settings.prefs.brain.model) · accessibility=\(AXIsProcessTrusted()) screenRecording=\(CGPreflightScreenCaptureAccess()) ears=\(settings.prefs.ears.rawValue) silence=\(settings.prefs.silenceSeconds)s")
    }

    /// Tell the user when another app already holds JustDive's shortcuts.
    func warnAboutShortcutClashes() {
        let names: [String] = hotkeys.taken.compactMap {
            switch $0 {
            case .talk: return "⌃⌥Space"
            case .type: return "⌃⌥T"
            default: return nil
            }
        }
        guard !names.isEmpty else { return }
        state.status = "\(names.joined(separator: " and ")) is used by another app — quit it, then reopen JustDive"
        state.phase = .failed
        Log.write("shortcut taken by another app: \(names)")
    }

    // MARK: MCP bridge

    var bridge: BridgeServer?

    /// Start or stop the socket other apps reach JustDive through, following Settings.
    func configureBridge() {
        if settings.prefs.mcpBridge {
            if bridge == nil {
                bridge = BridgeServer { [weak self] req in
                    await self?.handleBridge(req) ?? ["ok": false, "text": "JustDive is closing."]
                }
            }
            bridge?.start()
        } else {
            bridge?.stop()
        }
    }

    func handleBridge(_ req: [String: Any]) async -> [String: Any] {
        switch req["op"] as? String {
        case "do":
            let text = (req["request"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return ["ok": false, "text": "Empty request."] }
            if agent.isBusy { return ["ok": false, "text": "JustDive is busy with another request. Try again in a moment."] }
            Log.write("bridge request: \(text)")
            agent.strictConfirm = true
            defer { agent.strictConfirm = false }
            await agent.runAndWait(text)
            var out: [String] = []
            if !state.steps.isEmpty { out.append("Steps:\n" + state.steps.map { "- \($0)" }.joined(separator: "\n")) }
            if let a = state.answer { out.append("Answer: \(a)") }
            if !state.status.isEmpty { out.append("Status: \(state.status)") }
            if !state.timing.isEmpty { out.append("Time: \(state.timing)") }
            return ["ok": state.phase != .failed, "text": out.isEmpty ? "Done." : out.joined(separator: "\n")]
        case "look":
            let shot = req["screenshot"] as? Bool ?? false
            let obs = await observer.observe(screenshot: shot, maxEdge: 1280)
            var reply: [String: Any] = ["ok": true, "text": obs.describe()]
            if shot, let jpeg = obs.jpeg { reply["jpeg"] = jpeg.base64EncodedString() }
            return reply
        case "stop":
            agent.stop()
            return ["ok": true, "text": "Stopped."]
        default:
            return ["ok": false, "text": "Unknown request."]
        }
    }

    private var stateWatcher: Any?
    private var prefsWatcher: Any?

    func configureEars() {
        ears.engine = settings.prefs.ears
        ears.whisperURL = settings.prefs.whisperURL
        ears.silenceSeconds = settings.prefs.silenceSeconds
        state.showCaptions = settings.prefs.showCaptions
        // With the voice off, the answer must still appear somewhere.
        state.showAnswerText = settings.prefs.showCaptions || !settings.prefs.speakAnswers
        let speaker = agent.speaker
        speaker.engine = settings.prefs.voice
        speaker.openAIVoice = settings.prefs.openAIVoice
        speaker.openAIModel = settings.prefs.ttsModel
        speaker.appleVoiceID = settings.prefs.appleVoiceID
        speaker.keyProvider = { [weak self] in self?.settings.key(for: .openai) }
        ears.vocabulary = ["JustDive", "scroll down", "scroll up", "new tab", "go back", "open", "click", "search"] + catalog.names
    }

    // MARK: talking

    func talkDown() {
        talkDownAt = Date()
        agent.speaker.stop() // pressing to talk always cuts JustDive off
        agent.warm()
        if state.handsFree { return }
        pushToTalk = true
        state.micOn = true
        state.transcript = ""
        state.phase = .listening
        ears.start(handsFree: false)
    }

    func talkUp() {
        let held = Date().timeIntervalSince(talkDownAt)
        if held < 0.35 {
            // A tap toggles hands-free listening.
            pushToTalk = false
            if state.handsFree { setHandsFree(false) } else {
                ears.stop()
                setHandsFree(true)
            }
            return
        }
        guard pushToTalk else { return }
        pushToTalk = false
        state.micOn = false
        ears.finish()
    }

    func toggleHandsFree() { setHandsFree(!state.handsFree) }

    func setHandsFree(_ on: Bool) {
        state.handsFree = on
        state.micOn = on
        if on {
            ears.stop()
            ears.start(handsFree: true)
            state.status = "Listening — just talk"
            if state.phase == .idle { state.phase = .listening }
        } else {
            ears.stop()
            if state.phase == .listening { state.phase = .idle; state.status = ""; state.transcript = "" }
        }
        updateStatusIcon()
    }

    // MARK: typing

    func beginTyping() {
        state.typing = true
        hud.focusTyping()
    }

    func endTyping() {
        state.typing = false
        hud.resignTyping()
    }

    // MARK: menu bar

    /// Menu-bar apps have no visible menu, but Cmd+X/C/V/A only reach text fields
    /// through the main menu's key equivalents, so install a hidden Edit menu.
    func installEditMenu() {
        let main = NSMenu()
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }

    func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        updateStatusIcon()
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func updateStatusIcon() {
        let name = state.handsFree ? "drop.circle.fill" : "drop.circle"
        let img = NSImage(systemSymbolName: name, accessibilityDescription: "JustDive")
        img?.isTemplate = true
        statusItem?.button?.image = img
    }

    @objc func menuListen() { toggleHandsFree() }
    @objc func menuType() { beginTyping() }
    @objc func menuSettings() { settingsWindow.show() }
    @objc func menuPermissions() { settingsWindow.show(tab: .permissions) }
    @objc func menuQuit() { NSApp.terminate(nil) }
    @objc func menuDemo() { agent.demo ? endDemo() : startDemo() }

    // MARK: demo

    /// Open the practice page and let the scripted brain drive it. No API key needed.
    func startDemo() {
        guard DemoMode.openPracticePage() != nil else { state.status = "Couldn't open the practice page"; state.phase = .failed; return }
        agent.demo = true
        settingsWindow.close()
        state.phase = .idle
        state.status = "Demo on · try “\(Demo.suggestions[0])”"
        if !Permissions.accessibility { Permissions.requestAccessibility() }
        Log.write("demo started")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self, self.agent.demo else { return }
            self.agent.speaker.say("Demo mode is on. Tap Control Option Space, then say: reply to Prakash and say I'll join at three.")
        }
    }

    func endDemo() {
        agent.demo = false
        agent.stop()
        state.status = "Demo ended"
        Log.write("demo ended")
    }
    @objc func menuMode(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let m = DiveMode(rawValue: raw) { settings.prefs.mode = m }
    }
    @objc func menuPreset(_ sender: NSMenuItem) {
        guard let s = sender.representedObject as? String else { return }
        let parts = s.split(separator: "|").map(String.init)
        if let kind = ProviderKind(rawValue: parts[0]) { settings.use(kind, model: parts.count > 1 ? parts[1] : nil) }
    }
}

extension AppController: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let title = NSMenuItem(title: "JustDive — \(agent.demo ? "demo mode" : settings.prefs.brain.model)", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        menu.addItem(.separator())
        menu.addItem(withTitle: state.handsFree ? "Stop Listening" : "Start Listening (tap ⌃⌥Space)", action: #selector(menuListen), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Type a Request… (⌃⌥T)", action: #selector(menuType), keyEquivalent: "").target = self
        menu.addItem(withTitle: agent.demo ? "End Demo" : "Try the Demo (no key needed)", action: #selector(menuDemo), keyEquivalent: "").target = self
        menu.addItem(.separator())

        let modeItem = NSMenuItem(title: "Mode", action: nil, keyEquivalent: "")
        let modeMenu = NSMenu()
        for m in DiveMode.allCases {
            let i = NSMenuItem(title: m.title, action: #selector(menuMode(_:)), keyEquivalent: "")
            i.representedObject = m.rawValue
            i.state = settings.prefs.mode == m ? .on : .off
            i.target = self
            modeMenu.addItem(i)
        }
        modeItem.submenu = modeMenu
        menu.addItem(modeItem)

        let brainItem = NSMenuItem(title: "Brain", action: nil, keyEquivalent: "")
        let brainMenu = NSMenu()
        let presets: [(String, String)] = [
            ("Fast — Claude Haiku 5.5", "anthropic|claude-haiku-5-5"),
            ("Smart — Claude Sonnet 5.5", "anthropic|claude-sonnet-5-5"),
            ("Max — Claude Opus 5.5", "anthropic|claude-opus-5-5"),
            ("OpenAI", "openai"), ("Gemini", "gemini"), ("OpenRouter", "openrouter"),
            ("Private — Ollama on this Mac", "ollama"), ("Your GPU server", "custom"),
        ]
        for (label, value) in presets {
            let i = NSMenuItem(title: label, action: #selector(menuPreset(_:)), keyEquivalent: "")
            i.representedObject = value
            let parts = value.split(separator: "|").map(String.init)
            let b = settings.prefs.brain
            i.state = (b.kind.rawValue == parts[0] && (parts.count == 1 || b.model == parts[1])) ? .on : .off
            i.target = self
            brainMenu.addItem(i)
        }
        brainItem.submenu = brainMenu
        menu.addItem(brainItem)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Settings…", action: #selector(menuSettings), keyEquivalent: ",").target = self
        menu.addItem(withTitle: "Permissions…", action: #selector(menuPermissions), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit JustDive", action: #selector(menuQuit), keyEquivalent: "q").target = self
    }
}

extension Notification.Name {
    static let justDivePreviewVoice = Notification.Name("JustDivePreviewVoice")
    static let justDiveStartDemo = Notification.Name("JustDiveStartDemo")
}

/// Writes the practice page to Application Support and opens it in the default browser.
enum DemoMode {
    @discardableResult
    static func openPracticePage() -> URL? {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("JustDive", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let url = dir.appendingPathComponent("practice.html")
            try Demo.pageHTML.write(to: url, atomically: true, encoding: .utf8)
            NSWorkspace.shared.open(url)
            return url
        } catch {
            Log.write("practice page: \(error)")
            return nil
        }
    }
}
