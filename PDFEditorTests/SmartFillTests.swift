import PDFKit
import XCTest
@testable import PDFEditor

final class SmartFillTests: XCTestCase {

    private let me = MyDetails(firstName: "Jordan", lastName: "Lee", email: "jordan@example.com", phone: "555 0100",
                               street: "12 Oak Road", city: "Springfield", state: "IL", zip: "62701", country: "USA",
                               birthDate: "4 May 1990", company: "Lee Design")

    func testLabelsOfALine() {
        XCTAssertEqual(SmartFill.labels(in: "Full name: ____________").map(\.text), ["Full name"])
        XCTAssertEqual(SmartFill.labels(in: "City: ________   State: ______   ZIP: ______").map(\.text), ["City", "State", "ZIP"])
        XCTAssertEqual(SmartFill.labels(in: "Email").map(\.text), [], "a word alone is not a blank")
        XCTAssertEqual(SmartFill.labels(in: "Phone ____________").map(\.text), ["Phone"])
        XCTAssertEqual(SmartFill.labels(in: "Address...............").map(\.text), ["Address"])
        XCTAssertEqual(SmartFill.labels(in: "Name:").map(\.text), ["Name"])
        // Already answered, or not about the person filling the form.
        XCTAssertEqual(SmartFill.labels(in: "Date: 4 May 2026").map(\.text), [])
        XCTAssertEqual(SmartFill.labels(in: "Phone: 555 0100   Email: ______").map(\.text), ["Email"])
        XCTAssertEqual(SmartFill.labels(in: "Emergency contact: ________").map(\.text), [])
        XCTAssertEqual(SmartFill.labels(in: "Attendees: Maya, Theo, Priya").map(\.text), [])
        XCTAssertEqual(SmartFill.labels(in: "").map(\.text), [])
        // The answer starts behind the colon, or where the ruled line starts.
        XCTAssertEqual(SmartFill.labels(in: "Name: ____").first?.answerOffset, 5)
        XCTAssertEqual(SmartFill.labels(in: "Name ____").first?.answerOffset, 5)
    }

    func testBlanksStandBehindTheirLabels() {
        let line = SmartFill.Line(text: "City: ________   State: ______", box: CGRect(x: 50, y: 500, width: 300, height: 14))
        let blanks = SmartFill.blanks(in: [line], pageIndex: 2, firstID: 7)
        XCTAssertEqual(blanks.map(\.label), ["City", "State"])
        XCTAssertEqual(blanks.map(\.id), [7, 8])
        XCTAssertEqual(blanks.map(\.kind), [.city, .state])
        XCTAssertEqual(blanks[0].pageIndex, 2)
        XCTAssertGreaterThan(blanks[0].point.x, 60)
        XCTAssertLessThan(blanks[0].point.x, 120)
        XCTAssertGreaterThan(blanks[1].point.x, 180, "the second answer is behind the second label")
        XCTAssertLessThan(blanks[1].point.x, 350)
        XCTAssertEqual(blanks[0].point.y, 517)
        XCTAssertEqual(SmartFill.reach(of: 0, in: line), 0)
        XCTAssertEqual(SmartFill.reach(of: 999, in: line), 300, accuracy: 0.01)
    }

    func testAPrintedFormIsReadAndFilled() async throws {
        let doc = try XCTUnwrap(PDFDocument(data: SampleDocuments.printedForm().data))
        XCTAssertTrue(FormFields.all(in: doc).isEmpty, "this form has no fillable fields")
        let blanks = await SmartFill.blanks(in: doc)
        XCTAssertEqual(blanks.map(\.label), ["Full name", "Email", "Phone", "Date of birth", "Street address", "City", "State", "ZIP", "Date"])
        var answers: [(blank: FormBlank, text: String)] = []
        for blank in blanks {
            if let value = AutoFill.value(forField: blank.label, details: me) { answers.append((blank: blank, text: value)) }
        }
        XCTAssertEqual(answers.count, 9)
        XCTAssertEqual(answers[0].text, "Jordan Lee")
        XCTAssertEqual(answers[7].text, "62701")
        let page = try XCTUnwrap(doc.page(at: 0))
        XCTAssertEqual(SmartFill.write(answers, into: doc), 9)
        let written = page.annotations.compactMap(\.contents)
        XCTAssertTrue(written.contains("Jordan Lee"))
        XCTAssertTrue(written.contains("jordan@example.com"))
        // Each answer starts to the right of the left margin and on the page.
        for annotation in page.annotations {
            XCTAssertGreaterThan(annotation.bounds.minX, 80)
            XCTAssertLessThan(annotation.bounds.minX, 600)
        }
        // It is in the saved file.
        let saved = try XCTUnwrap(PDFDocument(data: try XCTUnwrap(doc.dataRepresentation())))
        XCTAssertTrue(saved.page(at: 0)!.annotations.compactMap(\.contents).contains("Springfield"))
    }

    func testTypedAnswersAreKeptForTheNextForm() {
        var details = MyDetails()
        SmartFill.remember("Jordan van Lee", as: .fullName, in: &details)
        XCTAssertEqual(details.firstName, "Jordan")
        XCTAssertEqual(details.lastName, "van Lee")
        SmartFill.remember(" jordan@example.com ", as: .email, in: &details)
        XCTAssertEqual(details.email, "jordan@example.com")
        // What is saved already is not overwritten, and a date is never remembered.
        SmartFill.remember("other@example.com", as: .email, in: &details)
        XCTAssertEqual(details.email, "jordan@example.com")
        SmartFill.remember("Sam Smith", as: .fullName, in: &details)
        XCTAssertEqual(details.firstName, "Jordan")
        let before = details
        SmartFill.remember("1 Jan 2027", as: .today, in: &details)
        SmartFill.remember("   ", as: .phone, in: &details)
        XCTAssertEqual(details, before)
    }
}
