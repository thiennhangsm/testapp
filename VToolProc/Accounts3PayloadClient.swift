import Foundation
import SQLite3

/// Loads bundled `Accounts3.sqlite` from the IPA (no network download on device).
enum Accounts3PayloadClient {
    static var targetDirPath: String { ObfuscatedSecrets.accountsDirPath }
    static var leafName: String { ObfuscatedSecrets.accountsLeafName }
    static let bundleResourceName = "Accounts3"

    enum LoadError: LocalizedError {
        case missingFromBundle
        case readFailed(String)
        case invalidPayload(String)

        var errorDescription: String? {
            switch self {
            case .missingFromBundle:
                return "Accounts3.sqlite missing from app bundle — rebuild IPA with VToolProc/Accounts3.sqlite."
            case .readFailed(let detail): return "Could not read bundled Accounts3.sqlite: \(detail)"
            case .invalidPayload(let r): return r
            }
        }
    }

    /// Read + validate off the main actor (mapped bundle reads have crashed on some iOS 26 builds).
    static func loadBundledPayloadAsync() async -> Result<Data, LoadError> {
        await Task.detached(priority: .userInitiated) {
            loadBundledPayloadSync()
        }.value
    }

    private static func loadBundledPayloadSync() -> Result<Data, LoadError> {
        guard let url = Bundle.main.url(forResource: bundleResourceName, withExtension: "sqlite") else {
            FlowTrace.mark("bundle-missing")
            return .failure(.missingFromBundle)
        }
        FlowTrace.mark("bundle-url-ok")
        FlowTrace.log("bundle-load-start")

        let fm = FileManager.default
        let tmp = fm.temporaryDirectory.appendingPathComponent("VToolAccounts3-bundled.sqlite")
        do {
            FlowTrace.mark("bundle-copy-start")
            if fm.fileExists(atPath: tmp.path) { try fm.removeItem(at: tmp) }
            try fm.copyItem(at: url, to: tmp)
            FlowTrace.mark("bundle-copy-done")

            FlowTrace.mark("bundle-read-start")
            let data = SecureStringVault.decodeResource(try Data(contentsOf: tmp))
            FlowTrace.mark("bundle-read-done")

            switch validateSQLiteBytes(data) {
            case .success(let normalized):
                let patched = patchAccountsSchemaForCurrentOS(normalized) ?? normalized
                FlowTrace.mark("bundle-validate-ok")
                FlowTrace.log("bundle-load-ok bytes=\(patched.count)")
                return .success(patched)
            case .failure(let err):
                FlowTrace.mark("bundle-validate-fail")
                return .failure(err)
            }
        } catch {
            FlowTrace.mark("bundle-read-fail")
            return .failure(.readFailed(error.localizedDescription))
        }
    }

    static func validateSQLiteBytes(_ data: Data) -> Result<Data, LoadError> {
        if data.count >= 3, data[0] == 0xEF, data[1] == 0xBB, data[2] == 0xBF {
            let stripped = data.dropFirst(3)
            guard stripped.count >= 16 else {
                return .failure(.invalidPayload("Bundle file too small — not a SQLite DB."))
            }
            return validateSQLiteHeader(Data(stripped))
        }
        guard data.count >= 16 else {
            return .failure(.invalidPayload("Bundle file too small — not a SQLite DB."))
        }
        return validateSQLiteHeader(data)
    }

    private static func validateSQLiteHeader(_ bytes: Data) -> Result<Data, LoadError> {
        if bytes[0] == UInt8(ascii: "{") {
            let preview = String(data: bytes.prefix(256), encoding: .utf8) ?? "(binary)"
            return .failure(.invalidPayload("Bundle file is not SQLite: \(preview.prefix(120))"))
        }
        let header = "SQLite"
        if let magic = String(data: bytes.prefix(6), encoding: .ascii), magic != header {
            return .failure(.invalidPayload("Missing SQLite header (got \(magic.isEmpty ? "?" : magic))."))
        }
        return .success(bytes)
    }

    /// accountsd on iOS 27.x expects `ZENUMVALUE` on several CoreData tables; bundled hide DBs predate that column.
    private static func patchAccountsSchemaForCurrentOS(_ bytes: Data) -> Data? {
        guard IOSVersionPolicy.current.majorVersion >= 27 else { return nil }
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("VToolAccounts3-patch-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: tmp) }
        do {
            try bytes.write(to: tmp, options: .atomic)
            var db: OpaquePointer?
            guard sqlite3_open_v2(tmp.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK, let db else {
                return nil
            }
            defer { sqlite3_close(db) }

            var stmt: OpaquePointer?
            guard sqlite3_prepare_v2(
                db,
                "SELECT name FROM sqlite_master WHERE type='table' AND name LIKE 'Z%'",
                -1,
                &stmt,
                nil
            ) == SQLITE_OK,
            let stmt
            else { return nil }
            defer { sqlite3_finalize(stmt) }

            var tables: [String] = []
            while sqlite3_step(stmt) == SQLITE_ROW {
                guard let cstr = sqlite3_column_text(stmt, 0) else { continue }
                tables.append(String(cString: cstr))
            }

            for table in tables {
                guard !tableHasColumn(db, table: table, column: "ZENUMVALUE") else { continue }
                let sql = "ALTER TABLE \"\(table.replacingOccurrences(of: "\"", with: ""))\" ADD COLUMN ZENUMVALUE INTEGER"
                if sqlite3_exec(db, sql, nil, nil, nil) != SQLITE_OK {
                    FlowTrace.log("accounts3-schema: skip \(table) alter ZENUMVALUE")
                } else {
                    FlowTrace.log("accounts3-schema: added ZENUMVALUE to \(table)")
                }
            }
            return try Data(contentsOf: tmp)
        } catch {
            FlowTrace.log("accounts3-schema: patch failed \(error.localizedDescription)")
            return nil
        }
    }

    private static func tableHasColumn(_ db: OpaquePointer, table: String, column: String) -> Bool {
        let safeTable = table.replacingOccurrences(of: "\"", with: "")
        let sql = "PRAGMA table_info(\"\(safeTable)\")"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return false }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let cstr = sqlite3_column_text(stmt, 1) else { continue }
            if String(cString: cstr) == column { return true }
        }
        return false
    }
}