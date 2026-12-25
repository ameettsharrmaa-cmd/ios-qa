import Foundation
import UIKit

/// Two obviously fictional chats in the iPhone export format, used with `-sampleData`
/// for QA and screenshots. They go through the real ZIP + parser import path.
enum SampleChats {

    static let photoName = "00000007-PHOTO-2024-03-09-19-05-12.jpg"

    private static func line(_ date: String, _ time: String, _ pm: Bool, _ sender: String, _ text: String) -> String {
        let meridiem = pm ? "PM" : "AM"
        return "[\(date), \(time)\u{202F}\(meridiem)] \(sender): \(text)"
    }

    static var bookClubText: String {
        let lrm = "\u{200E}"
        let lines: [String] = [
            lrm + line("3/2/24", "6:58:10", true, "Book Club", lrm + "Maya created group \u{201C}Book Club\u{201D}"),
            lrm + line("3/2/24", "6:58:11", true, "Book Club", lrm + "Maya added you"),
            line("3/2/24", "7:01:42", true, "Maya", "Welcome everyone! First pick: The Lighthouse Keeper's Atlas 📚"),
            line("3/2/24", "7:03:05", true, "Leo", "Love it. How many chapters per week?"),
            line("3/2/24", "7:04:30", true, "Maya", "Let's say five chapters a week.\nWe meet on Saturdays at my place."),
            line("3/2/24", "7:06:12", true, "Jordan", "Count me in 🙌"),
            line("3/2/24", "7:07:55", true, "Priya", "Same! I'll bring snacks 🍪"),
            line("3/5/24", "8:15:20", false, "Leo", "Chapter three was wild. No spoilers but wow 😮"),
            line("3/5/24", "8:17:02", false, "Jordan", "I stayed up way too late reading it"),
            line("3/5/24", "12:30:44", true, "Priya", "The map at the start of the book finally makes sense"),
            line("3/7/24", "9:12:09", true, "Maya", "Reminder: meeting this Saturday at 6. Pizza is on me 🍕"),
            line("3/7/24", "9:13:31", true, "Leo", "Pizza and plot twists, perfect 😂"),
            line("3/7/24", "9:20:18", true, "Jordan", "Should we vote on the next book?"),
            line("3/7/24", "9:21:40", true, "Priya", "Yes! I'll make a shortlist"),
            line("3/9/24", "7:05:12", true, "Maya", lrm + "<attached: \(photoName)>"),
            line("3/9/24", "7:05:40", true, "Maya", "Our reading corner is ready 😊"),
            line("3/9/24", "7:08:03", true, "Jordan", "That looks so cozy!"),
            line("3/9/24", "10:41:27", true, "Leo", "Great meeting tonight. Thanks for hosting, Maya 🙏"),
            line("3/9/24", "10:43:50", true, "Priya", "Shortlist for next month:\n1. The Quiet Orchard\n2. Salt and Starlight\n3. A Map of Small Hours"),
            line("3/10/24", "9:02:15", false, "Jordan", "I vote for Salt and Starlight 📚"),
            line("3/10/24", "9:30:00", false, "Maya", "Salt and Starlight it is! 🎉"),
            line("3/10/24", "9:31:12", false, "Leo", lrm + "This message was deleted."),
            line("3/12/24", "6:45:33", true, "Priya", "Started the new book on the train this morning"),
            line("3/12/24", "6:50:08", true, "Jordan", "Same, the first chapter is beautiful"),
        ]
        return lines.joined(separator: "\n") + "\n"
    }

