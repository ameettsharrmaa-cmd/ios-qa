import Foundation
import UIKit

/// Demo documents for `-sampleData` (first-run QA and App Store screenshots).
@MainActor
enum SampleLibrary {
    static func seed(into store: LibraryStore) {
        let welcome = store.add(data: Data(welcomeText.utf8), fileName: "Welcome to Doc Reader.txt")
        let notes = store.add(data: Data(notesMarkdown.utf8), fileName: "Reading Notes.md")
        let report = store.add(data: reportPDF(), fileName: "Quarterly Report.pdf")
        let budget = store.add(data: Data(budgetCSV.utf8), fileName: "Monthly Budget.csv")
        _ = store.add(data: Data(trailHTML.utf8), fileName: "Trail Guide.html")
        _ = store.add(data: storyRTF(), fileName: "The Lighthouse Keeper.rtf")

        let now = Date()
        if let welcome {
            store.toggleFavorite(welcome.id)
        }
        if let notes {
            store.toggleTag(.green, on: notes.id)
            store.markOpened(notes.id, at: now.addingTimeInterval(-3_600))
            store.savePosition(notes.id, ReadingPosition(index: 4, total: 13))
        }
        if let report {
            store.toggleTag(.blue, on: report.id)
            store.markOpened(report.id, at: now.addingTimeInterval(-86_400))
            store.savePosition(report.id, ReadingPosition(index: 0, total: 3))
            store.addBookmark(report.id, label: "Revenue summary", at: ReadingPosition(index: 0, total: 3))
        }
        if let work = store.createFolder(named: "Work") {
            if let report { store.move(report.id, to: work.id) }
            if let budget { store.move(budget.id, to: work.id) }
        }
    }

    static let welcomeText = """
    Welcome to Doc Reader

    Doc Reader keeps your documents in one calm, quiet place. Open Word, Excel, PowerPoint, Pages, Numbers, Keynote, PDF, text, Markdown, CSV, HTML and image files without converting them first.

    Text files open in reader mode. Tap the Aa button to change the text size, the line spacing and the typeface. Pro readers can also switch to the sepia, dusk and night themes for reading in the evening.

    Use the search field to find any word inside a document. Every match is highlighted, and the arrows jump from one match to the next.

    Add a bookmark with the bookmark button to come back to a passage later. Doc Reader also remembers where you stopped, so the next time you open a file it picks up from the same spot.

    Read aloud turns any text or PDF into speech. Choose a voice and a speed, and follow along while the current sentence is highlighted.

    Your files never leave your iPhone. There is no account, no sync and no tracking.
    """

    static let notesMarkdown = """
    # Notes on Focused Reading

    A few habits that make long documents easier to finish.

    ## Before you start

    - Pick one document and close everything else.
    - Decide which question the document should answer.
    - Set a timer for twenty-five minutes.

    ## While reading

    Read the headings first to build a map of the argument. Then read each section once, without highlighting. *Only on the second pass* mark the sentences that answer your question.

    > Reading slowly is not the same as reading carefully.

    ## After reading

    1. Write three sentences that summarize the document.
    2. Note one point you disagree with.
    3. Bookmark the passage you want to revisit.
    """

    static let budgetCSV = """
    Category,Planned,Actual
    Rent,1850,1850
    Groceries,520,486
    Utilities,180,194
    Transport,140,122
    Savings,600,600
    Dining out,160,211
    Books,40,36
    """

    static let trailHTML = """
    <!DOCTYPE html>
    <html lang="en">
    <head>
    <meta charset="utf-8">
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <title>Coastal Trail Guide</title>
    <style>
    body { font-family: Georgia, serif; line-height: 1.6; color: #1f2d27; margin: 24px; }
    h1 { color: #047857; font-size: 30px; margin-bottom: 4px; }
    h2 { color: #065f46; font-size: 21px; margin-top: 28px; }
    .meta { color: #5b6b64; font-size: 15px; }
    table { border-collapse: collapse; width: 100%; font-size: 15px; }
    td, th { border-bottom: 1px solid #d5e5dd; padding: 6px 4px; text-align: left; }
    </style>
    </head>
    <body>
    <h1>Coastal Trail Guide</h1>
    <p class="meta">Loop trail · 7.4 miles · Moderate</p>
    <h2>Overview</h2>
    <p>The coastal loop follows the cliffs north of the harbor, drops to a sheltered beach and returns through a pine forest. Plan for three to four hours with stops.</p>
    <h2>Sections</h2>
    <table>
    <tr><th>Section</th><th>Distance</th><th>Notes</th></tr>
    <tr><td>Harbor to the lookout</td><td>1.8 mi</td><td>Steady climb with benches</td></tr>
    <tr><td>Lookout to the beach</td><td>2.1 mi</td><td>Steep steps, hold the rail</td></tr>
    <tr><td>Beach to the forest gate</td><td>1.6 mi</td><td>Check the tide times first</td></tr>
    <tr><td>Forest back to the harbor</td><td>1.9 mi</td><td>Shaded and mostly flat</td></tr>
    </table>
    <h2>What to bring</h2>
    <p>Water, a light jacket for the wind on the cliffs, and shoes with good grip for the steps down to the beach.</p>
    </body>
    </html>
    """

