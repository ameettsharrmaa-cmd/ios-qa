import Foundation

/// Snapshot-based undo / redo. Each entry is the full PDF before an edit, so every kind of change
/// (annotations, pages, forms, watermark) undoes the same way. Pure, tested.
struct EditHistory {
    private(set) var undoStack: [Data] = []
    private(set) var redoStack: [Data] = []
    let limit: Int
    /// Cap on the bytes all snapshots may hold. Each snapshot is the whole PDF, so 25 copies of a 40 MB file
    /// would be 1 GB in RAM; past the cap the oldest snapshots go (the newest one is always kept).
    let byteLimit: Int

    init(limit: Int = 25, byteLimit: Int = 150 * 1_048_576) {
        self.limit = max(1, limit)
        self.byteLimit = max(1, byteLimit)
    }

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    /// Bytes held by both stacks.
    var totalBytes: Int { (undoStack + redoStack).reduce(0) { $0 + $1.count } }

    /// Call with the state *before* a change. Clears redo.
    mutating func record(_ before: Data) {
        undoStack.append(before)
        if undoStack.count > limit { undoStack.removeFirst(undoStack.count - limit) }
        redoStack.removeAll()
        var total = totalBytes
        while total > byteLimit, undoStack.count > 1 {
            total -= undoStack.removeFirst().count
        }
    }

    /// Returns the state to go back to, remembering `current` for redo.
    mutating func undo(current: Data) -> Data? {
        guard let previous = undoStack.popLast() else { return nil }
        redoStack.append(current)
        return previous
    }

    /// Returns the state to go forward to, remembering `current` for undo.
    mutating func redo(current: Data) -> Data? {
        guard let next = redoStack.popLast() else { return nil }
        undoStack.append(current)
        return next
    }

    mutating func reset() {
        undoStack.removeAll()
        redoStack.removeAll()
    }
}
