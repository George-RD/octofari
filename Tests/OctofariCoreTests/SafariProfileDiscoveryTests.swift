import Foundation
import SQLite3
import XCTest
@testable import OctofariCore

final class SafariProfileDiscoveryTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("OctofariProfileTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempDir {
            try? FileManager.default.removeItem(at: tempDir)
        }
        try super.tearDownWithError()
    }

    // MARK: - SQLite Test Helpers

    private func makeTempDBURL(name: String = "SafariTabs.db") -> URL {
        tempDir.appendingPathComponent(name)
    }

    private func withWritableDB(at url: URL, _ block: (OpaquePointer) throws -> Void) throws {
        var db: OpaquePointer?
        let rc = sqlite3_open_v2(
            url.path,
            &db,
            SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE,
            nil
        )
        defer {
            if let db { sqlite3_close(db) }
        }
        XCTAssertEqual(rc, SQLITE_OK)
        guard let database = db else {
            XCTFail("Failed to open temp SQLite database")
            return
        }
        try block(database)
    }

    private func exec(_ db: OpaquePointer, _ sql: String) throws {
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if rc != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? "SQLite error \(rc)"
            sqlite3_free(errMsg)
            XCTFail("SQLite exec failed: \(msg)\nSQL: \(sql)")
        }
    }

    private func makeBinaryPlist(_ dict: [String: Any], prefixBytes: [UInt8] = []) throws -> Data {
        let bplist = try PropertyListSerialization.data(
            fromPropertyList: dict,
            format: .binary,
            options: 0
        )
        return Data(prefixBytes) + bplist
    }

    private func insertBookmark(
        in db: OpaquePointer,
        id: Int64,
        parent: Int64? = nil,
        type: Int32,
        subtype: Int32,
        title: String,
        externalUUID: String,
        orderIndex: Int32 = 0,
        extraAttributes: Data? = nil,
        localAttributes: Data? = nil,
        deleted: Int32? = nil,
        includeDeletedColumn: Bool = true
    ) throws {
        let sql: String
        if includeDeletedColumn {
            sql = """
            INSERT INTO bookmarks (id, parent, type, subtype, title, external_uuid, order_index, extra_attributes, local_attributes, deleted)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
            """
        } else {
            sql = """
            INSERT INTO bookmarks (id, parent, type, subtype, title, external_uuid, order_index, extra_attributes, local_attributes)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
            """
        }

        var stmt: OpaquePointer?
        XCTAssertEqual(sqlite3_prepare_v2(db, sql, -1, &stmt, nil), SQLITE_OK)
        defer { sqlite3_finalize(stmt) }
        guard let statement = stmt else { return }

        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

        sqlite3_bind_int64(statement, 1, id)
        if let parent {
            sqlite3_bind_int64(statement, 2, parent)
        } else {
            sqlite3_bind_null(statement, 2)
        }
        sqlite3_bind_int(statement, 3, type)
        sqlite3_bind_int(statement, 4, subtype)
        sqlite3_bind_text(statement, 5, title, -1, transient)
        sqlite3_bind_text(statement, 6, externalUUID, -1, transient)
        sqlite3_bind_int(statement, 7, orderIndex)

        if let extraAttributes {
            extraAttributes.withUnsafeBytes { buf in
                _ = sqlite3_bind_blob(statement, 8, buf.baseAddress, Int32(buf.count), transient)
            }
        } else {
            sqlite3_bind_null(statement, 8)
        }

        if let localAttributes {
            localAttributes.withUnsafeBytes { buf in
                _ = sqlite3_bind_blob(statement, 9, buf.baseAddress, Int32(buf.count), transient)
            }
        } else {
            sqlite3_bind_null(statement, 9)
        }

        if includeDeletedColumn {
            if let deleted {
                sqlite3_bind_int(statement, 10, deleted)
            } else {
                sqlite3_bind_null(statement, 10)
            }
        }

        XCTAssertEqual(sqlite3_step(statement), SQLITE_DONE)
    }

    private func createBookmarksTable(in db: OpaquePointer, includeDeleted: Bool = true) throws {
        let deletedCol = includeDeleted ? ", deleted INTEGER" : ""
        try exec(db, """
        CREATE TABLE bookmarks (
            id INTEGER PRIMARY KEY,
            parent INTEGER,
            type INTEGER,
            subtype INTEGER,
            title TEXT,
            external_uuid TEXT,
            order_index INTEGER,
            extra_attributes BLOB,
            local_attributes BLOB\(deletedCol)
        );
        """)
    }

    // MARK: - Tests

    func testDefaultProfileEmptyTitleAndBplistWithAndWithoutPrefixHeaders() throws {
        let dbURL = makeTempDBURL()
        let personalBlob = try makeBinaryPlist([
            "symbolImageName": "person.fill",
            "colorTag": "blue"
        ])
        let workBlobWithHeader = try makeBinaryPlist([
            "SymbolImageName": "briefcase.fill",
            "WBSNamedColorOption": [
                "colorName": "purple"
            ]
        ], prefixBytes: [0x00, 0x00, 0x00, 0x01])
        let studyLocalBlob = try makeBinaryPlist([
            "symbolImageName": "graduationcap",
            "ColorTag": "green"
        ], prefixBytes: [0xDE, 0xAD, 0xBE, 0xEF, 0x01, 0x02])

        try withWritableDB(at: dbURL) { db in
            try createBookmarksTable(in: db)
            try insertBookmark(
                in: db,
                id: 1,
                type: 1,
                subtype: 2,
                title: "",
                externalUUID: "DefaultProfile",
                orderIndex: 0,
                extraAttributes: personalBlob
            )
            try insertBookmark(
                in: db,
                id: 2,
                type: 1,
                subtype: 2,
                title: "Work",
                externalUUID: "UUID-WORK",
                orderIndex: 1,
                extraAttributes: workBlobWithHeader
            )
            try insertBookmark(
                in: db,
                id: 3,
                type: 1,
                subtype: 2,
                title: "Study",
                externalUUID: "UUID-STUDY",
                orderIndex: 2,
                extraAttributes: nil,
                localAttributes: studyLocalBlob
            )
            // Non-profile bookmark row should be ignored.
            try insertBookmark(
                in: db,
                id: 99,
                parent: 1,
                type: 1,
                subtype: 0,
                title: "Tab Group",
                externalUUID: "UUID-TABGROUP",
                orderIndex: 0
            )
        }

        let reader = SafariProfileDatabaseReader(databaseURLs: [dbURL])
        let profiles = try reader.readProfiles()

        XCTAssertEqual(profiles.count, 3)

        XCTAssertEqual(profiles[0].id, "DefaultProfile")
        XCTAssertEqual(profiles[0].name, "Personal")
        XCTAssertTrue(profiles[0].isDefault)
        XCTAssertEqual(profiles[0].symbolName, "person.fill")
        XCTAssertEqual(profiles[0].color, .blue)

        XCTAssertEqual(profiles[1].id, "UUID-WORK")
        XCTAssertEqual(profiles[1].name, "Work")
        XCTAssertFalse(profiles[1].isDefault)
        XCTAssertEqual(profiles[1].symbolName, "briefcase.fill")
        XCTAssertEqual(profiles[1].color, .purple)

        XCTAssertEqual(profiles[2].id, "UUID-STUDY")
        XCTAssertEqual(profiles[2].name, "Study")
        XCTAssertEqual(profiles[2].symbolName, "graduationcap")
        XCTAssertEqual(profiles[2].color, .green)
    }

    func testCustomRGBFloatColorsAndFallbackColors() throws {
        let dbURL = makeTempDBURL()
        let rgbBlob = try makeBinaryPlist([
            "symbolImageName": "star",
            "color": [
                "redComponent": 0.25,
                "greenComponent": 0.5,
                "blueComponent": 0.75
            ]
        ])
        let invalidBlob = Data([0x01, 0x02, 0x03, 0x04])

        try withWritableDB(at: dbURL) { db in
            try createBookmarksTable(in: db, includeDeleted: false)
            try insertBookmark(
                in: db,
                id: 10,
                type: 1,
                subtype: 2,
                title: "Home",
                externalUUID: "DefaultProfile",
                orderIndex: 0,
                extraAttributes: rgbBlob,
                includeDeletedColumn: false
            )
            try insertBookmark(
                in: db,
                id: 11,
                type: 1,
                subtype: 2,
                title: "Fallback",
                externalUUID: "UUID-FALLBACK",
                orderIndex: 1,
                extraAttributes: invalidBlob,
                includeDeletedColumn: false
            )
        }

        let reader = SafariProfileDatabaseReader(databaseURLs: [dbURL])
        let profiles = try reader.readProfiles()

        XCTAssertEqual(profiles.count, 2)
        // Renamed DefaultProfile keeps its custom title.
        XCTAssertEqual(profiles[0].name, "Home")
        XCTAssertTrue(profiles[0].isDefault)
        XCTAssertEqual(profiles[0].color.red, 0.25, accuracy: 0.0001)
        XCTAssertEqual(profiles[0].color.green, 0.5, accuracy: 0.0001)
        XCTAssertEqual(profiles[0].color.blue, 0.75, accuracy: 0.0001)

        XCTAssertEqual(profiles[1].name, "Fallback")
        XCTAssertEqual(profiles[1].color, ProfileColor.fallback(forIndex: 1))
    }

    func testDeletedRowsExcludedAndOrderIndexRespected() throws {
        let dbURL = makeTempDBURL()
        try withWritableDB(at: dbURL) { db in
            try createBookmarksTable(in: db, includeDeleted: true)
            try insertBookmark(
                in: db,
                id: 5,
                type: 1,
                subtype: 2,
                title: "Second",
                externalUUID: "UUID-2",
                orderIndex: 20,
                deleted: 0
            )
            try insertBookmark(
                in: db,
                id: 6,
                type: 1,
                subtype: 2,
                title: "Deleted",
                externalUUID: "UUID-DEL",
                orderIndex: 5,
                deleted: 1
            )
            try insertBookmark(
                in: db,
                id: 4,
                type: 1,
                subtype: 2,
                title: "",
                externalUUID: "DefaultProfile",
                orderIndex: 10,
                deleted: nil
            )
        }

        let reader = SafariProfileDatabaseReader(databaseURLs: [dbURL])
        let profiles = try reader.readProfiles()

        XCTAssertEqual(profiles.map(\.id), ["DefaultProfile", "UUID-2"])
    }

    func testPrefersNewerDatabasePathWhenMultipleReadable() throws {
        let olderURL = makeTempDBURL(name: "older.db")
        let newerURL = makeTempDBURL(name: "newer.db")

        try withWritableDB(at: olderURL) { db in
            try createBookmarksTable(in: db)
            try insertBookmark(in: db, id: 1, type: 1, subtype: 2, title: "Older", externalUUID: "UUID-OLD")
        }
        try withWritableDB(at: newerURL) { db in
            try createBookmarksTable(in: db)
            try insertBookmark(in: db, id: 1, type: 1, subtype: 2, title: "Newer", externalUUID: "UUID-NEW")
        }

        let past = Date(timeIntervalSinceNow: -3600)
        let now = Date()
        try FileManager.default.setAttributes([.modificationDate: past], ofItemAtPath: olderURL.path)
        try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: newerURL.path)

        let reader = SafariProfileDatabaseReader(databaseURLs: [olderURL, newerURL])
        XCTAssertEqual(reader.resolvedDatabasePath(), newerURL.path)
        let profiles = try reader.readProfiles()
        XCTAssertEqual(profiles.map(\.name), ["Newer"])
    }

    func testReadOpenWindowProfileIDsWalksParentChainAndIgnoresClosedWindows() throws {
        let dbURL = makeTempDBURL()
        try withWritableDB(at: dbURL) { db in
            try createBookmarksTable(in: db)
            try exec(db, """
            CREATE TABLE windows (
                id INTEGER PRIMARY KEY,
                active_tab_group_id INTEGER,
                local_tab_group_id INTEGER,
                date_closed REAL
            );
            """)

            // Profiles
            try insertBookmark(in: db, id: 1, parent: nil, type: 1, subtype: 2, title: "", externalUUID: "DefaultProfile", orderIndex: 0)
            try insertBookmark(in: db, id: 2, parent: nil, type: 1, subtype: 2, title: "Work", externalUUID: "UUID-WORK", orderIndex: 1)
            try insertBookmark(in: db, id: 3, parent: nil, type: 1, subtype: 2, title: "Closed", externalUUID: "UUID-CLOSED", orderIndex: 2)

            // Tab groups nested under profiles (including multi-level nesting)
            try insertBookmark(in: db, id: 10, parent: 1, type: 1, subtype: 0, title: "Default Local Group", externalUUID: "TG-1")
            try insertBookmark(in: db, id: 20, parent: 2, type: 1, subtype: 0, title: "Work Folder", externalUUID: "TG-2-PARENT")
            try insertBookmark(in: db, id: 21, parent: 20, type: 1, subtype: 0, title: "Work Active Group", externalUUID: "TG-2-CHILD")
            try insertBookmark(in: db, id: 30, parent: 3, type: 1, subtype: 0, title: "Closed Group", externalUUID: "TG-3")

            // Open window via local_tab_group_id (DefaultProfile)
            try exec(db, "INSERT INTO windows (id, active_tab_group_id, local_tab_group_id, date_closed) VALUES (100, NULL, 10, NULL);")
            // Open window via active_tab_group_id with 2-hop parent chain (UUID-WORK)
            try exec(db, "INSERT INTO windows (id, active_tab_group_id, local_tab_group_id, date_closed) VALUES (101, 21, NULL, NULL);")
            // Closed window should be ignored (UUID-CLOSED)
            try exec(db, "INSERT INTO windows (id, active_tab_group_id, local_tab_group_id, date_closed) VALUES (102, 30, 30, 1700000000.0);")
        }

        let reader = SafariProfileDatabaseReader(databaseURLs: [dbURL])
        let openIDs = reader.readOpenWindowProfileIDs()
        XCTAssertEqual(openIDs, Set(["DefaultProfile", "UUID-WORK"]))
    }

    func testReadOpenWindowProfileIDsFailsGracefullyWithoutWindowsTable() throws {
        let dbURL = makeTempDBURL()
        try withWritableDB(at: dbURL) { db in
            try createBookmarksTable(in: db)
        }
        let reader = SafariProfileDatabaseReader(databaseURLs: [dbURL])
        XCTAssertEqual(reader.readOpenWindowProfileIDs(), [])
    }

    func testAXFallbackMenuTitleParsing() {
        XCTAssertEqual(SafariAXProfileFallback.parseProfileName(fromMenuItemTitle: "New Personal Window"), "Personal")
        XCTAssertEqual(SafariAXProfileFallback.parseProfileName(fromMenuItemTitle: "New Work & Play Window"), "Work & Play")
        XCTAssertNil(SafariAXProfileFallback.parseProfileName(fromMenuItemTitle: "New Private Window"))
        XCTAssertNil(SafariAXProfileFallback.parseProfileName(fromMenuItemTitle: "New Window"))
        XCTAssertNil(SafariAXProfileFallback.parseProfileName(fromMenuItemTitle: "Manage Profiles…"))
        XCTAssertNil(SafariAXProfileFallback.parseProfileName(fromMenuItemTitle: ""))
    }

    func testLiveWatcherDetectsDatabaseChangesAndDeduplicatesUnchangedEvents() throws {
        let dbURL = makeTempDBURL()
        try withWritableDB(at: dbURL) { db in
            try createBookmarksTable(in: db)
            try insertBookmark(in: db, id: 1, type: 1, subtype: 2, title: "", externalUUID: "DefaultProfile", orderIndex: 0)
        }

        let reader = SafariProfileDatabaseReader(databaseURLs: [dbURL])
        let watcher = SafariProfileWatcher(
            reader: reader,
            debounceInterval: 0.08,
            fallbackPollInterval: 0.2
        )
        defer { watcher.stopWatching() }

        let initial = watcher.loadProfiles()
        XCTAssertEqual(initial.map(\.id), ["DefaultProfile"])

        let changeExpectation = expectation(description: "Watcher notifies on new profile")
        final class UpdateCollector: @unchecked Sendable {
            private let lock = NSLock()
            private var updates: [[SafariProfile]] = []

            func append(_ profiles: [SafariProfile]) -> Int {
                lock.lock()
                defer { lock.unlock() }
                updates.append(profiles)
                return updates.count
            }

            func snapshot() -> [[SafariProfile]] {
                lock.lock()
                defer { lock.unlock() }
                return updates
            }
        }

        let collector = UpdateCollector()

        watcher.startWatching { updated in
            if collector.append(updated) == 1 {
                changeExpectation.fulfill()
            }
        }

        // Write a new profile to the SQLite database inside the watched directory.
        try withWritableDB(at: dbURL) { db in
            try insertBookmark(in: db, id: 2, type: 1, subtype: 2, title: "Work", externalUUID: "UUID-WORK", orderIndex: 1)
        }

        wait(for: [changeExpectation], timeout: 2.5)

        // Touch an unrelated file in the watched directory — should NOT trigger duplicate onChange.
        let sibling = tempDir.appendingPathComponent("unrelated.tmp")
        try Data("noop".utf8).write(to: sibling)
        Thread.sleep(forTimeInterval: 0.25)

        let updatesSnapshot = collector.snapshot()

        XCTAssertEqual(updatesSnapshot.count, 1)
        XCTAssertEqual(updatesSnapshot.first?.map(\.id), ["DefaultProfile", "UUID-WORK"])
    }

    func testPermissionsManagerProbesDatabasePaths() throws {
        let missingURL = makeTempDBURL(name: "does-not-exist.db")
        let missingManager = PermissionsManager(databasePaths: [missingURL.path])
        XCTAssertEqual(missingManager.checkFullDiskAccess(), .unknown)

        let readableURL = makeTempDBURL(name: "readable.db")
        try Data("ok".utf8).write(to: readableURL)
        let readableManager = PermissionsManager(databasePaths: [missingURL.path, readableURL.path])
        XCTAssertEqual(readableManager.checkFullDiskAccess(), .granted)
    }
}
