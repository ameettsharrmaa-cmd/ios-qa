import SwiftUI

/// The "+" sheet: pick a page to start from.
struct TemplatePickerView: View {
    @EnvironmentObject var pro: ProStore
    @Environment(\.dismiss) private var dismiss
    @State private var showPaywall = false
    let onPick: (DocTemplate) -> Void

    var body: some View {
        NavigationStack {
            TemplateGallery(isPro: pro.isPro) { template in
                if template.isPro && !pro.isPro {
                    showPaywall = true
                } else {
                    onPick(template)
                }
            }
            .background(Kit.page.ignoresSafeArea())
            .navigationTitle("New Document")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .sheet(isPresented: $showPaywall) { PaywallView().environmentObject(pro) }
        }
        .tint(Kit.blue)
    }
}

/// The Templates tab.
struct TemplatesTab: View {
    let isPro: Bool
    let onPick: (DocTemplate) -> Void

    var body: some View {
        VStack(spacing: 0) {
            Text("Templates")
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 52)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("templatesTitle")
            TemplateGallery(isPro: isPro, onPick: onPick)
        }
    }
}

/// Category chips and a two-column grid of drawn pages.
struct TemplateGallery: View {
    let isPro: Bool
    let onPick: (DocTemplate) -> Void
    @State private var category: TemplateCategory?

    private let columns = [GridItem(.flexible(), spacing: 14, alignment: .top),
                           GridItem(.flexible(), spacing: 14, alignment: .top)]

    var body: some View {
        VStack(spacing: 0) {
            chips
            ScrollView {
                LazyVGrid(columns: columns, spacing: 18) {
                    ForEach(DocTemplate.gallery(category)) { template in
                        Button { onPick(template) } label: {
                            TemplateCard(template: template, locked: template.isPro && !isPro)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("template-\(template.rawValue)")
                    }
                }
                .padding(16)
            }
        }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("All", nil, id: "all")
                ForEach(TemplateCategory.allCases) { c in chip(c.title, c, id: c.rawValue) }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func chip(_ title: String, _ value: TemplateCategory?, id: String) -> some View {
        Button { category = value } label: {
            KitChip(title: title, selected: category == value)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(category == value ? [.isSelected] : [])
        .accessibilityIdentifier("category-\(id)")
    }
}

private struct TemplateCard: View {
    let template: DocTemplate
    let locked: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            PageSketch(rows: template.sketch)
                .aspectRatio(0.84, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay { if template == .blank { plus } }
                .overlay(alignment: .topTrailing) { if locked { badge } }
                .shadow(color: .black.opacity(0.08), radius: 8, y: 3)
                .padding(.bottom, 8)
            Text(template.title).font(.subheadline.weight(.semibold)).foregroundStyle(Color.primary).lineLimit(1)
            Text(template.subtitle).font(.caption).foregroundStyle(Color.secondary).lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint(locked ? "Requires Docx Editor Pro" : "Creates a new document")
    }

    private var plus: some View {
        KitIconBox(systemName: "plus", size: 48)
    }

    private var badge: some View {
        HStack(spacing: 3) {
            Image(systemName: "lock.fill").font(.system(size: 9, weight: .bold))
            Text("PRO").font(.system(size: 10, weight: .heavy))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(Kit.blue, in: Capsule())
        .padding(8)
    }
}
