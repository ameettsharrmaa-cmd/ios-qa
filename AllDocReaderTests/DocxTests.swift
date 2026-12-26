import XCTest
import UIKit
@testable import AllDocReader

/// The Word reader, editor, builder and signature stamper. The cases follow the Android instrumented tests
/// (DocxEditorTest, DocxPipelineTest, Phase3Test): every save is checked by reading the produced file again.
final class DocxTests: RootedTestCase {

    private func makeDocx(_ paragraphs: String...) -> Data {
        DocxBuilder.build(paragraphs.map { DocxBuilder.text($0) })
    }

    /// Three paragraphs; the third has two runs: "Bold " (bold) and "and italic" (italic).
    private func mixedDocx() throws -> Data {
        var package = try OfficePackage(data: makeDocx("Alpha paragraph", "Beta paragraph"))
        let root = try XCTUnwrap(package.tree("word/document.xml"))
        let body = try XCTUnwrap(root.child("body"))
        let bold = XNode("w:r", [:], [XNode("w:rPr", [:], [XNode("w:b")]), XNode("w:t", ["xml:space": "preserve"], [], text: "Bold ")])
        let italic = XNode("w:r", [:], [XNode("w:rPr", [:], [XNode("w:i")]), XNode("w:t", ["xml:space": "preserve"], [], text: "and italic")])
        DocxEditor.appendToBody(XNode("w:p", [:], [bold, italic]), body: body)
        package.set("word/document.xml", tree: root)
        return package.data()
    }

    /// The body paragraphs of a saved file, as XML nodes.
    private func paragraphs(_ data: Data) throws -> [XNode] {
        let package = try OfficePackage(data: data)
        let root = try XCTUnwrap(package.tree("word/document.xml"))
        return try XCTUnwrap(root.child("body")).all("p")
    }

    private func texts(_ data: Data) throws -> [String] {
        try paragraphs(data).map { Docx.text(of: $0) }
    }

    private func reload(_ data: Data) throws -> [DocxEditor.EditableParagraph] {
        try DocxEditor().load(data: data)
    }

    // MARK: Reader

    func testDocxOpensAndRenders() throws {
        let content = try DocxReader.read(makeDocx("First paragraph hello", "", "Second paragraph world"))
        XCTAssertEqual(content.blocks.count, 2, "empty paragraphs are skipped")
        let text = DocxReader.plainText(content)
        XCTAssertTrue(text.contains("First paragraph hello"), text)
        XCTAssertTrue(text.contains("Second paragraph world"), text)
    }

    func testReaderSeesHeadingsTablesBoldAndItalic() throws {
        let data = DocxBuilder.build([
            .paragraph("Plan", bold: true, italic: false, heading: 1),
            .paragraph("Goals", bold: false, italic: false, heading: 2),
            .paragraph("slanted", bold: false, italic: true, heading: 0),
            .table([["Channel", "Amount"], ["Posters", "250"]]),
            .pageBreak,
            DocxBuilder.text("After the break"),
        ])
        let blocks = try DocxReader.read(data).blocks
        XCTAssertEqual(blocks[0], .paragraph(text: "Plan", level: 1, bold: true, italic: false))
        XCTAssertEqual(blocks[1], .paragraph(text: "Goals", level: 2, bold: false, italic: false))
        XCTAssertEqual(blocks[2], .paragraph(text: "slanted", level: 0, bold: false, italic: true))
        XCTAssertEqual(blocks[3], .table(rows: [["Channel", "Amount"], ["Posters", "250"]]))
        XCTAssertEqual(blocks.last, .paragraph(text: "After the break", level: 0, bold: false, italic: false))
        XCTAssertEqual(DocxReader.plainText(DocumentContent(blocks: [blocks[3]])), "Channel | Amount\nPosters | 250")
        XCTAssertEqual(Docx.headingLevel(style: "Title", deep: true), 1)
        XCTAssertEqual(Docx.headingLevel(style: "Heading5", deep: true), 4)
        XCTAssertEqual(Docx.headingLevel(style: "Heading5", deep: false), 0)
        XCTAssertEqual(Docx.headingLevel(style: "NormalWeb", deep: true), 0)
    }

