import AppKit
import CoreGraphics
import XCTest
@testable import OctofariCore

final class DockIconRendererTests: XCTestCase {
    private let renderer = SafariQuadrantIconRenderer()

    private func makeProfile(
        id: String = "p1",
        name: String = "Personal",
        color: ProfileColor = .blue,
        symbolName: String? = "person.fill"
    ) -> SafariProfile {
        SafariProfile(id: id, name: name, color: color, symbolName: symbolName, isDefault: id == "p1", orderIndex: 0)
    }

    private func makeState(
        layer: DockLayer = .primary,
        topLeft: DockIconState.QuadrantRenderInfo? = nil,
        topRight: DockIconState.QuadrantRenderInfo? = nil,
        bottomLeft: DockIconState.QuadrantRenderInfo? = nil,
        bottomRight: DockIconState.QuadrantRenderInfo? = nil
    ) -> DockIconState {
        DockIconState(
            layer: layer,
            topLeft: topLeft ?? .init(profile: makeProfile(id: "tl", name: "Personal", color: .blue, symbolName: "person.fill"), activity: .open),
            topRight: topRight ?? .init(profile: makeProfile(id: "tr", name: "Work", color: .purple, symbolName: "briefcase.fill"), activity: .open),
            bottomLeft: bottomLeft ?? .init(profile: makeProfile(id: "bl", name: "Dev", color: .green, symbolName: "hammer.fill"), activity: .open),
            bottomRight: bottomRight ?? .init(profile: makeProfile(id: "br", name: "Play", color: .orange, symbolName: "sparkles"), activity: .open)
        )
    }

    // MARK: - Pixel Extraction Helpers

    private struct RGBAImage {
        let width: Int
        let height: Int
        let bytes: [UInt8] // RGBA, 4 bytes per pixel, top-left row order

        func averageLuminance(inNormalizedRect rect: CGRect) -> Double {
            let x0 = max(0, Int(floor(rect.minX * CGFloat(width))))
            let x1 = min(width, Int(ceil(rect.maxX * CGFloat(width))))
            let y0 = max(0, Int(floor(rect.minY * CGFloat(height))))
            let y1 = min(height, Int(ceil(rect.maxY * CGFloat(height))))
            var sum = 0.0
            var count = 0
            for y in y0..<y1 {
                for x in x0..<x1 {
                    let idx = (y * width + x) * 4
                    let r = Double(bytes[idx]) / 255.0
                    let g = Double(bytes[idx + 1]) / 255.0
                    let b = Double(bytes[idx + 2]) / 255.0
                    sum += 0.2126 * r + 0.7152 * g + 0.0722 * b
                    count += 1
                }
            }
            return count > 0 ? sum / Double(count) : 0
        }

        func nonTransparentPixelCount() -> Int {
            var count = 0
            for i in stride(from: 3, to: bytes.count, by: 4) {
                if bytes[i] > 0 {
                    count += 1
                }
            }
            return count
        }
    }

