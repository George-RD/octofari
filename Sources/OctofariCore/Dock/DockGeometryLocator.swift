import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

/// The screen edge where the macOS Dock is positioned.
public enum DockOrientation: String, Equatable, Hashable, Sendable {
    case bottom
    case left
    case right

    /// Reads the current Dock orientation from `com.apple.dock` preferences.
    /// Defaults to `.bottom` when the key is absent or unrecognized.
    public static func current(defaults: UserDefaults? = UserDefaults(suiteName: "com.apple.dock")) -> DockOrientation {
        guard let raw = defaults?.string(forKey: "orientation")?.lowercased(),
              let orientation = DockOrientation(rawValue: raw) else {
            return .bottom
        }
        return orientation
    }
}

/// Pure geometric hit-testing and coordinate conversion utilities for Octofari's Dock icon.
/// All hit-testing operates in Quartz global coordinates (origin top-left of primary display, Y downward).
public struct QuadrantHitTester: Sendable {
    public init() {}

    /// Maps a Quartz global point to one of the four quadrants of `iconRect`,
    /// or returns `nil` if `iconRect` is empty or `quartzPoint` lies outside it.
    public static func quadrant(at quartzPoint: CGPoint, in iconRect: CGRect) -> Quadrant? {
        guard iconRect.width > 0, iconRect.height > 0 else {
            return nil
        }
        guard quartzPoint.x >= iconRect.minX,
              quartzPoint.x <= iconRect.maxX,
              quartzPoint.y >= iconRect.minY,
              quartzPoint.y <= iconRect.maxY else {
            return nil
        }

        let nx = (quartzPoint.x - iconRect.minX) / iconRect.width
        let ny = (quartzPoint.y - iconRect.minY) / iconRect.height
        return Quadrant.from(normalizedQuartzPoint: CGPoint(x: nx, y: ny))
    }

    /// Instance convenience forwarding to `QuadrantHitTester.quadrant(at:in:)`.
    public func quadrant(at quartzPoint: CGPoint, in iconRect: CGRect) -> Quadrant? {
        Self.quadrant(at: quartzPoint, in: iconRect)
    }

    /// Converts a rect from Quartz global coordinates (top-left origin, Y downward)
    /// to Cocoa/AppKit global coordinates (bottom-left origin, Y upward).
    public static func quartzToCocoa(rect quartzRect: CGRect, primaryDisplayHeight: CGFloat) -> CGRect {
        CGRect(
            x: quartzRect.origin.x,
            y: primaryDisplayHeight - quartzRect.origin.y - quartzRect.height,
            width: quartzRect.width,
            height: quartzRect.height
        )
    }

    /// Converts a rect from Quartz global coordinates to Cocoa/AppKit coordinates
    /// using the current primary display height.
    public static func quartzToCocoa(rect quartzRect: CGRect) -> CGRect {
        quartzToCocoa(rect: quartzRect, primaryDisplayHeight: primaryDisplayHeight())
    }

    /// Converts a point from Quartz global coordinates to Cocoa/AppKit global coordinates.
    public static func quartzToCocoa(point quartzPoint: CGPoint, primaryDisplayHeight: CGFloat) -> CGPoint {
        CGPoint(
            x: quartzPoint.x,
            y: primaryDisplayHeight - quartzPoint.y
        )
    }

    /// Returns the height of the primary display in Quartz points.
    public static func primaryDisplayHeight() -> CGFloat {
        CGDisplayBounds(CGMainDisplayID()).height
    }

    /// Returns `true` if `quartzPoint` is within `margin` points of `rect`.
    public static func isPoint(_ quartzPoint: CGPoint, nearRect rect: CGRect, margin: CGFloat) -> Bool {
        guard rect.width > 0, rect.height > 0 else { return false }
        return rect.insetBy(dx: -margin, dy: -margin).contains(quartzPoint)
    }

    /// Returns `true` if `quartzPoint` is within `margin` points of the Dock edge of `displayBounds`.
    public static func isPoint(
        _ quartzPoint: CGPoint,
        nearDockEdge orientation: DockOrientation,
        inDisplayBounds displayBounds: CGRect,
        margin: CGFloat
    ) -> Bool {
        guard displayBounds.width > 0, displayBounds.height > 0 else { return false }
        let band: CGRect
        switch orientation {
        case .bottom:
            band = CGRect(
                x: displayBounds.minX,
                y: displayBounds.maxY - margin,
                width: displayBounds.width,
                height: margin
            )
        case .left:
            band = CGRect(
                x: displayBounds.minX,
                y: displayBounds.minY,
                width: margin,
                height: displayBounds.height
            )
        case .right:
            band = CGRect(
                x: displayBounds.maxX - margin,
                y: displayBounds.minY,
                width: margin,
                height: displayBounds.height
            )
        }
        return band.contains(quartzPoint)
    }
}

/// Locates Octofari's Dock icon via the macOS Accessibility API (`AXUIElement`)
/// and reads its live frame in Quartz top-left coordinates.
///
/// Caches the resolved `AXDockItem` handle and automatically invalidates it if
/// `com.apple.dock` restarts or any AX attribute read fails.
public final class DockGeometryLocator: @unchecked Sendable {
    private let lock = NSLock()
    private let targetBundleURL: URL
    private let fallbackTitles: [String]

    private var cachedDockPID: pid_t?
    private var cachedDockItem: AXUIElement?

