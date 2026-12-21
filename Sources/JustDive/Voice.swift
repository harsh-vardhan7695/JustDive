// JustDive — Copyright (c) 2026 Harsh Vardhan. MIT License (see LICENSE).
//
// JustDive's voice. Two engines: OpenAI's natural speech, streamed so it starts
// talking within a moment, or Apple's on-device voices (free, offline). The mic
// stays open while it talks, so the user can cut in: as soon as words that are
// not JustDive's own show up, it stops and listens.

import AVFoundation
import Foundation

enum VoiceEngine: String, CaseIterable, Codable {
    case openai, apple
    var title: String { self == .openai ? "OpenAI (natural, uses your OpenAI key)" : "Apple (free, on this Mac)" }
}

@MainActor
final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    static let openAIVoices = ["marin", "cedar", "alloy", "ash", "ballad", "coral", "echo", "fable", "nova", "onyx", "sage", "shimmer", "verse"]

    var engine: VoiceEngine = .apple
    var openAIVoice = "marin"
    var openAIModel = "gpt-4o-mini-tts"
    var openAIBaseURL = "https://api.openai.com/v1"
    var appleVoiceID: String?
    var keyProvider: () -> String? = { nil }
    /// Told when JustDive starts and stops talking.
    var onSpeakingChanged: ((Bool) -> Void)?

    private let synth = AVSpeechSynthesizer()
    private var lastSpoken = ""
    private var spokenWords = Set<String>()
    private var lastEnd = Date.distantPast
    private var bargedAt = Date.distantPast
    private var generation = 0

    // Cloud playback: 24 kHz mono PCM chunks scheduled as they arrive.
    private let audio = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let pcmFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 24000, channels: 1, interleaved: false)!
    private var streamTask: Task<Void, Never>?
    private var pending = 0
    private var streaming = false
    private var cloudSpeaking = false

    override init() {
        super.init()
        synth.delegate = self
        audio.attach(player)
        audio.connect(player, to: audio.mainMixerNode, format: pcmFormat)
    }

    var isSpeaking: Bool { synth.isSpeaking || cloudSpeaking }

    func say(_ text: String) {
        halt()
        lastSpoken = text
        spokenWords = Set(Speaker.words(text))
        onSpeakingChanged?(true)
        if engine == .openai, let key = keyProvider(), !key.isEmpty {
            speakCloud(text, key: key)
        } else {
            speakApple(text)
        }
    }

    func stop() {
        let was = isSpeaking
        halt()
        if was { speechEnded() }
    }

    /// The user started talking over JustDive.
    func interrupt() {
        bargedAt = Date()
        stop()
    }

    var recentlyInterrupted: Bool { Date().timeIntervalSince(bargedAt) < 10 }

    // MARK: talking over

    /// True when what the mic hears has words JustDive isn't saying: the user is talking.
    func isBargeIn(_ partial: String) -> Bool {
        guard isSpeaking else { return false }
        let novel = Speaker.words(partial).filter { !spokenWords.contains($0) }
        return novel.count >= 2
    }

    /// After an interruption, drop JustDive's own words that leaked into the start of what was heard.
    func stripEcho(_ heard: String) -> String {
        guard recentlyInterrupted else { return heard }
        var tokens = heard.split(separator: " ").map(String.init)
        while let f = tokens.first, let w = Speaker.words(f).first, spokenWords.contains(w) { tokens.removeFirst() }
        while let f = tokens.first, Speaker.words(f).isEmpty { tokens.removeFirst() }
        return tokens.joined(separator: " ")
    }

    /// True when heard text is probably JustDive's own speech coming back through the mic.
    func isEcho(_ heard: String) -> Bool {
        if isSpeaking { return true }
        guard Date().timeIntervalSince(lastEnd) < 2.5, !lastSpoken.isEmpty else { return false }
        let a = Set(Speaker.words(heard))
        guard !a.isEmpty else { return false }
        return Double(a.intersection(spokenWords).count) / Double(a.count) >= 0.6
    }

    static func words(_ s: String) -> [String] {
        s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    // MARK: Apple

    private func speakApple(_ text: String) {
        let u = AVSpeechUtterance(string: text)
        u.rate = 0.52
        u.voice = appleVoiceID.flatMap { AVSpeechSynthesisVoice(identifier: $0) } ?? Speaker.bestVoice()
        synth.speak(u)
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didFinish u: AVSpeechUtterance) {
        Task { @MainActor in self.lastEnd = Date(); self.speechEnded() }
    }

    nonisolated func speechSynthesizer(_ s: AVSpeechSynthesizer, didCancel u: AVSpeechUtterance) {
        Task { @MainActor in self.lastEnd = Date() }
    }

    /// Installed English voices, best first.
    static func appleVoices() -> [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix("en") }
            .sorted { $0.quality.rawValue != $1.quality.rawValue ? $0.quality.rawValue > $1.quality.rawValue : $0.name < $1.name }
    }

    static func label(_ v: AVSpeechSynthesisVoice) -> String {
        let q: String
        switch v.quality {
        case .premium: q = " · Premium"
        case .enhanced: q = " · Enhanced"
        default: q = ""
        }
        return "\(v.name) (\(v.language))\(q)"
    }

    static func bestVoice() -> AVSpeechSynthesisVoice? {
        let lang = Locale.current.language.languageCode?.identifier == "en" ? Locale.current.identifier.replacingOccurrences(of: "_", with: "-") : "en-US"
        let voices = appleVoices()
        return voices.first { $0.quality != .default }
            ?? voices.first { $0.language == lang }
            ?? voices.first
            ?? AVSpeechSynthesisVoice(language: "en-US")
    }

    // MARK: OpenAI

    private func speakCloud(_ text: String, key: String) {
        generation += 1
        let gen = generation
        cloudSpeaking = true
        streaming = true
        pending = 0
        do {
            if !audio.isRunning { try audio.start() }
            player.play()
        } catch {
            Log.write("voice: audio output failed: \(error.localizedDescription)")
            cloudSpeaking = false
            speakApple(text)
            return
        }
        let base = openAIBaseURL.hasSuffix("/") ? String(openAIBaseURL.dropLast()) : openAIBaseURL
        var req = URLRequest(url: URL(string: base + "/audio/speech")!)
        req.httpMethod = "POST"
        req.timeoutInterval = 20
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "model": openAIModel, "voice": openAIVoice, "input": text, "response_format": "pcm",
            "instructions": "Warm, natural and conversational, like a helpful friend. Brisk pace, no drama.",
        ]
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        streamTask = Task.detached(priority: .userInitiated) { [weak self] in
            do {
                let (bytes, resp) = try await URLSession.shared.bytes(for: req)
                if let h = resp as? HTTPURLResponse, h.statusCode != 200 {
                    var msg = Data()
                    for try await b in bytes { msg.append(b); if msg.count > 1500 { break } }
                    throw ExecError("OpenAI voice HTTP \(h.statusCode): \(String(decoding: msg, as: UTF8.self).prefix(300))")
                }
                var chunk = Data()
                chunk.reserveCapacity(4800)
                for try await b in bytes {
                    chunk.append(b)
                    if chunk.count >= 4800 { // 0.1 s of audio
                        let c = chunk
                        chunk.removeAll(keepingCapacity: true)
                        await self?.enqueue(c, gen: gen)
                    }
                }
                if chunk.count >= 2 { await self?.enqueue(chunk, gen: gen) }
                await self?.streamFinished(gen: gen)
            } catch {
                await self?.cloudFailed(error, text: text, gen: gen)
            }
        }
    }

    private func enqueue(_ data: Data, gen: Int) {
        guard gen == generation else { return }
        let n = data.count / 2
        guard n > 0, let buf = AVAudioPCMBuffer(pcmFormat: pcmFormat, frameCapacity: AVAudioFrameCount(n)) else { return }
        buf.frameLength = AVAudioFrameCount(n)
        let out = buf.floatChannelData![0]
        data.withUnsafeBytes { raw in
            for i in 0..<n {
                out[i] = Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))) / 32768
            }
        }
        pending += 1
        player.scheduleBuffer(buf, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            Task { @MainActor in self?.bufferPlayed(gen: gen) }
        }
    }

    private func bufferPlayed(gen: Int) {
        guard gen == generation else { return }
        pending -= 1
        if !streaming && pending <= 0 { finishCloud() }
    }

    private func streamFinished(gen: Int) {
        guard gen == generation else { return }
        streaming = false
        if pending <= 0 { finishCloud() }
    }

    private func cloudFailed(_ error: Error, text: String, gen: Int) {
        guard gen == generation, !(error is CancellationError), (error as? URLError)?.code != .cancelled else { return }
        Log.write("voice: \(error) — using the Apple voice")
        streaming = false
        if pending <= 0 {
            cloudSpeaking = false
            speakApple(text)
        }
    }

    private func finishCloud() {
        guard cloudSpeaking else { return }
        cloudSpeaking = false
        lastEnd = Date()
        speechEnded()
    }

    /// Silence everything without announcing it.
    private func halt() {
        generation += 1
        streamTask?.cancel()
        streamTask = nil
        if cloudSpeaking || pending > 0 { player.stop() }
        pending = 0
        streaming = false
        if cloudSpeaking { cloudSpeaking = false; lastEnd = Date() }
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
    }

    private func speechEnded() {
        // A short tail so the room echo dies down.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, !self.isSpeaking else { return }
            self.onSpeakingChanged?(false)
        }
    }
}
