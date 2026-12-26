import XCTest
@testable import KeyGuard

final class TOTPTests: XCTestCase {
    private let sha1Key = Data("12345678901234567890".utf8)
    private let sha256Key = Data("12345678901234567890123456789012".utf8)
    private let sha512Key = Data("1234567890123456789012345678901234567890123456789012345678901234".utf8)

    /// RFC 6238 Appendix B test vectors.
    func testRFC6238Vectors() {
        let cases: [(TimeInterval, String, String, String)] = [
            (59, "94287082", "46119246", "90693936"),
            (1111111109, "07081804", "68084774", "25091201"),
            (1234567890, "89005924", "91819424", "93441116"),
            (2000000000, "69279037", "90698825", "38618901"),
        ]
        for (t, s1, s256, s512) in cases {
            let d = Date(timeIntervalSince1970: t)
            XCTAssertEqual(TOTP.code(secret: sha1Key, time: d, digits: 8, period: 30, algorithm: .sha1), s1, "SHA1 @\(t)")
            XCTAssertEqual(TOTP.code(secret: sha256Key, time: d, digits: 8, period: 30, algorithm: .sha256), s256, "SHA256 @\(t)")
            XCTAssertEqual(TOTP.code(secret: sha512Key, time: d, digits: 8, period: 30, algorithm: .sha512), s512, "SHA512 @\(t)")
        }
    }

    /// RFC 4226 Appendix D: leading zeros must be kept.
    func testHOTPVectors() {
        let expected = ["755224", "287082", "359152", "969429", "338314", "254676", "287922", "162583", "399871", "520489"]
        for (i, e) in expected.enumerated() {
            XCTAssertEqual(TOTP.hotp(secret: sha1Key, counter: UInt64(i), digits: 6, algorithm: .sha1), e)
        }
    }

    func testSecondsLeftAndGrouping() {
        let a = OTPAccount(issuer: "X", label: "y", secret: sha1Key)
        XCTAssertEqual(a.secondsLeft(at: Date(timeIntervalSince1970: 1_797_000_010)), 20)
        XCTAssertEqual(a.secondsLeft(at: Date(timeIntervalSince1970: 1_797_000_000)), 30)
        XCTAssertEqual(TOTP.grouped("123456"), "123 456")
        XCTAssertEqual(TOTP.grouped("12345678"), "1234 5678")
    }
}

final class Base32Tests: XCTestCase {
    func testDecode() {
        XCTAssertEqual(Base32.decode("MZXW6==="), Data("foo".utf8))
        XCTAssertEqual(Base32.decode("mzxw 6ytb oi"), Data("foobar".utf8), "spaces and lowercase are fine")
        XCTAssertEqual(Base32.decode("GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"), Data("12345678901234567890".utf8))
        XCTAssertNil(Base32.decode("ABC1"), "1 is not Base32")
        XCTAssertNil(Base32.decode(""))
    }

    func testRoundTrip() {
        let d = Data((0..<37).map { UInt8($0 * 7 & 0xff) })
        XCTAssertEqual(Base32.decode(Base32.encode(d)), d)
    }
}

final class OTPAuthURITests: XCTestCase {
    func testParsesFullURI() throws {
        let uri = "otpauth://totp/ACME%20Co:john@example.com?secret=HXDMVJECJJWSRB3HWIZR4IFUGFTMXBOZ&issuer=ACME%20Co&algorithm=SHA256&digits=8&period=60"
        let a = try OTPAuthURI.parse(uri).get()
        XCTAssertEqual(a.issuer, "ACME Co")
        XCTAssertEqual(a.label, "john@example.com")
        XCTAssertEqual(a.digits, 8)
        XCTAssertEqual(a.period, 60)
        XCTAssertEqual(a.algorithm, .sha256)
    }

    func testIssuerFromLabelPrefixAndDefaults() throws {
        let a = try OTPAuthURI.parse("otpauth://totp/GitHub:alex?secret=JBSWY3DPEHPK3PXP").get()
        XCTAssertEqual(a.issuer, "GitHub")
        XCTAssertEqual(a.label, "alex")
        XCTAssertEqual(a.digits, 6)
        XCTAssertEqual(a.period, 30)
        XCTAssertEqual(a.algorithm, .sha1)
    }

