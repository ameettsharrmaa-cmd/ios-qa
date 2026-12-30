import XCTest
import PDFKit
import UIKit
import CoreImage
@testable import ScanlyAndroid

/// Every feature run end to end on the real files (CI only, `ScanlyAndroidTests/RealDocs`), through the same
/// service calls the screens make, with the RESULT FILE of each step attached under a plain numbered name.
/// CI exports the attachments, so the owner can open what the app really produces.
/// Skips cleanly when the real files are not in the test bundle.
final class FeatureOutputsTests: XCTestCase {

    private struct Output {
        let name: String
        let ok: Bool
        let bytes: Int
        let note: String
    }

    private var outputs: [Output] = []

    private static let photos = ["Tall photo.jpg", "Wide photo.jpg"]
    private static let documentPictures = ["Form page.jpg", "Tall photo.jpg", "Wide photo.jpg", "Drawing.png"]
    private static let eightFormats = ["Chart.gif", "Drawing.png", "Fax.tiff", "Form page.jpg", "Old scan.bmp",
                                       "Small picture.webp", "Tall photo.jpg", "Wide photo.jpg"]
    private static let jpegType = "public.jpeg"
    private static let pdfType = "com.adobe.pdf"
    private static let pngType = "public.png"
    /// Larger files are listed in the summary but not kept: the test report has to stay small.
    private static let attachLimit = 25_000_000

    // MARK: The test

    @MainActor
    func testEveryFeatureWritesItsOutput() async throws {
        // Without the real files there is nothing to show: skip, do not fail.
        _ = try TestSupport.realDoc(Self.photos[0])
        continueAfterFailure = true
        let store = TestSupport.store()
        let repo = DocRepository(db: DocDatabase(), store: store)
        let service = PdfService(store: store)

        try scanAndFilters(repo: repo, store: store)
        let documentFiles: [URL] = try documentPdfAndJpgs(repo: repo, service: service)
        try signature(repo: repo, store: store, service: service)
        try watermarkAndPassword(files: documentFiles, service: service)
        try await ocr()
        qrCode()
        try importEightFormats(repo: repo, service: service)

        let downloads: [URL] = Self.downloadFiles()
        let dlPictures: [URL] = downloads.filter { ["jpg", "jpeg", "png"].contains($0.pathExtension.lowercased()) }
        let dlPdfs: [URL] = downloads.filter { $0.pathExtension.lowercased() == "pdf" }
        downloadPictures(dlPictures, repo: repo, store: store, service: service)
        await downloadPdfs(dlPdfs)

        summary(dlPictures: dlPictures.count, dlPdfs: dlPdfs.count)
    }

    // MARK: 01 Scan, filters, rotate

    /// A real photo becomes a page the way "Import images" makes one; every filter and the rotation are
    /// applied with the calls of the page editor. Each filter starts from the untouched page.
    @MainActor
    private func scanAndFilters(repo: DocRepository, store: ImageStore) throws {
        for (index, name) in Self.photos.enumerated() {
            let title: String = (name as NSString).deletingPathExtension
            let raw = try Data(contentsOf: try TestSupport.realDoc(name))
            let source = try XCTUnwrap(UIImage(data: raw), name)
            let sourceSize = ImageFilters.pixelSize(of: source)
            let prepared = try XCTUnwrap(PictureImport.prepared(raw), "\(name) is a picture")
            let docId = repo.createDocFromPictures([prepared], source: "gallery", name: title)
            let page = try XCTUnwrap(repo.pagesFor(docId).first, name)
            let pageFile: URL = repo.fileURL(page)

            for filter in ScanFilter.allCases {
                let work: URL = try Self.workCopy(pageFile, as: "filter-\(index)-\(filter.rawValue).jpg")
                ImageFilters.applyToFile(work, filter: filter)
                let data: Data = (try? Data(contentsOf: work)) ?? Data()
                let image: UIImage? = UIImage(data: data)
                let size: CGSize = image.map { ImageFilters.pixelSize(of: $0) } ?? .zero
                var ok: Bool = Self.isJpeg(data) && Self.near(size, sourceSize)
                var note = "\(Int(size.width)) x \(Int(size.height))"
                if let image, filter == .grayscale || filter == .bwSharp || filter == .bwClean {
                    let pixel = Self.pixel(of: image, x: Int(size.width / 2), y: Int(size.height / 3))
                    let grey: Bool = abs(pixel[0] - pixel[1]) <= 12 && abs(pixel[1] - pixel[2]) <= 12
                    ok = ok && grey
                    note += grey ? ", grey" : ", NOT grey \(pixel)"
                }
                keep("01 scan - \(title) - \(Self.plain(filter)).jpg", data: data, type: Self.jpegType, ok: ok, note: note)
            }

            if index == 0 {
                let work: URL = try Self.workCopy(pageFile, as: "rotated-\(index).jpg")
                ImageFilters.rotateFile(work, degrees: 90)
                let data: Data = (try? Data(contentsOf: work)) ?? Data()
                let size: CGSize = UIImage(data: data).map { ImageFilters.pixelSize(of: $0) } ?? .zero
                let swapped: Bool = abs(size.width - sourceSize.height) <= 1 && abs(size.height - sourceSize.width) <= 1
                keep("01 scan - \(title) - rotated.jpg", data: data, type: Self.jpegType, ok: Self.isJpeg(data) && swapped,
                     note: "\(Int(sourceSize.width)) x \(Int(sourceSize.height)) -> \(Int(size.width)) x \(Int(size.height))")
            }
        }
        // The app has no crop tool of its own: the system document camera crops while scanning.
        keepText("01 scan - cropped - not available.txt",
                 "The app has no crop function to run here. Cropping is done by Apple's document camera (VisionKit) "
                 + "while scanning, which needs a real iPhone camera. Filters and rotation are the app's own code and are attached.",
                 ok: true, note: "no crop code in the app")
    }

