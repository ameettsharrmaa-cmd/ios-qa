import Foundation
import SQLite3

struct DatabaseError: Error {
    let message: String
}

/// Thin SQLite wrapper for the `entries` table. Same schema as the original app.
final class EntryDatabase {
    enum Value {
        case text(String?)
        case integer(Int)
    }

    static let createTableSQL = """
        CREATE TABLE IF NOT EXISTS entries (
          id TEXT PRIMARY KEY,
          name TEXT NOT NULL,
          type TEXT NOT NULL,
          text TEXT,
          audio_file TEXT,
          transcript TEXT,
          duration_ms INTEGER NOT NULL,
          created_at INTEGER NOT NULL,
          loop_enabled INTEGER NOT NULL
        )
        """

    private var handle: OpaquePointer?
    /// Tells SQLite to copy bound strings.
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    /// `path` is a file path, or `:memory:` for tests.
    init(path: String) throws {
        var opened: OpaquePointer?
        let code: Int32 = sqlite3_open(path, &opened)
        guard code == SQLITE_OK, let opened else {
            let message: String = opened.map { String(cString: sqlite3_errmsg($0)) } ?? "could not open the database"
            sqlite3_close(opened)
            throw DatabaseError(message: message)
        }
        handle = opened
        try run("PRAGMA foreign_keys = ON")
        try run(EntryDatabase.createTableSQL)
        try run("PRAGMA user_version = 1")
    }

    deinit {
        sqlite3_close(handle)
    }

    private var lastMessage: String {
        guard let handle else { return "database is closed" }
        return String(cString: sqlite3_errmsg(handle))
    }

    private func prepare(_ sql: String, _ values: [Value]) throws -> OpaquePointer {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw DatabaseError(message: lastMessage)
        }
        var index: Int32 = 1
        for value in values {
            switch value {
            case .text(let string):
                if let string {
                    sqlite3_bind_text(statement, index, string, -1, EntryDatabase.transient)
                } else {
                    sqlite3_bind_null(statement, index)
                }
            case .integer(let number):
                sqlite3_bind_int64(statement, index, Int64(number))
            }
            index += 1
        }
        return statement
    }

    /// Runs a statement that returns no rows.
    func run(_ sql: String, _ values: [Value] = []) throws {
        let statement = try prepare(sql, values)
        defer { sqlite3_finalize(statement) }
        let code: Int32 = sqlite3_step(statement)
        guard code == SQLITE_DONE || code == SQLITE_ROW else {
            throw DatabaseError(message: lastMessage)
        }
    }

    /// Runs a query and maps every row.
    func query<T>(_ sql: String, _ values: [Value] = [], map: (Row) -> T) throws -> [T] {
        let statement = try prepare(sql, values)
        defer { sqlite3_finalize(statement) }
        var result: [T] = []
        while true {
            let code: Int32 = sqlite3_step(statement)
            if code == SQLITE_ROW {
                result.append(map(Row(statement: statement)))
            } else if code == SQLITE_DONE {
                break
            } else {
                throw DatabaseError(message: lastMessage)
            }
        }
        return result
    }

    struct Row {
        let statement: OpaquePointer

        func text(_ column: Int32) -> String? {
            guard sqlite3_column_type(statement, column) != SQLITE_NULL,
                  let pointer = sqlite3_column_text(statement, column) else { return nil }
            return String(cString: pointer)
        }

        func integer(_ column: Int32) -> Int {
            Int(sqlite3_column_int64(statement, column))
        }
    }
}
