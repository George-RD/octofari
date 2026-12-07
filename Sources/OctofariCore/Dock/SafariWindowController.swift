import AppKit
import ApplicationServices
import Foundation

/// Decision produced by `WindowCyclePlanner` for a profile click.
public enum WindowCycleAction<WindowID: Equatable>: Equatable {
    case launchNewWindow
    case focus(WindowID)
}

extension WindowCycleAction: Sendable where WindowID: Sendable {}

/// Pure, unit-testable planner for Safari window focus and cycling behavior.
///
/// Given a profile's open windows in front-to-back Z-order `[w0, w1, ...]`:
/// - Empty list -> `.launchNewWindow`
/// - Profile not currently focused -> `.focus(w0)` (most recently used window for that profile)
/// - Profile focused with 1 window -> `.focus(w0)`
/// - Profile focused with 2+ windows -> `.focus(windows.last)` (bottom-most window in Z-order),
///   so repeated clicks cycle cleanly through every window without ping-ponging.
public struct WindowCyclePlanner: Sendable {
    public init() {}

    public static func nextAction<WindowID: Equatable>(
        profileWindowsInZOrder windows: [WindowID],
        isProfileFocused: Bool
    ) -> WindowCycleAction<WindowID> {
        guard let targetIndex = nextIndex(windowCount: windows.count, isProfileFocused: isProfileFocused) else {
            return .launchNewWindow
        }
        return .focus(windows[targetIndex])
    }

    public static func nextIndex(windowCount: Int, isProfileFocused: Bool) -> Int? {
        guard windowCount > 0 else { return nil }
        if isProfileFocused && windowCount > 1 {
            return windowCount - 1
        }
        return 0
    }
}

/// Controls Safari window state inspection, profile focusing/cycling, profile launching,
/// and opening Safari Settings -> Profiles using the macOS Accessibility API.
public final class SafariWindowController: SafariWindowControlling, @unchecked Sendable {
    private static let safariBundleID = "com.apple.Safari"
    private static let defaultProfileID = "DefaultProfile"

    private let openWindowProfileIDsProvider: (@Sendable () -> Set<String>)?
    private let controlQueue = DispatchQueue(label: "com.octofari.safari-window-control", qos: .userInitiated)

    public init(
        openWindowProfileIDsProvider: (@Sendable () -> Set<String>)? = nil
    ) {
        self.openWindowProfileIDsProvider = openWindowProfileIDsProvider
    }

    // MARK: - SafariWindowControlling

    public func activityStates(for profiles: [SafariProfile]) -> [String: ProfileActivityState] {
        var states: [String: ProfileActivityState] = [:]
        states.reserveCapacity(profiles.count)
        for profile in profiles {
            states[profile.id] = .closed
        }

        guard let safari = runningSafari() else {
            return states
        }

        let safariAX = AXUIElementCreateApplication(safari.processIdentifier)
        let standardWindows = standardBrowserWindows(in: safariAX)
        let defaultProfile = profiles.first(where: \.isDefault)
            ?? profiles.first(where: { $0.id == Self.defaultProfileID })

        let isSafariFrontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.safariBundleID
        let focusedWindow = isSafariFrontmost ? activeWindow(in: safariAX, fallbackWindows: standardWindows) : nil

        var focusedProfileID: String?

        for window in standardWindows {
            guard let matchedProfile = identifyProfile(
                of: window,
                among: profiles,
                defaultProfile: defaultProfile
            ) else {
                continue
            }

            if states[matchedProfile.id] == .closed {
                states[matchedProfile.id] = .open
            }

            if let focusedWindow, CFEqual(window, focusedWindow) {
                focusedProfileID = matchedProfile.id
            }
        }

        // Corroborate open windows on other macOS Spaces via SafariTabs.db when available.
        if let dbOpenIDs = openWindowProfileIDsProvider?() {
            for id in dbOpenIDs where states[id] == .closed {
                states[id] = .open
            }
        }

        if let focusedProfileID {
            states[focusedProfileID] = .focused
        }

        return states
    }

