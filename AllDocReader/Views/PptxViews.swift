import SwiftUI
import UIKit

/// The slides viewer: the text of each slide (title + body), slide by slide, with a fullscreen text mode.
@MainActor
struct PptxViewerView: View {
    @EnvironmentObject private var app: AppModel
    let doc: OpenedDoc
    let slides: [SlideContent]

    @State private var current = 0
    @State private var fullscreen = false

    private var index: Int { min(max(current, 0), max(slides.count - 1, 0)) }

    var body: some View {
        if slides.isEmpty {
            VStack(spacing: 0) {
                TopBar(title: doc.displayName, color: Pal.pptxOrange, titleSize: 15, onBack: { app.home() })
                Text("No slides").foregroundStyle(Pal.textHint).screenBackground().accessibilityIdentifier("noSlides")
            }
        } else if fullscreen {
            fullscreenView
        } else {
            normalView
        }
    }

    private var fullscreenView: some View {
        ZStack {
            Color(hex: 0x111111).ignoresSafeArea()
            SlideCard(slide: slides[index], fullscreen: true)
                .padding(16)
                .contentShape(Rectangle())
                .onTapGesture {
                    if index < slides.count - 1 { current = index + 1 } else { fullscreen = false }
                }
                .accessibilityIdentifier("fullscreenSlide")
        }
        .overlay(alignment: .topTrailing) {
            BarIcon(symbol: "arrow.down.right.and.arrow.up.left", label: "Exit fullscreen", id: "exitFullscreen") { fullscreen = false }
                .padding(8)
        }
        .overlay(alignment: .bottom) {
            Text("\(index + 1) / \(slides.count)")
                .font(.system(size: 12))
                .foregroundStyle(Color.white)
                .padding(16)
                .accessibilityIdentifier("fullscreenCounter")
        }
    }

    private var normalView: some View {
        VStack(spacing: 0) {
            TopBar(title: doc.displayName, color: Pal.pptxOrange, titleSize: 15, onBack: { app.home() }, actions: {
                BarIcon(symbol: "square.and.arrow.up", label: "Share", id: "pptxShareButton") {
                    app.openExport(doc.url, name: doc.displayName, format: doc.format)
                }
                BarIcon(symbol: "pencil", label: "Edit text", id: "pptxEditButton") { app.editPptx(doc.url, name: doc.displayName) }
                BarIcon(symbol: "play.rectangle", label: "Visual slides", id: "pptxPresentButton") {
                    app.present(doc.url, name: doc.displayName)
                }
                BarIcon(symbol: "arrow.up.left.and.arrow.down.right", label: "Fullscreen (text)", id: "pptxFullscreenButton") {
                    fullscreen = true
                }
            })
            VStack(spacing: 8) {
                SlideCard(slide: slides[index], fullscreen: false)
                    .shadow(color: Color.black.opacity(0.15), radius: 3, x: 0, y: 1)
                strip
            }
            .padding(12)
            .screenBackground(Pal.surfaceGray)
            bottomBar
        }
        .background(Pal.surfaceGray)
    }

    /// Slide numbers for quick jumps.
    private var strip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(0..<slides.count, id: \.self) { i in
                    Button { current = i } label: {
                        Text("\(i + 1)")
                            .font(.system(size: 12))
                            .foregroundStyle(i == index ? Color.white : Pal.textSecondary)
                            .frame(width: 54, height: 36)
                            .background(RoundedRectangle(cornerRadius: 4).fill(i == index ? Pal.pptxOrange : Pal.surfaceWhite))
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(Pal.borderGray, lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("slideJump-\(i + 1)")
                }
            }
        }
    }

    private var bottomBar: some View {
        HStack {
            BarIcon(symbol: "chevron.left", label: "Previous", id: "slidePrevious", tint: Pal.textPrimary, enabled: index > 0) {
                if index > 0 { current = index - 1 }
            }
            Spacer()
            Text("Slide \(index + 1) of \(slides.count)")
                .font(.system(size: 13))
                .foregroundStyle(Pal.textSecondary)
                .accessibilityIdentifier("slideCounter")
            Spacer()
            BarIcon(symbol: "chevron.right", label: "Next", id: "slideNext", tint: Pal.textPrimary, enabled: index < slides.count - 1) {
                if index < slides.count - 1 { current = index + 1 }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .background(Pal.surfaceWhite.ignoresSafeArea(edges: .bottom))
    }
}

@MainActor
struct SlideCard: View {
    let slide: SlideContent
    let fullscreen: Bool

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(slide.title)
                    .font(.system(size: fullscreen ? 26 : 20, weight: .bold))
                    .foregroundStyle(Pal.pptxOrange)
                    .padding(.bottom, 14)
                    .accessibilityIdentifier("slideTitle")
                ForEach(Array(slide.body.enumerated()), id: \.offset) { _, line in
                    HStack(alignment: .top, spacing: 0) {
                        Text("•  ")
                        Text(line).lineSpacing(4)
                    }
                    .font(.system(size: fullscreen ? 18 : 15))
                    .foregroundStyle(Pal.textPrimary)
                    .padding(.vertical, 4)
                }
                if slide.body.isEmpty {
                    Text("(no text on this slide)").font(.system(size: 13)).foregroundStyle(Pal.textHint)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white))
    }
}

