import SwiftUI

/// Add or edit a trip. Also reviews a measured drive before it is saved.
struct TripForm: View {
    /// Typed miles are parsed live, so Save works without leaving the field first.
    static func parse(_ text: String) -> Double {
        let f = NumberFormatter(); f.numberStyle = .decimal; f.locale = .current
        let t = text.trimmingCharacters(in: .whitespaces)
        let v = f.number(from: t)?.doubleValue ?? Double(t.replacingOccurrences(of: ",", with: ".")) ?? 0
        // Two decimals, as in the export.
        return v.isFinite && v > 0 ? min((v * 100).rounded() / 100, 10_000) : 0
    }

    static func format(_ miles: Double) -> String {
        let f = NumberFormatter(); f.numberStyle = .decimal; f.locale = .current
        f.maximumFractionDigits = 2; f.usesGroupingSeparator = false
        return f.string(from: NSNumber(value: miles)) ?? String(miles)
    }

    @State var trip: Trip
    let isNew: Bool
    /// True when this trip is over the free trips of its month.
    let needsPro: (Trip) -> Bool
    /// Save and delete return false when it didn't work; the form then stays open.
    let onSave: (Trip) -> Bool
    let onDiscard: () -> Void
    let onDelete: () -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDiscard = false
    @State private var confirmDelete = false
    @State private var showPaywall = false
    @State private var milesText: String
    @ScaledMetric(relativeTo: .largeTitle) private var milesSize: CGFloat = 50

