import CoreGraphics
import Foundation
import XCTest
@testable import OctofariCore

final class DockHitTestingTests: XCTestCase {

    // MARK: - QuadrantHitTester: All 4 Quadrants & Boundaries

    func testAllFourQuadrantsInteriorPoints() {
        // Bottom Dock icon at (500, 1000), 64x64 in Quartz coordinates (Y downward).
        let rect = CGRect(x: 500, y: 1000, width: 64, height: 64)
        let tester = QuadrantHitTester()

        XCTAssertEqual(tester.quadrant(at: CGPoint(x: 516, y: 1016), in: rect), .topLeft)
        XCTAssertEqual(tester.quadrant(at: CGPoint(x: 548, y: 1016), in: rect), .topRight)
        XCTAssertEqual(tester.quadrant(at: CGPoint(x: 516, y: 1048), in: rect), .bottomLeft)
        XCTAssertEqual(tester.quadrant(at: CGPoint(x: 548, y: 1048), in: rect), .bottomRight)
    }

    func testBoundaryPointsAndCorners() {
        let rect = CGRect(x: 100, y: 200, width: 80, height: 80)

        // Exact corners
        XCTAssertEqual(QuadrantHitTester.quadrant(at: CGPoint(x: 100, y: 200), in: rect), .topLeft)
        XCTAssertEqual(QuadrantHitTester.quadrant(at: CGPoint(x: 180, y: 200), in: rect), .topRight)
        XCTAssertEqual(QuadrantHitTester.quadrant(at: CGPoint(x: 100, y: 280), in: rect), .bottomLeft)
        XCTAssertEqual(QuadrantHitTester.quadrant(at: CGPoint(x: 180, y: 280), in: rect), .bottomRight)

        // Midpoint seams (nx >= 0.5 is right, ny >= 0.5 is bottom)
        XCTAssertEqual(QuadrantHitTester.quadrant(at: CGPoint(x: 140, y: 200), in: rect), .topRight)
        XCTAssertEqual(QuadrantHitTester.quadrant(at: CGPoint(x: 139.99, y: 200), in: rect), .topLeft)
        XCTAssertEqual(QuadrantHitTester.quadrant(at: CGPoint(x: 100, y: 240), in: rect), .bottomLeft)
        XCTAssertEqual(QuadrantHitTester.quadrant(at: CGPoint(x: 100, y: 239.99), in: rect), .topLeft)
        XCTAssertEqual(QuadrantHitTester.quadrant(at: CGPoint(x: 140, y: 240), in: rect), .bottomRight)

        // Strictly outside points return nil
        XCTAssertNil(QuadrantHitTester.quadrant(at: CGPoint(x: 99.9, y: 240), in: rect))
        XCTAssertNil(QuadrantHitTester.quadrant(at: CGPoint(x: 180.1, y: 240), in: rect))
        XCTAssertNil(QuadrantHitTester.quadrant(at: CGPoint(x: 140, y: 199.9), in: rect))
        XCTAssertNil(QuadrantHitTester.quadrant(at: CGPoint(x: 140, y: 280.1), in: rect))
    }

    func testEmptyOrInvalidRectReturnsNil() {
        XCTAssertNil(QuadrantHitTester.quadrant(at: CGPoint(x: 10, y: 10), in: .zero))
        XCTAssertNil(QuadrantHitTester.quadrant(at: CGPoint(x: 10, y: 10), in: CGRect(x: 0, y: 0, width: 0, height: 64)))
        XCTAssertNil(QuadrantHitTester.quadrant(at: CGPoint(x: 10, y: 10), in: CGRect(x: 0, y: 0, width: 64, height: -10)))
    }

    // MARK: - Bottom / Left / Right Dock Rects

