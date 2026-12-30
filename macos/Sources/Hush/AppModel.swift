import AppKit
import HushCore
import Observation

/// Everything the UI shows, fed by the backend's events. The UI never records, transcribes or pastes.
@MainActor @Observable
final class AppModel {
    enum Phase: Equatable { case idle, recording, locked, processing }

    struct Download: Equatable { var downloaded: Int64; var total: Int64 }

    let backend: BackendClient
    var backendStatus: BackendClient.Status = .stopped
    var settings: HushSettings?
    var models: [ModelInfo] = []
    var modelState = "none"
    var modelMessage: String?
    var downloads: [String: Download] = [:]
    var modelErrors: [String: String] = [:]
    var phase: Phase = .idle
    /// Recent microphone levels (0...1), newest last, for the overlay waveform and the Settings meter.
    var levels: [Double] = Array(repeating: 0, count: 32)
    /// What the current dictation says so far (TinyASR only), for the overlay.
    var live = LiveText()
    var paused = false
    /// Last error worth showing (no model, missing permission...); cleared by the next dictation.
    var lastError: String?
    /// Where in Settings the last error can be fixed, if anywhere.
    var lastErrorFix: SettingsSection?
    var supportDir: URL?
    var version = ""

    // Home
    var dictations: [Dictation] = []
    var query = ""
    var hasMore = true
    var stats: Stats?
    /// Bumped on every finished dictation; the onboarding try step and Home watch it.
    var lastDictation: Dictation?

    /// Onboarding key check: the gestures seen since the test started or the key changed.
    struct KeyTest: Equatable {
        var held = false
        var doubleTapped = false
        var pressed = false
        var locked = false
    }
    var keyTest = KeyTest()
    /// Whether the onboarding key test is running, to restore it after a backend restart.
    private var keyTestOn = false
    @ObservationIgnored private var pressCount = 0

    @ObservationIgnored private var loadingPage = false
    /// Set by a view that has the openWindow action, used to reopen the window from the Dock or menu bar.
    @ObservationIgnored var openMainWindow: (() -> Void)?

    init(backend: BackendClient = BackendClient(command: .resolve())) {
        self.backend = backend
        backend.onEvent = { [weak self] in self?.handle($0) }
        backend.onStatus = { [weak self] in self?.backendStatus = $0 }
    }

    func start() { backend.start() }
    func stop() { backend.stop() }

    var activeModel: ModelInfo? { models.first { $0.id == settings?.activeModel } }
    var installedModels: [ModelInfo] { models.filter(\.installed) }
    var canDictate: Bool { modelState == "ready" && !paused }
    var hotkeyLabel: String { Hotkeys.label(settings?.hotkey ?? "fn") }

    // MARK: Events

    private func handle(_ event: BackendEvent) {
        switch event {
        case .ready:
            Task { await hello() }
        case .modelState(let state, _, let message):
            modelState = state
            modelMessage = message
        case .modelProgress(let id, let downloaded, let total):
            downloads[id] = Download(downloaded: downloaded, total: total)
        case .modelInstalled(let m):
            downloads[m.id] = nil
            replace(m)
            // First model: activate it so dictation works right away.
            if settings?.activeModel == nil { activate(m.id) }
        case .modelCancelled(let id):
            downloads[id] = nil
            Task { await refreshModels() }
        case .modelError(let id, let message):
            downloads[id] = nil
            modelErrors[id] = message
            Task { await refreshModels() }
        case .recordingStarted:
            phase = .recording
            lastError = nil
            live = LiveText()
        case .locked:
            phase = .locked
        case .level(let v):
            levels.removeFirst()
            levels.append(v)
        case .partial(let text):
            live = text
        case .processing:
            phase = .processing
        case .transcribed(let d), .dismissed(let d):
            phase = .idle
            lastDictation = d
            if d.status != "empty" { insert(d) }
            Task { await refreshStats() }
        case .discarded:
            phase = .idle
        case .keyTest(let down, let actions):
            handleKeyTest(down: down, actions: actions)
        case .error(let code, let message):
            if code != "input_monitoring" || !Permission.inputMonitoring.granted {
                lastError = message
                lastErrorFix = switch code {
                case "input_monitoring", "no_accessibility", "no_audio": .permissions
                case "no_model": .models
                default: nil
                }
            }
            if phase != .idle && code != "input_monitoring" { phase = .idle }
        case .unknown:
            break
        }
    }

    private func hello() async {
        guard let h: Hello = try? await backend.request("hello") else { return }
        settings = h.settings
        models = h.models
        modelState = h.modelState
        paused = h.paused
        supportDir = URL(fileURLWithPath: h.supportDir)
        version = h.version
        downloads = [:]
        try? await backend.call("set_hf_token", args: ["token": HFToken.load()])
        // A backend restarted during onboarding must not record real dictations from the key test.
        if keyTestOn { try? await backend.call("key_test", args: ["on": true]) }
        await reloadHistory()
        await refreshStats()
    }

    private func replace(_ m: ModelInfo) {
        if let i = models.firstIndex(where: { $0.id == m.id }) { models[i] = m }
    }

    // MARK: Settings

