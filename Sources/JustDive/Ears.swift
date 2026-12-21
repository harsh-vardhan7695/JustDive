// JustDive — Copyright (c) 2026 Harsh Vardhan. MIT License (see LICENSE).
//
// Listening. Apple's on-device recognizer streams partial words while you talk
// (no network, no cost); a local Whisper server is the alternative.

import AVFoundation
import Speech
import DiveCore

enum EarsEngine: String, CaseIterable, Codable {
    case apple      // on-device streaming (default)
    case whisper    // whisper.cpp server on this Mac
}

@MainActor
final class Ears {
    var onPartial: ((String) -> Void)?
    var onLevel: ((Float) -> Void)?
    var onUtterance: ((String) -> Void)?
    var onSpeechStart: (() -> Void)?
    var onError: ((String) -> Void)?
    var onNothingHeard: (() -> Void)?

    var engine: EarsEngine = .apple
    var whisperURL = "http://127.0.0.1:8178/inference"
    var vocabulary: [String] = []
    var silenceSeconds: Double = 0.75

    private let audio = AVAudioEngine()
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private(set) var running = false
    private(set) var handsFree = false

    private var latest = ""
    private var lastChange = Date()
    private var heardSpeech = false
    private var silenceTimer: Timer?
    private var pcm: [Float] = []          // 16 kHz mono, for Whisper
    private var converter: AVAudioConverter?
    private var finishing = false
    private var generation = 0             // ignores callbacks from cancelled recognition tasks

