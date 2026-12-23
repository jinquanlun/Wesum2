import Foundation
import SQLite3

public enum AppError: LocalizedError {
    case db(String)
    case noSnapshot
    case noKey
    case http(Int, String)
    case api(String)

    public var errorDescription: String? {
        switch self {
        case .db(let s): return "数据库：\(s)"
        case .noSnapshot: return "还没有导入聊天数据，请到「设置」导入"
        case .noKey: return "还没有 API Key，请到「设置」填写"
        case .http(let code, let body):
            switch code {
            case 401: return "API Key 无效（401）"
            case 402: return "余额不足（402），请充值后再试"
            case 429: return "被限流（429），稍后再试"
            default: return "请求失败 \(code)：\(body.prefix(200))"
            }
        case .api(let s): return "接口返回异常：\(s)"
        }
    }
}

private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Lightweight SQLite3 wrapper supporting read-only WeChat snapshots and read-write local storage.
public final class SQLDB {
    private var db: OpaquePointer?

    public init(path: String, readWrite: Bool = false, create: Bool = false) throws {
        var flags = readWrite ? SQLITE_OPEN_READWRITE : SQLITE_OPEN_READONLY
        if readWrite && create {
            flags |= SQLITE_OPEN_CREATE
        }
        guard sqlite3_open_v2(path, &db, flags, nil) == SQLITE_OK else {
            let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "unknown"
            if db != nil { sqlite3_close(db); db = nil }
            throw AppError.db("打不开 \((path as NSString).lastPathComponent)：\(msg)")
        }
        sqlite3_busy_timeout(db, 5000)
    }

    deinit {
        if db != nil { sqlite3_close(db) }
    }

    public func execute(_ sql: String) throws {
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if rc != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? String(cString: sqlite3_errmsg(db))
            if errMsg != nil { sqlite3_free(errMsg) }
            throw AppError.db(msg)
        }
    }

    public func query(_ sql: String, bind: [Any?] = [], row: (OpaquePointer) -> Void) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw AppError.db(String(cString: sqlite3_errmsg(db)))
        }
        defer { sqlite3_finalize(stmt) }
        for (i, v) in bind.enumerated() {
            let idx = Int32(i + 1)
            switch v {
            case let n as Int64:
                sqlite3_bind_int64(stmt, idx, n)
            case let n as Int:
                sqlite3_bind_int64(stmt, idx, Int64(n))
            case let d as Double:
                sqlite3_bind_double(stmt, idx, d)
            case let b as Bool:
                sqlite3_bind_int64(stmt, idx, b ? 1 : 0)
            case let s as String:
                sqlite3_bind_text(stmt, idx, s, -1, SQLITE_TRANSIENT)
            case let data as Data:
                _ = data.withUnsafeBytes { buf in
                    if let base = buf.baseAddress {
                        sqlite3_bind_blob(stmt, idx, base, Int32(data.count), SQLITE_TRANSIENT)
                    } else {
                        sqlite3_bind_blob(stmt, idx, "", 0, SQLITE_TRANSIENT)
                    }
                }
            default:
                sqlite3_bind_null(stmt, idx)
            }
        }
        while true {
            let rc = sqlite3_step(stmt)
            if rc == SQLITE_ROW {
                row(stmt!)
            } else if rc == SQLITE_DONE {
                break
            } else {
                throw AppError.db(String(cString: sqlite3_errmsg(db)))
            }
        }
    }

    public func tableExists(_ name: String) throws -> Bool {
        var found = false
        try query("SELECT 1 FROM sqlite_master WHERE type='table' AND name=? LIMIT 1", bind: [name]) { _ in
            found = true
        }
        return found
    }

    public func tableNames(like pattern: String? = nil) throws -> [String] {
        var names: [String] = []
        let sql = pattern == nil
            ? "SELECT name FROM sqlite_master WHERE type='table'"
            : "SELECT name FROM sqlite_master WHERE type='table' AND name LIKE ?"
        try query(sql, bind: pattern.map { [$0] } ?? []) { s in
            if let n = SQLDB.text(s, 0) { names.append(n) }
        }
        return names
    }

    public func columnNames(table: String) throws -> [String] {
        var cols: [String] = []
        try query("PRAGMA table_info(\"\(table.replacingOccurrences(of: "\"", with: "\"\""))\")") { s in
            if let n = SQLDB.text(s, 1) { cols.append(n) }
        }
        return cols
    }

    public static func columnType(_ s: OpaquePointer, _ i: Int32) -> Int32 {
        sqlite3_column_type(s, i)
    }

    public static func text(_ s: OpaquePointer, _ i: Int32) -> String? {
        guard sqlite3_column_type(s, i) != SQLITE_NULL,
              let p = sqlite3_column_text(s, i) else { return nil }
        let n = Int(sqlite3_column_bytes(s, i))
        return String(decoding: UnsafeBufferPointer(start: p, count: n), as: UTF8.self)
    }

    public static func data(_ s: OpaquePointer, _ i: Int32) -> Data? {
        guard sqlite3_column_type(s, i) != SQLITE_NULL else { return nil }
        let n = Int(sqlite3_column_bytes(s, i))
        guard n > 0, let p = sqlite3_column_blob(s, i) else { return Data() }
        return Data(bytes: p, count: n)
    }

    public static func int(_ s: OpaquePointer, _ i: Int32) -> Int? {
        guard sqlite3_column_type(s, i) != SQLITE_NULL else { return nil }
        return Int(sqlite3_column_int64(s, i))
    }

    public static func int64(_ s: OpaquePointer, _ i: Int32) -> Int64? {
        guard sqlite3_column_type(s, i) != SQLITE_NULL else { return nil }
        return sqlite3_column_int64(s, i)
    }

    public static func double(_ s: OpaquePointer, _ i: Int32) -> Double? {
        guard sqlite3_column_type(s, i) != SQLITE_NULL else { return nil }
        return sqlite3_column_double(s, i)
    }
}
