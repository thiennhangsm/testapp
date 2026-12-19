import Foundation
import SQLite3

/// In-place Accounts3 cleanup for Hide iCloud — keeps the device schema and local Store shells so a new Apple ID can sign in.
enum Accounts3HideCleaner {
    private static let sqliteTransient: sqlite3_destructor_type = unsafeBitCast(
        -1,
        to: sqlite3_destructor_type.self
    )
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

    /// `true` if any Apple ID row remains; `nil` if the DB cannot be read.
    static func hasSignedInAccountRows(at path: String) -> Bool? {
        var db: OpaquePointer?
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            if db != nil { sqlite3_close(db) }
            return nil
        }
        defer { sqlite3_close(db) }
        let remaining = countInt(db, "SELECT COUNT(*) FROM ZACCOUNT WHERE ZUSERNAME IS NOT NULL;")
        return remaining > 0
    }

    /// Bundled IPA `Accounts3.sqlite` matches this device's Accounts schema tier.
    static func bundledPayloadSafeForCurrentTier(bundledPayload: Data) -> Bool {
        let bundledModern = hasModificationIDColumn(in: bundledPayload)
        if let deviceHas = hasModificationIDColumn(at: IOSDeployPaths.accountsDatabasePath) {
            return deviceHas == bundledModern
        }
        switch IOSVersionPolicy.hideOSTier {
        case .ios15to17:
            return !bundledModern
        case .ios18to25, .ios26, .ios27Plus:
            return bundledModern
        }
    }

    static func hasModificationIDColumn(in payload: Data) -> Bool {
        let fm = FileManager.default
        let tmp = (NSTemporaryDirectory() as NSString).appendingPathComponent("acc3_schema_\(UUID().uuidString).sqlite")
        defer { try? fm.removeItem(atPath: tmp) }
        guard (try? payload.write(to: URL(fileURLWithPath: tmp), options: [])) != nil else { return false }
        return hasModificationIDColumn(at: tmp) ?? IOSVersionPolicy.accounts3ModernLoginTier
    }

    /// Bounded clean so Hide UI does not freeze on large `Accounts3.sqlite` (iOS 18–26).
    static func cleanForHideWithTimeout(at path: String, seconds: TimeInterval = 25) async -> Bool {
        await withTaskGroup(of: Bool.self) { group in
            group.addTask(priority: .userInitiated) {
                cleanForHide(at: path)
            }
            group.addTask {
                let ns = UInt64(max(1, seconds) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: ns)
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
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

        _ = seedLocalShellsIfNeeded(db: db, hasModificationID: hasModificationID, enabledCol: enabledCol)
        if hasModificationID {
            _ = reshapeModernLoginShells(db: db, enabledCol: enabledCol)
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

    private static func queryInt64(_ db: OpaquePointer, _ sql: String) -> Int64? {
        var q: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &q, nil) == SQLITE_OK, let q else { return nil }
        defer { sqlite3_finalize(q) }
        guard sqlite3_step(q) == SQLITE_ROW else { return nil }
        return sqlite3_column_int64(q, 0)
    }

    // MARK: - Local shells (appstored + dataaccessd)

    @discardableResult
    private static func seedLocalShellsIfNeeded(
        db: OpaquePointer,
        hasModificationID: Bool,
        enabledCol: String?
    ) -> Bool {
        let appstored = countInt(db, "SELECT COUNT(*) FROM ZACCOUNT WHERE ZUSERNAME IS NULL AND ZOWNINGBUNDLEID = 'appstored';")
        let dataaccessd = countInt(db, "SELECT COUNT(*) FROM ZACCOUNT WHERE ZUSERNAME IS NULL AND ZOWNINGBUNDLEID = 'dataaccessd';")
        let needStore = appstored == 0
        let needHoliday = dataaccessd == 0
        guard needStore || needHoliday else { return false }

        guard let itunesType = accountTypePK(db, identifier: "com.apple.account.iTunesStore"),
              let holidayType = accountTypePK(db, identifier: "com.apple.account.HolidayCalendar") else {
            return false
        }

        var nextPK = (queryInt64(db, "SELECT Z_MAX FROM Z_PRIMARYKEY WHERE Z_NAME='Account' LIMIT 1") ?? 0) + 1
        if nextPK < 1 { nextPK = 1 }

        if needStore {
            let storeID = hasModificationID
                ? "iTunesLocal-\(UUID().uuidString.uppercased())"
                : UUID().uuidString.uppercased()
            if !insertAccountShell(
                db: db,
                pk: nextPK,
                accountType: itunesType,
                accountDescription: hasModificationID ? "Local" : "Store",
                identifier: storeID,
                owningBundle: "appstored",
                active: 0,
                authenticated: 0,
                supportsAuth: 1,
                visible: 1,
                authType: nil,
                hasModificationID: hasModificationID
            ) {
                return false
            }
            nextPK += 1
        }

        if needHoliday {
            let holidayID = UUID().uuidString.uppercased()
            if !insertAccountShell(
                db: db,
                pk: nextPK,
                accountType: holidayType,
                accountDescription: "Holiday Calendar",
                identifier: holidayID,
                owningBundle: "dataaccessd",
                active: 1,
                authenticated: 0,
                supportsAuth: 0,
                visible: 0,
                authType: "none",
                hasModificationID: hasModificationID
            ) {
                return false
            }
            if let enabledCol,
               let dataClassCol = firstColumnMatching(db, table: "Z_2ENABLEDDATACLASSES", candidates: ["Z_7ENABLEDDATACLASSES"]),
               let calendarsPK = calendarsDataClassPK(db) {
                let linkSQL = "INSERT OR IGNORE INTO Z_2ENABLEDDATACLASSES (\(enabledCol), \(dataClassCol)) VALUES (?, ?);"
                var link: OpaquePointer?
                if sqlite3_prepare_v2(db, linkSQL, -1, &link, nil) == SQLITE_OK, let link {
                    sqlite3_bind_int64(link, 1, nextPK)
                    sqlite3_bind_int64(link, 2, calendarsPK)
                    _ = sqlite3_step(link)
                    sqlite3_finalize(link)
                }
            }
        }

        _ = sqlite3_exec(db, "UPDATE Z_PRIMARYKEY SET Z_MAX=\(nextPK) WHERE Z_NAME='Account';", nil, nil, nil)
        return true
    }

    /// iOS 26 / 27.x: Store `iTunesLocal-*` + `storefrontID` / Holiday SSL props (same shape as bundled IPA).
    @discardableResult
    private static func reshapeModernLoginShells(db: OpaquePointer, enabledCol: String?) -> Bool {
        guard let storePK = queryInt64(db, "SELECT Z_PK FROM ZACCOUNT WHERE ZOWNINGBUNDLEID='appstored' LIMIT 1"),
              let holidayPK = queryInt64(db, "SELECT Z_PK FROM ZACCOUNT WHERE ZOWNINGBUNDLEID='dataaccessd' LIMIT 1"),
              let itunesType = accountTypePK(db, identifier: "com.apple.account.iTunesStore"),
              let holidayType = accountTypePK(db, identifier: "com.apple.account.HolidayCalendar") else {
            return false
        }

        let storeID = "iTunesLocal-\(UUID().uuidString.uppercased())"
        let reshapeStore = """
        UPDATE ZACCOUNT SET ZACCOUNTTYPE=\(itunesType), ZACCOUNTDESCRIPTION='Local', ZIDENTIFIER='\(storeID)',
        ZACTIVE=0, ZAUTHENTICATED=0, ZSUPPORTSAUTHENTICATION=1, ZVISIBLE=1, ZUSERNAME=NULL
        WHERE Z_PK=\(storePK);
        """
        let reshapeHoliday = """
        UPDATE ZACCOUNT SET ZACCOUNTTYPE=\(holidayType), ZACCOUNTDESCRIPTION='Holiday Calendar', ZAUTHENTICATIONTYPE='none',
        ZACTIVE=1, ZAUTHENTICATED=0, ZSUPPORTSAUTHENTICATION=0, ZVISIBLE=0, ZUSERNAME=NULL
        WHERE Z_PK=\(holidayPK);
        """
        guard sqlite3_exec(db, reshapeStore, nil, nil, nil) == SQLITE_OK,
              sqlite3_exec(db, reshapeHoliday, nil, nil, nil) == SQLITE_OK else {
            return false
        }

        _ = sqlite3_exec(db, "DELETE FROM ZACCOUNTPROPERTY;", nil, nil, nil)
        guard insertAccountProperty(db: db, pk: 1, owner: storePK, key: "storefrontID", value: Self.archivedStorefrontIDBlob),
              insertAccountProperty(db: db, pk: 2, owner: holidayPK, key: "DAAccountUseTrustedSSLCertificate", value: Self.archivedTrustedSSLBlob) else {
            return false
        }
        _ = sqlite3_exec(db, "UPDATE Z_PRIMARYKEY SET Z_MAX=2 WHERE Z_NAME='AccountProperty';", nil, nil, nil)

        if let enabledCol,
           let dataClassCol = firstColumnMatching(db, table: "Z_2ENABLEDDATACLASSES", candidates: ["Z_7ENABLEDDATACLASSES"]),
           let calendarsPK = calendarsDataClassPK(db) {
            _ = sqlite3_exec(db, "DELETE FROM Z_2ENABLEDDATACLASSES;", nil, nil, nil)
            let linkSQL = "INSERT INTO Z_2ENABLEDDATACLASSES (\(enabledCol), \(dataClassCol)) VALUES (?, ?);"
            var link: OpaquePointer?
            if sqlite3_prepare_v2(db, linkSQL, -1, &link, nil) == SQLITE_OK, let link {
                sqlite3_bind_int64(link, 1, holidayPK)
                sqlite3_bind_int64(link, 2, calendarsPK)
                _ = sqlite3_step(link)
                sqlite3_finalize(link)
            }
        }
        return true
    }

    private static let archivedStorefrontIDBlob: Data = {
        Data(base64Encoded: "YnBsaXN0MDDUAQIDBAUGCQxZJGFyY2hpdmVyWCRvYmplY3RzVCR0b3BYJHZlcnNpb25fEA9OU0tleWVkQXJjaGl2ZXKiBwhVJG51bGxcMTQzNDcxLTQzLDI50QoLVHJvb3SAARIAAYagCBEbJCkyREdNWl1iZAAAAAAAAAEBAAAAAAAAAA0AAAAAAAAAAAAAAAAAAABp")!
    }()

    private static let archivedTrustedSSLBlob: Data = {
        Data(base64Encoded: "YnBsaXN0MDDUAQIDBAUGCQxZJGFyY2hpdmVyWCRvYmplY3RzVCR0b3BYJHZlcnNpb25fEA9OU0tleWVkQXJjaGl2ZXKiBwhVJG51bGwJ0QoLVHJvb3SAARIAAYagCBEbJCkyREdNTlFWWAAAAAAAAAEBAAAAAAAAAA0AAAAAAAAAAAAAAAAAAABd")!
    }()

    private static func insertAccountProperty(db: OpaquePointer, pk: Int64, owner: Int64, key: String, value: Data) -> Bool {
        let sql = "INSERT INTO ZACCOUNTPROPERTY (Z_PK, Z_ENT, Z_OPT, ZOWNER, ZKEY, ZVALUE) VALUES (?,?,?,?,?,?);"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return false }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int64(stmt, 1, pk)
        sqlite3_bind_int(stmt, 2, 3)
        sqlite3_bind_int(stmt, 3, 1)
        sqlite3_bind_int64(stmt, 4, owner)
        guard key.withCString({ sqlite3_bind_text(stmt, 5, $0, -1, sqliteTransient) == SQLITE_OK }) else {
            return false
        }
        let stepped: Bool = value.withUnsafeBytes { raw -> Bool in
            if raw.isEmpty {
                guard sqlite3_bind_null(stmt, 6) == SQLITE_OK else { return false }
            } else {
                guard let base = raw.baseAddress else { return false }
                guard sqlite3_bind_blob(stmt, 6, base, Int32(value.count), sqliteTransient) == SQLITE_OK else {
                    return false
                }
            }
            return sqlite3_step(stmt) == SQLITE_DONE
        }
        return stepped
    }

    private static func accountTypePK(_ db: OpaquePointer, identifier: String) -> Int64? {
        for col in ["ZIDENTIFIER", "ZACCOUNTTYPEIDENTIFIER"] {
            if tableHasColumn(db, table: "ZACCOUNTTYPE", column: col) == true,
               let pk = queryInt64(db, "SELECT Z_PK FROM ZACCOUNTTYPE WHERE \(col)='\(identifier)' LIMIT 1") {
                return pk
            }
        }
        return nil
    }

    private static func calendarsDataClassPK(_ db: OpaquePointer) -> Int64? {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT Z_PK, ZNAME FROM ZDATACLASS;", -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return nil
        }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            if sqlite3_column_type(stmt, 1) == SQLITE_BLOB {
                let len = sqlite3_column_bytes(stmt, 1)
                if let ptr = sqlite3_column_blob(stmt, 1), len > 0 {
                    let blob = Data(bytes: ptr, count: Int(len))
                    if blob.range(of: Data("com.apple.Dataclass.Calendars".utf8)) != nil {
                        return sqlite3_column_int64(stmt, 0)
                    }
                }
            }
        }
        return nil
    }

    private static func insertAccountShell(
        db: OpaquePointer,
        pk: Int64,
        accountType: Int64,
        accountDescription: String,
        identifier: String,
        owningBundle: String,
        active: Int,
        authenticated: Int,
        supportsAuth: Int,
        visible: Int,
        authType: String?,
        hasModificationID: Bool
    ) -> Bool {
        let modID = UUID().uuidString.uppercased()
        let dateVal = 765_900_293.0
        let sql: String
        if hasModificationID {
            sql = """
            INSERT INTO ZACCOUNT (
                Z_PK, Z_ENT, Z_OPT, ZACTIVE, ZAUTHENTICATED, ZSUPPORTSAUTHENTICATION,
                ZVISIBLE, ZWARMINGUP, ZACCOUNTTYPE, ZPARENTACCOUNT, ZDATE,
                ZLASTCREDENTIALRENEWALREJECTIONDATE, ZACCOUNTDESCRIPTION, ZAUTHENTICATIONTYPE,
                ZCREDENTIALTYPE, ZIDENTIFIER, ZMODIFICATIONID, ZOWNINGBUNDLEID, ZUSERNAME,
                ZDATACLASSPROPERTIES
            ) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?);
            """
        } else {
            sql = """
            INSERT INTO ZACCOUNT (
                Z_PK, Z_ENT, Z_OPT, ZACTIVE, ZAUTHENTICATED, ZSUPPORTSAUTHENTICATION,
                ZVISIBLE, ZWARMINGUP, ZACCOUNTTYPE, ZPARENTACCOUNT, ZDATE,
                ZLASTCREDENTIALRENEWALREJECTIONDATE, ZACCOUNTDESCRIPTION, ZAUTHENTICATIONTYPE,
                ZCREDENTIALTYPE, ZIDENTIFIER, ZOWNINGBUNDLEID, ZUSERNAME,
                ZDATACLASSPROPERTIES
            ) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?);
            """
        }

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return false }
        defer { sqlite3_finalize(stmt) }

        var idx: Int32 = 1
        sqlite3_bind_int64(stmt, idx, pk); idx += 1
        sqlite3_bind_int(stmt, idx, 2); idx += 1
        sqlite3_bind_int(stmt, idx, 1); idx += 1
        sqlite3_bind_int(stmt, idx, Int32(active)); idx += 1
        sqlite3_bind_int(stmt, idx, Int32(authenticated)); idx += 1
        sqlite3_bind_int(stmt, idx, Int32(supportsAuth)); idx += 1
        sqlite3_bind_int(stmt, idx, Int32(visible)); idx += 1
        sqlite3_bind_int(stmt, idx, 0); idx += 1
        sqlite3_bind_int64(stmt, idx, accountType); idx += 1
        sqlite3_bind_null(stmt, idx); idx += 1
        sqlite3_bind_double(stmt, idx, dateVal); idx += 1
        sqlite3_bind_null(stmt, idx); idx += 1
        guard bindText(stmt, index: &idx, accountDescription) else { return false }
        if let authType {
            guard bindText(stmt, index: &idx, authType) else { return false }
        } else {
            sqlite3_bind_null(stmt, idx); idx += 1
        }
        sqlite3_bind_null(stmt, idx); idx += 1
        guard bindText(stmt, index: &idx, identifier) else { return false }
        if hasModificationID {
            guard bindText(stmt, index: &idx, modID) else { return false }
        }
        guard bindText(stmt, index: &idx, owningBundle) else { return false }
        sqlite3_bind_null(stmt, idx); idx += 1
        sqlite3_bind_null(stmt, idx)

        return sqlite3_step(stmt) == SQLITE_DONE
    }

    private static func bindText(_ stmt: OpaquePointer, index: inout Int32, _ text: String) -> Bool {
        let ok = text.withCString { cString in
            sqlite3_bind_text(stmt, index, cString, -1, sqliteTransient) == SQLITE_OK
        }
        if ok { index += 1 }
        return ok
    }
}