    // MARK: 02 + 03 Document as PDF and as JPGs

    /// Returns the page files of the four-page document.
    @MainActor
    private func documentPdfAndJpgs(repo: DocRepository, service: PdfService) throws -> [URL] {
        var datas: [Data] = []
        var sizes: [CGSize] = []
        for name in Self.documentPictures {
            let raw = try Data(contentsOf: try TestSupport.realDoc(name))
            sizes.append(ImageFilters.pixelSize(of: try XCTUnwrap(UIImage(data: raw), name)))
            datas.append(try XCTUnwrap(PictureImport.prepared(raw), name))
        }
        let docId = repo.createDocFromPictures(datas, source: "gallery", name: "Real document")
        let files: [URL] = repo.pagesFor(docId).map { repo.fileURL($0) }
        XCTAssertEqual(files.count, Self.documentPictures.count)

        // Share PDF, as the document screen calls it.
        let out = try service.exportDoc(imageFiles: files, baseName: "02 document - 4 pages")
        let check = Self.checkPdf(out, pages: files.count, sizes: sizes, password: nil)
        keep("02 document - 4 pages.pdf", at: out, type: Self.pdfType, ok: check.ok, note: check.note)

        // Share JPG: the app hands the page files themselves to the share sheet.
        let request = ShareUtils.imagesRequest(files)
        XCTAssertEqual(request?.items.count, files.count, "Share JPG shares one file for each page")
        for (index, file) in files.enumerated() {
            let data: Data = (try? Data(contentsOf: file)) ?? Data()
            let size: CGSize = UIImage(data: data).map { ImageFilters.pixelSize(of: $0) } ?? .zero
            keep("03 document - page \(index + 1).jpg", data: data, type: Self.jpegType,
                 ok: Self.isJpeg(data) && Self.near(size, sizes[index]) && request != nil,
                 note: "\(Self.documentPictures[index]), \(Int(size.width)) x \(Int(size.height))")
        }
        return files
    }

    // MARK: 04 Signature

