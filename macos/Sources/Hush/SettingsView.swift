import HushCore
import SwiftUI

enum SettingsSection: String, CaseIterable, Identifiable {
    case general, recording, models, language, history, permissions, about
    var id: String { rawValue }

    var title: String { rawValue.capitalized }

    var icon: String {
        switch self {
        case .general: "gearshape"
        case .recording: "mic"
        case .models: "cpu"
        case .language: "globe"
        case .history: "clock.arrow.circlepath"
        case .permissions: "lock.shield"
        case .about: "info.circle"
        }
    }
}

struct SettingsView: View {
    let model: AppModel
    @Binding var section: SettingsSection

    var body: some View {
        HStack(alignment: .top, spacing: DS.Space.xl) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Settings").font(.system(size: 28, weight: .semibold)).padding(.bottom, DS.Space.m)
                ForEach(SettingsSection.allCases) { s in
                    Button { section = s } label: {
                        Label {
                            Text(s.title)
                        } icon: {
                            Image(systemName: s.icon).foregroundStyle(section == s ? Palette.accentText : Palette.body)
                        }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, DS.Space.s).padding(.vertical, 6)
                            .foregroundStyle(section == s ? Palette.text : Palette.body)
                            .background(RoundedRectangle(cornerRadius: DS.Radius.button, style: .continuous)
                                .fill(section == s ? Palette.surfaceHover : .clear))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).pointerStyle(.link)
                }
            }
            .frame(width: 170)
            .padding(.top, 36)
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.l) {
                    if model.settings != nil {
                        switch section {
                        case .general: GeneralSettings(model: model)
                        case .recording: RecordingSettings(model: model)
                        case .models: ModelSettings(model: model)
                        case .language: LanguageSettings(model: model)
                        case .history: HistorySettings(model: model)
                        case .permissions: PermissionSettings()
                        case .about: AboutSettings(model: model)
                        }
                    } else {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                }
                .padding(.top, 36 + 46).padding(.bottom, DS.Space.xl)
                .frame(maxWidth: 640, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, DS.Space.xl)
    }
}

// MARK: - Building blocks

/// Titled group of rows on a card.
private struct SettingsGroup<Content: View>: View {
    let title: String
    var footer: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            Text(title).sectionTitle()
            VStack(alignment: .leading, spacing: DS.Space.m) { content }
                .padding(DS.Space.l)
                .frame(maxWidth: .infinity, alignment: .leading)
                .card()
            if let footer { Text(footer).font(.caption).foregroundStyle(Palette.muted).padding(.horizontal, DS.Space.xs) }
        }
    }
}

private struct Row<Control: View>: View {
    let title: String
    var detail: String? = nil
    @ViewBuilder var control: Control

    var body: some View {
        HStack(alignment: .center, spacing: DS.Space.l) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail { Text(detail).font(.caption).foregroundStyle(Palette.body).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: DS.Space.l)
            control
        }
    }
}

/// Binding to one settings field, saved through the backend on change.
@MainActor
private func setting<T>(_ model: AppModel, _ key: WritableKeyPath<HushSettings, T>, _ fallback: T) -> Binding<T> {
    Binding(get: { model.settings?[keyPath: key] ?? fallback },
            set: { v in model.update { $0[keyPath: key] = v } })
}

// MARK: - Sections

private struct GeneralSettings: View {
    let model: AppModel
    @State private var loginItem = LoginItem.enabled
    @State private var loginError: String?

    var body: some View {
        SettingsGroup(title: "Startup") {
            Row(title: "Launch at login") {
                Toggle("", isOn: Binding(get: { loginItem }, set: { on in
                    do { try LoginItem.set(on); loginError = nil } catch { loginError = error.localizedDescription }
                    loginItem = LoginItem.enabled
                })).labelsHidden().toggleStyle(.switch)
            }
            if let loginError { Text(loginError).font(.caption).foregroundStyle(Palette.destructive) }
            Row(title: "Show icon in the menu bar") {
                Toggle("", isOn: setting(model, \.showMenuBarIcon, true)).labelsHidden().toggleStyle(.switch)
            }
        }
        SettingsGroup(title: "Feedback") {
            Row(title: "Sounds", detail: "A short sound when recording starts and stops.") {
                Toggle("", isOn: setting(model, \.sounds, true)).labelsHidden().toggleStyle(.switch)
            }
            Row(title: "Overlay", detail: "A small pill at the bottom of the screen while you dictate.") {
                Toggle("", isOn: setting(model, \.showOverlay, true)).labelsHidden().toggleStyle(.switch)
            }
        }
        SettingsGroup(title: "Output") {
            Row(title: "After transcription") {
                Picker("", selection: setting(model, \.autoPaste, true)) {
                    Text("Paste at the cursor").tag(true)
                    Text("Copy to clipboard only").tag(false)
                }
                .labelsHidden().frame(width: 210)
            }
            Row(title: "Add a space after each dictation") {
                Toggle("", isOn: setting(model, \.trailingSpace, true)).labelsHidden().toggleStyle(.switch)
            }
            Row(title: "Numbers as digits", detail: "Parakeet writes numbers in words: \"1952\" instead of \"mille neuf cent cinquante-deux\". Small numbers stay in words.") {
                Toggle("", isOn: setting(model, \.numbersAsDigits, true)).labelsHidden().toggleStyle(.switch)
            }
        }
    }
}

