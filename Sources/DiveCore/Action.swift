// JustDive — Copyright (c) 2026 Harsh Vardhan. MIT License (see LICENSE).
//
// The "dive script": a tiny line-oriented action language the planner writes.
// One action per line, so each line can run the moment it finishes streaming.

import Foundation

/// Where an action lands: an element from the observation table, or a point in
/// screenshot pixel space.
public enum Target: Equatable, Sendable {
    case element(Int)
    case point(Double, Double)
}

public enum ScrollDirection: String, Equatable, Sendable {
    case up, down, left, right
}

public enum Action: Equatable, Sendable {
    case click(Target)
    case doubleClick(Target)
    case rightClick(Target)
    case hover(Target)
    case type(Target?, String)
    case key(String)                       // e.g. "cmd+l", "enter"
    case scroll(ScrollDirection, Int, Target?)
    case drag(Target, Target)
    case openApp(String)
    case openURL(String)
    case wait(Double)
    case say(String)                       // answer / narration for the user
    case ask(String)                       // need the user's input; ends the task
    case done(String)                      // task finished; ends the task

    /// True when the action changes something on screen.
    public var touchesScreen: Bool {
        switch self {
        case .say, .ask, .done, .wait: return false
        default: return true
        }
    }

    public var endsTask: Bool {
        switch self {
        case .ask, .done: return true
        default: return false
        }
    }

    /// The canonical script line, used for history and logs.
    public var line: String {
        func t(_ t: Target) -> String {
            switch t {
            case .element(let id): return "\(id)"
            case .point(let x, let y): return "\(Int(x)) \(Int(y))"
            }
        }
        func q(_ s: String) -> String { "\"" + s.replacingOccurrences(of: "\"", with: "\\\"") + "\"" }
        switch self {
        case .click(let a): return "click \(t(a))"
        case .doubleClick(let a): return "double \(t(a))"
        case .rightClick(let a): return "right \(t(a))"
        case .hover(let a): return "hover \(t(a))"
        case .type(let a, let s): return a.map { "type \(t($0)) \(q(s))" } ?? "type \(q(s))"
        case .key(let k): return "key \(k)"
        case .scroll(let d, let n, let a): return "scroll \(d.rawValue) \(n)" + (a.map { " at \(t($0))" } ?? "")
        case .drag(let a, let b): return "drag \(t(a)) to \(t(b))"
        case .openApp(let s): return "app \(q(s))"
        case .openURL(let s): return "url \(s)"
        case .wait(let s): return "wait \(s)"
        case .say(let s): return "say \(q(s))"
        case .ask(let s): return "ask \(q(s))"
        case .done(let s): return s.isEmpty ? "done" : "done \(q(s))"
        }
    }
}

public enum ScriptError: Error, Equatable, CustomStringConvertible {
    case unknownVerb(String)
    case badArguments(String)

    public var description: String {
        switch self {
        case .unknownVerb(let l): return "unknown action: \(l)"
        case .badArguments(let l): return "bad arguments: \(l)"
        }
    }
}