    /// Strokes like a finger makes them on the pad, saved as the pad saves them, placed as the page editor places them.
    @MainActor
    private func signature(repo: DocRepository, store: ImageStore, service: PdfService) throws {
        let made: Bool = Self.saveSignature(store: store)
        let signatureData: Data = (try? Data(contentsOf: store.signatureFile())) ?? Data()
        let signatureImage: UIImage? = UIImage(data: signatureData)
        keep("04 signature.png", data: signatureData, type: Self.pngType, ok: made && signatureImage != nil && store.hasSignature,
             note: signatureImage.map { "\(Int(ImageFilters.pixelSize(of: $0).width)) x \(Int(ImageFilters.pixelSize(of: $0).height)), cut to the ink" } ?? "not written")

        // A second copy of the document, so the unsigned outputs above stay as they are.
        var datas: [Data] = []
        for name in Self.documentPictures {
            datas.append(try XCTUnwrap(PictureImport.prepared(try Data(contentsOf: try TestSupport.realDoc(name))), name))
        }
        let docId = repo.createDocFromPictures(datas, source: "gallery", name: "Signed document")
        let pages = repo.pagesFor(docId)
        let files: [URL] = pages.map { repo.fileURL($0) }
        let pageFile: URL = files[0]
        let before = try XCTUnwrap(UIImage(contentsOfFile: pageFile.path))
        let pageSize = ImageFilters.pixelSize(of: before)

        let spot = try XCTUnwrap(Self.placement(pageSize: pageSize, offset: CGSize(width: 30, height: 110), scale: 1.2))
        let applied: Bool = SignatureRenderer.applyToFile(page: pageFile, signature: store.signatureFile(),
                                                          centerXNorm: spot.centerX, centerYNorm: spot.centerY,
                                                          widthFraction: spot.widthFraction)
        repo.touchPage(pages[0].id)
        let data: Data = (try? Data(contentsOf: pageFile)) ?? Data()
        let after: UIImage? = UIImage(data: data)
        var darker = 0
        if let after, let signatureImage {
            let region = SignatureRenderer.destination(pageSize: pageSize, signatureSize: ImageFilters.pixelSize(of: signatureImage),
                                                       centerXNorm: spot.centerX, centerYNorm: spot.centerY,
                                                       widthFraction: spot.widthFraction)
            darker = Self.darkerSamples(before: before, after: after, region: region)
        }
        let sameSize: Bool = after.map { Self.near(ImageFilters.pixelSize(of: $0), pageSize) } ?? false
        keep("04 signed page.jpg", data: data, type: Self.jpegType,
             ok: applied && Self.isJpeg(data) && sameSize && darker > 30,
             note: "signature ink found at the place it was put (\(darker) darker samples)")

        let out = try service.exportDoc(imageFiles: files, baseName: "04 signed document")
        let check = Self.checkPdf(out, pages: files.count, sizes: nil, password: nil)
        keep("04 signed document.pdf", at: out, type: Self.pdfType, ok: check.ok, note: check.note + ", page 1 signed")
    }

    // MARK: 05, 06, 07 Watermark and password

    private func watermarkAndPassword(files: [URL], service: PdfService) throws {
        let plain = try service.exportDoc(imageFiles: files, baseName: "plain for comparison")
        let plainInk: Int = PDFDocument(url: plain)?.page(at: 0).map { TestSupport.inkPixels($0) } ?? 0

        // 05: watermark only.
        let marked = try service.exportDoc(imageFiles: files, baseName: "05 watermark CONFIDENTIAL", watermarkText: "CONFIDENTIAL")
        var check = Self.checkPdf(marked, pages: files.count, sizes: nil, password: nil)
        var mark = Self.watermarkFound(marked, password: nil, plainInk: plainInk)
        keep("05 watermark CONFIDENTIAL.pdf", at: marked, type: Self.pdfType, ok: check.ok && mark.ok, note: check.note + ", " + mark.note)

        // 06: password only.
        let locked = try service.exportDoc(imageFiles: files, baseName: "06 password s3cret", password: "s3cret")
        check = Self.checkPdf(locked, pages: files.count, sizes: nil, password: "s3cret")
        keep("06 password s3cret.pdf", at: locked, type: Self.pdfType, ok: check.ok, note: check.note)
        keepText("06 password is s3cret.txt",
                 "The password of \"06 password s3cret.pdf\", \"07 watermark and password.pdf\" and "
                 + "\"13 DL pictures - signed watermark password.pdf\" is: s3cret",
                 ok: true, note: "the password for the locked files")

        // 07: both.
        let both = try service.exportDoc(imageFiles: files, baseName: "07 watermark and password",
                                         watermarkText: "CONFIDENTIAL", password: "s3cret")
        check = Self.checkPdf(both, pages: files.count, sizes: nil, password: "s3cret")
        mark = Self.watermarkFound(both, password: "s3cret", plainInk: plainInk)
        keep("07 watermark and password.pdf", at: both, type: Self.pdfType, ok: check.ok && mark.ok, note: check.note + ", " + mark.note)
    }

    // MARK: 08 OCR

    @MainActor
    private func ocr() async throws {
        // A printed page of a real PDF, drawn as a picture the way a scan page is.
        let pdf = try XCTUnwrap(PDFDocument(url: try TestSupport.realDoc("Product datasheet.pdf")))
        let page = try XCTUnwrap(pdf.page(at: 0))
        let jpeg = try XCTUnwrap(Self.picture(of: page))
        await ocrOutput(prefix: "08 ocr - Product datasheet page 1", jpeg: jpeg, printed: page.string ?? "", strict: true)

        // A form page as a picture. Nothing says what is printed on it (the public copy is an empty grid),
        // so reading no text from it is a correct result, kept as "no text found".
        let raw = try Data(contentsOf: try TestSupport.realDoc("Form page.jpg"))
        let form = try XCTUnwrap(PictureImport.prepared(raw))
        await ocrOutput(prefix: "08 ocr - Form page", jpeg: form, printed: "", strict: false)
    }

