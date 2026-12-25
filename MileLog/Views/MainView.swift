import SwiftUI

enum AppTab: Hashable { case drive, trips, reports, settings }

struct EditRequest: Identifiable {
    let id = UUID()
    let trip: Trip
    let isNew: Bool
    /// True when the trip came from GPS, so its saved draft must be cleared afterwards.
    var fromDrive = false
}

/// Four tabs, the raised "add by hand" button, and every sheet and alert that tabs share.
struct MainView: View {
    @EnvironmentObject var store: TripStore
    @EnvironmentObject var pro: ProStore
    @EnvironmentObject var tracker: DriveTracker

    @State private var tab: AppTab = .drive
    @State private var editing: EditRequest?
    @State private var showPaywall = false
    @State private var year = Calendar.here.component(.year, from: Date())

    private let tabs = [
        KitTab(AppTab.drive, "Drive", "car.fill"),
        KitTab(AppTab.trips, "Trips", "map.fill"),
        KitTab(AppTab.reports, "Reports", "chart.bar.fill"),
        KitTab(AppTab.settings, "Settings", "gearshape.fill"),
    ]

    private var years: [Int] {
        let used = store.trips.map { $0.year() }
        return Set(used + [year, Calendar.here.component(.year, from: Date())]).sorted(by: >)
    }

    var body: some View {
        page
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaInset(edge: .bottom, spacing: 0) { bottomBar }
            .background(Kit.page.ignoresSafeArea())
            .sheet(isPresented: $showPaywall) { PaywallView() }
            .sheet(item: $editing) { form($0) }
            .alert(tracker.problem?.title ?? "", isPresented: problemShown, presenting: tracker.problem) { _ in
                Button("Open Settings") {
                    if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) }
                }
                Button("Cancel", role: .cancel) {}
            } message: { Text($0.message) }
            .saveFailedAlert(saveFailedHere)
    }

    private var problemShown: Binding<Bool> {
        Binding(get: { tracker.problem != nil }, set: { if !$0 { tracker.problem = nil } })
    }

    /// While the form is open it shows the message itself: an alert can't appear below a sheet.
    private var saveFailedHere: Binding<Bool> {
        Binding(get: { store.saveFailed && editing == nil }, set: { if !$0 { store.saveFailed = false } })
    }

    @ViewBuilder private var page: some View {
        switch tab {
        case .drive:
            if tracker.isTracking {
                ActiveDriveView(onEnd: { endDrive() })
            } else {
                HomeView(canRecover: editing == nil,
                         onStart: { ifAllowed { tracker.start() } },
                         onRecover: { recoverDrive() },
                         onOpen: { open($0) },
                         onSeeAll: { showAllTrips() },
                         onPro: { showPaywall = true })
            }
        case .trips:
            TripsView(years: years, year: $year, onOpen: { open($0) })
        case .reports:
            ReportsView(years: years, year: $year, onPro: { showPaywall = true })
        case .settings:
            SettingsView(onPro: { showPaywall = true })
        }
    }

    private var bottomBar: some View {
        VStack(spacing: 0) {
            if tracker.isTracking && tab != .drive {
                DriveStrip { tab = .drive }
            }
            KitTabBar(tabs: tabs, selection: $tab, actionIcon: "plus", actionLabel: "Add trip by hand",
                      actionID: "addTripButton",
                      action: { editing = EditRequest(trip: Trip(), isNew: true) })
        }
    }

    private func form(_ req: EditRequest) -> some View {
        TripForm(trip: req.trip, isNew: req.isNew, needsPro: { needsPro($0, req) }) { saved in
            // The measured drive stays on the iPhone until its trip is really saved.
            guard store.save(saved) else { return false }
            if req.fromDrive { tracker.clearDraft() }
            return true
        } onDiscard: {
            if req.fromDrive { tracker.clearDraft() }
        } onDelete: {
            store.delete(req.trip)
        }
        // A measured drive can't be lost by swiping the sheet away.
        .interactiveDismissDisabled(req.fromDrive)
        .saveFailedAlert($store.saveFailed)
    }

    /// Only new trips typed by hand count here: editing and measured drives are never blocked.
    private func needsPro(_ trip: Trip, _ req: EditRequest) -> Bool {
        req.isNew && !req.fromDrive && !store.canAdd(isPro: pro.isPro, on: trip.day())
    }

    private func open(_ trip: Trip) { editing = EditRequest(trip: trip, isNew: false) }

    private func showAllTrips() {
        year = store.trips.first?.year() ?? Calendar.here.component(.year, from: Date())
        tab = .trips
    }

    private func endDrive() {
        editing = EditRequest(trip: tracker.stop(), isNew: true, fromDrive: true)
    }

    private func recoverDrive() {
        if let t = tracker.recoverInterrupted() { editing = EditRequest(trip: t, isNew: true, fromDrive: true) }
    }

    private func ifAllowed(_ run: () -> Void) {
        if store.canAdd(isPro: pro.isPro) { run() } else { showPaywall = true }
    }
}
