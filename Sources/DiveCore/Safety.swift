// JustDive — Copyright (c) 2026 Harsh Vardhan. MIT License (see LICENSE).
//
// The safety gate: decides, locally and instantly, whether an action needs a
// human "yes" before it runs. No model call — rules only, so it adds no latency.

import Foundation

public enum Risk: Equatable, Sendable {
    case safe
    case confirm(String)   // reason shown to the user
    case block(String)     // never run, even with confirmation
}

public enum ConfirmPolicy: String, CaseIterable, Sendable, Codable {
    case risky      // ask before risky actions (default)
    case every      // ask before every model-planned action
    case never      // never ask (blocked actions still blocked)
}

public struct SafetyGate: Sendable {
    public var policy: ConfirmPolicy
    public init(policy: ConfirmPolicy = .risky) { self.policy = policy }

    static let riskyWords: [String] = [
        "send", "delete", "remove", "erase", "discard", "trash", "empty trash", "destroy",
        "purchase", "buy", "pay", "checkout", "check out", "place order", "order now", "subscribe",
        "unsubscribe", "transfer", "withdraw", "confirm payment", "submit", "post", "publish", "tweet",
        "reply all", "forward", "share", "invite", "sign out", "log out", "logout", "deactivate",
        "uninstall", "format", "reset", "factory", "revoke", "merge", "deploy", "approve", "accept",
        "decline", "cancel subscription", "close account", "book now", "reserve",
    ]

    static let riskyKeys: Set<String> = [
        "cmd+delete", "cmd+backspace", "cmd+shift+delete", "cmd+alt+delete", "cmd+q", "cmd+alt+esc",
        "cmd+shift+q", "ctrl+cmd+q", "cmd+alt+shift+esc",
    ]

    static let dangerousShell: [String] = [
        "rm -rf", "rm -r ", "sudo ", "mkfs", "dd if=", ":(){", "chmod -r 777", "> /dev/", "diskutil erase",
        "git push --force", "git push -f", "drop table", "drop database", "shutdown", "reboot", "curl | sh", "| sh", "| bash",
    ]

    static let terminals: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.mitchellh.ghostty",
        "net.kovidgoyal.kitty", "io.alacritty", "com.github.wez.wezterm",
    ]

    /// Judge one action against what is on screen now.
    /// `fromModel` is false for instant commands the user spoke directly.
    public func judge(_ action: Action, in obs: Observation?, fromModel: Bool = true) -> Risk {
        switch action {
        case .say, .ask, .done, .wait, .hover:
            return .safe
        case .scroll:
            return .safe
        default:
            break
        }

        // Typing into a password field or a dangerous shell command.
        if case .type(let target, let text) = action {
            let lower = text.lowercased()
            if let obs, obs.bundleID.isEmpty == false, SafetyGate.terminals.contains(obs.bundleID) {
                if SafetyGate.dangerousShell.contains(where: { lower.contains($0) }) {
                    return .confirm("Run a destructive shell command: \(text.prefix(60))")
                }
            }
            let field = target.flatMap { obs?.elementAt($0) } ?? obs?.elements.first(where: { $0.focused })
            if field?.secure == true {
                return fromModel ? .block("The planner tried to type into a password field.") : .confirm("Type into a password field")
            }
            if looksLikeSecret(text) {
                return .confirm("Type something that looks like a card number or secret")
            }
            if text.contains("\n"), let obs, SafetyGate.terminals.contains(obs.bundleID) {
                return .confirm("Run a command in the terminal")
            }
        }

        if case .key(let k) = action {
            let key = k.lowercased()
            if SafetyGate.riskyKeys.contains(key) { return .confirm("Press \(key)") }
            if (key == "enter" || key == "return"), let obs, SafetyGate.terminals.contains(obs.bundleID) {
                return .confirm("Run the command in the terminal")
            }
            if key == "cmd+enter" || key == "cmd+return" { return .confirm("Press \(key) (often sends or submits)") }
        }

        // Clicking something labeled with a consequential verb.
        switch action {
        case .click(let t), .doubleClick(let t), .rightClick(let t):
            if let e = obs?.elementAt(t) {
                let label = e.label.lowercased()
                if let word = SafetyGate.riskyWords.first(where: { SafetyGate.containsWord(label, $0) }) {
                    return .confirm("Click “\(e.label.prefix(50))” (\(word))")
                }
            }
        default:
            break
        }

        if policy == .every && fromModel && action.touchesScreen {
            return .confirm(action.line)
        }
        return .safe
    }

    /// Apply the policy: risky-but-allowed actions skip confirmation under `.never`.
    public func needsConfirmation(_ risk: Risk) -> Bool {
        if case .confirm = risk { return policy != .never }
        return false
    }

    static func containsWord(_ haystack: String, _ word: String) -> Bool {
        let pattern = "(^|[^a-z])" + NSRegularExpression.escapedPattern(for: word) + "($|[^a-z])"
        return haystack.range(of: pattern, options: .regularExpression) != nil
    }

    func looksLikeSecret(_ text: String) -> Bool {
        let digits = text.filter(\.isNumber)
        let compact = text.replacingOccurrences(of: " ", with: "").replacingOccurrences(of: "-", with: "")
        if digits.count >= 13 && digits.count <= 19 && compact.allSatisfy(\.isNumber) { return luhn(digits) }
        if text.hasPrefix("sk-") || text.hasPrefix("ghp_") || text.hasPrefix("AKIA") { return true }
        return false
    }

    func luhn(_ digits: String) -> Bool {
        var sum = 0
        for (i, c) in digits.reversed().enumerated() {
            guard var d = c.wholeNumberValue else { return false }
            if i % 2 == 1 { d *= 2; if d > 9 { d -= 9 } }
            sum += d
        }
        return sum % 10 == 0
    }
}