    func testNotAWordFileIsAnErrorNotACrash() {
        XCTAssertThrowsError(try DocxReader.read(Data("plain text".utf8)))
        XCTAssertThrowsError(try DocxEditor().load(data: Data([0xD0, 0xCF, 0x11, 0xE0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22])))
        XCTAssertThrowsError(try DocxEditor().save(mode: .copy), "save before load")
    }

    // MARK: Editor: text and character formatting

    func testEditTextAndBoldPersistOnReopen() throws {
        let editor = DocxEditor()
        var paras = try editor.load(data: makeDocx("Original text", "Second line"))
        paras[0].text = "Changed text"
        paras[0].bold = true
        paras[0].italic = true
        editor.update(paras[0])
        let saved = try editor.save(mode: .copy).bytes
        let again = try reload(saved)
        XCTAssertEqual(again[0].text, "Changed text")
        XCTAssertEqual(again[1].text, "Second line") // untouched kept
        XCTAssertTrue(again[0].bold, "bold should persist")
        XCTAssertTrue(again[0].italic, "italic should persist")
        XCTAssertFalse(again[1].bold)
    }

    func testUntouchedParagraphsUnchanged() throws {
        let editor = DocxEditor()
        var paras = try editor.load(data: makeDocx("Alpha", "Beta", "Gamma"))
        paras[1].text = "Beta-edited"
        editor.update(paras[1])
        XCTAssertEqual(try texts(try editor.save(mode: .copy).bytes), ["Alpha", "Beta-edited", "Gamma"])
    }

    func testUndoRedoRestoresState() throws {
        let editor = DocxEditor()
        try editor.load(data: makeDocx("One", "Two"))
        let snapshot = editor.snapshot()
        editor.insertAfter(0)
        XCTAssertEqual(editor.current().count, 3)
        editor.restore(snapshot)
        XCTAssertEqual(editor.current().count, 2)
        XCTAssertEqual(editor.current()[0].text, "One")
    }

    func testCharacterFormattingPersistsOnReopen() throws {
        let editor = DocxEditor()
        var paras = try editor.load(data: makeDocx("Formatted line"))
        paras[0].strikethrough = true
        paras[0].vertAlign = .superscript
        paras[0].highlight = "yellow"
        paras[0].fontFamily = "Arial"
        paras[0].underline = true
        editor.update(paras[0])
        let again = try reload(try editor.save(mode: .copy).bytes)
        XCTAssertTrue(again[0].strikethrough, "strikethrough persists")
        XCTAssertEqual(again[0].vertAlign, .superscript, "superscript persists")
        XCTAssertEqual(again[0].highlight, "yellow", "highlight persists")
        XCTAssertEqual(again[0].fontFamily, "Arial", "font family persists")
        XCTAssertTrue(again[0].underline)
        XCTAssertEqual(again[0].text, "Formatted line")
    }

    func testFullFormattingPipeline() throws {
        let editor = DocxEditor()
        var paras = try editor.load(data: makeDocx("First paragraph hello", "Second paragraph world"))
        XCTAssertEqual(paras.count, 2)
        XCTAssertEqual(paras[0].text, "First paragraph hello")
        XCTAssertEqual(paras[0].fontSize, 12)
        XCTAssertEqual(paras[0].colorHex, "000000")
        paras[0].text = "Edited bold underlined centered"
        paras[0].bold = true
        paras[0].italic = true
        paras[0].underline = true
        paras[0].align = .center
        paras[0].fontSize = 18
        paras[0].colorHex = "D83933"
        editor.update(paras[0])
        let bytes = try editor.save(mode: .copy).bytes
        XCTAssertFalse(bytes.isEmpty, "save produced empty bytes")
        let again = try reload(bytes)
        XCTAssertEqual(again[0].align, .center, "alignment not saved")
        XCTAssertEqual(again[0].text, "Edited bold underlined centered", "text not saved")
        XCTAssertTrue(again[0].bold, "bold not saved")
        XCTAssertTrue(again[0].italic, "italic not saved")
        XCTAssertTrue(again[0].underline, "underline not saved")
        XCTAssertEqual(again[0].colorHex, "D83933", "color not saved")
        XCTAssertEqual(again[0].fontSize, 18, "font size not saved")
        XCTAssertEqual(again[1].text, "Second paragraph world")
        // Switching the formatting off again is saved too.
        let second = DocxEditor()
        var back = try second.load(data: bytes)
        back[0].bold = false
        back[0].underline = false
        back[0].align = .right
        second.update(back[0])
        let plain = try reload(try second.save(mode: .copy).bytes)
        XCTAssertFalse(plain[0].bold)
        XCTAssertFalse(plain[0].underline)
        XCTAssertTrue(plain[0].italic)
        XCTAssertEqual(plain[0].align, .right)
    }

