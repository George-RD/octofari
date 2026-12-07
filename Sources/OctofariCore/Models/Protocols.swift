import AppKit
import Foundation

/// Render input describing the current visual state of the 4-quadrant Dock icon.
public struct DockIconState: Equatable, Sendable {
    public struct QuadrantRenderInfo: Equatable, Sendable {
        public let profile: SafariProfile?
        public let activity: ProfileActivityState
        public let isHovered: Bool

        public init(profile: SafariProfile?, activity: ProfileActivityState, isHovered: Bool = false) {
            self.profile = profile
            self.activity = activity
            self.isHovered = isHovered
        }
    }

    public let layer: DockLayer
    public let topLeft: QuadrantRenderInfo
    public let topRight: QuadrantRenderInfo
    public let bottomLeft: QuadrantRenderInfo
    public let bottomRight: QuadrantRenderInfo

    public init(
        layer: DockLayer,
        topLeft: QuadrantRenderInfo,
        topRight: QuadrantRenderInfo,
        bottomLeft: QuadrantRenderInfo,
        bottomRight: QuadrantRenderInfo
    ) {
        self.layer = layer
        self.topLeft = topLeft
        self.topRight = topRight
        self.bottomLeft = bottomLeft
        self.bottomRight = bottomRight
    }

    public subscript(_ quadrant: Quadrant) -> QuadrantRenderInfo {
        switch quadrant {
        case .topLeft: return topLeft
        case .topRight: return topRight
        case .bottomLeft: return bottomLeft
        case .bottomRight: return bottomRight
        }
    }
}

/// Source of discovered Safari profiles and live change notifications.
public protocol ProfileDiscoveryProviding: AnyObject, Sendable {
    func loadProfiles() -> [SafariProfile]
    func startWatching(onChange: @escaping @Sendable ([SafariProfile]) -> Void)
    func stopWatching()
}

/// Checks and requests macOS TCC permissions.
public protocol PermissionsChecking: AnyObject, Sendable {
    func currentSnapshot() -> PermissionsSnapshot
    func requestAccessibilityPrompt()
    func openAccessibilitySettings()
    func openFullDiskAccessSettings()
    func revealAppInFinder()
}

/// Tracks Safari window states and routes clicks to profiles.
public protocol SafariWindowControlling: AnyObject, Sendable {
    func activityStates(for profiles: [SafariProfile]) -> [String: ProfileActivityState]
    func focusOrLaunch(profile: SafariProfile)
    func openSafariProfilesSettings()
}

/// Renders the live 4-quadrant Safari Dock icon.
public protocol DockIconRendering: Sendable {
    func renderIcon(state: DockIconState, size: CGSize) -> NSImage
}
