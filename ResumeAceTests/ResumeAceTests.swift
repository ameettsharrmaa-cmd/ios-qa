import PDFKit
import XCTest
@testable import ResumeAce

final class SmartWriterTests: XCTestCase {

    func testWeakOpeningsBecomeActionVerbs() {
        XCTAssertEqual(SmartWriter.improveBullet("responsible for hiring 5 engineers."), "Hired 5 engineers")
        XCTAssertEqual(SmartWriter.improveBullet("responsible for redesigning onboarding"), "Redesigned onboarding")
        XCTAssertEqual(SmartWriter.improveBullet("responsible for the payroll team"), "Led the payroll team")
        XCTAssertEqual(SmartWriter.improveBullet("tasked with leading a team of 4"), "Led a team of 4")
        XCTAssertEqual(SmartWriter.improveBullet("in charge of planning events"), "Planned events")
        XCTAssertEqual(SmartWriter.improveBullet("worked on the iOS app"), "Delivered the iOS app")
        XCTAssertEqual(SmartWriter.improveBullet("- I helped launch checkout"), "Helped launch checkout")
        XCTAssertEqual(SmartWriter.improveBullet("Was responsible for budgets"), "Led budgets")
    }

    func testPastTense() {
        XCTAssertEqual(SmartWriter.pastTense(ofGerund: "creating"), "created")
        XCTAssertEqual(SmartWriter.pastTense(ofGerund: "shipping"), "shipped")
        XCTAssertEqual(SmartWriter.pastTense(ofGerund: "building"), "built")
        XCTAssertNil(SmartWriter.pastTense(ofGerund: "thing"))
        XCTAssertNil(SmartWriter.pastTense(ofGerund: "budgets"))
    }

    func testRewritesUseRealWords() {
        XCTAssertEqual(SmartWriter.improveBullet("responsible for identifying risks"), "Identified risks")
        XCTAssertEqual(SmartWriter.improveBullet("responsible for finding suppliers"), "Found suppliers")
        XCTAssertEqual(SmartWriter.improveBullet("responsible for rebuilding the website"), "Rebuilt the website")
        XCTAssertEqual(SmartWriter.improveBullet("responsible for deploying updates"), "Deployed updates")
        XCTAssertEqual(SmartWriter.improveBullet("responsible for spring cleaning"), "Led spring cleaning")
        XCTAssertEqual(SmartWriter.improveBullet("responsible for marketing"), "Led marketing")
        XCTAssertEqual(SmartWriter.improveBullet("responsible for hiring and training staff"), "Hired and trained staff")
        XCTAssertEqual(SmartWriter.improveBullet("responsible for planning and budgets"), "Led planning and budgets")
        XCTAssertEqual(SmartWriter.improveBullet("made sure all orders shipped"), "Made sure all orders shipped")
        XCTAssertEqual(SmartWriter.improveBullet("made a new menu"), "Built a new menu")
    }

    func testBadModelAnswersAreRefused() {
        XCTAssertTrue(SmartWriter.looksLikeRefusal("I\u{2019}m sorry, but I can\u{2019}t help with that."))
        XCTAssertFalse(SmartWriter.looksLikeRefusal("Dear Hiring Manager,"))
        XCTAssertTrue(SmartWriter.isUsableBullet("Led the team", original: "led team"))
        XCTAssertFalse(SmartWriter.isUsableBullet("Led the team\nRan the shop", original: "led team"))
        XCTAssertFalse(SmartWriter.isUsableBullet(String(repeating: "a", count: 301), original: "led team"))
    }

    func testStrongBulletIsOnlyTidied() {
        XCTAssertEqual(SmartWriter.improveBullet("  Shipped  v2 to 1M users.  "), "Shipped v2 to 1M users")
    }

    func testNeverInventsNumbers() {
        let out = SmartWriter.improveBullet("responsible for onboarding")
        XCTAssertFalse(out.contains(where: \.isNumber))
    }

    func testEmptyBulletUnchanged() {
        XCTAssertEqual(SmartWriter.improveBullet("   "), "   ")
    }

    func testMetricHint() {
        XCTAssertTrue(SmartWriter.lacksMetric("Led the redesign"))
        XCTAssertFalse(SmartWriter.lacksMetric("Cut costs 20%"))
    }

    func testSummaryUsesFactsOnly() {
        var r = Resume.example
        r.summary = ""
        let s = SmartWriter.summary(for: r)
        XCTAssertTrue(s.hasPrefix("Product Designer with"))
        XCTAssertTrue(s.contains("Figma"))
        XCTAssertTrue(s.contains("Brightline Health"))
    }