    func testTextWithLineBreaksAndTabs() throws {
        let editor = DocxEditor()
        var paras = try editor.load(data: makeDocx("x"))
        paras[0].text = "line one\nline\ttwo & <three>"
        editor.update(paras[0])
        XCTAssertEqual(try reload(try editor.save(mode: .copy).bytes)[0].text, "line one\nline\ttwo & <three>")
    }

    // MARK: Editor: lists and headings

    func testBulletListPersistsOnReopen() throws {
        let editor = DocxEditor()
        var paras = try editor.load(data: makeDocx("First item", "Plain"))
        paras[0].listType = .bullet
        editor.update(paras[0])
        let bytes = try editor.save(mode: .copy).bytes
        let again = try reload(bytes)
        XCTAssertEqual(again[0].listType, .bullet, "format is bullet")
        XCTAssertEqual(again[0].text, "First item")
        XCTAssertEqual(again[1].listType, DocxEditor.ListType.none)
        XCTAssertNotNil(Docx.numID(of: try paragraphs(bytes)[0]), "bullet paragraph has a numId")
        XCTAssertEqual(try DocxReader.read(bytes).blocks[0], .listItem(text: "First item", ordered: false))
        // Taking the list away again.
        let second = DocxEditor()
        var back = try second.load(data: bytes)
        back[0].listType = .none
        second.update(back[0])
        XCTAssertEqual(try reload(try second.save(mode: .copy).bytes)[0].listType, DocxEditor.ListType.none)
    }

    func testNumberedListPersistsOnReopen() throws {
        let editor = DocxEditor()
        var paras = try editor.load(data: makeDocx("Step one", "Step two"))
        paras[0].listType = .number
        paras[1].listType = .number
        editor.update(paras[0])
        editor.update(paras[1])
        let bytes = try editor.save(mode: .copy).bytes
        let again = try reload(bytes)
        XCTAssertEqual(again[0].listType, .number)
        XCTAssertEqual(again[1].listType, .number)
        XCTAssertEqual(try DocxReader.read(bytes).blocks[1], .listItem(text: "Step two", ordered: true))
        let nodes = try paragraphs(bytes)
        XCTAssertEqual(Docx.numID(of: nodes[0]), Docx.numID(of: nodes[1]), "both items are in the same list")
    }

    func testHeadingStylePersistsOnReopen() throws {
        let editor = DocxEditor()
        var paras = try editor.load(data: makeDocx("Section title", "Body"))
        paras[0].heading = 2
        paras[0].bold = true
        paras[0].fontSize = 18
        editor.update(paras[0])
        let bytes = try editor.save(mode: .copy).bytes
        XCTAssertEqual(Docx.styleID(of: try paragraphs(bytes)[0]), "Heading2")
        let again = try reload(bytes)
        XCTAssertEqual(again[0].heading, 2)
        XCTAssertTrue(again[0].bold)
        XCTAssertEqual(try DocxReader.read(bytes).blocks[0], .paragraph(text: "Section title", level: 2, bold: true, italic: false))
        // Back to Normal.
        let second = DocxEditor()
        var back = try second.load(data: bytes)
        back[0].heading = 0
        second.update(back[0])
        XCTAssertEqual(try reload(try second.save(mode: .copy).bytes)[0].heading, 0)
    }

