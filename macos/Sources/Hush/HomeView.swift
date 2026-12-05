import AVFoundation
import Charts
import HushCore
import SwiftUI

struct HomeView: View {
    let model: AppModel
    let openSettings: (SettingsSection) -> Void
    @State private var search = ""
    @State private var player = AudioPlayer()

    private var firstName: String {
        NSFullUserName().split(separator: " ").first.map(String.init) ?? NSUserName()
    }

    var body: some View {
        HStack(alignment: .top, spacing: DS.Space.xl) {
            VStack(alignment: .leading, spacing: DS.Space.l) {
                Text("Welcome back, \(firstName)")
                    .font(.system(size: 28, weight: .semibold))
                    .padding(.top, 36)
                SearchField(text: $search)
                DictationList(model: model, player: player)
            }
            .frame(maxWidth: .infinity)
            VStack(spacing: DS.Space.l) {
                StatsCard(stats: model.stats)
                StatusCard(model: model, openSettings: openSettings)
            }
            .frame(width: 290)
            .padding(.top, 36)
        }
        .padding(.horizontal, DS.Space.xl)
        .task(id: search) {
            // Debounce: query the backend once typing pauses.
            guard search != model.query else { return }
            try? await Task.sleep(for: .milliseconds(250))
            model.query = search
            await model.reloadHistory()
        }
    }
}

private struct SearchField: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: DS.Space.s) {
            Image(systemName: "magnifyingglass").foregroundStyle(Palette.muted)
            TextField("Search dictations", text: $text).textFieldStyle(.plain)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain).foregroundStyle(Palette.muted)
            }
        }
        .padding(.horizontal, DS.Space.m).padding(.vertical, 8)
        .card(radius: DS.Radius.button)
    }
}

// MARK: - List

private struct DictationList: View {
    let model: AppModel
    let player: AudioPlayer

    var body: some View {
        if model.dictations.isEmpty {
            VStack(spacing: DS.Space.s) {
                Image(systemName: "waveform").font(.system(size: 30)).foregroundStyle(Palette.muted)
                Text(model.query.isEmpty ? "No dictations yet" : "No dictation matches “\(model.query)”")
                    .font(.headline)
                if model.query.isEmpty {
                    Text("Hold \(model.hotkeyLabel) anywhere, speak, release. The text lands at your cursor.")
                        .foregroundStyle(Palette.body)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: DS.Space.s, pinnedViews: .sectionHeaders) {
                    ForEach(groups, id: \.title) { group in
                        Section {
                            VStack(spacing: 0) {
                                ForEach(group.items) { d in
                                    DictationRow(model: model, player: player, dictation: d)
                                    if d.id != group.items.last?.id { Divider().overlay(Palette.border) }
                                }
                            }
                            .card()
                        } header: {
                            Text(group.title).sectionTitle()
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, DS.Space.s)
                                .background(Palette.background)
                        }
                    }
                    if model.hasMore {
                        ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding()
                            .onAppear { Task { await model.loadMore() } }
                    }
                }
                .padding(.bottom, DS.Space.xl)
            }
            .scrollIndicators(.automatic)
        }
    }

    /// Today, Yesterday, then the date; newest first (the backend already sorts).
    private var groups: [(title: String, items: [Dictation])] {
        let cal = Calendar.current
        var out: [(title: String, items: [Dictation])] = []
        for d in model.dictations {
            let title = cal.isDateInToday(d.date) ? "Today"
                : cal.isDateInYesterday(d.date) ? "Yesterday"
                : d.date.formatted(.dateTime.weekday(.wide).day().month(.wide).year().locale(Locale(identifier: "en_US")))
            if out.last?.title == title { out[out.count - 1].items.append(d) } else { out.append((title, [d])) }
        }
        return out
    }
}

private struct DictationRow: View {
    let model: AppModel
    let player: AudioPlayer
    let dictation: Dictation
    @State private var hovering = false
    @State private var copied = false
    @State private var working = false
    @State private var error: String?

