import SwiftUI

/// The finished pages, a tray of templates drawn with the user's own resume, and PDF export.
struct PreviewView: View {
    let resumeID: UUID
    @EnvironmentObject var store: ResumeStore
    @EnvironmentObject var pro: ProStore
    @State private var exportFile: ExportFile?
    @State private var showPaywall = false
    @State private var exportFailed = false
    @State private var pages = 1

    private var resume: Resume { store.resume(resumeID) ?? Resume() }

    private var pagesText: String {
        pages == 1 ? "1 page · US Letter" : "\(pages) pages · US Letter"
    }

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 12) {
                    ResumePage(resume: resume, width: geo.size.width - 32, showWatermark: !pro.isPro,
                               wholeDocument: true)
                        .shadow(color: .black.opacity(0.14), radius: 10, y: 3)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("resumePreview")
                    Text(pagesText).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity)
            }
        }
        .background(Kit.page.ignoresSafeArea())
        .task(id: resume) { pages = PDFExporter.pageCount(of: resume) }
        .navigationTitle("Preview")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom, spacing: 0) { tray }
        .sheet(item: $exportFile) { file in ShareSheet(items: [file.url]).accessibilityIdentifier("shareSheet") }
        .sheet(isPresented: $showPaywall) { PaywallView() }
        .alert("Couldn't create the PDF", isPresented: $exportFailed) { Button("OK", role: .cancel) {} }
    }

    private var tray: some View {
        VStack(spacing: 12) {
            HStack(alignment: .top, spacing: 26) {
                ForEach(TemplateID.allCases) { template in
                    TemplateOption(resume: resume, template: template, selected: resume.template == template,
                                   locked: template.isPro && !pro.isPro) { choose(template) }
                        .frame(width: 66)
                }
            }
            if !pro.isPro {
                Text("Free PDFs include a small “Created with ResumeAce” footer.")
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            Button(action: export) { Label("Export PDF", systemImage: "square.and.arrow.up") }
                .buttonStyle(KitPrimaryButtonStyle())
                .accessibilityIdentifier("exportPDFButton")
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity)
        .background {
            UnevenRoundedRectangle(topLeadingRadius: 26, topTrailingRadius: 26)
                .fill(Kit.card)
                .shadow(color: .black.opacity(0.10), radius: 12, y: -3)
                .ignoresSafeArea(edges: .bottom)
        }
    }

    /// Selecting a Pro template on the free plan opens the paywall instead.
    private func choose(_ template: TemplateID) {
        if template.isPro && !pro.isPro { showPaywall = true; return }
        store.setTemplate(template, for: resumeID)
    }

    private func export() {
        if let url = PDFExporter.resumePDF(resume, watermark: !pro.isPro) {
            exportFile = ExportFile(url: url)
        } else {
            exportFailed = true
        }
    }
}
