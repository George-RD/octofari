import Foundation

/// Manages the 12-slot mapping (3 layers × 4 quadrants) with zero-config auto-population
/// and UserDefaults persistence.
public struct SlotAssignment: Codable, Equatable, Sendable {
    public static let totalSlots = 12

    /// Fixed-length array of 12 optional profile IDs.
    public private(set) var slotProfileIDs: [String?]

    public init(slotProfileIDs: [String?] = Array(repeating: nil, count: SlotAssignment.totalSlots)) {
        if slotProfileIDs.count == Self.totalSlots {
            self.slotProfileIDs = slotProfileIDs
        } else {
            var normalized = Array(slotProfileIDs.prefix(Self.totalSlots))
            while normalized.count < Self.totalSlots {
                normalized.append(nil)
            }
            self.slotProfileIDs = normalized
        }
    }

    public subscript(_ coordinate: SlotCoordinate) -> String? {
        get { slotProfileIDs[coordinate.linearIndex] }
        set { slotProfileIDs[coordinate.linearIndex] = newValue }
    }

    public func profile(at coordinate: SlotCoordinate, in profiles: [SafariProfile]) -> SafariProfile? {
        guard let id = self[coordinate] else { return nil }
        return profiles.first(where: { $0.id == id })
    }

    /// Reconciles stored slot assignments with the latest live list of Safari profiles:
    /// - Removes IDs that no longer exist in Safari.
    /// - Deduplicates any accidentally duplicated IDs.
    /// - Auto-assigns newly detected profiles into the first available slots (1–4, 5–8, 9–12).
    public mutating func reconcile(with profiles: [SafariProfile]) {
        let validIDs = Set(profiles.map(\.id))
        var seen = Set<String>()

        for index in 0..<Self.totalSlots {
            if let id = slotProfileIDs[index], validIDs.contains(id), !seen.contains(id) {
                seen.insert(id)
            } else {
                slotProfileIDs[index] = nil
            }
        }

        // Fill empty slots in order with newly discovered profiles.
        for profile in profiles where !seen.contains(profile.id) {
            if let emptyIndex = slotProfileIDs.firstIndex(where: { $0 == nil }) {
                slotProfileIDs[emptyIndex] = profile.id
                seen.insert(profile.id)
            } else {
                break
            }
        }
    }

    /// Swaps the profiles in two slots (supports swapping an occupied slot with an empty one).
    public mutating func swap(_ a: SlotCoordinate, _ b: SlotCoordinate) {
        guard a != b else { return }
        slotProfileIDs.swapAt(a.linearIndex, b.linearIndex)
    }

    /// Assigns a profile ID to a target slot. If that profile was already in another slot,
    /// swaps it with whatever was previously in the target slot so no profile is accidentally lost.
    public mutating func assign(profileID: String, to target: SlotCoordinate) {
        if let existingIndex = slotProfileIDs.firstIndex(of: profileID),
           let existingCoord = SlotCoordinate(linearIndex: existingIndex) {
            swap(existingCoord, target)
        } else {
            slotProfileIDs[target.linearIndex] = profileID
        }
    }

    /// Clears a slot.
    public mutating func clear(_ coordinate: SlotCoordinate) {
        slotProfileIDs[coordinate.linearIndex] = nil
    }

    /// Profiles that are not currently assigned to the primary layer (or not assigned to any slot).
    public func unassignedProfiles(from profiles: [SafariProfile]) -> [SafariProfile] {
        let assigned = Set(slotProfileIDs.compactMap { $0 })
        return profiles.filter { !assigned.contains($0.id) }
    }

    /// Profiles not currently placed in the given layer (useful for the configuration tray).
    public func profilesOutside(layer: DockLayer, from profiles: [SafariProfile]) -> [SafariProfile] {
        let layerIDs = Set((0..<4).compactMap { slotProfileIDs[layer.slotOffset + $0] })
        return profiles.filter { !layerIDs.contains($0.id) }
    }

    /// True if overflow layers (Layer 2 / Layer 3) should be surfaced in configuration.
    public func shouldShowOverflowLayers(for profiles: [SafariProfile]) -> Bool {
        if profiles.count > 4 { return true }
        return slotProfileIDs[4..<Self.totalSlots].contains(where: { $0 != nil })
    }
}

/// Persists `SlotAssignment` to UserDefaults.
public final class SlotAssignmentStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let key: String

    public init(defaults: UserDefaults = .standard, key: String = "com.octofari.slotAssignment.v1") {
        self.defaults = defaults
        self.key = key
    }

    public func load() -> SlotAssignment {
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode(SlotAssignment.self, from: data) else {
            return SlotAssignment()
        }
        return decoded
    }

    public func save(_ assignment: SlotAssignment) {
        if let data = try? JSONEncoder().encode(assignment) {
            defaults.set(data, forKey: key)
        }
    }
}
