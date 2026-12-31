import XCTest
import PDFKit
import UIKit
@testable import AllDocReader

/// Whole slides in the slides editor (add, duplicate, delete, move) and the templates for new presentations.
/// Every case is checked in the saved file, opened again.
final class SlidesTests: RootedTestCase {

    private func deck() -> Data {
        PptxBuilder.build(slides: [
            (title: "One", body: ["First text"]),
            (title: "Two", body: ["Second text"]),
            (title: "Three", body: ["Third text"]),
        ])
    }

    private func editor(_ data: Data) throws -> PptxEditor {
        let editor = PptxEditor()
        try editor.load(data: data)
        return editor
    }

    private func typeText(_ text: String, into id: String, _ editor: PptxEditor) throws {
        var item = try XCTUnwrap(editor.current().first { $0.id == id }, "no text box \(id)")
        item.text = text
        editor.update(item)
    }

    /// The saved file, checked for broken links between its parts, and the titles in it.
    private func savedTitles(_ editor: PptxEditor, file: StaticString = #filePath, line: UInt = #line) throws -> [String] {
        let bytes = try editor.save(asCopy: true).bytes
        try checkPackage(bytes, file: file, line: line)
        return try PptxReader.read(bytes).slides.map { $0.title }
    }

    /// PowerPoint refuses or repairs a file whose lists name parts that are not there.
    private func checkPackage(_ data: Data, file: StaticString = #filePath, line: UInt = #line) throws {
        let package = try OfficePackage(data: data)
        XCTAssertEqual(Set(package.order).count, package.order.count, "each part is stored once", file: file, line: line)
        let types = try XCTUnwrap(package.tree("[Content_Types].xml"))
        let named: [String] = types.all("Override").compactMap { $0.attr("PartName") }
        XCTAssertEqual(Set(named).count, named.count, "each part has one content type", file: file, line: line)
        for name in named { XCTAssertTrue(package.has(String(name.dropFirst())), "\(name) is not in the file", file: file, line: line) }
        let paths = Pptx.slidePaths(package)
        for path in paths {
            XCTAssertTrue(named.contains("/" + path), "\(path) has a content type", file: file, line: line)
            let rels = package.relationships(of: path)
            XCTAssertFalse(rels.isEmpty, "\(path) has a layout", file: file, line: line)
            for target in rels.values { XCTAssertTrue(package.has(target), "\(path) points to \(target)", file: file, line: line) }
        }
        let main = Pptx.presentationPart(package)
        for target in package.relationships(of: main).values {
            XCTAssertTrue(package.has(target), "the presentation points to \(target)", file: file, line: line)
        }
        let entries = package.tree(main)?.child("sldIdLst")?.all("sldId") ?? []
        XCTAssertEqual(entries.count, paths.count, file: file, line: line)
        let numbers: [String] = entries.compactMap { $0.qualifiedAttrs["id"] }
        XCTAssertEqual(Set(numbers).count, paths.count, "slide numbers are unique", file: file, line: line)
    }

    func testAddedSlideIsEditableAndKeptAfterReopening() throws {
        let deckEditor = try editor(deck())
        XCTAssertTrue(deckEditor.canArrange)
        XCTAssertEqual(deckEditor.addSlide(), 3)
        XCTAssertEqual(deckEditor.slideKeys, [0, 1, 2, 3])
        try typeText("Four", into: "3:0", deckEditor)
        try typeText("Fourth text", into: "3:1", deckEditor)
        let bytes = try deckEditor.save(asCopy: true).bytes
        try checkPackage(bytes)
        let slides = try PptxReader.read(bytes).slides
        XCTAssertEqual(slides.map { $0.title }, ["One", "Two", "Three", "Four"])
        XCTAssertEqual(slides[3].body, ["Fourth text"])
        XCTAssertEqual(slides[0].body, ["First text"], "the other slides are kept")
        // The typed text has the size and colour of the empty box.
        let package = try OfficePackage(data: bytes)
        let added = try XCTUnwrap(package.tree(Pptx.slidePaths(package)[3]))
        let run = try XCTUnwrap(added.first("r"))
        XCTAssertEqual(run.child("rPr")?.attr("sz"), "3600")
        XCTAssertNotNil(run.child("rPr")?.child("solidFill"))
    }

