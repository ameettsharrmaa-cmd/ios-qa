import SwiftUI

// The five sample screens of the Android app's first draft. They show fixed sample content and their buttons
// do nothing, exactly as on Android, where no button leads to them any more. Here `-startScreen` shows them.

/// Sample Word editor with the "Welcome" document.
@MainActor
struct SampleDocxEditorView: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: "Welcome.docx", titleSize: 15, onBack: { app.home() }, actions: {
                BarIcon(symbol: "arrow.uturn.backward", label: "Undo", id: "sampleUndo") {}
                BarIcon(symbol: "arrow.uturn.forward", label: "Redo", id: "sampleRedo") {}
                BarIcon(symbol: "magnifyingglass", label: "Find", id: "sampleFindButton") { app.screen = .sampleFind }
                MoreLabel()
            })
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(SampleData.welcomeDocTitle)
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(Pal.docxBlue)
                        .accessibilityIdentifier("sampleWelcomeTitle")
                    ForEach(Array(SampleData.welcomeDocParagraphs.enumerated()), id: \.offset) { index, text in
                        // The first paragraph is shown as "selected", so the user sees what editing looks like.
                        Text(text)
                            .font(.system(size: 15))
                            .foregroundStyle(Pal.textPrimary)
                            .lineSpacing(6)
                            .background(index == 0 ? Pal.selectionBlue : Color.clear)
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .screenBackground()
            SampleFormattingToolbar()
        }
        .background(Pal.surfaceWhite)
    }
}

@MainActor
struct SampleFormattingToolbar: View {
    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Pal.borderGray).frame(height: 1)
            HStack {
                Circle()
                    .fill(Pal.docxBlue)
                    .frame(width: 30, height: 30)
                    .overlay(Image(systemName: "plus").font(.system(size: 14, weight: .medium)).foregroundStyle(Color.white))
                    .accessibilityLabel("Insert")
                Spacer()
                Text("B").font(.system(size: 16, weight: .bold))
                Spacer()
                Text("I").font(.system(size: 16)).italic()
                Spacer()
                Text("U").font(.system(size: 16))
                Spacer()
                Image(systemName: "list.bullet").accessibilityLabel("List")
                Spacer()
                Image(systemName: "paintpalette").accessibilityLabel("Color")
                Spacer()
                Image(systemName: "link").accessibilityLabel("Link")
                Spacer()
                Image(systemName: "photo").accessibilityLabel("Image")
            }
            .foregroundStyle(Pal.textPrimary)
            .padding(.horizontal, 8)
            .padding(.vertical, 10)
        }
        .background(Pal.surfaceWhite.ignoresSafeArea(edges: .bottom))
    }
}

/// Sample "Find in document" screen with three fixed results.
@MainActor
struct SampleFindView: View {
    @EnvironmentObject private var app: AppModel
    @State private var query = "edit"

    private let results: [String] = [
        "Tap any text to start editing your document.",
        "Use the toolbar to edit Bold, Italic, or Underline.",
        "Tap Save to keep your edits, or Convert to PDF.",
    ]

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: "Find in document", titleSize: 15, onBack: { app.screen = .sampleDocxEditor })
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    OutlinedField(placeholder: "Search word or phrase", text: $query, symbol: "magnifyingglass", id: "sampleFindField")
                    BarIcon(symbol: "chevron.up", label: "Previous", id: "sampleFindPrevious", tint: Pal.textPrimary) {}
                    BarIcon(symbol: "chevron.down", label: "Next", id: "sampleFindNext", tint: Pal.textPrimary) {}
                }
                .padding(12)
                Text("\(results.count) results found")
                    .font(.system(size: 12))
                    .foregroundStyle(Pal.textSecondary)
                    .padding(.horizontal, 14)
                    .accessibilityIdentifier("sampleFindCount")
                VStack(spacing: 8) {
                    ForEach(results, id: \.self) { line in
                        HStack(spacing: 10) {
                            Image(systemName: "doc.plaintext").font(.system(size: 15)).foregroundStyle(Pal.textHint)
                            SampleFindView.highlighted(line, query: query).font(.system(size: 13)).foregroundStyle(Pal.textPrimary)
                            Spacer(minLength: 0)
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Pal.surfaceGray))
                    }
                }
                .padding(12)
                Spacer(minLength: 0)
            }
            .screenBackground()
        }
        .background(Pal.surfaceWhite)
    }

    /// The pieces of `text`, split where `query` occurs (case-insensitive): (piece, isMatch).
    static func pieces(_ text: String, query: String) -> [(text: String, match: Bool)] {
        let q = query.lowercased()
        if q.trimmingCharacters(in: .whitespaces).isEmpty { return [(text: text, match: false)] }
        var out: [(text: String, match: Bool)] = []
        var rest = Substring(text)
        while let range = rest.range(of: q, options: .caseInsensitive) {
            if range.lowerBound > rest.startIndex { out.append((text: String(rest[rest.startIndex..<range.lowerBound]), match: false)) }
            out.append((text: String(rest[range]), match: true))
            rest = rest[range.upperBound...]
        }
        if !rest.isEmpty { out.append((text: String(rest), match: false)) }
        return out
    }

    static func highlighted(_ text: String, query: String) -> Text {
        var attributed = AttributedString()
        for piece in pieces(text, query: query) {
            var part = AttributedString(piece.text)
            if piece.match {
                part.backgroundColor = Pal.highlight
                part.font = .system(size: 13, weight: .medium)
            }
            attributed.append(part)
        }
        return Text(attributed)
    }
}