    func testBottomLeftAndRightDockPositions() {
        // Bottom Dock on 1728x1117 display
        let bottomRect = CGRect(x: 832, y: 1045, width: 64, height: 64)
        XCTAssertEqual(QuadrantHitTester.quadrant(at: CGPoint(x: 840, y: 1055), in: bottomRect), .topLeft)
        XCTAssertEqual(QuadrantHitTester.quadrant(at: CGPoint(x: 890, y: 1100), in: bottomRect), .bottomRight)

        // Left Dock
        let leftRect = CGRect(x: 4, y: 520, width: 56, height: 56)
        XCTAssertEqual(QuadrantHitTester.quadrant(at: CGPoint(x: 10, y: 530), in: leftRect), .topLeft)
        XCTAssertEqual(QuadrantHitTester.quadrant(at: CGPoint(x: 50, y: 530), in: leftRect), .topRight)
        XCTAssertEqual(QuadrantHitTester.quadrant(at: CGPoint(x: 10, y: 565), in: leftRect), .bottomLeft)
        XCTAssertEqual(QuadrantHitTester.quadrant(at: CGPoint(x: 50, y: 565), in: leftRect), .bottomRight)

        // Right Dock on 2560x1440 display
        let rightRect = CGRect(x: 2492, y: 680, width: 64, height: 64)
        XCTAssertEqual(QuadrantHitTester.quadrant(at: CGPoint(x: 2500, y: 690), in: rightRect), .topLeft)
        XCTAssertEqual(QuadrantHitTester.quadrant(at: CGPoint(x: 2545, y: 690), in: rightRect), .topRight)
        XCTAssertEqual(QuadrantHitTester.quadrant(at: CGPoint(x: 2500, y: 735), in: rightRect), .bottomLeft)
        XCTAssertEqual(QuadrantHitTester.quadrant(at: CGPoint(x: 2545, y: 735), in: rightRect), .bottomRight)
    }

    // MARK: - Multi-Monitor Negative & Offset Quartz Coordinates

    func testMultiMonitorNegativeAndOffsetQuartzCoordinates() {
        // Secondary display positioned to the LEFT of primary (negative X)
        let leftMonitorDockRect = CGRect(x: -1200, y: 1010, width: 64, height: 64)
        XCTAssertEqual(QuadrantHitTester.quadrant(at: CGPoint(x: -1190, y: 1020), in: leftMonitorDockRect), .topLeft)
        XCTAssertEqual(QuadrantHitTester.quadrant(at: CGPoint(x: -1150, y: 1020), in: leftMonitorDockRect), .topRight)
        XCTAssertEqual(QuadrantHitTester.quadrant(at: CGPoint(x: -1190, y: 1060), in: leftMonitorDockRect), .bottomLeft)
        XCTAssertEqual(QuadrantHitTester.quadrant(at: CGPoint(x: -1150, y: 1060), in: leftMonitorDockRect), .bottomRight)
        XCTAssertNil(QuadrantHitTester.quadrant(at: CGPoint(x: -1201, y: 1020), in: leftMonitorDockRect))

        // Secondary display positioned ABOVE primary (negative Y)
        let upperMonitorDockRect = CGRect(x: 600, y: -120, width: 60, height: 60)
        XCTAssertEqual(QuadrantHitTester.quadrant(at: CGPoint(x: 610, y: -110), in: upperMonitorDockRect), .topLeft)
        XCTAssertEqual(QuadrantHitTester.quadrant(at: CGPoint(x: 650, y: -110), in: upperMonitorDockRect), .topRight)
        XCTAssertEqual(QuadrantHitTester.quadrant(at: CGPoint(x: 610, y: -70), in: upperMonitorDockRect), .bottomLeft)
        XCTAssertEqual(QuadrantHitTester.quadrant(at: CGPoint(x: 650, y: -70), in: upperMonitorDockRect), .bottomRight)

        // Secondary display positioned to the RIGHT of a 2560-wide primary display
        let rightMonitorDockRect = CGRect(x: 3200, y: 1360, width: 72, height: 72)
        XCTAssertEqual(QuadrantHitTester.quadrant(at: CGPoint(x: 3210, y: 1370), in: rightMonitorDockRect), .topLeft)
        XCTAssertEqual(QuadrantHitTester.quadrant(at: CGPoint(x: 3260, y: 1420), in: rightMonitorDockRect), .bottomRight)
    }

    // MARK: - Magnified Dock Rects

