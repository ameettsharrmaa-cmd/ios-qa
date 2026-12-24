import XCTest
@testable import EarPages

final class EpubTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = try LibraryStore.makeStagingDirectory()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: Fixtures

    private let container = """
    <?xml version="1.0"?><container xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles>
    <rootfile full-path="OEBPS/book.opf" media-type="application/oebps-package+xml"/></rootfiles></container>
    """

    private func opf(extraItems: String = "", spineAttributes: String = "") -> String {
        """
        <?xml version="1.0"?><!DOCTYPE package [<!ENTITY x "y>">]>
        <package version="3.0"><metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
        <dc:title id="t">Salt &amp; Light</dc:title><dc:title>Second title</dc:title>
        <dc:creator>Ines Moor</dc:creator><dc:language>en-GB</dc:language><meta name="cover" content="pic"/></metadata>
        <manifest>
        <item id="one" href="text/one.xhtml" media-type="application/xhtml+xml"/>
        <item id="two" href="text/two%20b.xhtml" media-type="application/xhtml+xml"/>
        <item id="pic" href="pic.jpg" media-type="image/jpeg"/>\(extraItems)
        </manifest><spine\(spineAttributes)><itemref idref="one"/><itemref idref="two"/></spine></package>
        """
    }

    private let one = """
    <html><head><title>Not spoken</title><style>p > a { color: red }</style></head><body>
    <h1 id="c1">The Door</h1><p>One door, two&nbsp;coats,\n   blue.</p>
    <p>A note<a epub:type="noteref" href="#n1">12</a> here.</p>
    <h2 id="c2">The <i>Stairs</i></h2><p>Ninety&#45;two steps &mdash; counted.<br/>Aloud.</p></body></html>
    """
    private let two = "<html><body><p>The lamp was perfect.</p><script>var a = '<p>no</p>';</script></body></html>"

    private let nav = """
    <html><body><nav epub:type="landmarks"><ol><li><a href="text/one.xhtml">Wrong list</a></li></ol></nav>
    <nav epub:type="toc"><ol><li><a href="text/one.xhtml#c1">Chapter 1</a><ol>
    <li><a href="text/one.xhtml#c2">Chapter <b>2</b></a></li></ol></li>
    <li><a href="text/two%20b.xhtml">Chapter 3</a></li></ol></nav></body></html>
    """

    private let ncx = """
    <ncx><docTitle><text>Salt</text></docTitle><navMap><navPoint id="a"><navLabel><text>First part</text></navLabel>
    <content src="text/one.xhtml"/></navPoint></navMap></ncx>
    """

    private func makeBook(_ extra: [(name: String, text: String)], opf: String) throws -> EpubParser {
        let files: [(name: String, text: String)] = [
            (name: "mimetype", text: "application/epub+zip"),
            (name: "META-INF/container.xml", text: container),
            (name: "OEBPS/book.opf", text: opf),
            (name: "OEBPS/text/one.xhtml", text: one),
            (name: "OEBPS/text/two b.xhtml", text: two)
        ]
        return try EpubParser(archive: EPZipArchive(data: TestZip.archive(files + extra, deflate: true)))
    }

    private func chapters(_ book: EpubParser) throws -> [(title: String, text: String)] {
        let writer = ChapterWriter(directory: directory)
        try book.writeChapters(to: writer, progress: { _ in })
        return try writer.finish().map { chapter in
            let text = try XCTUnwrap(LibraryStore.readChapter(directory.appendingPathComponent(chapter.file)))
            XCTAssertEqual((text as NSString).length, chapter.length)
            return (title: chapter.title, text: text)
        }
    }

    // MARK: Tests

    func testNavContentsMetadataAndText() throws {
        let item = "<item id=\"nav\" href=\"nav.xhtml\" media-type=\"application/xhtml+xml\" properties=\"nav\"/>"
        let book = try makeBook([(name: "OEBPS/nav.xhtml", text: nav)], opf: opf(extraItems: item))
        XCTAssertEqual(book.title, "Salt & Light")
        XCTAssertEqual(book.author, "Ines Moor")
        XCTAssertEqual(book.language, "en-GB")
        XCTAssertEqual(book.coverPath, "OEBPS/pic.jpg")
        XCTAssertEqual(book.spine, ["OEBPS/text/one.xhtml", "OEBPS/text/two b.xhtml"])
        XCTAssertEqual(book.toc.map(\.title), ["Chapter 1", "Chapter 2", "Chapter 3"])
        XCTAssertEqual(book.toc.map(\.depth), [1, 2, 1])

        let result = try chapters(book)
        XCTAssertEqual(result.map(\.title), ["Chapter 1", "Chapter 2", "Chapter 3"])
        XCTAssertEqual(result[0].text, "The Door\nOne door, two coats, blue.\nA note here.")
        XCTAssertEqual(result[1].text, "The Stairs\nNinety-two steps — counted.\nAloud.")
        XCTAssertEqual(result[2].text, "The lamp was perfect.")
    }

    func testNCXContentsKeepUnlistedFilesInThePreviousChapter() throws {
        let item = "<item id=\"toc\" href=\"toc.ncx\" media-type=\"application/x-dtbncx+xml\"/>"
        let book = try makeBook([(name: "OEBPS/toc.ncx", text: ncx)],
                            opf: opf(extraItems: item, spineAttributes: " toc=\"toc\""))
        let result = try chapters(book)
        XCTAssertEqual(result.map(\.title), ["First part"])
        XCTAssertTrue(result[0].text.hasSuffix("Aloud.\nThe lamp was perfect."))
    }

    func testWithoutContentsUsesHeadings() throws {
        let result = try chapters(try makeBook([], opf: opf()))
        XCTAssertEqual(result.map(\.title), ["The Door", "Section 2"])
    }

    func testDRMIsRefusedButFontScramblingIsNot() throws {
        func encryption(_ algorithm: String) -> String {
            "<encryption><enc:EncryptedData><enc:EncryptionMethod Algorithm=\"\(algorithm)\"/></enc:EncryptedData></encryption>"
        }
        let name = "META-INF/encryption.xml"
        XCTAssertThrowsError(try makeBook([(name: name, text: encryption("http://www.w3.org/2001/04/xmlenc#aes128-cbc"))],
                                      opf: opf())) { error in
            XCTAssertEqual(error as? EPImportError, .protectedBook)
        }
        XCTAssertNoThrow(try makeBook([(name: name, text: encryption("http://www.idpf.org/2008/embedding"))], opf: opf()))
    }

    func testMissingSpineFileIsCountedNotFatal() throws {
        let files: [(name: String, text: String)] = [
            (name: "META-INF/container.xml", text: container), (name: "OEBPS/book.opf", text: opf()),
            (name: "OEBPS/text/one.xhtml", text: one)
        ]
        let book = try EpubParser(archive: EPZipArchive(data: TestZip.archive(files)))
        XCTAssertEqual(try chapters(book).count, 1)
        XCTAssertEqual(book.skippedFiles, 1)
    }

    func testLinksNeverLeaveTheArchive() {
        XCTAssertEqual(EpubParser.resolve("../a/b.xhtml#x", from: "OEBPS/text")?.path, "OEBPS/a/b.xhtml")
        XCTAssertEqual(EpubParser.resolve("../a/b.xhtml#x", from: "OEBPS/text")?.fragment, "x")
        XCTAssertEqual(EpubParser.resolve("./c%20d.html", from: "")?.path, "c d.html")
        XCTAssertNil(EpubParser.resolve("../../../etc/passwd", from: "OEBPS"))
        XCTAssertNil(EpubParser.resolve("..%2F..%2Fsecret", from: "OEBPS"))
        XCTAssertNil(EpubParser.resolve("https://example.com/a.html", from: "OEBPS"))
        XCTAssertNil(EpubParser.resolve("#here", from: "OEBPS"))
    }

    func testDamagedArchivesThrowInsteadOfCrashing() throws {
        XCTAssertThrowsError(try EPZipArchive(data: Data("not a zip".utf8)))
        let files: [(name: String, text: String)] = [(name: "a.txt", text: String(repeating: "hello ", count: 200))]
        let good = TestZip.archive(files, deflate: true)
        XCTAssertEqual(try EPZipArchive(data: good).data(named: "A.TXT")?.count, 1200)
        for cut in stride(from: 0, to: good.count, by: 7) {
            XCTAssertThrowsError(try EPZipArchive(data: Data(good.prefix(cut))))
        }
        for index in good.indices {
            var broken = good
            broken[index] = 0xFF
            // Any result is fine as long as it doesn't crash or return wrong text.
            if let data = try? EPZipArchive(data: broken).data(named: "a.txt") {
                XCTAssertEqual(data.count, 1200)
            }
        }
    }

    func testScannerSurvivesBrokenMarkup() {
        for text in ["<", "<p", "<p a", "<p a=", "<p a='", "</", "<!", "<!--", "<![CDATA[x", "<?", "a < b & c", "<p = >x"] {
            var events = 0
            MarkupScanner.scan(Array(text.utf8)) { _ in events += 1 }
            XCTAssertLessThan(events, 6)
        }
        XCTAssertEqual(MarkupText.convert(Array("a < b &amp; c &#x1F600; &nope;".utf8)).text, "a < b & c 😀 &nope;")
    }

    func testVeryLongChapterIsSplitIntoParts() throws {
        let writer = ChapterWriter(directory: directory)
        try writer.begin("Long")
        let paragraph = String(repeating: "word ", count: 2_000)
        for _ in 0..<10 { try writer.append(paragraph) }
        try writer.begin("Empty")
        let chapters = try writer.finish()
        XCTAssertEqual(chapters.map(\.title), ["Long", "Long · 2", "Long · 3", "Long · 4"].prefix(chapters.count).map { $0 })
        XCTAssertGreaterThan(chapters.count, 1)
        XCTAssertTrue(chapters.allSatisfy { $0.length <= ChapterWriter.partLimit })
    }
}
