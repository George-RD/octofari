import AppKit
import XCTest
@testable import OctofariCore

@MainActor
final class ConfigurationViewModelTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var slotStore: SlotAssignmentStore!

    override func setUp() async throws {
        try await super.setUp()
        suiteName = "com.octofari.tests.ui.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        slotStore = SlotAssignmentStore(defaults: defaults, key: "test.slots")
    }

    override func tearDown() async throws {
        if let suiteName {
            defaults?.removePersistentDomain(forName: suiteName)
        }
        slotStore = nil
        defaults = nil
        suiteName = nil
        try await super.tearDown()
    }

    // MARK: - Helpers

    private func makeProfiles(count: Int) -> [SafariProfile] {
        (0..<count).map { index in
            SafariProfile(
                id: "profile-\(index)",
                name: index == 0 ? "Personal" : "Profile \(index + 1)",
                color: ProfileColor.fallback(forIndex: index),
                symbolName: index == 0 ? "person" : "briefcase",
                isDefault: index == 0,
                orderIndex: index
            )
        }
    }

    // MARK: - Zero-Config Auto-Population & Live Profile Sync

    func testZeroConfigAutoPopulationAndLiveProfileSync() {
        let vm = OctofariViewModel(slotStore: slotStore, defaults: defaults)
        XCTAssertTrue(vm.isEmptyProfilesState)

        let initial = makeProfiles(count: 3)
        vm.updateProfiles(initial)

        XCTAssertFalse(vm.isEmptyProfilesState)
        XCTAssertEqual(vm.slotAssignment[SlotCoordinate(layer: .primary, quadrant: .topLeft)], "profile-0")
        XCTAssertEqual(vm.slotAssignment[SlotCoordinate(layer: .primary, quadrant: .topRight)], "profile-1")
        XCTAssertEqual(vm.slotAssignment[SlotCoordinate(layer: .primary, quadrant: .bottomLeft)], "profile-2")
        XCTAssertNil(vm.slotAssignment[SlotCoordinate(layer: .primary, quadrant: .bottomRight)])

        // Verify persisted to SlotAssignmentStore
        let persisted = slotStore.load()
        XCTAssertEqual(persisted, vm.slotAssignment)

        // Live sync: remove profile-1 and add profile-3 -> profile-3 fills the freed slot
        let updated = [
            initial[0],
            initial[2],
            SafariProfile(id: "profile-3", name: "Work", color: .green, orderIndex: 3)
        ]
        vm.updateProfiles(updated)

        XCTAssertEqual(vm.slotAssignment[SlotCoordinate(layer: .primary, quadrant: .topLeft)], "profile-0")
        XCTAssertEqual(vm.slotAssignment[SlotCoordinate(layer: .primary, quadrant: .topRight)], "profile-3")
        XCTAssertEqual(vm.slotAssignment[SlotCoordinate(layer: .primary, quadrant: .bottomLeft)], "profile-2")
        XCTAssertNil(vm.slotAssignment[SlotCoordinate(layer: .primary, quadrant: .bottomRight)])
    }

    // MARK: - Drag-Swap & Tray-to-Quadrant Assignment

    func testDragSwapBetweenQuadrantsAndTrayToQuadrantAssignment() {
        let profiles = makeProfiles(count: 6)
        var changeCallbackCount = 0
        let vm = OctofariViewModel(
            profiles: profiles,
            slotStore: slotStore,
            defaults: defaults,
            onSlotAssignmentChanged: { _ in changeCallbackCount += 1 }
        )

        let tl = SlotCoordinate(layer: .primary, quadrant: .topLeft)
        let br = SlotCoordinate(layer: .primary, quadrant: .bottomRight)

        // Quadrant-to-quadrant drag swap via wire payload
        let slotPayload = OctofariViewModel.DragPayload.slot(tl).rawValue
        XCTAssertEqual(slotPayload, "slot:0")
        XCTAssertTrue(vm.handleDrop(payload: slotPayload, onto: br))

        XCTAssertEqual(vm.slotAssignment[tl], "profile-3")
        XCTAssertEqual(vm.slotAssignment[br], "profile-0")
        XCTAssertEqual(changeCallbackCount, 1)

        // Tray profiles for primary layer should contain profile-4 and profile-5
        XCTAssertEqual(Set(vm.trayProfiles.map(\.id)), Set(["profile-4", "profile-5"]))

        // Tray-to-quadrant drop swaps profile-4 into topLeft and moves profile-3 to option.topLeft
        let profilePayload = OctofariViewModel.DragPayload.profile("profile-4").rawValue
        XCTAssertEqual(profilePayload, "profile:profile-4")
        XCTAssertTrue(vm.handleDrop(payload: profilePayload, onto: tl))

        XCTAssertEqual(vm.slotAssignment[tl], "profile-4")
        XCTAssertEqual(vm.slotAssignment[SlotCoordinate(layer: .option, quadrant: .topLeft)], "profile-3")

        // Dropping a profile onto a layer tab assigns it to that layer and switches selectedLayer
        XCTAssertTrue(vm.handleDrop(payload: "profile:profile-0", onto: .option))
        XCTAssertEqual(vm.selectedLayer, .option)
        XCTAssertEqual(vm.slotAssignment[SlotCoordinate(layer: .option, quadrant: .bottomLeft)], "profile-0")

        // Clearing a slot persists the removal
        vm.clearSlot(tl)
        XCTAssertNil(vm.slotAssignment[tl])
        XCTAssertNil(slotStore.load()[tl])

        // Invalid payload returns false
        XCTAssertFalse(vm.handleDrop(payload: "invalid:123", onto: tl))
    }

    // MARK: - Overflow Layer Visibility

    func testOverflowLayerVisibilityForFourVsFiveProfiles() {
        let vm = OctofariViewModel(slotStore: slotStore, defaults: defaults)

        vm.updateProfiles(makeProfiles(count: 4))
        XCTAssertFalse(vm.showOverflowLayers)

        vm.updateProfiles(makeProfiles(count: 5))
        XCTAssertTrue(vm.showOverflowLayers)

        vm.selectedLayer = .option
        // Shrinking back to 4 profiles cleans overflow and resets selectedLayer to .primary
        vm.updateProfiles(makeProfiles(count: 4))
        XCTAssertFalse(vm.showOverflowLayers)
        XCTAssertEqual(vm.selectedLayer, .primary)
    }

    // MARK: - DockIconState & Tip Persistence

    func testDockIconStateAndDismissedTipPersistence() {
        let profiles = makeProfiles(count: 4)
        let vm = OctofariViewModel(
            profiles: profiles,
            slotStore: slotStore,
            defaults: defaults,
            activityStates: [
                "profile-0": .focused,
                "profile-1": .open
            ]
        )

        let iconState = vm.dockIconState(for: .primary, hoveredQuadrant: .topRight)
        XCTAssertEqual(iconState.layer, .primary)
        XCTAssertEqual(iconState.topLeft.profile?.id, "profile-0")
        XCTAssertEqual(iconState.topLeft.activity, .focused)
        XCTAssertFalse(iconState.topLeft.isHovered)

        XCTAssertEqual(iconState.topRight.profile?.id, "profile-1")
        XCTAssertEqual(iconState.topRight.activity, .open)
        XCTAssertTrue(iconState.topRight.isHovered)

        XCTAssertEqual(iconState.bottomLeft.activity, .closed)

        // Tip dismissal persists across ViewModel instances
        XCTAssertFalse(vm.dismissedNativeSafariTip)
        vm.dismissNativeSafariTip()
        XCTAssertTrue(vm.dismissedNativeSafariTip)

        let reloadedVM = OctofariViewModel(slotStore: slotStore, defaults: defaults)
        XCTAssertTrue(reloadedVM.dismissedNativeSafariTip)
    }

    // MARK: - DockMenuBuilder Structure & Actions

    func testDockMenuBuilderStructureAndStatusIndicators() {
        let profiles = makeProfiles(count: 6)
        var assignment = SlotAssignment()
        assignment.reconcile(with: profiles)

        let activity: [String: ProfileActivityState] = [
            "profile-0": .focused,
            "profile-1": .open,
            "profile-4": .open
        ]

        var configured = false
        var selectedProfile: SafariProfile?
        var openedSettings = false
        var refreshed = false

        let builder = DockMenuBuilder()
        let menu = builder.buildMenu(
            profiles: profiles,
            slotAssignment: assignment,
            activityStates: activity,
            actions: DockMenuBuilder.Actions(
                onConfigureOctofari: { configured = true },
                onSelectProfile: { selectedProfile = $0 },
                onOpenSafariProfilesSettings: { openedSettings = true },
                onRefreshProfiles: { refreshed = true }
            )
        )

        let titles = menu.items.map { $0.isSeparatorItem ? "---" : $0.title }

        XCTAssertEqual(titles, [
            "Configure Octofari…",
            "---",
            "Default",
            "● Personal",
            "○ Profile 2",
            "Profile 3",
            "Profile 4",
            "---",
            "Option ⌥",
            "○ Profile 5",
            "Profile 6",
            "---",
            "Open Safari Profiles Settings…",
            "Refresh Profiles"
        ])

        // Trigger menu item actions directly to verify wiring
        if let configureItem = menu.items.first, let action = configureItem.action {
            _ = configureItem.target?.perform(action, with: configureItem)
        }
        XCTAssertTrue(configured)

        if let profileItem = menu.items.first(where: { $0.title == "○ Profile 5" }),
           let action = profileItem.action {
            _ = profileItem.target?.perform(action, with: profileItem)
        }
        XCTAssertEqual(selectedProfile?.id, "profile-4")

        if let settingsItem = menu.items.first(where: { $0.title == "Open Safari Profiles Settings…" }),
           let action = settingsItem.action {
            _ = settingsItem.target?.perform(action, with: settingsItem)
        }
        XCTAssertTrue(openedSettings)

        if let refreshItem = menu.items.first(where: { $0.title == "Refresh Profiles" }),
           let action = refreshItem.action {
            _ = refreshItem.target?.perform(action, with: refreshItem)
        }
        XCTAssertTrue(refreshed)
    }

    func testDockMenuBuilderEmptyState() {
        let builder = DockMenuBuilder()
        let menu = builder.buildMenu(
            profiles: [],
            slotAssignment: SlotAssignment(),
            activityStates: [:],
            actions: DockMenuBuilder.Actions()
        )

        let titles = menu.items.map { $0.isSeparatorItem ? "---" : $0.title }
        XCTAssertEqual(titles, [
            "Configure Octofari…",
            "---",
            "No Safari Profiles Found",
            "---",
            "Open Safari Profiles Settings…",
            "Refresh Profiles"
        ])
    }
}
