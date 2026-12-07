import CoreGraphics
import Foundation

/// One of the four quadrants of the Octofari Dock icon.
public enum Quadrant: Int, CaseIterable, Codable, Hashable, Sendable {
    case topLeft = 0
    case topRight = 1
    case bottomLeft = 2
    case bottomRight = 3

    /// Maps a normalized point in `[0, 1] × [0, 1]` using Quartz top-left origin (`y = 0` is top).
    public static func from(normalizedQuartzPoint point: CGPoint) -> Quadrant {
        let isRight = point.x >= 0.5
        let isBottom = point.y >= 0.5
        switch (isRight, isBottom) {
        case (false, false): return .topLeft
        case (true, false): return .topRight
        case (false, true): return .bottomLeft
        case (true, true): return .bottomRight
        }
    }

    public var displayName: String {
        switch self {
        case .topLeft: return "Top Left"
        case .topRight: return "Top Right"
        case .bottomLeft: return "Bottom Left"
        case .bottomRight: return "Bottom Right"
        }
    }
}

/// One of the three 4-quadrant layers (up to 12 profiles total).
public enum DockLayer: Int, CaseIterable, Codable, Hashable, Sendable {
    case primary = 0      // Profiles 1-4 (default)
    case option = 1       // Profiles 5-8 (⌥)
    case optionShift = 2  // Profiles 9-12 (⌥⇧)

    public static func from(optionPressed: Bool, shiftPressed: Bool) -> DockLayer {
        if optionPressed && shiftPressed {
            return .optionShift
        } else if optionPressed {
            return .option
        } else {
            return .primary
        }
    }

    public var displayTitle: String {
        switch self {
        case .primary: return "Default (1–4)"
        case .option: return "Option ⌥ (5–8)"
        case .optionShift: return "Option + Shift ⌥⇧ (9–12)"
        }
    }

    public var shortBadge: String? {
        switch self {
        case .primary: return nil
        case .option: return "⌥"
        case .optionShift: return "⌥⇧"
        }
    }

    public var slotOffset: Int {
        rawValue * 4
    }
}

/// Identifies a specific slot across the 3 layers × 4 quadrants (12 total slots).
public struct SlotCoordinate: Codable, Hashable, Sendable {
    public let layer: DockLayer
    public let quadrant: Quadrant

    public init(layer: DockLayer, quadrant: Quadrant) {
        self.layer = layer
        self.quadrant = quadrant
    }

    public var linearIndex: Int {
        layer.slotOffset + quadrant.rawValue
    }

    public init?(linearIndex: Int) {
        guard (0..<12).contains(linearIndex),
              let layer = DockLayer(rawValue: linearIndex / 4),
              let quadrant = Quadrant(rawValue: linearIndex % 4) else {
            return nil
        }
        self.layer = layer
        self.quadrant = quadrant
    }
}

/// Live Safari window state for a profile.
public enum ProfileActivityState: String, Codable, Hashable, Sendable {
    case closed
    case open
    case focused
}
