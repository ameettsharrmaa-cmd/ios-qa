import XCTest
import PDFKit
import UIKit
@testable import ScanlyAndroid

/// "Saved on the phone properly": after every save the file is where the store says, inside the app's folder,
/// not empty, opens again with the same content, and a fresh store reads the same list from the index file.
@MainActor
final class SavedOnPhoneTests: XCTestCase {
    private let store = TestSupport.store()

    /// A repository on the index file, as after an app start.
    private func open() -> DocRepository {
        DocRepository(db: DocDatabase(fileURL: store.databaseFile), store: store)
    }

    private func size(_ url: URL) -> Int {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.intValue ?? 0
    }

    private func inside(_ url: URL, _ folder: URL) -> Bool {
        url.standardizedFileURL.path.hasPrefix(folder.standardizedFileURL.path + "/")
    }

    func testTheAppKeepsItsFilesInDocuments() {
        let live = ImageStore()
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        XCTAssertEqual(live.root.standardizedFileURL.path, documents.standardizedFileURL.path)
        XCTAssertTrue(inside(live.databaseFile, documents))
        XCTAssertEqual(live.databaseFile.lastPathComponent, "scanly.json")
        XCTAssertTrue(inside(live.url(for: "docs/1/page_1_1.jpg"), documents))
        XCTAssertTrue(inside(live.signatureFile(), documents))
    }

    func testScannedPagesAreFilesAndAFreshStoreReadsTheSameList() throws {
        let first = open()
        let docId = first.createDocFromPictures(SampleContent.scanPages(), source: "camera", name: "Kept scan")
        first.setFavorite(docId: docId, favorite: true)
        let pages = first.pagesFor(docId)
        XCTAssertEqual(pages.count, 3)
        for page in pages {
            let file = first.fileURL(page)
            XCTAssertTrue(inside(file, store.root), page.filePath)
            XCTAssertGreaterThan(size(file), 1000, page.filePath)
            let image = try XCTUnwrap(UIImage(contentsOfFile: file.path))
            XCTAssertEqual(ImageFilters.pixelSize(of: image), CGSize(width: 800, height: 1100))
        }
        XCTAssertGreaterThan(size(store.databaseFile), 0, "the index file is written")

        // A new start: everything comes back from the index file.
        let second = open()
        XCTAssertEqual(second.observeDocs(query: "").map { $0.doc.name }, ["Kept scan"])
        XCTAssertEqual(second.observeDocs(query: "").first?.pageCount, 3)
        XCTAssertEqual(second.favorites().count, 1)
        XCTAssertEqual(second.pagesFor(docId), pages)
        XCTAssertEqual(try Data(contentsOf: second.fileURL(pages[0])), try Data(contentsOf: first.fileURL(pages[0])))
    }

    func testRenameAddPagesAndDeletesSurviveARestart() throws {
        let first = open()
        let keep = first.createDocFromPictures(SampleContent.importPages(), source: "gallery", name: "Keep")
        let drop = first.createDocFromPictures([SampleContent.invoicePage()], source: "gallery", name: "Drop")
        first.rename(docId: keep, name: "Kept and renamed")
        first.addPages(docId: keep, images: [SampleContent.invoicePage()])
        let gone = try XCTUnwrap(first.pagesFor(keep).first)
        let goneFile = first.fileURL(gone)
        first.deletePage(gone.id)
        let dropFolder = store.docDir(drop)
        first.deleteDoc(drop)

        let second = open()
        XCTAssertEqual(second.observeDocs(query: "").map { $0.doc.name }, ["Kept and renamed"])
        XCTAssertEqual(second.pagesFor(keep).count, 2)
        XCTAssertEqual(second.pagesFor(keep).map { $0.position }, [1, 2])
        XCTAssertNil(second.doc(drop))
        XCTAssertFalse(FileManager.default.fileExists(atPath: goneFile.path), "a deleted page's file is gone")
        XCTAssertFalse(FileManager.default.fileExists(atPath: dropFolder.path), "a deleted document's folder is gone")
        // New ids go on after the highest one: no clash with the deleted document.
        let next = second.createDocFromPictures([SampleContent.receiptPage()], source: "gallery")
        XCTAssertGreaterThan(next, drop)
    }