    public func focusOrLaunch(profile: SafariProfile) {
        guard let safari = runningSafari() else {
            controlQueue.async { [weak self] in
                self?.launchSafariAndOpenProfileWindow(profile: profile)
            }
            return
        }

        let safariAX = AXUIElementCreateApplication(safari.processIdentifier)
        let standardWindows = standardBrowserWindows(in: safariAX)
        let matchingWindows = standardWindows.filter { windowMatchesProfile($0, profile: profile) }

        let isSafariFrontmost = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.safariBundleID
        let focusedWindow = isSafariFrontmost ? activeWindow(in: safariAX, fallbackWindows: standardWindows) : nil
        let isProfileFocused: Bool = {
            guard let focusedWindow else { return false }
            return matchingWindows.contains(where: { CFEqual($0, focusedWindow) })
        }()

        let indices = Array(matchingWindows.indices)
        switch WindowCyclePlanner.nextAction(profileWindowsInZOrder: indices, isProfileFocused: isProfileFocused) {
        case .focus(let index):
            raiseAndActivate(window: matchingWindows[index], safari: safari)
        case .launchNewWindow:
            controlQueue.async { [weak self] in
                self?.openNewProfileWindow(profile: profile, safari: safari)
            }
        }
    }

    public func openSafariProfilesSettings() {
        controlQueue.async { [weak self] in
            self?.performOpenSafariProfilesSettings()
        }
    }

    // MARK: - Window Raising & Activation

    private func raiseAndActivate(window: AXUIElement, safari: NSRunningApplication) {
        if copyBoolAttribute(window, kAXMinimizedAttribute) == true {
            AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        }
        AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
        activateSafari(safari)
    }

    private func activateSafari(_ safari: NSRunningApplication) {
        if Thread.isMainThread {
            MainActor.assumeIsolated {
                if let app = NSApp, app.isActive {
                    app.yieldActivation(to: safari)
                }
                safari.activate()
            }
        } else {
            DispatchQueue.main.async {
                if let app = NSApp, app.isActive {
                    app.yieldActivation(to: safari)
                }
                safari.activate()
            }
        }
    }

    // MARK: - Launching & Menu Bar Pressing

    private func launchSafariAndOpenProfileWindow(profile: SafariProfile) {
        guard let safari = ensureSafariRunningWithMenuBar(timeout: 3.0) else {
            return
        }
        openNewProfileWindow(profile: profile, safari: safari)
    }

    private func openNewProfileWindow(profile: SafariProfile, safari: NSRunningApplication) {
        let safariAX = AXUIElementCreateApplication(safari.processIdentifier)
        _ = waitForMenuBar(of: safariAX, timeout: 2.0)

        guard let fileMenu = menuBarItemMenu(in: safariAX, preferredTitle: "File", fallbackIndex: 2) else {
            activateSafari(safari)
            return
        }

        if let submenu = findNewWindowSubmenu(in: fileMenu),
           let targetItem = findProfileMenuItem(in: submenu, profile: profile) {
            AXUIElementPerformAction(targetItem, kAXPressAction as CFString)
            activateSafari(safari)
            return
        }

        // Single-profile fallback: press top-level File -> New Window (⌘N).
        if let newWindowItem = findSingleProfileNewWindowItem(in: fileMenu) {
            AXUIElementPerformAction(newWindowItem, kAXPressAction as CFString)
        }
        activateSafari(safari)
    }

    private func performOpenSafariProfilesSettings() {
        guard let safari = ensureSafariRunningWithMenuBar(timeout: 3.0) else {
            return
        }

        activateSafari(safari)
        let safariAX = AXUIElementCreateApplication(safari.processIdentifier)

        // Press Safari -> Settings… (localization-safe lookup via AXMenuItemCmdChar == ",").
        if let appMenu = menuBarItemMenu(in: safariAX, preferredTitle: "Safari", fallbackIndex: 1),
           let settingsItem = findMenuItem(in: appMenu, cmdChar: ",") {
            AXUIElementPerformAction(settingsItem, kAXPressAction as CFString)
        }

        // Poll briefly for the Settings window and press its "Profiles" toolbar button.
        let deadline = CFAbsoluteTimeGetCurrent() + 1.5
        while CFAbsoluteTimeGetCurrent() < deadline {
            if let profilesButton = findSettingsProfilesButton(in: safariAX) {
                AXUIElementPerformAction(profilesButton, kAXPressAction as CFString)
                activateSafari(safari)
                return
            }
            Thread.sleep(forTimeInterval: 0.05)
        }

        activateSafari(safari)
    }

    private func ensureSafariRunningWithMenuBar(timeout: TimeInterval) -> NSRunningApplication? {
        if let existing = runningSafari() {
            let safariAX = AXUIElementCreateApplication(existing.processIdentifier)
            _ = waitForMenuBar(of: safariAX, timeout: min(timeout, 1.5))
            return existing
        }

        guard let safariURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.safariBundleID) else {
            return nil
        }

        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        let semaphore = DispatchSemaphore(value: 0)
        NSWorkspace.shared.openApplication(at: safariURL, configuration: config) { _, _ in
            semaphore.signal()
        }
        _ = semaphore.wait(timeout: .now() + min(timeout, 2.0))

