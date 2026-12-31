import Foundation
import UIKit

/// Launch arguments used by the tests, handled in one place.
enum LaunchSetup {
    private static let arguments = ProcessInfo.processInfo.arguments

    /// Wipes all stored files and settings before the app starts.
    static let resetData = arguments.contains("-resetData")
    /// Puts invented sample documents into the app's folder and the recent list.
    static let sampleData = arguments.contains("-sampleData")
    /// The simulator has no camera: the shutter and the "Camera" button deliver a generated page instead.
    static let sampleScan = arguments.contains("-sampleScan")
    /// Shows the app's own file list in place of the system Files picker and save screen. The signature pad then
    /// imports an invented photo in place of one from the photo library.
    static let mockPicker = arguments.contains("-mockPicker")

    /// Imports the real-format test documents that CI puts into the app bundle (folder `RealDocs`).
    static let realDocs = arguments.contains("-realDocs")

    /// How long the splash screen stays: 1.8 seconds, as on Android. `-splashSeconds <n>` holds it longer, so a
    /// UI test on a slow machine can still see it.
    static var splashSeconds: Double {
        if let index = arguments.firstIndex(of: "-splashSeconds"), index + 1 < arguments.count,
           let seconds = Double(arguments[index + 1]), seconds > 0 {
            return seconds
        }
        return 1.8
    }

    /// `-startScreen <name>`: opens a screen that no button leads to today (the paywall and the sample screens
    /// of the first draft), for screenshots.
    static var startScreen: String? {
        guard let index = arguments.firstIndex(of: "-startScreen"), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    /// Files to import at launch (paths, one per line), set by the UI tests in `QA_FILES`.
    static var qaFiles: [String] {
        let raw: String = ProcessInfo.processInfo.environment["QA_FILES"] ?? ""
        return raw.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Runs once before the first screen is built.
    @MainActor
    static func prepare() {
        if resetData { wipe() }
        if sampleData { SampleFiles.install(recents: RecentFilesStore()) }
        if realDocs { importRealDocs() }
        let store = RecentFilesStore()
        var stamp = Clock.nowMs()
        for path in qaFiles {
            guard let url = try? FileStore.importFile(from: URL(fileURLWithPath: path)) else { continue }
            stamp += 1
            store.record(url: url, name: url.lastPathComponent, format: DocFormat.fromName(url.lastPathComponent), now: stamp)
        }
    }

    static let pictureExtensions: [String] = ["jpg", "jpeg", "png", "webp", "gif", "bmp", "tiff", "tif", "heic"]

    /// The test documents in the app bundle: in a `RealDocs` folder, or loose among the resources.
    static func realDocFiles() -> [URL] {
        let files = FileManager.default
        var found: [URL] = []
        if let folder = Bundle.main.resourceURL?.appendingPathComponent("RealDocs", isDirectory: true),
           let inside = try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
            found = inside
        }
        if found.isEmpty, let root = Bundle.main.resourceURL, let loose = try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            // The app's own icon pictures lie here too.
            found = loose.filter { !$0.lastPathComponent.hasPrefix("AppIcon") }
        }
        let accepted = found.filter { url in
            let ext = url.pathExtension.lowercased()
            return DocFormat.fromName(url.lastPathComponent) != .unknown || pictureExtensions.contains(ext)
        }
        return accepted.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// Copies every test document the app accepts into the app's folder, with the code the Files picker uses.
    /// Does nothing when the bundle has none.
    static func importRealDocs() {
        for url in realDocFiles() {
            _ = try? FileStore.importFile(from: url)
        }
    }

    /// Removes every stored file and setting.
    @MainActor
    static func wipe() {
        let files = FileManager.default
        for name in AppPaths.folderNames {
            try? files.removeItem(at: AppPaths.root.appendingPathComponent(name, isDirectory: true))
        }
        try? files.removeItem(at: files.temporaryDirectory.appendingPathComponent("AllDocReader", isDirectory: true))
        let defaults = UserDefaults.standard
        for key in defaults.dictionaryRepresentation().keys {
            if key.hasPrefix(BookmarkStore.prefix) || key == RecentFilesStore.key || key == L10n.prefsKey || key == Subscription.key || key == Subscription.introKey {
                defaults.removeObject(forKey: key)
            }
        }
        L10n.savedTag = ""
        Subscription.shared.reload()
    }
}

/// Invented sample documents with the names of the Android sample list, one real file per kind.
enum SampleFiles {
    /// Writes the files into `Opened` and puts them into the recent list, the first one newest.
    @MainActor
    static func install(recents: RecentFilesStore) {
        let folder = AppPaths.openedDir
        let now = Clock.nowMs()
        let minute: Int64 = 60_000
        let made: [(name: String, data: Data)] = [
            (name: "Welcome — Read me first.docx", data: welcomeDocx()),
            (name: "Marketing Plan 2026.docx", data: marketingDocx()),
            (name: "B2B Project Proposal.pdf", data: proposalPDF()),
            (name: "Tenancy Contract.pdf", data: tenancyPDF()),
            (name: "Monthly Budget.xlsx", data: budgetXlsx()),
            (name: "Sales Report Q1.xlsx", data: salesXlsx()),
            (name: "Pitch Deck.pptx", data: pitchDeck()),
            (name: "Meeting Notes.txt", data: Data(meetingNotes.utf8)),
        ]
        // Recorded oldest first, so the first sample ends on top.
        for (index, file) in made.enumerated().reversed() {
            let url = folder.appendingPathComponent(file.name)
            do { try file.data.write(to: url, options: .atomic) } catch { continue }
            let age: Int64 = Int64(index) * 45 * minute
            recents.record(url: url, name: file.name, format: DocFormat.fromName(file.name), now: now - age)
        }
    }

