import Foundation

/// The only place the app name and bundle identifier are defined on the Swift side.
/// scripts/bundle.sh reads both from here to fill Info.plist.
public enum Brand {
    public static let name = "Hush"
    public static let bundleID = "ai.flowpace.hush"
    public static let repository = URL(string: "https://github.com/GuigsEvt/whisper-dictate")!
}
