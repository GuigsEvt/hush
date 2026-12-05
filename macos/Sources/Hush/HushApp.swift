import AppKit
import HushCore
import SwiftUI

@main
struct HushApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private var model: AppModel { delegate.model }

    var body: some Scene {
        Window(Brand.name, id: "main") {
            RootView(model: model)
                .frame(minWidth: 860, minHeight: 640)
                .preferredColorScheme(nil)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1040, height: 700)
        .commands {
            CommandGroup(replacing: .newItem) {}
        }
        MenuBarExtra(isInserted: Binding(get: { model.settings?.showMenuBarIcon ?? true },
                                         set: { v in model.update { $0.showMenuBarIcon = v } })) {
            MenuBarMenu(model: model)
        } label: {
            MenuBarIcon(model: model)
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private var overlay: OverlayController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Writing to a backend that just died must fail as an error, not kill the app.
        signal(SIGPIPE, SIG_IGN)
        model.start()
        overlay = OverlayController(model: model)
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.stop()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { model.openMainWindow?() }
        return true
    }
}
