// JustDive — Copyright (c) 2026 Harsh Vardhan. MIT License (see LICENSE).
//
// Brain settings: which model plans, how hard it thinks, how much it sees.

import Foundation

public enum ProviderKind: String, CaseIterable, Codable, Sendable, Identifiable {
    case anthropic, openai, gemini, openrouter, ollama, custom
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .anthropic: return "Claude (Anthropic)"
        case .openai: return "OpenAI"
        case .gemini: return "Google Gemini"
        case .openrouter: return "OpenRouter"
        case .ollama: return "Ollama on this Mac"
        case .custom: return "Your GPU server (OpenAI-compatible)"
        }
    }

    public var defaultBaseURL: String {
        switch self {
        case .anthropic: return "https://api.anthropic.com"
        case .openai: return "https://api.openai.com/v1"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta/openai"
        case .openrouter: return "https://openrouter.ai/api/v1"
        case .ollama: return "http://127.0.0.1:11434/v1"
        case .custom: return "http://127.0.0.1:8000/v1"
        }
    }

    /// Model suggestions, fastest first. The field stays editable.
    public var suggestedModels: [String] {
        switch self {
        case .anthropic: return ["claude-haiku-5-5", "claude-sonnet-5-5", "claude-opus-5-5"]
        case .openai: return ["gpt-6-luna"]
        case .gemini: return ["gemini-3.1-flash-lite"]
        case .openrouter: return ["anthropic/claude-haiku-5.5", "openai/gpt-6-luna", "google/gemini-3.1-flash-lite"]
        case .ollama: return ["qwen3-vl:4b-instruct", "qwen3-vl:8b-instruct"]
        case .custom: return ["Qwen/Qwen3-VL-8B-Instruct"]
        }
    }

    public var needsKey: Bool { self != .ollama }
    public var keyEnvVar: String? {
        switch self {
        case .anthropic: return "ANTHROPIC_API_KEY"
        case .openai: return "OPENAI_API_KEY"
        case .gemini: return "GEMINI_API_KEY"
        case .openrouter: return "OPENROUTER_API_KEY"
        case .ollama: return nil
        case .custom: return "JUSTDIVE_CUSTOM_KEY"
        }
    }
}

public enum Effort: String, CaseIterable, Codable, Sendable {
    case low, medium, high
}

public struct BrainConfig: Codable, Equatable, Sendable {
    public var kind: ProviderKind
    public var model: String
    public var baseURL: String
    public var effort: Effort
    public var thinking: Bool        // let the model think before acting (slower, smarter)
    public var maxEdge: Int          // screenshot long edge in pixels
    public var maxSteps: Int         // look→act rounds per request
    public var sendScreenshot: Bool  // false = accessibility text only (fastest, cheapest)

    public init(kind: ProviderKind = .anthropic, model: String = "claude-haiku-5-5", baseURL: String? = nil,
                effort: Effort = .low, thinking: Bool = false, maxEdge: Int = 1280, maxSteps: Int = 12,
                sendScreenshot: Bool = true) {
        self.kind = kind; self.model = model; self.baseURL = baseURL ?? kind.defaultBaseURL
        self.effort = effort; self.thinking = thinking; self.maxEdge = maxEdge; self.maxSteps = maxSteps
        self.sendScreenshot = sendScreenshot
    }

    public static let `default` = BrainConfig()
}