    /// Runs the app's OCR on a picture and keeps the picture and the text beside each other.
    /// It fails only when OCR throws, or when the source is known to hold text (`printed`, the text layer of a
    /// PDF page) and OCR does not find it. A picture with nothing to compare with passes whatever is read,
    /// also nothing: that is recorded as "no text found".
    @MainActor
    private func ocrOutput(prefix: String, jpeg: Data, printed: String, strict: Bool) async {
        keep("\(prefix).jpg", data: jpeg, type: Self.jpegType, ok: Self.isJpeg(jpeg), note: "the picture that was read")
        var text = ""
        var failure: String?
        do {
            text = try await OcrService.recognize(data: jpeg)
        } catch {
            failure = error.localizedDescription
        }
        let found = Set(Self.words(text))
        let onPage = Set(Self.words(printed))
        var ok: Bool = failure == nil
        var note = "\(found.count) different words read"
        if let failure { note = "OCR failed: \(failure)" }
        if onPage.count > 5 {
            // The page has its own text layer: OCR has to agree with it (more words, more agreement).
            let shared: Int = found.intersection(onPage).count
            let wanted: Int = (strict || onPage.count > 12) ? 4 : 1
            ok = ok && shared >= wanted
            note += ", \(shared) of them are in the page's own text (\(onPage.count) words)"
        } else if failure == nil {
            note = found.isEmpty ? "no text found (nothing is known to be printed on this picture)"
                                 : note + ", nothing to compare with"
        }
        let body: String = text.isEmpty ? "(no text found)" : text
        keepText("\(prefix).txt", body, ok: ok, note: note)
    }

    // MARK: 09 QR

    /// The app reads codes only through the live camera (AVFoundation's metadata output in `QrCameraPreview`).
    /// There is no function that takes a picture, so a generated code can be made but not read by app code here.
    private func qrCode() {
        let link = "https://example.com/scanly-qa"
        var png = Data()
        if let filter = CIFilter(name: "CIQRCodeGenerator") {
            filter.setValue(Data(link.utf8), forKey: "inputMessage")
            filter.setValue("M", forKey: "inputCorrectionLevel")
            if let output = filter.outputImage {
                let large = output.transformed(by: CGAffineTransform(scaleX: 12, y: 12))
                if let cg = CIContext().createCGImage(large, from: large.extent) {
                    png = UIImage(cgImage: cg).pngData() ?? Data()
                }
            }
        }
        keep("09 qr - generated code.png", data: png, type: Self.pngType, ok: UIImage(data: png) != nil,
             note: "a code for \(link), made with CoreImage (not by the app)")
        keepText("09 qr - not testable without a camera.txt",
                 "The app decodes QR codes only from the live camera (AVFoundation metadata output). It has no code path that "
                 + "reads a code from a picture, so the generated code \"09 qr - generated code.png\" (\(link)) could not be "
                 + "run through the app here. To test: open the picture on another screen and point the iPhone at it in the "
                 + "app's QR scanner. The result card (Copy, Share, Open, Scan again) is covered by the UI tests with a stand-in value.",
                 ok: true, note: "QR decoding needs a real camera: NOT tested")
    }

    // MARK: 10 Eight picture formats

    @MainActor
    private func importEightFormats(repo: DocRepository, service: PdfService) throws {
        var datas: [Data] = []
        var sizes: [CGSize] = []
        for name in Self.eightFormats {
            let raw = try Data(contentsOf: try TestSupport.realDoc(name))
            sizes.append(ImageFilters.pixelSize(of: try XCTUnwrap(UIImage(data: raw), name)))
            datas.append(try XCTUnwrap(PictureImport.prepared(raw), "\(name) imports"))
        }
        let docId = repo.createDocFromPictures(datas, source: "gallery", name: "Eight formats")
        let files: [URL] = repo.pagesFor(docId).map { repo.fileURL($0) }
        let stored: Bool = files.allSatisfy { Self.isJpeg((try? Data(contentsOf: $0)) ?? Data()) }
        let out = try service.exportDoc(imageFiles: files, baseName: "10 imported 8 picture formats")
        let check = Self.checkPdf(out, pages: Self.eightFormats.count, sizes: sizes, password: nil)
        keep("10 imported 8 picture formats.pdf", at: out, type: Self.pdfType, ok: check.ok && stored,
             note: check.note + ", gif png tiff jpg bmp webp jpg jpg, every page stored as JPEG")
    }

    // MARK: 11, 12, 13 Pictures from the owner's Downloads (names start with "DL ")