    /// A heading keeps the look of its style when only its text is edited (see INVENTORY, difference 7).
    func testEditingAHeadingLeavesItsStyleAlone() throws {
        let data = DocxBuilder.build([.paragraph("Title here", bold: false, italic: false, heading: 1), DocxBuilder.text("Body")])
        let editor = DocxEditor()
        var paras = try editor.load(data: data)
        XCTAssertEqual(paras[0].heading, 1)
        paras[0].text = "Title changed"
        editor.update(paras[0])
        let node = try paragraphs(try editor.save(mode: .copy).bytes)[0]
        XCTAssertEqual(Docx.styleID(of: node), "Heading1")
        XCTAssertEqual(Docx.text(of: node), "Title changed")
        let props = Docx.runs(of: node).first?.run.child("rPr")
        XCTAssertNil(props?.child("sz"), "no size is forced on the heading")
        XCTAssertNil(props?.child("color"), "no colour is forced on the heading")
        XCTAssertNil(props?.child("b"), "bold is not switched off")
    }

    // MARK: Editor: structure

    func testEditingOneParagraphPreservesUntouchedRuns() throws {
        let editor = DocxEditor()
        var paras = try editor.load(data: try mixedDocx())
        XCTAssertEqual(paras.map { $0.text }, ["Alpha paragraph", "Beta paragraph", "Bold and italic"])
        XCTAssertTrue(paras[2].bold, "the first run of the third paragraph is bold")
        paras[0].text = "Alpha EDITED"
        editor.update(paras[0])
        let nodes = try paragraphs(try editor.save(mode: .copy).bytes)
        XCTAssertEqual(Docx.text(of: nodes[0]), "Alpha EDITED")
        XCTAssertEqual(Docx.text(of: nodes[1]), "Beta paragraph")
        let runs = Docx.runs(of: nodes[2])
        XCTAssertEqual(runs.count, 2, "untouched paragraph lost its run split")
        XCTAssertEqual(Docx.text(ofRun: runs[0].run), "Bold ")
        XCTAssertTrue(Docx.isOn(runs[0].run.child("rPr")?.child("b")), "bold run lost bold")
        XCTAssertEqual(Docx.text(ofRun: runs[1].run), "and italic")
        XCTAssertTrue(Docx.isOn(runs[1].run.child("rPr")?.child("i")), "italic run lost italic")
        XCTAssertFalse(Docx.isOn(runs[1].run.child("rPr")?.child("b")))
    }

    func testFormattingOnlyEditKeepsRunBoundaries() throws {
        let editor = DocxEditor()
        var paras = try editor.load(data: try mixedDocx())
        paras[2].underline = true
        editor.update(paras[2])
        let runs = Docx.runs(of: try paragraphs(try editor.save(mode: .copy).bytes)[2])
        XCTAssertEqual(runs.count, 2, "run boundaries collapsed")
        XCTAssertEqual(runs.map { Docx.text(ofRun: $0.run) }.joined(), "Bold and italic")
        XCTAssertEqual(runs[1].run.child("rPr")?.child("u")?.attr("val"), "single")
    }

    func testInsertParagraphLandsInRightPlace() throws {
        let editor = DocxEditor()
        let paras = try editor.load(data: try mixedDocx())
        var inserted = editor.insertAfter(paras[0].id)
        inserted.text = "Inserted line"
        editor.update(inserted)
        XCTAssertEqual(try texts(try editor.save(mode: .copy).bytes),
                       ["Alpha paragraph", "Inserted line", "Beta paragraph", "Bold and italic"])
    }