    func testMagnifiedDockIconRectHitTesting() {
        // Resting bottom Dock rect: 64x64 at (700, 1040)
        let restingRect = CGRect(x: 700, y: 1040, width: 64, height: 64)
        // Magnified bottom Dock rect: expands to 128x128, shifting upward and outward
        let magnifiedRect = CGRect(x: 668, y: 976, width: 128, height: 128)

        // A point in the upper-left of the magnified icon was outside the resting rect,
        // but must accurately hit .topLeft of the live magnified rect.
        let upperLeftMagnifiedPoint = CGPoint(x: 685, y: 990)
        XCTAssertNil(QuadrantHitTester.quadrant(at: upperLeftMagnifiedPoint, in: restingRect))
        XCTAssertEqual(QuadrantHitTester.quadrant(at: upperLeftMagnifiedPoint, in: magnifiedRect), .topLeft)

        // Center of resting rect (732, 1072) is now in the bottom-right half of magnifiedRect
        // since magnified midX = 732, midY = 1040 -> ny = (1072 - 976)/128 = 0.75, nx = 0.5
        XCTAssertEqual(QuadrantHitTester.quadrant(at: CGPoint(x: 732, y: 1072), in: magnifiedRect), .bottomRight)
    }

    // MARK: - Quartz to Cocoa Conversion

    func testQuartzToCocoaRectConversion() {
        let primaryHeight: CGFloat = 1117

        // Bottom Dock icon on primary display (Quartz y = 1045, height = 64 -> Cocoa y = 8)
        let quartzBottom = CGRect(x: 800, y: 1045, width: 64, height: 64)
        let cocoaBottom = QuadrantHitTester.quartzToCocoa(rect: quartzBottom, primaryDisplayHeight: primaryHeight)
        XCTAssertEqual(cocoaBottom, CGRect(x: 800, y: 8, width: 64, height: 64))

        // Top-left corner of primary display (Quartz y = 0, height = 50 -> Cocoa y = 1067)
        let quartzTopLeft = CGRect(x: 0, y: 0, width: 50, height: 50)
        let cocoaTopLeft = QuadrantHitTester.quartzToCocoa(rect: quartzTopLeft, primaryDisplayHeight: primaryHeight)
        XCTAssertEqual(cocoaTopLeft, CGRect(x: 0, y: 1067, width: 50, height: 50))

        // Negative-X left monitor preserves X and flips Y relative to primary display height
        let quartzLeftMonitor = CGRect(x: -1440, y: 900, width: 64, height: 64)
        let cocoaLeftMonitor = QuadrantHitTester.quartzToCocoa(rect: quartzLeftMonitor, primaryDisplayHeight: primaryHeight)
        XCTAssertEqual(cocoaLeftMonitor, CGRect(x: -1440, y: 153, width: 64, height: 64))

        // Monitor stacked above primary (negative Quartz Y -> Cocoa Y > primaryHeight)
        let quartzUpperMonitor = CGRect(x: 400, y: -100, width: 64, height: 64)
        let cocoaUpperMonitor = QuadrantHitTester.quartzToCocoa(rect: quartzUpperMonitor, primaryDisplayHeight: primaryHeight)
        XCTAssertEqual(cocoaUpperMonitor, CGRect(x: 400, y: 1153, width: 64, height: 64))
    }

    func testHotZoneEdgeDetection() {
        let display = CGRect(x: 0, y: 0, width: 1440, height: 900)

        XCTAssertTrue(QuadrantHitTester.isPoint(CGPoint(x: 700, y: 850), nearDockEdge: .bottom, inDisplayBounds: display, margin: 180))
        XCTAssertFalse(QuadrantHitTester.isPoint(CGPoint(x: 700, y: 400), nearDockEdge: .bottom, inDisplayBounds: display, margin: 180))

        XCTAssertTrue(QuadrantHitTester.isPoint(CGPoint(x: 50, y: 450), nearDockEdge: .left, inDisplayBounds: display, margin: 180))
        XCTAssertFalse(QuadrantHitTester.isPoint(CGPoint(x: 500, y: 450), nearDockEdge: .left, inDisplayBounds: display, margin: 180))

        XCTAssertTrue(QuadrantHitTester.isPoint(CGPoint(x: 1380, y: 450), nearDockEdge: .right, inDisplayBounds: display, margin: 180))
        XCTAssertFalse(QuadrantHitTester.isPoint(CGPoint(x: 900, y: 450), nearDockEdge: .right, inDisplayBounds: display, margin: 180))
    }

