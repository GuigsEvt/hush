import AppKit
import ApplicationServices
import AVFoundation
import HushCore
import Security
import ServiceManagement

/// The three privacy permissions Hush needs. The backend is a child of Hush.app, so macOS
/// attributes its microphone and keyboard access to Hush: checking them here is checking them there.
enum Permission: String, CaseIterable, Identifiable {
    case microphone, accessibility, inputMonitoring

    var id: String { rawValue }

    var title: String {
        switch self {
        case .microphone: "Microphone"
        case .accessibility: "Accessibility"
        case .inputMonitoring: "Input Monitoring"
        }
    }

    var reason: String {
        switch self {
        case .microphone: "To hear you while you hold the key."
        case .accessibility: "To paste the text where your cursor is."
        case .inputMonitoring: "To notice when you press the dictation key in any app."
        }
    }

    var granted: Bool {
        switch self {
        case .microphone: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        case .accessibility: AXIsProcessTrusted()
        case .inputMonitoring: CGPreflightListenEventAccess()
        }
    }

    /// First click: the system prompt alone (it adds Hush to the list and has its own
    /// "Open System Settings" button). macOS shows it only once, so later clicks open System Settings.
    @MainActor func request() {
        switch self {
        case .microphone:
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined, Bundle.main.bundleIdentifier != nil {
                AVCaptureDevice.requestAccess(for: .audio) { _ in }
            } else {
                openSettings()
            }
        case .accessibility, .inputMonitoring:
            let key = "prompted.\(self)"
            guard !UserDefaults.standard.bool(forKey: key) else { return openSettings() }
            UserDefaults.standard.set(true, forKey: key)
            if self == .accessibility {
                _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
            } else {
                _ = CGRequestListenEventAccess()
            }
        }
    }

    func openSettings() {
        let anchor = switch self {
        case .microphone: "Privacy_Microphone"
        case .accessibility: "Privacy_Accessibility"
        case .inputMonitoring: "Privacy_ListenEvent"
        }
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)")!)
    }
}

enum FnKey {
    /// True when System Settings › Keyboard › "Press fn key to" is "Do Nothing"
    /// (`defaults read com.apple.HIToolbox AppleFnUsageType` = 0).
    static var doesNothing: Bool {
        let v = CFPreferencesCopyAppValue("AppleFnUsageType" as CFString, "com.apple.HIToolbox" as CFString)
        return (v as? Int) == 0
    }

    static func openKeyboardSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension")!)
    }
}

enum LoginItem {
    static var enabled: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ on: Bool) throws {
        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    }
}

/// Hugging Face token in the login keychain. Only passed to the backend in memory.
enum HFToken {
    private static var query: [String: Any] { [kSecClass as String: kSecClassGenericPassword,
                                               kSecAttrService as String: Brand.bundleID,
                                               kSecAttrAccount as String: "huggingface-token"] }

    static func load() -> String? {
        var q = query
        q[kSecReturnData as String] = true
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ token: String?) {
        SecItemDelete(query as CFDictionary)
        guard let token, !token.isEmpty else { return }
        var q = query
        q[kSecValueData as String] = Data(token.utf8)
        SecItemAdd(q as CFDictionary, nil)
    }
}