    func testSummaryWithEmptyResume() {
        XCTAssertTrue(SmartWriter.summary(for: Resume()).hasPrefix("Professional."))
    }

    func testCoverLetterMentionsMatchingSkillsAndCompany() {
        let jd = "We need someone strong in Figma and accessibility to lead our design system."
        let letter = SmartWriter.coverLetter(resume: .example, company: "Acme", role: "Lead Designer", jobDescription: jd)
        XCTAssertTrue(letter.contains("Dear Hiring Manager,"))
        XCTAssertTrue(letter.contains("Lead Designer role at Acme"))
        XCTAssertTrue(letter.contains("Figma"))
        XCTAssertTrue(letter.contains("Accessibility"))
        XCTAssertTrue(letter.hasSuffix("Sincerely,\nJordan Lee"))
        XCTAssertEqual(SmartWriter.matchingSkills(resume: .example, jobDescription: jd), ["Figma", "Accessibility"])
    }

    func testListJoin() {
        XCTAssertEqual(SmartWriter.listJoin([]), "")
        XCTAssertEqual(SmartWriter.listJoin(["A"]), "A")
        XCTAssertEqual(SmartWriter.listJoin(["A", "B"]), "A and B")
        XCTAssertEqual(SmartWriter.listJoin(["A", "B", "C"]), "A, B, and C")
    }
}

final class ResumeModelTests: XCTestCase {
    func testYearsOfExperience() {
        let now = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 6, day: 1))!
        XCTAssertEqual(Resume.example.yearsOfExperience(now: now), 8)
        XCTAssertEqual(Resume().yearsOfExperience(now: now), 0)

        func years(_ jobs: [(String, String)]) -> Int {
            var r = Resume()
            r.experiences = jobs.map { Experience(start: $0.0, end: $0.1) }
            return r.yearsOfExperience(now: now)
        }
        XCTAssertEqual(years([("2005", "2008")]), 3, "An old job doesn't count until today")
        XCTAssertEqual(years([("2020", "Present"), ("2005", "2008")]), 9)
        XCTAssertEqual(years([("2010", "2016"), ("2012", "2014"), ("2015", "2018")]), 8, "Jobs at the same time count once")
        XCTAssertEqual(years([("2022", ""), ("", "2020"), ("2024", "2019")]), 4)
    }

    func testSummaryNeedsFacts() {
        XCTAssertFalse(Resume().hasSummaryFacts)
        XCTAssertTrue(Resume.example.hasSummaryFacts)
        var r = Resume()
        r.skills = ["SQL"]
        XCTAssertTrue(r.hasSummaryFacts)
    }

    func testYearParsing() {
        XCTAssertEqual(Resume.year(in: "Mar 2021"), 2021)
        XCTAssertNil(Resume.year(in: "Present"))
        XCTAssertNil(Resume.year(in: "12"))
    }

    func testTemplatesProFlags() {
        XCTAssertFalse(TemplateID.classic.isPro)
        XCTAssertTrue(TemplateID.modern.isPro)
        XCTAssertTrue(TemplateID.minimal.isPro)
    }
}

final class ResumeSectionTests: XCTestCase {
    func testEmptyResumeHasNothingComplete() {
        XCTAssertEqual(Resume().completedSections, 0)
        XCTAssertEqual(Resume().nextSection, .contact)
    }

    func testExampleOnlyMissesSummary() {
        var r = Resume.example
        XCTAssertEqual(r.completedSections, 4)
        XCTAssertEqual(r.nextSection, .summary)
        r.summary = "Designer."
        XCTAssertEqual(r.completedSections, 5)
        XCTAssertNil(r.nextSection)
    }

    func testBlankEntriesDoNotCount() {
        var r = Resume()
        r.fullName = "   "
        r.experiences = [Experience()]
        r.education = [Education()]
        r.summary = "\n "
        XCTAssertEqual(r.completedSections, 0)
        XCTAssertEqual(ResumeSection.contact.missing(in: r), "Add your name")
        XCTAssertEqual(r.displayName, "My Resume")
        r.experiences = [Experience(role: "Cook", company: "Cafe", bullets: ["Ran the grill"])]
        XCTAssertTrue(ResumeSection.experience.isComplete(in: r))
    }

    func testStepOrder() {
        XCTAssertNil(ResumeSection.contact.previous)
        XCTAssertEqual(ResumeSection.contact.next, .experience)
        XCTAssertNil(ResumeSection.summary.next)
        XCTAssertEqual(ResumeSection.summary.number, ResumeSection.allCases.count)
    }