    @MainActor
    private func downloadPictures(_ pictures: [URL], repo: DocRepository, store: ImageStore, service: PdfService) {
        guard !pictures.isEmpty else { return }
        var datas: [Data] = []
        var sizes: [CGSize] = []
        for (index, url) in pictures.enumerated() {
            let file: String = url.lastPathComponent
            let title: String = url.deletingPathExtension().lastPathComponent
            guard let raw = try? Data(contentsOf: url), let source = UIImage(data: raw),
                  let prepared = PictureImport.prepared(raw) else {
                keepText("11 \(file) - could not be imported.txt", "\(file) could not be opened as a picture.", ok: false,
                         note: "import failed")
                continue
            }
            let sourceSize = ImageFilters.pixelSize(of: source)
            let docId = repo.createDocFromPictures([prepared], source: "gallery", name: title)
            guard let page = repo.pagesFor(docId).first else {
                keepText("11 \(file) - could not be imported.txt", "\(file) gave no page.", ok: false, note: "no page")
                continue
            }
            let pageFile: URL = repo.fileURL(page)
            datas.append(prepared)
            sizes.append(sourceSize)

            // A see-through corner must come out white, as paper, not black.
            var cornerNote = ""
            var cornerOk = true
            if Self.cornerIsTransparent(source), let imported = UIImage(contentsOfFile: pageFile.path) {
                let pixel = Self.pixel(of: imported, x: 0, y: 0)
                cornerOk = pixel[0] > 225 && pixel[1] > 225 && pixel[2] > 225
                cornerNote = cornerOk ? ", transparent corner became white" : ", transparent corner became \(pixel), NOT white"
            }

            for filter in ScanFilter.allCases {
                guard let work = try? Self.workCopy(pageFile, as: "dl-\(index)-\(filter.rawValue).jpg") else { continue }
                ImageFilters.applyToFile(work, filter: filter)
                let data: Data = (try? Data(contentsOf: work)) ?? Data()
                let size: CGSize = UIImage(data: data).map { ImageFilters.pixelSize(of: $0) } ?? .zero
                let ok: Bool = Self.isJpeg(data) && Self.near(size, sourceSize) && cornerOk
                keep("11 \(title) - \(Self.plain(filter)).jpg", data: data, type: Self.jpegType, ok: ok,
                     note: "from \(file), \(Int(size.width)) x \(Int(size.height))" + cornerNote)
            }
        }
        guard !datas.isEmpty else { return }

        // 12: all of them as one document, shared as PDF.
        let docId = repo.createDocFromPictures(datas, source: "gallery", name: "DL pictures")
        let pages = repo.pagesFor(docId)
        let files: [URL] = pages.map { repo.fileURL($0) }
        if let out = try? service.exportDoc(imageFiles: files, baseName: "12 DL pictures - document") {
            let check = Self.checkPdf(out, pages: datas.count, sizes: sizes, password: nil)
            keep("12 DL pictures - document.pdf", at: out, type: Self.pdfType, ok: check.ok, note: check.note)
        } else {
            keepText("12 DL pictures - document - failed.txt", "The export failed.", ok: false, note: "export failed")
        }

        // 13: page 1 signed, then watermark and password.
        if !store.hasSignature { _ = Self.saveSignature(store: store) }
        var signed = false
        if let first = files.first, let spot = Self.placement(pageSize: sizes[0], offset: CGSize(width: 0, height: 120), scale: 1.3) {
            let before: Data = (try? Data(contentsOf: first)) ?? Data()
            let applied: Bool = SignatureRenderer.applyToFile(page: first, signature: store.signatureFile(),
                                                              centerXNorm: spot.centerX, centerYNorm: spot.centerY,
                                                              widthFraction: spot.widthFraction)
            repo.touchPage(pages[0].id)
            let after: Data = (try? Data(contentsOf: first)) ?? Data()
            signed = applied && Self.isJpeg(after) && after != before
        }
        if let out = try? service.exportDoc(imageFiles: files, baseName: "13 DL pictures - signed watermark password",
                                            watermarkText: "CONFIDENTIAL", password: "s3cret") {
            let check = Self.checkPdf(out, pages: datas.count, sizes: sizes, password: "s3cret")
            keep("13 DL pictures - signed watermark password.pdf", at: out, type: Self.pdfType, ok: check.ok && signed,
                 note: check.note + (signed ? ", page 1 signed" : ", signature NOT applied") + ", watermark CONFIDENTIAL")
        } else {
            keepText("13 DL pictures - signed watermark password - failed.txt", "The export failed.", ok: false, note: "export failed")
        }
    }

    // MARK: 14 PDFs from the owner's Downloads: first and last page through OCR

