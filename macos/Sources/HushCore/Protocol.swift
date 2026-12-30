import Foundation

// Types of the JSON lines protocol (docs/protocol.md). Keys are snake_case on the wire.

public struct Dictation: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let createdAt: Double
    public var text: String
    public let duration: Double
    public var words: Int
    public var model: String?
    public var language: String?
    public var status: String
    public var audioPath: String?

    public var date: Date { Date(timeIntervalSince1970: createdAt) }
    public var isDismissed: Bool { status == "dismissed" }
}

public struct ModelInfo: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let repo: String
    public let backend: String
    public let languages: [String]
    public let autoDetect: Bool
    public let fixedLanguage: Bool
    public let translate: Bool
    public let gated: Bool
    public let license: String
    public let approxBytes: Int64
    public let note: String
    public let url: String
    public var installed: Bool
    public var downloading: Bool
    public var sizeOnDisk: Int64
}

public struct HushSettings: Codable, Equatable, Sendable {
    public var activeModel: String?
    public var language: String
    public var translate: Bool
    public var hotkey: String
    public var doubleTapLock: Bool
    public var tapMaxMs: Int
    public var doubleTapWindowMs: Int
    public var silenceThresholdDb: Double
    public var device: String?
    public var sounds: Bool
    public var showOverlay: Bool
    public var showMenuBarIcon: Bool
    public var autoPaste: Bool
    public var trailingSpace: Bool
    public var numbersAsDigits: Bool
    public var audioRetentionDays: Int?
    public var onboardingDone: Bool

    /// Optionals are written as null (not omitted) so that clearing a value reaches the backend.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(activeModel, forKey: .activeModel)
        try c.encode(language, forKey: .language)
        try c.encode(translate, forKey: .translate)
        try c.encode(hotkey, forKey: .hotkey)
        try c.encode(doubleTapLock, forKey: .doubleTapLock)
        try c.encode(tapMaxMs, forKey: .tapMaxMs)
        try c.encode(doubleTapWindowMs, forKey: .doubleTapWindowMs)
        try c.encode(silenceThresholdDb, forKey: .silenceThresholdDb)
        try c.encode(device, forKey: .device)
        try c.encode(sounds, forKey: .sounds)
        try c.encode(showOverlay, forKey: .showOverlay)
        try c.encode(showMenuBarIcon, forKey: .showMenuBarIcon)
        try c.encode(autoPaste, forKey: .autoPaste)
        try c.encode(trailingSpace, forKey: .trailingSpace)
        try c.encode(numbersAsDigits, forKey: .numbersAsDigits)
        try c.encode(audioRetentionDays, forKey: .audioRetentionDays)
        try c.encode(onboardingDone, forKey: .onboardingDone)
    }
}

public struct Stats: Codable, Equatable, Sendable {
    public struct Week: Codable, Equatable, Sendable {
        public let weekStart: String
        public let words: Int
    }
    public let totalWords: Int
    public let wordsPerMinute: Int
    public let streakDays: Int
    public let wordsThisWeek: Int
    public let weeks: [Week]
}

public struct AudioDevice: Codable, Hashable, Sendable, Identifiable {
    public let index: Int
    public let name: String
    public let isDefault: Bool
    public var id: String { name }

    enum CodingKeys: String, CodingKey { case index, name, isDefault = "default" }
}

public struct Hello: Codable, Sendable {
    public let app: String
    public let bundleId: String
    public let version: String
    public let settings: HushSettings
    public let models: [ModelInfo]
    public let modelState: String
    public let paused: Bool
    public let supportDir: String
}

/// The text shown while dictating (TinyASR only): `text` holds the sentences already final, `tail` the
/// open sentence, rewritten as more is heard.
public struct LiveText: Codable, Sendable, Equatable {
    public var text: String
    public var tail: String

    public init(text: String = "", tail: String = "") {
        self.text = text
        self.tail = tail
    }

    public var isEmpty: Bool { text.isEmpty && tail.isEmpty }

