import Darwin
import Foundation
import SQLite3

public enum SafariProfileDatabaseError: Error, Sendable {
    case databaseUnavailable
    case sqliteError(code: Int32, message: String)
}

/// Read-only SQLite3 reader for Safari's `SafariTabs.db`.
///
/// Always opens the database with `SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX`
/// and a 250 ms busy timeout so Safari's active WAL writes are never blocked.
public final class SafariProfileDatabaseReader: Sendable {
    public static let bplistMagic = Data([0x62, 0x70, 0x6C, 0x69, 0x73, 0x74, 0x30, 0x30])

    public static var defaultDatabasePaths: [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [
            "\(home)/Library/Containers/com.apple.Safari/Data/Library/Safari/SafariTabs.db",
            "\(home)/Library/Safari/SafariTabs.db"
        ]
    }

    public let databasePaths: [String]

    public init(databasePaths: [String] = SafariProfileDatabaseReader.defaultDatabasePaths) {
        self.databasePaths = databasePaths
    }

    public convenience init(databaseURLs: [URL]) {
        self.init(databasePaths: databaseURLs.map(\.path))
    }

    /// Returns the best readable `SafariTabs.db` path, preferring the one with
    /// the newest modification timestamp (including its `-wal` sibling) when
    /// multiple candidate paths are readable.
    public func resolvedDatabasePath() -> String? {
        var bestPath: String?
        var bestDate: Date = .distantPast

        for path in databasePaths {
            guard Self.isFileReadable(atPath: path) else { continue }
            let mtime = Self.effectiveModificationDate(forDatabasePath: path) ?? .distantPast
            if bestPath == nil || mtime > bestDate {
                bestPath = path
                bestDate = mtime
            }
        }

        return bestPath
    }

    public func hasReadableDatabase() -> Bool {
        resolvedDatabasePath() != nil
    }