    func testFilterRotateAndSignatureAreWrittenToThePageFile() throws {
        let first = open()
        let docId = first.createDocFromPictures([SampleContent.invoicePage()], source: "camera")
        let page = try XCTUnwrap(first.pagesFor(docId).first)
        let file = first.fileURL(page)
        let before = try Data(contentsOf: file)

        ImageFilters.applyToFile(file, filter: .bwSharp)
        let filtered = try Data(contentsOf: file)
        XCTAssertNotEqual(filtered, before)
        XCTAssertEqual(Array(filtered.prefix(2)), [0xFF, 0xD8])

        ImageFilters.rotateFile(file, degrees: 90)
        first.touchPage(page.id)

        let signature = try XCTUnwrap(SignatureRenderer.render(
            strokes: [[CGPoint(x: 20, y: 40), CGPoint(x: 220, y: 40)]], canvas: CGSize(width: 240, height: 80)))
        try XCTUnwrap(signature.pngData()).write(to: store.signatureFile(), options: [.atomic])
        XCTAssertTrue(SignatureRenderer.applyToFile(page: file, signature: store.signatureFile(),
                                                    centerXNorm: 0.5, centerYNorm: 0.9, widthFraction: 0.4))

        // After a restart: the same page row, the edited picture, and the signature is still saved.
        let second = open()
        let again = try XCTUnwrap(second.pagesFor(docId).first)
        XCTAssertEqual(again.filePath, page.filePath)
        XCTAssertGreaterThanOrEqual(again.updatedAt, page.updatedAt)
        let image = try XCTUnwrap(UIImage(contentsOfFile: second.fileURL(again).path))
        XCTAssertEqual(ImageFilters.pixelSize(of: image), CGSize(width: 1100, height: 800), "the rotation was saved")
        XCTAssertLessThan(TestSupport.rgb(of: image, x: 550, y: 720)[0], 110, "the signature was saved into the page")
        XCTAssertTrue(second.store.hasSignature)
        XCTAssertTrue(inside(second.store.signatureFile(), store.root))
        XCTAssertGreaterThan(size(second.store.signatureFile()), 0)
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path)
        XCTAssertEqual(leftovers.count, 1, "no temporary files next to the page: \(leftovers)")
    }

    func testExportedPdfIsAFileWithContent() throws {
        let repo = open()
        let docId = repo.createDocFromPictures(SampleContent.scanPages(), source: "camera", name: "Export me")
        let files = repo.pagesFor(docId).map { repo.fileURL($0) }
        let out = try PdfService(store: store).exportDoc(imageFiles: files, baseName: "Export me")
        XCTAssertEqual(out.lastPathComponent, "Export me.pdf")
        XCTAssertTrue(inside(out, store.exportDir()))
        XCTAssertGreaterThan(size(out), 10_000)
        XCTAssertEqual(PDFDocument(url: out)?.pageCount, 3)
    }

    // MARK: Interrupted and failed saves

    func testAFailedPageSaveKeepsTheOldPage() throws {
        let path = store.newPagePath(7)
        XCTAssertTrue(store.writePage(SampleContent.invoicePage(), to: path))
        let before = try Data(contentsOf: store.url(for: path))
        XCTAssertFalse(store.writePage(Data("half a pict".utf8), to: path), "bytes that are no picture are refused")
        XCTAssertEqual(try Data(contentsOf: store.url(for: path)), before, "the old page is untouched")
        XCTAssertFalse(store.writePage(SampleContent.invoicePage(), to: "docs/no-such-folder/page.jpg"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.url(for: "docs/no-such-folder/page.jpg").path))
    }

    func testAFailedExportKeepsTheOldPdfAndLeavesNoHalfFiles() throws {
        let service = PdfService(store: store)
        let work = TestSupport.tempDir("export")
        let good = work.appendingPathComponent("good.jpg")
        try SampleContent.invoicePage().write(to: good)
        let out = try service.exportDoc(imageFiles: [good], baseName: "Report")
        let before = try Data(contentsOf: out)

        let broken = work.appendingPathComponent("broken.jpg")
        try Data("not a picture".utf8).write(to: broken)
        XCTAssertThrowsError(try service.exportDoc(imageFiles: [broken], baseName: "Report", watermarkText: "X", password: "p"))
        XCTAssertThrowsError(try service.exportDoc(imageFiles: [], baseName: "Report"))
        XCTAssertEqual(try Data(contentsOf: out), before, "the earlier export is still there, unchanged")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: store.exportDir().path), ["Report.pdf"])
    }

    func testFilterOnAMissingOrBrokenFileChangesNothing() throws {
        let work = TestSupport.tempDir("broken")
        let broken = work.appendingPathComponent("page.jpg")
        try Data("not a picture".utf8).write(to: broken)
        ImageFilters.applyToFile(broken, filter: .grayscale)
        ImageFilters.rotateFile(broken, degrees: 90)
        XCTAssertEqual(try Data(contentsOf: broken), Data("not a picture".utf8))
        let missing = work.appendingPathComponent("none.jpg")
        ImageFilters.applyToFile(missing, filter: .grayscale)
        XCTAssertFalse(FileManager.default.fileExists(atPath: missing.path))
    }

    func testADamagedIndexFileIsKeptAsideNotOverwritten() throws {
        let file = store.databaseFile
        let damaged = Data("{ \"docs\": [ half a fi".utf8)
        try damaged.write(to: file)
        let db = DocDatabase(fileURL: file)
        XCTAssertTrue(db.allDocs().isEmpty, "the app starts empty instead of crashing")
        db.insertDoc(ScanDoc(name: "New", createdAt: 1))
        let aside = file.appendingPathExtension("damaged")
        XCTAssertEqual(try Data(contentsOf: aside), damaged, "the unreadable file is kept next to the new one")
        XCTAssertEqual(DocDatabase(fileURL: file).allDocs().map { $0.name }, ["New"])
    }

    func testTheIndexFileIsAlwaysWholeJson() throws {
        let db = DocDatabase(fileURL: store.databaseFile)
        for number in 1...25 {
            let id = db.insertDoc(ScanDoc(name: "Doc \(number)", createdAt: Int64(number)))
            db.insertPages([ScanPage(docId: id, filePath: "docs/\(id)/p.jpg", position: 0, updatedAt: 1)])
            // After every single write the file on disk is complete and readable.
            let fresh = DocDatabase(fileURL: store.databaseFile)
            XCTAssertEqual(fresh.allDocs().count, number)
            XCTAssertEqual(fresh.pagesFor(docId: id).count, 1)
        }
        let names = try FileManager.default.contentsOfDirectory(atPath: store.root.path)
        XCTAssertEqual(names.filter { $0.hasPrefix("scanly") }, ["scanly.json"], "no temporary index files stay behind")
    }

    func testAnIndexThatCannotBeWrittenDoesNotCrash() {
        let nowhere = store.root.appendingPathComponent("no/such/folder/scanly.json")
        let db = DocDatabase(fileURL: nowhere)
        let id = db.insertDoc(ScanDoc(name: "Only in memory", createdAt: 1))
        XCTAssertEqual(db.doc(id)?.name, "Only in memory")
        XCTAssertFalse(FileManager.default.fileExists(atPath: nowhere.path))
    }

    // MARK: -realDocs

    func testRealDocsImportTakesPicturesOnlyAndDoesNothingWithoutTheFolder() throws {
        // No folder: nothing happens.
        let empty = TestSupport.tempDir("bundle")
        XCTAssertTrue(RealDocsImport.pictureFiles(inFolder: empty).isEmpty)
        let repo = open()
        XCTAssertTrue(RealDocsImport.run(into: repo, files: []).isEmpty)
        XCTAssertTrue(repo.observeDocs(query: "").isEmpty)

        // A RealDocs folder with two pictures, a PDF and a text file: two documents.
        let folder = empty.appendingPathComponent("RealDocs", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try SampleContent.receiptPage().write(to: folder.appendingPathComponent("B receipt.jpg"))
        try XCTUnwrap(TestSupport.solid(.orange, width: 40, height: 30).pngData()).write(to: folder.appendingPathComponent("A drawing.png"))
        try Data("%PDF-1.4".utf8).write(to: folder.appendingPathComponent("Some.pdf"))
        try Data("hello".utf8).write(to: folder.appendingPathComponent("Note.txt"))
        try Data("not a picture".utf8).write(to: folder.appendingPathComponent("C broken.jpg"))
        let files = RealDocsImport.pictureFiles(inFolder: empty)
        XCTAssertEqual(files.map { $0.lastPathComponent }, ["A drawing.png", "B receipt.jpg", "C broken.jpg"])

        XCTAssertEqual(RealDocsImport.run(into: repo, files: files), ["A drawing", "B receipt"], "a broken picture is skipped")
        let docs = repo.observeDocs(query: "")
        XCTAssertEqual(docs.map { $0.doc.name }, ["A drawing", "B receipt"])
        XCTAssertEqual(docs.map { $0.pageCount }, [1, 1])
        let page = try XCTUnwrap(repo.pagesFor(docs[0].doc.id).first)
        XCTAssertEqual(Array(try Data(contentsOf: repo.fileURL(page)).prefix(2)), [0xFF, 0xD8], "the PNG became a JPEG page")

        // Flat among other resources: app icon files are not taken.
        let flat = TestSupport.tempDir("flat")
        try SampleContent.receiptPage().write(to: flat.appendingPathComponent("Photo.jpg"))
        try SampleContent.receiptPage().write(to: flat.appendingPathComponent("AppIcon60x60@2x.png"))
        XCTAssertEqual(RealDocsImport.pictureFiles(inFolder: flat).map { $0.lastPathComponent }, ["Photo.jpg"])
    }

    /// The real pictures (CI only), imported the way `-realDocs` does it, then read again by a fresh store.
    func testRealPicturesAreSavedAndReadAgain() throws {
        let names = ["Chart.gif", "Drawing.png", "Fax.tiff", "Form page.jpg", "Old scan.bmp", "Small picture.webp",
                     "Tall photo.jpg", "Wide photo.jpg"]
        let sizes = [CGSize(width: 800, height: 600), CGSize(width: 1200, height: 1600), CGSize(width: 1000, height: 700),
                     CGSize(width: 1654, height: 2339), CGSize(width: 800, height: 600), CGSize(width: 640, height: 480),
                     CGSize(width: 3024, height: 4032), CGSize(width: 4032, height: 3024)]
        let files = try names.map { try TestSupport.realDoc($0) }
        let first = open()
        let made = RealDocsImport.run(into: first, files: files)
        XCTAssertEqual(made.count, 8)

        let second = open()
        let docs = second.observeDocs(query: "")
        XCTAssertEqual(docs.map { $0.doc.name }, names.map { ($0 as NSString).deletingPathExtension })
        for (index, item) in docs.enumerated() {
            XCTAssertEqual(item.pageCount, 1, names[index])
            let page = try XCTUnwrap(second.pagesFor(item.doc.id).first, names[index])
            let file = second.fileURL(page)
            XCTAssertTrue(inside(file, store.root), names[index])
            XCTAssertGreaterThan(size(file), 1000, names[index])
            let image = try XCTUnwrap(UIImage(contentsOfFile: file.path), names[index])
            XCTAssertEqual(ImageFilters.pixelSize(of: image), sizes[index], names[index])
        }
    }
}
