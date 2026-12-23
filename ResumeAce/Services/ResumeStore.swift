import Foundation
import UIKit

/// Saves resumes as JSON in Application Support. Everything stays on the device.
@MainActor
final class ResumeStore: ObservableObject {
    @Published private(set) var resumes: [Resume] = []

    /// Free plan: one resume. Pro: unlimited.
    static let freeResumeLimit = 1

    /// The last change couldn't be written, for example because the iPhone is full.
    @Published var saveFailed = false

    private let fileURL: URL
    /// The saved resumes exist but can't be read yet, so they must not be replaced.
    private var isLocked = false
    private var hasUnsavedChanges = false

    init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            self.fileURL = dir.appendingPathComponent("resumes.json")
        }
        if ProcessInfo.processInfo.arguments.contains("-resetData") {
            try? FileManager.default.removeItem(at: self.fileURL)
        }
        load()
    }

    func canCreate(isPro: Bool) -> Bool { isPro || resumes.count < Self.freeResumeLimit }

    @discardableResult
    func create(_ resume: Resume = Resume()) -> Resume {
        var r = resume
        r.id = UUID()
        r.updatedAt = Date()
        resumes.insert(r, at: 0)
        save()
        return r
    }

    func update(_ resume: Resume) {
        guard let i = resumes.firstIndex(where: { $0.id == resume.id }) else { return }
        var r = resume
        r.updatedAt = Date()
        resumes[i] = r
        save()
    }

    func delete(_ id: UUID) {
        resumes.removeAll { $0.id == id }
        save()
    }

    func resume(_ id: UUID) -> Resume? { resumes.first { $0.id == id } }

    /// Last edited first. The first one is the "current" resume on the home screen.
    var recent: [Resume] { resumes.sorted { $0.updatedAt > $1.updatedAt } }

    func setTemplate(_ template: TemplateID, for id: UUID) {
        guard var r = resume(id), r.template != template else { return }
        r.template = template
        update(r)
    }

    /// The files are closed while the iPhone is locked. Call this once they are open again.
    func catchUp() {
        if isLocked {
            let added = resumes
            resumes = []
            load()
            resumes = added + resumes
            if !isLocked && !added.isEmpty { save() }
        } else if hasUnsavedChanges {
            save()
        }
    }

    private func load() {
        switch SavedFile<[Resume]>(fileURL) {
        case .missing: isLocked = false
        case .locked: isLocked = true
        case .loaded(let list):
            isLocked = false
            resumes = list.sorted { $0.updatedAt > $1.updatedAt }
        }
    }

    private func save() {
        if isLocked { return catchUp() }
        do {
            try JSONEncoder().encode(resumes).write(to: fileURL, options: [.atomic, .completeFileProtection])
            hasUnsavedChanges = false
        } catch {
            // Told once, not on every key. While locked it is no fault: `catchUp` saves later.
            if !hasUnsavedChanges && UIApplication.shared.isProtectedDataAvailable { saveFailed = true }
            hasUnsavedChanges = true
        }
    }
}