    func testSkillsParsing() {
        XCTAssertEqual(Resume.skills(from: " Figma, ,SQL,\n User Research "), ["Figma", "SQL", "User Research"])
        XCTAssertEqual(Resume.skills(from: "Figma\nSQL\n"), ["Figma", "SQL"])
        XCTAssertEqual(Resume.skills(from: ""), [])
    }

    func testMoveEntryStopsAtTheEnds() {
        var items = [Education(school: "A"), Education(school: "B")]
        let a = items[0].id
        items.moveEntry(a, by: -1)
        XCTAssertEqual(items.map(\.school), ["A", "B"])
        items.moveEntry(a, by: 1)
        XCTAssertEqual(items.map(\.school), ["B", "A"])
        items.moveEntry(a, by: 1)
        XCTAssertEqual(items.map(\.school), ["B", "A"])
    }
}

@MainActor
final class ResumeStoreTests: XCTestCase {
    private var url: URL!

    override func setUp() async throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("store-\(UUID().uuidString).json")
    }

    func testCreateUpdateDeletePersist() {
        let store = ResumeStore(fileURL: url)
        XCTAssertTrue(store.canCreate(isPro: false))
        var r = store.create(.example)
        XCTAssertFalse(store.canCreate(isPro: false), "Free plan allows one resume")
        XCTAssertTrue(store.canCreate(isPro: true))
        r.title = "Staff Designer"
        store.update(r)

        let reloaded = ResumeStore(fileURL: url)
        XCTAssertEqual(reloaded.resumes.count, 1)
        XCTAssertEqual(reloaded.resumes.first?.title, "Staff Designer")

        reloaded.delete(r.id)
        XCTAssertTrue(ResumeStore(fileURL: url).resumes.isEmpty)
    }

    /// A file that can't be read (yet) must survive new resumes.
    func testLockedAndUnreadableFilesAreKept() throws {
        let old = ResumeStore(fileURL: url).create(.example)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path)
        let store = ResumeStore(fileURL: url)
        XCTAssertTrue(store.resumes.isEmpty)
        let new = store.create(Resume())
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        store.catchUp()
        XCTAssertEqual(store.resumes.map(\.id), [new.id, old.id])
        XCTAssertEqual(ResumeStore(fileURL: url).resumes.count, 2)

        try Data("not json".utf8).write(to: url)
        XCTAssertTrue(ResumeStore(fileURL: url).resumes.isEmpty)
        let folder = url.deletingLastPathComponent()
        let name = url.deletingPathExtension().lastPathComponent + "-unreadable-"
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: folder.path).contains { $0.hasPrefix(name) })
    }

    func testRecentAndSetTemplate() {
        let store = ResumeStore(fileURL: url)
        let first = store.create(.example)
        let second = store.create(Resume())
        XCTAssertEqual(store.recent.first?.id, second.id)
        store.setTemplate(.minimal, for: first.id)
        XCTAssertEqual(store.resume(first.id)?.template, .minimal)
        XCTAssertEqual(store.recent.first?.id, first.id, "The last edited resume is the current one")
    }
}

final class AIUsageTests: XCTestCase {
    func testFreeLimitAndPro() {
        let defaults = UserDefaults(suiteName: "AIUsageTests")!
        defaults.removePersistentDomain(forName: "AIUsageTests")
        let usage = AIUsage(defaults: defaults)
        for _ in 0..<AIUsage.freeLimit { XCTAssertTrue(usage.canUse(isPro: false)); usage.record(isPro: false) }
        XCTAssertFalse(usage.canUse(isPro: false))
        XCTAssertTrue(usage.canUse(isPro: true))
        usage.record(isPro: true)
        XCTAssertEqual(usage.used, AIUsage.freeLimit, "Pro usage is not counted")
    }
}

@MainActor
final class PDFExporterTests: XCTestCase {
    /// Resume scanners read all text in the file, also what is drawn outside the page or hidden by a clip.
    @MainActor
    func testEveryLineIsInTheFileOnce() throws {
        let text = (1...60).map { "Paragraph word\($0)x of this letter." }.joined(separator: "\n\n")
        let url = try XCTUnwrap(PDFExporter.letterPDF(name: "Jordan Lee", contact: "a@b.c", text: text, watermark: false))
        let document = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertGreaterThan(document.pageCount, 1)
        let all = (0..<document.pageCount).compactMap { document.page(at: $0)?.string }.joined(separator: "\n")
        let wrong = (1...60).map { ($0, all.components(separatedBy: "word\($0)x").count - 1) }.filter { $0.1 != 1 }
        XCTAssertTrue(wrong.isEmpty, "Pages \(document.pageCount), paragraph and count: \(wrong.prefix(12))")
    }