    var body: some View {
        let d = dictation
        HStack(alignment: .top, spacing: DS.Space.l) {
            Text(d.date.formatted(.dateTime.hour().minute()))
                .font(.callout.monospacedDigit())
                .foregroundStyle(Palette.muted)
                .frame(width: 64, alignment: .leading)
            VStack(alignment: .leading, spacing: DS.Space.xs) {
                if d.isDismissed {
                    HStack(spacing: DS.Space.s) {
                        Text("Cancelled").italic().foregroundStyle(Palette.muted)
                        if d.audioPath != nil {
                            Button("Recover") { run { try await model.retranscribe(d) } }
                                .buttonStyle(.link).disabled(working || !model.canDictate)
                        }
                    }
                } else {
                    Text(d.text)
                        .foregroundStyle(Palette.text)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let error { Text(error).font(.caption).foregroundStyle(Palette.destructive) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, DS.Space.l).padding(.vertical, DS.Space.m)
        // Over the text, top right, only while hovered: the text keeps the full width.
        .overlay(alignment: .topTrailing) {
            if hovering || working || player.playing == d.id {
                actions
                    .padding(2)
                    .background(RoundedRectangle(cornerRadius: DS.Radius.button, style: .continuous).fill(Palette.surface))
                    .overlay(RoundedRectangle(cornerRadius: DS.Radius.button, style: .continuous).strokeBorder(Palette.border))
                    .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
                    .padding(.trailing, DS.Space.s).padding(.top, 6)
            }
        }
        .background(hovering ? Palette.surfaceHover.opacity(0.6) : .clear)
        .opacity(d.isDismissed ? 0.6 : 1)
        .onHover { hovering = $0 }
    }

    private var actions: some View {
        let d = dictation
        return HStack(spacing: 2) {
            if d.audioPath != nil {
                Button { player.toggle(d) } label: { Image(systemName: player.playing == d.id ? "stop.fill" : "play.fill") }
                    .help(player.playing == d.id ? "Stop" : "Play audio")
            }
            if !d.isDismissed {
                Button { copy(d.text) } label: { Image(systemName: copied ? "checkmark" : "doc.on.doc") }
                    .help("Copy")
            }
            if d.audioPath != nil, !d.isDismissed {
                Button { run { try await model.retranscribe(d) } } label: {
                    if working { ProgressView().controlSize(.mini) } else { Image(systemName: "arrow.clockwise") }
                }
                .help("Transcribe again with \(model.activeModel?.name ?? "the active model")")
                .disabled(working || !model.canDictate)
            }
            Button { model.deleteDictation(d) } label: { Image(systemName: "trash") }
                .help("Delete")
        }
        .buttonStyle(IconButtonStyle())
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        withAnimation { copied = true }
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            withAnimation { copied = false }
        }
    }

    private func run(_ action: @escaping () async throws -> Void) {
        working = true
        error = nil
        Task {
            do { try await action() } catch { self.error = error.localizedDescription }
            working = false
        }
    }
}

/// Plays one dictation's FLAC at a time.
@MainActor @Observable
final class AudioPlayer: NSObject, AVAudioPlayerDelegate {
    var playing: String?
    @ObservationIgnored private var player: AVAudioPlayer?

    func toggle(_ d: Dictation) {
        player?.stop()
        if playing == d.id { playing = nil; return }
        guard let path = d.audioPath, let p = try? AVAudioPlayer(contentsOf: URL(fileURLWithPath: path)) else { return }
        p.delegate = self
        p.play()
        player = p
        playing = d.id
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.playing = nil }
    }
}

// MARK: - Right column

private struct StatsCard: View {
    let stats: Stats?

