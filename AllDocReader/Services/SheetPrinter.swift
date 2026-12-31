import Foundation
import PDFKit
import WebKit

/// Every sheet of a workbook as PDF pages. WebKit shows one sheet at a time in a frame, with a tab for each: every
/// sheet is opened in turn and printed in full, under its name.
@MainActor
enum SheetPrinter {
    /// A part of the web page as a PDF of one page.
    typealias Picture = (CGRect) async throws -> Data

    /// Nil when there are no tabs: a single sheet is on the page as it is.
    static func pages(in web: WKWebView, picture: Picture) async throws -> Data? {
        let names = (await run("return document.getElementById('SheetFrame') ? Array.from(document.querySelectorAll('.TabView')).map(t => t.textContent.trim()) : []", in: web) as? [String]) ?? []
        guard names.count > 1 else { return nil }
        let all = PDFDocument()
        // The pages belong to these documents: they stay until the result is written.
        var sources: [PDFDocument] = []
        for (index, name) in names.enumerated() {
            if index > 0 {
                let opened = await run("""
                return await new Promise(done => {
                    const frame = document.getElementById('SheetFrame');
                    frame.addEventListener('load', () => setTimeout(() => done(true), 300), { once: true });
                    setTimeout(() => done(false), 8000);
                    document.querySelectorAll('.TabView')[index].click();
                })
                """, with: ["index": index], in: web) as? Bool
                // A sheet that does not open must not be left out in silence: the file is rendered once more.
                guard opened == true else { throw OfficeConvertError.timedOut }
            }
            guard let sheet = try await sheet(named: name, in: web, picture: picture) else { continue }
            sources.append(sheet)
            for number in 0..<sheet.pageCount {
                if let page = sheet.page(at: number)?.copy() as? PDFPage { all.insert(page, at: all.pageCount) }
            }
        }
        let data: Data? = all.pageCount > 0 ? all.dataRepresentation() : nil
        sources.removeAll()
        return data
    }

    /// One look at the open sheet: the tall page it is on, how high that is, and how many letters it holds.
    private struct Look {
        let tall: Data
        let height: Double
        let letters: Int
    }

    /// The sheet that is open, or nil when it is empty.
    private static func sheet(named name: String, in web: WKWebView, picture: Picture) async throws -> PDFDocument? {
        guard let normal = try await look(zoom: 1, in: web, picture: picture) else { return nil }
        // A sheet wider than the paper loses its last columns: then it is made smaller.
        let small: Look? = try await look(zoom: 0.35, in: web, picture: picture)
        var chosen: (look: Look, zoom: Double) = (normal, 1)
        if let small, small.letters > normal.letters {
            chosen = (small, 0.35)
            for size in [0.7, 0.5] {
                guard let tried = try await look(zoom: size, in: web, picture: picture), tried.letters >= small.letters else { continue }
                chosen = (tried, size)
                break
            }
        }
        await arrange(name, zoom: chosen.zoom, height: chosen.look.height, in: web)
        let paper: CGRect = OfficePDFConverter.pageRect
        let tall = try await picture(CGRect(x: 0, y: 0, width: Double(paper.width), height: chosen.look.height))
        let plan: PageCutter.Plan? = await Task.detached(priority: .userInitiated) {
            PageCutter.plan(tall, aspect: paper.height / paper.width)
        }.value
        guard let plan else { return nil }
        var pieces: [Data?] = []
        for part in plan.parts {
            pieces.append(part.length > 0 ? try await picture(PageCutter.rect(of: part, width: plan.paper.width)) : nil)
        }
        let parts: [Data?] = pieces
        let data: Data = await Task.detached(priority: .userInitiated) { PageCutter.pages(plan, tall: tall, pieces: parts) }.value
        return PDFDocument(data: data)
    }

    /// The open sheet in a frame tall enough for all its rows. Nil when there is nothing on it.
    private static func look(zoom: Double, in web: WKWebView, picture: Picture) async throws -> Look? {
        var last: Look?
        for height in [6_000.0, 24_000, 96_000, 384_000] {
            await arrange("", zoom: zoom, height: height, in: web)
            let tall = try await picture(CGRect(x: 0, y: 0, width: Double(OfficePDFConverter.pageRect.width), height: height))
            let end: Double? = await Task.detached(priority: .userInitiated) { () -> Double? in
                guard let page = PDFDocument(data: tall)?.page(at: 0) else { return nil }
                return PageCutter.rows(of: page, scale: 1).lastIndex { $0 != .blank }.map { Double($0) }
            }.value
            guard let end else { return last }
            let letters: Int = (PDFDocument(data: tall)?.string ?? "").filter { !$0.isWhitespace }.count
            last = Look(tall: tall, height: height, letters: letters)
            // Empty paper at the end: the whole sheet is there.
            if end < height * 0.98 { return last }
        }
        return last
    }

    /// Shows the open sheet without its tabs, inside the margins of the paper, with its name above it.
    private static func arrange(_ name: String, zoom: Double, height: Double, in web: WKWebView) async {
        _ = await run("""
        document.querySelectorAll('.TabView').forEach(t => { t.style.display = 'none'; });
        const wrapper = document.getElementById('wrapper');
        wrapper.style.top = '60px';
        wrapper.style.left = '36px';
        // A wider frame, drawn smaller: zoom would not reach the page inside the frame.
        wrapper.style.right = 'auto';
        wrapper.style.bottom = 'auto';
        wrapper.style.width = (540 / zoom) + 'px';
        wrapper.style.height = ((height - 60) / zoom) + 'px';
        wrapper.style.transformOrigin = '0 0';
        wrapper.style.transform = zoom === 1 ? 'none' : 'scale(' + zoom + ')';
        let title = document.getElementById('PrintedSheetName');
        if (!title) {
            title = document.createElement('div');
            title.id = 'PrintedSheetName';
            title.style.cssText = 'position:absolute;top:32px;left:36px;font:bold 16px Helvetica;color:#000';
            document.body.appendChild(title);
        }
        title.textContent = name;
        await new Promise(done => setTimeout(done, 250));
        return true;
        """, with: ["height": height, "zoom": zoom, "name": name], in: web)
    }

    private static func run(_ code: String, with values: [String: Any] = [:], in web: WKWebView) async -> Any? {
        try? await web.callAsyncJavaScript(code, arguments: values, in: nil, contentWorld: .page)
    }
}