    func testInsertAtEndGoesBeforeTheSectionProperties() throws {
        let editor = DocxEditor()
        let paras = try editor.load(data: makeDocx("First"))
        var inserted = editor.insertAfter(paras[0].id)
        inserted.text = "Inserted paragraph"
        editor.update(inserted)
        let bytes = try editor.save(mode: .copy).bytes
        XCTAssertEqual(try texts(bytes), ["First", "Inserted paragraph"])
        let body = try XCTUnwrap(try OfficePackage(data: bytes).tree("word/document.xml")?.child("body"))
        XCTAssertEqual(body.children.last?.name, "sectPr")
    }

    func testDeleteParagraphRemovesIt() throws {
        let editor = DocxEditor()
        let paras = try editor.load(data: try mixedDocx())
        editor.delete(paras[1].id)
        XCTAssertEqual(try texts(try editor.save(mode: .copy).bytes), ["Alpha paragraph", "Bold and italic"])
    }

    func testDuplicateParagraphCopiesIt() throws {
        let editor = DocxEditor()
        let paras = try editor.load(data: try mixedDocx())
        XCTAssertNotNil(editor.duplicate(paras[0].id))
        XCTAssertNil(editor.duplicate(999))
        XCTAssertEqual(try texts(try editor.save(mode: .copy).bytes),
                       ["Alpha paragraph", "Alpha paragraph", "Beta paragraph", "Bold and italic"])
    }

    func testInsertHyperlinkPersistsOnReopen() throws {
        let editor = DocxEditor()
        let paras = try editor.load(data: makeDocx("Intro"))
        var link = editor.insertAfter(paras[0].id)
        link.text = "Example site"
        link.linkUrl = "https://example.com/page?a=1&b=2"
        link.underline = true
        link.colorHex = "1A56DB"
        editor.update(link)
        let bytes = try editor.save(mode: .copy).bytes
        let package = try OfficePackage(data: bytes)
        let document = try XCTUnwrap(package.tree("word/document.xml"))
        let hyperlink = try XCTUnwrap(document.first("hyperlink"), "a hyperlink should exist")
        let relID = try XCTUnwrap(hyperlink.attr("id"))
        let rels = try XCTUnwrap(package.tree("word/_rels/document.xml.rels"))
        let rel = try XCTUnwrap(rels.all("Relationship").first { $0.attr("Id") == relID })
        XCTAssertEqual(rel.attr("Target"), "https://example.com/page?a=1&b=2")
        XCTAssertEqual(rel.attr("TargetMode"), "External")
        XCTAssertEqual(try texts(bytes), ["Intro", "Example site"], "link text present")
        XCTAssertTrue(try reload(bytes)[1].underline)
    }

    func testInsertTablePersistsOnReopen() throws {
        let editor = DocxEditor()
        let paras = try editor.load(data: makeDocx("Before table", "After table"))
        var table = editor.insertAfter(paras[0].id)
        table.text = "Table 3×2"
        table.tableRows = 3
        table.tableCols = 2
        editor.update(table)
        XCTAssertTrue(table.isTable)
        let bytes = try editor.save(mode: .copy).bytes
        let blocks = try DocxReader.read(bytes).blocks
        XCTAssertEqual(blocks.count, 3)
        XCTAssertEqual(blocks[0], .paragraph(text: "Before table", level: 0, bold: false, italic: false))
        guard case .table(let rows) = blocks[1] else { return XCTFail("document should contain a table after the first paragraph") }
        XCTAssertEqual(rows.count, 3, "rows")
        XCTAssertEqual(rows[0].count, 2, "cols")
        XCTAssertEqual(blocks[2], .paragraph(text: "After table", level: 0, bold: false, italic: false))
        XCTAssertEqual(try texts(bytes), ["Before table", "After table"])
    }

    func testSaveAsCopyDoesNotWriteOriginalAndOverwriteDoes() throws {
        let url = try TestSupport.write(makeDocx("Original"), "doc.docx", in: AppPaths.openedDir)
        let editor = DocxEditor()
        var paras = try editor.load(url: url)
        paras[0].text = "copy mode"
        editor.update(paras[0])
        let copy = try editor.save(mode: .copy)
        XCTAssertFalse(copy.wroteToOriginal, "COPY must not overwrite original")
        XCTAssertEqual(try texts(copy.bytes), ["copy mode"])
        XCTAssertEqual(try texts(try Data(contentsOf: url)), ["Original"])
        let over = try editor.save(mode: .overwrite)
        XCTAssertTrue(over.wroteToOriginal)
        XCTAssertEqual(try texts(try Data(contentsOf: url)), ["copy mode"])
    }

