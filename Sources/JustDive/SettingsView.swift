// JustDive — Copyright (c) 2026 Harsh Vardhan. MIT License (see LICENSE).

import AppKit
import Combine
import SwiftUI
import AVFoundation
import Speech
import DiveCore

@MainActor
final class SettingsWindow {
    private var window: NSWindow?
    let store: SettingsStore

    init(store: SettingsStore) { self.store = store }

    func show(tab: SettingsTab = .brain) {
        if window == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 520),
                             styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            w.title = "JustDive Settings"
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        window?.contentView = NSHostingView(rootView: SettingsView(store: store, initialTab: tab))
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func close() { window?.orderOut(nil) }
}

enum SettingsTab: Hashable { case brain, listening, behavior, permissions, about }

final class TabSelection: ObservableObject { @Published var tab: SettingsTab = .brain }

struct SettingsView: View {
    @ObservedObject var store: SettingsStore
    @StateObject private var selection = TabSelection()
    let initialTab: SettingsTab

    var body: some View {
        TabView(selection: $selection.tab) {
            BrainTab(store: store).tabItem { Label("Brain", systemImage: "sparkles") }.tag(SettingsTab.brain)
            ListeningTab(store: store).tabItem { Label("Listening", systemImage: "waveform") }.tag(SettingsTab.listening)
            BehaviorTab(store: store).tabItem { Label("Behavior", systemImage: "hand.raised") }.tag(SettingsTab.behavior)
            PermissionsTab().tabItem { Label("Permissions", systemImage: "lock.shield") }.tag(SettingsTab.permissions)
            AboutTab().tabItem { Label("About", systemImage: "info.circle") }.tag(SettingsTab.about)
        }
        .padding(18)
        .frame(width: 620, height: 520)
        .onAppear { selection.tab = initialTab }
    }
}

// MARK: Brain

final class BrainUI: ObservableObject {
    @Published var keyDraft = ""
    @Published var testResult = ""
    @Published var testing = false
}

struct BrainTab: View {
    @ObservedObject var store: SettingsStore
    @StateObject private var ui = BrainUI()

    var b: Binding<BrainConfig> { $store.prefs.brain }