    init(trip: Trip, isNew: Bool, needsPro: @escaping (Trip) -> Bool, onSave: @escaping (Trip) -> Bool,
         onDiscard: @escaping () -> Void, onDelete: @escaping () -> Bool) {
        _trip = State(initialValue: trip)
        _milesText = State(initialValue: trip.miles > 0 ? TripForm.format(trip.miles) : "")
        self.isNew = isNew
        self.needsPro = needsPro
        self.onSave = onSave
        self.onDiscard = onDiscard
        self.onDelete = onDelete
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    milesCard
                    routeCard
                    purposeCard
                    detailsCard
                    if !isNew { deleteButton }
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Kit.page.ignoresSafeArea())
            .navigationTitle(isNew ? "New Trip" : "Edit Trip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { formToolbar }
            .sheet(isPresented: $showPaywall) { PaywallView() }
            .confirmationDialog("Discard this drive?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Discard drive", role: .destructive) { onDiscard(); dismiss() }
            }
        }
    }

    @ToolbarContentBuilder private var formToolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button(trip.tracked && isNew ? "Discard" : "Cancel") {
                if trip.tracked && isNew { confirmDiscard = true } else { onDiscard(); dismiss() }
            }
        }
        ToolbarItem(placement: .confirmationAction) {
            Button("Save") { save() }
                .fontWeight(.semibold)
                .disabled(!(trip.miles > 0))
                .accessibilityIdentifier("saveTripButton")
        }
    }

    private func save() {
        if needsPro(trip) { showPaywall = true } else if onSave(trip) { dismiss() }
    }

    // MARK: Miles

    private var milesCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Miles (one way)").font(.subheadline.weight(.medium)).opacity(0.92).accessibilityHidden(true)
            TextField("", text: $milesText, prompt: Text("0.0").foregroundColor(.white.opacity(0.55)))
                .onChange(of: milesText) { _, new in trip.miles = TripForm.parse(new) }
                .keyboardType(.decimalPad)
                .font(.system(size: milesSize, weight: .bold, design: .rounded))
                .tint(.white)
                .accessibilityLabel("Miles (one way)")
                .accessibilityIdentifier("milesField")
            HStack {
                Text("Total \(Show.miles(trip.totalMiles))").accessibilityIdentifier("formTotal")
                Spacer(minLength: 8)
                if let v = MileageRates.value(of: trip), v > 0 {
                    Text(Show.money(v)).accessibilityLabel("Estimated value \(Show.money(v))")
                }
            }
            .font(.headline)
            .monospacedDigit()
        }
        .foregroundStyle(.white)
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Kit.gradient, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    // MARK: Route

    private var routeCard: some View {
        VStack(spacing: 0) {
            stopField("From", systemName: "circle", text: $trip.from, id: "fromField")
            Divider().padding(.leading, 34)
            stopField("To", systemName: "mappin.circle.fill", text: $trip.to, id: "toField")
            Divider().padding(.leading, 34)
            Toggle(isOn: $trip.roundTrip) {
                HStack(spacing: 12) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .foregroundStyle(Kit.blue).frame(width: 22).accessibilityHidden(true)
                    Text("Round trip")
                }
            }
            .tint(Kit.blue)
            .accessibilityIdentifier("roundTripToggle")
            .frame(minHeight: 52)
        }
        .kitCard()
    }

    private func stopField(_ title: String, systemName: String, text: Binding<String>, id: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: systemName)
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(Kit.blue)
                .frame(width: 22)
                .accessibilityHidden(true)
            TextField(title, text: text)
                .frame(minHeight: 52)
                .accessibilityIdentifier(id)
        }
    }

    // MARK: Purpose

    private var purposeCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                ForEach(Purpose.allCases) { purposeButton($0) }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("purposePicker")
            rateNote
        }
        .kitCard()
    }

    private func purposeButton(_ p: Purpose) -> some View {
        let on = trip.purpose == p
        return Button { trip.purpose = p } label: {
            VStack(spacing: 7) {
                Image(systemName: p.icon).font(.system(size: 20, weight: .semibold)).frame(height: 24)
                Text(p.title).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.65)
            }
            .foregroundStyle(on ? Color.white : Color.primary)
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: 68)
            .background(on ? AnyShapeStyle(Kit.blue) : AnyShapeStyle(Kit.tint),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(p.title)
        .accessibilityAddTraits(on ? [.isSelected] : [])
        .accessibilityIdentifier("purpose-\(p.rawValue)")
    }

    @ViewBuilder private var rateNote: some View {
        if let rate = MileageRates.rate(trip.purpose, on: trip.day()) {
            if rate > 0 {
                Text("IRS rate for this date: \(Show.cents(rate)) per mile").font(.footnote).foregroundStyle(.secondary)
            }
        } else {
            Text("This version has no IRS rate for this date.").font(.footnote).foregroundStyle(.orange)
        }
    }

    // MARK: Date, notes, delete

    private var day: Binding<Date> {
        Binding(get: { trip.day() }, set: { trip.setDay($0) })
    }

    private var detailsCard: some View {
        VStack(spacing: 0) {
            // After a flight west the day of the trip can still be ahead.
            DatePicker("Date", selection: day, in: ...max(Date(), trip.day()), displayedComponents: .date)
                .frame(minHeight: 52)
            if needsPro(trip) {
                Text("The \(TripStore.freeTripsPerMonth) free trips of this month are used. Choose another month, or get Pro to save this trip.")
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 12)
                    .accessibilityIdentifier("monthFullNote")
            }
            Divider()
            TextField("Business reason or notes", text: $trip.notes, axis: .vertical)
                .padding(.vertical, 15)
                .accessibilityIdentifier("notesField")
        }
        .kitCard()
    }

    private var deleteButton: some View {
        Button(role: .destructive) { confirmDelete = true } label: {
            Label("Delete Trip", systemImage: "trash")
                .font(.headline)
                .foregroundStyle(.red)
                .frame(maxWidth: .infinity, minHeight: 54)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("deleteTripButton")
        .confirmationDialog("Delete this trip?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete trip", role: .destructive) { if onDelete() { dismiss() } }
        }
    }
}

extension View {
    func saveFailedAlert(_ shown: Binding<Bool>) -> some View {
        alert("Couldn't save your trips", isPresented: shown) {
            Button("OK", role: .cancel) {}
        } message: { Text("Check that your iPhone has free storage, then try again.") }
    }
}