    /// Applies a change locally right away, then sends the whole settings object to the backend.
    func update(_ change: (inout HushSettings) -> Void) {
        guard var s = settings else { return }
        change(&s)
        guard s != settings else { return }
        settings = s
        Task {
            if let saved: HushSettings = try? await backend.request("set_settings", args: ["patch": s]) { settings = saved }
        }
    }

    func setPaused(_ on: Bool) {
        paused = on
        Task { try? await backend.call("set_paused", args: ["paused": on]) }
    }

    func setHFToken(_ token: String) {
        let t = token.trimmingCharacters(in: .whitespacesAndNewlines)
        HFToken.save(t.isEmpty ? nil : t)
        Task { try? await backend.call("set_hf_token", args: ["token": t.isEmpty ? nil : t]) }
    }

    // MARK: Models

    func refreshModels() async {
        if let m: [ModelInfo] = try? await backend.request("list_models") { models = m }
    }

    func download(_ id: String) {
        modelErrors[id] = nil
        downloads[id] = Download(downloaded: 0, total: 0)
        Task { try? await backend.call("download_model", args: ["id": id]) }
    }

    func cancelDownload(_ id: String) {
        Task { try? await backend.call("cancel_download", args: ["id": id]) }
    }

    func delete(_ id: String) {
        Task {
            if let m: [ModelInfo] = try? await backend.request("delete_model", args: ["id": id]) { models = m }
            if let s: HushSettings = try? await backend.request("get_settings") { settings = s }
        }
    }

    func activate(_ id: String) {
        Task {
            if let s: HushSettings = try? await backend.request("activate_model", args: ["id": id]) { settings = s }
        }
    }

    // MARK: History

    func reloadHistory() async {
        hasMore = true
        dictations = []
        await loadMore()
    }

    func loadMore() async {
        guard hasMore, !loadingPage else { return }
        loadingPage = true
        defer { loadingPage = false }
        struct Args: Encodable { let query: String; let before: Double?; let limit: Int }
        let page: [Dictation] = (try? await backend.request(
            "history", args: Args(query: query, before: dictations.last?.createdAt, limit: 50))) ?? []
        dictations += page
        hasMore = page.count == 50
    }

    private func insert(_ d: Dictation) {
        if let i = dictations.firstIndex(where: { $0.id == d.id }) {
            dictations[i] = d
        } else if query.isEmpty || d.text.localizedCaseInsensitiveContains(query) {
            dictations.insert(d, at: 0)
        }
    }

    func refreshStats() async {
        if let s: Stats = try? await backend.request("stats") { stats = s }
    }

    func retranscribe(_ d: Dictation) async throws {
        let updated: Dictation = try await backend.request("retranscribe", args: ["id": d.id])
        insert(updated)
        await refreshStats()
    }

    func deleteDictation(_ d: Dictation) {
        dictations.removeAll { $0.id == d.id }
        Task {
            try? await backend.call("delete_dictation", args: ["id": d.id])
            await refreshStats()
        }
    }

    func clearHistory() {
        dictations = []
        Task {
            try? await backend.call("clear_history")
            await refreshStats()
        }
    }

    func copyLastDictation() {
        Task {
            guard let d: Dictation? = try? await backend.request("last_dictation"), let d else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(d.text, forType: .string)
        }
    }

    // MARK: Devices

    func devices() async -> [AudioDevice] {
        (try? await backend.request("list_devices")) ?? []
    }

    func micTest(_ on: Bool) {
        Task { try? await backend.call("mic_test", args: ["on": on]) }
    }

    /// While on, the backend reports key presses instead of recording. Starts over with nothing checked.
    func setKeyTest(_ on: Bool) {
        keyTestOn = on
        keyTest = KeyTest()
        lastError = nil
        Task { try? await backend.call("key_test", args: ["on": on]) }
    }

    func resetKeyTest() { keyTest = KeyTest() }

    private func handleKeyTest(down: Bool?, actions: [String]) {
        if actions.contains("lock") {
            keyTest.doubleTapped = true
            keyTest.locked = true
        } else if actions.contains("stop") {
            // A stop either ends the locked mode (on press) or ends a hold (on release).
            if keyTest.locked { keyTest.locked = false } else { keyTest.held = true }
        } else if actions.contains("cancel") {
            keyTest.locked = false
        }
        guard let down else { return }
        keyTest.pressed = down
        guard down, actions.contains("start") else { return }
        // Turns green while still held, as soon as the press is longer than a tap.
        pressCount += 1
        let press = pressCount
        let tapMax = Double(settings?.tapMaxMs ?? 250) / 1000
        Task {
            try? await Task.sleep(for: .seconds(tapMax))
            if press == pressCount, keyTest.pressed, !keyTest.locked { keyTest.held = true }
        }
    }
}

/// Hotkey names understood by the backend (dictate.KEY_MAP), with their labels.
enum Hotkeys {
    static let choices: [(id: String, label: String)] = [
        ("fn", "fn (Globe)"), ("alt_r", "Right Option"),
        ("cmd_r", "Right Command"), ("shift_r", "Right Shift"), ("f5", "F5"), ("f6", "F6"),
    ]

    static func label(_ id: String) -> String { choices.first { $0.id == id }?.label ?? id }
    static func short(_ id: String) -> String { id == "fn" ? "fn" : label(id) }
}
