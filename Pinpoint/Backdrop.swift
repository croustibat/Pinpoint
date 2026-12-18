import AppKit

/// The background a capture is set on for "Save image…" and "Copy image": a
/// gradient, padding, rounded corners and a shadow, for sharing with people.
/// Never applied to the agent copy or the file handoff — the padding moves
/// every pixel those coordinates point at. Persisted like `PinStyle`.
enum Backdrop: String, CaseIterable, Identifiable {
    case none
    case vermillon
    case sunset
    case ocean
    case forest
    case graphite

    var id: String { rawValue }

    static let storageKey = "backdrop"

    /// Gradient stops, top-left to bottom-right. Empty for `.none`.
    var colors: [NSColor] {
        switch self {
        case .none: return []
        case .vermillon: return [.pinpointVermillonLight, .pinpointVermillonDark]
        case .sunset: return [Self.rgb(0xFBC2EB), Self.rgb(0xA6C1EE)]
        case .ocean: return [Self.rgb(0x3B82F6), Self.rgb(0x06B6D4)]
        case .forest: return [Self.rgb(0x34D399), Self.rgb(0x047857)]
        case .graphite: return [Self.rgb(0x4B5563), Self.rgb(0x111827)]
        }
    }

    var label: String {
        switch self {
        case .none: return String(localized: "backdrop.none", defaultValue: "No background")
        case .vermillon: return String(localized: "backdrop.vermillon", defaultValue: "Vermilion")
        case .sunset: return String(localized: "backdrop.sunset", defaultValue: "Sunset")
        case .ocean: return String(localized: "backdrop.ocean", defaultValue: "Ocean")
        case .forest: return String(localized: "backdrop.forest", defaultValue: "Forest")
        case .graphite: return String(localized: "backdrop.graphite", defaultValue: "Graphite")
        }
    }

    private static func rgb(_ hex: Int) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