    func testLastGap() {
        let rows = [true, true, true, false, true, false, false]
        XCTAssertEqual(PDFExporter.lastGap(in: rows, atLeast: 3), 2)
        XCTAssertEqual(PDFExporter.lastGap(in: rows, atLeast: 1), 4)
        XCTAssertNil(PDFExporter.lastGap(in: rows, atLeast: 4))
        XCTAssertNil(PDFExporter.lastGap(in: [], atLeast: 1))
    }

    /// Black lines, 10 pt high with 5 pt between them, stand in for text.
    func testPagesBreakBetweenLines() {
        let height: CGFloat = 1_800
        let lines = stride(from: CGFloat(40), to: height - 50, by: 15).map { $0..<($0 + 10) }
        let slices = PDFExporter.pageSlices(height: height) { ctx in
            ctx.setFillColor(gray: 0, alpha: 1)
            for line in lines {
                ctx.fill(CGRect(x: 40, y: height - line.upperBound, width: 200, height: 10))
            }
        }
        XCTAssertEqual(slices.count, 3)
        XCTAssertEqual(slices.first?.lowerBound, 0)
        for (page, slice) in slices.enumerated() {
            let room = pageHeight - (page == 0 ? 1 : 2) * PDFExporter.margin
            XCTAssertLessThanOrEqual(slice.upperBound - slice.lowerBound, room)
            if page > 0 { XCTAssertEqual(slice.lowerBound, slices[page - 1].upperBound) }
        }
        for line in lines {
            XCTAssertTrue(slices.contains { $0.lowerBound <= line.lowerBound && line.upperBound <= $0.upperBound }, "\(line) is cut")
        }
    }

    func testLongDocumentsHaveMarginsOnEveryPage() throws {
        var r = Resume.example
        r.experiences[0].bullets = (1...70).map { "Bullet \($0) about a project with a long enough description to fill most of the line" }
        r.skills = (1...60).map { "Skill \($0)" }
        for t in TemplateID.allCases {
            r.template = t
            let url = try XCTUnwrap(PDFExporter.resumePDF(r, watermark: false))
            try checkMargins(url, "\(t)")
            XCTAssertEqual(PDFDocument(url: url)?.pageCount, PDFExporter.pageCount(of: r))
        }
        let text = (1...90).map { "Line \($0) of a long letter." }.joined(separator: "\n")
        try checkMargins(try XCTUnwrap(PDFExporter.letterPDF(name: "Jordan Lee", contact: "a@b.c", text: text, watermark: false)), "letter")
    }

    func testShortDocumentsHaveOnePage() throws {
        XCTAssertEqual(PDFExporter.pageCount(of: .example), 1)
        let url = try XCTUnwrap(PDFExporter.resumePDF(.example, watermark: true))
        XCTAssertEqual(PDFDocument(url: url)?.pageCount, 1)
    }

    private func checkMargins(_ url: URL, _ name: String) throws {
        let document = try XCTUnwrap(PDFDocument(url: url))
        XCTAssertGreaterThan(document.pageCount, 1, name)
        for i in 0..<document.pageCount {
            let page = try XCTUnwrap(document.page(at: i)?.pageRef)
            let rows = PDFExporter.blankRows(top: 0, length: pageHeight, height: pageHeight) { $0.drawPDFPage(page) }
            XCTAssertTrue(rows.contains(false), "\(name) page \(i + 1) is empty")
            // Two rows of pixels per point.
            XCTAssertFalse(rows.prefix(44).contains(false), "\(name) page \(i + 1) has no top margin")
            XCTAssertFalse(rows.suffix(76).contains(false), "\(name) page \(i + 1) has no bottom margin")
        }
    }

    func testResumePDFIsCreatedForEveryTemplate() throws {
        for t in TemplateID.allCases {
            var r = Resume.example
            r.template = t
            let url = try XCTUnwrap(PDFExporter.resumePDF(r, watermark: true))
            let data = try Data(contentsOf: url)
            XCTAssertGreaterThan(data.count, 2_000, "\(t) PDF looks empty")
            XCTAssertEqual(String(decoding: data.prefix(5), as: UTF8.self), "%PDF-")
        }
    }

    func testLetterPDF() throws {
        let url = try XCTUnwrap(PDFExporter.letterPDF(name: "Jordan Lee", contact: "a@b.c", text: "Dear Hiring Manager,", watermark: false))
        XCTAssertGreaterThan(try Data(contentsOf: url).count, 1_000)
    }
}
