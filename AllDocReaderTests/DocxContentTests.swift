import XCTest
import UIKit
@testable import AllDocReader

/// Nothing of an existing Word file may be lost when it is edited: tables, pictures, runs with different
/// formatting, lists, links, page breaks and sections. Every case is read back from the saved file.
final class DocxContentTests: RootedTestCase {

    private func png(_ color: UIColor, _ size: CGSize = CGSize(width: 60, height: 30)) throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
        return try XCTUnwrap(image.pngData())
    }

    private func run(_ text: String, _ properties: [XNode] = []) -> XNode {
        let node = XNode("w:r")
        if !properties.isEmpty { node.children.append(XNode("w:rPr", [:], properties)) }
        node.children.append(XNode("w:t", ["xml:space": "preserve"], [], text: text))
        return node
    }

    /// Paragraphs: 0 mixed runs, 1 text with a picture and text after it, 2 and 3 a numbered list, (a table),
    /// 4 text with a page break and a link, 5 only a picture, 6 the end of a section, 7 the last line.
    private func richDocx() throws -> Data {
        var package = try OfficePackage(data: DocxBuilder.build([]))
        let main = "word/document.xml"
        let root = try XCTUnwrap(package.tree(main))
        let body = try XCTUnwrap(root.child("body"))
        body.removeAll("p")
        func add(_ children: [XNode]) { DocxEditor.appendToBody(XNode("w:p", ["w14:paraId": "0A0B0C0D"], children), body: body) }

        add([run("Plain start, "), run("bold middle", [XNode("w:b")]), run(", "), run("red italic", [XNode("w:i"), XNode("w:color", ["w:val": "FF0000"])]),
             run(" end.")])
        let first = DocxBuilder.picture(try png(.red), ext: "png", widthPt: 120, heightPt: 60, package: &package, main: main)
        add([run("Before the picture "), XNode("w:r", [:], [first]), run("and after it")])
        let list = XNode("w:pPr", [:], [XNode("w:numPr", [:], [XNode("w:ilvl", ["w:val": "0"]), XNode("w:numId", ["w:val": "5"])])])
        add([list.deepCopy(), run("Step one")])
        add([list.deepCopy(), run("Step two")])
        DocxEditor.appendToBody(DocxEditor.tableNode(rows: 2, cols: 2, prefix: "w:", cells: [["Item", "Price"], ["Shelf", "40"]]), body: body)
        let link = package.addRelationship(to: main, type: Docx.relBase + "hyperlink", target: "https://example.com", external: true)
        let breakRun = XNode("w:r", [:], [XNode("w:br", ["w:type": "page"])])
        add([run("New page"), breakRun, XNode("w:hyperlink", ["r:id": link], [run("our site", [XNode("w:u", ["w:val": "single"])])]), run(" today")])
        let second = DocxBuilder.picture(try png(.blue), ext: "png", widthPt: 90, heightPt: 45, package: &package, main: main)
        add([XNode("w:r", [:], [second])])
        add([XNode("w:pPr", [:], [XNode("w:sectPr", [:], [XNode("w:cols", ["w:num": "2"])])]), run("End of the section")])
        add([run("Last line")])
        package.set(main, tree: root)

        let level = XNode("w:lvl", ["w:ilvl": "0"], [XNode("w:numFmt", ["w:val": "decimal"]), XNode("w:lvlText", ["w:val": "%1."])])
        let numbering = XNode("w:numbering", ["xmlns:w": Docx.wNS], [
            XNode("w:abstractNum", ["w:abstractNumId": "3"], [level]),
            XNode("w:num", ["w:numId": "5"], [XNode("w:abstractNumId", ["w:val": "3"])]),
        ])
        package.set("word/numbering.xml", tree: numbering)
        _ = package.addRelationship(to: main, type: Docx.relBase + "numbering", target: "numbering.xml")
        package.addOverrideContentType(part: "word/numbering.xml", type: "numbering")
        return package.data()
    }

    private func body(_ data: Data) throws -> XNode {
        try XCTUnwrap(try OfficePackage(data: data).tree("word/document.xml")?.child("body"))
    }

    /// "text|formatting" of every run that has text.
    private func runs(_ paragraph: XNode) -> [String] {
        Docx.runs(of: paragraph).compactMap { item -> String? in
            let text = Docx.text(ofRun: item.run)
            if text.isEmpty { return nil }
            let names: [String] = (item.run.child("rPr")?.children ?? []).map { $0.name }
            return text + "|" + names.joined(separator: ",")
        }
    }

    private func save(_ data: Data, _ edit: (DocxEditor, [DocxEditor.EditableParagraph]) -> Void) throws -> Data {
        let editor = DocxEditor()
        let paras = try editor.load(data: data)
        edit(editor, paras)
        return try editor.save(mode: .copy).bytes
    }

    // MARK: Pictures

    func testViewerAndEditorSeeThePictures() throws {
        let data = try richDocx()
        let blocks = try DocxReader.read(data).blocks
        XCTAssertEqual(blocks[1], .paragraph(text: "Before the picture and after it", level: 0, bold: false, italic: false))
        guard case .picture(let shown) = blocks[2] else { return XCTFail("the picture comes after its text: \(blocks[2])") }
        XCTAssertEqual(shown.data, try png(.red))
        XCTAssertEqual(shown.widthPt, 120, accuracy: 0.01)
        XCTAssertEqual(shown.heightPt, 60, accuracy: 0.01)
        let count: Int = blocks.filter { if case .picture = $0 { return true } else { return false } }.count
        XCTAssertEqual(count, 2)
        XCTAssertNotNil(DocxPictureView.thumbnail(shown.data, maxPixels: 100))
        XCTAssertNil(DocxPictureView.thumbnail(Data("no picture".utf8), maxPixels: 100))

        let paras = try DocxEditor().load(data: data)
        XCTAssertEqual(paras.map { $0.pictures.count }, [0, 1, 0, 0, 0, 1, 0, 0])
        XCTAssertEqual(paras[5].text, "")
        XCTAssertEqual(DocxPictures.points("position:absolute;width:1.5in;height:36pt", "width"), 108, accuracy: 0.01)
        XCTAssertEqual(DocxPictures.points("width:20px", "height"), 0)
    }

    func testSignedFileShowsItsSignature() throws {
        let ink = try XCTUnwrap(SignatureRaster.fromPhoto(SignatureRaster.samplePhoto())?.pngData())
        let signed = try DocxSignatureStamper.stamp(docx: try richDocx(), png: ink)
        guard case .picture(let last)? = try DocxReader.read(signed).blocks.last else { return XCTFail("the signature is the last block") }
        XCTAssertEqual(last.data, ink)
        XCTAssertGreaterThan(last.widthPt, 100)
        XCTAssertEqual(try DocxEditor().load(data: signed).last?.pictures.count, 1)
    }

    // MARK: Saving loses nothing

    func testSavingWithoutAChangeWritesTheSameText() throws {
        let data = try richDocx()
        let saved = try save(data) { _, _ in }
        XCTAssertEqual(try body(saved).xml, try body(data).xml)
        // Writing a paragraph as it was changes nothing either.
        let touched = try save(data) { editor, paras in
            for item in paras { editor.update(item) }
        }
        XCTAssertEqual(try body(touched).xml, try body(data).xml)
    }

    func testEditedWordsKeepMixedFormattingPicturesAndBreaks() throws {
        let data = try richDocx()
        let saved = try save(data) { editor, paras in
            var mixed = paras[0]
            mixed.text = "Plain begin, bolder middle, red italic end!"
            editor.update(mixed)
            var picture = paras[1]
            picture.text = "Before our picture and after"
            editor.update(picture)
            var link = paras[4]
            link.text = "Next page\nour new site today"
            editor.update(link)
        }
        let paragraphs = try body(saved).all("p")
        XCTAssertEqual(runs(paragraphs[0]), ["Plain begin, |", "bolder middle|b", ", |", "red italic|i,color", " end!|"])
        XCTAssertEqual(Docx.text(of: paragraphs[1]), "Before our picture and after")
        XCTAssertNotNil(paragraphs[1].first("drawing"), "the picture is still in its paragraph")
        XCTAssertEqual(Docx.text(of: paragraphs[4]), "Next page\nour new site today")
        XCTAssertEqual(paragraphs[4].first("br")?.attr("type"), "page", "a page break stays one")
        XCTAssertEqual(paragraphs[4].first("hyperlink").map { Docx.text(of: $0) }, "our new site")
        // The rest is as it was.
        let before = try body(data)
        XCTAssertEqual(try body(saved).child("tbl")?.xml, before.child("tbl")?.xml)
        for index in [2, 3, 5, 6, 7] { XCTAssertEqual(paragraphs[index].xml, before.all("p")[index].xml, "paragraph \(index)") }
        XCTAssertEqual(DocxBuilder.pictureCount(saved), 2)
        XCTAssertEqual(try DocxReader.read(saved).blocks.contains(.listItem(text: "Step one", ordered: true)), true)
    }

    func testOneChangedFormattingLeavesTheOthersMixed() throws {
        let saved = try save(try richDocx()) { editor, paras in
            var mixed = paras[0]
            mixed.underline = true
            editor.update(mixed)
        }
        XCTAssertEqual(runs(try body(saved).all("p")[0]),
                       ["Plain start, |u", "bold middle|b,u", ", |u", "red italic|i,color,u", " end.|u"])
    }

    func testDuplicateHasTheSameRunsAndPicture() throws {
        let saved = try save(try richDocx()) { editor, paras in
            _ = editor.duplicate(0)
            _ = editor.duplicate(1)
            var changed = paras[0]
            changed.text = "Changed after the copy"
            editor.update(changed)
        }
        let paragraphs = try body(saved).all("p")
        XCTAssertEqual(paragraphs.count, 10)
        XCTAssertEqual(Docx.text(of: paragraphs[0]), "Changed after the copy")
        XCTAssertEqual(runs(paragraphs[1]), ["Plain start, |", "bold middle|b", ", |", "red italic|i,color", " end.|"])
        XCTAssertNil(paragraphs[1].attr("paraId"), "a number that must be there once")
        XCTAssertNotNil(paragraphs[3].first("drawing"), "the copy has the picture")
        XCTAssertNotEqual(paragraphs[3].first("docPr")?.attr("id"), paragraphs[2].first("docPr")?.attr("id"))
    }

    func testDeletingTheEndOfASectionKeepsTheSection() throws {
        let saved = try save(try richDocx()) { editor, _ in editor.delete(6) }
        let paragraphs = try body(saved).all("p")
        XCTAssertEqual(Docx.text(of: paragraphs[6]), "")
        XCTAssertEqual(paragraphs[6].first("cols")?.attr("num"), "2")
        XCTAssertEqual(Docx.text(of: paragraphs[7]), "Last line")
    }

    func testTextInAnEmptyAndAPictureParagraph() throws {
        let saved = try save(try richDocx()) { editor, paras in
            var picture = paras[5]
            picture.text = "Caption"
            editor.update(picture)
            var last = paras[7]
            last.text = ""
            editor.update(last)
        }
        let paragraphs = try body(saved).all("p")
        XCTAssertEqual(Docx.text(of: paragraphs[5]), "Caption")
        XCTAssertNotNil(paragraphs[5].first("drawing"))
        XCTAssertEqual(Docx.text(of: paragraphs[7]), "")
    }

    // MARK: Inserting a picture

    @MainActor
    func testInsertedPictureIsSavedAndCanBeUndone() throws {
        let url = try TestSupport.write(try richDocx(), "Pictures.docx", in: AppPaths.openedDir)
        let vm = EditorViewModel(recents: RecentFilesStore(defaults: TestSupport.defaults()))
        vm.load(url)
        let count = vm.paras.count
        let id = try XCTUnwrap(vm.insertPicture(afterId: vm.paras[0].id, ScanEngine.samplePage(1)))
        XCTAssertEqual(vm.paras.count, count + 1)
        XCTAssertEqual(vm.paras[1].id, id)
        vm.undo()
        XCTAssertEqual(vm.paras.count, count, "one step back takes the picture away")
        vm.redo()
        vm.duplicate(id)
        vm.save(isSubscribed: true, asCopy: false)
        XCTAssertEqual(vm.lastMessage, "Saved")

        let saved = try Data(contentsOf: url)
        XCTAssertEqual(DocxBuilder.pictureCount(saved), 4, "the two of the file, the new one and its copy")
        let paras = try DocxEditor().load(data: saved)
        XCTAssertEqual(paras.map { $0.pictures.count }, [0, 1, 1, 1, 0, 0, 0, 1, 0, 0])
        let picture = try XCTUnwrap(paras[1].pictures.first)
        XCTAssertNotNil(UIImage(data: picture.data))
        // 900 x 1200 pixels, made to fit 468 x 600 points.
        XCTAssertEqual(picture.heightPt, 600, accuracy: 0.1)
        XCTAssertEqual(picture.widthPt, 450, accuracy: 0.1)
        XCTAssertEqual(EditorViewModel.pageSize(pixels: CGSize(width: 100, height: 40)).width, 75, accuracy: 0.01, "small pictures stay small")
        // Saved a second time, nothing is there twice.
        vm.save(isSubscribed: true, asCopy: false)
        XCTAssertEqual(DocxBuilder.pictureCount(try Data(contentsOf: url)), 4)
    }

    // MARK: Find and replace

    func testFindListsEveryPlaceInOrder() throws {
        var paras = try DocxEditor().load(data: DocxBuilder.build([
            DocxBuilder.text("Oak shelf, oak table"), DocxBuilder.text("Pine"), DocxBuilder.text("😀 The OAK"),
        ]))
        XCTAssertEqual(DocxFind.matches("oak", in: paras), [
            FindMatch(paragraph: 0, location: 0, length: 3), FindMatch(paragraph: 0, location: 11, length: 3),
            FindMatch(paragraph: 2, location: 7, length: 3),
        ])
        XCTAssertEqual(DocxFind.matches("  ", in: paras), [])
        XCTAssertEqual(DocxFind.matches("birch", in: paras), [])
        XCTAssertEqual(DocxFind.ranges("aa", in: "aaaaa").count, 2, "places do not overlap")
        let long = "The quick brown fox jumps over the lazy dog and runs away from the farm"
        let place = FindMatch(paragraph: 0, location: 31, length: 3)
        let parts = DocxFind.snippet(place, in: long)
        XCTAssertEqual(parts.hit, "the")
        XCTAssertTrue(parts.before.hasPrefix("…") && parts.before.hasSuffix("jumps over "), parts.before)
        XCTAssertTrue(parts.after.hasPrefix(" lazy dog") && parts.after.hasSuffix("…"), parts.after)
        // After "oak" became "oak wood" the search goes on behind the new words.
        paras[0].text = "Oak wood shelf, oak table"
        let left = DocxFind.matches("oak", in: paras)
        XCTAssertEqual(DocxFind.indexAfter(FindMatch(paragraph: 0, location: 0, length: 3), newLength: 8, matches: left, paras: paras), 1)
        XCTAssertEqual(DocxFind.indexAfter(FindMatch(paragraph: 2, location: 7, length: 3), newLength: 3, matches: left, paras: paras), 0,
                       "after the last one comes the first")
    }

    @MainActor
    func testReplaceIsOneStepAndKeepsFormattingAndPictures() throws {
        let url = try TestSupport.write(try richDocx(), "Replace.docx", in: AppPaths.openedDir)
        let vm = EditorViewModel(recents: RecentFilesStore(defaults: TestSupport.defaults()))
        vm.load(url)
        let old = vm.paras.map { $0.text }
        XCTAssertEqual(vm.replaceAll("the", with: "THE"), 2)
        XCTAssertEqual(vm.lastMessage, "Replaced 2 matches")
        vm.undo()
        XCTAssertEqual(vm.paras.map { $0.text }, old, "one undo takes all of them back")
        XCTAssertEqual(vm.replaceAll("nowhere", with: "x"), 0)

        let match = try XCTUnwrap(DocxFind.matches("middle", in: vm.paras).first)
        vm.replace(match, with: "centre")
        vm.replaceAll("picture", with: "photo")
        vm.replaceAll("our site", with: "")
        vm.save(isSubscribed: true, asCopy: false)
        let paragraphs = try body(try Data(contentsOf: url)).all("p")
        XCTAssertEqual(runs(paragraphs[0]), ["Plain start, |", "bold centre|b", ", |", "red italic|i,color", " end.|"])
        XCTAssertEqual(Docx.text(of: paragraphs[1]), "Before the photo and after it")
        XCTAssertNotNil(paragraphs[1].first("drawing"))
        XCTAssertEqual(Docx.text(of: paragraphs[4]), "New page\n today")
    }

    // MARK: Font and size

    func testFontAndSizeGoToEveryRunAndBeatTheTheme() throws {
        var package = try OfficePackage(data: try richDocx())
        let root = try XCTUnwrap(package.tree("word/document.xml"))
        let themed = XNode("w:rFonts", ["w:asciiTheme": "minorHAnsi", "w:hAnsiTheme": "minorHAnsi", "w:eastAsia": "MS Mincho"])
        let last = try XCTUnwrap(root.child("body")?.all("p").last)
        last.children = [run("Themed", [themed])]
        package.set("word/document.xml", tree: root)

        let saved = try save(package.data()) { editor, paras in
            for index in [0, 7] {
                var item = paras[index]
                item.fontFamily = "Georgia"
                item.fontSize = 18
                editor.update(item)
            }
        }
        let paragraphs = try body(saved).all("p")
        XCTAssertEqual(runs(paragraphs[0]), ["Plain start, |rFonts,sz", "bold middle|rFonts,b,sz", ", |rFonts,sz",
                                             "red italic|rFonts,i,color,sz", " end.|rFonts,sz"])
        let fonts = try XCTUnwrap(paragraphs[7].first("rFonts"))
        XCTAssertEqual(fonts.attr("ascii"), "Georgia")
        XCTAssertEqual(fonts.attr("hAnsi"), "Georgia")
        XCTAssertNil(fonts.attr("asciiTheme"), "Word would use the theme's font instead")
        XCTAssertEqual(fonts.attr("eastAsia"), "MS Mincho", "the font for other scripts stays")
        let again = try DocxEditor().load(data: saved)
        XCTAssertEqual(again[0].fontFamily, "Georgia")
        XCTAssertEqual(again[0].fontSize, 18)

        // Back to the font of the document.
        let plain = try save(saved) { editor, paras in
            var item = paras[0]
            item.fontFamily = ""
            editor.update(item)
        }
        XCTAssertNil(try body(plain).all("p")[0].first("rFonts"))
    }

    @MainActor
    func testSizeOfTheDocumentIsTheDefault() throws {
        var package = try OfficePackage(data: try richDocx())
        let styles = try XCTUnwrap(package.tree("word/styles.xml"))
        styles.child("docDefaults")?.first("sz")?.setAttr("w:val", "22")
        package.set("word/styles.xml", tree: styles)
        let url = try TestSupport.write(package.data(), "Eleven.docx", in: AppPaths.openedDir)
        let vm = EditorViewModel(recents: RecentFilesStore(defaults: TestSupport.defaults()))
        vm.load(url)
        XCTAssertEqual(vm.defaultSize, 11)
        XCTAssertEqual(vm.paras[0].fontSize, 11)
        // A new paragraph goes on in the font of the one before it.
        var first = vm.paras[0]
        first.fontFamily = "Arial"
        vm.edit(first)
        vm.insertAfter(first.id)
        XCTAssertEqual(vm.paras[1].fontFamily, "Arial")
        XCTAssertEqual(vm.paras[1].fontSize, 11)
        XCTAssertTrue(DocxFormatBar.sizes.contains(11))
        XCTAssertEqual(Set(DocxFormatBar.fonts).count, DocxFormatBar.fonts.count)
    }

    func testChangesBetweenTwoTexts() {
        func hunks(_ a: String, _ b: String) -> [String] {
            DocxTextEdit.hunks(from: a, to: b).map { hunk -> String in
                var view = String.UnicodeScalarView()
                view.append(contentsOf: hunk.text)
                return "\(hunk.start)-\(hunk.end):" + String(view)
            }
        }
        XCTAssertEqual(hunks("same", "same"), [])
        XCTAssertEqual(hunks("Bold text", "Bolder text"), ["4-4:er"])
        // A word and one of the two spaces beside it.
        XCTAssertTrue([["4-8:"], ["3-7:"]].contains(hunks("one two three", "one three")))
        XCTAssertEqual(hunks("", "new"), ["0-0:new"])
        XCTAssertEqual(hunks("a b c", "x b y"), ["0-1:x", "4-5:y"], "two changes stay two")
        XCTAssertEqual(hunks("नमस्ते दुनिया", "नमस्ते भारत दुनिया").count, 1)
        // Whatever the change is, the paragraph has exactly the new text afterwards.
        let texts: [String] = ["", "a", "Hello world", "Hello, big world!\nNext\tline", "world Hello", "😀 smile", "Zürich – São Paulo", "-"]
        for old in texts where !old.isEmpty {
            for new in texts {
                let paragraph = XNode("w:p")
                // One run for every three characters.
                let scalars = Array(old.unicodeScalars)
                var at = 0
                while at < scalars.count {
                    var piece = String.UnicodeScalarView()
                    piece.append(contentsOf: scalars[at..<min(at + 3, scalars.count)])
                    paragraph.children.append(XNode("w:r", [:], DocxEditor.textNodes(String(piece), prefix: "w:")))
                    at += 3
                }
                XCTAssertTrue(DocxTextEdit.apply(new, to: paragraph, prefix: "w:"))
                XCTAssertEqual(Docx.text(of: paragraph), new, "from \"\(old)\"")
            }
        }
    }
}
