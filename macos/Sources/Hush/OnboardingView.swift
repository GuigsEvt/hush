import HushCore
import SwiftUI

/// First launch: permissions, fn key, model download, then a guided try.
struct OnboardingView: View {
    let model: AppModel
    @State private var step = 0
    @State private var tryText = ""
    @FocusState private var tryFocused: Bool

    private let titles = ["Permissions", "Dictation key", "Speech model", "Try it"]

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.l) {
            HStack {
                ForEach(titles.indices, id: \.self) { i in
                    Capsule().fill(i <= step ? Palette.accentText : Palette.border).frame(height: 4)
                }
            }
            Text(titles[step]).font(.system(size: 24, weight: .semibold))
            Group {
                switch step {
                case 0: permissions
                case 1: fnKey
                case 2: models
                default: tryIt
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            HStack {
                if step > 0 { Button("Back") { step -= 1 }.buttonStyle(HushButtonStyle()) }
                Spacer()
                if step < 3 {
                    // The key step has no way forward until both gestures were seen.
                    if step == 2 && model.installedModels.isEmpty {
                        // No model yet: the app works without one, and a banner points to Settings › Models.
                        Button("Skip for now") { step += 1 }.buttonStyle(HushButtonStyle())
                    } else if step != 1 || (model.keyTest.held && model.keyTest.doubleTapped) {
                        Button("Continue") { step += 1 }
                            .buttonStyle(HushButtonStyle(prominent: true))
                    }
                } else {
                    Button("Done") { model.update { $0.onboardingDone = true } }
                        .buttonStyle(HushButtonStyle(prominent: true))
                }
            }
        }
        .padding(DS.Space.xl)
        .frame(width: 680, height: 560)
        .background(Palette.background)
        .foregroundStyle(Palette.text)
    }

    private var permissions: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            Text("\(Brand.name) runs entirely on this Mac. It needs three permissions to listen while you hold the key and to paste the text.")
                .foregroundStyle(Palette.body)
            ForEach(Permission.allCases) { p in
                PermissionRow(permission: p).padding(DS.Space.m).card()
            }
            Text("After granting Input Monitoring, macOS may ask you to quit and reopen \(Brand.name).")
                .font(.callout).foregroundStyle(Palette.muted)
        }
    }

    private var fnKey: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            Text("Hold the key to dictate, release to paste. Double-tap it to keep recording hands-free, press it again to stop. Esc cancels.")
                .foregroundStyle(Palette.body)
            HStack {
                Text("Dictation key")
                Spacer()
                Picker("", selection: Binding(get: { model.settings?.hotkey ?? "fn" },
                                              set: { v in model.update { $0.hotkey = v }; model.resetKeyTest() })) {
                    ForEach(Hotkeys.choices, id: \.id) { Text($0.label).tag($0.id) }
                }
                .labelsHidden().frame(width: 200)
            }
            .padding(DS.Space.m).card()
            if model.settings?.hotkey == "fn" { FnKeyRow(onlyWhenWrong: true) }
            VStack(spacing: 0) {
                KeyCheckRow(title: "Hold \(model.hotkeyLabel)",
                            detail: "Press and keep holding the key.",
                            done: model.keyTest.held, live: model.keyTest.pressed && !model.keyTest.locked)
                Divider().padding(.horizontal, DS.Space.m)
                KeyCheckRow(title: "Double-press \(model.hotkeyLabel)",
                            detail: "Two quick presses, less than a second apart. It keeps listening until you press the key again.",
                            done: model.keyTest.doubleTapped, live: model.keyTest.locked)
            }
            .card()
            if let err = model.lastError { Text(err).font(.callout).foregroundStyle(Palette.destructive) }
        }
        .onAppear { model.setKeyTest(true) }
        .onDisappear { model.setKeyTest(false) }
    }

    private var models: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DS.Space.m) {
                Text("Speech recognition runs locally. Download one model to start; you can add others later in Settings.")
                    .foregroundStyle(Palette.body)
                ForEach(model.models) { m in ModelRow(model: model, info: m, recommended: m.id == "parakeet-v3") }
                VStack(alignment: .leading, spacing: DS.Space.s) {
                    Text("Hugging Face token").sectionTitle()
                    HFTokenField(model: model).padding(DS.Space.l).card()
                    Text(HFTokenField.footer).font(.caption).foregroundStyle(Palette.muted).padding(.horizontal, DS.Space.xs)
                }
                .padding(.top, DS.Space.s)
            }
        }
    }

    private var tryIt: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            Text(model.installedModels.isEmpty ? "No speech model yet: download one in Settings › Models, then dictate anywhere."
                 : model.canDictate ? "Click in the box, hold \(model.hotkeyLabel) and say something. Release to see the text appear."
                 : "Waiting for the model to load…")
                .foregroundStyle(Palette.body)
            TextEditor(text: $tryText)
                .font(.title3)
                .scrollContentBackground(.hidden)
                .focused($tryFocused)
                .padding(DS.Space.m)
                .frame(height: 160)
                .card()
            HStack(spacing: DS.Space.s) {
                switch model.phase {
                case .recording, .locked:
                    Waveform(levels: Array(model.levels.suffix(20))).frame(height: 28)
                    Text(model.phase == .locked ? "Locked, press the key to stop" : "Listening…").foregroundStyle(Palette.body)
                case .processing:
                    ProgressView().controlSize(.small)
                    Text("Transcribing…").foregroundStyle(Palette.body)
                case .idle:
                    if let err = model.lastError { Text(err).foregroundStyle(Palette.destructive) }
                }
            }
            .frame(height: 30)
        }
        .onAppear { tryFocused = true }
    }
}