    func testRejectsBadInput() {
        XCTAssertEqual(OTPAuthURI.parse("https://example.com").failure, .notOTPAuth)
        XCTAssertEqual(OTPAuthURI.parse("otpauth://hotp/X?secret=JBSWY3DPEHPK3PXP&counter=1").failure, .notTOTP)
        XCTAssertEqual(OTPAuthURI.parse("otpauth://totp/X").failure, .missingSecret)
        XCTAssertEqual(OTPAuthURI.parse("otpauth://totp/X?secret=!!!").failure, .badSecret)
    }

    func testSettingsWeCannotFollowAreRefused() throws {
        let base = "otpauth://totp/X?secret=JBSWY3DPEHPK3PXP"
        for bad in ["&digits=5", "&period=0", "&algorithm=MD5"] {
            XCTAssertEqual(OTPAuthURI.parse(base + bad).failure, .unsupported, bad)
        }
        XCTAssertEqual(try OTPAuthURI.parse(base + "&algorithm=HmacSHA256&digits=").get().algorithm, .sha256)
    }

    func testMakeRoundTrip() throws {
        let a = OTPAccount(issuer: "Dropbox", label: "me@x.com", secret: Data("abcdefghij".utf8), digits: 8, period: 60, algorithm: .sha512)
        let b = try OTPAuthURI.parse(OTPAuthURI.make(a)).get()
        XCTAssertEqual([b.issuer, b.label], [a.issuer, a.label])
        XCTAssertEqual(b.secret, a.secret)
        XCTAssertEqual(b.digits, 8); XCTAssertEqual(b.period, 60); XCTAssertEqual(b.algorithm, .sha512)
    }
}

final class BackupTests: XCTestCase {
    func testRoundTripAndWrongPassword() throws {
        let data = try Backup.export(AccountStore.samples, password: "correct horse")
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("GitHub"), "names must be encrypted")
        let back = try Backup.restore(data, password: "correct horse")
        XCTAssertEqual(back, AccountStore.samples)
        XCTAssertThrowsError(try Backup.restore(data, password: "wrong horse")) {
            XCTAssertEqual($0 as? Backup.Failure, .wrongPassword)
        }
        XCTAssertThrowsError(try Backup.restore(Data("hello".utf8), password: "x")) {
            XCTAssertEqual($0 as? Backup.Failure, .badFile)
        }
    }

    func testShortPasswordRejected() {
        XCTAssertThrowsError(try Backup.export([], password: "short")) {
            XCTAssertEqual($0 as? Backup.Failure, .shortPassword)
        }
    }
}

@MainActor
final class AccountStoreTests: XCTestCase {
    func testAddDuplicateLimitAndPersistence() {
        let service = "test.\(UUID().uuidString)"
        defer { Keychain.delete(service: service, account: "accounts.v1") }
        let store = AccountStore(service: service)
        XCTAssertTrue(store.accounts.isEmpty)
        for a in AccountStore.samples { XCTAssertTrue(store.add(a)) }
        XCTAssertFalse(store.add(AccountStore.samples[0]), "duplicate rejected")
        XCTAssertFalse(store.canAdd(isPro: false), "free limit reached")
        XCTAssertTrue(store.canAdd(isPro: true))

        let reopened = AccountStore(service: service)
        XCTAssertEqual(reopened.accounts.map(\.issuer), AccountStore.samples.map(\.issuer), "kept in Keychain")

        guard let first = reopened.accounts.first else { return XCTFail("nothing saved") }
        reopened.delete(first)
        XCTAssertEqual(AccountStore(service: service).accounts.count, AccountStore.samples.count - 1)
        XCTAssertEqual(reopened.merge(AccountStore.samples), 1, "only the missing one is restored")
    }
}

@MainActor
final class SaveFailureTests: XCTestCase {
    func testNothingChangesWhenTheKeychainRefuses() {
        let service = "test.\(UUID().uuidString)"
        defer { Keychain.delete(service: service, account: "accounts.v1") }
        let store = AccountStore(service: service)
        XCTAssertTrue(store.add(AccountStore.samples[0]))
        let before = store.accounts

        store.write = { _, _, _ in false }
        XCTAssertFalse(store.add(AccountStore.samples[1]))
        XCTAssertFalse(store.contains(AccountStore.samples[1]), "a failed add is not a duplicate")
        XCTAssertFalse(store.toggleFavorite(before[0]))
        XCTAssertFalse(store.delete(before[0]))
        XCTAssertNil(store.merge(AccountStore.samples))
        XCTAssertEqual(store.accounts, before)
        XCTAssertEqual(AccountStore(service: service).accounts, before)
    }
}

