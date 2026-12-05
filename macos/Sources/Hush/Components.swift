import HushCore
import SwiftUI

/// Permission status with a button to grant it. Polls once a second: macOS sends no notification.
struct PermissionRow: View {
    let permission: Permission
    @State private var granted = false

    var body: some View {
        HStack(spacing: DS.Space.m) {
            Image(systemName: granted ? "checkmark.circle.fill" : "circle.dashed")
                .font(.system(size: 18))
                .foregroundStyle(granted ? Palette.success : Palette.muted)
            VStack(alignment: .leading, spacing: 2) {
                Text(permission.title).font(.body.weight(.medium))
                Text(permission.reason).font(.callout).foregroundStyle(Palette.body)
            }
            Spacer()
            if granted {
                Text("Granted").font(.callout).foregroundStyle(Palette.success)
            } else {
                Button("Grant…") { permission.request() }.buttonStyle(HushButtonStyle(prominent: true))
            }
            Button("Open System Settings") { permission.openSettings() }.buttonStyle(HushButtonStyle())
        }
        .task {
            while !Task.isCancelled {
                granted = permission.granted
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }
}

/// fn key check: "Press fn key to" must be "Do Nothing", or macOS opens its own popup.
struct FnKeyRow: View {
    /// Onboarding: a card shown only while the setting is wrong (the key checks below prove the rest).
    var onlyWhenWrong = false
    @State private var ok = FnKey.doesNothing

    var body: some View {
        VStack(spacing: 0) {
            if onlyWhenWrong {
                if !ok { row.padding(DS.Space.m).card() }
            } else {
                row
            }
        }
        .task {
            while !Task.isCancelled {
                ok = FnKey.doesNothing
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var row: some View {
        HStack(spacing: DS.Space.m) {
            Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.circle")
                .font(.system(size: 18))
                .foregroundStyle(ok ? Palette.success : Palette.warning)
            VStack(alignment: .leading, spacing: 2) {
                Text("Press fn key to: Do Nothing").font(.body.weight(.medium))
                Text(ok ? "The fn key is free for dictation."
                        : "System Settings › Keyboard › “Press fn key to” › Do Nothing.")
                    .font(.callout).foregroundStyle(Palette.body)
            }
            Spacer()
            if !ok { Button("Open Keyboard Settings") { FnKey.openKeyboardSettings() }.buttonStyle(HushButtonStyle()) }
        }
    }
}

/// One gesture of the onboarding key check: red until the backend saw it, then green.
struct KeyCheckRow: View {
    let title: String
    let detail: String
    let done: Bool
    /// The gesture is happening right now (key held, or locked mode on).
    let live: Bool

    var body: some View {
        HStack(spacing: DS.Space.m) {
            Image(systemName: done ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.system(size: 18))
                .foregroundStyle(done ? Palette.success : Palette.destructive)
                .contentTransition(.symbolEffect(.replace))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium))
                Text(detail).font(.callout).foregroundStyle(Palette.body).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            Text(live ? "Listening…" : (done ? "Works" : "Not detected yet"))
                .font(.callout.weight(.medium))
                .foregroundStyle(live ? Palette.accentText : (done ? Palette.success : Palette.muted))
        }
        .padding(DS.Space.m)
        .animation(DS.spring, value: done)
        .accessibilityElement(children: .combine)
    }
}

/// One catalog model: description, languages, licence, size, and download / delete / activate.
struct ModelRow: View {
    let model: AppModel
    let info: ModelInfo
    var recommended = false
    @State private var confirmDelete = false

    var body: some View {
        let active = model.settings?.activeModel == info.id
        VStack(alignment: .leading, spacing: DS.Space.s) {
            HStack(spacing: DS.Space.s) {
                Text(info.name).font(.headline)
                if recommended { tag("Recommended", Palette.lavender) }
                if active { tag(model.modelState == "loading" ? "Loading…" : "Active", Palette.accentText) }
                if info.gated { tag("License required", Palette.warning) }
                Spacer()
                actions(active: active)
            }
            Text(info.note).font(.callout).foregroundStyle(Palette.body).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: DS.Space.m) {
                Label(languagesLabel, systemImage: "globe")
                Label(info.license, systemImage: "doc.text")
                Label(info.installed ? formatBytes(info.sizeOnDisk) : "~\(formatBytes(info.approxBytes))", systemImage: "internaldrive")
                Link(destination: URL(string: info.url)!) { Label("Hugging Face", systemImage: "arrow.up.right.square") }
                    .pointerStyle(.link)
            }
            .font(.caption).foregroundStyle(Palette.muted)
            if let d = model.downloads[info.id] {
                ProgressView(value: d.total > 0 ? min(Double(d.downloaded) / Double(d.total), 1) : 0)
                Text(d.total > 0 ? "\(formatBytes(d.downloaded)) of \(formatBytes(d.total))" : "Starting download…")
                    .font(.caption).foregroundStyle(Palette.muted).monospacedDigit()
            }
            if let err = model.modelErrors[info.id] {
                Text(err).font(.callout).foregroundStyle(Palette.destructive)
            }
            if active, model.modelState == "error", let msg = model.modelMessage {
                Text("Failed to load: \(msg)").font(.callout).foregroundStyle(Palette.destructive)
            }
        }
        .padding(DS.Space.l)
        .card()
        .confirmationDialog("Delete \(info.name)?", isPresented: $confirmDelete) {
            Button("Delete \(formatBytes(info.sizeOnDisk))", role: .destructive) { model.delete(info.id) }
        } message: {
            Text("The model files are removed from disk. You can download it again later.")
        }
    }

    @ViewBuilder private func actions(active: Bool) -> some View {
        if model.downloads[info.id] != nil {
            Button("Cancel") { model.cancelDownload(info.id) }.buttonStyle(HushButtonStyle())
        } else if info.installed {
            if !active { Button("Use") { model.activate(info.id) }.buttonStyle(HushButtonStyle(prominent: true)) }
            Button("Delete") { confirmDelete = true }.buttonStyle(HushButtonStyle(destructive: true))
        } else {
            Button("Download") { model.download(info.id) }.buttonStyle(HushButtonStyle(prominent: !info.gated || HFToken.load() != nil))
        }
    }

    private var languagesLabel: String {
        info.autoDetect ? "\(info.languages.count) languages, auto-detect" : "\(info.languages.count) languages"
    }

    private func tag(_ text: String, _ color: Color) -> some View {
        Text(text).font(.caption.weight(.semibold)).foregroundStyle(color)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.14)))
    }
}

/// Animated bars from the latest microphone levels.
struct Waveform: View {
    let levels: [Double]
    var color: Color = Palette.lavender
    var barWidth: CGFloat = 3

    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(Array(levels.enumerated()), id: \.offset) { _, v in
                Capsule().fill(color)
                    .frame(width: barWidth, height: max(3, CGFloat(v) * 26))
            }
        }
        .animation(.easeOut(duration: 0.08), value: levels)
    }
}

/// Display name of a language code ("fr" → "French").
func languageName(_ code: String) -> String {
    Locale(identifier: "en").localizedString(forLanguageCode: code) ?? code
}
