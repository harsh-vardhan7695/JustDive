// JustDive — Copyright (c) 2026 Harsh Vardhan. MIT License (see LICENSE).
//
// The dive loop:  hear → (instant command | look → plan → act, streaming) → repeat until done.
// Actions run while the model is still writing the rest of its reply.

import AppKit
import DiveCore

@MainActor
final class DiveState: ObservableObject {
    enum Phase: Equatable { case idle, listening, thinking, acting, confirming, answered, failed }
    @Published var phase: Phase = .idle
    @Published var transcript = ""
    @Published var level: Float = 0
    @Published var status = ""
    @Published var steps: [String] = []
    @Published var answer: String?
    @Published var confirmText: String?
    @Published var timing = ""
    @Published var handsFree = false
    @Published var typing = false
    @Published var micOn = false
    /// Show what you said and what JustDive answers as text. Display only: no effect on tokens.
    @Published var showCaptions = true
    @Published var showAnswerText = true
}

@MainActor
final class Agent {
    let state: DiveState
    let settings: SettingsStore
    let observer: Observer
    let executor: Executor
    let catalog: AppCatalog
    let overlay: Overlay?
    let speaker = Speaker()

    var onStopListening: (() -> Void)?
    private var task: Task<Void, Never>?
    private var confirmation: CheckedContinuation<Bool, Never>?
    private var history: [String] = []
    private var lastWarm = Date.distantPast
    private var collapseWork: DispatchWorkItem?

    init(state: DiveState, settings: SettingsStore, observer: Observer, catalog: AppCatalog, overlay: Overlay?) {
        self.state = state
        self.settings = settings
        self.observer = observer
        self.catalog = catalog
        self.overlay = overlay
        self.executor = Executor(refs: observer.refs, catalog: catalog)
    }

    // Overrides for the command-line runner; nil means "use Settings".
    var brainOverride: BrainConfig?
    var modeOverride: DiveMode?
    var speakOverride: Bool?
    var autoConfirm: Bool?          // command line: answer confirmations without a HUD
    /// Demo mode: a scripted brain drives the practice page, so no API key is needed.
    var demo = false
    /// Requests from other apps (MCP): risky steps always wait for the user's yes, even under "Never ask".
    var strictConfirm = false

    var isBusy: Bool { [.thinking, .acting, .confirming].contains(state.phase) }

    private var gatePolicy: ConfirmPolicy { strictConfirm && prefs.confirm == .never ? .risky : prefs.confirm }

    var prefs: Preferences {
        var p = settings.prefs
        if let b = brainOverride { p.brain = b }
        if let m = modeOverride { p.mode = m }
        if let s = speakOverride { p.speakAnswers = s }
        return p
    }

    /// Run one request to completion (command-line and tests).
    func runAndWait(_ text: String) async {
        handle(text)
        await task?.value
    }

    func planner() -> Planner? {
        if demo { return DemoPlanner() }
        let b = prefs.brain
        let key = settings.key(for: b.kind)
        if b.kind.needsKey && b.kind != .custom && (key ?? "").isEmpty { return nil }
        return Planners.make(b, key: key)
    }

    /// Open the connection and warm the prompt cache while the user is still talking.
    func warm() {
        guard Date().timeIntervalSince(lastWarm) > 240, let p = planner() else { return }
        lastWarm = Date()
        Task.detached { await p.warm() }
    }

    // MARK: entry points

    func handle(_ raw: String, endOfSpeech: Date = Date()) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let n = InstantMatcher.normalize(text)

        if confirmation != nil {
            if Agent.yes.contains(n) { confirm(true, via: "voice"); return }
            if Agent.no.contains(n) { confirm(false, via: "voice"); return }
        }
        if ["stop listening", "stop listening now", "go to sleep", "mic off", "turn off the mic"].contains(n) {
            stop(); onStopListening?(); show(status: "Stopped listening"); return
        }
        if ["stop", "cancel", "never mind", "nevermind", "abort", "hold on", "wait stop", "stop it"].contains(n) {
            stop(); show(status: "Stopped"); return
        }

