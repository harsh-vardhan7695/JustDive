// JustDive — Copyright (c) 2026 Harsh Vardhan. MIT License (see LICENSE).
//
// Model clients. Both stream text so the agent can run each script line the
// moment it is complete. Two wire formats cover every supported provider:
//   - Anthropic Messages API (Claude)
//   - OpenAI-compatible chat completions (OpenAI, Gemini, OpenRouter, Ollama, vLLM/SGLang GPU servers)

import Foundation

public struct PlanRequest: Sendable {
    public var system: String
    public var user: String
    public var jpeg: Data?
    public init(system: String, user: String, jpeg: Data?) { self.system = system; self.user = user; self.jpeg = jpeg }
}

public struct Usage: Sendable, Equatable {
    public var input = 0, output = 0, cacheRead = 0, cacheWrite = 0
    public init(input: Int = 0, output: Int = 0, cacheRead: Int = 0, cacheWrite: Int = 0) {
        self.input = input; self.output = output; self.cacheRead = cacheRead; self.cacheWrite = cacheWrite
    }
    public static func + (a: Usage, b: Usage) -> Usage {
        Usage(input: a.input + b.input, output: a.output + b.output, cacheRead: a.cacheRead + b.cacheRead, cacheWrite: a.cacheWrite + b.cacheWrite)
    }
}

public enum PlanEvent: Sendable, Equatable {
    case text(String)
    case usage(Usage)
}

public struct PlannerError: Error, CustomStringConvertible, Sendable {
    public var status: Int
    public var message: String
    public var description: String { status > 0 ? "Model error \(status): \(message)" : message }
}

public protocol Planner: Sendable {
    func stream(_ request: PlanRequest) -> AsyncThrowingStream<PlanEvent, Error>
    /// Open the connection (and on Claude, write the prompt cache) before the first request.
    func warm() async
}

public enum Planners {
    public static func make(_ config: BrainConfig, key: String?, session: URLSession = .shared) -> Planner {
        switch config.kind {
        case .anthropic: return AnthropicPlanner(config: config, key: key ?? "", session: session)
        default: return OpenAICompatiblePlanner(config: config, key: key, session: session)
        }
    }
}

// MARK: - Anthropic

public struct AnthropicPlanner: Planner {
    public let config: BrainConfig
    let key: String
    let session: URLSession

    public init(config: BrainConfig, key: String, session: URLSession = .shared) {
        self.config = config; self.key = key; self.session = session
    }