/// Sample "Sign Document" screen: a contract page with a highlighted line and a signature box.
@MainActor
struct SamplePdfSignView: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: "Sign Document", color: Color(hex: 0x222222), titleSize: 15, onBack: { app.home() }, actions: {
                BarIcon(symbol: "checkmark", label: "Done", id: "sampleSignDone") { app.home() }
            })
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("25 JANUARY 2022").font(.system(size: 12, weight: .medium)).foregroundStyle(Color(hex: 0xB8860B))
                    Text("TENANCY CONTRACT").font(.system(size: 16, weight: .bold)).padding(.top, 8)
                        .accessibilityIdentifier("sampleSignTitle")
                    Text("Rental Basis").font(.system(size: 14, weight: .medium)).padding(.top, 14).padding(.bottom, 8)
                    bullet("Monthly rent payable in advance.")
                    bullet("First rent due on the commencement day.")
                    // The highlighted line shows the Highlight tool in action.
                    bullet("The tenant agrees to pay monthly rent by banker's standing order.").background(Pal.highlight)
                    bullet("The rent stays fixed for the full term.")
                    Text("Tap inside the box to draw your signature:")
                        .font(.system(size: 12))
                        .foregroundStyle(Pal.textSecondary)
                        .padding(.top, 24)
                        .padding(.bottom, 8)
                    Text("Joan Smith")
                        .font(.system(size: 30))
                        .italic()
                        .foregroundStyle(Color(hex: 0x111111))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color(hex: 0x1D9E75), lineWidth: 1.5))
                }
                .foregroundStyle(Pal.textPrimary)
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .screenBackground()
            HStack {
                Spacer()
                Image(systemName: "highlighter").foregroundStyle(Color(hex: 0xF5D000)).accessibilityLabel("Highlight")
                Spacer()
                Image(systemName: "underline").foregroundStyle(Color(hex: 0x5DCAA5)).accessibilityLabel("Underline")
                Spacer()
                Image(systemName: "strikethrough").foregroundStyle(Color(hex: 0xE24B4A)).accessibilityLabel("Strikethrough")
                Spacer()
                Image(systemName: "textformat").foregroundStyle(Color.white).accessibilityLabel("Text")
                Spacer()
                Image(systemName: "signature").foregroundStyle(Color.white).accessibilityLabel("Signature")
                Spacer()
            }
            .padding(.vertical, 14)
            .background(Color(hex: 0x1A2230).ignoresSafeArea(edges: .bottom))
        }
        .background(Pal.surfaceWhite)
    }

    private func bullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 0) {
            Text("•  ")
            Text(text).lineSpacing(4)
        }
        .font(.system(size: 13))
        .foregroundStyle(Pal.textPrimary)
        .padding(.vertical, 3)
    }
}