/// The slides editor: the text boxes of every slide; add, copy, delete and move slides; Play; Save or Save as copy.
@MainActor
struct PptxEditorView: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var vm: PptxEditorViewModel

    /// The slide that is to be deleted, while the question is open.
    @State private var deleteKey: Int?
    @State private var scrollTo: Int?
    @FocusState private var focused: String?

    private var saveTitle: String {
        app.entitled ? L10n.t("action_save") : L10n.t("action_save") + " 🔒"
    }

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: L10n.t("edit_presentation"), color: Pal.pptxOrange, titleSize: 15, onBack: { app.officeEditorBack() }, actions: {
                BarIcon(symbol: "play.fill", label: "Play", id: "pptxPlay", enabled: !vm.slides.isEmpty) {
                    focused = nil
                    app.playEditedDeck()
                }
                BarTextButton(title: saveTitle, id: "pptxSave") {
                    focused = nil
                    vm.save(isSubscribed: app.entitled, asCopy: false)
                }
                PopupMenuButton(name: "More", id: "pptxMore", items: {
                    [PopupItem(L10n.t("action_save_copy")) { vm.save(isSubscribed: app.entitled, asCopy: true) }]
                }) {
                    MoreLabel()
                }
            })
            if vm.loading {
                ProgressView().tint(Pal.pptxOrange).screenBackground()
            } else if vm.slides.isEmpty {
                Text("No slides").foregroundStyle(Pal.textHint).screenBackground()
            } else {
                list
                if vm.canArrange { addBar }
            }
        }
        .background(Pal.surfaceGray)
        .alert("Delete slide?", isPresented: deleteShown) {
            Button(L10n.t("action_delete"), role: .destructive) {
                if let key = deleteKey { vm.deleteSlide(key) }
                deleteKey = nil
            }
            Button(L10n.t("action_cancel"), role: .cancel) { deleteKey = nil }
        } message: {
            Text("The slide and its text are removed when you save.")
        }
    }

    private var deleteShown: Binding<Bool> {
        Binding(get: { deleteKey != nil }, set: { if !$0 { deleteKey = nil } })
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(vm.slides.enumerated()), id: \.element) { index, key in
                        slideSection(key, number: index + 1)
                    }
                }
                .padding(12)
            }
            .screenBackground(Pal.surfaceGray)
            .onChange(of: scrollTo) { _, target in
                if let target {
                    withAnimation { proxy.scrollTo(target, anchor: .bottom) }
                    scrollTo = nil
                }
            }
        }
    }

    private func slideSection(_ key: Int, number: Int) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 0) {
                Text("Slide \(number)")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Pal.pptxOrange)
                    .accessibilityIdentifier("slideNumber-\(number)")
                Spacer(minLength: 0)
                if vm.canArrange { slideButtons(key, number: number) }
            }
            ForEach(vm.items.filter { $0.slide == key }) { item in
                field(item)
            }
        }
    }

    @ViewBuilder private func slideButtons(_ key: Int, number: Int) -> some View {
        BarIcon(symbol: "arrow.up", label: "Move slide \(number) up", id: "slideUp-\(number)", tint: Pal.textPrimary,
                enabled: number > 1) {
            focused = nil
            vm.moveSlide(key, up: true)
        }
        BarIcon(symbol: "arrow.down", label: "Move slide \(number) down", id: "slideDown-\(number)", tint: Pal.textPrimary,
                enabled: number < vm.slides.count) {
            focused = nil
            vm.moveSlide(key, up: false)
        }
        BarIcon(symbol: "doc.on.doc", label: "Duplicate slide \(number)", id: "slideDuplicate-\(number)", tint: Pal.textPrimary) {
            focused = nil
            vm.duplicateSlide(key)
        }
        BarIcon(symbol: "trash", label: "Delete slide \(number)", id: "slideDelete-\(number)", tint: Pal.pdfRed,
                enabled: vm.slides.count > 1) {
            focused = nil
            deleteKey = key
        }
    }

    private var addBar: some View {
        OutlineButton(title: "Add slide", symbol: "plus", color: Pal.pptxOrange, fullWidth: true, id: "pptxAddSlide") {
            focused = nil
            if let key = vm.addSlide() { scrollTo = key }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Pal.surfaceWhite.ignoresSafeArea(edges: .bottom))
    }

    private func field(_ item: PptxEditor.EditableText) -> some View {
        let binding = Binding<String>(
            get: { item.text },
            set: { value in
                if value != item.text {
                    var changed = item
                    changed.text = value
                    vm.edit(changed)
                }
            })
        return TextField("Empty text box", text: binding, axis: .vertical)
            .font(.system(size: 15))
            .foregroundStyle(Pal.textPrimary)
            .tint(Pal.pptxOrange)
            .focused($focused, equals: item.id)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 4).stroke(Pal.textHint, lineWidth: 1))
            .padding(4)
            .background(RoundedRectangle(cornerRadius: 8).fill(Pal.surfaceWhite))
            .accessibilityIdentifier("pptxField-\(item.id)")
    }
}

