import Foundation
import MessageUI
import UIKit

/// The file the "Share or export" list is about.
struct ExportFile: Equatable {
    let url: URL
    let name: String
    let format: DocFormat
}

/// The rows of the "Share or export" list.
enum ExportRow: String, CaseIterable, Identifiable {
    case email, whatsApp = "whatsapp", save, pdf, word, print

    var id: String { rawValue }

    /// The rows that make sense for a kind of file: a PDF is not exported as PDF again, a Word file not as Word
    /// ("Save to iPhone" already saves it as it is), and only a PDF can be turned into Word.
    static func rows(for format: DocFormat) -> [ExportRow] {
        switch format {
        case .pdf: return [.email, .whatsApp, .save, .word, .print]
        case .docx, .xlsx, .pptx: return [.email, .whatsApp, .save, .pdf, .print]
        case .txt: return [.email, .whatsApp, .save, .print]
        case .unknown: return [.email, .whatsApp, .save]
        }
    }

    var title: String {
        switch self {
        case .email: return "Email"
        case .whatsApp: return "WhatsApp or another app"
        case .save: return "Save to iPhone"
        case .pdf: return "Export as PDF"
        case .word: return "Export as Word"
        case .print: return "Print"
        }
    }

    /// What the row really does. iOS lets no app put a file into a WhatsApp chat by itself: the share list is the way.
    func detail(mailIsSetUp: Bool) -> String {
        switch self {
        case .email: return mailIsSetUp ? "A new message with the file attached" : "Mail is not set up here: opens the share list"
        case .whatsApp: return "Opens the iPhone's share list: pick the app there"
        case .save: return "Choose the folder: On My iPhone or iCloud Drive"
        case .pdf: return "Makes a PDF, then asks where to save it"
        case .word: return "Text only, the layout can change; then asks where"
        case .print: return "Opens the print screen"
        }
    }

    var symbol: String {
        switch self {
        case .email: return "envelope.fill"
        case .whatsApp: return "square.and.arrow.up"
        case .save: return "folder.fill"
        case .pdf: return "doc.richtext.fill"
        case .word: return "doc.text.fill"
        case .print: return "printer.fill"
        }
    }
}

enum ExportService {
    /// The file as PDF or Word, as a scratch file with the same name. The user's folders are not touched.
    @MainActor
    static func converted(_ file: ExportFile, to target: ConversionTarget) async throws -> URL {
        let data: Data
        switch target {
        case .pdf: data = try await ConversionEngine.officeToPDF(url: file.url, displayName: file.name)
        case .docx: data = try await ConversionEngine.pdfToWord(url: file.url)
        }
        if data.isEmpty { throw OfficeConvertError.emptyOutput }
        var base: String = PDFTools.baseName(file.name)
        if base.trimmingCharacters(in: .whitespaces).isEmpty { base = "document" }
        let out = AppPaths.temporaryFile(base + "." + target.ext)
        try data.write(to: out, options: .atomic)
        return out
    }

    /// The type of a file for the mail program.
    static func mime(_ url: URL) -> String {
        DocFormat.fromName(url.lastPathComponent).mime.first ?? "application/octet-stream"
    }

    /// The screen on top, to show a system screen from.
    @MainActor
    static func topController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap { $0.windows }
        let window = windows.first { $0.isKeyWindow } ?? windows.first
        var top = window?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }
}

/// Opens the iPhone's own "choose where to save" screen (Files: On My iPhone, iCloud Drive, folders) for a copy
/// of a file.
@MainActor
final class SaveToFiles: NSObject, UIDocumentPickerDelegate {
    static let shared = SaveToFiles()
    private var onDone: ((Bool) -> Void)?

    /// False when there is no screen to present from.
    func present(_ file: URL, onDone: @escaping (Bool) -> Void) -> Bool {
        guard let top = ExportService.topController() else { return false }
        self.onDone = onDone
        let picker = UIDocumentPickerViewController(forExporting: [file], asCopy: true)
        picker.delegate = self
        picker.shouldShowFileExtensions = true
        top.present(picker, animated: true)
        return true
    }

    nonisolated func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        Task { @MainActor in self.finish(true) }
    }

    nonisolated func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        Task { @MainActor in self.finish(false) }
    }

    private func finish(_ saved: Bool) {
        let done = onDone
        onDone = nil
        done?(saved)
    }
}

/// The system's screen for a new message, with a file attached.
@MainActor
final class MailSender: NSObject, MFMailComposeViewControllerDelegate {
    static let shared = MailSender()
    private var onDone: ((String) -> Void)?

    static var isSetUp: Bool { MFMailComposeViewController.canSendMail() }

