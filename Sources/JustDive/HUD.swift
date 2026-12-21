// JustDive — Copyright (c) 2026 Harsh Vardhan. MIT License (see LICENSE).
//
// The Dive bar: a small floating capsule at the bottom of the screen that grows
// to show what you said, what JustDive is doing, answers and confirmations.

import AppKit
import SwiftUI
import Combine

final class HUDPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class HUDController {
    let panel: HUDPanel
    let state: DiveState
    private var host: NSHostingView<HUDView>!
    private var bag = Set<AnyCancellable>()

    init(state: DiveState, actions: HUDActions) {
        self.state = state
        panel = HUDPanel(contentRect: NSRect(x: 0, y: 0, width: 300, height: 52),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isMovableByWindowBackground = true
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.sharingType = .none
        host = NSHostingView(rootView: HUDView(state: state, actions: actions))
        host.wantsLayer = true
        panel.contentView = host
        panel.orderFrontRegardless()
        relayout()

        state.objectWillChange
            .receive(on: RunLoop.main)
            .debounce(for: .milliseconds(10), scheduler: RunLoop.main)
            .sink { [weak self] in self?.relayout() }
            .store(in: &bag)
    }

    func relayout() {
        let size = host.fittingSize
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return }
        let vf = screen.visibleFrame
        let w = max(size.width, 120), h = max(size.height, 40)
        let frame = NSRect(x: vf.midX - w / 2, y: vf.minY + 18, width: w, height: h)
        panel.setFrame(frame, display: true, animate: false)
    }

    func focusTyping() {
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        // SwiftUI builds the field on the next pass; then hand it the keyboard.
        for delay in [0.03, 0.12, 0.3] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.state.typing else { return }
                self.panel.makeKey()
                if let field = HUDController.findTextField(in: self.host), self.panel.firstResponder !== field.currentEditor() {
                    self.panel.makeFirstResponder(field)
                }
            }
        }
    }

    static func findTextField(in view: NSView) -> NSTextField? {
        if let f = view as? NSTextField, f.isEditable { return f }
        for sub in view.subviews { if let f = findTextField(in: sub) { return f } }
        return nil
    }

    func resignTyping() {
        panel.resignKey()
        AppTracker.shared.lastOther?.activate()
    }
}

struct HUDActions {
    var toggleMic: () -> Void
    var stop: () -> Void
    var confirm: (Bool) -> Void
    var submitTyped: (String) -> Void
    var cancelTyping: () -> Void
    var openSettings: () -> Void
}

// MARK: - Palette

enum Dive {
    static let deep = Color(red: 0.03, green: 0.07, blue: 0.13)
    static let mid = Color(red: 0.05, green: 0.16, blue: 0.26)
    static let teal = Color(red: 0.15, green: 0.88, blue: 0.95)
    static let aqua = Color(red: 0.38, green: 0.62, blue: 1.0)
    static let coral = Color(red: 1.0, green: 0.45, blue: 0.40)
    static let sun = Color(red: 1.0, green: 0.80, blue: 0.35)
}

// MARK: - Views

final class Draft: ObservableObject { @Published var text = "" }

struct HUDView: View {
    @ObservedObject var state: DiveState
    let actions: HUDActions
    @StateObject private var draft = Draft()
    @FocusState private var fieldFocused: Bool