    var body: some View {
        let s = stats
        VStack(alignment: .leading, spacing: DS.Space.l) {
            Text("Your dictation").sectionTitle()
            VStack(alignment: .leading, spacing: 2) {
                Text((s?.totalWords ?? 0).formatted())
                    .font(.system(size: 40, weight: .semibold)).monospacedDigit()
                    .contentTransition(.numericText())
                Text("words dictated").font(.callout).foregroundStyle(Palette.body)
            }
            HStack(alignment: .top) {
                metric("\(s?.wordsPerMinute ?? 0)", "words / min")
                metric("\(s?.streakDays ?? 0)", (s?.streakDays ?? 0) == 1 ? "day streak" : "days streak")
                metric((s?.wordsThisWeek ?? 0).formatted(), "this week")
            }
            Chart(s?.weeks ?? [], id: \.weekStart) { w in
                BarMark(x: .value("Week", w.weekStart), y: .value("Words", w.words))
                    .foregroundStyle(w.weekStart == s?.weeks.last?.weekStart ? Palette.accentText : Palette.lavender.opacity(0.4))
                    .cornerRadius(3)
            }
            .chartXAxis {
                AxisMarks { v in
                    AxisValueLabel {
                        if let str = v.as(String.self) { Text(weekLabel(str)).font(.system(size: 9)) }
                    }
                }
            }
            .chartYAxis(.hidden)
            .frame(height: 90)
            Text("Last 8 weeks").font(.caption).foregroundStyle(Palette.muted)
        }
        .padding(DS.Space.l)
        .glass()
    }

    private func metric(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 20, weight: .semibold)).monospacedDigit()
            Text(label).font(.caption).foregroundStyle(Palette.body)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func weekLabel(_ iso: String) -> String {
        guard let date = try? Date(iso, strategy: .iso8601.year().month().day()) else { return iso }
        return date.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "en_US")))
    }
}

private struct StatusCard: View {
    let model: AppModel
    let openSettings: (SettingsSection) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.m) {
            Text("Status").sectionTitle()
            row("cpu", "Model") {
                if let m = model.activeModel {
                    HStack(spacing: 6) {
                        Circle().fill(dotColor).frame(width: 7, height: 7)
                        Text(m.name)
                    }
                } else {
                    Button("Choose a model") { openSettings(.models) }.buttonStyle(.link).foregroundStyle(Palette.accentText)
                }
            }
            row("keyboard", "Shortcut") { Text(model.hotkeyLabel) }
            if model.paused {
                row("pause.circle", "Shortcut") { Text("Paused").foregroundStyle(Palette.warning) }
            }
            Divider().overlay(Palette.border)
            let key = Hotkeys.short(model.settings?.hotkey ?? "fn")
            VStack(alignment: .leading, spacing: 6) {
                hint("hand.point.down", "Hold \(key) to dictate")
                if model.settings?.doubleTapLock ?? true { hint("lock", "Double-tap \(key) to lock, press again to stop") }
                hint("escape", "Esc cancels")
            }
            if let err = model.lastError {
                let message = Text(err).font(.callout).foregroundStyle(Palette.destructive).fixedSize(horizontal: false, vertical: true)
                if let fix = model.lastErrorFix {
                    Button { openSettings(fix) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            message
                            Label("Open \(fix.title)", systemImage: "arrow.right")
                                .labelStyle(TrailingIconLabel())
                                .font(.callout.weight(.medium)).foregroundStyle(Palette.accentText)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).pointerStyle(.link)
                } else {
                    message
                }
            }
        }
        .padding(DS.Space.l)
        .card(radius: DS.Radius.tile)
    }

    private var dotColor: Color {
        switch model.modelState {
        case "ready": Palette.success
        case "loading": Palette.warning
        default: Palette.destructive
        }
    }

    private func row<V: View>(_ icon: String, _ title: String, @ViewBuilder value: () -> V) -> some View {
        HStack {
            Label(title, systemImage: icon).foregroundStyle(Palette.body)
            Spacer()
            value()
        }
        .font(.callout)
    }

    private func hint(_ icon: String, _ text: String) -> some View {
        Label(text, systemImage: icon).font(.caption).foregroundStyle(Palette.body)
    }
}

/// Title, then the icon (SwiftUI's default puts the icon first).
private struct TrailingIconLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) { configuration.title; configuration.icon.font(.caption.weight(.semibold)) }
    }
}