    func testDuplicatedSlideHasTheTypedTextAndItsOwnLife() throws {
        let deckEditor = try editor(deck())
        try typeText("One, changed", into: "0:0", deckEditor)
        XCTAssertEqual(deckEditor.duplicateSlide(0), 3)
        XCTAssertEqual(deckEditor.slideKeys, [0, 3, 1, 2])
        XCTAssertEqual(deckEditor.current().map { $0.id }, ["0:0", "0:1", "3:0", "3:1", "1:0", "1:1", "2:0", "2:1"])
        XCTAssertEqual(try savedTitles(deckEditor), ["One, changed", "One, changed", "Two", "Three"])
        try typeText("The copy", into: "3:0", deckEditor)
        XCTAssertEqual(try savedTitles(deckEditor), ["One, changed", "The copy", "Two", "Three"])
        XCTAssertNil(deckEditor.duplicateSlide(99))
    }

    func testDeletedSlideIsGoneAndTheLastOneStays() throws {
        let deckEditor = try editor(deck())
        try typeText("Two, changed", into: "1:0", deckEditor)
        XCTAssertTrue(deckEditor.deleteSlide(0))
        XCTAssertEqual(deckEditor.current().map { $0.id }, ["1:0", "1:1", "2:0", "2:1"], "the other boxes keep their ids")
        XCTAssertEqual(try savedTitles(deckEditor), ["Two, changed", "Three"])
        let package = try OfficePackage(data: try deckEditor.save(asCopy: true).bytes)
        XCTAssertFalse(package.has("ppt/slides/slide1.xml"), "the part of the slide is gone too")
        XCTAssertTrue(deckEditor.deleteSlide(2))
        XCTAssertFalse(deckEditor.deleteSlide(1), "a presentation keeps one slide")
        XCTAssertEqual(try savedTitles(deckEditor), ["Two, changed"])
    }

    func testMovedSlidesKeepTheirTextsAfterReopening() throws {
        let url = try TestSupport.write(deck(), "Deck.pptx", in: AppPaths.openedDir)
        let deckEditor = PptxEditor()
        try deckEditor.load(url: url)
        XCTAssertTrue(deckEditor.moveSlide(2, up: true))
        // Typed after the move: the text goes to the slide it was typed on.
        try typeText("Three, changed", into: "2:0", deckEditor)
        XCTAssertTrue(deckEditor.moveSlide(0, up: false))
        XCTAssertEqual(deckEditor.slideKeys, [2, 0, 1])
        XCTAssertFalse(deckEditor.moveSlide(2, up: true), "already the first")
        XCTAssertFalse(deckEditor.moveSlide(1, up: false), "already the last")
        XCTAssertTrue(try deckEditor.save(asCopy: false).wroteToOriginal)
        let data = try Data(contentsOf: url)
        try checkPackage(data)
        let slides = try PptxReader.read(data).slides
        XCTAssertEqual(slides.map { $0.title }, ["Three, changed", "One", "Two"])
        XCTAssertEqual(slides.map { $0.body }, [["Third text"], ["First text"], ["Second text"]])
    }

