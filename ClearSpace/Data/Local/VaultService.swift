import Foundation
import CryptoKit
import LocalAuthentication

enum VaultError: Error {
    /// The key can't be read or saved right now.
    case keyUnavailable
    /// The item was locked with a key this iPhone doesn't have.
    case otherKey
}

/// AES-GCM encrypted vault in app container. Key stored in Keychain.
actor VaultService {
    private var vaultDir: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("vault", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: Work files (not encrypted, only while adding or exporting)

    private static let workDir = FileManager.default.temporaryDirectory.appendingPathComponent("vault-work", isDirectory: true)

    /// A new empty folder for one add or export.
    static func newWorkFolder() throws -> URL {
        let dir = workDir.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Called at launch: removes what was left if the app was closed in the middle.
    static func clearWorkFiles() { try? FileManager.default.removeItem(at: workDir) }

    // MARK: Key management (Keychain)

    private static let keyQuery: [String: Any] = [
        kSecClass as String: kSecClassKey,
        kSecAttrApplicationTag as String: Data("com.clearspace.cleaner.vaultkey".utf8)
    ]

    /// The saved key, or nil if there is none. Any other problem throws: a second key would
    /// make the items that are already here impossible to open.
    private func savedKey() throws -> SymmetricKey? {
        var item: CFTypeRef?
        let status = SecItemCopyMatching(Self.keyQuery.merging([kSecReturnData as String: true]) { $1 } as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data, data.count == 32 else { throw VaultError.keyUnavailable }
        moveKeyToBackups()
        return SymmetricKey(data: data)
    }

    /// The first version tied the key to one iPhone, so the vault could not be opened after moving to a
    /// new one. This lets encrypted backups and direct transfers carry it. It is not synced to iCloud.
    /// The key is changed in place: if this fails it stays as it was and is tried again next time.
    private func moveKeyToBackups() {
        let old = Self.keyQuery.merging([kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]) { $1 }
        SecItemUpdate(old as CFDictionary, [kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlocked] as CFDictionary)
    }

    private func makeKey() throws -> SymmetricKey {
        let keyData = SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
        let add = Self.keyQuery.merging([
            kSecValueData as String: keyData,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlocked
        ]) { $1 }
        guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess,
              let saved = try savedKey() else { throw VaultError.keyUnavailable }
        return saved
    }

    // MARK: Biometric gate

    enum UnlockResult { case unlocked, cancelled, noPasscode, failed }

    static func authenticate() async -> UnlockResult {
        let ctx = LAContext()
        var error: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            return error?.code == LAError.Code.passcodeNotSet.rawValue ? .noPasscode : .failed
        }
        do {
            let ok = try await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "Unlock your Secret Vault")
            return ok ? .unlocked : .failed
        } catch let error as LAError {
            switch error.code {
            case .userCancel, .systemCancel, .appCancel: return .cancelled
            default: return .failed
            }
        } catch {
            return .failed
        }
    }

    // MARK: CRUD
    func items() -> [VaultItem] {
        let files = (try? FileManager.default.contentsOfDirectory(
            at: vaultDir, includingPropertiesForKeys: [.fileSizeKey, .creationDateKey])) ?? []
        return files.map { url in
            let attrs = try? url.resourceValues(forKeys: [.fileSizeKey, .creationDateKey])
            return VaultItem(
                fileName: url.lastPathComponent,
                sizeBytes: Int64(attrs?.fileSize ?? 0),
                addedAt: attrs?.creationDate ?? Date()
            )
        }
    }

    /// Returns only after the new item was opened again with the saved key, so the user can
    /// safely delete the original.
    func importFile(_ source: URL, name: String) throws {
        let key = try savedKey() ?? makeKey()
        let work = try Self.newWorkFolder()
        defer { try? FileManager.default.removeItem(at: work) }
        let sealed = work.appendingPathComponent("sealed")
        try Data().write(to: sealed)
        try VaultCrypto.encrypt(source, to: sealed, key: key)
        try VaultCrypto.decrypt(sealed, to: nil, key: key)

        var stamp = Int(Date().timeIntervalSince1970)
        var target: URL
        repeat {
            target = vaultDir.appendingPathComponent("\(stamp)_\(name)")
            stamp += 1
        } while FileManager.default.fileExists(atPath: target.path)
        // Moved in one step: a half-written item never shows up in the vault.
        try FileManager.default.moveItem(at: sealed, to: target)
    }

    /// Decrypts into a work file, in a folder of its own.
    func exportFile(_ item: VaultItem) throws -> URL {
        guard let key = try savedKey() else { throw VaultError.otherKey }
        let work = try Self.newWorkFolder()
        let target = work.appendingPathComponent(item.displayName)
        do {
            try Data().write(to: target, options: .completeFileProtection)
            try VaultCrypto.decrypt(vaultDir.appendingPathComponent(item.fileName), to: target, key: key)
            return target
        } catch {
            try? FileManager.default.removeItem(at: work)
            if case CryptoKitError.authenticationFailure = error { throw VaultError.otherKey }
            throw error
        }
    }

    func remove(item: VaultItem) {
        try? FileManager.default.removeItem(at: vaultDir.appendingPathComponent(item.fileName))
    }
}