        let deadline = CFAbsoluteTimeGetCurrent() + timeout
        while CFAbsoluteTimeGetCurrent() < deadline {
            if let safari = runningSafari() {
                let safariAX = AXUIElementCreateApplication(safari.processIdentifier)
                if menuBarChildren(of: safariAX)?.isEmpty == false {
                    return safari
                }
            }
            Thread.sleep(forTimeInterval: 0.05)
        }

        return runningSafari()
    }

    private func waitForMenuBar(of safariAX: AXUIElement, timeout: TimeInterval) -> Bool {
        let deadline = CFAbsoluteTimeGetCurrent() + timeout
        while CFAbsoluteTimeGetCurrent() < deadline {
            if let items = menuBarChildren(of: safariAX), !items.isEmpty {
                return true
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return false
    }

    // MARK: - Window & Toolbar Inspection

    private func runningSafari() -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: Self.safariBundleID).first
    }

    private func standardBrowserWindows(in safariAX: AXUIElement) -> [AXUIElement] {
        guard let windows = copyElementArrayAttribute(safariAX, kAXWindowsAttribute) else {
            return []
        }
        return windows.filter { copyStringAttribute($0, kAXSubroleAttribute) == "AXStandardWindow" }
    }

    private func activeWindow(in safariAX: AXUIElement, fallbackWindows: [AXUIElement]) -> AXUIElement? {
        if let focused = copyElementAttribute(safariAX, kAXFocusedWindowAttribute) {
            return focused
        }
        if let main = copyElementAttribute(safariAX, kAXMainWindowAttribute) {
            return main
        }
        return fallbackWindows.first
    }

    private func identifyProfile(
        of window: AXUIElement,
        among profiles: [SafariProfile],
        defaultProfile: SafariProfile?
    ) -> SafariProfile? {
        let toolbarItems = toolbarProfileCandidates(in: window)

        // Check if this is a Private Browsing window so we don't misclassify it as DefaultProfile.
        if isPrivateBrowsingWindow(window, toolbarCandidates: toolbarItems) {
            return nil
        }

        // First pass: exact title match against known profile names.
        for candidate in toolbarItems {
            if let title = candidate.title, !title.isEmpty {
                if let exact = profiles.first(where: { $0.name == title }) {
                    return exact
                }
            }
        }

        // Second pass: case-insensitive title match or description containing "Profile" + profile name.
        for candidate in toolbarItems {
            if let title = candidate.title, !title.isEmpty {
                if let ci = profiles.first(where: { $0.name.caseInsensitiveCompare(title) == .orderedSame }) {
                    return ci
                }
            }
            if let desc = candidate.description,
               desc.localizedCaseInsensitiveContains("Profile") {
                if let match = profiles.first(where: { desc.localizedCaseInsensitiveContains($0.name) }) {
                    return match
                }
            }
        }

        // Unbadged standard non-private window -> DefaultProfile fallback.
        return defaultProfile
    }

    private func windowMatchesProfile(_ window: AXUIElement, profile: SafariProfile) -> Bool {
        let toolbarItems = toolbarProfileCandidates(in: window)
        if isPrivateBrowsingWindow(window, toolbarCandidates: toolbarItems) {
            return false
        }

        for candidate in toolbarItems {
            if let title = candidate.title,
               title.caseInsensitiveCompare(profile.name) == .orderedSame {
                return true
            }
            if let desc = candidate.description,
               desc.localizedCaseInsensitiveContains("Profile"),
               desc.localizedCaseInsensitiveContains(profile.name) {
                return true
            }
        }

        // If the window has an explicit profile badge for a different profile, it's not the default profile.
        let hasExplicitProfileBadge = toolbarItems.contains { candidate in
            if let desc = candidate.description, desc.localizedCaseInsensitiveContains("Profile") {
                return true
            }
            return false
        }

        return profile.isDefault && !hasExplicitProfileBadge
    }

    private struct ToolbarCandidate {
        let role: String
        let title: String?
        let description: String?
    }

    private func toolbarProfileCandidates(in window: AXUIElement) -> [ToolbarCandidate] {
        guard let toolbar = findToolbar(in: window) else {
            return []
        }
        var results: [ToolbarCandidate] = []
        collectToolbarCandidates(from: toolbar, depth: 0, maxDepth: 4, into: &results)
        return results
    }

    private func collectToolbarCandidates(
        from element: AXUIElement,
        depth: Int,
        maxDepth: Int,
        into results: inout [ToolbarCandidate]
    ) {
        guard depth <= maxDepth else { return }

        if depth > 0 {
            let role = copyStringAttribute(element, kAXRoleAttribute) ?? ""
            if role == "AXButton" || role == "AXPopUpButton" || role == "AXMenuButton" {
                let title = copyStringAttribute(element, kAXTitleAttribute)
                let description = copyStringAttribute(element, kAXDescriptionAttribute)
                if title != nil || description != nil {
                    results.append(ToolbarCandidate(role: role, title: title, description: description))
                }
            }
        }

        guard depth < maxDepth, let children = copyElementArrayAttribute(element, kAXChildrenAttribute) else {
            return
        }
        for child in children {
            collectToolbarCandidates(from: child, depth: depth + 1, maxDepth: maxDepth, into: &results)
        }
    }

    private func isPrivateBrowsingWindow(_ window: AXUIElement, toolbarCandidates: [ToolbarCandidate]) -> Bool {
        for candidate in toolbarCandidates {
            if let title = candidate.title, title.caseInsensitiveCompare("Private") == .orderedSame {
                return true
            }
            if let desc = candidate.description, desc.localizedCaseInsensitiveContains("Private Browsing") {
                return true
            }
        }
        if let windowTitle = copyStringAttribute(window, kAXTitleAttribute),
           windowTitle.localizedCaseInsensitiveContains("Private Browsing") {
            return true
        }
        return false
    }

    private func findToolbar(in window: AXUIElement) -> AXUIElement? {
        if let toolbar = copyElementAttribute(window, "AXToolbar") {
            return toolbar
        }
        guard let children = copyElementArrayAttribute(window, kAXChildrenAttribute) else {
            return nil
        }
        return children.first { copyStringAttribute($0, kAXRoleAttribute) == "AXToolbar" }
    }

    private func findSettingsProfilesButton(in safariAX: AXUIElement) -> AXUIElement? {
        guard let windows = copyElementArrayAttribute(safariAX, kAXWindowsAttribute) else {
            return nil
        }
        for window in windows {
            guard let toolbar = findToolbar(in: window) else { continue }
            if let button = findToolbarButton(named: "Profiles", in: toolbar, depth: 0, maxDepth: 3) {
                return button
            }
        }
        return nil
    }

    private func findToolbarButton(
        named name: String,
        in element: AXUIElement,
        depth: Int,
        maxDepth: Int
    ) -> AXUIElement? {
        guard depth <= maxDepth else { return nil }
        let role = copyStringAttribute(element, kAXRoleAttribute)
        if role == "AXButton" {
            let title = copyStringAttribute(element, kAXTitleAttribute)
            let desc = copyStringAttribute(element, kAXDescriptionAttribute)
            if title?.caseInsensitiveCompare(name) == .orderedSame ||
                desc?.caseInsensitiveCompare(name) == .orderedSame {
                return element
            }
        }
        guard depth < maxDepth, let children = copyElementArrayAttribute(element, kAXChildrenAttribute) else {
            return nil
        }
        for child in children {
            if let found = findToolbarButton(named: name, in: child, depth: depth + 1, maxDepth: maxDepth) {
                return found
            }
        }
        return nil
    }

    // MARK: - Menu Traversal Helpers

    private func menuBarChildren(of app: AXUIElement) -> [AXUIElement]? {
        guard let menuBar = copyElementAttribute(app, kAXMenuBarAttribute) else {
            return nil
        }
        return copyElementArrayAttribute(menuBar, kAXChildrenAttribute)
    }

    private func menuBarItemMenu(
        in app: AXUIElement,
        preferredTitle: String,
        fallbackIndex: Int
    ) -> AXUIElement? {
        guard let items = menuBarChildren(of: app), !items.isEmpty else {
            return nil
        }

        let targetBarItem: AXUIElement? =
            items.first { copyStringAttribute($0, kAXTitleAttribute)?.caseInsensitiveCompare(preferredTitle) == .orderedSame }
            ?? (items.indices.contains(fallbackIndex) ? items[fallbackIndex] : nil)

        guard let targetBarItem,
              let children = copyElementArrayAttribute(targetBarItem, kAXChildrenAttribute) else {
            return nil
        }
        return children.first { copyStringAttribute($0, kAXRoleAttribute) == "AXMenu" } ?? children.first
    }

    private func findNewWindowSubmenu(in fileMenu: AXUIElement) -> AXUIElement? {
        guard let items = copyElementArrayAttribute(fileMenu, kAXChildrenAttribute) else {
            return nil
        }

        // First look for an item titled "New Window" that owns an AXMenu submenu.
        for item in items {
            guard let title = copyStringAttribute(item, kAXTitleAttribute),
                  title.localizedCaseInsensitiveContains("New Window"),
                  let submenu = childMenu(of: item) else {
                continue
            }
            return submenu
        }

        // Localization-safe fallback: any menu item owning a submenu whose items include ⌘⌥⇧0 / profile window items.
        for item in items {
            guard let submenu = childMenu(of: item),
                  let subItems = copyElementArrayAttribute(submenu, kAXChildrenAttribute),
                  !subItems.isEmpty else {
                continue
            }
            let hasProfileShortcut = subItems.contains { subItem in
                copyStringAttribute(subItem, kAXMenuItemCmdCharAttribute) == "0"
            }
            if hasProfileShortcut {
                return submenu
            }
        }

        return nil
    }

    private func findProfileMenuItem(in submenu: AXUIElement, profile: SafariProfile) -> AXUIElement? {
        guard let items = copyElementArrayAttribute(submenu, kAXChildrenAttribute) else {
            return nil
        }

        let expectedTitle = "New \(profile.name) Window"

        // 1. Exact "New <Profile> Window" match.
        if let exact = items.first(where: {
            copyStringAttribute($0, kAXTitleAttribute)?.caseInsensitiveCompare(expectedTitle) == .orderedSame
        }) {
            return exact
        }

        // 2. Contains profile name (covers localized templates like "<Profile>").
        if let contains = items.first(where: {
            guard let title = copyStringAttribute($0, kAXTitleAttribute) else { return false }
            return title.localizedCaseInsensitiveContains(profile.name)
        }) {
            return contains
        }

        // 3. DefaultProfile fallback via ⌘⌥⇧0 or first menu item.
        if profile.isDefault {
            if let shortcutZero = items.first(where: {
                copyStringAttribute($0, kAXMenuItemCmdCharAttribute) == "0"
            }) {
                return shortcutZero
            }
            return items.first
        }

        return nil
    }

    private func findSingleProfileNewWindowItem(in fileMenu: AXUIElement) -> AXUIElement? {
        guard let items = copyElementArrayAttribute(fileMenu, kAXChildrenAttribute) else {
            return nil
        }

        // Prefer Command-only "N" (AXMenuItemCmdModifiers == 0 means Command only in AX).
        if let cmdN = items.first(where: { item in
            guard copyStringAttribute(item, kAXMenuItemCmdCharAttribute)?.uppercased() == "N" else {
                return false
            }
            let modifiers = copyIntAttribute(item, kAXMenuItemCmdModifiersAttribute) ?? 0
            return modifiers == 0
        }) {
            return cmdN
        }

        return items.first {
            copyStringAttribute($0, kAXTitleAttribute)?.caseInsensitiveCompare("New Window") == .orderedSame
        }
    }

    private func findMenuItem(in menu: AXUIElement, cmdChar: String) -> AXUIElement? {
        guard let items = copyElementArrayAttribute(menu, kAXChildrenAttribute) else {
            return nil
        }
        return items.first {
            copyStringAttribute($0, kAXMenuItemCmdCharAttribute) == cmdChar
        }
    }

    private func childMenu(of menuItem: AXUIElement) -> AXUIElement? {
        guard let children = copyElementArrayAttribute(menuItem, kAXChildrenAttribute) else {
            return nil
        }
        return children.first { copyStringAttribute($0, kAXRoleAttribute) == "AXMenu" }
    }

    // MARK: - Low-Level AX Attribute Readers

    private func copyElementAttribute(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard error == .success,
              let raw = value,
              CFGetTypeID(raw) == AXUIElementGetTypeID() else {
            return nil
        }
        return unsafeDowncast(raw, to: AXUIElement.self)
    }

    private func copyElementArrayAttribute(_ element: AXUIElement, _ attribute: String) -> [AXUIElement]? {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard error == .success else { return nil }
        return value as? [AXUIElement]
    }

    private func copyStringAttribute(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard error == .success else { return nil }
        return value as? String
    }

    private func copyBoolAttribute(_ element: AXUIElement, _ attribute: String) -> Bool? {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard error == .success else { return nil }
        return value as? Bool
    }

    private func copyIntAttribute(_ element: AXUIElement, _ attribute: String) -> Int? {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard error == .success else { return nil }
        return value as? Int
    }
}
