import AppKit
import Foundation

/// Errors thrown when exporting rendered Octofari icons to PNG, `.iconset`, or `.icns`.
public enum AppIconExportError: Error, LocalizedError, Sendable {
    case imageEncodingFailed
    case iconutilFailed(exitCode: Int32, stderr: String)

    public var errorDescription: String? {
        switch self {
        case .imageEncodingFailed:
            return "Failed to encode NSImage as PNG data."
        case let .iconutilFailed(exitCode, stderr):
            return "iconutil failed with exit code \(exitCode): \(stderr)"
        }
    }
}

/// Renders and exports static PNGs, `.iconset` directories, and `.icns` bundles for `Octofari.app`.
public struct AppIconExporter: Sendable {
    public struct IconsetEntry: Sendable {
        public let filename: String
        public let pixelDimension: Int

        public init(filename: String, pixelDimension: Int) {
            self.filename = filename
            self.pixelDimension = pixelDimension
        }
    }

    /// Standard macOS `AppIcon.iconset` file layout (16×16 through 1024×1024).
    public static let standardIconsetEntries: [IconsetEntry] = [
        IconsetEntry(filename: "icon_16x16.png", pixelDimension: 16),
        IconsetEntry(filename: "icon_16x16@2x.png", pixelDimension: 32),
        IconsetEntry(filename: "icon_32x32.png", pixelDimension: 32),
        IconsetEntry(filename: "icon_32x32@2x.png", pixelDimension: 64),
        IconsetEntry(filename: "icon_128x128.png", pixelDimension: 128),
        IconsetEntry(filename: "icon_128x128@2x.png", pixelDimension: 256),
        IconsetEntry(filename: "icon_256x256.png", pixelDimension: 256),
        IconsetEntry(filename: "icon_256x256@2x.png", pixelDimension: 512),
        IconsetEntry(filename: "icon_512x512.png", pixelDimension: 512),
        IconsetEntry(filename: "icon_512x512@2x.png", pixelDimension: 1024)
    ]

    /// Default 4-quadrant Octofari icon state (Blue, Purple, Green, Orange) for static app bundling.
    public static var defaultIconState: DockIconState {
        DockIconState(
            layer: .primary,
            topLeft: .init(
                profile: SafariProfile(
                    id: "default-personal",
                    name: "Personal",
                    color: .blue,
                    symbolName: "person.fill",
                    isDefault: true,
                    orderIndex: 0
                ),
                activity: .focused
            ),
            topRight: .init(
                profile: SafariProfile(
                    id: "default-work",
                    name: "Work",
                    color: .purple,
                    symbolName: "briefcase.fill",
                    isDefault: false,
                    orderIndex: 1
                ),
                activity: .open
            ),
            bottomLeft: .init(
                profile: SafariProfile(
                    id: "default-dev",
                    name: "Dev",
                    color: .green,
                    symbolName: "chevron.left.forwardslash.chevron.right",
                    isDefault: false,
                    orderIndex: 2
                ),
                activity: .open
            ),
            bottomRight: .init(
                profile: SafariProfile(
                    id: "default-play",
                    name: "Play",
                    color: .orange,
                    symbolName: "sparkles",
                    isDefault: false,
                    orderIndex: 3
                ),
                activity: .open
            )
        )
    }

    private let renderer: any DockIconRendering

    public init(renderer: any DockIconRendering = SafariQuadrantIconRenderer()) {
        self.renderer = renderer
    }

    /// Encodes an `NSImage` into PNG `Data`, preserving exact pixel dimensions.
    public static func pngData(from image: NSImage) throws -> Data {
        if let bitmap = image.representations.compactMap({ $0 as? NSBitmapImageRep }).first,
           let data = bitmap.representation(using: .png, properties: [:]) {
            return data
        }

        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw AppIconExportError.imageEncodingFailed
        }
        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        guard let data = bitmap.representation(using: .png, properties: [:]) else {
            throw AppIconExportError.imageEncodingFailed
        }
        return data
    }

    /// Saves an `NSImage` as a PNG file at `url`, creating parent directories if needed.
    public static func savePNG(_ image: NSImage, to url: URL) throws {
        let data = try pngData(from: image)
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    /// Instance convenience wrapper for `AppIconExporter.savePNG(_:to:)`.
    public func savePNG(_ image: NSImage, to url: URL) throws {
        try Self.savePNG(image, to: url)
    }

    /// Renders and writes a complete macOS `AppIcon.iconset` directory at `iconsetURL`.
    public func exportIconset(
        state: DockIconState = AppIconExporter.defaultIconState,
        to iconsetURL: URL
    ) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: iconsetURL.path) {
            try fm.removeItem(at: iconsetURL)
        }
        try fm.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

        for entry in Self.standardIconsetEntries {
            let dim = CGFloat(entry.pixelDimension)
            let image = renderer.renderIcon(state: state, size: CGSize(width: dim, height: dim))
            let fileURL = iconsetURL.appendingPathComponent(entry.filename)
            try Self.savePNG(image, to: fileURL)
        }
    }

    /// Generates a complete `AppIcon.icns` file at `icnsURL` using `/usr/bin/iconutil`.
    public func exportICNS(
        state: DockIconState = AppIconExporter.defaultIconState,
        to icnsURL: URL
    ) throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("octofari-iconset-\(UUID().uuidString)", isDirectory: true)
        let iconsetURL = tempRoot.appendingPathComponent("AppIcon.iconset", isDirectory: true)

        defer {
            try? fm.removeItem(at: tempRoot)
        }

        try exportIconset(state: state, to: iconsetURL)
        try fm.createDirectory(at: icnsURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
        process.arguments = ["-c", "icns", iconsetURL.path, "-o", icnsURL.path]

        let stderrPipe = Pipe()
        process.standardError = stderrPipe

        try process.run()
        process.waitUntilExit()

        if process.terminationStatus != 0 {
            let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            let errText = String(data: errData, encoding: .utf8) ?? ""
            throw AppIconExportError.iconutilFailed(exitCode: process.terminationStatus, stderr: errText)
        }
    }
}
