import SwiftUI
import UniformTypeIdentifiers

/// Name, appearance, connections, coach, notifications, rest timer and data backup.
struct SettingsView: View {
    @Environment(Store.self) private var store
    @Environment(RestTimer.self) private var rest
    @Environment(Connections.self) private var connections
    @State private var disconnecting = false
    @State private var importing = false
    @State private var importFile: URL?
    @State private var importError: String?
    @State private var coachTick = 0
    @AppStorage(RestTimer.autoKey) private var restAuto = true
    @AppStorage("gt_name") private var name = "Ivan"

    var body: some View {
        NavigationStack {
            Form {
                Group {
                Section {
                    TextField("Name", text: $name)
                        .textContentType(.givenName)
                } header: { Text("Your name") } footer: { Footnote("For the greeting on Today.") }
                AppearanceSection()
                Section {
                    Toggle(isOn: Binding(get: { Coach.autoApply }, set: { Coach.autoApply = $0; coachTick += 1 })) {
                        Label { Text("Auto-set weights") } icon: { IconBadge(systemName: "scope", color: Theme.lift) }
                    }
                    .id(coachTick)
                } header: { Text("Coach") } footer: { Footnote("Fills each workout with the coach's targets.") }
                Section("Timers") {
                    Stepper(value: Binding(get: { rest.defaultSec }, set: { rest.setDefault($0) }),
                            in: RestTimer.minSec...RestTimer.maxSec, step: 15) {
                        Label { LabeledContent("Default rest", value: fmtClock(Double(rest.defaultSec))) } icon: { IconBadge(systemName: "timer", color: .orange) }
                    }
                    Toggle(isOn: $restAuto) {
                        Label { Text("Auto-start") } icon: { IconBadge(systemName: "play.fill", color: Theme.lift) }
                    }
                }
                NotificationsSection()
                dataSection
                connectionsSection
                Section("About") {
                    LabeledContent("Version", value: appVersion)
                    LabeledContent("Lift days", value: "\(store.db.activeDays.count)")
                    LabeledContent("Workouts", value: "\(store.db.sessions.filter { $0.finishedAt != nil && !$0.isDeleted }.count)")
                    HStack {
                        Text("Source code")
                        Spacer()
                        Link("Open GitHub", destination: URL(string: "https://github.com/Ivan-Shishkin-Dev/gymtrak-swift-rewrite")!)
                            .buttonStyle(ControlButtonStyle(compact: true))
                    }
                }
                }.listRowBackground(Page.fill)
            }
            .pageBackground()
            .topLeftTitle("Settings")
            .clearsDock()
            .safeAreaPadding(.bottom, 12)
        }
    }

    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }

    // MARK: Sections

    @ViewBuilder private var connectionsSection: some View {
        Section {
            HStack {
                Label { Text("Apple Health") } icon: { IconBadge(systemName: "heart.fill", color: .pink) }
                Spacer()
                if connections.healthConnected {
                    Button("Disconnect") { disconnecting = true }
                        .buttonStyle(ControlButtonStyle(compact: true)).accessibilityLabel("Disconnect Apple Health")
                } else if connections.healthAvailable {
                    Button("Connect") { Task { await connections.connectHealth() } }
                        .buttonStyle(ControlButtonStyle(compact: true)).accessibilityLabel("Connect Apple Health")
                } else {
                    Text("Needs paid account").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .confirmationDialog("Disconnect Apple Health?", isPresented: $disconnecting, titleVisibility: .visible) {
                Button("Disconnect", role: .destructive) { connections.disconnectHealth() }
            }
            if connections.healthConnected {
                HStack {
                    Text("\(connections.runs.count) runs")
                    Spacer()
                    if connections.refreshing { ProgressView().frame(minHeight: 44) } else {
                        Button("Refresh") { Task { await connections.refresh() } }
                            .buttonStyle(ControlButtonStyle(compact: true)).accessibilityLabel("Refresh runs")
                    }
                }
            }
            if let error = connections.lastError {
                Text(error).font(.footnote).foregroundStyle(Theme.warning)
            }
        } header: {
            Text("Integrations")
        }
    }

    @ViewBuilder private var dataSection: some View {
        Section {
            // The file is only written when you tap, not every time Settings redraws.
            HStack {
                Label { Text("Export backup") } icon: { IconBadge(systemName: "square.and.arrow.up", color: .indigo) }
                Spacer()
                ShareLink(item: BackupExport(db: store.db), preview: SharePreview("GymTrak Backup")) { Text("Export") }
                    .buttonStyle(ControlButtonStyle(compact: true)).accessibilityLabel("Export backup")
            }
            HStack {
                Label { Text("Import backup") } icon: { IconBadge(systemName: "square.and.arrow.down", color: .indigo) }
                Spacer()
                Button("Import") { importing = true }
                    .buttonStyle(ControlButtonStyle(compact: true)).accessibilityLabel("Import backup")
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                // Import replaces everything, so ask first.
                if let url = try? result.get() { importFile = url } else { importError = "Couldn't open that file." }
            }
            .confirmationDialog("Replace everything with this backup?",
                                isPresented: Binding(get: { importFile != nil }, set: { if !$0 { importFile = nil } }),
                                titleVisibility: .visible) {
                Button("Replace", role: .destructive) {
                    guard let url = importFile else { return }
                    do { try store.importBackup(from: url); importError = nil }
                    catch { importError = "Not a GymTrak backup." }
                }
            } message: { Text("Everything on this iPhone is replaced.") }
            NavigationLink { BackupsView() } label: {
                Label { Text("Daily backups") } icon: { IconBadge(systemName: "clock.arrow.circlepath", color: .indigo) }
            }
            if let error = importError ?? store.loadError ?? store.saveError {
                Text(error).font(.footnote).foregroundStyle(Theme.warning)
            }
        } header: {
            Text("Data")
        } footer: {
            Footnote("Saved on this iPhone and in its iCloud Backup. Import replaces everything.")
        }
    }

}

/// The backup file for the share sheet, written when it's asked for.
struct BackupExport: Transferable {
    let db: Snapshot

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .json) { item in
            let url = URL.temporaryDirectory.appending(path: "gymtrak-backup-\(DateKey.key(Date())).json")
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(item.db).write(to: url)
            return SentTransferredFile(url)
        }
    }
}

