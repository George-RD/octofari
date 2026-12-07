import AppKit
import ApplicationServices
import Foundation

/// Accessibility-only fallback profile discovery when Full Disk Access is denied.
///
/// Inspects running `com.apple.Safari`'s `AXMenuBar` -> `File` -> `New Window`
/// submenu (`New <Profile> Window` items) to discover profile names and order,
/// assigning deterministic fallback colors from the Safari palette.
public final class SafariAXProfileFallback: Sendable {
    public init() {}

    /// Discovers Safari profiles from Safari's live Accessibility menu bar.
    /// Returns an empty array if Safari is not running or Accessibility is unavailable.
    public func discoverProfiles() -> [SafariProfile] {
        guard AXIsProcessTrusted() else { return [] }
        guard let safari = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari").first else {
            return []
        }

        let appElement = AXUIElementCreateApplication(safari.processIdentifier)
        guard let menuBar = copyAXElement(from: appElement, attribute: kAXMenuBarAttribute) else {
            return []
        }

        let menuBarItems = copyAXChildren(of: menuBar)
        guard let fileMenuBarItem = findFileMenuBarItem(in: menuBarItems),
              let fileMenu = copyAXChildren(of: fileMenuBarItem).first(where: { copyAXRole(of: $0) == "AXMenu" }) else {
            return []
        }

        let fileItems = copyAXChildren(of: fileMenu)
        guard let newWindowSubmenu = findNewWindowSubmenu(in: fileItems) else {
            // Single-profile Safari has a direct "New Window" item with no submenu.
            if hasDirectNewWindowItem(in: fileItems) {
                return [
                    SafariProfile(
                        id: "DefaultProfile",
                        name: "Personal",
                        color: ProfileColor.fallback(forIndex: 0),
                        symbolName: "person",
                        isDefault: true,
                        orderIndex: 0
                    )
                ]
            }
            return []
        }

        let submenuItems = copyAXChildren(of: newWindowSubmenu)
        var discoveredNames: [String] = []
        var seenLowercased = Set<String>()

        for item in submenuItems {
            guard let title = copyAXTitle(of: item),
                  let profileName = Self.parseProfileName(fromMenuItemTitle: title) else {
                continue
            }
            let key = profileName.lowercased()
            if seenLowercased.insert(key).inserted {
                discoveredNames.append(profileName)
            }
        }

        return discoveredNames.enumerated().map { index, name in
            let isDefault = (index == 0)
            let id = isDefault ? "DefaultProfile" : "ax-profile-\(name.lowercased())"
            return SafariProfile(
                id: id,
                name: name,
                color: ProfileColor.fallback(forIndex: index),
                symbolName: isDefault ? "person" : nil,
                isDefault: isDefault,
                orderIndex: index
            )
        }
    }

    /// Parses `"New <Profile> Window"` menu item titles into `<Profile>`.
    /// Returns `nil` for `"New Private Window"`, `"New Window"`, or unrelated menu items.
    public static func parseProfileName(fromMenuItemTitle title: String) -> String? {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let lower = trimmed.lowercased()
        let prefix = "new "
        let suffix = " window"

        guard lower.hasPrefix(prefix), lower.hasSuffix(suffix) else {
            return nil
        }

        let start = trimmed.index(trimmed.startIndex, offsetBy: prefix.count)
        let end = trimmed.index(trimmed.endIndex, offsetBy: -suffix.count)
        guard start < end else { return nil }

        let middle = trimmed[start..<end].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !middle.isEmpty else { return nil }

        // Skip Safari's Private Browsing menu item.
        if middle.lowercased() == "private" {
            return nil
        }

        return middle
    }

    // MARK: - AX Traversal Helpers

    private func findFileMenuBarItem(in items: [AXUIElement]) -> AXUIElement? {
        if let byTitle = items.first(where: { copyAXTitle(of: $0)?.lowercased() == "file" }) {
            return byTitle
        }
        // Menu bar order: 0 = Apple, 1 = Safari, 2 = File.
        if items.count > 2 {
            return items[2]
        }
        return nil
    }

    private func findNewWindowSubmenu(in fileItems: [AXUIElement]) -> AXUIElement? {
        // Primary: "New Window" item that owns a child AXMenu.
        for item in fileItems {
            let children = copyAXChildren(of: item)
            guard let submenu = children.first(where: { copyAXRole(of: $0) == "AXMenu" }) else {
                continue
            }
            if let title = copyAXTitle(of: item), title.lowercased() == "new window" {
                return submenu
            }
        }

        // Fallback (localized): any submenu containing items matching "New <Profile> Window".
        for item in fileItems {
            let children = copyAXChildren(of: item)
            guard let submenu = children.first(where: { copyAXRole(of: $0) == "AXMenu" }) else {
                continue
            }
            let subItems = copyAXChildren(of: submenu)
            if subItems.contains(where: { Self.parseProfileName(fromMenuItemTitle: copyAXTitle(of: $0) ?? "") != nil }) {
                return submenu
            }
        }

        return nil
    }

    private func hasDirectNewWindowItem(in fileItems: [AXUIElement]) -> Bool {
        fileItems.contains { item in
            if let title = copyAXTitle(of: item), title.lowercased() == "new window" {
                return true
            }
            if let cmdChar = copyAXString(from: item, attribute: "AXMenuItemCmdChar"),
               cmdChar.uppercased() == "N" {
                return true
            }
            return false
        }
    }

    private func copyAXElement(from element: AXUIElement, attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let ref = value,
              CFGetTypeID(ref) == AXUIElementGetTypeID() else {
            return nil
        }
        return (ref as! AXUIElement)
    }

    private func copyAXChildren(of element: AXUIElement) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success,
              let array = value as? [AXUIElement] else {
            return []
        }
        return array
    }

    private func copyAXString(from element: AXUIElement, attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let str = value as? String else {
            return nil
        }
        return str
    }

    private func copyAXTitle(of element: AXUIElement) -> String? {
        copyAXString(from: element, attribute: kAXTitleAttribute)
    }

    private func copyAXRole(of element: AXUIElement) -> String? {
        copyAXString(from: element, attribute: kAXRoleAttribute)
    }
}
