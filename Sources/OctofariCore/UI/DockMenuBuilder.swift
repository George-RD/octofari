import AppKit
import Foundation

/// Builds the native macOS Dock right-click menu (`applicationDockMenu(_:)`) for Octofari.
///
/// Retain an instance of `DockMenuBuilder` (e.g. on `AppDelegate`) so `NSMenuItem` targets
/// remain alive for the lifetime of the menu interaction.
@MainActor
public final class DockMenuBuilder: NSObject {
    public struct Actions {
        public var onConfigureOctofari: () -> Void
        public var onSelectProfile: (SafariProfile) -> Void
        public var onOpenSafariProfilesSettings: () -> Void
        public var onRefreshProfiles: () -> Void

        public init(
            onConfigureOctofari: @escaping () -> Void = {},
            onSelectProfile: @escaping (SafariProfile) -> Void = { _ in },
            onOpenSafariProfilesSettings: @escaping () -> Void = {},
            onRefreshProfiles: @escaping () -> Void = {}
        ) {
            self.onConfigureOctofari = onConfigureOctofari
            self.onSelectProfile = onSelectProfile
            self.onOpenSafariProfilesSettings = onOpenSafariProfilesSettings
            self.onRefreshProfiles = onRefreshProfiles
        }
    }

    private var actions = Actions()
    private var profilesByID: [String: SafariProfile] = [:]

    public override init() {
        super.init()
    }

    /// Convenience builder reading directly from `OctofariViewModel`.
    public func buildMenu(
        viewModel: OctofariViewModel,
        onConfigureOctofari: @escaping () -> Void
    ) -> NSMenu {
        buildMenu(
            profiles: viewModel.profiles,
            slotAssignment: viewModel.slotAssignment,
            activityStates: viewModel.activityStates,
            actions: Actions(
                onConfigureOctofari: onConfigureOctofari,
                onSelectProfile: { [weak viewModel] profile in
                    viewModel?.launchProfile(profile)
                },
                onOpenSafariProfilesSettings: { [weak viewModel] in
                    viewModel?.openSafariProfilesSettings()
                },
                onRefreshProfiles: { [weak viewModel] in
                    viewModel?.refreshProfiles()
                }
            )
        )
    }

    /// Builds a fresh `NSMenu` representing the current profiles, active layers, and live states.
    public func buildMenu(
        profiles: [SafariProfile],
        slotAssignment: SlotAssignment,
        activityStates: [String: ProfileActivityState],
        actions: Actions
    ) -> NSMenu {
        self.actions = actions
        self.profilesByID = Dictionary(uniqueKeysWithValues: profiles.map { ($0.id, $0) })

        let menu = NSMenu(title: "Octofari")

        // 1. Configure Octofari…
        let configureItem = NSMenuItem(
            title: "Configure Octofari…",
            action: #selector(handleConfigureOctofari(_:)),
            keyEquivalent: ""
        )
        configureItem.target = self
        menu.addItem(configureItem)

        menu.addItem(.separator())

        // 2. Detected profiles grouped by active layers
        if profiles.isEmpty {
            let emptyItem = NSMenuItem(
                title: "No Safari Profiles Found",
                action: nil,
                keyEquivalent: ""
            )
            emptyItem.isEnabled = false
            menu.addItem(emptyItem)
        } else {
            let activeLayers = DockLayer.allCases.compactMap { layer -> (DockLayer, [SafariProfile])? in
                let layerProfiles = Quadrant.allCases.compactMap { quadrant in
                    slotAssignment.profile(
                        at: SlotCoordinate(layer: layer, quadrant: quadrant),
                        in: profiles
                    )
                }
                return layerProfiles.isEmpty ? nil : (layer, layerProfiles)
            }

            for (index, entry) in activeLayers.enumerated() {
                let (layer, layerProfiles) = entry
                if index > 0 {
                    menu.addItem(.separator())
                }

                let headerTitle = Self.headerTitle(for: layer)
                menu.addItem(.sectionHeader(title: headerTitle))

                for profile in layerProfiles {
                    let activity = activityStates[profile.id] ?? .closed
                    menu.addItem(makeProfileMenuItem(profile: profile, activity: activity))
                }
            }

            let unassigned = slotAssignment.unassignedProfiles(from: profiles)
            if !unassigned.isEmpty {
                if !activeLayers.isEmpty {
                    menu.addItem(.separator())
                }
                menu.addItem(.sectionHeader(title: "Other Profiles"))
                for profile in unassigned {
                    let activity = activityStates[profile.id] ?? .closed
                    menu.addItem(makeProfileMenuItem(profile: profile, activity: activity))
                }
            }
        }

        menu.addItem(.separator())

        // 3. Footer actions
        let settingsItem = NSMenuItem(
            title: "Open Safari Profiles Settings…",
            action: #selector(handleOpenSafariProfilesSettings(_:)),
            keyEquivalent: ""
        )
        settingsItem.target = self
        menu.addItem(settingsItem)

        let refreshItem = NSMenuItem(
            title: "Refresh Profiles",
            action: #selector(handleRefreshProfiles(_:)),
            keyEquivalent: ""
        )
        refreshItem.target = self
        menu.addItem(refreshItem)

        return menu
    }

    // MARK: - Formatting

    public static func headerTitle(for layer: DockLayer) -> String {
        switch layer {
        case .primary:
            return "Default"
        case .option:
            return "Option ⌥"
        case .optionShift:
            return "Option + Shift ⌥⇧"
        }
    }

    public static func formattedTitle(for profile: SafariProfile, activity: ProfileActivityState) -> String {
        switch activity {
        case .focused:
            return "● \(profile.name)"
        case .open:
            return "○ \(profile.name)"
        case .closed:
            return profile.name
        }
    }

    private func makeProfileMenuItem(
        profile: SafariProfile,
        activity: ProfileActivityState
    ) -> NSMenuItem {
        let item = NSMenuItem(
            title: Self.formattedTitle(for: profile, activity: activity),
            action: #selector(handleSelectProfile(_:)),
            keyEquivalent: ""
        )
        item.target = self
        item.representedObject = profile.id
        item.image = makeColorDotImage(color: profile.color.nsColor)
        return item
    }

    private func makeColorDotImage(color: NSColor) -> NSImage {
        let size = NSSize(width: 10, height: 10)
        let image = NSImage(size: size, flipped: false) { rect in
            let insetRect = rect.insetBy(dx: 1, dy: 1)
            let path = NSBezierPath(ovalIn: insetRect)
            color.setFill()
            path.fill()
            return true
        }
        image.isTemplate = false
        return image
    }

    // MARK: - Target-Action Handlers

    @objc private func handleConfigureOctofari(_ sender: Any?) {
        actions.onConfigureOctofari()
    }

    @objc private func handleSelectProfile(_ sender: NSMenuItem) {
        guard let profileID = sender.representedObject as? String,
              let profile = profilesByID[profileID] else {
            return
        }
        actions.onSelectProfile(profile)
    }

    @objc private func handleOpenSafariProfilesSettings(_ sender: Any?) {
        actions.onOpenSafariProfilesSettings()
    }

    @objc private func handleRefreshProfiles(_ sender: Any?) {
        actions.onRefreshProfiles()
    }
}
