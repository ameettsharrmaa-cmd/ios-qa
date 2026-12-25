import SwiftUI

@MainActor
struct PlayerSheetView: View {
    let sheet: PlayerSheet

    var body: some View {
        switch sheet {
        case .chapters: ChaptersSheet()
        case .speed: SpeedSheet()
        case .sleep: SleepSheet()
        }
    }
}

@MainActor
struct ChaptersSheet: View {
    @EnvironmentObject var player: ListenPlayer
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    if let book = player.book {
                        ForEach(Array(book.chapters.enumerated()), id: \.offset) { index, chapter in
                            row(index, chapter).id(index)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
                .background(Kit.page.ignoresSafeArea())
                .onAppear { proxy.scrollTo(player.chapterIndex, anchor: .center) }
            }
            .navigationTitle("Chapters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.accessibilityIdentifier("chaptersDone")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func row(_ index: Int, _ chapter: EPChapter) -> some View {
        let isCurrent = index == player.chapterIndex
        return Button {
            player.goToChapter(index)
            dismiss()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isCurrent ? "speaker.wave.2.fill" : "text.book.closed")
                    .foregroundStyle(isCurrent ? Kit.blue : Color.secondary)
                    .frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(chapter.title).font(.body.weight(isCurrent ? .semibold : .regular)).foregroundStyle(Color.primary)
                    Text(ListenTime.label(ListenTime.seconds(characters: chapter.length, speed: player.effectiveSpeed)))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(minHeight: 44)
        }
        .listRowBackground(isCurrent ? Kit.tint : Kit.card)
        .accessibilityAddTraits(isCurrent ? [.isSelected] : [])
        .accessibilityIdentifier("chapterRow")
    }
}

@MainActor
struct SpeedSheet: View {
    @EnvironmentObject var player: ListenPlayer
    @EnvironmentObject var pro: ProStore
    @EnvironmentObject var meter: SpeedMeter
    @Environment(\.dismiss) private var dismiss
    @State private var showPaywall = false

    var body: some View {
        let curve = meter.curve(for: player.voice)
        ScrollView {
            VStack(spacing: 18) {
                Text(SpeedCurve.label(player.effectiveSpeed))
                    .font(.system(size: 54, weight: .bold, design: .rounded))
                    .foregroundStyle(Kit.blue)
                    .accessibilityLabel("Speed \(SpeedCurve.label(player.effectiveSpeed))")
                    .accessibilityIdentifier("speedValue")
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 10)], spacing: 10) {
                    ForEach(curve.available, id: \.self) { chip($0) }
                }
                Label(curve.isMeasured ? "Timed on this iPhone for this voice" : "Approximate until this voice has been timed",
                      systemImage: curve.isMeasured ? "checkmark.circle.fill" : "clock")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button("Done") { dismiss() }
                    .buttonStyle(KitPrimaryButtonStyle())
                    .accessibilityIdentifier("speedDone")
            }
            .padding(24)
        }
        .background(Kit.page.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .sheet(isPresented: $showPaywall) { PaywallView() }
        .task {
            if !player.isPlaying { await meter.measureIfNeeded(player.voice) }
        }
    }

    private func chip(_ speed: Double) -> some View {
        let locked = !pro.isPro && speed > LibraryLogic.freeMaxSpeed
        let selected = speed == player.effectiveSpeed
        return Button {
            if locked { showPaywall = true } else { player.speed = speed }
        } label: {
            HStack(spacing: 5) {
                if locked { Image(systemName: "lock.fill").font(.caption) }
                Text(SpeedCurve.label(speed)).font(.headline)
            }
            .foregroundStyle(selected ? Color.white : (locked ? Color.secondary : Color.primary))
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(selected ? Kit.blue : Kit.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(locked ? "\(SpeedCurve.label(speed)), Pro" : SpeedCurve.label(speed))
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityIdentifier("speed-\(SpeedCurve.label(speed))")
    }
}

@MainActor
struct SleepSheet: View {
    @EnvironmentObject var player: ListenPlayer
    @EnvironmentObject var pro: ProStore
    @Environment(\.dismiss) private var dismiss
    @State private var showPaywall = false

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                KitIconBox(systemName: "moon.zzz.fill", size: 72)
                status
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 10)], spacing: 10) {
                    ForEach(SleepChoice.minuteOptions, id: \.self) { minutes in
                        choice("\(minutes) min", .minutes(minutes), "sleep-\(minutes)")
                    }
                }
                choice("End of chapter", .endOfChapter, "sleep-chapter")
                if player.sleep != .off {
                    Button("Turn off") { player.setSleep(.off) }
                        .buttonStyle(KitSecondaryButtonStyle())
                        .accessibilityIdentifier("sleepOff")
                }
            }
            .padding(24)
        }
        .background(Kit.page.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .sheet(isPresented: $showPaywall) { PaywallView() }
    }

    @ViewBuilder
    private var status: some View {
        if let date = player.sleepDate, date > Date() {
            Text(timerInterval: Date()...date, countsDown: true)
                .font(.title.bold().monospacedDigit())
                .foregroundStyle(Kit.blue)
        } else {
            Text(player.sleep == .endOfChapter ? "Stops after this chapter" : "Stop playing after").font(.title3.bold())
        }
    }

    private func choice(_ title: String, _ value: SleepChoice, _ id: String) -> some View {
        let selected = player.sleep == value
        return Button {
            guard pro.isPro else { showPaywall = true; return }
            player.setSleep(value)
            dismiss()
        } label: {
            HStack(spacing: 5) {
                if !pro.isPro { Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary) }
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(selected ? Color.white : Color.primary)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(selected ? Kit.blue : Kit.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(pro.isPro ? title : "\(title), Pro")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityIdentifier(id)
    }
}