    static var alexSamText: String {
        let lrm = "\u{200E}"
        let lines: [String] = [
            lrm + line("4/14/24", "10:02:11", false, "Alex", lrm + "Messages in this chat are private to the two of you."),
            line("4/14/24", "10:05:40", false, "Alex", "Morning! Still on for the hike on Saturday? 🥾"),
            line("4/14/24", "10:07:02", false, "Sam", "Absolutely. Trailhead at 8?"),
            line("4/14/24", "10:07:45", false, "Alex", "8 works. I'll pack sandwiches"),
            line("4/14/24", "10:09:10", false, "Sam", "I'll bring the trail map and extra water 💧"),
            line("4/18/24", "6:30:22", true, "Alex", lrm + "audio omitted"),
            line("4/18/24", "6:31:05", true, "Alex", "Sorry, voice note was long 😅\nTL;DR: rain is expected after 2pm"),
            line("4/18/24", "6:33:48", true, "Sam", "Then let's start at 7 instead"),
            line("4/18/24", "6:34:20", true, "Alex", "Deal ☀️"),
            line("4/20/24", "7:02:59", false, "Sam", "Here! Parked by the big oak"),
            line("4/20/24", "1:45:16", true, "Alex", "That view from the ridge was unreal 🏔️"),
            line("4/20/24", "1:47:03", true, "Sam", "Best hike this year. Same time next month?"),
            line("4/20/24", "1:47:30", true, "Alex", "Yes! 🙌"),
        ]
        return lines.joined(separator: "\n") + "\n"
    }

    /// A simple illustration drawn in code: a cozy reading corner.
    static func samplePhoto() -> Data {
        let size = CGSize(width: 800, height: 600)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            UIColor(red: 0.98, green: 0.93, blue: 0.84, alpha: 1).setFill()
            cg.fill(CGRect(x: 0, y: 0, width: 800, height: 600))
            UIColor(red: 0.62, green: 0.42, blue: 0.27, alpha: 1).setFill()
            cg.fill(CGRect(x: 0, y: 470, width: 800, height: 130))
            // Bookshelf
            UIColor(red: 0.45, green: 0.30, blue: 0.20, alpha: 1).setFill()
            cg.fill(CGRect(x: 470, y: 90, width: 260, height: 380))
            let colors: [UIColor] = [.systemIndigo, .systemOrange, .systemTeal, .systemPink, .systemYellow, .systemPurple]
            for row in 0..<3 {
                let y = CGFloat(110 + row * 120)
                for i in 0..<6 {
                    colors[(i + row) % colors.count].setFill()
                    cg.fill(CGRect(x: CGFloat(490 + i * 38), y: y, width: 30, height: 95))
                }
            }
            // Armchair
            UIColor(red: 0.31, green: 0.27, blue: 0.90, alpha: 1).setFill()
            UIBezierPath(roundedRect: CGRect(x: 90, y: 280, width: 300, height: 200), cornerRadius: 40).fill()
            UIColor(red: 0.25, green: 0.21, blue: 0.75, alpha: 1).setFill()
            UIBezierPath(roundedRect: CGRect(x: 120, y: 200, width: 240, height: 150), cornerRadius: 30).fill()
            // Lamp
            UIColor(red: 1.0, green: 0.85, blue: 0.40, alpha: 1).setFill()
            UIBezierPath(ovalIn: CGRect(x: 400, y: 120, width: 70, height: 50)).fill()
            UIColor.darkGray.setFill()
            cg.fill(CGRect(x: 432, y: 165, width: 6, height: 305))
        }
        return image.jpegData(compressionQuality: 0.85) ?? Data()
    }

    /// Writes both sample archives into `folder` and returns (url, title, me) for each.
    static func writeArchives(to folder: URL) -> [(url: URL, title: String, me: String)] {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let book = CVZipWriter.storedArchive([
            (name: "_chat.txt", data: Data(bookClubText.utf8)),
            (name: photoName, data: samplePhoto()),
        ])
        let hike = CVZipWriter.storedArchive([
            (name: "_chat.txt", data: Data(alexSamText.utf8)),
        ])
        let bookURL = folder.appendingPathComponent("Book Club.zip")
        let hikeURL = folder.appendingPathComponent("Alex & Sam.zip")
        try? book.write(to: bookURL)
        try? hike.write(to: hikeURL)
        return [(hikeURL, "Alex & Sam", "Sam"), (bookURL, "Book Club", "Jordan")]
    }
}