    static func storyRTF() -> Data {
        let title = "The Lighthouse Keeper\n\n"
        let body = """
        Every evening at six, Mara climbed the hundred and twelve steps of the lighthouse and wound the old clock that turned the lamp. She had done it for eleven years, and she still counted the steps out loud.

        The ships no longer needed the light. Their screens knew the coast better than any keeper could. But the fishermen of the village still looked up when the beam swept across the water, and some of them waved.

        One winter a letter came from the harbor office. The lamp would be switched to an automatic timer in the spring. Mara read it twice, folded it into her coat pocket and climbed the steps as usual.

        In April the engineers arrived with their boxes and cables. When they left, the light came on at six exactly, without her. That evening Mara walked down to the harbor instead, sat on the sea wall, and for the first time watched the beam from below.
        """
        let text = NSMutableAttributedString(string: title, attributes: [
            .font: UIFont(name: "Georgia-Bold", size: 22) ?? UIFont.boldSystemFont(ofSize: 22),
        ])
        text.append(NSAttributedString(string: body, attributes: [
            .font: UIFont(name: "Georgia", size: 15) ?? UIFont.systemFont(ofSize: 15),
        ]))
        let range = NSRange(location: 0, length: text.length)
        return (try? text.data(from: range, documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])) ?? Data(body.utf8)
    }

    /// A three-page text PDF (real, selectable text so search and read aloud work).
    static func reportPDF() -> Data {
        let pages: [(String, [String])] = [
            ("Quarterly Report", [
                "Third quarter summary",
                "Revenue for the third quarter reached $4.2 million, up 12 percent from the second quarter. Growth came mainly from the subscription plan, which now accounts for 61 percent of revenue.",
                "Operating costs stayed flat at $2.9 million. The team finished the move to the new office in August without interrupting customer support.",
                "Highlights: 3,400 new subscribers, a support satisfaction score of 94 percent, and the launch of the redesigned mobile app.",
            ]),
            ("Customers", [
                "Active customers grew to 18,600 by the end of September. Monthly churn fell from 3.1 percent to 2.4 percent after the onboarding guide was rewritten.",
                "The largest share of new revenue came from small design studios. Education customers grew fastest, doubling compared with the same quarter last year.",
                "Customer interviews pointed to two requests: better offline access and simpler sharing with clients.",
            ]),
            ("Outlook", [
                "For the fourth quarter we expect revenue between $4.5 and $4.7 million. The main risk is a slower holiday season for retail customers.",
                "Priorities: release offline access in November, hire two support specialists, and keep operating costs below $3 million.",
                "The next report will be shared in the second week of January.",
            ]),
        ]
        let bounds = CGRect(x: 0, y: 0, width: 612, height: 792)
        let brand = UIColor(red: 0.145, green: 0.388, blue: 0.922, alpha: 1)
        return UIGraphicsPDFRenderer(bounds: bounds).pdfData { ctx in
            for (index, page) in pages.enumerated() {
                ctx.beginPage()
                brand.setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 612, height: 8))
                let titleAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont(name: "Georgia-Bold", size: 28) ?? UIFont.boldSystemFont(ofSize: 28),
                    .foregroundColor: brand,
                ]
                (page.0 as NSString).draw(at: CGPoint(x: 60, y: 60), withAttributes: titleAttrs)
                let style = NSMutableParagraphStyle()
                style.lineSpacing = 5
                let bodyAttrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont(name: "Georgia", size: 14) ?? UIFont.systemFont(ofSize: 14),
                    .foregroundColor: UIColor.darkGray,
                    .paragraphStyle: style,
                ]
                var y: CGFloat = 120
                for paragraph in page.1 {
                    let rect = CGRect(x: 60, y: y, width: 492, height: 200)
                    let needed = (paragraph as NSString).boundingRect(with: rect.size, options: [.usesLineFragmentOrigin],
                                                                       attributes: bodyAttrs, context: nil).height
                    (paragraph as NSString).draw(with: rect, options: [.usesLineFragmentOrigin], attributes: bodyAttrs, context: nil)
                    y += ceil(needed) + 18
                }
                let footer = "Harbor & Pine Studio · Page \(index + 1) of \(pages.count)"
                (footer as NSString).draw(at: CGPoint(x: 60, y: 750), withAttributes: [
                    .font: UIFont.systemFont(ofSize: 10), .foregroundColor: UIColor.gray,
                ])
            }
        }
    }
}