@MainActor
final class FavoriteTests: XCTestCase {
    /// JSON written by the first version of the app, before favorites.
    private let legacyJSON = #"[{"id":"6F9619FF-8B86-4D01-B42D-00CF4FC964FF","issuer":"GitHub","label":"alex","secret":"MTIzNDU2Nzg5MDEyMzQ1Njc4OTA=","digits":6,"period":30,"algorithm":"SHA1","createdAt":750000000}]"#
    /// Backup made in the first version's format around that JSON, password "correct horse".
    private let legacyBackup = #"{"app":"KeyGuard","version":1,"iterations":210000,"salt":"VdkH2x+iT6/la97sM+hUyw==","sealed":"f7Pu/bVvX6Jz9ksqWCE3nUjh89Xbzl4S1OvBVjIaNPa4LKQGQW9LpEK3LOk+Nsyh6bczLOtqxQRVLftCr0M+7PNoIo+a6p5TWpiA7P+7vXon4XJUnuKSwO5Hu8x2PQpzz/I/qNj3drdkyGGdMzSRCyNp9At93kL3lFYc7VCTcO3pTCG1wvKj2oloLkBLgTMEmYWpvRXLx37hKXwhXg94yUV23U4GDm8xI6n2//1slNDIiWh9ks9U+TmRKZ++Y41KIlFCdiY6B1ZoQAhEXUlGb0jJTyI="}"#

    func testOldKeychainDataLoadsAndFavoritePersists() throws {
        let service = "test.\(UUID().uuidString)"
        defer { Keychain.delete(service: service, account: "accounts.v1") }
        Keychain.write(Data(legacyJSON.utf8), service: service, account: "accounts.v1")

        let store = AccountStore(service: service)
        XCTAssertFalse(store.loadFailed)
        let old = try XCTUnwrap(store.accounts.first)
        XCTAssertEqual(old.issuer, "GitHub")
        XCTAssertEqual(old.secret, Data("12345678901234567890".utf8))
        XCTAssertFalse(old.favorite)

        store.toggleFavorite(old)
        XCTAssertEqual(AccountStore(service: service).accounts.first?.favorite, true, "saved")
        store.toggleFavorite(old)
        XCTAssertEqual(AccountStore(service: service).accounts.first?.favorite, false)
        XCTAssertEqual(store.accounts.first?.id, old.id, "nothing else changed")
    }

    func testOldBackupRestores() throws {
        let list = try Backup.restore(Data(legacyBackup.utf8), password: "correct horse")
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list.first?.label, "alex")
        XCTAssertEqual(list.first?.favorite, false)
    }

    func testNewBackupKeepsFavorites() throws {
        let data = try Backup.export(AccountStore.samples, password: "correct horse")
        let back = try Backup.restore(data, password: "correct horse")
        XCTAssertEqual(back.filter { $0.favorite }.map(\.issuer), ["Google", "GitHub"])
    }

    func testReorderKeepsFavorites() {
        let service = "test.\(UUID().uuidString)"
        defer { Keychain.delete(service: service, account: "accounts.v1") }
        let store = AccountStore(service: service)
        for a in AccountStore.samples { store.add(a) }
        store.move(from: IndexSet(integer: 0), to: 3)
        let saved = AccountStore(service: service).accounts
        XCTAssertEqual(saved.map(\.issuer), ["GitHub", "Amazon", "Google", "Coinbase", "Microsoft"])
        XCTAssertEqual(saved.filter { $0.favorite }.map(\.issuer), ["GitHub", "Google"])
    }
    @MainActor
    func testAddDraftKeepsAndClearsTheForm() {
        let draft = AddDraft()
        XCTAssertTrue(draft.isEmpty)
        draft.addOpen = true
        draft.manualOpen = true
        draft.secret = "JBSWY3DP"
        draft.digits = 8
        XCTAssertFalse(draft.isEmpty)
        draft.clear()
        XCTAssertTrue(draft.isEmpty)
        XCTAssertFalse(draft.addOpen)
        XCTAssertFalse(draft.manualOpen)
        XCTAssertEqual(draft.digits, 6)
    }
}

private extension Result {
    var failure: Failure? { if case .failure(let f) = self { return f } else { return nil } }
}