/// Sample PDF viewer: a "Project Proposal" page with an e-signature box.
@MainActor
struct SamplePdfViewerView: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: "Proposal.pdf", color: Pal.pdfRed, titleSize: 15, onBack: { app.home() }, actions: {
                BarIcon(symbol: "arrow.up.left.and.arrow.down.right", label: "Full screen", id: "samplePdfFullscreen") {}
            })
            HStack(spacing: 18) {
                ForEach(["File", "Edit", "Tools", "Insert", "Format"], id: \.self) { item in
                    Text(item)
                        .font(.system(size: 13, weight: item == "Edit" ? .medium : .regular))
                        .foregroundStyle(item == "Edit" ? Pal.pdfRed : Pal.textSecondary)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(Pal.surfaceWhite)
            Rectangle().fill(Pal.borderGray).frame(height: 1)
            ScrollView {
                page.padding(16)
            }
            .screenBackground(Pal.surfaceGray)
            HStack {
                Spacer()
                tool("plus.magnifyingglass", "Zoom") {}
                Spacer()
                tool("signature", "Sign") { app.screen = .samplePdfSign }
                Spacer()
                tool("highlighter", "Highlight") {}
                Spacer()
                tool("square.and.arrow.up", "Share") {}
                Spacer()
            }
            .padding(.vertical, 12)
            .background(Pal.surfaceWhite.ignoresSafeArea(edges: .bottom))
        }
        .background(Pal.surfaceGray)
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("PROJECT PROPOSAL").font(.system(size: 22, weight: .bold)).foregroundStyle(Pal.pdfRed)
                .accessibilityIdentifier("samplePdfTitle")
            Text("Our vision is to simplify how users interact with documents by offering free viewing & editing across all formats.")
                .font(.system(size: 13)).foregroundStyle(Pal.textPrimary).lineSpacing(5).padding(.top, 14)
            Text("Approval & Agreement").font(.system(size: 16, weight: .bold)).foregroundStyle(Pal.textPrimary).padding(.top, 18)
            Text("Once both parties have agreed and signed, this contract becomes legally binding.")
                .font(.system(size: 13)).foregroundStyle(Pal.textSecondary).lineSpacing(5).padding(.top, 8)
            // The e-signature box shows the user the Sign feature.
            VStack(spacing: 0) {
                Text("Michael").font(.system(size: 26)).italic().foregroundStyle(Pal.pdfRed)
                Text("Tap to add your e-signature").font(.system(size: 10)).foregroundStyle(Pal.textHint)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(Pal.pdfRed, lineWidth: 1.5))
            .padding(.top, 16)
        }
        .padding(20)
        .background(RoundedRectangle(cornerRadius: 4).fill(Pal.surfaceWhite).shadow(color: Color.black.opacity(0.15), radius: 2, x: 0, y: 1))
    }

    private func tool(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.system(size: 20)).foregroundStyle(Pal.textPrimary)
                Text(label).font(.system(size: 10)).foregroundStyle(Pal.textSecondary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("samplePdfTool-\(label)")
    }
}

/// Sample spreadsheet viewer with the budget sheet.
@MainActor
struct SampleXlsxViewerView: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: "Budget.xlsx", color: Pal.xlsxGreen, titleSize: 15, onBack: { app.home() })
            VStack(alignment: .leading, spacing: 0) {
                Text("Tap a cell to edit. Swipe to see more columns.")
                    .font(.system(size: 12))
                    .foregroundStyle(Pal.textSecondary)
                    .padding(12)
                    .accessibilityIdentifier("sampleSheetHint")
                ScrollView(.horizontal, showsIndicators: false) {
                    grid.padding(8)
                }
                Spacer(minLength: 0)
            }
            .screenBackground()
            HStack {
                Spacer()
                Image(systemName: "plus").accessibilityLabel("Add row")
                Spacer()
                Text("B").font(.system(size: 16, weight: .bold))
                Spacer()
                Image(systemName: "chart.bar.fill").accessibilityLabel("Chart")
                Spacer()
                Image(systemName: "sum").accessibilityLabel("Sum")
                Spacer()
                Image(systemName: "line.3.horizontal.decrease").accessibilityLabel("Filter")
                Spacer()
            }
            .foregroundStyle(Pal.textPrimary)
            .padding(12)
            .background(Pal.surfaceWhite.ignoresSafeArea(edges: .bottom))
        }
        .background(Pal.surfaceWhite)
    }

    private var grid: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                cell("", header: true, width: 40)
                ForEach(["A", "B", "C", "D"], id: \.self) { letter in cell(letter, header: true) }
            }
            HStack(spacing: 0) {
                cell("1", header: true, width: 40)
                ForEach(SampleData.sampleSheetHeader, id: \.self) { title in cell(title, bold: true) }
            }
            ForEach(Array(SampleData.sampleSheetRows.enumerated()), id: \.offset) { index, row in
                HStack(spacing: 0) {
                    cell("\(index + 2)", header: true, width: 40)
                    ForEach(Array(row.enumerated()), id: \.offset) { _, value in
                        cell(value, bold: value == "Total" || value == "1600")
                    }
                }
            }
        }
    }

    private func cell(_ text: String, header: Bool = false, bold: Bool = false, width: CGFloat = 90) -> some View {
        Text(text)
            .font(.system(size: 12, weight: bold || header ? .medium : .regular))
            .foregroundStyle(header ? Pal.xlsxGreen : Pal.textPrimary)
            .frame(width: width, height: 38)
            .background(header ? Pal.fillTeal : Pal.surfaceWhite)
            .border(Pal.borderGray, width: 0.5)
    }
}