    var endpoint: URL { URL(string: config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/v1/messages")! }

    /// Thinking and effort fields for the chosen model. Thinking off is the fast path.
    public func reasoningFields() -> [String: Any] {
        let m = config.model.lowercased()
        var out: [String: Any] = [:]
        let effort = ["output_config": ["effort": config.effort.rawValue]]
        if m.contains("haiku-5") {
            out.merge(effort) { $1 }
            out["thinking"] = config.thinking ? ["type": "adaptive"] : ["type": "disabled"]
        } else if m.contains("sonnet-5-5") {
            out.merge(effort) { $1 }
            out["thinking"] = config.thinking ? ["type": "adaptive"] : ["type": "between_tools"]
        } else if m.contains("opus-5") || m.contains("fable") || m.contains("mythos") {
            out.merge(effort) { $1 }          // thinking is always on; effort is the dial
        } else if m.contains("sonnet-5") || m.contains("opus-4-") || m.contains("sonnet-4-6") {
            out.merge(effort) { $1 }
            if config.thinking { out["thinking"] = ["type": "adaptive"] }
        }
        return out
    }

    func body(_ r: PlanRequest, maxTokens: Int, stream: Bool) -> [String: Any] {
        var content: [[String: Any]] = []
        if let jpeg = r.jpeg {
            content.append(["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": jpeg.base64EncodedString()]])
        }
        content.append(["type": "text", "text": r.user])
        var b: [String: Any] = [
            "model": config.model,
            "max_tokens": maxTokens,
            "system": [["type": "text", "text": r.system, "cache_control": ["type": "ephemeral"]]],
            "messages": [["role": "user", "content": content]],
        ]
        if stream { b["stream"] = true }
        b.merge(reasoningFields()) { $1 }
        return b
    }

    func urlRequest(_ body: [String: Any]) throws -> URLRequest {
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.timeoutInterval = 60
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        req.setValue(key, forHTTPHeaderField: "x-api-key")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        return req
    }

    public func stream(_ r: PlanRequest) -> AsyncThrowingStream<PlanEvent, Error> {
        let req: URLRequest
        do { req = try urlRequest(body(r, maxTokens: config.thinking ? 8000 : 1500, stream: true)) }
        catch { return AsyncThrowingStream { $0.finish(throwing: error) } }
        let session = self.session
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (bytes, response) = try await session.bytes(for: req)
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    if status != 200 {
                        var text = ""
                        for try await line in bytes.lines { text += line; if text.count > 4000 { break } }
                        throw PlannerError(status: status, message: SSE.errorMessage(text))
                    }
                    var usage = Usage()
                    for try await line in bytes.lines {
                        guard let json = SSE.json(line) else { continue }
                        switch json["type"] as? String {
                        case "content_block_delta":
                            if let d = json["delta"] as? [String: Any], d["type"] as? String == "text_delta", let t = d["text"] as? String {
                                continuation.yield(.text(t))
                            }
                        case "message_start":
                            if let u = (json["message"] as? [String: Any])?["usage"] as? [String: Any] {
                                usage.input = u["input_tokens"] as? Int ?? 0
                                usage.cacheRead = u["cache_read_input_tokens"] as? Int ?? 0
                                usage.cacheWrite = u["cache_creation_input_tokens"] as? Int ?? 0
                            }
                        case "message_delta":
                            if let u = json["usage"] as? [String: Any] { usage.output = u["output_tokens"] as? Int ?? usage.output }
                            if let d = json["delta"] as? [String: Any], d["stop_reason"] as? String == "refusal" {
                                continuation.yield(.text("\nsay \"I can't help with that one.\"\ndone\n"))
                            }
                        case "error":
                            let msg = (json["error"] as? [String: Any])?["message"] as? String ?? "stream error"
                            throw PlannerError(status: 0, message: msg)
                        default:
                            break
                        }
                    }
                    continuation.yield(.usage(usage))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func warm() async {
        // max_tokens 0 runs prefill only: writes the system prompt to the cache, returns at once.
        guard !key.isEmpty, let req = try? urlRequest(body(PlanRequest(system: Prompt.system, user: "warmup", jpeg: nil), maxTokens: 0, stream: false)) else { return }
        _ = try? await session.data(for: req)
    }
}

// MARK: - OpenAI-compatible

public struct OpenAICompatiblePlanner: Planner {
    public let config: BrainConfig
    let key: String?
    let session: URLSession

    public init(config: BrainConfig, key: String?, session: URLSession = .shared) {
        self.config = config; self.key = key; self.session = session
    }

    var endpoint: URL { URL(string: config.baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + "/chat/completions")! }

    func body(_ r: PlanRequest) -> [String: Any] {
        var userContent: [[String: Any]] = [["type": "text", "text": r.user]]
        if let jpeg = r.jpeg {
            userContent.append(["type": "image_url", "image_url": ["url": "data:image/jpeg;base64," + jpeg.base64EncodedString()]])
        }
        var b: [String: Any] = [
            "model": config.model,
            "stream": true,
            "messages": [["role": "system", "content": r.system], ["role": "user", "content": userContent]],
        ]
        let budget = config.thinking ? 8000 : 1500
        switch config.kind {
        case .openai:
            b["max_completion_tokens"] = budget
            b["stream_options"] = ["include_usage": true]
            b["reasoning_effort"] = config.thinking ? config.effort.rawValue : "low"
        case .openrouter:
            b["max_tokens"] = budget
            b["stream_options"] = ["include_usage": true]
        case .ollama:
            b["max_tokens"] = budget
            b["temperature"] = 0
        default:
            b["max_tokens"] = budget
            b["temperature"] = 0
        }
        return b
    }

    public func stream(_ r: PlanRequest) -> AsyncThrowingStream<PlanEvent, Error> {
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.timeoutInterval = config.kind == .ollama ? 180 : 60
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        if let key, !key.isEmpty { req.setValue("Bearer \(key)", forHTTPHeaderField: "authorization") }
        if config.kind == .openrouter {
            req.setValue("JustDive", forHTTPHeaderField: "X-Title")
        }
        do { req.httpBody = try JSONSerialization.data(withJSONObject: body(r)) }
        catch { return AsyncThrowingStream { $0.finish(throwing: error) } }
        let session = self.session
        let request = req
        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (bytes, response) = try await session.bytes(for: request)
                    let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                    if status != 200 {
                        var text = ""
                        for try await line in bytes.lines { text += line; if text.count > 4000 { break } }
                        throw PlannerError(status: status, message: SSE.errorMessage(text))
                    }
                    for try await line in bytes.lines {
                        guard let json = SSE.json(line) else { continue }
                        if let err = json["error"] as? [String: Any] {
                            throw PlannerError(status: 0, message: err["message"] as? String ?? "stream error")
                        }
                        if let choices = json["choices"] as? [[String: Any]], let delta = choices.first?["delta"] as? [String: Any],
                           let t = delta["content"] as? String, !t.isEmpty {
                            continuation.yield(.text(t))
                        }
                        if let u = json["usage"] as? [String: Any] {
                            let cached = (u["prompt_tokens_details"] as? [String: Any])?["cached_tokens"] as? Int ?? 0
                            continuation.yield(.usage(Usage(input: (u["prompt_tokens"] as? Int ?? 0) - cached,
                                                            output: u["completion_tokens"] as? Int ?? 0, cacheRead: cached)))
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func warm() async {
        // Open the TLS connection so the first real request skips the handshake.
        guard let host = URL(string: config.baseURL).flatMap({ URL(string: "\($0.scheme ?? "https")://\($0.host ?? "")\($0.port.map { ":\($0)" } ?? "")/") }) else { return }
        var req = URLRequest(url: host)
        req.httpMethod = "HEAD"
        req.timeoutInterval = 5
        _ = try? await session.data(for: req)
    }
}

// MARK: - SSE helpers

public enum SSE {
    /// Decode a `data: {...}` line. Returns nil for other lines and `[DONE]`.
    public static func json(_ line: String) -> [String: Any]? {
        guard line.hasPrefix("data:") else { return nil }
        let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard payload != "[DONE]", let data = payload.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    public static func errorMessage(_ body: String) -> String {
        if let data = body.data(using: .utf8), let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            if let e = obj["error"] as? [String: Any], let m = e["message"] as? String { return m }
            if let m = obj["error"] as? String { return m }
            if let m = obj["message"] as? String { return m }
        }
        return String(body.prefix(300))
    }
}

// MARK: - Cost

public enum Pricing {
    /// USD per million tokens (input, output). Used only for the cost readout.
    public static func rates(_ model: String) -> (Double, Double)? {
        let m = model.lowercased()
        if m.contains("haiku-5") || m.contains("haiku-5.5") { return (0.10, 0.50) }
        if m.contains("gpt-6-luna") { return (0.10, 0.50) }
        if m.contains("sonnet-5") { return (2.0, 10.0) }
        if m.contains("opus-5-5") { return (4.0, 20.0) }
        if m.contains("opus") { return (5.0, 25.0) }
        return nil
    }

    public static func cost(_ u: Usage, model: String) -> Double? {
        guard let (i, o) = rates(model) else { return nil }
        let input = Double(u.input) * i + Double(u.cacheRead) * i * 0.1 + Double(u.cacheWrite) * i * 1.25
        return (input + Double(u.output) * o) / 1_000_000
    }
}
