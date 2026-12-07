import Foundation

/// A detected Safari profile.
public struct SafariProfile: Identifiable, Codable, Hashable, Sendable {
    /// Stable identifier (Safari's `external_uuid`, e.g., `"DefaultProfile"` or UUID string).
    public let id: String
    /// User-visible profile name (defaults to `"Personal"` when Safari stores an empty title for DefaultProfile).
    public let name: String
    /// Profile tint color inherited from Safari.
    public let color: ProfileColor
    /// Optional SF Symbol name configured in Safari (e.g., `"person"`, `"briefcase"`).
    public let symbolName: String?
    /// True for Safari's built-in Default/Personal profile.
    public let isDefault: Bool
    /// Original ordering index from Safari.
    public let orderIndex: Int

    public init(
        id: String,
        name: String,
        color: ProfileColor,
        symbolName: String? = nil,
        isDefault: Bool = false,
        orderIndex: Int = 0
    ) {
        self.id = id
        self.name = name
        self.color = color
        self.symbolName = symbolName
        self.isDefault = isDefault
        self.orderIndex = orderIndex
    }

    /// First 1-2 uppercase initials for compact badges when no SF Symbol is available.
    public var initials: String {
        let words = name.split(whereSeparator: { $0.isWhitespace })
        if words.count >= 2 {
            return String(words[0].prefix(1) + words[1].prefix(1)).uppercased()
        }
        return String(name.prefix(2)).uppercased()
    }
}