    /// On Android a second Save inserts new paragraphs again. Here every save starts from the loaded file.
    func testSavingTwiceDoesNotRepeatInserts() throws {
        let url = try TestSupport.write(makeDocx("One", "Two"), "twice.docx", in: AppPaths.openedDir)
        let editor = DocxEditor()
        let paras = try editor.load(url: url)
        var inserted = editor.insertAfter(paras[0].id)
        inserted.text = "New"
        editor.update(inserted)
        editor.delete(paras[1].id)
        _ = try editor.save(mode: .overwrite)
        var first = editor.current()[0]
        first.text = "One changed"
        editor.update(first)
        _ = try editor.save(mode: .overwrite)
        XCTAssertEqual(try texts(try Data(contentsOf: url)), ["One changed", "New"])
    }

    // MARK: Signature and scan export

    func testSignatureEmbedsImageInDocx() throws {
        let png = SignatureRaster.toPNG(strokes: [[CGPoint(x: 10, y: 10), CGPoint(x: 200, y: 60), CGPoint(x: 60, y: 90)]], width: 300, height: 120)
        XCTAssertFalse(png.isEmpty)
        let source = makeDocx("Agreement text")
        XCTAssertEqual(DocxBuilder.pictureCount(source), 0)
        let signed = try DocxSignatureStamper.stamp(docx: source, png: png)
        XCTAssertEqual(DocxBuilder.pictureCount(signed), 1, "docx should contain an embedded picture")
        let all = try texts(signed)
        XCTAssertTrue(all.contains { $0.contains("Agreement text") })
        XCTAssertTrue(all.contains { $0.contains("Signed") }, "caption present")
        let package = try OfficePackage(data: signed)
        let document = try XCTUnwrap(package.tree("word/document.xml"))
        let blip = try XCTUnwrap(document.first("blip"))
        let rels = package.relationships(of: "word/document.xml")
        let target = try XCTUnwrap(rels[try XCTUnwrap(blip.attr("embed"))])
        XCTAssertEqual(package.files[target], png, "the picture part is the signature")
        XCTAssertTrue(String(decoding: try XCTUnwrap(package.files["[Content_Types].xml"]), as: UTF8.self).contains("image/png"))
        XCTAssertEqual(try XCTUnwrap(document.child("body")).children.last?.name, "sectPr")
        // Signing twice keeps both pictures.
        XCTAssertEqual(DocxBuilder.pictureCount(try DocxSignatureStamper.stamp(docx: signed, png: png)), 2)
        // The signed file still opens in the editor.
        XCTAssertEqual(try reload(signed).first?.text, "Agreement text")
    }

    func testScanToWordUsesTextOrThePagePicture() throws {
        let page = ScanEngine.samplePage(1)
        let withText = ScanEngine.buildDocx(pages: [page, page], ocrTexts: ["Workshop notes\nThe oak shelf", "second page text"])
        let lines = try texts(withText)
        XCTAssertEqual(lines.first, ScanEngine.ocrNote)
        XCTAssertTrue(lines.contains("Page 1"))
        XCTAssertTrue(lines.contains("Page 2"))
        XCTAssertTrue(lines.contains("The oak shelf"))
        XCTAssertEqual(DocxBuilder.pictureCount(withText), 0)

        let withoutText = ScanEngine.buildDocx(pages: [page], ocrTexts: ["  ab "])
        XCTAssertTrue(try texts(withoutText).contains(ScanEngine.noTextNote))
        XCTAssertFalse(try texts(withoutText).contains("Page 1"), "one page has no page heading")
        XCTAssertEqual(DocxBuilder.pictureCount(withoutText), 1)
        XCTAssertNoThrow(try DocxReader.read(withoutText))
    }