    var expanded: Bool {
        state.phase != .idle || state.typing || !state.transcript.isEmpty || state.micOn && !state.status.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if state.typing {
                typingRow
            } else {
                headerRow
                if !state.steps.isEmpty && (state.phase == .acting || state.phase == .thinking || state.phase == .confirming) {
                    stepsList
                }
                if state.showAnswerText, let answer = state.answer, state.phase == .answered || state.phase == .acting || state.phase == .thinking {
                    Text(answer)
                        .font(.system(size: 14, weight: .regular))
                        .foregroundStyle(.white)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: 460, alignment: .leading)
                        .textSelection(.enabled)
                }
                if state.phase == .confirming, let why = state.confirmText {
                    confirmRow(why)
                }
                if !state.timing.isEmpty && (state.phase == .idle || state.phase == .answered) && expanded {
                    Text(state.timing).font(.system(size: 10, design: .monospaced)).foregroundStyle(Dive.teal.opacity(0.7))
                }
            }
        }
        .padding(.horizontal, expanded ? 14 : 8)
        .padding(.vertical, expanded ? 10 : 6)
        .background(
            RoundedRectangle(cornerRadius: expanded ? 18 : 24, style: .continuous)
                .fill(LinearGradient(colors: [Dive.mid.opacity(0.96), Dive.deep.opacity(0.97)], startPoint: .top, endPoint: .bottom))
                .overlay(RoundedRectangle(cornerRadius: expanded ? 18 : 24, style: .continuous)
                    .strokeBorder(borderColor.opacity(0.55), lineWidth: 1))
                .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
        )
        .padding(10)
        .fixedSize()
        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: state.phase)
    }

    var borderColor: Color {
        switch state.phase {
        case .failed: return Dive.coral
        case .confirming: return Dive.sun
        case .listening: return Dive.teal
        default: return Dive.aqua.opacity(0.6)
        }
    }

    var headerRow: some View {
        HStack(spacing: 10) {
            Button(action: actions.toggleMic) {
                DepthOrb(level: CGFloat(state.level), phase: state.phase, micOn: state.micOn)
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(.plain)
            .help(state.micOn ? "Stop listening" : "Start listening (⌃⌥Space)")

            VStack(alignment: .leading, spacing: 2) {
                if state.showCaptions, !state.transcript.isEmpty {
                    Text(state.transcript)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(3)
                        .frame(maxWidth: 420, alignment: .leading)
                }
                if !statusLine.isEmpty {
                    Text(statusLine)
                        .font(.system(size: 12, weight: .regular))
                        .foregroundStyle(statusColor)
                        .lineLimit(3)
                        .frame(maxWidth: 420, alignment: .leading)
                }
            }
            if expanded {
                Spacer(minLength: 4)
                if state.phase == .thinking || state.phase == .acting || state.phase == .confirming {
                    Button(action: actions.stop) {
                        Image(systemName: "stop.fill").font(.system(size: 11, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(Dive.coral.opacity(0.85)))
                    }
                    .buttonStyle(.plain)
                    .help("Stop (Esc Esc)")
                }
            } else {
                Text(state.micOn ? "Listening" : "⌃⌥Space")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(Dive.teal.opacity(0.85))
                    .padding(.trailing, 6)
            }
        }
    }

    var statusLine: String {
        switch state.phase {
        case .listening: return state.transcript.isEmpty || !state.showCaptions ? "Listening…" : ""
        case .idle: return state.status
        default: return state.status
        }
    }

    var statusColor: Color {
        switch state.phase {
        case .failed: return Dive.coral
        case .confirming: return Dive.sun
        default: return Dive.teal.opacity(0.9)
        }
    }

    var stepsList: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(state.steps.suffix(4).enumerated()), id: \.offset) { i, s in
                HStack(spacing: 6) {
                    Circle().fill(i == min(3, state.steps.count - 1) ? Dive.teal : Dive.aqua.opacity(0.5)).frame(width: 5, height: 5)
                    Text(s).font(.system(size: 12)).foregroundStyle(.white.opacity(0.82)).lineLimit(1)
                }
            }
        }
        .padding(.leading, 40)
        .frame(maxWidth: 460, alignment: .leading)
    }

    func confirmRow(_ why: String) -> some View {
        HStack(spacing: 8) {
            Spacer()
            Button { actions.confirm(false) } label: {
                Text("Cancel  ⎋").font(.system(size: 12, weight: .semibold)).padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Capsule().fill(Color.white.opacity(0.12))).foregroundStyle(.white)
            }.buttonStyle(.plain)
            Button { actions.confirm(true) } label: {
                Text("Do it  ⏎").font(.system(size: 12, weight: .bold)).padding(.horizontal, 14).padding(.vertical, 6)
                    .background(Capsule().fill(Dive.sun)).foregroundStyle(Dive.deep)
            }.buttonStyle(.plain)
        }
        .frame(maxWidth: 460)
    }

    var typingRow: some View {
        HStack(spacing: 10) {
            DepthOrb(level: 0, phase: .thinking, micOn: false).frame(width: 26, height: 26)
            TextField("Tell JustDive what to do…", text: $draft.text)
                .textFieldStyle(.plain)
                .font(.system(size: 15))
                .foregroundStyle(.white)
                .frame(width: 400)
                .focused($fieldFocused)
                .onSubmit {
                    let t = draft.text
                    draft.text = ""
                    actions.submitTyped(t)
                }
                .onExitCommand { draft.text = ""; actions.cancelTyping() }
                .onAppear { DispatchQueue.main.async { fieldFocused = true } }
        }
    }
}

/// The JustDive orb: a sphere of water whose ripples follow your voice.
struct DepthOrb: View {
    var level: CGFloat
    var phase: DiveState.Phase
    var micOn: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !(micOn || busy))) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            Canvas { gc, size in
                let c = CGPoint(x: size.width / 2, y: size.height / 2)
                let r = min(size.width, size.height) / 2 - 1
                let base = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
                gc.fill(base, with: .radialGradient(Gradient(colors: colors), center: CGPoint(x: c.x - r * 0.3, y: c.y - r * 0.35), startRadius: 1, endRadius: r * 1.4))
                // Water line rises with voice level.
                let amp = micOn ? max(1.2, level * r * 0.9) : (busy ? 1.6 : 0.6)
                let waterY = c.y + r * (micOn ? 0.15 - level * 0.4 : 0.2)
                var wave = Path()
                wave.move(to: CGPoint(x: c.x - r, y: c.y + r))
                for i in 0...24 {
                    let x = c.x - r + CGFloat(i) / 24 * r * 2
                    let y = waterY + sin(CGFloat(i) / 24 * .pi * 3 + CGFloat(t * (busy ? 5 : 3))) * amp
                    wave.addLine(to: CGPoint(x: x, y: y))
                }
                wave.addLine(to: CGPoint(x: c.x + r, y: c.y + r))
                wave.closeSubpath()
                gc.clip(to: base)
                gc.fill(wave, with: .color(.white.opacity(micOn ? 0.35 : 0.18)))
                gc.stroke(base, with: .color(.white.opacity(0.35)), lineWidth: 1)
            }
        }
    }

    var busy: Bool { phase == .thinking || phase == .acting }

    var colors: [Color] {
        switch phase {
        case .failed: return [Dive.coral, Color(red: 0.5, green: 0.1, blue: 0.15)]
        case .confirming: return [Dive.sun, Color(red: 0.6, green: 0.35, blue: 0.05)]
        default: return micOn ? [Dive.teal, Color(red: 0.02, green: 0.35, blue: 0.55)] : [Dive.aqua, Color(red: 0.08, green: 0.15, blue: 0.40)]
        }
    }
}
