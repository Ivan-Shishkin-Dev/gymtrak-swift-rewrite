import SwiftUI

/// Screen-level navigation state shared across tabs.
@MainActor
@Observable
final class AppNav {
    enum Tab: Hashable { case today, history, plan, settings }
    var tab = Tab.today
    var showWorkout = false
    /// Set right after finishing; opens the finish summary sheet.
    var completed: (sessionId: String, label: String)?
    /// "Undo finish" on the summary: reopen the workout once the sheet is gone.
    var reopenAfterSummary = false
    /// How tall the Resume bar is right now; 0 when there's no workout open.
    var dockHeight: CGFloat = 0
}

extension View {
    /// For pages pushed inside a tab: the Resume bar's inset doesn't reach them, so the end of the page hides behind it.
    func clearsDock() -> some View { modifier(ClearsDock()) }
}

private struct ClearsDock: ViewModifier {
    @Environment(AppNav.self) private var nav
    func body(content: Content) -> some View { content.contentMargins(.bottom, nav.dockHeight, for: .scrollContent) }
}

struct RootView: View {
    @Environment(Store.self) private var store
    @Environment(RestTimer.self) private var rest
    @Environment(Connections.self) private var connections
    @Environment(\.scenePhase) private var scenePhase
    @State private var nav = AppNav()
    @State private var loading = true
    @State private var showSummary = false

    var body: some View {
        ZStack {
            tabs
            if loading {
                LoadingView().transition(.opacity.combined(with: .scale(scale: 1.05)))
            }
        }
        .task {
            // Launch with -holdLoading to keep the splash up (for tweaking it).
            if ProcessInfo.processInfo.arguments.contains("-holdLoading") { return }
            // Health loads while the splash shows, not after it.
            async let refreshed: Void = connections.refresh()
            // Mid-workout there's no splash: straight back to the bar.
            if store.db.openLift() != nil {
                loading = false
            } else {
                try? await Task.sleep(for: .seconds(0.6))
                withAnimation(.easeInOut(duration: 0.3)) { loading = false }
            }
            await refreshed
            refreshRacePlan()
            refreshOutputs()
        }
    }

    private var tabs: some View {
        TabView(selection: $nav.tab) {
            Tab("Today", systemImage: "house", value: AppNav.Tab.today) {
                TodayView().safeAreaInset(edge: .bottom) { dock }
            }
            Tab("History", systemImage: "clock.arrow.circlepath", value: AppNav.Tab.history) {
                HistoryView().safeAreaInset(edge: .bottom) { dock }
            }
            Tab("Plan", systemImage: "list.bullet.rectangle", value: AppNav.Tab.plan) {
                PlanView().safeAreaInset(edge: .bottom) { dock }
            }
            Tab("Settings", systemImage: "gearshape", value: AppNav.Tab.settings) {
                SettingsView().safeAreaInset(edge: .bottom) { dock }
            }
            // A failed save shows on the Settings tab.
            .badge(store.saveError == nil && store.loadError == nil ? 0 : 1)
        }
        .tint(Theme.lift)
        .toggleStyle(SwitchToggleStyle(tint: Theme.toggle))
        .environment(nav)
        .preferredColorScheme(Appearance.shared.matteBackground ? .dark : nil)
        .fullScreenCover(isPresented: $nav.showWorkout) {
            WorkoutView().environment(nav).tint(Theme.lift)
        }
        .sheet(isPresented: $showSummary, onDismiss: {
            if !Store.isDemo, let id = nav.completed?.sessionId,
               let session = store.db.sessions.first(where: { $0.id == id }), let end = session.finishedAt {
                let start = Date(timeIntervalSince1970: session.startedAt / 1000)
                Task { await connections.saveLift(start: start, end: Date(timeIntervalSince1970: end / 1000)) }
            }
            nav.completed = nil
            if nav.reopenAfterSummary { nav.reopenAfterSummary = false; nav.showWorkout = true }
        }) {
            if let id = nav.completed?.sessionId {
                WorkoutSummaryView(sessionId: id).environment(nav)
                    .presentationDetents([.medium, .large])
                    .tint(Theme.lift)
            }
        }
        .onChange(of: nav.completed?.sessionId) { _, id in
            guard id != nil else { return }
            // Wait for the workout cover to finish dismissing; SwiftUI drops a sheet presented mid-dismiss.
            Task {
                try? await Task.sleep(for: .milliseconds(600))
                showSummary = true
            }
        }
        .onChange(of: store.db.maxUpdatedAt) { refreshOutputs() }
        .onChange(of: connections.runs.count) {
            refreshRacePlan()
            refreshOutputs()
        }
        .onChange(of: rest.endsAt) {
            syncLiveRest()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task {
                    await connections.refresh()
                    refreshRacePlan()
                    refreshOutputs()
                }
            }
            // Changes are written a moment after each tap; leaving the app writes whatever is waiting.
            if phase != .active { store.flush() }
            if phase == .background { refreshOutputs() }
        }
    }

    /// Rebuild remaining race runs from the latest Health data, including recovery-only changes.
    private func refreshRacePlan() {
        store.mutate { $0.refreshRace(runs: connections.runs, recovery: connections.recovery) }
        // The Zone 2 plan adjusts from the runs done. Only save when a rule changed something.
        var trial = store.db
        if trial.adjustRuns(runs: trial.allRuns(synced: connections.runs)) {
            store.mutate { $0.adjustRuns(runs: $0.allRuns(synced: connections.runs)) }
        }
    }

    /// One bar above the tab bar while a workout is open: progress, rest, Resume.
    /// Rest countdown on the lock screen, with the set that's up next.
    private func syncLiveRest() {
        let next = store.db.nextSet()
        LiveRest.sync(startedAt: rest.startedAt, endsAt: rest.endsAt, workout: next?.workout, next: next)
    }

    private func refreshOutputs() {
        if rest.isActive { syncLiveRest() }
        let db = store.db, runs = connections.runs
        Task { await Notifier.reschedule(db, runs: runs) }
    }

    @ViewBuilder private var dock: some View {
        if let open = store.db.openLift() {
            ResumeBanner(session: open) { nav.showWorkout = true }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { nav.dockHeight = $0 }
                .onDisappear { if store.db.openLift() == nil { nav.dockHeight = 0 } }
        }
    }
}

struct ResumeBanner: View {
    let session: Session
    let onResume: () -> Void
    @Environment(Store.self) private var store
    @Environment(RestTimer.self) private var rest

    var body: some View {
        let sets = store.db.sets(of: session.id)
        let done = sets.filter(\.isDone).count
        Button(action: onResume) {
            HStack(spacing: 12) {
                Image(systemName: "figure.strengthtraining.traditional")
                    .font(.title3).foregroundStyle(Theme.lift)
                VStack(alignment: .leading, spacing: 1) {
                    Text(store.db.day(session.dayId)?.name ?? session.dayNameSnapshot ?? "Workout").font(.headline)
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        let left = rest.remaining(at: ctx.date)
                        HStack(spacing: 6) {
                            Text("\(done)/\(sets.count) sets")
                            if rest.isActive {
                                Text("·")
                                Text(left >= 0 ? "Rest \(fmtClock(left))" : "Rest over")
                                    .foregroundStyle(left >= 0 ? Theme.lift : Theme.warning)
                                    .monospacedDigit()
                            }
                        }
                        .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Text("Resume")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16).frame(minHeight: 40)
                    .controlSurface(on: true)
            }
            .padding(.horizontal, Page.gutter).padding(.vertical, 12)
            .background(Page.fill)
            .overlay(alignment: .top) { Rectangle().fill(Page.divider).frame(height: 1) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