private struct RecordingSettings: View {
    let model: AppModel
    @State private var devices: [AudioDevice] = []

    var body: some View {
        SettingsGroup(title: "Microphone", footer: "Bluetooth headsets switch to a low-quality mode while their microphone is in use. The built-in microphone usually transcribes better.") {
            Row(title: "Input") {
                Picker("", selection: setting(model, \.device, nil)) {
                    Text("System default").tag(String?.none)
                    ForEach(devices) { d in Text(d.name).tag(Optional(d.name)) }
                }
                .labelsHidden().frame(width: 260)
            }
            HStack(spacing: DS.Space.m) {
                Image(systemName: "mic.fill").foregroundStyle(Palette.muted)
                LevelMeter(level: model.levels.last ?? 0)
            }
        }
        .task {
            devices = await model.devices()
            model.micTest(true)
        }
        .onDisappear { model.micTest(false) }
        .onChange(of: model.settings?.device) {
            // The backend reopens the microphone: restart the meter on the new one.
            model.micTest(false)
            model.micTest(true)
        }

        SettingsGroup(title: "Shortcut") {
            Row(title: "Dictation key", detail: "Hold to dictate, release to paste.") {
                Picker("", selection: setting(model, \.hotkey, "fn")) {
                    ForEach(Hotkeys.choices, id: \.id) { Text($0.label).tag($0.id) }
                }
                .labelsHidden().frame(width: 200)
            }
            Row(title: "Double-tap to lock", detail: "Two quick presses keep recording hands-free until the next press.") {
                Toggle("", isOn: setting(model, \.doubleTapLock, true)).labelsHidden().toggleStyle(.switch)
            }
        }
        SettingsGroup(title: "Silence", footer: "Recordings quieter than this are not transcribed and nothing is pasted. Speech models tend to invent text on silence.") {
            let db = setting(model, \.silenceThresholdDb, -45)
            Row(title: "Silence threshold") {
                HStack {
                    Slider(value: Binding(get: { db.wrappedValue }, set: { db.wrappedValue = $0.rounded() }), in: -70 ... -20).frame(width: 200)
                    Text("\(Int(db.wrappedValue)) dB").monospacedDigit().foregroundStyle(Palette.body).frame(width: 52, alignment: .trailing)
                }
            }
        }
    }
}

/// Horizontal level bar, -60 dBFS to 0 dBFS.
private struct LevelMeter: View {
    let level: Double

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Palette.surfaceHover)
                Capsule()
                    .fill(LinearGradient(colors: [Palette.lavender, Palette.accentText], startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(4, geo.size.width * level))
            }
        }
        .frame(height: 8)
        .animation(.easeOut(duration: 0.08), value: level)
    }
}

private struct ModelSettings: View {
    let model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.s) {
            Text("Speech models").sectionTitle()
            ForEach(model.models) { m in ModelRow(model: model, info: m, recommended: m.id == "parakeet-v3") }
        }
        SettingsGroup(title: "Hugging Face token", footer: HFTokenField.footer) { HFTokenField(model: model) }
    }
}

/// Hugging Face token, kept in the keychain: optional for open models (faster, more reliable
/// downloads), required for Cohere Transcribe. Shared by Settings and onboarding.
struct HFTokenField: View {
    let model: AppModel
    @State private var token = HFToken.load() ?? ""
    @State private var saved = false

    static let footer = "Optional for Parakeet and Whisper: faster, more reliable downloads. Required for Cohere Transcribe, after accepting its license. Stored in your keychain."

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            HStack {
                SecureField("hf_…", text: $token).textFieldStyle(.roundedBorder)
                Button(saved ? "Saved" : "Save") {
                    model.setHFToken(token)
                    saved = true
                }
                .buttonStyle(HushButtonStyle(prominent: true))
                .disabled(saved)
            }
            .onChange(of: token) { saved = false }
            HStack(spacing: DS.Space.l) {
                Link("Create a token", destination: URL(string: "https://huggingface.co/settings/tokens")!)
                Link("Accept the Cohere license", destination: URL(string: "https://huggingface.co/CohereLabs/cohere-transcribe-03-2026")!)
            }
            .font(.callout).foregroundStyle(Palette.accentText).pointerStyle(.link)
        }
    }
}