    // MARK: - DockOrientation Parsing

    func testDockOrientationFromDefaults() {
        let suiteName = "com.octofari.tests.dockOrientation.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // Default when key is absent
        XCTAssertEqual(DockOrientation.current(defaults: defaults), .bottom)

        defaults.set("left", forKey: "orientation")
        XCTAssertEqual(DockOrientation.current(defaults: defaults), .left)

        defaults.set("RIGHT", forKey: "orientation")
        XCTAssertEqual(DockOrientation.current(defaults: defaults), .right)

        defaults.set("bottom", forKey: "orientation")
        XCTAssertEqual(DockOrientation.current(defaults: defaults), .bottom)

        defaults.set("unexpected", forKey: "orientation")
        XCTAssertEqual(DockOrientation.current(defaults: defaults), .bottom)
    }

    // MARK: - DockLayer Modifier Mapping

    func testDockLayerFromModifiers() {
        XCTAssertEqual(DockLayer.from(optionPressed: false, shiftPressed: false), .primary)
        XCTAssertEqual(DockLayer.from(optionPressed: true, shiftPressed: false), .option)
        XCTAssertEqual(DockLayer.from(optionPressed: false, shiftPressed: true), .primary)
        XCTAssertEqual(DockLayer.from(optionPressed: true, shiftPressed: true), .optionShift)
    }

    // MARK: - WindowCyclePlanner

    func testWindowCyclePlannerEmptyLaunchesNewWindow() {
        let action = WindowCyclePlanner.nextAction(profileWindowsInZOrder: [String](), isProfileFocused: false)
        XCTAssertEqual(action, .launchNewWindow)

        let focusedEmpty = WindowCyclePlanner.nextAction(profileWindowsInZOrder: [String](), isProfileFocused: true)
        XCTAssertEqual(focusedEmpty, .launchNewWindow)
    }

    func testWindowCyclePlannerUnfocusedTargetsMostRecentWindow() {
        let windows = ["w0", "w1", "w2"]
        let action = WindowCyclePlanner.nextAction(profileWindowsInZOrder: windows, isProfileFocused: false)
        XCTAssertEqual(action, .focus("w0"))

        let singleAction = WindowCyclePlanner.nextAction(profileWindowsInZOrder: ["only"], isProfileFocused: false)
        XCTAssertEqual(singleAction, .focus("only"))
    }

    func testWindowCyclePlannerFocusedSingleWindowKeepsFocus() {
        let action = WindowCyclePlanner.nextAction(profileWindowsInZOrder: ["only"], isProfileFocused: true)
        XCTAssertEqual(action, .focus("only"))
    }

    func testWindowCyclePlannerFocusedMultiWindowCyclesCleanlyWithoutPingPong() {
        // Simulate 3 windows in Z-order: front-to-back [w0, w1, w2]
        var zOrder = ["w0", "w1", "w2"]
        var raisedSequence: [String] = []

        for _ in 0..<6 {
            let action = WindowCyclePlanner.nextAction(profileWindowsInZOrder: zOrder, isProfileFocused: true)
            guard case .focus(let target) = action else {
                XCTFail("Expected .focus action")
                return
            }
            raisedSequence.append(target)

            // Raising `target` moves it to the front of Z-order.
            zOrder.removeAll { $0 == target }
            zOrder.insert(target, at: 0)
        }

        // Cycles cleanly through every window: w2 -> w1 -> w0 -> w2 -> w1 -> w0
        XCTAssertEqual(raisedSequence, ["w2", "w1", "w0", "w2", "w1", "w0"])
    }

    func testWindowCyclePlannerTwoWindowsAlternates() {
        var zOrder = ["A", "B"]

        let first = WindowCyclePlanner.nextAction(profileWindowsInZOrder: zOrder, isProfileFocused: true)
        XCTAssertEqual(first, .focus("B"))
        zOrder = ["B", "A"]

        let second = WindowCyclePlanner.nextAction(profileWindowsInZOrder: zOrder, isProfileFocused: true)
        XCTAssertEqual(second, .focus("A"))
    }
}
