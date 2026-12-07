import Foundation

public enum PermissionStatus: String, Equatable, Sendable {
    case granted
    case denied
    case unknown
}

public struct PermissionsSnapshot: Equatable, Sendable {
    public let accessibility: PermissionStatus
    public let fullDiskAccess: PermissionStatus

    public init(accessibility: PermissionStatus, fullDiskAccess: PermissionStatus) {
        self.accessibility = accessibility
        self.fullDiskAccess = fullDiskAccess
    }

    public var isAccessibilityGranted: Bool { accessibility == .granted }
    public var isFullDiskAccessGranted: Bool { fullDiskAccess == .granted }

    /// Minimum permission required for Dock quadrant clicking & Safari control is Accessibility.
    public var isCoreReady: Bool { isAccessibilityGranted }

    /// Full experience (exact Safari colors, symbols, and offline detection) has both.
    public var isFullyGranted: Bool { isAccessibilityGranted && isFullDiskAccessGranted }
}
