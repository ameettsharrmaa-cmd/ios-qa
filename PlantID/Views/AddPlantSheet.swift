import SwiftUI
import PhotosUI

/// What the "Add to My Garden" sheet starts from.
struct PlantDraft: Identifiable {
    let id = UUID()
    var plant: GardenPlant
    var photo: UIImage?
    /// True for manual adds from My Garden (species typed by the user).
    var editableSpecies: Bool
}

@MainActor
struct AddPlantSheet: View {
    let draft: PlantDraft
    let onSave: (GardenPlant, UIImage?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var nickname = ""
    @State private var species = ""
    @State private var commonName = ""
    @State private var everyDays = 7
    @State private var notes = ""
    @State private var photo: UIImage?
    @State private var pickerItem: PhotosPickerItem?

    init(draft: PlantDraft, onSave: @escaping (GardenPlant, UIImage?) -> Void) {
        self.draft = draft
        self.onSave = onSave
        _nickname = State(initialValue: draft.plant.nickname)
        _species = State(initialValue: draft.plant.scientificName)
        _commonName = State(initialValue: draft.plant.commonName)
        _everyDays = State(initialValue: draft.plant.waterEveryDays)
        _notes = State(initialValue: draft.plant.notes)
        _photo = State(initialValue: draft.photo)
    }

    private var canSave: Bool {
        !species.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !nickname.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    photoPicker
                    plantCard
                    wateringCard
                    notesCard
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Kit.page.ignoresSafeArea())
            .navigationTitle("Add to My Garden")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .fontWeight(.semibold)
                        .disabled(!canSave)
                        .accessibilityIdentifier("savePlantButton")
                }
            }
            .onChange(of: pickerItem) { _, item in
                guard let item else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                        photo = img
                    }
                }
            }
        }
        .tint(Kit.blue)
    }

    private var photoPicker: some View {
        PhotosPicker(selection: $pickerItem, matching: .images) {
            photoFrame
                .frame(maxWidth: .infinity)
                .frame(height: 210)
                .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                .overlay(alignment: .bottomTrailing) {
                    if photo != nil { KitCircleIcon(systemName: "photo.on.rectangle").padding(12) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(photo == nil ? "Add photo" : "Change photo")
        .accessibilityIdentifier("plantPhotoPicker")
    }

    @ViewBuilder private var photoFrame: some View {
        if let photo {
            PlantPhoto(image: photo)
        } else {
            ZStack {
                Kit.tint
                VStack(spacing: 10) {
                    KitIconBox(systemName: "photo.on.rectangle", size: 58)
                    Text("Add photo").font(.subheadline.weight(.semibold)).foregroundStyle(Kit.blue)
                }
            }
        }
    }

    private var plantCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            TextField("Nickname (optional)", text: $nickname)
                .frame(minHeight: 48)
                .accessibilityIdentifier("nicknameField")
            Divider()
            if draft.editableSpecies {
                TextField("Species, e.g. Ficus lyrata", text: $species)
                    .autocorrectionDisabled()
                    .frame(minHeight: 48)
                    .accessibilityIdentifier("speciesField")
                Divider()
                TextField("Common name (optional)", text: $commonName)
                    .frame(minHeight: 48)
            } else {
                LabeledContent("Species") { Text(species).italic() }.frame(minHeight: 48)
                if !commonName.isEmpty {
                    Divider()
                    LabeledContent("Common name", value: commonName).frame(minHeight: 48)
                }
            }
        }
        .kitCard()
    }

    private var wateringCard: some View {
        HStack(spacing: 12) {
            KitIconBox(systemName: "drop.fill", solid: false)
            Stepper(value: $everyDays, in: WateringSchedule.minDays...WateringSchedule.maxDays) {
                Text("Every \(everyDays) day\(everyDays == 1 ? "" : "s")").font(.subheadline.weight(.semibold))
            }
            .accessibilityIdentifier("waterStepper")
        }
        .kitCard()
    }

    private var notesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            KitSectionTitle("Notes")
            TextField("Where it lives, repotting, anything", text: $notes, axis: .vertical)
                .lineLimit(3...6)
        }
        .kitCard()
    }

    private func save() {
        var p = draft.plant
        p.nickname = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        p.scientificName = species.trimmingCharacters(in: .whitespacesAndNewlines)
        p.commonName = commonName.trimmingCharacters(in: .whitespacesAndNewlines)
        p.waterEveryDays = WateringSchedule.clampDays(everyDays)
        p.notes = notes
        onSave(p, photo)
        dismiss()
    }
}