    /// The app does not open PDFs. As in the OCR test above, a page is drawn as a picture and read by the app's OCR.
    @MainActor
    private func downloadPdfs(_ pdfs: [URL]) async {
        for url in pdfs {
            let title: String = url.deletingPathExtension().lastPathComponent
            guard let pdf = PDFDocument(url: url), !pdf.isLocked, pdf.pageCount > 0 else {
                keepText("14 \(title) - could not be opened.txt", "\(url.lastPathComponent) is locked or can't be read.",
                         ok: false, note: "not readable")
                continue
            }
            // Only two pages are loaded, however long the file is.
            var numbers: [Int] = [0]
            if pdf.pageCount > 1 { numbers.append(pdf.pageCount - 1) }
            for number in numbers {
                guard let page = pdf.page(at: number), let jpeg = Self.picture(of: page) else {
                    keepText("14 \(title) - page \(number + 1) - could not be drawn.txt", "The page could not be drawn.",
                             ok: false, note: "page not drawn")
                    continue
                }
                await ocrOutput(prefix: "14 \(title) - page \(number + 1)", jpeg: jpeg, printed: page.string ?? "", strict: false)
            }
        }
    }

    // MARK: 00 Summary

    private func summary(dlPictures: Int, dlPdfs: Int) {
        let failed: Int = outputs.filter { !$0.ok }.count
        var lines: [String] = []
        lines.append("Scanly: what every feature produced from the real files")
        lines.append("\(outputs.count) outputs, \(outputs.count - failed) passed, \(failed) failed")
        lines.append("Files from Downloads (names starting with \"DL \"): \(dlPictures) pictures, \(dlPdfs) PDFs")
        lines.append("Password of the locked PDFs: s3cret")
        lines.append("")
        for output in outputs.sorted(by: { $0.name < $1.name }) {
            let size: String = Self.sizeText(output.bytes)
            let kept: String = output.bytes >= Self.attachLimit ? "  [too large to keep]" : ""
            lines.append("\(output.ok ? "PASS" : "FAIL")  \(output.name)  (\(size))\(kept)  \(output.note)")
        }
        lines.append("")
        lines.append("Not produced here, and why:")
        lines.append("- Cropping: the app has no crop code; the system document camera crops while scanning (needs an iPhone).")
        lines.append("- QR decoding: the app reads codes only from the live camera (needs an iPhone).")
        lines.append("- Word files (.docx): the app takes pictures only.")
        let note = XCTAttachment(string: lines.joined(separator: "\n"))
        note.name = "00 summary.txt"
        note.lifetime = .keepAlways
        add(note)
        XCTAssertEqual(failed, 0, "outputs that failed: \(outputs.filter { !$0.ok }.map { $0.name })")
    }

    // MARK: Keeping outputs