    static func welcomeDocx() -> Data {
        var items: [DocxBuilder.Item] = [.paragraph(SampleData.welcomeDocTitle, bold: true, italic: false, heading: 1)]
        for text in SampleData.welcomeDocParagraphs { items.append(DocxBuilder.text(text)) }
        return DocxBuilder.build(items)
    }

    static func marketingDocx() -> Data {
        DocxBuilder.build([
            .paragraph("Marketing Plan 2026", bold: true, italic: false, heading: 1),
            DocxBuilder.text("This plan sets out how the workshop will find new customers during the coming year."),
            .paragraph("Goals", bold: true, italic: false, heading: 2),
            DocxBuilder.text("Grow the mailing list to two thousand readers and run four open days."),
            .paragraph("Budget", bold: true, italic: false, heading: 2),
            .table([["Channel", "Quarter", "Amount"], ["Newsletter", "Q1", "400"], ["Open days", "Q2", "1200"], ["Posters", "Q3", "250"]]),
            .paragraph("Numbers are estimates and will be reviewed every quarter.", bold: false, italic: true, heading: 0),
        ])
    }

    static let meetingNotes = [
        "Meeting notes",
        "",
        "Present: the workshop team and two guests from the market stall.",
        "",
        "Decisions",
        "The open day moves to the first Saturday of June.",
        "The price list is printed again with the new shelf sizes.",
        "",
        "Next meeting: in two weeks, same room.",
    ].joined(separator: "\n")

    /// A text PDF with one block of lines per page.
    static func textPDF(pages: [[String]]) -> Data {
        let rect = CGRect(x: 0, y: 0, width: 612, height: 792)
        return UIGraphicsPDFRenderer(bounds: rect).pdfData { context in
            for lines in pages {
                context.beginPage()
                var y: CGFloat = 72
                for (index, line) in lines.enumerated() {
                    let size: CGFloat = index == 0 ? 24 : 13
                    let font = index == 0 ? UIFont.boldSystemFont(ofSize: size) : UIFont.systemFont(ofSize: size)
                    let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.black]
                    let box = CGRect(x: 72, y: y, width: rect.width - 144, height: 80)
                    (line as NSString).draw(in: box, withAttributes: attributes)
                    y += index == 0 ? 48 : 36
                }
            }
        }
    }

    static func proposalPDF() -> Data {
        textPDF(pages: [
            ["PROJECT PROPOSAL",
             "Our vision is to simplify how users interact with documents by offering free viewing and editing across all formats.",
             "This proposal describes the scope, the timeline and the cost of the first release."],
            ["Scope and timeline",
             "Phase one covers reading Word, Excel, PowerPoint and PDF files on the phone.",
             "Phase two adds editing, signatures and the scanner. Each phase takes about eight weeks."],
            ["Approval & Agreement",
             "Once both parties have agreed and signed, this contract becomes legally binding.",
             "Signature of the client: ______________________"],
        ])
    }

    static func tenancyPDF() -> Data {
        textPDF(pages: [
            ["TENANCY CONTRACT",
             "Rental Basis",
             "Monthly rent payable in advance.",
             "First rent due on the commencement day.",
             "The tenant agrees to pay monthly rent by banker's standing order.",
             "The rent stays fixed for the full term."],
        ])
    }

    static func budgetXlsx() -> Data {
        var rows: [[XlsxBuilder.Cell]] = [SampleData.sampleSheetHeader.map { XlsxBuilder.Cell.text($0) }]
        // Item, quantity, price and a formula for the total of each line.
        let lines: [(item: String, qty: Double, price: Double)] = [
            (item: "Rent", qty: 1, price: 1200), (item: "Groceries", qty: 4, price: 75),
            (item: "Internet", qty: 1, price: 40), (item: "Transport", qty: 20, price: 3),
        ]
        for (index, line) in lines.enumerated() {
            let row = index + 2
            rows.append([.text(line.item), .number(line.qty), .number(line.price),
                         .formula("B\(row)*C\(row)", cached: line.qty * line.price)])
        }
        rows.append([.text("Total"), .empty, .empty, .formula("SUM(D2:D5)", cached: 1600)])
        return XlsxBuilder.build(sheets: [(name: "Budget", rows: rows)])
    }

    static func salesXlsx() -> Data {
        let first: [[XlsxBuilder.Cell]] = [
            [.text("Month"), .text("Units"), .text("Revenue")],
            [.text("January"), .number(120), .number(3600)],
            [.text("February"), .number(135), .number(4050)],
            [.text("March"), .number(150), .number(4500)],
            [.text("Quarter"), .formula("SUM(B2:B4)", cached: 405), .formula("SUM(C2:C4)", cached: 12150)],
        ]
        let second: [[XlsxBuilder.Cell]] = [
            [.text("Region"), .text("Share")],
            [.text("North"), .number(0.45)],
            [.text("South"), .number(0.55)],
        ]
        return XlsxBuilder.build(sheets: [(name: "Sales", rows: first), (name: "Regions", rows: second)])
    }

    static func pitchDeck() -> Data {
        PptxBuilder.build(slides: [
            (title: "Pitch Deck", body: ["A small workshop with a clear plan", "Spring 2026"]),
            (title: "The problem", body: ["Good shelves are hard to find", "Flat packs do not last"]),
            (title: "Our answer", body: ["Solid oak, made to measure", "Delivered within two weeks", "Repairs for life"]),
        ])
    }
}