    public init(
        bundleURL: URL = Bundle.main.bundleURL,
        fallbackTitles: [String]? = nil
    ) {
        self.targetBundleURL = bundleURL.standardizedFileURL
        if let fallbackTitles {
            self.fallbackTitles = fallbackTitles
        } else {
            var titles: [String] = []
            if let displayName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String,
               !displayName.isEmpty {
                titles.append(displayName)
            }
            if let bundleName = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String,
               !bundleName.isEmpty,
               !titles.contains(bundleName) {
                titles.append(bundleName)
            }
            if !titles.contains("Octofari") {
                titles.append("Octofari")
            }
            self.fallbackTitles = titles
        }
    }

    /// Returns the current macOS Dock orientation (`bottom`, `left`, or `right`).
    public func currentDockOrientation() -> DockOrientation {
        DockOrientation.current()
    }

    /// Clears any cached `AXDockItem` reference.
    public func invalidateCache() {
        lock.lock()
        cachedDockPID = nil
        cachedDockItem = nil
        lock.unlock()
    }

    /// Reads Octofari's live Dock icon rect in Quartz global coordinates (top-left origin).
    /// Always queries live `AXPosition` and `AXSize` so Dock Magnification, auto-hide,
    /// orientation changes, and multi-monitor movement are accurately reflected.
    public func liveIconRect() -> CGRect? {
        guard let dockApp = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else {
            invalidateCache()
            return nil
        }

        let dockPID = dockApp.processIdentifier

        // Attempt to use the cached AXDockItem if the Dock PID hasn't changed.
        if let cached = cachedElement(forDockPID: dockPID) {
            if let rect = readFrame(of: cached) {
                return rect
            }
            // Attribute read failed (e.g. .invalidUIElement / .cannotComplete); invalidate and re-resolve.
            invalidateCache()
        }

        guard let resolved = resolveDockItem(dockPID: dockPID) else {
            return nil
        }

        lock.lock()
        cachedDockPID = dockPID
        cachedDockItem = resolved
        lock.unlock()

        return readFrame(of: resolved)
    }

    /// Reads Octofari's live Dock icon rect converted to Cocoa/AppKit global coordinates.
    public func liveIconCocoaRect() -> CGRect? {
        guard let quartzRect = liveIconRect() else { return nil }
        return QuadrantHitTester.quartzToCocoa(rect: quartzRect)
    }

    // MARK: - Private Helpers

    private func cachedElement(forDockPID pid: pid_t) -> AXUIElement? {
        lock.lock()
        defer { lock.unlock() }
        guard cachedDockPID == pid else {
            cachedDockPID = nil
            cachedDockItem = nil
            return nil
        }
        return cachedDockItem
    }

    private func resolveDockItem(dockPID: pid_t) -> AXUIElement? {
        let dockElement = AXUIElementCreateApplication(dockPID)
        guard let topChildren = copyChildren(of: dockElement) else {
            return nil
        }

        // Find the AXList containing AXDockItem children.
        let listElements = topChildren.filter { copyStringAttribute($0, kAXRoleAttribute) == "AXList" }
        var titleFallbackMatch: AXUIElement?

        for list in listElements {
            guard let items = copyChildren(of: list) else { continue }
            for item in items {
                guard copyStringAttribute(item, kAXRoleAttribute) == "AXDockItem" else { continue }

                // Primary match: AXURL standardized path matches our bundle URL.
                if let itemURL = copyURLAttribute(item, kAXURLAttribute),
                   itemURL.standardizedFileURL == targetBundleURL {
                    return item
                }

                // Fallback match: AXTitle matches our bundle display name / bundle name.
                if titleFallbackMatch == nil,
                   let title = copyStringAttribute(item, kAXTitleAttribute),
                   fallbackTitles.contains(where: { $0.caseInsensitiveCompare(title) == .orderedSame }) {
                    titleFallbackMatch = item
                }
            }
        }

        return titleFallbackMatch
    }

    private func readFrame(of element: AXUIElement) -> CGRect? {
        guard let position = copyCGPointAttribute(element, kAXPositionAttribute),
              let size = copyCGSizeAttribute(element, kAXSizeAttribute),
              size.width > 0,
              size.height > 0 else {
            return nil
        }
        return CGRect(origin: position, size: size)
    }

    private func copyChildren(of element: AXUIElement) -> [AXUIElement]? {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value)
        guard error == .success, let children = value as? [AXUIElement] else {
            return nil
        }
        return children
    }

    private func copyStringAttribute(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard error == .success else { return nil }
        return value as? String
    }

    private func copyURLAttribute(_ element: AXUIElement, _ attribute: String) -> URL? {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard error == .success, let value else { return nil }
        if let url = value as? URL {
            return url
        }
        if let string = value as? String {
            return URL(string: string) ?? URL(fileURLWithPath: string)
        }
        return nil
    }

    private func copyCGPointAttribute(_ element: AXUIElement, _ attribute: String) -> CGPoint? {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard error == .success,
              let raw = value,
              CFGetTypeID(raw) == AXValueGetTypeID() else {
            return nil
        }
        let axValue = unsafeDowncast(raw, to: AXValue.self)
        var point = CGPoint.zero
        guard AXValueGetValue(axValue, .cgPoint, &point) else { return nil }
        return point
    }

    private func copyCGSizeAttribute(_ element: AXUIElement, _ attribute: String) -> CGSize? {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        guard error == .success,
              let raw = value,
              CFGetTypeID(raw) == AXValueGetTypeID() else {
            return nil
        }
        let axValue = unsafeDowncast(raw, to: AXValue.self)
        var size = CGSize.zero
        guard AXValueGetValue(axValue, .cgSize, &size) else { return nil }
        return size
    }
}