    private func keep(_ name: String, data: Data, type: String, ok: Bool, note: String,
                      file: StaticString = #filePath, line: UInt = #line) {
        let good: Bool = ok && !data.isEmpty
        XCTAssertTrue(good, "\(name): \(note)", file: file, line: line)
        if !data.isEmpty && data.count < Self.attachLimit {
            let attachment = XCTAttachment(data: data, uniformTypeIdentifier: type)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        outputs.append(Output(name: name, ok: good, bytes: data.count, note: note))
    }

    private func keep(_ name: String, at url: URL, type: String, ok: Bool, note: String,
                      file: StaticString = #filePath, line: UInt = #line) {
        let data: Data = (try? Data(contentsOf: url)) ?? Data()
        keep(name, data: data, type: type, ok: ok, note: note, file: file, line: line)
    }

    private func keepText(_ name: String, _ text: String, ok: Bool, note: String,
                          file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(ok, "\(name): \(note)", file: file, line: line)
        let attachment = XCTAttachment(string: text)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        outputs.append(Output(name: name, ok: ok, bytes: text.utf8.count, note: note))
    }

    // MARK: Helpers

    /// Pictures and PDFs whose name starts with "DL ": only on the private CI run. None is fine.
    private static func downloadFiles() -> [URL] {
        guard let resources = TestSupport.bundle.resourceURL else { return [] }
        let files = FileManager.default
        var folders: [URL] = [resources]
        let sub = resources.appendingPathComponent("RealDocs", isDirectory: true)
        var isDir: ObjCBool = false
        if files.fileExists(atPath: sub.path, isDirectory: &isDir), isDir.boolValue { folders.append(sub) }
        let wanted: Set<String> = ["jpg", "jpeg", "png", "pdf"]
        var found: [URL] = []
        for folder in folders {
            let all: [URL] = (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for url in all where url.lastPathComponent.hasPrefix("DL ") && wanted.contains(url.pathExtension.lowercased()) {
                found.append(url)
            }
        }
        return found.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private static func plain(_ filter: ScanFilter) -> String {
        switch filter {
        case .original: return "original"
        case .grayscale: return "grayscale"
        case .magicColor: return "magic color"
        case .bwSharp: return "bw sharp"
        case .bwClean: return "bw clean"
        }
    }

    /// A copy of a page file to work on, so every filter starts from the same untouched page.
    private static func workCopy(_ file: URL, as name: String) throws -> URL {
        let target = TestSupport.tempDir("outputs").appendingPathComponent(name)
        try FileManager.default.copyItem(at: file, to: target)
        return target
    }

    private static func isJpeg(_ data: Data) -> Bool {
        data.count > 2 && data[data.startIndex] == 0xFF && data[data.startIndex + 1] == 0xD8
    }

    private static func near(_ a: CGSize, _ b: CGSize) -> Bool {
        abs(a.width - b.width) <= 1.5 && abs(a.height - b.height) <= 1.5
    }

    private static func sizeText(_ bytes: Int) -> String {
        if bytes >= 1_000_000 { return String(format: "%.1f MB", Double(bytes) / 1_000_000) }
        if bytes >= 1_000 { return "\(bytes / 1_000) KB" }
        return "\(bytes) bytes"
    }

    /// Lower-case words of four plain Latin letters or more (the app's OCR reads Latin script).
    private static func words(_ text: String) -> [String] {
        text.lowercased()
            .components(separatedBy: CharacterSet.letters.inverted)
            .filter { word in
                word.count >= 4 && word.unicodeScalars.allSatisfy { $0.isASCII }
            }
    }

    /// A PDF page as JPEG bytes, twice its size in points but not over 2400 pixels, as a scan page would be.
    private static func picture(of page: PDFPage) -> Data? {
        let box = page.bounds(for: .mediaBox)
        guard box.width > 0, box.height > 0 else { return nil }
        let longest: CGFloat = max(box.width, box.height)
        let factor: CGFloat = min(2, 2400 / longest)
        let picture = page.thumbnail(of: CGSize(width: box.width * factor, height: box.height * factor), for: .mediaBox)
        return ImageFilters.jpegData(ImageFilters.upright(picture))
    }

    /// The pad's own steps: strokes in points, three pixels per point, cut to the ink, saved as PNG.
    private static func saveSignature(store: ImageStore) -> Bool {
        let canvasPoints = CGSize(width: 350, height: 300)
        var first: [CGPoint] = []
        for step in 0...60 {
            let t: CGFloat = CGFloat(step) / 60
            first.append(CGPoint(x: 40 + 250 * t, y: 170 - 70 * sin(t * CGFloat.pi * 3) * (1 - t * 0.5)))
        }
        let second: [CGPoint] = [CGPoint(x: 70, y: 215), CGPoint(x: 180, y: 205), CGPoint(x: 300, y: 212)]
        let scale: CGFloat = SignatureRenderer.pixelsPerPoint
        let pixelStrokes: [[CGPoint]] = [first, second].map { points in
            points.map { CGPoint(x: $0.x * scale, y: $0.y * scale) }
        }
        let pixelCanvas = CGSize(width: canvasPoints.width * scale, height: canvasPoints.height * scale)
        guard let image = SignatureRenderer.render(strokes: pixelStrokes, canvas: pixelCanvas),
              let data = image.pngData() else { return false }
        do {
            try data.write(to: store.signatureFile(), options: [.atomic])
            return true
        } catch {
            return false
        }
    }

    /// Where the page editor puts the signature: the page shown "fit" in the editor's picture area,
    /// the signature dragged by `offset` from the middle and pinched to `scale`.
    private static func placement(pageSize: CGSize, offset: CGSize, scale: CGFloat) -> SignaturePlacement.Normalized? {
        let container = CGSize(width: 318, height: 420)
        guard let fitted = SignaturePlacement.fittedImageRect(container: container, image: pageSize) else { return nil }
        return SignaturePlacement.normalized(container: container, fitted: fitted, offset: offset, scale: scale)
    }

    /// Grey values of a part of a picture, drawn small (160 x 80).
    private static func greys(of image: UIImage, region: CGRect) -> [UInt8] {
        let width = 160
        let height = 80
        guard let cg = ImageFilters.upright(image).cgImage, let part = cg.cropping(to: region.integral) else { return [] }
        var buffer = [UInt8](repeating: 255, count: width * height)
        let space = CGColorSpaceCreateDeviceGray()
        buffer.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
            if let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                       bytesPerRow: width, space: space, bitmapInfo: CGImageAlphaInfo.none.rawValue) {
                context.interpolationQuality = .medium
                context.draw(part, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
        }
        return buffer
    }

    /// How many samples of the region got clearly darker: the black ink of a signature.
    private static func darkerSamples(before: UIImage, after: UIImage, region: CGRect) -> Int {
        let old = greys(of: before, region: region)
        let new = greys(of: after, region: region)
        guard old.count == new.count, !old.isEmpty else { return 0 }
        var count = 0
        for index in 0..<old.count where Int(old[index]) - Int(new[index]) > 35 {
            count += 1
        }
        return count
    }

    /// Red, green, blue of one pixel, counted from the top left.
    private static func pixel(of image: UIImage, x: Int, y: Int) -> [Int] {
        guard let cg = ImageFilters.upright(image).cgImage,
              let part = cg.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)) else { return [-1, -1, -1] }
        var buffer = [UInt8](repeating: 0, count: 4)
        let space = CGColorSpaceCreateDeviceRGB()
        buffer.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
            if let context = CGContext(data: raw.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                       space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                context.draw(part, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
        }
        return [Int(buffer[0]), Int(buffer[1]), Int(buffer[2])]
    }

    /// True when the picture has transparency and its top left pixel is fully see-through.
    private static func cornerIsTransparent(_ image: UIImage) -> Bool {
        guard let cg = image.cgImage else { return false }
        let info = cg.alphaInfo
        if info == .none || info == .noneSkipFirst || info == .noneSkipLast { return false }
        guard let part = cg.cropping(to: CGRect(x: 0, y: 0, width: 1, height: 1)) else { return false }
        var buffer = [UInt8](repeating: 255, count: 4)
        let space = CGColorSpaceCreateDeviceRGB()
        buffer.withUnsafeMutableBytes { (raw: UnsafeMutableRawBufferPointer) in
            if let context = CGContext(data: raw.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                       space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                context.clear(CGRect(x: 0, y: 0, width: 1, height: 1))
                context.draw(part, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            }
        }
        return buffer[3] < 8
    }

    /// Opens the PDF the app wrote: readable, the right number of pages, each page as large as its picture,
    /// and, with a password, locked until that password is given (and not with a wrong one).
    private static func checkPdf(_ url: URL, pages: Int, sizes: [CGSize]?, password: String?) -> (ok: Bool, note: String) {
        guard let pdf = PDFDocument(url: url) else { return (false, "not a readable PDF") }
        var ok = true
        var notes: [String] = []
        if let password {
            let locked: Bool = pdf.isEncrypted && pdf.isLocked
            let wrongRefused: Bool = !pdf.unlock(withPassword: "wrong-password")
            let opened: Bool = pdf.unlock(withPassword: password)
            ok = locked && wrongRefused && opened
            notes.append(locked ? "locked" : "NOT locked")
            notes.append(wrongRefused ? "a wrong password is refused" : "a wrong password OPENS it")
            notes.append(opened ? "opens with \(password)" : "does NOT open with \(password)")
        } else {
            ok = !pdf.isLocked
            if pdf.isLocked { notes.append("unexpectedly locked") }
        }
        if pdf.pageCount != pages { ok = false }
        notes.insert("\(pdf.pageCount) pages" + (pdf.pageCount == pages ? "" : " (expected \(pages))"), at: 0)
        if let sizes, sizes.count == pdf.pageCount {
            var matching = 0
            for index in 0..<pdf.pageCount {
                if let box = pdf.page(at: index)?.bounds(for: .mediaBox), near(box.size, sizes[index]) { matching += 1 }
            }
            if matching != sizes.count { ok = false }
            notes.append("\(matching) of \(sizes.count) pages keep their picture's size and proportions")
        }
        return (ok, notes.joined(separator: ", "))
    }

    /// The watermark on page 1: its tiled grey text adds ink to the page; it is also looked for as text.
    private static func watermarkFound(_ url: URL, password: String?, plainInk: Int) -> (ok: Bool, note: String) {
        guard let pdf = PDFDocument(url: url) else { return (false, "watermark not checked") }
        if let password, pdf.isLocked { _ = pdf.unlock(withPassword: password) }
        guard !pdf.isLocked, let page = pdf.page(at: 0) else { return (false, "watermark not checked") }
        let asText: Bool = TestSupport.hasWatermarkText(pdf, "CONFIDENTIAL")
        let ink: Int = TestSupport.inkPixels(page)
        let drawn: Bool = ink > plainInk + 2_000
        var note: String = asText ? "CONFIDENTIAL found in the page text" : "CONFIDENTIAL not readable back as text (it is turned 45 degrees)"
        note += drawn ? ", watermark ink on page 1" : ", NO watermark ink on page 1"
        return (asText || drawn, note)
    }
}