/// Fullscreen visual slide show: swipe between slides, tap to move, slide counter and jump slider.
@MainActor
struct SlideShowView: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var vm: PresentationViewModel
    @State private var current = 0

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            switch vm.state {
            case .converting: converting
            case .error(let message): failed(message)
            case .ready(let count): show(count)
            }
        }
        .task {
            if let source = app.presentSource {
                await vm.present(url: source.url, name: source.name)
            } else {
                app.screen = .liveDoc
            }
        }
    }

    private var converting: some View {
        VStack(spacing: 0) {
            ProgressView().tint(Pal.pptxOrange).scaleEffect(1.3)
            Text("Preparing visual slides…")
                .font(.system(size: 14))
                .foregroundStyle(Color.white)
                .padding(.top, 16)
                .accessibilityIdentifier("slideShowPreparing")
            Text("Rendering the presentation on this device.")
                .font(.system(size: 12))
                .foregroundStyle(Color(hex: 0xBBBBBB))
                .multilineTextAlignment(.center)
        }
        .padding(24)
    }

    private func failed(_ message: String) -> some View {
        VStack(spacing: 0) {
            Text("Couldn't render slides").font(.system(size: 15)).foregroundStyle(Color.white).accessibilityIdentifier("slideShowError")
            Text(message)
                .font(.system(size: 12))
                .foregroundStyle(Color(hex: 0xBBBBBB))
                .multilineTextAlignment(.center)
                .padding(.top, 6)
            FilledButton(title: "Back", color: Pal.pptxOrange, id: "slideShowBack") { app.presentBack() }
                .padding(.top, 24)
        }
        .padding(24)
    }

    private func show(_ count: Int) -> some View {
        GeometryReader { proxy in
            let width: CGFloat = proxy.size.width
            ZStack {
                TabView(selection: $current) {
                    ForEach(0..<count, id: \.self) { page in
                        slide(page, count: count, width: width).tag(page)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
            }
            .overlay(alignment: .topTrailing) {
                BarIcon(symbol: "xmark", label: "Exit", id: "slideShowExit") { app.presentBack() }.padding(8)
            }
            .overlay(alignment: .bottom) { indicator(count) }
        }
    }

    private func slide(_ page: Int, count: Int, width: CGFloat) -> some View {
        // Three times the width in pixels keeps the text sharp on any iPhone.
        let image = vm.page(page, width: max(width, 320) * 3)
        return ZStack {
            Color.black
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .accessibilityLabel("Slide \(page + 1)")
                    .accessibilityIdentifier("slideImage")
            } else {
                ProgressView().tint(Color.white)
            }
        }
        // For taps only: VoiceOver keeps the frame of the slide itself.
        .contentShape(.interaction, Rectangle())
        .gesture(SpatialTapGesture().onEnded { value in
            // The right part moves on, the left part goes back.
            let forward = value.location.x > width * 0.35
            let target: Int = forward ? min(page + 1, count - 1) : max(page - 1, 0)
            withAnimation { current = target }
        })
    }

    private func indicator(_ count: Int) -> some View {
        VStack(spacing: 4) {
            Text("\(current + 1) / \(count)")
                .font(.system(size: 13))
                .foregroundStyle(Color.white)
                .accessibilityIdentifier("slideShowCounter")
            if count > 1 {
                Slider(value: Binding(get: { Double(current) }, set: { current = Int($0) }), in: 0...Double(count - 1), step: 1)
                    .tint(Pal.pptxOrange)
                    .accessibilityIdentifier("slideShowSlider")
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }
}

/// Runs one conversion and shows progress, the result, or the reason it failed.
@MainActor
struct ConvertView: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject var vm: ConversionViewModel

    var body: some View {
        VStack(spacing: 0) {
            TopBar(title: app.convRequest?.label ?? "", titleSize: 16, onBack: { leave() })
            VStack(spacing: 0) {
                switch vm.state {
                case .idle, .working: working
                case .done(let file, _): done(file)
                case .failed(let message): failed(message)
                }
            }
            .padding(24)
            .screenBackground()
        }
        .background(Pal.surfaceWhite)
        .task {
            if let request = app.convRequest {
                await vm.run(url: request.url, displayName: request.displayName, target: request.target)
            } else {
                app.screen = .tools
            }
        }
    }

    private func leave() {
        vm.reset()
        app.screen = .tools
    }

    @ViewBuilder private var working: some View {
        ProgressView().tint(Pal.docxBlue).scaleEffect(1.3)
        Text("Converting \(app.convRequest?.displayName ?? "")…")
            .font(.system(size: 14))
            .foregroundStyle(Pal.textPrimary)
            .multilineTextAlignment(.center)
            .padding(.top, 16)
            .accessibilityIdentifier("convertWorking")
        Text("Converting on this device. Nothing is uploaded.")
            .font(.system(size: 12))
            .foregroundStyle(Pal.textSecondary)
            .multilineTextAlignment(.center)
            .padding(.top, 6)
        if app.convRequest?.target == .docx {
            Text("Note: PDF → Word is approximate — layout and formatting may shift.")
                .font(.system(size: 11))
                .foregroundStyle(Pal.pptxOrange)
                .multilineTextAlignment(.center)
                .padding(.top, 10)
        }
    }

    @ViewBuilder private func done(_ file: URL) -> some View {
        Image(systemName: "checkmark.circle.fill").font(.system(size: 52)).foregroundStyle(Pal.xlsxGreen)
        Text("Done — \(file.lastPathComponent)")
            .font(.system(size: 15))
            .foregroundStyle(Pal.textPrimary)
            .multilineTextAlignment(.center)
            .padding(.top, 12)
            .accessibilityIdentifier("convertDone")
        HStack(spacing: 12) {
            FilledButton(title: "Open", symbol: "eye.fill", id: "convertOpen") {
                vm.reset()
                app.openDocument(file)
            }
            OutlineButton(title: "Share", symbol: "square.and.arrow.up", id: "convertShare") { app.share(file) }
        }
        .padding(.top, 20)
    }

    @ViewBuilder private func failed(_ message: String) -> some View {
        Image(systemName: "exclamationmark.circle").font(.system(size: 52)).foregroundStyle(Pal.pdfRed)
        Text("Conversion failed")
            .font(.system(size: 15))
            .foregroundStyle(Pal.textPrimary)
            .padding(.top, 12)
            .accessibilityIdentifier("convertFailed")
        Text(message)
            .font(.system(size: 12))
            .foregroundStyle(Pal.textSecondary)
            .multilineTextAlignment(.center)
            .padding(.top, 6)
            .accessibilityIdentifier("convertFailedMessage")
        Button { leave() } label: {
            Text("Back")
                .foregroundStyle(Color.white)
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 8).fill(Pal.docxBlue))
        }
        .buttonStyle(.plain)
        .padding(.top, 20)
        .accessibilityIdentifier("convertBack")
    }
}