        // A new request redirects: whatever was running stops first.
        cancelRunning()
        speaker.stop()
        task = Task { [weak self] in
            await self?.run(text, t0: endOfSpeech)
        }
    }

    func stop() {
        cancelRunning()
        speaker.stop()
        overlay?.clear()
        state.phase = .idle
        state.confirmText = nil
    }

    /// Answer the open confirmation. `via` is "button", "voice", "key" or "timeout".
    /// For requests from other apps, a key press can only say no: Return typed into
    /// some other window must never approve a step an AI tool asked for.
    func confirm(_ yes: Bool, via: String = "button") {
        guard confirmation != nil else { return }
        if yes && via == "key" && strictConfirm {
            Log.write("confirmation: ignored Return for a request from another app; click Yes or say yes")
            return
        }
        Log.write("confirmation \(yes ? "approved" : "declined") via \(via)")
        let c = confirmation
        confirmation = nil
        state.confirmText = nil
        c?.resume(returning: yes)
    }

    private func cancelRunning() {
        task?.cancel()
        task = nil
        if confirmation != nil { confirm(false, via: "cancel") }
    }

    static let yes: Set<String> = ["yes", "yeah", "yep", "yup", "sure", "do it", "go ahead", "confirm", "ok", "okay",
                                   "send it", "yes please", "go", "approve", "allow", "correct", "please do"]
    static let no: Set<String> = ["no", "nope", "don't", "do not", "cancel", "stop", "deny", "no thanks", "not now", "wait"]

    // MARK: the loop

    private func run(_ request: String, t0: Date) async {
        collapseWork?.cancel()
        state.transcript = request
        state.answer = nil
        state.steps = []
        state.timing = ""
        state.phase = .thinking
        state.status = "Thinking"
        var clock = DiveClock(t0: t0)

        // 1) Instant commands: no model, no screenshot.
        if prefs.instantCommands {
            let browserFront = AXReader.browsers.contains(AXReader.targetApp()?.bundleIdentifier ?? "")
            let matcher = InstantMatcher(appNames: catalog.names, browserFront: browserFront)
            if let m = matcher.match(request) {
                await runInstant(m, request: request, clock: &clock)
                return
            }
        }

        // 2) Planner.
        guard let planner = planner() else {
            fail("Add your \(prefs.brain.kind.title) API key in Settings, or choose Try the Demo in the JustDive menu (no key needed).")
            return
        }
        warm()
        let cfg = prefs.brain
        let gate = SafetyGate(policy: gatePolicy)
        var steps: [Prompt.Step] = []
        var usage = Usage()
        var summary = ""
        var spoken: [String] = []

        turnLoop: for turn in 0..<cfg.maxSteps {
            if Task.isCancelled { return }
            state.status = turn == 0 ? "Looking" : "Checking"
            let obs = await observer.observe(screenshot: cfg.sendScreenshot, maxEdge: cfg.maxEdge)
            clock.mark(turn == 0 ? "seen" : "seen\(turn)")
            if Task.isCancelled { return }
            Log.write("step \(turn): app=\(obs.appName) elements=\(obs.elements.count) screenshot=\(obs.jpeg == nil ? "no" : "yes")")
            if turn == 0, obs.elements.isEmpty, obs.jpeg == nil {
                fail("I can't see your screen. macOS hasn't given JustDive Accessibility or Screen Recording. Open Settings → Permissions, remove JustDive and add it again.")
                return
            }

            let user = Prompt.user(request: request, history: history, steps: steps, observation: obs)
            let req = PlanRequest(system: Prompt.system, user: user, jpeg: obs.jpeg)
            state.status = "Thinking"

            var splitter = LineSplitter()
            var lines: [String] = []
            var results: [String] = []
            var ended = false
            var screenActions = 0
            var lastAction: Action?

            func process(_ line: String) async -> Bool {
                let action: Action?
                do { action = try Script.parse(line) } catch {
                    lines.append(line); results.append("error: not a dive script action")
                    Log.write("unparsed: \(line)")
                    return false
                }
                guard let action else { return false }
                lines.append(action.line)
                switch action {
                case .say(let s):
                    spoken.append(s)
                    state.answer = s
                    if prefs.speakAnswers { speaker.say(s) }
                    results.append("shown")
                    return false
                case .ask(let q):
                    state.answer = q
                    spoken.append(q)
                    if prefs.speakAnswers { speaker.say(q) }
                    results.append("asked")
                    summary = "asked: \(q)"
                    return true
                case .done(let s):
                    results.append("ok")
                    summary = s
                    if !s.isEmpty && state.answer == nil { state.status = s }
                    return true
                default:
                    break
                }

                state.steps.append(describe(action, obs))
                state.phase = .acting
                state.status = describe(action, obs)
                let risk = gate.judge(action, in: obs, fromModel: true)
                if case .block(let why) = risk {
                    results.append("blocked: \(why)")
                    return false
                }
                if gate.needsConfirmation(risk), case .confirm(let why) = risk {
                    if let p = target(of: action).flatMap({ obs.point(for: $0) }) { overlay?.mark(CGPoint(x: p.0, y: p.1), label: "Confirm?") }
                    let ok = await askConfirmation(why)
                    if !ok {
                        results.append("user declined")
                        summary = "stopped before: \(why)"
                        return true
                    }
                    state.phase = .acting
                }
                if Task.isCancelled { return true }
                if let p = target(of: action).flatMap({ obs.point(for: $0) }) {
                    overlay?.mark(CGPoint(x: p.0, y: p.1), label: prefs.mode == .showMe ? "would click" : nil)
                }
                if prefs.mode == .showMe {
                    results.append("shown only (dry run)")
                    screenActions += 1
                    lastAction = action
                    return false
                }
                do {
                    try await Task.sleep(nanoseconds: 45_000_000) // let the marker land first
                    let r = try await executor.run(action, in: obs)
                    results.append(r)
                    clock.markOnce("acted")
                } catch is CancellationError {
                    return true
                } catch {
                    results.append("failed: \(error)")
                    Log.write("action failed: \(action.line): \(error)")
                }
                screenActions += 1
                lastAction = action
                return false
            }

            do {
                streamLoop: for try await ev in planner.stream(req) {
                    if Task.isCancelled { return }
                    switch ev {
                    case .text(let t):
                        clock.markOnce(turn == 0 ? "firstToken" : "firstToken\(turn)")
                        for line in splitter.feed(t) {
                            if await process(line) { ended = true; break streamLoop }
                        }
                    case .usage(let u):
                        usage = usage + u
                    }
                }
                if !ended, let tail = splitter.finish() {
                    if await process(tail) { ended = true }
                }
            } catch is CancellationError {
                return
            } catch {
                if Task.isCancelled { return }
                fail(String(describing: error))
                Log.write("planner error: \(error)")
                return
            }

            steps.append(Prompt.Step(lines: lines, results: results))
            if ended || screenActions == 0 { break turnLoop }
            if prefs.mode == .showMe { summary = "Dry run: showed \(screenActions) step(s)"; break turnLoop }

            // Let the UI settle before looking again.
            var settle: UInt64 = 350_000_000
            if case .openURL = lastAction { settle = 1_100_000_000 }
            if case .openApp = lastAction { settle = 600_000_000 }
            if case .key(let k) = lastAction, k == "enter" { settle = 700_000_000 }
            try? await Task.sleep(nanoseconds: settle)
            if turn == cfg.maxSteps - 1 { summary = "Stopped after \(cfg.maxSteps) rounds" }
        }

        if Task.isCancelled { return }
        clock.mark("done")
        let cost = demo ? nil : Pricing.cost(usage, model: cfg.model)
        finish(request: request, summary: summary, spoken: spoken, clock: clock, cost: cost, usage: usage)
    }

    private func runInstant(_ m: InstantMatch, request: String, clock: inout DiveClock) async {
        state.phase = .acting
        state.status = m.label
        state.steps = [m.label]
        let gate = SafetyGate(policy: gatePolicy)
        let obs = AXReader.quickObservation()
        for action in m.actions {
            let risk = gate.judge(action, in: obs, fromModel: false)
            if case .block(let why) = risk { fail(why); return }
            if gate.needsConfirmation(risk), case .confirm(let why) = risk {
                guard await askConfirmation(why) else { show(status: "Cancelled"); return }
            }
            if prefs.mode == .showMe { continue }
            do { _ = try await executor.run(action, in: obs) }
            catch { fail(String(describing: error)); return }
            clock.markOnce("acted")
        }
        clock.mark("done")
        finish(request: request, summary: m.label, spoken: [], clock: clock, cost: nil, usage: nil)
    }

    private func askConfirmation(_ why: String) async -> Bool {
        if let auto = autoConfirm {
            Log.write("confirmation \(auto ? "auto-approved" : "auto-declined"): \(why)")
            state.steps.append("Confirm: \(why) → \(auto ? "yes" : "no")")
            return auto
        }
        state.phase = .confirming
        state.confirmText = why
        state.status = why
        if prefs.speakAnswers { speaker.say("Should I \(why.prefix(1).lowercased() + why.dropFirst())?") }
        let timeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            await MainActor.run { if self?.confirmation != nil { self?.confirm(false, via: "timeout") } }
        }
        let ok = await withCheckedContinuation { c in confirmation = c }
        timeout.cancel()
        overlay?.clear()
        return ok
    }

    private func finish(request: String, summary: String, spoken: [String], clock: DiveClock, cost: Double?, usage: Usage?) {
        var t = clock.summary
        if let cost { t += String(format: " · $%.4f", cost) }
        state.timing = t
        state.phase = state.answer != nil ? .answered : .idle
        state.status = state.answer == nil ? (summary.isEmpty ? "Done" : summary) : ""
        var h = "\(request) → \(summary.isEmpty ? (state.steps.last ?? "done") : summary)"
        if let said = spoken.last { h += " (said: \(said.prefix(120)))" }
        history.append(h)
        if history.count > 12 { history.removeFirst(history.count - 12) }
        Log.write("request=\"\(request)\" \(clock.detail) steps=\(state.steps.count) tokens_in=\(usage?.input ?? 0) cached=\(usage?.cacheRead ?? 0) out=\(usage?.output ?? 0) cost=\(cost.map { String(format: "%.5f", $0) } ?? "-")")
        scheduleCollapse(after: state.answer != nil ? 9 : 3.5)
    }

    private func fail(_ message: String) {
        state.phase = .failed
        state.status = message
        state.answer = nil
        scheduleCollapse(after: 7)
    }

    private func show(status: String) {
        state.status = status
        state.phase = .idle
        scheduleCollapse(after: 2)
    }

    private func scheduleCollapse(after seconds: Double) {
        collapseWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.task == nil || self.state.phase == .idle || self.state.phase == .answered || self.state.phase == .failed else { return }
            if self.state.phase != .listening && self.state.phase != .thinking && self.state.phase != .acting && self.state.phase != .confirming {
                self.state.phase = .idle
                self.state.answer = nil
                self.state.steps = []
                self.state.status = ""
                self.state.transcript = ""
            }
        }
        collapseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    // MARK: helpers

    private func target(of a: Action) -> Target? {
        switch a {
        case .click(let t), .doubleClick(let t), .rightClick(let t), .hover(let t): return t
        case .type(let t, _): return t
        case .scroll(_, _, let t): return t
        case .drag(let t, _): return t
        default: return nil
        }
    }

    private func describe(_ a: Action, _ obs: Observation) -> String {
        func name(_ t: Target) -> String {
            if case .element(let id) = t, let e = obs.element(id) {
                let l = e.label.isEmpty ? e.role : e.label
                return "“\(l.prefix(40))”"
            }
            if let e = obs.elementAt(t), !e.label.isEmpty { return "“\(e.label.prefix(40))”" }
            return "a spot on screen"
        }
        switch a {
        case .click(let t): return "Click \(name(t))"
        case .doubleClick(let t): return "Double-click \(name(t))"
        case .rightClick(let t): return "Right-click \(name(t))"
        case .hover(let t): return "Point at \(name(t))"
        case .type(_, let s): return "Type “\(s.prefix(40))\(s.count > 40 ? "…" : "")”"
        case .key(let k): return "Press \(k)"
        case .scroll(let d, _, _): return "Scroll \(d.rawValue)"
        case .drag: return "Drag"
        case .openApp(let n): return "Open \(n)"
        case .openURL(let u): return "Go to \(URL(string: u)?.host ?? u)"
        case .wait: return "Wait"
        case .say, .ask, .done: return ""
        }
    }
}

/// Latency marks relative to the end of speech.
struct DiveClock {
    let t0: Date
    private(set) var marks: [(String, Double)] = []
    init(t0: Date) { self.t0 = t0 }
    mutating func mark(_ name: String) { marks.append((name, Date().timeIntervalSince(t0))) }
    mutating func markOnce(_ name: String) { if !marks.contains(where: { $0.0 == name }) { mark(name) } }
    func value(_ name: String) -> Double? { marks.first { $0.0 == name }?.1 }
    var summary: String {
        var parts: [String] = []
        if let a = value("acted") { parts.append(String(format: "first action %.2fs", a)) }
        if let d = value("done") { parts.append(String(format: "done %.2fs", d)) }
        return parts.joined(separator: " · ")
    }
    var detail: String { marks.map { String(format: "%@=%.3f", $0.0, $0.1) }.joined(separator: " ") }
}
