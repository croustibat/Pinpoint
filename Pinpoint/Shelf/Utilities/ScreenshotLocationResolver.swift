import CoreFoundation
import Foundation

enum ScreenshotLocationResolver {
    private static let domain = "com.apple.screencapture" as CFString
    /// macOS 27 reads `location-screenshot` and ignores `location` when alone; older macOS reads `location`.
    private static let keys = ["location-screenshot", "location"].map { $0 as CFString }

    /// Where ⌘⇧3/⌘⇧4 actually save: the location preference, else the Desktop
    /// (macOS's default — it never falls back to ~/Pictures/Screenshots).
    static func currentLocation() -> URL {
        for key in keys {
            if let location = CFPreferencesCopyAppValue(key, domain) as? String, location.isEmpty == false {
                return URL(fileURLWithPath: (location as NSString).expandingTildeInPath, isDirectory: true)
            }
        }

        return FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
    }

    /// Makes macOS save its screenshots to `url` (same as ⌘⇧5 › Options › Other Location).
    static func setLocation(_ url: URL) {
        for key in keys {
            CFPreferencesSetAppValue(key, url.path as CFString, domain)
        }
        CFPreferencesAppSynchronize(domain)
    }
}