    /// False when no message can be made. `onDone` gets a word for the user, "" when there is nothing to say.
    func present(_ file: ExportFile, onDone: @escaping (String) -> Void) -> Bool {
        guard MailSender.isSetUp, let top = ExportService.topController(), let data = try? Data(contentsOf: file.url) else { return false }
        self.onDone = onDone
        let mail = MFMailComposeViewController()
        mail.mailComposeDelegate = self
        mail.setSubject(PDFTools.baseName(file.name))
        mail.addAttachmentData(data, mimeType: ExportService.mime(file.url), fileName: file.name)
        top.present(mail, animated: true)
        return true
    }

    nonisolated func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?) {
        let word: String
        switch result {
        case .sent: word = "Handed to Mail"
        case .saved: word = "Draft saved in Mail"
        case .failed: word = "Mail could not send the message"
        default: word = ""
        }
        Task { @MainActor in
            controller.dismiss(animated: true)
            let done = self.onDone
            self.onDone = nil
            done?(word)
        }
    }
}

/// What the rows of the list do.
extension AppModel {
    /// Opens the "Share or export" list for a file.
    func openExport(_ url: URL, name: String, format: DocFormat) {
        exportFile = ExportFile(url: url, name: name, format: format)
    }

    func runExport(_ row: ExportRow, _ file: ExportFile) {
        exportFile = nil
        switch row {
        case .email: email(file)
        case .whatsApp: shareList(file)
        case .save: saveToPhone(file.url)
        case .pdf: convertAndSave(file, to: .pdf)
        case .word: convertAndSave(file, to: .docx)
        case .print: printFile(file)
        }
    }

    private func email(_ file: ExportFile) {
        if LaunchSetup.mockPicker {
            mockExport = "Email: \(file.name)"
            return
        }
        let shown: Bool = MailSender.shared.present(file) { [weak self] word in
            if !word.isEmpty { self?.showToast(word) }
        }
        if !shown { share(file.url) }
    }

    private func shareList(_ file: ExportFile) {
        if LaunchSetup.mockPicker {
            mockExport = "Share list: \(file.name)"
        } else {
            share(file.url)
        }
    }

    private func saveToPhone(_ url: URL) {
        if LaunchSetup.mockPicker {
            // Tests: no system screen; the file goes to Downloads.
            if let data = try? Data(contentsOf: url), let saved = try? FileStore.saveToDownloads(fileName: url.lastPathComponent, data: data) {
                showToast("Saved to Downloads: \(saved.displayName)")
            } else {
                showToast("Could not read file")
            }
            return
        }
        let name: String = url.lastPathComponent
        let shown: Bool = SaveToFiles.shared.present(url) { [weak self] saved in
            if saved { self?.showToast("Saved \(name)") }
        }
        if !shown { showToast("The save screen could not be opened") }
    }

    /// Converts with a note on the screen; nil when it failed, which the user is told.
    private func converted(_ file: ExportFile, to target: ConversionTarget) async -> URL? {
        exportWorking = true
        defer { exportWorking = false }
        do {
            return try await ExportService.converted(file, to: target)
        } catch {
            showToast("Export failed: \(error.localizedDescription)")
            return nil
        }
    }

    private func convertAndSave(_ file: ExportFile, to target: ConversionTarget) {
        if !entitled {
            screen = .paywall
            return
        }
        Task {
            if let made = await converted(file, to: target) { saveToPhone(made) }
        }
    }

    private func printFile(_ file: ExportFile) {
        switch file.format {
        case .pdf, .txt, .unknown:
            showPrint(file.url, name: file.name, format: file.format)
        case .docx, .xlsx, .pptx:
            // The printer gets the pages of the PDF.
            Task {
                if let made = await converted(file, to: .pdf) { showPrint(made, name: file.name, format: .pdf) }
            }
        }
    }

    private func showPrint(_ url: URL, name: String, format: DocFormat) {
        if LaunchSetup.mockPicker {
            mockExport = "Print: \(url.lastPathComponent)"
            return
        }
        guard UIPrintInteractionController.isPrintingAvailable else {
            showToast("Printing is not available on this device")
            return
        }
        let info = UIPrintInfo.printInfo()
        info.jobName = name
        info.outputType = .general
        let controller = UIPrintInteractionController.shared
        controller.printInfo = info
        controller.printingItem = nil
        controller.printFormatter = nil
        if format == .txt, let data = try? Data(contentsOf: url) {
            let text = UISimpleTextPrintFormatter(text: TextReader.decode(data))
            text.perPageContentInsets = UIEdgeInsets(top: 54, left: 54, bottom: 54, right: 54)
            controller.printFormatter = text
        } else {
            controller.printingItem = url
        }
        controller.present(animated: true, completionHandler: nil)
    }
}
