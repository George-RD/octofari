import AppKit
import ApplicationServices
import Darwin
import Foundation

/// Checks and requests macOS Accessibility and Full Disk Access permissions.
public final class PermissionsManager: PermissionsChecking, Sendable {
    public static let accessibilitySettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"
    )!
    public static let fullDiskAccessSettingsURL = URL(
        string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
    )!

    public let databasePaths: [String]

    public init(databasePaths: [String] = SafariProfileDatabaseReader.defaultDatabasePaths) {
        self.databasePaths = databasePaths
    }

    public func currentSnapshot() -> PermissionsSnapshot {
        let accessibility: PermissionStatus = AXIsProcessTrusted() ? .granted : .denied
        let fullDiskAccess = checkFullDiskAccess()
        return PermissionsSnapshot(
            accessibility: accessibility,
            fullDiskAccess: fullDiskAccess
        )
    }

    public func checkFullDiskAccess() -> PermissionStatus {
        var sawPermissionDenied = false

        for path in databasePaths {
            let fd = open(path, O_RDONLY)
            if fd >= 0 {
                close(fd)
                return .granted
            }
            if errno == EPERM || errno == EACCES {
                sawPermissionDenied = true
            }
        }

        if sawPermissionDenied {
            return .denied
        }

        // If neither DB file existed (ENOENT), probe parent Safari directories to
        // distinguish TCC denial from Safari never having been launched.
        for path in databasePaths {
            let parent = URL(fileURLWithPath: path).deletingLastPathComponent().path
            let fd = open(parent, O_RDONLY)
            if fd >= 0 {
                close(fd)
            } else if errno == EPERM || errno == EACCES {
                return .denied
            }
        }

        return .unknown
    }

    public func requestAccessibilityPrompt() {
        let options = ["AXTrustedCheckOptionPrompt": kCFBooleanTrue!] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    public func openAccessibilitySettings() {
        NSWorkspace.shared.open(Self.accessibilitySettingsURL)
    }

    public func openFullDiskAccessSettings() {
        NSWorkspace.shared.open(Self.fullDiskAccessSettingsURL)
    }

    public func revealAppInFinder() {
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
    }
}
