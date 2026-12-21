// JustDive — Copyright (c) 2026 Harsh Vardhan. MIT License (see LICENSE).

import Foundation
import Security
import DiveCore

enum DiveMode: String, CaseIterable, Codable {
    case act        // do it
    case showMe     // point at what it would do, change nothing
    var title: String { self == .act ? "Act" : "Show me (dry run)" }
}

struct Preferences: Codable, Equatable {
    var brain = BrainConfig.default
    var ears: EarsEngine = .apple
    var whisperURL = "http://127.0.0.1:8178/inference"
    var mode: DiveMode = .act
    var confirm: ConfirmPolicy = .risky
    var speakAnswers = true
    var instantCommands = true
    var silenceSeconds = 1.1
    var onboarded = false
    var voice: VoiceEngine = .openai
    var openAIVoice = "marin"
    var ttsModel = "gpt-4o-mini-tts"
    var appleVoiceID: String?
    var showCaptions = false
    /// Let other apps (AI tools speaking MCP) send requests to JustDive. Off by default.
    var mcpBridge = false

    init() {}

    enum CodingKeys: String, CodingKey {
        case brain, ears, whisperURL, mode, confirm, speakAnswers, instantCommands, silenceSeconds, onboarded
        case voice, openAIVoice, ttsModel, appleVoiceID, showCaptions, mcpBridge
    }

    /// Missing keys keep their defaults, so adding a setting never wipes the others.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Preferences()
        brain = (try? c.decodeIfPresent(BrainConfig.self, forKey: .brain)) ?? nil ?? d.brain
        ears = (try? c.decodeIfPresent(EarsEngine.self, forKey: .ears)) ?? nil ?? d.ears
        whisperURL = (try? c.decodeIfPresent(String.self, forKey: .whisperURL)) ?? nil ?? d.whisperURL
        mode = (try? c.decodeIfPresent(DiveMode.self, forKey: .mode)) ?? nil ?? d.mode
        confirm = (try? c.decodeIfPresent(ConfirmPolicy.self, forKey: .confirm)) ?? nil ?? d.confirm
        speakAnswers = (try? c.decodeIfPresent(Bool.self, forKey: .speakAnswers)) ?? nil ?? d.speakAnswers
        instantCommands = (try? c.decodeIfPresent(Bool.self, forKey: .instantCommands)) ?? nil ?? d.instantCommands
        silenceSeconds = (try? c.decodeIfPresent(Double.self, forKey: .silenceSeconds)) ?? nil ?? d.silenceSeconds
        onboarded = (try? c.decodeIfPresent(Bool.self, forKey: .onboarded)) ?? nil ?? d.onboarded
        voice = (try? c.decodeIfPresent(VoiceEngine.self, forKey: .voice)) ?? nil ?? d.voice
        openAIVoice = (try? c.decodeIfPresent(String.self, forKey: .openAIVoice)) ?? nil ?? d.openAIVoice
        ttsModel = (try? c.decodeIfPresent(String.self, forKey: .ttsModel)) ?? nil ?? d.ttsModel
        appleVoiceID = (try? c.decodeIfPresent(String.self, forKey: .appleVoiceID)) ?? nil
        showCaptions = (try? c.decodeIfPresent(Bool.self, forKey: .showCaptions)) ?? nil ?? d.showCaptions
        mcpBridge = (try? c.decodeIfPresent(Bool.self, forKey: .mcpBridge)) ?? nil ?? d.mcpBridge
    }
}

@MainActor
final class SettingsStore: ObservableObject {
    static let shared = SettingsStore()
    private let defaultsKey = "JustDivePreferences.v1"

    @Published var prefs: Preferences {
        didSet { save() }
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: defaultsKey),
           var p = try? JSONDecoder().decode(Preferences.self, from: data) {
            if p.silenceSeconds == 0.75 { p.silenceSeconds = 1.1 } // old default cut sentences short
            prefs = p
        } else {
            prefs = Preferences()
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(prefs) { UserDefaults.standard.set(data, forKey: defaultsKey) }
    }

    /// Key for a provider: Keychain first, then the environment (handy for the CLI).
    func key(for kind: ProviderKind) -> String? {
        if let k = Keychain.get(kind.rawValue), !k.isEmpty { return k }
        if let env = kind.keyEnvVar, let v = ProcessInfo.processInfo.environment[env], !v.isEmpty { return v }
        return nil
    }

    func setKey(_ key: String, for kind: ProviderKind) {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { Keychain.delete(kind.rawValue) } else { Keychain.set(trimmed, for: kind.rawValue) }
        objectWillChange.send()
    }

    /// Switch provider and pick its fastest suggested model.
    func use(_ kind: ProviderKind, model: String? = nil) {
        var b = prefs.brain
        if b.kind != kind { b.baseURL = kind.defaultBaseURL }
        b.kind = kind
        b.model = model ?? kind.suggestedModels.first ?? ""
        prefs.brain = b
    }
}

enum Keychain {
    static let service = "app.justdive.keys"
    /// Read each key from the Keychain once per launch: every read can make macOS ask
    /// for the login password, so never touch it per request or per redraw.
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: String?] = [:]

    static func get(_ account: String) -> String? {
        if let hit = lock.withLock({ cache[account] }) { return hit }
        let value = read(account)
        lock.withLock { cache[account] = .some(value) }
        return value
    }

    private static func read(_ account: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    static func set(_ value: String, for account: String) {
        delete(account)
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecValueData as String: Data(value.utf8),
                                kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
        SecItemAdd(q as CFDictionary, nil)
        lock.withLock { cache[account] = .some(value) }
    }

    static func delete(_ account: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account]
        SecItemDelete(q as CFDictionary)
        lock.withLock { cache[account] = .some(nil) }
    }
}
