import SwiftUI

struct CoverLetterView: View {
    @EnvironmentObject var store: ResumeStore
    @EnvironmentObject var pro: ProStore
    @EnvironmentObject var writer: AIWriter
    @Environment(\.dismiss) private var dismiss
    @StateObject private var ai = AIRunner()

    @State private var resumeID: UUID?
    @State private var company = ""
    @State private var role = ""
    @State private var jobDescription = ""
    @State private var letter = ""
    @State private var exportFile: ExportFile?
    @State private var copied = false
    @State private var exportFailed = false
    /// The letter as it was written, to notice changes by hand.
    @State private var generated = ""
    /// The letter as it was last copied or exported.
    @State private var kept = ""
    @State private var confirmClose = false
    @State private var confirmRegenerate = false
    @FocusState private var jobFocused: Bool
    @FocusState private var letterFocused: Bool

    /// The letter isn't stored in the app, so closing must not throw it away by accident.
    private var wouldLoseLetter: Bool { ai.working || (!letter.isEmpty && letter != kept) }

    private var resume: Resume? { resumeID.flatMap(store.resume) ?? store.recent.first }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        resumePicker
                        KitSectionTitle("The job").padding(.top, 6)
                        jobFields
                        generateButton
                        if !letter.isEmpty { result }
                    }
                    .padding(16)
                }
                .disabled(ai.working)
                .scrollDismissesKeyboard(.interactively)
                // After generating, put the letter in view instead of under the keyboard.
                .onChange(of: letter.isEmpty) { _, empty in
                    if !empty { withAnimation { proxy.scrollTo("letter", anchor: .top) } }
                }
            }
            .background(Kit.page.ignoresSafeArea())
            .overlay { WritingOverlay(working: ai.working) }
            .navigationTitle("Cover Letter")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", action: close) } }
            .interactiveDismissDisabled(wouldLoseLetter)
            .alert("Close without this letter?", isPresented: $confirmClose) {
                Button("Close", role: .destructive) { dismiss() }
                Button("Stay", role: .cancel) {}
            } message: {
                Text("It isn't saved in the app. Copy it or export the PDF to keep it.")
            }
            .alert("Write a new letter?", isPresented: $confirmRegenerate) {
                Button("Write new", role: .destructive, action: generate)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Your changes to this letter will be lost.")
            }
            .alert("Couldn't create the PDF", isPresented: $exportFailed) { Button("OK", role: .cancel) {} }
            .sheet(isPresented: $ai.showPaywall) { PaywallView() }
            .sheet(item: $exportFile) { file in ShareSheet(items: [file.url]) }
        }
    }

    /// Pages of the saved resumes; the letter is written from the selected one.
    private var resumePicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            KitSectionTitle("Written from")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(store.recent) { r in resumeOption(r) }
                }
                .padding(3)
            }
        }
    }

    private func resumeOption(_ r: Resume) -> some View {
        let selected = r.id == resume?.id
        return Button { resumeID = r.id } label: {
            VStack(spacing: 6) {
                PageThumb(resume: r)
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(selected ? Kit.blue : Color.gray.opacity(0.3), lineWidth: selected ? 3 : 1)
                    }
                Text(r.displayName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(selected ? Kit.blue : Color.primary)
                    .lineLimit(1)
            }
            .frame(width: 84)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(r.title.isEmpty ? r.displayName : "\(r.displayName), \(r.title)")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityIdentifier("clResumeOption")
    }

    @ViewBuilder private var jobFields: some View {
        FormField(label: "Company", text: $company, id: "clCompanyField", caps: .words)
        FormField(label: "Role", text: $role, id: "clRoleField", caps: .words)
        TextField("Paste the job description (optional, makes it tailored)", text: $jobDescription, axis: .vertical)
            .lineLimit(4...10)
            .focused($jobFocused)
            .accessibilityIdentifier("clJobField")
            .formCard(focused: jobFocused)
    }

    @ViewBuilder private var generateButton: some View {
        Button { if letter == generated { generate() } else { confirmRegenerate = true } } label: {
            Label(letter.isEmpty ? "Generate cover letter" : "Regenerate", systemImage: "sparkles")
        }
        .buttonStyle(KitPrimaryButtonStyle())
        .disabled(resume == nil || ai.working)
        .accessibilityIdentifier("generateLetterButton")
        AIFooter()
    }

    @ViewBuilder private var result: some View {
        KitSectionTitle("Your letter").padding(.top, 6).id("letter")
        TextEditor(text: $letter)
            .scrollContentBackground(.hidden)
            .focused($letterFocused)
            .frame(minHeight: 340)
            .accessibilityLabel("Your letter")
            .accessibilityIdentifier("letterEditor")
            .formCard(focused: letterFocused)
        HStack(spacing: 12) {
            Button {
                UIPasteboard.general.string = letter
                copied = true
                kept = letter
            } label: {
                Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
            }
            .buttonStyle(KitSecondaryButtonStyle())
            .accessibilityIdentifier("copyLetterButton")
            Button(action: export) { Label("Export PDF", systemImage: "square.and.arrow.up") }
                .buttonStyle(KitPrimaryButtonStyle())
                .accessibilityIdentifier("exportLetterButton")
        }
        .onChange(of: letter) { _, _ in copied = false }
    }

    private func close() {
        if wouldLoseLetter { confirmClose = true } else { dismiss() }
    }

    private func generate() {
        guard let resume else { return }
        Keyboard.dismiss()
        ai.run(isPro: pro.isPro) {
            let text = await writer.coverLetter(resume: resume, company: company, role: role, jobDescription: jobDescription)
            guard text != letter else { return false }
            letter = text
            generated = text
            return true
        }
    }

    private func export() {
        guard let resume else { return }
        let contact = [resume.email, resume.phone, resume.location].filter { !$0.isEmpty }.joined(separator: "  •  ")
        if let url = PDFExporter.letterPDF(name: resume.fullName, contact: contact, text: letter, watermark: !pro.isPro) {
            exportFile = ExportFile(url: url)
            kept = letter
        } else {
            exportFailed = true
        }
    }
}
