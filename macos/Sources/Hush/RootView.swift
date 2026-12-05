import HushCore
import SwiftUI

enum Screen: Hashable { case home, settings }

/// Main window: sidebar (name and icon on top, Home, Settings at the bottom) and the selected screen.
struct RootView: View {
    let model: AppModel
    @State private var screen: Screen = .home
    @State private var settingsSection: SettingsSection = .general
    @Environment(\.openWindow) private var openWindow

    /// After onboarding, as long as no model is installed (and not on the page that fixes it).
    private var showNoModelBanner: Bool {
        (model.settings?.onboardingDone ?? false) && !model.models.isEmpty && model.installedModels.isEmpty
            && !(screen == .settings && settingsSection == .models)
    }

    var body: some View {
        HStack(spacing: 0) {
            Sidebar(screen: $screen)
            Divider().overlay(Palette.border)
            VStack(spacing: 0) {
                if showNoModelBanner {
                    NoModelBanner {
                        settingsSection = .models
                        screen = .settings
                    }
                }
                ZStack(alignment: .top) {
                    Palette.background.ignoresSafeArea()
                    switch screen {
                    case .home: HomeView(model: model, openSettings: { section in
                        settingsSection = section
                        screen = .settings
                    })
                    case .settings: SettingsView(model: model, section: $settingsSection)
                    }
                    BackendBanner(model: model)
                }
            }
        }
        .background(Palette.background)
        .foregroundStyle(Palette.text)
        .tint(Palette.accentText)
        .onAppear {
            model.openMainWindow = { openWindow(id: "main") }
            NSApp.setActivationPolicy(.regular)  // Dock icon only while the window is open
        }
        .onDisappear { NSApp.setActivationPolicy(.accessory) }
        #if DEBUG
        .task { await DebugSnapshots.run(model: model) { screen = $0; settingsSection = $1 } }
        #endif
        // Drawn inside the window rather than as a sheet: AppKit refuses to quit while a sheet is
        // open, which broke Cmd-Q and the "Quit & Reopen" button macOS shows after a permission grant.
        .overlay {
            if model.settings.map({ !$0.onboardingDone }) ?? false {
                ZStack {
                    Color.black.opacity(0.35).ignoresSafeArea()
                    OnboardingView(model: model)
                        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.tile, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: DS.Radius.tile, style: .continuous).strokeBorder(Palette.border))
                        .shadow(color: .black.opacity(0.3), radius: 24, y: 12)
                }
                .transition(.opacity)
            }
        }
    }
}

private struct Sidebar: View {
    @Binding var screen: Screen

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Space.xs) {
            HStack(spacing: DS.Space.s) {
                BrandMark()
                Text(Brand.name).font(.system(size: 17, weight: .semibold))
            }
            .padding(.top, 38).padding(.bottom, DS.Space.l).padding(.horizontal, DS.Space.xs)
            item(.home, "Home", "house")
            Spacer()
            item(.settings, "Settings", "gearshape")
                .padding(.bottom, DS.Space.l)
        }
        .padding(.horizontal, DS.Space.m)
        .frame(width: 200)
        .frame(maxHeight: .infinity)
        .background(Palette.surface.opacity(0.6))
    }

    private func item(_ s: Screen, _ title: String, _ icon: String) -> some View {
        Button { screen = s } label: {
            HStack(spacing: DS.Space.s) {
                Image(systemName: icon).frame(width: 18)
                    .foregroundStyle(screen == s ? Palette.accentText : Palette.body)
                Text(title)
                Spacer()
            }
            .font(.system(size: 13, weight: screen == s ? .semibold : .regular))
            .foregroundStyle(screen == s ? Palette.text : Palette.body)
            .padding(.horizontal, DS.Space.s).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: DS.Radius.button, style: .continuous)
                .fill(screen == s ? Palette.text.opacity(0.07) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
    }
}

/// Header strip while no speech model is installed: the whole strip opens Settings › Models.
private struct NoModelBanner: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: DS.Space.s) {
                Image(systemName: "waveform.badge.exclamationmark").foregroundStyle(Palette.warning)
                Text("No speech model installed. Dictation needs one.")
                Spacer()
                Text("Open model settings").foregroundStyle(Palette.accentText)
                Image(systemName: "arrow.right").font(.caption.weight(.semibold)).foregroundStyle(Palette.accentText)
            }
            .font(.callout)
            .padding(.horizontal, DS.Space.l).padding(.vertical, DS.Space.s)
            .frame(maxWidth: .infinity)
            .background(Palette.warning.opacity(0.12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .overlay(alignment: .bottom) { Divider().overlay(Palette.border) }
    }
}

/// Shown when the backend is restarting or gave up.
private struct BackendBanner: View {
    let model: AppModel

    var body: some View {
        switch model.backendStatus {
        case .restarting(let attempt):
            banner("Restarting the engine (attempt \(attempt) of 5)…", color: Palette.warning, retry: false)
        case .failed(let message):
            banner(message, color: Palette.destructive, retry: true)
        default:
            EmptyView()
        }
    }

    private func banner(_ text: String, color: Color, retry: Bool) -> some View {
        HStack(alignment: .top, spacing: DS.Space.s) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(color)
            Text(text).font(.callout).textSelection(.enabled).lineLimit(6)
            Spacer()
            if retry { Button("Restart") { model.start() }.buttonStyle(HushButtonStyle(prominent: true)) }
        }
        .padding(DS.Space.m)
        .glass(radius: DS.Radius.card)
        .padding(DS.Space.l)
    }
}
