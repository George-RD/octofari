import Foundation
import Observation

/// Central observable state and action coordinator for Octofari's configuration UI and Dock previews.
@MainActor
@Observable
public final class OctofariViewModel {
    /// Wire format for SwiftUI `.draggable` / `.dropDestination(for: String.self)` payloads.
    public enum DragPayload: Equatable, Sendable {
        case slot(SlotCoordinate)
        case profile(String)

        public var rawValue: String {
            switch self {
            case .slot(let coordinate):
                return "slot:\(coordinate.linearIndex)"
            case .profile(let id):
                return "profile:\(id)"
            }
        }

        public init?(rawValue: String) {
            if rawValue.hasPrefix("slot:") {
                let indexString = String(rawValue.dropFirst("slot:".count))
                guard let linearIndex = Int(indexString),
                      let coordinate = SlotCoordinate(linearIndex: linearIndex) else {
                    return nil
                }
                self = .slot(coordinate)
            } else if rawValue.hasPrefix("profile:") {
                let id = String(rawValue.dropFirst("profile:".count))
                guard !id.isEmpty else { return nil }
                self = .profile(id)
            } else {
                return nil
            }
        }
    }

    public static let dismissedNativeSafariTipKey = "com.octofari.dismissedNativeSafariTip.v1"

    // MARK: - Observable State

    public var profiles: [SafariProfile]
    public var slotAssignment: SlotAssignment
    public var activityStates: [String: ProfileActivityState]
    public var permissions: PermissionsSnapshot
    public var selectedLayer: DockLayer = .primary
    public var dismissedNativeSafariTip: Bool {
        didSet {
            defaults.set(dismissedNativeSafariTip, forKey: Self.dismissedNativeSafariTipKey)
        }
    }

    // MARK: - Persistence & Action Hooks

    @ObservationIgnored private let slotStore: SlotAssignmentStore
    @ObservationIgnored private let defaults: UserDefaults

    @ObservationIgnored public var onOpenSafariProfilesSettings: (() -> Void)?
    @ObservationIgnored public var onRequestAccessibility: (() -> Void)?
    @ObservationIgnored public var onOpenAccessibilitySettings: (() -> Void)?
    @ObservationIgnored public var onOpenFullDiskAccessSettings: (() -> Void)?
    @ObservationIgnored public var onRevealAppInFinder: (() -> Void)?
    @ObservationIgnored public var onLaunchProfile: ((SafariProfile) -> Void)?
    @ObservationIgnored public var onRefreshProfiles: (() -> Void)?
    @ObservationIgnored public var onSlotAssignmentChanged: ((SlotAssignment) -> Void)?

    // MARK: - Initialization

    public init(
        profiles: [SafariProfile] = [],
        slotStore: SlotAssignmentStore = SlotAssignmentStore(),
        defaults: UserDefaults = .standard,
        permissions: PermissionsSnapshot = PermissionsSnapshot(accessibility: .unknown, fullDiskAccess: .unknown),
        activityStates: [String: ProfileActivityState] = [:],
        onOpenSafariProfilesSettings: (() -> Void)? = nil,
        onRequestAccessibility: (() -> Void)? = nil,
        onOpenAccessibilitySettings: (() -> Void)? = nil,
        onOpenFullDiskAccessSettings: (() -> Void)? = nil,
        onLaunchProfile: ((SafariProfile) -> Void)? = nil,
        onRefreshProfiles: (() -> Void)? = nil,
        onSlotAssignmentChanged: ((SlotAssignment) -> Void)? = nil
    ) {
        self.slotStore = slotStore
        self.defaults = defaults
        self.profiles = profiles
        self.permissions = permissions
        self.activityStates = activityStates
        self.dismissedNativeSafariTip = defaults.bool(forKey: Self.dismissedNativeSafariTipKey)
        self.onOpenSafariProfilesSettings = onOpenSafariProfilesSettings
        self.onRequestAccessibility = onRequestAccessibility
        self.onOpenAccessibilitySettings = onOpenAccessibilitySettings
        self.onOpenFullDiskAccessSettings = onOpenFullDiskAccessSettings
        self.onLaunchProfile = onLaunchProfile
        self.onRefreshProfiles = onRefreshProfiles
        self.onSlotAssignmentChanged = onSlotAssignmentChanged

        var loaded = slotStore.load()
        if !profiles.isEmpty {
            loaded.reconcile(with: profiles)
            slotStore.save(loaded)
        }
        self.slotAssignment = loaded
    }

    // MARK: - Computed Properties

    public var isEmptyProfilesState: Bool {
        profiles.isEmpty
    }

    public var showOverflowLayers: Bool {
        slotAssignment.shouldShowOverflowLayers(for: profiles)
    }

    public var trayProfiles: [SafariProfile] {
        slotAssignment.profilesOutside(layer: selectedLayer, from: profiles)
    }

    public func profile(at coordinate: SlotCoordinate) -> SafariProfile? {
        slotAssignment.profile(at: coordinate, in: profiles)
    }