    /// Sections, speaker notes, a chart and a link between slides, as PowerPoint writes them.
    func testSectionsNotesChartsAndLinksStayInStep() throws {
        var package = try OfficePackage(data: deck())
        let main = "ppt/presentation.xml"
        let root = try XCTUnwrap(package.tree(main))
        func entry(_ id: String) -> XNode { XNode("p14:sldId", ["id": id]) }
        let first = XNode("p14:section", ["name": "A"], [XNode("p14:sldIdLst", [:], [entry("256")])])
        let second = XNode("p14:section", ["name": "B"], [XNode("p14:sldIdLst", [:], [entry("257"), entry("258")])])
        root.children.append(XNode("p:extLst", [:], [XNode("p:ext", ["uri": "{521415D9-36F7-43E2-AB2F-B90AF26B5E84}"], [
            XNode("p14:sectionLst", ["xmlns:p14": "http://schemas.microsoft.com/office/powerpoint/2010/main"], [first, second]),
        ])]))
        package.set(main, tree: root)
        let slide = "ppt/slides/slide1.xml"
        package.set("ppt/notesSlides/notesSlide1.xml", Data("<p:notes/>".utf8))
        package.addOverrideContentType(part: "ppt/notesSlides/notesSlide1.xml", type: "notes")
        _ = package.addRelationship(to: slide, type: Docx.relBase + "notesSlide", target: "../notesSlides/notesSlide1.xml")
        package.set("ppt/charts/chart1.xml", Data("<c:chart/>".utf8))
        package.addOverrideContentType(part: "ppt/charts/chart1.xml", type: "chart")
        _ = package.addRelationship(to: slide, type: Docx.relBase + "chart", target: "../charts/chart1.xml")
        // Slide 3 has a link to slide 2.
        _ = package.addRelationship(to: "ppt/slides/slide3.xml", type: Docx.relBase + "slide", target: "slide2.xml")

        func sections(_ package: OfficePackage) -> [[String]] {
            let lists = package.tree(main)?.descendants("section") ?? []
            return lists.map { section -> [String] in
                (section.child("sldIdLst")?.children ?? []).compactMap { $0.qualifiedAttrs["id"] }
            }
        }
        // The copy of slide 1 has its own chart and no notes; it is in the same section.
        let copy = try XCTUnwrap(PptxArranger.duplicate(&package, at: 0))
        XCTAssertEqual(copy, "ppt/slides/slide4.xml")
        XCTAssertEqual(Set(package.relationships(of: copy).values), ["ppt/charts/chart2.xml", "ppt/slideLayouts/slideLayout1.xml"])
        XCTAssertEqual(sections(package), [["256", "259"], ["257", "258"]])
        try checkPackage(package.data())
        // Moving slide 2 up over the border of the sections.
        XCTAssertTrue(PptxArranger.swapWithNext(&package, at: 1))
        XCTAssertEqual(sections(package), [["256", "257"], ["259", "258"]])
        // Deleting slide 1 takes its notes with it.
        XCTAssertTrue(PptxArranger.delete(&package, at: 0))
        XCTAssertFalse(package.has("ppt/notesSlides/notesSlide1.xml"))
        XCTAssertEqual(sections(package), [["257"], ["259", "258"]])
        try checkPackage(package.data())
        // Slide 2 is the target of a link: it leaves the show, its part stays.
        XCTAssertTrue(PptxArranger.delete(&package, at: 0))
        XCTAssertTrue(package.has("ppt/slides/slide2.xml"))
        XCTAssertEqual(try PptxReader.read(package.data()).slides.map { $0.title }, ["One", "Three"])
        try checkPackage(package.data())
    }

    func testRelativeTargets() {
        XCTAssertEqual(PptxArranger.relativeTarget(from: "ppt/slides/slide1.xml", to: "ppt/slideLayouts/slideLayout2.xml"),
                       "../slideLayouts/slideLayout2.xml")
        XCTAssertEqual(PptxArranger.relativeTarget(from: "ppt/presentation.xml", to: "ppt/slides/slide4.xml"), "slides/slide4.xml")
        XCTAssertEqual(PptxArranger.relativeTarget(from: "ppt/slides/slide1.xml", to: "ppt/slides/slide2.xml"), "slide2.xml")
    }

    @MainActor
    func testEveryTemplateMakesADeckThatReopens() throws {
        XCTAssertEqual(DeckTheme.allCases.count, 4)
        for theme in DeckTheme.allCases {
            let url = try NewDocument.createDeck(theme)
            let vm = PptxEditorViewModel(recents: RecentFilesStore(defaults: TestSupport.defaults()))
            vm.load(url: url, name: url.lastPathComponent)
            XCTAssertEqual(vm.slides, [0], theme.name)
            XCTAssertTrue(vm.canArrange, theme.name)
            var title = try XCTUnwrap(vm.items.first)
            title.text = "Deck in \(theme.name)"
            vm.edit(title)
            XCTAssertEqual(vm.addSlide(), 1)
            XCTAssertFalse(vm.savedOver)
            vm.save(isSubscribed: true, asCopy: false)
            XCTAssertTrue(vm.savedOver)
            let data = try Data(contentsOf: url)
            try checkPackage(data)
            XCTAssertEqual(try PptxReader.read(data).slides.map { $0.title }, ["Deck in \(theme.name)", "Slide 2"])
            let package = try OfficePackage(data: data)
            let master = try XCTUnwrap(package.tree("ppt/slideMasters/slideMaster1.xml"))
            XCTAssertEqual(master.first("bg")?.first("srgbClr")?.attr("val"), theme.background)
            let colors = try XCTUnwrap(package.tree("ppt/theme/theme1.xml"))
            XCTAssertEqual(colors.first("dk1")?.first("srgbClr")?.attr("val"), theme.textColor)
            XCTAssertEqual(colors.first("dk2")?.first("srgbClr")?.attr("val"), theme.titleColor)
        }
    }

