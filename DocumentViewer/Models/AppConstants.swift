import Foundation

/// `core/util/BuildConfig.kt`
enum AppBuildConfig {
    static let appName = "DocumentViewer"
    static let versionName = "1.0.0"
    static let versionCode = 1

    enum Features {
        static let supportsPDF = true
        static let supportsOffice = true
        static let supportsCloudSync = true
        static let supportsDocumentEditing = true
    }
}

/// `core/util/Constants.kt`
enum AppConstants {
    static let databaseName = "document_viewer.json"
    static let documentsFolder = "documents"
    static let defaultPageSize = 20
    static let searchDebounceMs = 300
    static let autosaveDebounceMs = 800
    static let maxUndoStackSize = 50
    static let minFileSize: Int64 = 1
    static let maxFileSize: Int64 = 500 * 1024 * 1024
}

/// `core/di/NetworkModule.kt`: the same base URL as the Android app.
enum BackendConfig {
    static let baseURL = "http://178.105.240.223/api/"
    static let timeout: TimeInterval = 30
}

enum AppLinks {
    static let privacy = "https://digitalamit4.github.io/documentviewer-legal/privacy.html"
}