    /// Unique parent directories for the configured database paths.
    public func parentDirectoryPaths() -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for path in databasePaths {
            let parent = URL(fileURLWithPath: path).deletingLastPathComponent().path
            if seen.insert(parent).inserted {
                result.append(parent)
            }
        }
        return result
    }

    /// Reads all Safari profiles from `bookmarks WHERE type = 1 AND subtype = 2`.
    public func readProfiles() throws -> [SafariProfile] {
        guard let dbPath = resolvedDatabasePath() else {
            throw SafariProfileDatabaseError.databaseUnavailable
        }

        return try withReadOnlyDatabase(atPath: dbPath) { db in
            let columns = tableColumns(in: db, table: "bookmarks")
            let hasDeleted = columns.contains("deleted")
            let hasExtra = columns.contains("extra_attributes")
            let hasLocal = columns.contains("local_attributes")
            let hasOrderIndex = columns.contains("order_index")

            let orderExpr = hasOrderIndex ? "order_index" : "0"
            let extraExpr = hasExtra ? "extra_attributes" : "NULL"
            let localExpr = hasLocal ? "local_attributes" : "NULL"
            let deletedFilter = hasDeleted ? "AND (deleted = 0 OR deleted IS NULL)" : ""
            let orderClause = hasOrderIndex ? "ORDER BY order_index ASC, id ASC" : "ORDER BY id ASC"

            let sql = """
            SELECT id, title, external_uuid, \(orderExpr), \(extraExpr), \(localExpr)
            FROM bookmarks
            WHERE type = 1 AND subtype = 2 \(deletedFilter)
            \(orderClause);
            """

            var stmt: OpaquePointer?
            let prepareRC = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
            guard prepareRC == SQLITE_OK, let statement = stmt else {
                let message = String(cString: sqlite3_errmsg(db))
                throw SafariProfileDatabaseError.sqliteError(code: prepareRC, message: message)
            }
            defer { sqlite3_finalize(statement) }

            var profiles: [SafariProfile] = []
            var rowIndex = 0

            while true {
                let stepRC = sqlite3_step(statement)
                if stepRC == SQLITE_DONE {
                    break
                }
                guard stepRC == SQLITE_ROW else {
                    let message = String(cString: sqlite3_errmsg(db))
                    throw SafariProfileDatabaseError.sqliteError(code: stepRC, message: message)
                }

                let rowID = sqlite3_column_int64(statement, 0)
                let rawTitle = Self.columnText(statement, index: 1) ?? ""
                let rawUUID = Self.columnText(statement, index: 2) ?? ""
                let orderIndex = sqlite3_column_type(statement, 3) == SQLITE_NULL
                    ? rowIndex
                    : Int(sqlite3_column_int(statement, 3))
                let extraData = Self.columnBlob(statement, index: 4)
                let localData = Self.columnBlob(statement, index: 5)

                let externalUUID = rawUUID.isEmpty ? "profile-\(rowID)" : rawUUID
                let isDefault = (externalUUID == "DefaultProfile")

                let trimmedTitle = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                let displayName: String
                if !trimmedTitle.isEmpty {
                    displayName = trimmedTitle
                } else if isDefault {
                    displayName = "Personal"
                } else {
                    displayName = "Profile \(rowIndex + 1)"
                }

                let extraMetadata = Self.decodeAttributeBlob(extraData)
                let localMetadata = Self.decodeAttributeBlob(localData)

                let symbolName = extraMetadata.symbolName ?? localMetadata.symbolName
                let color = extraMetadata.color
                    ?? localMetadata.color
                    ?? ProfileColor.fallback(forIndex: rowIndex)

                profiles.append(
                    SafariProfile(
                        id: externalUUID,
                        name: displayName,
                        color: color,
                        symbolName: symbolName,
                        isDefault: isDefault,
                        orderIndex: orderIndex
                    )
                )
                rowIndex += 1
            }

            return profiles
        }
    }

    /// Reads the set of profile `external_uuid`s that currently have at least one
    /// open Safari window (`windows WHERE date_closed IS NULL`), walking
    /// `active_tab_group_id` / `local_tab_group_id` up the `bookmarks` parent chain
    /// to the root profile row (`type = 1 AND subtype = 2`).
    ///
    /// Fails gracefully to an empty set if the database is unreadable or the schema differs.
    public func readOpenWindowProfileIDs() -> Set<String> {
        guard let dbPath = resolvedDatabasePath() else {
            return []
        }

        do {
            return try withReadOnlyDatabase(atPath: dbPath) { db in
                let windowCols = tableColumns(in: db, table: "windows")
                let bookmarkCols = tableColumns(in: db, table: "bookmarks")

                guard windowCols.contains("date_closed"),
                      bookmarkCols.contains("id"),
                      bookmarkCols.contains("parent"),
                      bookmarkCols.contains("type"),
                      bookmarkCols.contains("subtype"),
                      bookmarkCols.contains("external_uuid") else {
                    return []
                }

                var seedSelects: [String] = []
                if windowCols.contains("active_tab_group_id") {
                    seedSelects.append("SELECT active_tab_group_id AS tab_group_ref FROM windows WHERE date_closed IS NULL AND active_tab_group_id IS NOT NULL")
                }
                if windowCols.contains("local_tab_group_id") {
                    seedSelects.append("SELECT local_tab_group_id AS tab_group_ref FROM windows WHERE date_closed IS NULL AND local_tab_group_id IS NOT NULL")
                }

                guard !seedSelects.isEmpty else {
                    return []
                }

                let hasDeleted = bookmarkCols.contains("deleted")
                let baseDeletedClause = hasDeleted ? "WHERE (b.deleted = 0 OR b.deleted IS NULL)" : ""
                let parentDeletedClause = hasDeleted ? "AND (p.deleted = 0 OR p.deleted IS NULL)" : ""

                let seedUnion = seedSelects.joined(separator: " UNION ")
                let sql = """
                WITH RECURSIVE
                seeds(tab_group_ref) AS (
                    \(seedUnion)
                ),
                chain(id, parent, type, subtype, external_uuid, depth) AS (
                    SELECT b.id, b.parent, b.type, b.subtype, b.external_uuid, 0
                    FROM bookmarks b
                    JOIN seeds s ON (b.id = s.tab_group_ref OR b.external_uuid = s.tab_group_ref)
                    \(baseDeletedClause)
                    UNION ALL
                    SELECT p.id, p.parent, p.type, p.subtype, p.external_uuid, c.depth + 1
                    FROM bookmarks p
                    JOIN chain c ON p.id = c.parent
                    WHERE c.depth < 16 AND NOT (c.type = 1 AND c.subtype = 2)
                      \(parentDeletedClause)
                )
                SELECT DISTINCT external_uuid
                FROM chain
                WHERE type = 1 AND subtype = 2
                  AND external_uuid IS NOT NULL
                  AND external_uuid != '';
                """

                var stmt: OpaquePointer?
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK,
                      let statement = stmt else {
                    return []
                }
                defer { sqlite3_finalize(statement) }

                var result = Set<String>()
                while sqlite3_step(statement) == SQLITE_ROW {
                    if let uuid = Self.columnText(statement, index: 0), !uuid.isEmpty {
                        result.insert(uuid)
                    }
                }
                return result
            }
        } catch {
            return []
        }
    }

    // MARK: - SQLite Helpers

    private func withReadOnlyDatabase<T>(
        atPath path: String,
        _ body: (OpaquePointer) throws -> T
    ) throws -> T {
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        let openRC = sqlite3_open_v2(path, &db, flags, nil)
        defer {
            if let db {
                sqlite3_close(db)
            }
        }
        guard openRC == SQLITE_OK, let database = db else {
            let message = db.map { String(cString: sqlite3_errmsg($0)) } ?? "Unable to open database"
            throw SafariProfileDatabaseError.sqliteError(code: openRC, message: message)
        }

        sqlite3_busy_timeout(database, 250)
        return try body(database)
    }

    private func tableColumns(in db: OpaquePointer, table: String) -> Set<String> {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA table_info(\(table));", -1, &stmt, nil) == SQLITE_OK,
              let statement = stmt else {
            return []
        }
        defer { sqlite3_finalize(statement) }

        var columns = Set<String>()
        while sqlite3_step(statement) == SQLITE_ROW {
            if let name = Self.columnText(statement, index: 1) {
                columns.insert(name.lowercased())
            }
        }
        return columns
    }

    private static func columnText(_ stmt: OpaquePointer, index: Int32) -> String? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL,
              let cString = sqlite3_column_text(stmt, index) else {
            return nil
        }
        return String(cString: cString)
    }

    private static func columnBlob(_ stmt: OpaquePointer, index: Int32) -> Data? {
        guard sqlite3_column_type(stmt, index) != SQLITE_NULL,
              let bytes = sqlite3_column_blob(stmt, index) else {
            return nil
        }
        let count = Int(sqlite3_column_bytes(stmt, index))
        guard count > 0 else { return nil }
        return Data(bytes: bytes, count: count)
    }

    // MARK: - File Probe Helpers

    private static func isFileReadable(atPath path: String) -> Bool {
        let fd = open(path, O_RDONLY)
        if fd >= 0 {
            close(fd)
            return true
        }
        return false
    }

    private static func effectiveModificationDate(forDatabasePath path: String) -> Date? {
        let fm = FileManager.default
        let dbDate = (try? fm.attributesOfItem(atPath: path)[.modificationDate]) as? Date
        let walDate = (try? fm.attributesOfItem(atPath: path + "-wal")[.modificationDate]) as? Date
        switch (dbDate, walDate) {
        case let (a?, b?): return max(a, b)
        case let (a?, nil): return a
        case let (nil, b?): return b
        case (nil, nil): return nil
        }
    }

    // MARK: - Defensive Binary Plist Decoding

    struct DecodedAttributes {
        var symbolName: String?
        var color: ProfileColor?
    }

    static func decodeAttributeBlob(_ data: Data?) -> DecodedAttributes {
        guard let data, let plistObject = parseBinaryPlist(from: data) else {
            return DecodedAttributes()
        }
        return extractAttributes(from: plistObject)
    }

    static func parseBinaryPlist(from data: Data) -> Any? {
        guard let magicRange = data.range(of: bplistMagic) else {
            return nil
        }
        let slice = data[magicRange.lowerBound...]
        return try? PropertyListSerialization.propertyList(
            from: Data(slice),
            options: [],
            format: nil
        )
    }

    private static func extractAttributes(from plist: Any) -> DecodedAttributes {
        guard let dict = plist as? [String: Any] else {
            return DecodedAttributes()
        }

        let symbol = extractSymbol(from: dict)
        let color = extractColor(from: dict)
        return DecodedAttributes(symbolName: symbol, color: color)
    }

    private static func extractSymbol(from dict: [String: Any]) -> String? {
        for key in ["symbolImageName", "SymbolImageName", "symbolName", "SymbolName"] {
            if let value = dict[key] as? String {
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    return trimmed
                }
            }
        }
        return nil
    }

    private static func extractColor(from dict: [String: Any]) -> ProfileColor? {
        // 1. Direct explicit RGB floats on the dictionary.
        if let rgbColor = extractRGBColor(from: dict) {
            return rgbColor
        }

        // 2. Known color keys (string, integer tag, nested dictionary, or nested bplist Data).
        let colorKeys = [
            "colorTag", "ColorTag",
            "color", "Color",
            "colorName", "ColorName",
            "WBSNamedColorOption", "colorOption", "ColorOption"
        ]

        for key in colorKeys {
            guard let rawValue = dict[key] else { continue }
            if let resolved = resolveColorValue(rawValue) {
                return resolved
            }
        }

        return nil
    }

    private static func resolveColorValue(_ value: Any) -> ProfileColor? {
        if let str = value as? String {
            return ProfileColor.fromSafariKey(str)
        }

        if let num = value as? NSNumber, CFGetTypeID(num) != CFBooleanGetTypeID() {
            return ProfileColor.fromSafariTag(num.intValue)
        }

        if let nestedDict = value as? [String: Any] {
            if let rgb = extractRGBColor(from: nestedDict) {
                return rgb
            }
            for key in ["colorName", "ColorName", "name", "Name", "colorTag", "ColorTag", "color", "Color", "WBSNamedColorOption"] {
                if let nestedVal = nestedDict[key], let resolved = resolveColorValue(nestedVal) {
                    return resolved
                }
            }
            return nil
        }

        if let nestedData = value as? Data, let nestedPlist = parseBinaryPlist(from: nestedData) {
            return resolveColorValue(nestedPlist)
        }

        return nil
    }

    private static func extractRGBColor(from dict: [String: Any]) -> ProfileColor? {
        let r = floatComponent(in: dict, keys: ["redComponent", "RedComponent", "red", "r"])
        let g = floatComponent(in: dict, keys: ["greenComponent", "GreenComponent", "green", "g"])
        let b = floatComponent(in: dict, keys: ["blueComponent", "BlueComponent", "blue", "b"])

        guard let red = r, let green = g, let blue = b else {
            return nil
        }

        let name = (dict["colorName"] as? String)
            ?? (dict["ColorName"] as? String)
            ?? (dict["name"] as? String)
            ?? "custom"

        return ProfileColor(name: name, red: red, green: green, blue: blue)
    }

    private static func floatComponent(in dict: [String: Any], keys: [String]) -> Double? {
        for key in keys {
            guard let raw = dict[key] else { continue }
            if let num = raw as? NSNumber, CFGetTypeID(num) != CFBooleanGetTypeID() {
                return num.doubleValue
            }
        }
        return nil
    }
}