private struct LanguageSettings: View {
    let model: AppModel

    var body: some View {
        if let m = model.activeModel {
            let lang = setting(model, \.language, "auto")
            SettingsGroup(title: "Spoken language", footer: footer(m)) {
                Row(title: "Language", detail: m.name) {
                    Picker("", selection: Binding(get: { m.fixedLanguage && lang.wrappedValue == "auto" ? "fr" : lang.wrappedValue },
                                                  set: { lang.wrappedValue = $0 })) {
                        if m.autoDetect { Text("Auto-detect").tag("auto") }
                        ForEach(m.languages.sorted { languageName($0) < languageName($1) }, id: \.self) { code in
                            Text(languageName(code)).tag(code)
                        }
                    }
                    .labelsHidden().frame(width: 220)
                    .disabled(m.backend == "parakeet")
                }
            }
            SettingsGroup(title: "Translation") {
                Row(title: "Translate to English",
                    detail: m.translate ? "Speak any language, get English text." : "Only available with Whisper.") {
                    Toggle("", isOn: setting(model, \.translate, false)).labelsHidden().toggleStyle(.switch)
                        .disabled(!m.translate)
                }
            }
        } else {
            SettingsGroup(title: "Spoken language") {
                Text("Choose a model first: the available languages depend on it.").foregroundStyle(Palette.body)
            }
        }
    }

    private func footer(_ m: ModelInfo) -> String {
        switch m.backend {
        case "parakeet": "Parakeet detects the language on its own among \(m.languages.count) European languages."
        case "cohere": "Cohere Transcribe needs to know the language you speak."
        default: "Auto-detect works well; a fixed language is a little faster and more reliable on short phrases."
        }
    }
}

private struct HistorySettings: View {
    let model: AppModel
    @State private var confirmClear = false

    var body: some View {
        SettingsGroup(title: "Audio", footer: "Text is always kept. Audio lets you play back, recover a cancelled dictation, or transcribe it again.") {
            Row(title: "Keep audio recordings") {
                Picker("", selection: setting(model, \.audioRetentionDays, 30)) {
                    Text("7 days").tag(Int?.some(7))
                    Text("30 days").tag(Int?.some(30))
                    Text("Forever").tag(Int?.none)
                }
                .labelsHidden().frame(width: 140)
            }
        }
        SettingsGroup(title: "Data") {
            Row(title: "Open the data folder", detail: model.supportDir?.path) {
                Button("Show in Finder") { if let d = model.supportDir { NSWorkspace.shared.open(d) } }
                    .buttonStyle(HushButtonStyle())
            }
            Row(title: "Clear history", detail: "Deletes every dictation and its audio.") {
                Button("Clear…") { confirmClear = true }.buttonStyle(HushButtonStyle(destructive: true))
            }
        }
        .confirmationDialog("Clear the whole history?", isPresented: $confirmClear) {
            Button("Clear History", role: .destructive) { model.clearHistory() }
        } message: {
            Text("All dictations and recordings are deleted. This cannot be undone.")
        }
    }
}

private struct PermissionSettings: View {
    var body: some View {
        SettingsGroup(title: "Privacy") {
            ForEach(Permission.allCases) { p in PermissionRow(permission: p) }
        }
        SettingsGroup(title: "fn key") { FnKeyRow() }
        SettingsGroup(title: "Troubleshooting") {
            Text("Text pasted twice? Another dictation app is listening to the same key. Quit it or pick another key in Recording.")
                .foregroundStyle(Palette.body)
            Text("Nothing happens when you hold the key? Check Input Monitoring above, then quit and reopen \(Brand.name).")
                .foregroundStyle(Palette.body)
        }
    }
}

private struct AboutSettings: View {
    let model: AppModel

    var body: some View {
        SettingsGroup(title: Brand.name) {
            Row(title: "Version") { Text(appVersion).foregroundStyle(Palette.body).textSelection(.enabled) }
            Row(title: "Source code", detail: "MIT license") {
                Link("GitHub", destination: Brand.repository).foregroundStyle(Palette.accentText).pointerStyle(.link)
            }
            Text("Everything runs on this Mac. No account, no cloud, no quota.").foregroundStyle(Palette.body)
        }
        SettingsGroup(title: "Model licenses") {
            ForEach(model.models) { m in
                Row(title: m.name) {
                    Link(m.license, destination: URL(string: m.url)!).foregroundStyle(Palette.accentText).pointerStyle(.link)
                }
            }
        }
    }

    private var appVersion: String {
        let app = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
        return model.version.isEmpty ? app : "\(app) (engine \(model.version))"
    }
}
