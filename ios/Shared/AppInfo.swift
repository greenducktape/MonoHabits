import Foundation

/// The user-visible app name. Set once in the project build setting
/// APP_DISPLAY_NAME (→ CFBundleDisplayName for app and widget).
enum AppInfo {
    static let name: String =
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "MonoHabit"

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }
}