    public func activityState(for profile: SafariProfile) -> ProfileActivityState {
        activityStates[profile.id] ?? .closed
    }

    public func assignedLayer(for profileID: String) -> DockLayer? {
        guard let index = slotAssignment.slotProfileIDs.firstIndex(of: profileID),
              let coord = SlotCoordinate(linearIndex: index) else {
            return nil
        }
        return coord.layer
    }

    public func dockIconState(for layer: DockLayer, hoveredQuadrant: Quadrant? = nil) -> DockIconState {
        func quadrantInfo(_ quadrant: Quadrant) -> DockIconState.QuadrantRenderInfo {
            let coord = SlotCoordinate(layer: layer, quadrant: quadrant)
            let profile = slotAssignment.profile(at: coord, in: profiles)
            let activity = profile.flatMap { activityStates[$0.id] } ?? .closed
            return DockIconState.QuadrantRenderInfo(
                profile: profile,
                activity: activity,
                isHovered: hoveredQuadrant == quadrant
            )
        }

        return DockIconState(
            layer: layer,
            topLeft: quadrantInfo(.topLeft),
            topRight: quadrantInfo(.topRight),
            bottomLeft: quadrantInfo(.bottomLeft),
            bottomRight: quadrantInfo(.bottomRight)
        )
    }

    // MARK: - State Updates

    public func updateProfiles(_ newProfiles: [SafariProfile]) {
        profiles = newProfiles
        var updated = slotAssignment
        updated.reconcile(with: newProfiles)
        applySlotAssignment(updated)

        if !showOverflowLayers && selectedLayer != .primary {
            selectedLayer = .primary
        }
    }

    public func updateActivityStates(_ states: [String: ProfileActivityState]) {
        activityStates = states
    }

    public func updatePermissions(_ snapshot: PermissionsSnapshot) {
        permissions = snapshot
    }

    // MARK: - Slot Editing & Drag-and-Drop

    public func swapQuadrants(_ a: SlotCoordinate, _ b: SlotCoordinate) {
        guard a != b else { return }
        var updated = slotAssignment
        updated.swap(a, b)
        applySlotAssignment(updated)
    }

    public func assignProfile(id: String, to target: SlotCoordinate) {
        var updated = slotAssignment
        updated.assign(profileID: id, to: target)
        applySlotAssignment(updated)
    }

    public func assignProfileToFirstEmptySlot(id: String, in layer: DockLayer) {
        // If already in the requested layer, keep its current quadrant.
        for quadrant in Quadrant.allCases {
            let coord = SlotCoordinate(layer: layer, quadrant: quadrant)
            if slotAssignment[coord] == id {
                return
            }
        }

        // Prefer the first empty slot in the target layer; if full, swap into bottom-right.
        let targetQuadrant = Quadrant.allCases.first { quadrant in
            slotAssignment[SlotCoordinate(layer: layer, quadrant: quadrant)] == nil
        } ?? .bottomRight

        assignProfile(id: id, to: SlotCoordinate(layer: layer, quadrant: targetQuadrant))
    }

    public func clearSlot(_ coord: SlotCoordinate) {
        var updated = slotAssignment
        updated.clear(coord)
        applySlotAssignment(updated)
    }

    @discardableResult
    public func handleDrop(payload: String, onto target: SlotCoordinate) -> Bool {
        guard let decoded = DragPayload(rawValue: payload) else {
            return false
        }
        switch decoded {
        case .slot(let source):
            swapQuadrants(source, target)
            return true
        case .profile(let profileID):
            assignProfile(id: profileID, to: target)
            return true
        }
    }

    @discardableResult
    public func handleDrop(payload: String, onto layer: DockLayer) -> Bool {
        guard let decoded = DragPayload(rawValue: payload) else {
            return false
        }
        switch decoded {
        case .profile(let profileID):
            assignProfileToFirstEmptySlot(id: profileID, in: layer)
            selectedLayer = layer
            return true
        case .slot(let source):
            guard let profileID = slotAssignment[source] else {
                return false
            }
            assignProfileToFirstEmptySlot(id: profileID, in: layer)
            selectedLayer = layer
            return true
        }
    }

    // MARK: - External Actions

    public func openSafariProfilesSettings() {
        onOpenSafariProfilesSettings?()
    }

    public func requestAccessibility() {
        onRequestAccessibility?()
    }

    public func openAccessibilitySettings() {
        onOpenAccessibilitySettings?()
    }

    public func openFullDiskAccessSettings() {
        onOpenFullDiskAccessSettings?()
    }

    public func revealAppInFinder() {
        onRevealAppInFinder?()
    }

    public func launchProfile(_ profile: SafariProfile) {
        onLaunchProfile?(profile)
    }

    public func refreshProfiles() {
        onRefreshProfiles?()
    }

    public func dismissNativeSafariTip() {
        dismissedNativeSafariTip = true
    }

    // MARK: - Private Helpers

    private func applySlotAssignment(_ updated: SlotAssignment) {
        slotAssignment = updated
        slotStore.save(updated)
        onSlotAssignmentChanged?(updated)
    }
}