    // MARK: The pictures of the slide show

    func testSlidesAreFoundOnTheWebPage() throws {
        // As WebKit lays out two slides: a margin at the left and above each, none at the right.
        let boxes: [[Double]] = [[8, 8, 720, 540], [8, 8, 720, 540], [40, 60, 200, 150], [8, 556, 720, 540]]
        let found = SlideFrames.Found(width: 728, height: 1100, boxes: boxes)
        let frames = try XCTUnwrap(SlideFrames.frames(found, count: 2, page: CGSize(width: 364, height: 550)))
        XCTAssertEqual(frames, [CGRect(x: 4, y: 4, width: 360, height: 270), CGRect(x: 4, y: 278, width: 360, height: 270)])
        XCTAssertNil(SlideFrames.frames(found, count: 3, page: CGSize(width: 364, height: 550)), "not the number of slides")
        XCTAssertNil(SlideFrames.frames(found, count: 2, page: CGSize(width: 364, height: 900)), "not the shape of the page")
        // Without the boxes the margin gives the same places.
        XCTAssertEqual(SlideFrames.layout(page: CGSize(width: 364, height: 550), left: 4, top: 4, count: 2, aspect: 0.75), frames)
        XCTAssertEqual(Pptx.slideAspect(deck()), 0.75, accuracy: 0.0001)
    }

    /// An old .ppt does not tell its number of slides: it is taken from the boxes, unless a slide could be missing.
    func testSlidesOfAnOldPresentationAreCounted() throws {
        func box(_ n: Int) -> [Double] { [8, 8 + Double(n) * 413, 720, 405] }
        let page = CGSize(width: 364, height: 1243.5)
        let all = SlideFrames.Found(width: 728, height: 2487, boxes: [0, 1, 1, 2, 3, 4, 5].map(box) + [[40, 60, 160, 90]])
        XCTAssertEqual(SlideFrames.framesOfUnknownCount(all, page: page)?.count, 6)
        let hole = SlideFrames.Found(width: 728, height: 2487, boxes: [0, 1, 3, 4, 5].map(box))
        XCTAssertNil(SlideFrames.framesOfUnknownCount(hole, page: page), "one slide has no box")
        let end = SlideFrames.Found(width: 728, height: 2487, boxes: [0, 1, 2].map(box))
        XCTAssertNil(SlideFrames.framesOfUnknownCount(end, page: page), "the last slides have no box")
        XCTAssertNil(SlideFrames.framesOfUnknownCount(SlideFrames.Found(width: 728, height: 2487, boxes: []), page: page))
        // One slide on a page as high as the web view: grey below is right.
        let one = SlideFrames.Found(width: 728, height: 942, boxes: [box(0)])
        XCTAssertEqual(SlideFrames.framesOfUnknownCount(one, page: CGSize(width: 364, height: 471))?.count, 1)
    }