    static func requestPermissions() async -> (mic: Bool, speech: Bool) {
        let mic = await AVCaptureDevice.requestAccess(for: .audio)
        let speech: Bool = await withCheckedContinuation { c in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0 == .authorized) }
        }
        return (mic, speech)
    }

    /// Start listening. Hands-free ends each utterance on a pause and keeps going;
    /// push-to-talk ends when `finish()` is called.
    func start(handsFree: Bool) {
        if running { self.handsFree = handsFree; return }
        self.handsFree = handsFree
        latest = ""
        heardSpeech = false
        pcm.removeAll(keepingCapacity: true)
        finishing = false
        do {
            if engine == .apple { try startRecognition() }
            try startAudio()
            running = true
            lastChange = Date()
            silenceTimer?.invalidate()
            silenceTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
        } catch {
            onError?("Microphone unavailable: \(error.localizedDescription)")
            stop()
        }
    }

    /// Push-to-talk release: deliver what was said.
    func finish() {
        guard running, !finishing else { return }
        finishing = true
        if engine == .whisper {
            let samples = pcm
            stop()
            transcribeWhisper(samples)
            return
        }
        request?.endAudio()
        // Use the final result if it arrives quickly, else the latest partial.
        let snapshot = latest
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { [weak self] in
            guard let self, self.finishing else { return }
            let text = self.latest.isEmpty ? snapshot : self.latest
            self.stop()
            self.deliver(text)
        }
    }

    func stop() {
        generation += 1
        silenceTimer?.invalidate(); silenceTimer = nil
        if audio.isRunning { audio.stop() }
        audio.inputNode.removeTap(onBus: 0)
        task?.cancel(); task = nil
        request = nil
        running = false
        finishing = false
        onLevel?(0)
    }

    private func deliver(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty || t == "Transcribing…" { onNothingHeard?() } else { onUtterance?(t) }
    }

    // MARK: recognition

    private func startRecognition() throws {
        let locale = Locale.current.identifier.hasPrefix("en") ? Locale.current : Locale(identifier: "en-US")
        let r = SFSpeechRecognizer(locale: locale) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
        guard let r, r.isAvailable else { throw ExecError("speech recognition is unavailable") }
        recognizer = r
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.requiresOnDeviceRecognition = r.supportsOnDeviceRecognition
        req.addsPunctuation = true
        req.taskHint = .dictation
        req.contextualStrings = Array(vocabulary.prefix(100))
        request = req
        generation += 1
        let gen = generation
        task = r.recognitionTask(with: req) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            Task { @MainActor in
                guard let self, gen == self.generation else { return }
                if let text, !text.isEmpty, text != self.latest {
                    self.latest = text
                    self.lastChange = Date()
                    if !self.heardSpeech { self.heardSpeech = true; self.onSpeechStart?() }
                    self.onPartial?(text)
                }
                if isFinal && self.finishing {
                    let t = self.latest
                    self.stop()
                    self.deliver(t)
                } else if error != nil && self.running && !self.finishing {
                    // Recognizer timed out or hiccuped: keep hands-free alive.
                    if self.handsFree {
                        let t = self.latest
                        self.restart()
                        if !t.isEmpty { self.deliver(t) }
                    }
                }
            }
        }
    }

    private func restart() {
        let hf = handsFree
        stop()
        start(handsFree: hf)
    }

    private var configObserver: NSObjectProtocol?
    /// While JustDive is talking, audio is not fed to the recognizer.
    nonisolated(unsafe) private var muted = false

    /// Start a fresh recognition, discarding what was heard so far (hands-free only).
    func flush() {
        guard running, handsFree, !finishing else { return }
        restart()
    }

    func setMuted(_ on: Bool) {
        guard on != muted else { return }
        muted = on
        // Coming back: start a fresh recognition so nothing heard while talking leaks in.
        if !on, running, handsFree, !finishing { restart() }
    }

    private func watchAudioDevice() {
        guard configObserver == nil else { return }
        configObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: audio, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.running, !self.finishing else { return }
                Log.write("audio device changed: restarting the mic")
                let t = self.latest
                self.restart()
                if self.handsFree, !t.isEmpty { self.deliver(t) }
            }
        }
    }

    private func startAudio() throws {
        watchAudioDevice()
        let input = audio.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0 else { throw ExecError("no microphone input") }
        let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
        converter = AVAudioConverter(from: format, to: target)
        let wantsPCM = engine == .whisper
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let self else { return }
            if self.muted { return }
            self.request?.append(buffer)
            let level = Ears.rms(buffer)
            var converted: [Float] = []
            if wantsPCM, let conv = self.converter {
                converted = Ears.convert(buffer, with: conv, to: target)
            }
            Task { @MainActor in
                self.onLevel?(level)
                if wantsPCM {
                    self.pcm.append(contentsOf: converted)
                    if level > 0.02 {
                        self.lastChange = Date()
                        if !self.heardSpeech { self.heardSpeech = true; self.onSpeechStart?() }
                    }
                }
            }
        }
        audio.prepare()
        try audio.start()
    }

    private func tick() {
        guard running, handsFree, heardSpeech, !finishing else { return }
        if Date().timeIntervalSince(lastChange) >= silenceSeconds {
            if engine == .whisper {
                let samples = pcm
                pcm.removeAll(keepingCapacity: true)
                heardSpeech = false
                transcribeWhisper(samples)
            } else {
                let t = latest
                restart()
                deliver(t)
            }
        }
    }

    // MARK: whisper

    private func transcribeWhisper(_ samples: [Float]) {
        guard samples.count > 16000 / 4 else { return }
        onPartial?("Transcribing…")
        let wav = Ears.wav(samples)
        guard let url = URL(string: whisperURL) else { onError?("Bad Whisper URL"); return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 30
        let boundary = "jd\(UUID().uuidString)"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".data(using: .utf8)!)
        }
        field("response_format", "json")
        field("temperature", "0")
        body.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"a.wav\"\r\nContent-Type: audio/wav\r\n\r\n".data(using: .utf8)!)
        body.append(wav)
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        req.httpBody = body
        Task {
            do {
                let (data, _) = try await URLSession.shared.data(for: req)
                let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any]
                let text = (obj?["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                await MainActor.run { self.deliver(text) }
            } catch {
                await MainActor.run { self.onError?("Whisper server not reachable at \(self.whisperURL)") }
            }
        }
    }

    // MARK: audio helpers

    nonisolated static func rms(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let data = buffer.floatChannelData?[0] else { return 0 }
        let n = Int(buffer.frameLength)
        guard n > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<n { sum += data[i] * data[i] }
        return min(1, sqrt(sum / Float(n)) * 6)
    }

    nonisolated static func convert(_ buffer: AVAudioPCMBuffer, with conv: AVAudioConverter, to format: AVAudioFormat) -> [Float] {
        let ratio = format.sampleRate / buffer.format.sampleRate
        let cap = AVAudioFrameCount(Double(buffer.frameLength) * ratio + 32)
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: cap) else { return [] }
        var fed = false
        var err: NSError?
        conv.convert(to: out, error: &err) { _, status in
            if fed { status.pointee = .noDataNow; return nil }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        guard let ch = out.floatChannelData?[0] else { return [] }
        return Array(UnsafeBufferPointer(start: ch, count: Int(out.frameLength)))
    }

    nonisolated static func wav(_ samples: [Float]) -> Data {
        var d = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; d.append(Data(bytes: &x, count: 2)) }
        let bytes = UInt32(samples.count * 2)
        d.append("RIFF".data(using: .ascii)!); u32(36 + bytes); d.append("WAVEfmt ".data(using: .ascii)!)
        u32(16); u16(1); u16(1); u32(16000); u32(32000); u16(2); u16(16)
        d.append("data".data(using: .ascii)!); u32(bytes)
        for s in samples { u16(UInt16(bitPattern: Int16(max(-1, min(1, s)) * 32767))) }
        return d
    }
}