    var body: some View {
        Form {
            Section {
                Picker("Provider", selection: Binding(get: { store.prefs.brain.kind }, set: { store.use($0); ui.keyDraft = "" })) {
                    ForEach(ProviderKind.allCases) { Text($0.title).tag($0) }
                }
                HStack {
                    TextField("Model", text: b.model)
                    Menu("Suggested") {
                        ForEach(store.prefs.brain.kind.suggestedModels, id: \.self) { m in
                            Button(m) { store.prefs.brain.model = m }
                        }
                    }.fixedSize()
                }
                if store.prefs.brain.kind.needsKey {
                    HStack {
                        SecureField(store.key(for: store.prefs.brain.kind) == nil ? "API key" : "API key saved — paste to replace", text: $ui.keyDraft)
                        Button("Paste") {
                            ui.keyDraft = (NSPasteboard.general.string(forType: .string) ?? "")
                                .trimmingCharacters(in: .whitespacesAndNewlines)
                        }
                        Button("Save") {
                            store.setKey(ui.keyDraft.trimmingCharacters(in: .whitespacesAndNewlines), for: store.prefs.brain.kind)
                            ui.keyDraft = ""
                        }
                        .disabled(ui.keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    Text("Stored in your macOS Keychain. Screenshots and the request go only to the provider you pick.")
                        .font(.caption).foregroundStyle(.secondary)
                    if store.key(for: store.prefs.brain.kind) == nil {
                        HStack {
                            Text("No key yet? See it work first on a practice page.").font(.caption)
                            Spacer()
                            Button("Try the Demo") { NotificationCenter.default.post(name: .justDiveStartDemo, object: nil) }
                        }
                    }
                }
                if [.ollama, .custom, .openrouter, .gemini, .openai].contains(store.prefs.brain.kind) {
                    TextField("Base URL", text: b.baseURL)
                }
            } header: { Text("Model") }

            Section {
                Picker("Speed", selection: b.effort) {
                    Text("Fastest").tag(Effort.low)
                    Text("Balanced").tag(Effort.medium)
                    Text("Careful").tag(Effort.high)
                }.pickerStyle(.segmented)
                Toggle("Think before acting (smarter on hard tasks, slower)", isOn: b.thinking)
                Picker("What it sees", selection: Binding(get: { store.prefs.brain.sendScreenshot ? store.prefs.brain.maxEdge : 0 },
                                                          set: { v in
                                                              store.prefs.brain.sendScreenshot = v > 0
                                                              if v > 0 { store.prefs.brain.maxEdge = v }
                                                          })) {
                    Text("Controls only (fastest)").tag(0)
                    Text("Screen, light (1024 px)").tag(1024)
                    Text("Screen, standard (1280 px)").tag(1280)
                    Text("Screen, sharp (1600 px)").tag(1600)
                }
                Stepper("Max look-act rounds: \(store.prefs.brain.maxSteps)", value: b.maxSteps, in: 1...30)
            } header: { Text("Speed and accuracy") }

            Section {
                HStack {
                    Button(ui.testing ? "Testing…" : "Test connection") { Task { await test() } }.disabled(ui.testing)
                    Text(ui.testResult).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                }
                HStack(spacing: 8) {
                    Text("Presets:").foregroundStyle(.secondary)
                    Button("Fast · Haiku") { store.use(.anthropic, model: "claude-haiku-5-5"); store.prefs.brain.effort = .low; store.prefs.brain.thinking = false }
                    Button("Smart · Sonnet") { store.use(.anthropic, model: "claude-sonnet-5-5"); store.prefs.brain.effort = .low }
                    Button("Max · Opus") { store.use(.anthropic, model: "claude-opus-5-5"); store.prefs.brain.effort = .low }
                    Button("Private · Local") { store.use(.ollama) }
                }.font(.callout)
            }
        }
        .formStyle(.grouped)
    }

    func test() async {
        ui.testing = true
        defer { ui.testing = false }
        let cfg = store.prefs.brain
        let planner = Planners.make(cfg, key: store.key(for: cfg.kind))
        let start = Date()
        var text = ""
        var first: Double?
        do {
            for try await ev in planner.stream(PlanRequest(system: Prompt.system, user: "Request: say hi\nCurrent screen:\nApp: Test\nWrite the dive script.", jpeg: nil)) {
                if case .text(let t) = ev { if first == nil { first = Date().timeIntervalSince(start) }; text += t }
            }
            let total = Date().timeIntervalSince(start)
            ui.testResult = String(format: "OK · first token %.2fs · total %.2fs · “%@”", first ?? total, total, String(text.prefix(40)).replacingOccurrences(of: "\n", with: " "))
        } catch {
            ui.testResult = "Failed: \(error)"
        }
    }
}

// MARK: Listening

struct ListeningTab: View {
    @ObservedObject var store: SettingsStore
    var body: some View {
        Form {
            Section {
                Picker("Speech engine", selection: $store.prefs.ears) {
                    Text("Apple, on this Mac (streaming, free)").tag(EarsEngine.apple)
                    Text("Whisper server on this Mac").tag(EarsEngine.whisper)
                }
                if store.prefs.ears == .whisper {
                    TextField("Whisper endpoint", text: $store.prefs.whisperURL)
                    Text("A whisper.cpp server, e.g. whisper-server -m ggml-small.bin --port 8178").font(.caption).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading) {
                    Slider(value: $store.prefs.silenceSeconds, in: 0.4...1.6, step: 0.05) {
                        Text("Pause that ends a request")
                    }
                    Text(String(format: "%.2f s — shorter feels snappier, longer lets you pause mid-sentence", store.prefs.silenceSeconds))
                        .font(.caption).foregroundStyle(.secondary)
                }
            } header: { Text("Listening") }
            Section {
                Toggle("Speak answers aloud", isOn: $store.prefs.speakAnswers)
                Toggle("Show captions (what you say and what JustDive answers)", isOn: $store.prefs.showCaptions)
                Text("Display only — captions are never sent to the model, so this doesn't change token use. With the voice off, answers are always shown.")
                    .font(.caption).foregroundStyle(.secondary)
                Picker("Voice", selection: $store.prefs.voice) {
                    ForEach(VoiceEngine.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                if store.prefs.voice == .openai {
                    Picker("Speaker", selection: $store.prefs.openAIVoice) {
                        ForEach(Speaker.openAIVoices, id: \.self) { Text($0.capitalized).tag($0) }
                    }
                    TextField("Speech model", text: $store.prefs.ttsModel)
                    Text(store.key(for: .openai) == nil
                         ? "Add your OpenAI key on the Brain tab (provider OpenAI) — until then the Apple voice is used."
                         : "Streams natural speech from OpenAI, billed to your OpenAI key. Falls back to the Apple voice if it fails.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Picker("Apple voice", selection: Binding(get: { store.prefs.appleVoiceID ?? "" },
                                                             set: { store.prefs.appleVoiceID = $0.isEmpty ? nil : $0 })) {
                        Text("Best installed").tag("")
                        ForEach(Speaker.appleVoices(), id: \.identifier) { Text(Speaker.label($0)).tag($0.identifier) }
                    }
                    Text("For a much better free voice: System Settings → Accessibility → Spoken Content → System voice → Manage Voices, and download a Premium voice.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button("Play a sample") { NotificationCenter.default.post(name: .justDivePreviewVoice, object: nil) }
                Text("Start talking while JustDive speaks and it stops to listen (hands-free mode).")
                    .font(.caption).foregroundStyle(.secondary)
            } header: { Text("JustDive's voice") }
            Section {
                LabeledContent("Hold to talk", value: "⌃⌥Space (hold, speak, release)")
                LabeledContent("Hands-free on/off", value: "Tap ⌃⌥Space, or click the orb")
                LabeledContent("Type a request", value: "⌃⌥T")
                LabeledContent("Stop everything", value: "Esc Esc, or say “stop”")
            } header: { Text("Shortcuts") }
        }.formStyle(.grouped)
    }
}

// MARK: Behavior

struct BehaviorTab: View {
    @ObservedObject var store: SettingsStore
    var body: some View {
        Form {
            Section {
                Picker("Mode", selection: $store.prefs.mode) {
                    ForEach(DiveMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented)
                Text(store.prefs.mode == .act ? "JustDive clicks and types for you." : "JustDive shows where it would act and changes nothing.")
                    .font(.caption).foregroundStyle(.secondary)
                Picker("Ask before", selection: $store.prefs.confirm) {
                    Text("Risky actions (send, delete, buy…)").tag(ConfirmPolicy.risky)
                    Text("Every action the model plans").tag(ConfirmPolicy.every)
                    Text("Never ask").tag(ConfirmPolicy.never)
                }
                Text("Typing into password fields is always blocked for the model.").font(.caption).foregroundStyle(.secondary)
                Toggle("Instant commands (scroll, tabs, open apps and sites without a model)", isOn: $store.prefs.instantCommands)
            }
            Section {
                Toggle("Let AI tools use JustDive (MCP)", isOn: $store.prefs.mcpBridge)
                Text("Claude Code, Cursor and other MCP clients can then ask JustDive to look at your screen and act. You see every request in the JustDive bar, and anything risky still waits for your yes, even under \"Never ask\". Only apps running as you can connect.")
                    .font(.caption).foregroundStyle(.secondary)
                if store.prefs.mcpBridge {
                    HStack {
                        Text(MCPSetup.command).font(.system(.caption, design: .monospaced)).textSelection(.enabled).lineLimit(2)
                        Spacer()
                        Button("Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(MCPSetup.command, forType: .string)
                        }
                    }
                }
            } header: { Text("Other apps") }
        }.formStyle(.grouped)
    }
}

// MARK: Permissions

final class Ticker: ObservableObject { @Published var tick = 0 }

struct PermissionsTab: View {
    @StateObject private var ticker = Ticker()
    let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section {
                row("Accessibility", "Read controls and click/type for you", Permissions.accessibility) {
                    Permissions.requestAccessibility()
                }
                row("Screen Recording", "See the screen", Permissions.screen) {
                    Permissions.requestScreen()
                }
                row("Microphone", "Hear you", Permissions.microphone) {
                    Task { _ = await Ears.requestPermissions() }
                }
                row("Speech Recognition", "On-device transcription", Permissions.speech) {
                    Task { _ = await Ears.requestPermissions() }
                }
            } footer: {
                Text("After granting Screen Recording, quit and reopen JustDive.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .id(ticker.tick)
        .onReceive(timer) { _ in ticker.tick += 1 }
    }

    func row(_ title: String, _ why: String, _ granted: Bool, action: @escaping () -> Void) -> some View {
        HStack {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle")
                .foregroundStyle(granted ? .green : .orange)
            VStack(alignment: .leading) {
                Text(title)
                Text(why).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if !granted { Button("Grant…", action: action) }
        }
    }
}

enum Permissions {
    static var accessibility: Bool { AXIsProcessTrusted() }
    static var screen: Bool { CGPreflightScreenCaptureAccess() }
    static var microphone: Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }
    static var speech: Bool { SFSpeechRecognizer.authorizationStatus() == .authorized }
    static var allGranted: Bool { accessibility && screen && microphone && speech }

    static func requestAccessibility() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(opts) {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
        }
    }

    static func requestScreen() {
        if !CGRequestScreenCaptureAccess() {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!)
        }
    }
}

// MARK: About

struct AboutTab: View {
    var body: some View {
        VStack(spacing: 12) {
            DepthOrb(level: 0.3, phase: .idle, micOn: true).frame(width: 64, height: 64)
            Text("JustDive").font(.system(size: 26, weight: .bold, design: .rounded))
            Text("Talk to your Mac. It does the clicking.").foregroundStyle(.secondary)
            Text("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev")").font(.caption)
            Text("© 2026 Harsh Vardhan · MIT License · Open source").font(.caption).foregroundStyle(.secondary)
            Button("Open activity log") { NSWorkspace.shared.activateFileViewerSelecting([Log.url]) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

enum MCPSetup {
    /// The command that adds JustDive to Claude Code; other clients take the same path and `--mcp`.
    static var command: String {
        let exe = Bundle.main.executablePath ?? "/Applications/JustDive.app/Contents/MacOS/JustDive"
        return "claude mcp add justdive -- \"\(exe)\" --mcp"
    }
}
