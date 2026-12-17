import Foundation
import SQLite3

/// In-place Accounts3 cleanup for Hide iCloud — keeps the device schema and local Store shells so a new Apple ID can sign in.
enum Accounts3HideCleaner {
    /// Bundled IPA DB targets iOS 26 / 27.x (`ZMODIFICATIONID`). iOS 15–25 accountsd must keep native DB shape.
    static func bundledMatchesOnDeviceSchema(devicePath: String, bundledPayload: Data) -> Bool {
        let deviceHas = hasModificationIDColumn(at: devicePath)
        let bundledHas = hasModificationIDColumn(in: bundledPayload)
        if let deviceHas {
            return deviceHas == bundledHas
        }
        return bundledHas == IOSVersionPolicy.accounts3ModernLoginTier
    }

    static func hasModificationIDColumn(at path: String) -> Bool? {
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            if db != nil { sqlite3_close(db) }
            return nil
        }
        defer { sqlite3_close(db) }
        return tableHasColumn(db, table: "ZACCOUNT", column: "ZMODIFICATIONID")
    }

    static func hasModificationIDColumn(in payload: Data) -> Bool {
        let fm = FileManager.default
        let tmp = (NSTemporaryDirectory() as NSString).appendingPathComponent("acc3_schema_\(UUID().uuidString).sqlite")
        defer { try? fm.removeItem(atPath: tmp) }
        guard (try? payload.write(to: URL(fileURLWithPath: tmp), options: [])) != nil else { return false }
        return hasModificationIDColumn(at: tmp) ?? IOSVersionPolicy.accounts3ModernLoginTier
    }

    /// Same contract as `PayloadMenuDeployer.cleanAccounts3DatabaseInPlace` (call sites unchanged).
    static func cleanForHide(at path: String) -> Bool {
        let fm = FileManager.default
        let tmpPath = (NSTemporaryDirectory() as NSString).appendingPathComponent("acc3_clean_\(UUID().uuidString).sqlite")
        defer {
            for suffix in ["", "-wal", "-shm", "-journal"] {
                try? fm.removeItem(atPath: tmpPath + suffix)
            }
        }

        do {
            try fm.copyItem(atPath: path, toPath: tmpPath)
            for suffix in ["-wal", "-shm", "-journal"] {
                let sidecar = path + suffix
                if fm.fileExists(atPath: sidecar) {
                    try? fm.copyItem(atPath: sidecar, toPath: tmpPath + suffix)
                }
            }
        } catch {
            return false
        }

        var db: OpaquePointer?
        guard sqlite3_open_v2(tmpPath, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK, let db else {
            if db != nil { sqlite3_close(db) }
            return false
        }

        let hasModificationID = tableHasColumn(db, table: "ZACCOUNT", column: "ZMODIFICATIONID") ?? false
        let enabledCol = firstColumnMatching(db, table: "Z_2ENABLEDDATACLASSES", candidates: ["Z_2ENABLEDACCOUNTS", "Z_2ACCOUNTS"])
        let provisionedCol = firstColumnMatching(db, table: "Z_2PROVISIONEDDATACLASSES", candidates: ["Z_2PROVISIONEDACCOUNTS", "Z_2ACCOUNTS"])

        var statements = [
            "BEGIN IMMEDIATE;",
            "DELETE FROM ZACCOUNT WHERE ZUSERNAME IS NOT NULL OR ZOWNINGBUNDLEID IS NULL OR ZOWNINGBUNDLEID NOT IN ('appstored', 'dataaccessd');",
            "DELETE FROM ZACCOUNTPROPERTY WHERE ZOWNER NOT IN (SELECT Z_PK FROM ZACCOUNT);",
            "DELETE FROM ZAUTHORIZATION;",
            "DELETE FROM ZCREDENTIALITEM;"
        ]
        if let enabledCol {
            statements.append("DELETE FROM Z_2ENABLEDDATACLASSES WHERE \(enabledCol) NOT IN (SELECT Z_PK FROM ZACCOUNT);")
        }
        if let provisionedCol {
            statements.append("DELETE FROM Z_2PROVISIONEDDATACLASSES WHERE \(provisionedCol) NOT IN (SELECT Z_PK FROM ZACCOUNT);")
        }
        statements.append("COMMIT;")

        for sql in statements {
            if sqlite3_exec(db, sql, nil, nil, nil) != SQLITE_OK {
                _ = sqlite3_exec(db, "ROLLBACK;", nil, nil, nil)
                sqlite3_close(db)
                return false
            }
        }

        _ = sqlite3_exec(db, "PRAGMA wal_checkpoint(TRUNCATE);", nil, nil, nil)
        _ = sqlite3_exec(db, "PRAGMA journal_mode = DELETE;", nil, nil, nil)

        let remaining = countInt(db, "SELECT COUNT(*) FROM ZACCOUNT WHERE ZUSERNAME IS NOT NULL;")
        let appstoredShells = countInt(db, "SELECT COUNT(*) FROM ZACCOUNT WHERE ZUSERNAME IS NULL AND ZOWNINGBUNDLEID = 'appstored';")
        let dataaccessdShells = countInt(db, "SELECT COUNT(*) FROM ZACCOUNT WHERE ZUSERNAME IS NULL AND ZOWNINGBUNDLEID = 'dataaccessd';")
        sqlite3_close(db)

        let hasRequiredShells = hasModificationID
            ? (appstoredShells > 0 && dataaccessdShells > 0)
            : (appstoredShells > 0 || dataaccessdShells > 0)
        guard remaining == 0, hasRequiredShells,
              let cleanedData = try? Data(contentsOf: URL(fileURLWithPath: tmpPath)),
              !cleanedData.isEmpty else {
            return false
        }

        do {
            try cleanedData.write(to: URL(fileURLWithPath: path), options: [])
            if let readBack = try? Data(contentsOf: URL(fileURLWithPath: path)),
               readBack.count == cleanedData.count {
                return true
            }
        } catch {
            return false
        }
        return false
    }

    // MARK: - Schema probes

    private static func tableHasColumn(_ db: OpaquePointer, table: String, column: String) -> Bool? {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA table_info(\(table));", -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return nil
        }
        defer { sqlite3_finalize(stmt) }
        let want = column.uppercased()
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let cStr = sqlite3_column_text(stmt, 1),
               String(cString: cStr).uppercased() == want {
                return true
            }
        }
        return false
    }

    private static func firstColumnMatching(_ db: OpaquePointer, table: String, candidates: [String]) -> String? {
        var colStmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA table_info(\(table));", -1, &colStmt, nil) == SQLITE_OK, let colStmt else {
            return nil
        }
        defer { sqlite3_finalize(colStmt) }
        var found: [String] = []
        while sqlite3_step(colStmt) == SQLITE_ROW {
            if let cStr = sqlite3_column_text(colStmt, 1) {
                found.append(String(cString: cStr).uppercased())
            }
        }
        return candidates.first { found.contains($0.uppercased()) }
    }

    private static func countInt(_ db: OpaquePointer, _ sql: String) -> Int {
        var q: OpaquePointer?
        var result = 0
        if sqlite3_prepare_v2(db, sql, -1, &q, nil) == SQLITE_OK, let q {
            if sqlite3_step(q) == SQLITE_ROW {
                result = Int(sqlite3_column_int(q, 0))
            }
            sqlite3_finalize(q)
        }
        return result
    }
}