import SwiftUI

@MainActor
struct PlantDetailView: View {
    let plantID: UUID

    @EnvironmentObject var garden: GardenStore
    @EnvironmentObject var pro: ProStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    @State private var notes = ""
    @State private var nickname = ""
    @State private var loaded = false
    @State private var paywall: PaywallTrigger?
    private var showPaywall: Binding<Bool> {
        Binding(get: { paywall != nil }, set: { paywall = $0 ? PaywallTrigger(reason: nil) : nil })
    }
    @State private var confirmDelete = false
    @State private var toast: String?
    @State private var permissionDenied = false
    @FocusState private var notesFocused: Bool

    private var plant: GardenPlant? { garden.plant(plantID) }

    var body: some View {
        Group {
            if let plant {
                content(plant)
            } else {
                KitEmpty(systemName: "leaf", title: "Plant removed", message: "It is no longer in My Garden.")
                    .frame(maxHeight: .infinity)
            }
        }
        .background(Kit.page.ignoresSafeArea())
        .navigationTitle(plant?.title ?? "Plant")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(role: .destructive) { confirmDelete = true } label: { Label("Delete", systemImage: "trash") }
                    .accessibilityIdentifier("deletePlantButton")
            }
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { notesFocused = false; saveText() }
            }
        }
        .toast($toast)
        .onAppear {
            guard !loaded, let plant else { return }
            notes = plant.notes
            nickname = plant.nickname
            loaded = true
        }
        .onDisappear { saveText() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { saveText() } // the app may be closed from here without coming back
        }
        .sheet(item: $paywall) { trigger in PaywallView(reason: trigger.reason) }
        .confirmationDialog("Delete this plant?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                garden.delete(plantID)
                dismiss()
            }
            .accessibilityIdentifier("confirmDeleteButton")
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Its photo, notes and reminders will be removed. This can't be undone.")
        }
        .alert("Notifications are off", isPresented: $permissionDenied) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Allow notifications for Plant ID in Settings to get watering reminders.")
        }
    }

    private func content(_ plant: GardenPlant) -> some View {
        let care = CareLibrary.shared.lookup(plant.scientificName)
        return ScrollView {
            VStack(spacing: 0) {
                GardenPhoto(plant: plant, maxPixels: 1600)
                    .frame(maxWidth: .infinity)
                    .frame(height: 320)
                KitSheet {
                    nameHeader(plant)
                    if let care, care.isToxicToPets { ToxicBadge(care: care) }
                    wateringCard(plant)
                    reminderCard(plant)
                    if let care { careSection(care) }
                    notesCard
                    Text("Added \(plant.addedAt.formatted(date: .abbreviated, time: .omitted))")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func nameHeader(_ plant: GardenPlant) -> some View {
        let facts = [plant.commonName, plant.family].filter { !$0.isEmpty }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                TextField(plant.commonName.isEmpty ? "Nickname" : plant.commonName, text: $nickname)
                    .font(.title2.bold())
                    .submitLabel(.done)
                    .onSubmit { saveText() }
                    .frame(minHeight: 44)
                    .accessibilityLabel("Nickname")
                    .accessibilityIdentifier("detailNickname")
                Image(systemName: "pencil").foregroundStyle(Kit.blue).accessibilityHidden(true)
            }
            if !plant.scientificName.isEmpty {
                Text(plant.scientificName).font(.subheadline.weight(.medium)).italic()
            }
            if !facts.isEmpty {
                Text(facts).font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private func wateringCard(_ plant: GardenPlant) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 16) {
                WaterRing(fraction: WateringPlan.remainingFraction(plant, now: Date()))
                VStack(alignment: .leading, spacing: 3) {
                    Text(WateringPlan.status(plant, now: Date())).font(.headline)
                    Text("Last watered").font(.caption).foregroundStyle(.secondary)
                    Text(plant.lastWatered.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "Never")
                        .font(.subheadline.weight(.medium))
                        .accessibilityIdentifier("lastWateredText")
                }
                Spacer(minLength: 0)
            }
            Button {
                garden.markWatered(plantID)
                Haptics.success()
                toast = "Watered today"
            } label: {
                Label("Watered Today", systemImage: "drop.fill")
            }
            .buttonStyle(KitPrimaryButtonStyle())
            .accessibilityIdentifier("wateredButton")

            Stepper(value: Binding(get: { plant.waterEveryDays }, set: { v in
                var p = plant
                p.waterEveryDays = v
                garden.update(p)
            }), in: WateringSchedule.minDays...WateringSchedule.maxDays) {
                Text("Every \(plant.waterEveryDays) day\(plant.waterEveryDays == 1 ? "" : "s")").font(.subheadline.weight(.semibold))
            }
            .accessibilityIdentifier("intervalStepper")
        }
        .kitCard()
    }

    private func reminderCard(_ plant: GardenPlant) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: Binding(get: { pro.isPro && plant.remindersOn }, set: { on in setReminders(on, plant) })) {
                HStack(spacing: 8) {
                    Text("Watering reminders").font(.subheadline.weight(.semibold))
                    if !pro.isPro {
                        Image(systemName: "crown.fill").foregroundStyle(Kit.blue).font(.caption).accessibilityLabel("Pro")
                    }
                }
            }
            .tint(Kit.blue)
            .accessibilityIdentifier("reminderToggle")

            if pro.isPro && plant.remindersOn {
                let next = WateringSchedule.nextWatering(lastWatered: plant.lastWatered, everyDays: plant.waterEveryDays, now: Date())
                Label("Next: \(next.formatted(date: .abbreviated, time: .shortened))", systemImage: "bell.fill")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("nextReminderText")
            }
        }
        .kitCard()
    }

    @ViewBuilder private func careSection(_ care: CareInfo) -> some View {
        if pro.isPro {
            CareCardView(care: care)
        } else {
            Button {
                paywall = PaywallTrigger(reason: "Care guides are part of Plant ID Pro.")
            } label: {
                ProCard(systemName: "lock.fill", title: "Care guide",
                        subtitle: "Light, watering and humidity for \(care.commonName).")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("detailLockedCare")
        }
    }

    private var notesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            KitSectionTitle("Notes")
            TextField("Where it lives, repotting, anything", text: $notes, axis: .vertical)
                .lineLimit(3...10)
                .focused($notesFocused)
                .accessibilityLabel("Notes")
                .accessibilityIdentifier("notesField")
        }
        .kitCard()
    }

    private func setReminders(_ on: Bool, _ plant: GardenPlant) {
        guard pro.isPro else {
            paywall = PaywallTrigger(reason: "Watering reminders are part of Plant ID Pro.")
            return
        }
        guard on else {
            var off = plant
            off.remindersOn = false
            garden.update(off)
            return
        }
        let id = plant.id
        Task {
            // iOS shows its own permission prompt; this toggle is the explanation.
            let granted = await WateringReminders.requestPermission()
            if granted, var current = garden.plant(id) {
                current.remindersOn = true
                garden.update(current)
                toast = "Reminders on"
            } else {
                permissionDenied = true
            }
        }
    }

    private func saveText() {
        guard loaded, var p = plant else { return }
        let trimmed = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        guard p.notes != notes || p.nickname != trimmed else { return }
        p.notes = notes
        p.nickname = trimmed
        garden.update(p)
    }
}

/// How much of the time until the next watering is left.
struct WaterRing: View {
    let fraction: Double

    var body: some View {
        ZStack {
            Circle().stroke(Kit.blue.opacity(0.16), lineWidth: 8)
            Circle().trim(from: 0, to: CGFloat(fraction))
                .stroke(Kit.blue, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Image(systemName: fraction > 0 ? "drop.fill" : "drop")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(Kit.blue)
        }
        .frame(width: 76, height: 76)
        .accessibilityHidden(true)
    }
}
