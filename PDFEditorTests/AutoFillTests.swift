import XCTest
@testable import PDFEditor

final class AutoFillTests: XCTestCase {

    private let me = MyDetails(firstName: "Jordan", lastName: "Lee", email: "jordan@example.com", phone: "555 0100",
                               street: "12 Oak Road", city: "Springfield", state: "IL", zip: "62701", country: "USA",
                               birthDate: "4 May 1990", company: "Lee Design")

    func testWordsOfAFieldName() {
        XCTAssertEqual(AutoFill.words(in: "client_firstName"), ["client", "first", "name"])
        XCTAssertEqual(AutoFill.words(in: "E-mail address 2"), ["e", "mail", "address"])
        XCTAssertEqual(AutoFill.words(in: "ZIP"), ["zip"])
        XCTAssertEqual(AutoFill.words(in: ""), [])
    }

    func testWhatAFieldAsksFor() {
        let cases: [(String, AutoFill.Kind?)] = [
            ("client_name", .fullName), ("Full Name", .fullName), ("fullname", .fullName),
            ("first_name", .firstName), ("GivenName", .firstName), ("last name", .lastName), ("Surname", .lastName),
            ("email", .email), ("E-mail", .email), ("email_address", .email),
            ("Phone number", .phone), ("mobile", .phone),
            ("Address", .street), ("street_address", .street), ("mailing_address", .street),
            ("City", .city), ("State", .state), ("zip_code", .zip), ("Postal Code", .zip), ("Country", .country),
            ("date_of_birth", .birthDate), ("DOB", .birthDate),
            ("Company", .company), ("company_name", .company), ("Employer", .company),
            ("Date", .today), ("start_date", nil),
            ("spouse_name", nil), ("emergency_contact_phone", nil), ("bank_name", nil), ("signature", nil),
            ("agree_terms", nil), ("notes", nil), ("", nil),
        ]
        for (name, kind) in cases {
            XCTAssertEqual(AutoFill.kind(ofField: name), kind, name)
        }
    }

    func testValuesComeFromTheSavedDetails() {
        XCTAssertEqual(AutoFill.value(forField: "client_name", details: me), "Jordan Lee")
        XCTAssertEqual(AutoFill.value(forField: "Email", details: me), "jordan@example.com")
        XCTAssertEqual(AutoFill.value(forField: "zip", details: me), "62701")
        XCTAssertNil(AutoFill.value(forField: "start_date", details: me))
        XCTAssertNotNil(AutoFill.value(forField: "Date", details: me))
        // Nothing saved, nothing written.
        XCTAssertNil(AutoFill.value(forField: "client_name", details: MyDetails()))
        XCTAssertNil(AutoFill.value(forField: "Date", details: MyDetails()))
        var onlyFirst = MyDetails()
        onlyFirst.firstName = "Jordan"
        XCTAssertEqual(AutoFill.value(forField: "name", details: onlyFirst), "Jordan")
        XCTAssertNil(AutoFill.value(forField: "email", details: onlyFirst))
    }

    func testDetailsAreSavedAndLoaded() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "autofill-test"))
        defaults.removePersistentDomain(forName: "autofill-test")
        XCTAssertTrue(AutoFill.load(from: defaults).isEmpty)
        AutoFill.save(me, to: defaults)
        XCTAssertEqual(AutoFill.load(from: defaults), me)
        defaults.removePersistentDomain(forName: "autofill-test")
    }

    func testABackupComesBackWhole() throws {
        let files: [(name: String, data: Data)] = [(name: "Invoice.pdf", data: Data("%PDF-one".utf8)), (name: "Notes 2.pdf", data: Data(repeating: 7, count: 70_000))]
        let back = try XCTUnwrap(Converters.unzipStored(Converters.zip(files)))
        XCTAssertEqual(back.map(\.name), ["Invoice.pdf", "Notes 2.pdf"])
        XCTAssertEqual(back[0].data, files[0].data)
        XCTAssertEqual(back[1].data, files[1].data)
        XCTAssertNil(Converters.unzipStored(Data("not a zip".utf8)))
        XCTAssertNil(Converters.unzipStored(Data()))
        // A cut-off file is not trusted.
        XCTAssertNil(Converters.unzipStored(Converters.zip(files).prefix(60)))
    }
}
