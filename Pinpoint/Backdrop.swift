import AppKit

/// The background a capture is set on for "Save image…" and "Copy image": a
/// gradient, padding, rounded corners and a shadow, for sharing with people.
/// Never applied to the agent copy or the file handoff — the padding moves
/// every pixel those coordinates point at. Persisted like `PinStyle`.
enum Backdrop: String, CaseIterable, Identifiable {
    case none
    // Two-stop gradients.
    case vermillon, peach, amber, sunset, candy, lavender
    case ocean, forest, silver, graphite, midnight
    // A gradient with soft glows over it.
    case aurora, nebula, ember, lagoon, blossom, dawn

    var id: String { rawValue }

    static let storageKey = "backdrop"

    /// Corner radius of the capture on its backdrop, relative to its longest
    /// side so the same setting looks the same on any capture.
    static let cornersKey = "backdropCorners"
    static let defaultCorners = 0.015
    static let maxCorners = 0.06

    /// A soft spot of light. Centre in unit coordinates, bottom-left origin;
    /// radius relative to the longest side.
    private struct Glow {
        let color: Int
        let x, y, radius: CGFloat
        init(_ color: Int, _ x: CGFloat, _ y: CGFloat, _ radius: CGFloat) {
            (self.color, self.x, self.y, self.radius) = (color, x, y, radius)
        }
    }

    /// Gradient stops, top-left then bottom-right, and the glows over them.
    private var recipe: (start: Int, end: Int, glows: [Glow])? {
        switch self {
        case .none: return nil
        case .vermillon: return (0xFF6A45, 0xE8350F, [])
        case .peach: return (0xFFD3A5, 0xFD7F7F, [])
        case .amber: return (0xFDE68A, 0xF59E0B, [])
        case .sunset: return (0xFBC2EB, 0xA6C1EE, [])
        case .candy: return (0xF472B6, 0x9333EA, [])
        case .lavender: return (0xDDD6FE, 0x8B7CF6, [])
        case .ocean: return (0x3B82F6, 0x06B6D4, [])
        case .forest: return (0x34D399, 0x047857, [])
        case .silver: return (0xF8FAFC, 0xC3CAD5, [])
        case .graphite: return (0x4B5563, 0x111827, [])
        case .midnight: return (0x3730A3, 0x0B1026, [])
        case .aurora:
            return (0x061826, 0x0B2C3D, [Glow(0x2DD4BF, 0.18, 0.75, 0.50), Glow(0x8B5CF6, 0.62, 0.95, 0.48),
                                         Glow(0x22C55E, 0.95, 0.45, 0.42)])
        case .nebula:
            return (0x1E0B45, 0x0A0620, [Glow(0xD946EF, 0.15, 0.85, 0.50), Glow(0x3B82F6, 0.85, 0.70, 0.50),
                                         Glow(0xF43F5E, 0.60, 0.05, 0.42)])
        case .ember:
            return (0x4A0D0D, 0x7C1D0C, [Glow(0xFB923C, 0.85, 0.90, 0.55), Glow(0xF43F5E, 0.10, 0.60, 0.50),
                                         Glow(0xFACC15, 0.75, 0.05, 0.38)])
        case .lagoon:
            return (0x0E7490, 0x1E3A8A, [Glow(0x67E8F9, 0.12, 0.90, 0.50), Glow(0xA7F3D0, 0.90, 0.75, 0.42),
                                         Glow(0x6366F1, 0.55, 0.05, 0.50)])
        case .blossom:
            return (0xFBCFE8, 0xDDD6FE, [Glow(0xFDBA74, 0.10, 0.15, 0.48), Glow(0xF472B6, 0.85, 0.90, 0.48),
                                         Glow(0xA5B4FC, 0.90, 0.10, 0.45)])
        case .dawn:
            return (0xFDE2C8, 0xC7D2FE, [Glow(0xFCA5A5, 0.12, 0.85, 0.48), Glow(0xFDE68A, 0.60, 0.95, 0.42),
                                         Glow(0x7DB5FB, 0.95, 0.15, 0.50)])
        }
    }

    /// Fills `rect` of the current graphics context. The one drawing of a
    /// backdrop: export, canvas and swatches all go through it.
    func draw(in rect: NSRect) {
        guard let recipe else { return }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        rect.clip()
        // -45°: first stop top-left, last bottom-right (bottom-left origin).
        NSGradient(starting: Self.rgb(recipe.start), ending: Self.rgb(recipe.end))?.draw(in: rect, angle: -45)
        for glow in recipe.glows {
            let center = NSPoint(x: rect.minX + glow.x * rect.width, y: rect.minY + glow.y * rect.height)
            let color = Self.rgb(glow.color)
            NSGradient(colorsAndLocations: (color.withAlphaComponent(0.85), 0), (color.withAlphaComponent(0.35), 0.5),
                       (color.withAlphaComponent(0), 1))?
                .draw(fromCenter: center, radius: 0, toCenter: center,
                      radius: glow.radius * max(rect.width, rect.height), options: [])
        }
    }

    var label: String {
        switch self {
        case .none: return String(localized: "backdrop.none", defaultValue: "No background")
        case .vermillon: return String(localized: "backdrop.vermillon", defaultValue: "Vermilion")
        case .peach: return String(localized: "backdrop.peach", defaultValue: "Peach")
        case .amber: return String(localized: "backdrop.amber", defaultValue: "Amber")
        case .sunset: return String(localized: "backdrop.sunset", defaultValue: "Sunset")
        case .candy: return String(localized: "backdrop.candy", defaultValue: "Candy")
        case .lavender: return String(localized: "backdrop.lavender", defaultValue: "Lavender")
        case .ocean: return String(localized: "backdrop.ocean", defaultValue: "Ocean")
        case .forest: return String(localized: "backdrop.forest", defaultValue: "Forest")
        case .silver: return String(localized: "backdrop.silver", defaultValue: "Silver")
        case .graphite: return String(localized: "backdrop.graphite", defaultValue: "Graphite")
        case .midnight: return String(localized: "backdrop.midnight", defaultValue: "Midnight")
        case .aurora: return String(localized: "backdrop.aurora", defaultValue: "Aurora")
        case .nebula: return String(localized: "backdrop.nebula", defaultValue: "Nebula")
        case .ember: return String(localized: "backdrop.ember", defaultValue: "Ember")
        case .lagoon: return String(localized: "backdrop.lagoon", defaultValue: "Lagoon")
        case .blossom: return String(localized: "backdrop.blossom", defaultValue: "Blossom")
        case .dawn: return String(localized: "backdrop.dawn", defaultValue: "Dawn")
        }
    }

    private static func rgb(_ hex: Int) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
