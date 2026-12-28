import Foundation

/// Launch arguments, all handled here.
/// - `-resetData`: wipes every stored document, the list and the saved login.
/// - `-sampleData`: loads the invented sample documents.
/// - `-mockServer`: the backend calls are answered inside the app (`MockBackend`).
/// - `-sampleScan`: "Scan Document" uses a drawn page instead of the camera.
/// - `-realDocs`: imports every file of the bundle's test documents (`RealDocs`, only there on CI) that the
///   file picker accepts, through the import code of the Files picker. Nothing happens when there are none.
/// - `-skipLogin`: starts as a guest when no login is saved (for the robot test that taps everything).
/// - `-fakeToday 2026-12-28`: the notepad takes this day as today.
/// - `-richViewers`: shows the formatted Word / Excel / PowerPoint viewers and the file details dialog,
///   which the Android app contains but never shows.
/// (`-mockPlans` and `-forcePro` are accepted and do nothing: this app has no purchases.)
enum LaunchSetup {
    private static let arguments = ProcessInfo.processInfo.arguments

    static let resetData = arguments.contains("-resetData")
    static let sampleData = arguments.contains("-sampleData")
    static let mockServer = arguments.contains("-mockServer")
    static let sampleScan = arguments.contains("-sampleScan")
    static let richViewers = arguments.contains("-richViewers")
    static let realDocs = arguments.contains("-realDocs")
    static let skipLogin = arguments.contains("-skipLogin")

    /// The day after `-fakeToday`; nil without the argument or when it is not a day.
    static let fakeToday: Date? = {
        guard let index = arguments.firstIndex(of: "-fakeToday"), index + 1 < arguments.count else { return nil }
        return NotepadNames.date(fromDayKey: arguments[index + 1])
    }()

    private static let prepared: Bool = {
        if LaunchSetup.resetData { LaunchSetup.wipe() }
        return true
    }()

    /// Runs the wipe once, before any store reads its data.
    static func prepare() {
        _ = LaunchSetup.prepared
    }

    /// Removes the files, the list and the saved login.
    static func wipe() {
        let files = FileManager.default
        try? files.removeItem(at: AppFolders.documents.appendingPathComponent(AppConstants.documentsFolder, isDirectory: true))
        try? files.removeItem(at: AppFolders.database)
        for key in ["jwt_token", "user_id", "user_email", "guest_mode"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
}

/// The test documents that CI copies into the app bundle (flat, or in a `RealDocs` folder).
enum RealDocsFolder {
    /// The endings of the kinds the Android file picker accepts.
    static let acceptedEndings: Set<String> = ["pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "txt", "csv", "html", "jpg", "jpeg", "png"]

    /// The app's own icon files lie in the bundle too.
    static func accepts(_ fileName: String) -> Bool {
        if fileName.hasPrefix("AppIcon") { return false }
        return acceptedEndings.contains((fileName as NSString).pathExtension.lowercased())
    }

    /// The accepted files, by name. Empty when the bundle has no test documents.
    static func files(in root: URL? = Bundle.main.resourceURL) -> [URL] {
        guard let root else { return [] }
        let files = FileManager.default
        let inside = root.appendingPathComponent("RealDocs", isDirectory: true)
        var isFolder: ObjCBool = false
        let hasFolder = files.fileExists(atPath: inside.path, isDirectory: &isFolder) && isFolder.boolValue
        // The app ships no documents of its own, so every document beside it is a test document.
        let folder = hasFolder ? inside : root
        guard let names = try? files.contentsOfDirectory(atPath: folder.path) else { return [] }
        return names.filter { accepts($0) }.sorted().map { folder.appendingPathComponent($0) }
    }
}
