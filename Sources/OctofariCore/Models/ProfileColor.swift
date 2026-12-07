import AppKit
import SwiftUI

/// Represents a Safari profile color in sRGB space.
public struct ProfileColor: Codable, Hashable, Sendable {
    public let name: String
    public let red: Double
    public let green: Double
    public let blue: Double

    public init(name: String, red: Double, green: Double, blue: Double) {
        self.name = name
        self.red = min(max(red, 0), 1)
        self.green = min(max(green, 0), 1)
        self.blue = min(max(blue, 0), 1)
    }

    public init(name: String, hex: UInt32) {
        self.init(
            name: name,
            red: Double((hex >> 16) & 0xFF) / 255.0,
            green: Double((hex >> 8) & 0xFF) / 255.0,
            blue: Double(hex & 0xFF) / 255.0
        )
    }

    /// Relative luminance (WCAG) to decide light vs dark foreground contrast.
    public var relativeLuminance: Double {
        0.2126 * red + 0.7152 * green + 0.0722 * blue
    }

    public var isLightColor: Bool {
        relativeLuminance > 0.65
    }

    public var nsColor: NSColor {
        NSColor(srgbRed: red, green: green, blue: blue, alpha: 1.0)
    }

    public var cgColor: CGColor {
        CGColor(srgbRed: red, green: green, blue: blue, alpha: 1.0)
    }

    public var swiftUIColor: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: 1.0)
    }

    // MARK: - Canonical Safari Profile Palette

    public static let blue = ProfileColor(name: "blue", hex: 0x007AFF)
    public static let red = ProfileColor(name: "red", hex: 0xFF3B30)
    public static let orange = ProfileColor(name: "orange", hex: 0xFF9500)
    public static let yellow = ProfileColor(name: "yellow", hex: 0xFFCC00)
    public static let green = ProfileColor(name: "green", hex: 0x34C759)
    public static let mint = ProfileColor(name: "mint", hex: 0x00C7BE)
    public static let teal = ProfileColor(name: "teal", hex: 0x32ADE6)
    public static let indigo = ProfileColor(name: "indigo", hex: 0x5856D6)
    public static let purple = ProfileColor(name: "purple", hex: 0xAF52DE)
    public static let pink = ProfileColor(name: "pink", hex: 0xFF2D55)
    public static let brown = ProfileColor(name: "brown", hex: 0xA2845E)
    public static let gray = ProfileColor(name: "gray", hex: 0x8E8E93)

    /// Neutral fill for empty/unassigned quadrants.
    public static let neutralEmpty = ProfileColor(name: "empty", hex: 0x3A3A3C)

    public static let safariPalette: [ProfileColor] = [
        .blue, .purple, .pink, .red, .orange, .yellow,
        .green, .mint, .teal, .indigo, .brown, .gray
    ]

    /// Maps Safari's color tag/name strings (case-insensitive) to canonical sRGB colors.
    public static func fromSafariKey(_ rawKey: String?) -> ProfileColor? {
        guard let key = rawKey?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !key.isEmpty else {
            return nil
        }
        switch key {
        case "default", "blue", "systemblue", "lightblue":
            return .blue
        case "red", "systemred", "coral":
            return .red
        case "orange", "systemorange":
            return .orange
        case "yellow", "systemyellow", "gold":
            return .yellow
        case "green", "systemgreen":
            return .green
        case "mint", "systemmint":
            return .mint
        case "teal", "cyan", "systemteal", "systemcyan":
            return .teal
        case "indigo", "systemindigo":
            return .indigo
        case "purple", "violet", "systempurple":
            return .purple
        case "pink", "magenta", "systempink", "rose":
            return .pink
        case "brown", "systembrown":
            return .brown
        case "gray", "grey", "graphite", "systemgray", "slate":
            return .gray
        default:
            return nil
        }
    }

    /// Maps Safari's integer color tags if stored numerically.
    public static func fromSafariTag(_ tag: Int) -> ProfileColor {
        guard !safariPalette.isEmpty else { return .blue }
        let idx = abs(tag) % safariPalette.count
        return safariPalette[idx]
    }

    public static func fallback(forIndex index: Int) -> ProfileColor {
        let idx = abs(index) % safariPalette.count
        return safariPalette[idx]
    }
}
