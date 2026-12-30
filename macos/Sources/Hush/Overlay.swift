import AppKit
import HushCore
import SwiftUI

/// What the pill shows. `nil` hides it.
enum OverlayMode: Equatable { case recording, locked, processing }

@MainActor @Observable
final class OverlayState {
    var mode: OverlayMode?
    var shown = false
}

/// Dark pill at the top centre of the screen while dictating: the brand mark, a live wave and three
/// lime dots; under it, with a model that writes while it listens, the text so far. A non-activating
/// panel: it never takes focus from the app being dictated into and ignores the mouse.
@MainActor
final class OverlayController {
    private let model: AppModel
    private let panel: NSPanel
    private let state = OverlayState()
    private var hideGeneration = 0
    /// Room for the pill, the live text under it and their shadows; the panel itself is transparent.
    private static let size = NSSize(width: 560, height: 190)

    init(model: AppModel) {
        self.model = model
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: Self.size),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        let host = NSHostingView(rootView: OverlayPill(model: model, state: state))
        host.frame = NSRect(origin: .zero, size: Self.size)
        host.sizingOptions = []  // the panel keeps its size: the live text must not resize it
        panel.contentView = host
        observe()
    }

    /// Re-evaluates the mode whenever the phase, the key test or the setting changes.
    private func observe() {
        withObservationTracking {
            update(mode: currentMode)
        } onChange: { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.observe() } }
        }
    }

    private var currentMode: OverlayMode? {
        guard model.settings?.showOverlay ?? true else { return nil }
        switch model.phase {
        case .recording: return .recording
        case .locked: return .locked
        case .processing: return .processing
        case .idle:
            // Onboarding key test: nothing is recorded, but the pill shows the key is seen.
            if model.keyTest.locked { return .locked }
            return model.keyTest.pressed ? .recording : nil
        }
    }

    private func update(mode: OverlayMode?) {
        hideGeneration += 1
        if let mode {
            state.mode = mode
            if !panel.isVisible {
                position()
                panel.orderFrontRegardless()
            }
            withAnimation(.spring(response: 0.32, dampingFraction: 0.78)) { state.shown = true }
        } else if state.shown {
            withAnimation(.easeIn(duration: 0.18)) { state.shown = false }
            let generation = hideGeneration
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.hideGeneration == generation else { return }
                    self.panel.orderOut(nil)
                    self.state.mode = nil
                }
            }
        }
    }

    /// Top centre, just under the menu bar, of the screen holding the mouse pointer (where the user is looking).
    private func position() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        guard let area = screen?.visibleFrame else { return }
        panel.setFrameOrigin(NSPoint(x: area.midX - Self.size.width / 2, y: area.maxY - Self.size.height))
    }
}

private struct OverlayPill: View {
    let model: AppModel
    let state: OverlayState

    /// Characters of live text shown: about three lines.
    private static let liveLimit = 170

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                BrandMark(size: 24)
                if state.mode == .locked {
                    Image(systemName: "lock.fill").font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.accent)
                }
                wave
                BrandDots(fast: state.mode == .processing)
            }
            .padding(.leading, 6).padding(.trailing, 14)
            .frame(height: 36)
            .background { glass(Capsule()) }
            if let liveText {
                liveCard(liveText).transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.18), value: liveText)
        .environment(\.colorScheme, .dark)
        .scaleEffect(state.shown ? 1 : 0.85, anchor: .top)
        .offset(y: state.shown ? 0 : -14)
        .opacity(state.shown ? 1 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.top, 6)
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: state.mode)
    }

    /// Live microphone levels while recording; a gentle synthetic wave during the key test
    /// (nothing is recorded then); flat while transcribing.
    @ViewBuilder private var wave: some View {
        let color = Color(hex: 0xE9E3EE)
        if state.mode == .processing {
            Waveform(levels: Array(repeating: 0.06, count: 18), color: color.opacity(0.5), barWidth: 2.5)
        } else if model.phase == .idle {
            TimelineView(.animation) { context in
                let t = context.date.timeIntervalSinceReferenceDate
                Waveform(levels: (0..<18).map { i in 0.25 + 0.35 * abs(sin(t * 3 + Double(i) * 0.55)) },
                         color: color, barWidth: 2.5)
            }
        } else {
            Waveform(levels: Array(model.levels.suffix(18)), color: color, barWidth: 2.5)
        }
    }

    /// The text so far: final sentences in full, the open one dimmer since it can still change.
    private var liveText: AttributedString? {
        guard model.phase != .idle, !model.live.isEmpty else { return nil }
        let live = model.live.suffix(Self.liveLimit)
        let color = Color(hex: 0xF7F3EE)
        var text = AttributedString(live.text)
        text.foregroundColor = color
        var tail = AttributedString((live.text.isEmpty || live.tail.isEmpty ? "" : " ") + live.tail)
        tail.foregroundColor = color.opacity(0.55)
        return text + tail
    }

    /// Hugs a short text; once it needs more than a line, keeps one width so the card does not jitter.
    private func liveCard(_ text: AttributedString) -> some View {
        ViewThatFits(in: .horizontal) {
            Text(text).lineLimit(1).fixedSize()
            Text(text).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 14, weight: .medium))
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background { glass(RoundedRectangle(cornerRadius: 16, style: .continuous)) }
        .frame(maxWidth: 480)
    }

    @ViewBuilder private func glass(_ shape: some InsettableShape) -> some View {
        if #available(macOS 26.0, *) {
            shape.fill(Color(hex: 0x0E0D10).opacity(0.55)).glassEffect(.regular, in: shape)
                .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
        } else {
            shape.fill(.ultraThinMaterial)
                .overlay(shape.fill(Color(hex: 0x0E0D10).opacity(0.75)))
                .overlay(shape.strokeBorder(.white.opacity(0.1), lineWidth: 1))
                .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
        }
    }
}

/// Three lime dots taken from the icon's dot, lighting up in turn; quicker while transcribing.
private struct BrandDots: View {
    var fast = false

    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSinceReferenceDate * (fast ? 4.5 : 2.2)
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { i in
                    let wave = (sin(t - Double(i) * 0.9) + 1) / 2  // 0...1, shifted per dot
                    Circle()
                        .fill(Palette.accent)
                        .frame(width: 5, height: 5)
                        .opacity(0.35 + 0.65 * wave)
                        .scaleEffect(0.8 + 0.3 * wave)
                        .offset(y: fast ? -2 * wave : 0)
                }
            }
            .shadow(color: Palette.accent.opacity(0.5), radius: 3)
        }
        .accessibilityHidden(true)
    }
}