    private func extractRGBA(from image: NSImage, file: StaticString = #filePath, line: UInt = #line) -> RGBAImage {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            XCTFail("Failed to extract CGImage from NSImage", file: file, line: line)
            return RGBAImage(width: 0, height: 0, bytes: [])
        }
        let width = cgImage.width
        let height = cgImage.height
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(
            data: &bytes,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            XCTFail("Failed to create RGBA bitmap context", file: file, line: line)
            return RGBAImage(width: 0, height: 0, bytes: [])
        }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        return RGBAImage(width: width, height: height, bytes: bytes)
    }

    /// Mean absolute per-channel byte difference across two equal-sized images (0...255).
    private func meanAbsoluteDifference(_ a: RGBAImage, _ b: RGBAImage, inNormalizedRect rect: CGRect = CGRect(x: 0, y: 0, width: 1, height: 1)) -> Double {
        XCTAssertEqual(a.width, b.width)
        XCTAssertEqual(a.height, b.height)
        let x0 = max(0, Int(floor(rect.minX * CGFloat(a.width))))
        let x1 = min(a.width, Int(ceil(rect.maxX * CGFloat(a.width))))
        let y0 = max(0, Int(floor(rect.minY * CGFloat(a.height))))
        let y1 = min(a.height, Int(ceil(rect.maxY * CGFloat(a.height))))

        var totalDiff = 0
        var channels = 0
        for y in y0..<y1 {
            for x in x0..<x1 {
                let idx = (y * a.width + x) * 4
                for c in 0..<4 {
                    totalDiff += abs(Int(a.bytes[idx + c]) - Int(b.bytes[idx + c]))
                    channels += 1
                }
            }
        }
        return channels > 0 ? Double(totalDiff) / Double(channels) : 0
    }

    // MARK: - Dimension & Validity Tests

    func testRendersValidImagesAt128And512() {
        let state = AppIconExporter.defaultIconState

        for dimension in [128, 512] {
            let size = CGSize(width: dimension, height: dimension)
            let image = renderer.renderIcon(state: state, size: size)

            XCTAssertEqual(image.size, size)
            let bitmap = image.representations.compactMap { $0 as? NSBitmapImageRep }.first
            XCTAssertNotNil(bitmap, "Expected NSBitmapImageRep at \(dimension)x\(dimension)")
            XCTAssertEqual(bitmap?.pixelsWide, dimension)
            XCTAssertEqual(bitmap?.pixelsHigh, dimension)

            let rgba = extractRGBA(from: image)
            XCTAssertEqual(rgba.width, dimension)
            XCTAssertEqual(rgba.height, dimension)
            // Squircle covers ~64% of canvas area; verify substantial non-empty rendered content.
            XCTAssertGreaterThan(rgba.nonTransparentPixelCount(), (dimension * dimension) / 2)
        }
    }

    // MARK: - Visual Distinctness: Activity States (.closed vs .open vs .focused)

    func testActivityStatesAreVisuallyDistinctAndOrderedInLuminance() {
        let profile = makeProfile(id: "tl", name: "Personal", color: .blue, symbolName: "person.fill")
        let size = CGSize(width: 128, height: 128)

        let closedImg = extractRGBA(from: renderer.renderIcon(
            state: makeState(topLeft: .init(profile: profile, activity: .closed)),
            size: size
        ))
        let openImg = extractRGBA(from: renderer.renderIcon(
            state: makeState(topLeft: .init(profile: profile, activity: .open)),
            size: size
        ))
        let focusedImg = extractRGBA(from: renderer.renderIcon(
            state: makeState(topLeft: .init(profile: profile, activity: .focused)),
            size: size
        ))

        // Top-left quadrant region in top-left-origin pixel coordinates.
        let topLeftRect = CGRect(x: 0.10, y: 0.10, width: 0.40, height: 0.40)

        let diffClosedOpen = meanAbsoluteDifference(closedImg, openImg, inNormalizedRect: topLeftRect)
        let diffOpenFocused = meanAbsoluteDifference(openImg, focusedImg, inNormalizedRect: topLeftRect)
        let diffClosedFocused = meanAbsoluteDifference(closedImg, focusedImg, inNormalizedRect: topLeftRect)

        XCTAssertGreaterThan(diffClosedOpen, 12.0, ".closed and .open quadrants should be clearly distinct")
        XCTAssertGreaterThan(diffOpenFocused, 8.0, ".open and .focused quadrants should be clearly distinct")
        XCTAssertGreaterThan(diffClosedFocused, 20.0, ".closed and .focused quadrants should be strongly distinct")

        // Verify luminance hierarchy: closed (dimmed) < open (vibrant) < focused (luminous + highlight ring).
        let lumClosed = closedImg.averageLuminance(inNormalizedRect: topLeftRect)
        let lumOpen = openImg.averageLuminance(inNormalizedRect: topLeftRect)
        let lumFocused = focusedImg.averageLuminance(inNormalizedRect: topLeftRect)

        XCTAssertLessThan(lumClosed, lumOpen, ".closed should be dimmer than .open")
        XCTAssertLessThan(lumOpen, lumFocused, ".focused should be brighter than .open")
    }

    // MARK: - Visual Distinctness: Layers (.primary vs .option vs .optionShift)

    func testLayersAreVisuallyDistinct() {
        let size = CGSize(width: 128, height: 128)

        let primaryImg = extractRGBA(from: renderer.renderIcon(state: makeState(layer: .primary), size: size))
        let optionImg = extractRGBA(from: renderer.renderIcon(state: makeState(layer: .option), size: size))
        let optionShiftImg = extractRGBA(from: renderer.renderIcon(state: makeState(layer: .optionShift), size: size))

        // Whole-image distinctness.
        XCTAssertGreaterThan(meanAbsoluteDifference(primaryImg, optionImg), 4.0)
        XCTAssertGreaterThan(meanAbsoluteDifference(primaryImg, optionShiftImg), 4.0)
        XCTAssertGreaterThan(meanAbsoluteDifference(optionImg, optionShiftImg), 2.5)

        // Bottom pill badge region (bottom ~22% of canvas in top-left pixel coords).
        let bottomBadgeRect = CGRect(x: 0.25, y: 0.78, width: 0.50, height: 0.22)
        XCTAssertGreaterThan(meanAbsoluteDifference(primaryImg, optionImg, inNormalizedRect: bottomBadgeRect), 15.0)
        XCTAssertGreaterThan(meanAbsoluteDifference(primaryImg, optionShiftImg, inNormalizedRect: bottomBadgeRect), 15.0)
        XCTAssertGreaterThan(meanAbsoluteDifference(optionImg, optionShiftImg, inNormalizedRect: bottomBadgeRect), 8.0)
    }

    // MARK: - Visual Distinctness: Populated vs Empty Quadrants

    func testPopulatedVsEmptyQuadrantIsVisuallyDistinct() {
        let size = CGSize(width: 128, height: 128)
        let populated = extractRGBA(from: renderer.renderIcon(
            state: makeState(topRight: .init(profile: makeProfile(id: "tr", name: "Work", color: .purple, symbolName: nil), activity: .open)),
            size: size
        ))
        let empty = extractRGBA(from: renderer.renderIcon(
            state: makeState(topRight: .init(profile: nil, activity: .closed)),
            size: size
        ))

        let topRightRect = CGRect(x: 0.50, y: 0.10, width: 0.40, height: 0.40)
        let diff = meanAbsoluteDifference(populated, empty, inNormalizedRect: topRightRect)
        XCTAssertGreaterThan(diff, 20.0, "Populated quadrant and empty slate quadrant should be strongly distinct")
    }

    // MARK: - Hover Lift & Light Color Contrast

    func testHoverLiftProducesDistinctHighlight() {
        let size = CGSize(width: 128, height: 128)
        let profile = makeProfile(id: "bl", name: "Yellow Profile", color: .yellow, symbolName: nil)

        let normal = extractRGBA(from: renderer.renderIcon(
            state: makeState(bottomLeft: .init(profile: profile, activity: .open, isHovered: false)),
            size: size
        ))
        let hovered = extractRGBA(from: renderer.renderIcon(
            state: makeState(bottomLeft: .init(profile: profile, activity: .open, isHovered: true)),
            size: size
        ))

        let bottomLeftRect = CGRect(x: 0.10, y: 0.50, width: 0.40, height: 0.40)
        XCTAssertGreaterThan(meanAbsoluteDifference(normal, hovered, inNormalizedRect: bottomLeftRect), 5.0)
    }

    // MARK: - AppIconExporter Tests

    func testAppIconExporterSavesPNGAndIconsetAndICNS() throws {
        let exporter = AppIconExporter(renderer: renderer)
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("octofari-exporter-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // 1. Single PNG export.
        let pngURL = tempDir.appendingPathComponent("preview.png")
        let img = renderer.renderIcon(state: AppIconExporter.defaultIconState, size: CGSize(width: 128, height: 128))
        try AppIconExporter.savePNG(img, to: pngURL)
        let pngData = try Data(contentsOf: pngURL)
        // PNG magic bytes: 89 50 4E 47
        XCTAssertEqual(Array(pngData.prefix(4)), [0x89, 0x50, 0x4E, 0x47])

        // 2. Full .iconset export.
        let iconsetURL = tempDir.appendingPathComponent("AppIcon.iconset", isDirectory: true)
        try exporter.exportIconset(to: iconsetURL)
        for entry in AppIconExporter.standardIconsetEntries {
            let fileURL = iconsetURL.appendingPathComponent(entry.filename)
            XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path), "Missing \(entry.filename)")
        }

        // 3. Full .icns export via iconutil.
        let icnsURL = tempDir.appendingPathComponent("AppIcon.icns")
        try exporter.exportICNS(to: icnsURL)
        let icnsData = try Data(contentsOf: icnsURL)
        // ICNS magic bytes: 'i' 'c' 'n' 's'
        XCTAssertEqual(Array(icnsData.prefix(4)), [0x69, 0x63, 0x6E, 0x73])
        XCTAssertGreaterThan(icnsData.count, 10_000)
    }
}