/// The automatic daily copies. Tap one to go back to it.
struct BackupsView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var copies: [BackupCopy] = []
    @State private var target: BackupCopy?
    @State private var error: String?

    var body: some View {
        List {
            Section { Group {
                if copies.isEmpty { Text("None yet.").foregroundStyle(.secondary) }
                ForEach(copies) { copy in
                    HStack {
                        Text(DateKey.label(copy.date, "EEEE, MMM d")).foregroundStyle(Page.text)
                        Spacer()
                        Button("Restore") { target = copy }
                            .buttonStyle(ControlButtonStyle(compact: true))
                            .accessibilityLabel("Restore \(DateKey.label(copy.date, "EEEE, MMM d"))")
                    }
                }
                if let error { Text(error).font(.footnote).foregroundStyle(Theme.warning) }
            }.listRowBackground(Page.fill) } footer: {
                Footnote("One copy a day, last \(Store.backupsKept) kept. Each is your data from the first time you opened the app that day.")
            }
        }
        .pageBackground()
        .navigationTitle("Daily backups")
        .navigationBarTitleDisplayMode(.inline)
        .clearsDock()
        .onAppear { copies = store.backups() }
        .confirmationDialog("Go back to \(target.map { DateKey.label($0.date, "MMM d") } ?? "this copy")?",
                            isPresented: Binding(get: { target != nil }, set: { if !$0 { target = nil } }), titleVisibility: .visible) {
            Button("Restore", role: .destructive) {
                guard let t = target else { return }
                do { try store.importBackup(from: t.url); error = nil; dismiss() }
                catch { self.error = "Couldn't read that copy." }
            }
        } message: { Text("Replaces everything since then.") }
    }
}

/// Accent swatches, a custom color picker, and the matte black background switch.
private struct AppearanceSection: View {
    @State private var look = Appearance.shared
    @State private var custom: Color = Appearance.shared.accent