/// Parses dive script lines.
public enum Script {
    /// Parse one line. Returns nil for blank lines and comments.
    public static func parse(_ raw: String) throws -> Action? {
        var line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Tolerate list markers and code fences the model may add.
        if line.hasPrefix("```") || line.isEmpty || line.hasPrefix("#") || line.hasPrefix("//") { return nil }
        for prefix in ["- ", "* ", "> "] where line.hasPrefix(prefix) { line.removeFirst(prefix.count) }
        if let r = line.range(of: #"^\d+[.)]\s+"#, options: .regularExpression) { line.removeSubrange(r) }

        var tokens = Tokenizer(line)
        guard let verb = tokens.word()?.lowercased() else { return nil }

        switch verb {
        case "click", "tap", "press":
            return .click(try target(&tokens, line))
        case "double", "doubleclick", "double_click":
            return .doubleClick(try target(&tokens, line))
        case "right", "rightclick", "right_click":
            return .rightClick(try target(&tokens, line))
        case "hover", "move":
            return .hover(try target(&tokens, line))
        case "type", "write":
            // type "text"  |  type <target> "text"
            if let s = tokens.quoted() { return .type(nil, s) }
            let tgt = try target(&tokens, line)
            guard let s = tokens.quoted() ?? tokens.rest().nonEmpty else { throw ScriptError.badArguments(line) }
            return .type(tgt, s)
        case "key", "keys", "hotkey":
            guard let k = tokens.rest().nonEmpty else { throw ScriptError.badArguments(line) }
            return .key(k.lowercased().replacingOccurrences(of: " ", with: ""))
        case "scroll":
            guard let dir = tokens.word().flatMap({ ScrollDirection(rawValue: $0.lowercased()) }) else {
                throw ScriptError.badArguments(line)
            }
            var amount = 3
            var at: Target? = nil
            if let n = tokens.peekInt() { _ = tokens.word(); amount = max(1, min(n, 30)) }
            if tokens.word()?.lowercased() == "at" { at = try target(&tokens, line) }
            return .scroll(dir, amount, at)
        case "drag":
            let a = try target(&tokens, line)
            _ = tokens.word() // "to"
            let b = try target(&tokens, line)
            return .drag(a, b)
        case "app", "open", "launch":
            if verb == "open", tokens.peekWord()?.lowercased() == "url" { _ = tokens.word(); return try url(&tokens, line) }
            if verb == "open", tokens.peekWord()?.lowercased() == "app" { _ = tokens.word() }
            guard let s = tokens.quoted() ?? tokens.rest().nonEmpty else { throw ScriptError.badArguments(line) }
            return .openApp(s)
        case "url", "go", "visit", "navigate":
            return try url(&tokens, line)
        case "wait", "sleep":
            let s = Double(tokens.word() ?? "1") ?? 1
            return .wait(max(0.05, min(s, 10)))
        case "say", "answer", "tell":
            return .say(tokens.quoted() ?? tokens.rest())
        case "ask":
            return .ask(tokens.quoted() ?? tokens.rest())
        case "done", "finish", "finished":
            return .done(tokens.quoted() ?? tokens.rest())
        default:
            throw ScriptError.unknownVerb(line)
        }
    }

    private static func url(_ tokens: inout Tokenizer, _ line: String) throws -> Action {
        guard var s = tokens.quoted() ?? tokens.word() else { throw ScriptError.badArguments(line) }
        s = s.trimmingCharacters(in: .whitespaces)
        if !s.contains("://") { s = "https://" + s }
        return .openURL(s)
    }

    private static func target(_ tokens: inout Tokenizer, _ line: String) throws -> Target {
        guard let first = tokens.word() else { throw ScriptError.badArguments(line) }
        let cleaned = first.trimmingCharacters(in: CharacterSet(charactersIn: "#[]()@,"))
        // "x,y" in one token
        let parts = cleaned.split(separator: ",")
        if parts.count == 2, let x = Double(parts[0]), let y = Double(parts[1]) { return .point(x, y) }
        guard let n = Double(cleaned) else { throw ScriptError.badArguments(line) }
        if let y = tokens.peekDouble() {
            _ = tokens.word()
            return .point(n, y)
        }
        return .element(Int(n))
    }
}

/// Splits a growing text stream into complete lines.
public struct LineSplitter {
    private var buffer = ""
    public init() {}

    /// Feed a chunk; returns the lines it completed.
    public mutating func feed(_ chunk: String) -> [String] {
        buffer += chunk
        var out: [String] = []
        while let nl = buffer.firstIndex(of: "\n") {
            out.append(String(buffer[..<nl]))
            buffer = String(buffer[buffer.index(after: nl)...])
        }
        return out
    }

    /// The trailing partial line at end of stream.
    public mutating func finish() -> String? {
        defer { buffer = "" }
        let s = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }
}

// MARK: - Tokenizer

struct Tokenizer {
    private var s: Substring
    init(_ line: String) { s = Substring(line) }

    private mutating func skipSpace() { s = s.drop(while: { $0 == " " || $0 == "\t" || $0 == ":" }) }

    mutating func word() -> String? {
        skipSpace()
        guard !s.isEmpty else { return nil }
        if s.first == "\"" { return quoted() }
        let w = s.prefix(while: { $0 != " " && $0 != "\t" })
        s = s.dropFirst(w.count)
        return String(w)
    }

    func peekWord() -> String? { var c = self; return c.word() }
    func peekDouble() -> Double? {
        var c = self
        guard let w = c.word() else { return nil }
        return Double(w.trimmingCharacters(in: CharacterSet(charactersIn: "[](),")))
    }
    func peekInt() -> Int? { var c = self; return c.word().flatMap { Int($0) } }

    /// A double-quoted string with \" and \n escapes, or nil if the next token isn't quoted.
    mutating func quoted() -> String? {
        skipSpace()
        guard let q = s.first, q == "\"" || q == "“" else { return nil }
        s = s.dropFirst()
        var out = ""
        var escaped = false
        while let c = s.first {
            s = s.dropFirst()
            if escaped {
                switch c {
                case "n": out.append("\n")
                case "t": out.append("\t")
                default: out.append(c)
                }
                escaped = false
            } else if c == "\\" {
                escaped = true
            } else if c == "\"" || c == "”" {
                return out
            } else {
                out.append(c)
            }
        }
        return out // unterminated: take what we have
    }

    mutating func rest() -> String {
        skipSpace()
        defer { s = "" }
        return String(s).trimmingCharacters(in: .whitespaces)
    }
}

extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
