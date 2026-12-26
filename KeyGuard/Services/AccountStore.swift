import Foundation
import Security

/// Keeps every account in one Keychain item that never syncs and never leaves this iPhone
/// (`WhenUnlockedThisDeviceOnly`). Nothing is written to UserDefaults or plain files.
@MainActor
final class AccountStore: ObservableObject {
    @Published private(set) var accounts: [OTPAccount] = []
    @Published var loadFailed = false

    static let freeLimit = 5

    private let service: String
    private let key = "accounts.v1"
    /// Replaced in tests to act out a Keychain that refuses to save.
    var write: (Data, String, String) -> Bool = { Keychain.write($0, service: $1, account: $2) }

    init(service: String = "com.digitalamit4.keyguard.accounts") {
        self.service = service
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-resetData") { Keychain.delete(service: service, account: key) }
        load()
        if args.contains("-sampleData") && accounts.isEmpty { _ = change { $0 = Self.samples } }
    }

    func canAdd(isPro: Bool) -> Bool { isPro || accounts.count < Self.freeLimit }

    /// True when an identical account (same issuer, label and key) is already here.
    func contains(_ account: OTPAccount) -> Bool { Self.contains(account, in: accounts) }

    private static func contains(_ a: OTPAccount, in list: [OTPAccount]) -> Bool {
        list.contains { $0.secret == a.secret && $0.issuer == a.issuer && $0.label == a.label }
    }

    // Every change returns false when it could not be saved. The list then stays as it was,
    // so the screen never shows an account that would be gone after the next start.

    /// Also returns false when an identical account already exists.
    @discardableResult
    func add(_ account: OTPAccount) -> Bool {
        !contains(account) && change { $0.append(account) }
    }

    @discardableResult
    func update(_ account: OTPAccount) -> Bool {
        change { list in
            if let i = list.firstIndex(where: { $0.id == account.id }) { list[i] = account }
        }
    }

    @discardableResult
    func toggleFavorite(_ account: OTPAccount) -> Bool {
        change { list in
            if let i = list.firstIndex(where: { $0.id == account.id }) { list[i].favorite.toggle() }
        }
    }

    @discardableResult
    func delete(_ account: OTPAccount) -> Bool {
        change { list in list.removeAll { $0.id == account.id } }
    }

    @discardableResult
    func move(from: IndexSet, to: Int) -> Bool {
        change { $0.move(fromOffsets: from, toOffset: to) }
    }

    /// Adds restored accounts, skipping ones already here. Returns how many were added,
    /// or nil when they could not be saved.
    func merge(_ incoming: [OTPAccount]) -> Int? {
        var added = 0
        let saved = change { list in
            for var a in incoming where !Self.contains(a, in: list) {
                a.id = UUID()
                list.append(a)
                added += 1
            }
        }
        return saved ? added : nil
    }

    /// Tries again after the Keychain could not be read, for example right after a restart.
    func reloadIfFailed() {
        guard loadFailed else { return }
        loadFailed = false
        load()
    }

    private func load() {
        switch Keychain.read(service: service, account: key) {
        case .success(let data?):
            if let list = try? JSONDecoder().decode([OTPAccount].self, from: data) {
                accounts = list
            } else {
                loadFailed = true
            }
        case .success(nil):
            accounts = []
        case .failure:
            loadFailed = true
        }
    }

    private func change(_ edit: (inout [OTPAccount]) -> Void) -> Bool {
        var list = accounts
        edit(&list)
        guard !loadFailed, let data = try? JSONEncoder().encode(list), write(data, service, key) else { return false }
        accounts = list
        return true
    }

    /// Demo accounts for screenshots. Secrets are public test keys, not real accounts.
    static let samples: [OTPAccount] = {
        let k = { (s: String) in Base32.decode(s)! }
        return [
            OTPAccount(issuer: "Google", label: "alex.morgan@gmail.com", secret: k("GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"), favorite: true),
            OTPAccount(issuer: "GitHub", label: "alexmorgan", secret: k("JBSWY3DPEHPK3PXP"), favorite: true),
            OTPAccount(issuer: "Amazon", label: "alex.morgan@gmail.com", secret: k("KRSXG5CTMVRXEZLUKN2XAZLSKNSWG4TFOQ")),
            OTPAccount(issuer: "Coinbase", label: "alex@morgan.dev", secret: k("MFRGGZDFMZTWQ2LKNNWG23TPOBYXE43U"), digits: 6, period: 30),
            OTPAccount(issuer: "Microsoft", label: "alex@contoso.com", secret: k("ONSWG4TFORXXEZLTMVZXI5LSMVZWS3TH")),
        ]
    }()
}

enum Keychain {
    enum Failure: Error { case status(OSStatus) }

    static func read(service: String, account: String) -> Result<Data?, Failure> {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var out: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        if status == errSecItemNotFound { return .success(nil) }
        #if DEBUG && targetEnvironment(simulator)
        if status == errSecMissingEntitlement { return .success(try? Data(contentsOf: simFile(service, account))) }
        #endif
        guard status == errSecSuccess else { return .failure(.status(status)) }
        return .success(out as? Data)
    }

    @discardableResult
    static func write(_ data: Data, service: String, account: String) -> Bool {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let attrs: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        let status = SecItemUpdate(q as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            var add = q
            attrs.forEach { add[$0.key] = $0.value }
            let added = SecItemAdd(add as CFDictionary, nil)
            #if DEBUG && targetEnvironment(simulator)
            if added == errSecMissingEntitlement { return simWrite(data, service, account) }
            #endif
            return added == errSecSuccess
        }
        #if DEBUG && targetEnvironment(simulator)
        if status == errSecMissingEntitlement { return simWrite(data, service, account) }
        #endif
        return status == errSecSuccess
    }

    #if DEBUG && targetEnvironment(simulator)
    // Unsigned simulator builds (cloud CI) get no Keychain access. Debug-simulator only;
    // device and Release builds always use the Keychain.
    private static func simFile(_ service: String, _ account: String) -> URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("sim-keychain-\(service)-\(account)")
    }

    private static func simWrite(_ data: Data, _ service: String, _ account: String) -> Bool {
        (try? data.write(to: simFile(service, account), options: .atomic)) != nil
    }
    #endif

    static func delete(service: String, account: String) {
        let q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(q as CFDictionary)
        #if DEBUG && targetEnvironment(simulator)
        try? FileManager.default.removeItem(at: simFile(service, account))
        #endif
    }
}