    /// A page like WebKit's, drawn here: the margin is measured and the slide cut out, without the grey below.
    func testSlideIsCutOutOfTheGreyPage() throws {
        let page = CGRect(x: 0, y: 0, width: 600, height: 707)
        let grey = UIColor(red: 0.67, green: 0.7, blue: 0.74, alpha: 1)
        let tall = UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            context.beginPage()
            grey.setFill()
            context.fill(page)
            UIColor.red.setFill()
            context.fill(CGRect(x: 8, y: 8, width: 592, height: 444))
        }
        let source = try XCTUnwrap(PDFDocument(data: tall)?.page(at: 0))
        let edge = SlideFrames.margin(of: source)
        XCTAssertEqual(edge.left, 8, accuracy: 1)
        XCTAssertEqual(edge.top, 8, accuracy: 1)
        let cut = SlideFrames.cut(tall, found: nil, count: 1, aspect: 0.75)
        try checkSlides(cut, count: 1, color: (red: 255, green: 0, blue: 0))
    }

    /// Real WebKit: each page is one whole slide and nothing else. Before, a page was 1.18 times as high as wide.
    @MainActor
    func testPlayedSlidesFillTheirPages() async throws {
        for (theme, count) in [(DeckTheme.warm, 1), (DeckTheme.dark, 2)] {
            var slides: [(title: String, body: [String])] = []
            for n in 1...count { slides.append((title: "Slide \(n)", body: ["Some text"])) }
            let url = try TestSupport.write(PptxBuilder.build(slides: slides, theme: theme), "\(theme.rawValue).pptx", in: AppPaths.openedDir)
            let data = try await ConversionEngine.officeToPDF(url: url, displayName: url.lastPathComponent)
            let value: Int = Int(theme.background, radix: 16) ?? 0
            try checkSlides(data, count: count, color: (red: value >> 16, green: (value >> 8) & 255, blue: value & 255))
        }
    }

    /// The pages have the shape of a slide, and the slide's own colour near all four corners.
    private func checkSlides(_ data: Data, count: Int, color: (red: Int, green: Int, blue: Int),
                             file: StaticString = #filePath, line: UInt = #line) throws {
        let document = try XCTUnwrap(PDFDocument(data: data), file: file, line: line)
        XCTAssertEqual(document.pageCount, count, file: file, line: line)
        for index in 0..<document.pageCount {
            let page = try XCTUnwrap(document.page(at: index), file: file, line: line)
            XCTAssertEqual(PDFOpen.aspect(of: page), 0.75, accuracy: 0.01, "shape of page \(index + 1)", file: file, line: line)
            let image = try XCTUnwrap(PDFOpen.image(of: page, width: 400).cgImage, file: file, line: line)
            let right: Int = image.width - 7
            let bottom: Int = image.height - 7
            for (x, y) in [(6, 6), (right, 6), (6, bottom), (right, bottom)] {
                let seen = pixel(image, x: x, y: y)
                let difference: Int = abs(seen.red - color.red) + abs(seen.green - color.green) + abs(seen.blue - color.blue)
                XCTAssertLessThan(difference, 40, "page \(index + 1) at \(x), \(y) is \(seen), not the slide's \(color)", file: file, line: line)
            }
        }
    }

    private func pixel(_ image: CGImage, x: Int, y: Int) -> (red: Int, green: Int, blue: Int) {
        var bytes = [UInt8](repeating: 0, count: 4)
        bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return }
            context.draw(image, in: CGRect(x: -CGFloat(x), y: -CGFloat(image.height - 1 - y), width: CGFloat(image.width), height: CGFloat(image.height)))
        }
        return (red: Int(bytes[0]), green: Int(bytes[1]), blue: Int(bytes[2]))
    }

    /// Play shows the slides as they are in the editor, and leaves the file alone.
    @MainActor
    func testPlayUsesTheEditedOrder() throws {
        let url = try TestSupport.write(deck(), "Deck.pptx", in: AppPaths.openedDir)
        let vm = PptxEditorViewModel(recents: RecentFilesStore(defaults: TestSupport.defaults()))
        vm.load(url: url, name: "Deck.pptx")
        vm.moveSlide(2, up: true)
        vm.deleteSlide(0)
        let show = try XCTUnwrap(vm.fileForShow())
        XCTAssertEqual(try PptxReader.read(try Data(contentsOf: show)).slides.map { $0.title }, ["Three", "Two"])
        XCTAssertEqual(try PptxReader.read(try Data(contentsOf: url)).slides.map { $0.title }, ["One", "Two", "Three"])
        XCTAssertFalse(vm.savedOver)
    }
}
