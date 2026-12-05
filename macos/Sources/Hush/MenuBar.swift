import HushCore
import SwiftUI

/// Menu bar icon: idle, recording, locked, transcribing, error.
struct MenuBarIcon: View {
    let model: AppModel

    var body: some View {
        Image(systemName: symbol(model))
            .accessibilityLabel(Brand.name)
    }

    static func state(_ model: AppModel) -> String {
        if case .failed = model.backendStatus { return "error" }
        if model.modelState == "error" { return "error" }
        if model.paused { return "paused" }
        switch model.phase {
        case .recording: return "recording"
        case .locked: return "locked"
        case .processing: return "processing"
        case .idle: return "idle"
        }
    }

    private func symbol(_ model: AppModel) -> String {
        switch Self.state(model) {
        case "error": "exclamationmark.triangle.fill"
        case "paused": "pause.circle"
        case "recording": "waveform.circle.fill"
        case "locked": "lock.circle.fill"
        case "processing": "ellipsis.circle"
        default: "waveform"
        }
    }
}

struct MenuBarMenu: View {
    let model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Text(statusLine)
        Divider()
        Button("Copy Last Dictation") { model.copyLastDictation() }
            .keyboardShortcut("c", modifiers: [.command, .shift])
        Toggle("Pause Shortcut", isOn: Binding(get: { model.paused }, set: { model.setPaused($0) }))
        Divider()
        Button("Open \(Brand.name)") { openMain() }
            .keyboardShortcut("o")
        Divider()
        Button("Quit \(Brand.name)") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private var statusLine: String {
        if case .failed = model.backendStatus { return "Backend stopped" }
        guard let m = model.activeModel else { return "No model selected" }
        switch model.modelState {
        case "loading": return "Loading \(m.name)…"
        case "error": return "\(m.name) failed to load"
        default: return "Model: \(m.name)"
        }
    }

    private func openMain() {
        model.openMainWindow = { openWindow(id: "main") }
        openWindow(id: "main")
        NSApp.activate()
    }
}
