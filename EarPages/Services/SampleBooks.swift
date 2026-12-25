import Foundation
import UIKit

/// The welcome text of a new library, and original sample texts for screenshots and UI tests (`-sampleData`).
@MainActor
enum SampleBooks {
    static func addWelcome(to store: LibraryStore) {
        add(welcome, title: "Welcome to EarPages", kind: .welcome, to: store)
    }

    static func seed(into store: LibraryStore) {
        add(shortWalk, title: "A Short Walk", author: "EarPages Samples", kind: .text, to: store)
        if let id = add(listening, title: "Notes on Listening", author: "EarPages Samples", kind: .pasted, to: store) {
            finish(id, in: store)
        }
        if let id = add(lamp, title: "The Lamp at Tern Point", author: "EarPages Samples", kind: .text, to: store) {
            store.toggleFavorite(id)
            bookmark(id, chapter: 0, sentence: 3, in: store)
            bookmark(id, chapter: 1, sentence: 5, in: store)
            store.savePosition(id, place(id, chapter: 1, sentence: 3, in: store).position)
            store.markPlayed(id)
        }
        if ProcessInfo.processInfo.arguments.contains("-sampleScan") { addScan(to: store) }
    }

    @discardableResult
    private static func add(_ text: String, title: String, author: String = "", kind: EPBookKind,
                            to store: LibraryStore) -> UUID? {
        guard let staging = try? LibraryStore.makeStagingDirectory(),
              var draft = try? BookImporter.build(text: text, title: title, kind: kind, into: staging) else { return nil }
        draft.author = author
        return try? store.add(draft).id
    }

    private static func place(_ id: UUID, chapter: Int, sentence: Int,
                              in store: LibraryStore) -> (position: EPPosition, snippet: String) {
        guard let book = store.book(id), let url = store.chapterURL(book, chapter),
              let text = LibraryStore.readChapter(url) else { return (EPPosition(), "") }
        let ranges = SentenceSplitter.ranges(in: text)
        guard ranges.indices.contains(sentence) else { return (EPPosition(chapter: chapter, offset: 0), "") }
        let snippet = (text as NSString).substring(with: ranges[sentence])
        return (EPPosition(chapter: chapter, offset: ranges[sentence].location), snippet)
    }

    private static func bookmark(_ id: UUID, chapter: Int, sentence: Int, in store: LibraryStore) {
        let spot = place(id, chapter: chapter, sentence: sentence, in: store)
        store.addBookmark(id, at: spot.position, snippet: spot.snippet)
    }

    private static func finish(_ id: UUID, in store: LibraryStore) {
        guard let book = store.book(id) else { return }
        store.savePosition(id, ReadingProgress.end(book.chapters))
    }

    /// A PDF whose only page is a picture of text, to try text recognition.
    private static func addScan(to store: LibraryStore) {
        guard let staging = try? LibraryStore.makeStagingDirectory() else { return }
        let page = CGRect(x: 0, y: 0, width: 612, height: 792)
        let picture = UIGraphicsImageRenderer(size: page.size).image { context in
            UIColor.white.setFill()
            context.fill(page)
            let style: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 24), .foregroundColor: UIColor.black]
            let text = "Harbor Notice\n\nThe ferry leaves at nine.\nPlease bring a warm coat."
            (text as NSString).draw(in: page.insetBy(dx: 60, dy: 80), withAttributes: style)
        }
        let pdf = UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            context.beginPage()
            picture.draw(in: page)
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Harbor Notice.pdf")
        defer { try? FileManager.default.removeItem(at: file) }
        guard (try? pdf.write(to: file)) != nil,
              let draft = try? BookImporter.build(file: file, into: staging, progress: { _ in }) else { return }
        _ = try? store.add(draft)
    }

    // MARK: - Texts (written for EarPages)

    private static let welcome = """
    Hello, and welcome. EarPages reads your books and papers to you, so your eyes can rest.

    Press play and this text starts to speak. Each sentence lights up as it is read, and the word being spoken stands out a little more.

    Open the reading screen to follow along. Tap any sentence there, and the voice jumps straight to it.

    To add something of your own, press the plus button. You can bring in a PDF, an EPUB book without copy protection, or a text file. You can also paste text you have copied.

    The voices are the ones already on your iPhone. Choose the one you like best in the Voices tab.

    Nothing you add leaves this iPhone. There is no account, and nothing is sent anywhere.

    When you have finished, delete this text or keep it. It doesn't count toward your library. Happy listening.
    """

    private static let lamp = """
    Chapter One

    The lamp at Tern Point had been dark for eleven winters when Ines came to paint the door.

    She had been hired for the door and nothing else. The letter was very clear about that. One door, two coats, blue.

    But the door stood open when she arrived, and behind it the stairs went round and round into the quiet. A gull was sitting on the third step. It looked at her as if she were late.

    "I'm only here for the door," Ines told it.

    The gull hopped up one step and waited.

    Chapter Two

    There were ninety-two steps. Ines counted them aloud, because the tower gave each number back to her in a softer voice.

    At the top she found a round room full of salt and light. The great lamp stood in the middle under a sheet. Somebody had tied the sheet with a neat bow, the way you would wrap a present.

    She thought about the letter. One door, two coats, blue. Then she pulled the bow.

    The glass underneath was perfect. It caught the afternoon and threw it across the walls in long yellow stripes, and far out on the water a small boat turned its head to look.

    Chapter Three

    It took her nine evenings to clean the wheels and one more to find the switch.

    When the beam finally swung out over the bay, the whole village came to stand on the harbor wall. Nobody said very much. An old man took off his hat.

    In the morning there was a second letter, pushed under the wet blue door. It was shorter than the first.

    "Thank you for the door," it said. "Please stay for the lamp."
    """

    private static let shortWalk = """
    You don't need an hour for a walk. Ten minutes will do, and a voice in your ear makes them longer in the best way.

    Start slowly. Let the first paragraph pass while you find your pace. Look at the tops of the buildings, where nobody ever looks.

    At the first corner, turn the way you don't usually turn. The street will have something small to show you: a painted gate, a sleeping cat, bread cooling in a window.

    When half your time is gone, turn back. The way home is a different street, because you see it from the other side.

    At your door, stop for one breath before you go in. The chapter can wait until tomorrow.
    """

    private static let listening = """
    Listening is reading with your hands free. You can fold the laundry and be in another century at the same time.

    Pick a speed that feels a little slow. After a few minutes your ear settles in, and you can go up one step.

    If your mind wanders, don't scold it. Go back two sentences and join in again.

    Mark the lines you want to keep. A bookmark takes one tap, and it will still be there next month.
    """
}