    // MARK: View model

    @MainActor
    func testEditorViewModelFlow() throws {
        let store = RecentFilesStore(defaults: TestSupport.defaults())
        let url = try TestSupport.write(makeDocx("First", "Second"), "Report.docx", in: AppPaths.openedDir)
        let vm = EditorViewModel(recents: store)
        vm.load(url)
        XCTAssertEqual(vm.fileName, "Report.docx")
        XCTAssertEqual(vm.paras.count, 2)
        XCTAssertEqual(store.all().first?.name, "Report.docx", "opening in the editor records the file")
        XCTAssertFalse(vm.canUndo)

        var first = vm.paras[0]
        first.text = "First!"
        vm.edit(first)
        first.text = "First!!"
        vm.edit(first)
        XCTAssertTrue(vm.canUndo)
        vm.undo()
        XCTAssertEqual(vm.paras[0].text, "First", "typing in one paragraph is one undo step")
        XCTAssertTrue(vm.canRedo)
        vm.redo()
        XCTAssertEqual(vm.paras[0].text, "First!!")

        vm.insertLink(afterId: vm.paras[0].id, text: "", url: "https://example.com")
        XCTAssertEqual(vm.paras[1].text, "https://example.com", "an empty link text shows the address")
        XCTAssertEqual(vm.paras[1].colorHex, "1A56DB")
        vm.insertTable(afterId: vm.paras[1].id, rows: 2, cols: 3)
        XCTAssertEqual(vm.paras[2].text, "Table 2×3")
        vm.duplicate(vm.paras[0].id)
        XCTAssertEqual(vm.paras.count, 5)
        vm.delete(vm.paras[1].id)
        XCTAssertEqual(vm.paras.count, 4)
        vm.insertAfter(vm.paras[3].id)
        XCTAssertEqual(vm.paras.count, 5)
        XCTAssertEqual(vm.suggestedName(), "Report (edited).docx")

        vm.save(isSubscribed: true, asCopy: true)
        XCTAssertTrue((vm.lastMessage ?? "").hasPrefix("Saved a copy: edited_"), vm.lastMessage ?? "")
        vm.save(isSubscribed: true, asCopy: false)
        XCTAssertEqual(vm.lastMessage, "Saved")
        XCTAssertEqual(try texts(try Data(contentsOf: url)).first, "First!!")

        vm.downloadAsWord(isSubscribed: true)
        XCTAssertEqual(vm.lastMessage, "Saved to Downloads: Report.docx")
        XCTAssertTrue(FileManager.default.fileExists(atPath: AppPaths.downloadsDir.appendingPathComponent("Report.docx").path))

        let shared = try XCTUnwrap(vm.exportCopyFile())
        XCTAssertTrue(shared.lastPathComponent.hasPrefix("Report_"))
        let saveAs = try XCTUnwrap(vm.fileForSaveAs(isSubscribed: true))
        XCTAssertEqual(saveAs.lastPathComponent, "Report (edited).docx")
        vm.didSaveAs()
        XCTAssertEqual(vm.lastMessage, "Saved As ✓")

        let stroke = [CGPoint(x: 5, y: 5), CGPoint(x: 120, y: 40)]
        let signed = try XCTUnwrap(vm.addSignature(strokes: [stroke], canvasW: 200, canvasH: 80))
        XCTAssertEqual(vm.lastMessage, "Signature added ✓")
        XCTAssertEqual(DocxBuilder.pictureCount(try Data(contentsOf: signed)), 1)

        // With the paywall on and no subscription, saving asks for the subscription instead.
        var asked = 0
        vm.requireSubscription = { asked += 1 }
        vm.save(isSubscribed: false, asCopy: false)
        vm.downloadAsWord(isSubscribed: false)
        XCTAssertNil(vm.fileForSaveAs(isSubscribed: false))
        XCTAssertEqual(asked, 3)
    }
}
