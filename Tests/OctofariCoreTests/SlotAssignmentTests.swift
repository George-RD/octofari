import XCTest
@testable import OctofariCore

final class SlotAssignmentTests: XCTestCase {
    func testZeroConfigReconcilePopulatesAllThreeLayers() {
        let profiles = (0..<12).map { i in
            SafariProfile(
                id: "p-\(i)",
                name: "Profile \(i + 1)",
                color: ProfileColor.fallback(forIndex: i),
                isDefault: i == 0,
                orderIndex: i
            )
        }
        var assignment = SlotAssignment()
        assignment.reconcile(with: profiles)

        XCTAssertEqual(assignment[SlotCoordinate(layer: .primary, quadrant: .topLeft)], "p-0")
        XCTAssertEqual(assignment[SlotCoordinate(layer: .primary, quadrant: .bottomRight)], "p-3")
        XCTAssertEqual(assignment[SlotCoordinate(layer: .option, quadrant: .topLeft)], "p-4")
        XCTAssertEqual(assignment[SlotCoordinate(layer: .optionShift, quadrant: .bottomRight)], "p-11")
        XCTAssertTrue(assignment.shouldShowOverflowLayers(for: profiles))
    }

    func testSwapAndAssignPreserveProfiles() {
        var assignment = SlotAssignment(slotProfileIDs: ["a", "b", "c", "d", "e", nil, nil, nil, nil, nil, nil, nil])
        let tl = SlotCoordinate(layer: .primary, quadrant: .topLeft)
        let br = SlotCoordinate(layer: .primary, quadrant: .bottomRight)
        assignment.swap(tl, br)
        XCTAssertEqual(assignment[tl], "d")
        XCTAssertEqual(assignment[br], "a")

        // Assigning existing profile "e" onto topLeft swaps "e" and "d".
        assignment.assign(profileID: "e", to: tl)
        XCTAssertEqual(assignment[tl], "e")
        XCTAssertEqual(assignment[SlotCoordinate(layer: .option, quadrant: .topLeft)], "d")
    }
}
