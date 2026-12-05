#if DEBUG
import AppKit
import SwiftUI

/// Debug builds only: with HUSH_SNAPSHOT_DIR set, renders each screen of the main window
/// (and the overlay pill) to PNG files, then quits. Lets the layout be checked without a display capture.
@MainActor
enum DebugSnapshots {
    static var directory: URL? {
        ProcessInfo.processInfo.environment["HUSH_SNAPSHOT_DIR"].map { URL(fileURLWithPath: $0) }
    }

    static func run(model: AppModel, show: @escaping (Screen, SettingsSection) -> Void) async {
        guard let dir = directory else { return }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if ProcessInfo.processInfo.environment["HUSH_SNAPSHOT_DARK"] != nil { NSApp.appearance = NSAppearance(named: .darkAqua) }
        try? await Task.sleep(for: .seconds(5))
        let shots: [(String, Screen, SettingsSection)] = [("home", .home, .general)]
            + SettingsSection.allCases.map { ("settings-\($0.rawValue)", .settings, $0) }
        for (name, screen, section) in shots {
            show(screen, section)
            try? await Task.sleep(for: .seconds(1.2))
            if let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") ?? false }) {
                save(window.contentView, to: dir.appendingPathComponent("\(name).png"))
            }
        }
        for phase in [AppModel.Phase.recording, .locked, .processing] {
            model.levels = (0..<32).map { _ in Double.random(in: 0.1...0.9) }
            model.phase = phase
            try? await Task.sleep(for: .seconds(0.6))
            if let panel = NSApp.windows.first(where: { $0 is NSPanel && $0.isVisible }) {
                save(panel.contentView, to: dir.appendingPathComponent("overlay-\(phase).png"))
            }
        }
        model.phase = .idle
        NSApp.terminate(nil)
    }

    private static func save(_ view: NSView?, to url: URL) {
        guard let view, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}
#endif