    var body: some View {
        Section {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 14) {
                ForEach(Appearance.presets) { p in
                    swatch(Color(hex: p.hex), name: p.name, selected: look.accentID == p.id, matte: p.id == "matte") {
                        look.accentID = p.id
                    }
                }
            }
            .padding(.vertical, 6)
            ColorPicker(selection: Binding(get: { custom }, set: { custom = $0; look.setCustom($0) }), supportsOpacity: false) {
                Label { Text("Custom color") } icon: {
                    IconBadge(systemName: "paintpalette.fill", color: look.accentID == "custom" ? look.accent : .gray)
                }
            }
            Toggle(isOn: $look.matteBackground) {
                Label { Text("Matte black background") } icon: { IconBadge(systemName: "moon.fill", color: Color(hex: 0x3A3A3C)) }
            }
        } header: {
            Text("Appearance")
        } footer: {
            Footnote(look.matteBackground ? "Always dark." : "Follows your phone's light or dark mode.")
        }
    }

    private func swatch(_ color: Color, name: String, selected: Bool, matte: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    Circle()
                        .fill(matte ? Color(hex: 0x191919) : color)
                        .overlay(Circle().strokeBorder(matte ? color.opacity(0.5) : .clear, lineWidth: 1.5))
                        .frame(width: 40, height: 40)
                    if selected {
                        Image(systemName: "checkmark").font(.system(size: 15, weight: .bold))
                            .foregroundStyle(matte ? .white : (color.isLight ? .black : .white))
                    }
                }
                .overlay(Circle().stroke(selected ? Color.primary.opacity(0.6) : .clear, lineWidth: 2).padding(-4))
                Text(name).font(.caption2).foregroundStyle(Color(.secondaryLabel))
            }
        }
        .buttonStyle(.borderless)
        .sensoryFeedback(.selection, trigger: selected)
    }
}

/// Reminder switches and times. Any change re-plans the next week of notifications.
private struct NotificationsSection: View {
    @Environment(Store.self) private var store
    @Environment(Connections.self) private var connections
    typealias K = NotificationPrefs.Key
    private static let d = NotificationPrefs()

    @AppStorage(K.workout) private var workout = d.workout
    @AppStorage(K.workoutTime) private var workoutTime = d.workoutTime
    @AppStorage(K.missed) private var missed = d.missed
    @AppStorage(K.missedTime) private var missedTime = d.missedTime
    @AppStorage(K.recap) private var recap = d.recap
    @AppStorage(K.rest) private var rest = d.rest
    @State private var denied = false

    var body: some View {
        Section {
            if denied {
                HStack {
                    Label { Text("Notifications are off") } icon: { IconBadge(systemName: "bell.slash.fill", color: Theme.warning) }
                    Spacer()
                    Button("Allow") {
                        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
                    }.buttonStyle(ControlButtonStyle(compact: true)).accessibilityLabel("Allow notifications")
                }
            }
            row("Workout reminder", "dumbbell.fill", Theme.lift, isOn: $workout, time: $workoutTime)
            row("Not logged yet", "exclamationmark.circle.fill", .orange, isOn: $missed, time: $missedTime)
            Toggle(isOn: $recap) {
                Label { LabeledContent("Weekly recap", value: "Sun 7 PM") } icon: { IconBadge(systemName: "chart.bar.fill", color: Theme.run) }
            }
            Toggle(isOn: $rest) {
                Label { Text("Rest over") } icon: { IconBadge(systemName: "timer", color: .orange) }
            }
        } header: {
            Text("Notifications")
        } footer: {
            Footnote("Training days only. Skipped once you've logged it.")
        }
        .task { denied = await Notifier.isDenied() }
        .onChange(of: [workout, missed, recap, rest]) { _, new in apply(askIfNeeded: new.contains(true)) }
        .onChange(of: [workoutTime, missedTime]) { apply(askIfNeeded: false) }
    }

    @ViewBuilder
    private func row(_ title: String, _ icon: String, _ color: Color, isOn: Binding<Bool>, time: Binding<Int>) -> some View {
        Toggle(isOn: isOn) {
            Label { Text(title) } icon: { IconBadge(systemName: icon, color: color) }
        }
        if isOn.wrappedValue {
            DatePicker("Time", selection: Binding(
                get: { Calendar.current.startOfDay(for: .now).addingTimeInterval(TimeInterval(time.wrappedValue * 60)) },
                set: { let c = Calendar.current.dateComponents([.hour, .minute], from: $0); time.wrappedValue = (c.hour ?? 0) * 60 + (c.minute ?? 0) }
            ), displayedComponents: .hourAndMinute)
            .padding(.leading, 46)
        }
    }

    private func apply(askIfNeeded: Bool) {
        let db = store.db, runs = connections.runs
        Task {
            if askIfNeeded { _ = await Notifier.requestPermission() }
            denied = await Notifier.isDenied()
            await Notifier.reschedule(db, runs: runs)
        }
    }
}