    /// The end of the text in about `limit` characters, cut at a word: the overlay shows the newest
    /// words and lets the start go.
    public func suffix(_ limit: Int) -> LiveText {
        let extra = text.count + tail.count - limit
        guard extra > 0 else { return self }
        func cut(_ s: String, _ n: Int) -> String {
            let rest = s.dropFirst(n)
            guard let space = rest.firstIndex(of: " ") else { return String(rest) }
            return String(rest[rest.index(after: space)...])
        }
        return extra < text.count ? LiveText(text: "…" + cut(text, extra), tail: tail)
                                  : LiveText(text: "", tail: "…" + cut(tail, extra - text.count))
    }
}

public enum BackendEvent: Sendable, Equatable {
    case ready(version: String)
    case modelState(state: String, id: String?, message: String?)
    case modelProgress(id: String, downloaded: Int64, total: Int64)
    case modelInstalled(ModelInfo)
    case modelCancelled(id: String)
    case modelError(id: String, message: String)
    case recordingStarted
    case locked
    case level(Double)
    case partial(LiveText)
    case processing
    case transcribed(Dictation)
    case dismissed(Dictation)
    case discarded
    /// Key test mode: `down` is nil for a timeout or Esc; `actions` come from the hotkey machine.
    case keyTest(down: Bool?, actions: [String])
    case error(code: String, message: String)
    case unknown(String)
}

/// Placeholder for requests without arguments and responses without a result.
public struct Empty: Codable, Sendable {
    public init() {}
}

enum Wire {
    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.keyDecodingStrategy = .convertFromSnakeCase
        return d
    }()

    static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.keyEncodingStrategy = .convertToSnakeCase
        return e
    }()

    struct Envelope: Decodable {
        let id: Int?
        let ok: Bool?
        let error: String?
        let event: String?
    }

    struct Result<T: Decodable>: Decodable { let result: T }
    struct Payload<T: Decodable>: Decodable { let data: T }

    struct Request<A: Encodable>: Encodable {
        let id: Int
        let cmd: String
        let args: A
    }

    private struct ModelStateData: Decodable { let state: String; let id: String?; let message: String? }
    private struct ProgressData: Decodable { let id: String; let downloaded: Int64; let total: Int64 }
    private struct ModelData: Decodable { let model: ModelInfo }
    private struct IdData: Decodable { let id: String }
    private struct ModelErrorData: Decodable { let id: String; let message: String }
    private struct LevelData: Decodable { let value: Double }
    private struct DictationData: Decodable { let dictation: Dictation }
    private struct ErrorData: Decodable { let code: String; let message: String }
    private struct ReadyData: Decodable { let version: String }
    private struct KeyTestData: Decodable { let down: Bool?; let actions: [String] }

    static func event(_ name: String, line: Data) throws -> BackendEvent {
        func data<T: Decodable>(_: T.Type) throws -> T { try decoder.decode(Payload<T>.self, from: line).data }
        switch name {
        case "ready": return .ready(version: try data(ReadyData.self).version)
        case "model_state":
            let d = try data(ModelStateData.self)
            return .modelState(state: d.state, id: d.id, message: d.message)
        case "model_progress":
            let d = try data(ProgressData.self)
            return .modelProgress(id: d.id, downloaded: d.downloaded, total: d.total)
        case "model_installed": return .modelInstalled(try data(ModelData.self).model)
        case "model_cancelled": return .modelCancelled(id: try data(IdData.self).id)
        case "model_error":
            let d = try data(ModelErrorData.self)
            return .modelError(id: d.id, message: d.message)
        case "recording_started": return .recordingStarted
        case "locked": return .locked
        case "level": return .level(try data(LevelData.self).value)
        case "partial": return .partial(try data(LiveText.self))
        case "processing": return .processing
        case "transcribed": return .transcribed(try data(DictationData.self).dictation)
        case "dismissed": return .dismissed(try data(DictationData.self).dictation)
        case "discarded": return .discarded
        case "key_test":
            let d = try data(KeyTestData.self)
            return .keyTest(down: d.down, actions: d.actions)
        case "error":
            let d = try data(ErrorData.self)
            return .error(code: d.code, message: d.message)
        default: return .unknown(name)
        }
    }
}
