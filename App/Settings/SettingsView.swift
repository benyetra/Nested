import CloudKit
import NestedCore
import NestedData
import SQLiteData
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
  @Environment(AppModel.self) private var model
  private var snapshot: NestedSnapshot { SideEffects.shared.snapshot }

  @AppStorage(NotificationService.feedReminderKey) private var feedReminders = false
  @State private var nightMode = DevicePrefs.nightMode
  @State private var ownerName = DevicePrefs.ownerName
  @State private var sharedRecord: SharedRecord?
  @State private var reportDays = 14
  @State private var reportURL: URL?
  @State private var csvURL: URL?
  @State private var importing = false
  @State private var importingHuckleberry = false
  @State private var confirmingDeleteAll = false
  @State private var isSharing = false
  @State private var partnerToRemove: Partner?
  @State private var addingDueDate = false

  var body: some View {
    NavigationStack {
      if let baby = snapshot.baby {
        form(baby)
          .nestedListBackground()
          .actionBarInset(tab: .settings)
          .navigationTitle("Settings")
      } else {
        ContentUnavailableView("No baby yet", systemImage: "person.crop.circle.badge.plus")
          .navigationTitle("Settings")
      }
    }
  }

  private func form(_ baby: Baby) -> some View {
    Form {
      if !NestedBootstrap.problems.isEmpty {
        Section("Setup needed") {
          ForEach(NestedBootstrap.problems, id: \.self) { problem in
            Label(problem, systemImage: "exclamationmark.triangle.fill")
              .font(.footnote)
              .foregroundStyle(.orange)
          }
        }
      }
      Section {
        HStack(spacing: 14) {
          AvatarEditor(subject: Avatar.babySubject, name: baby.name, size: 64, tint: EventKind.bottle.color)
          TextField("Name", text: bind(baby, \.name))
            .font(.title3.weight(.semibold))
        }
        DatePicker(
          "Birth date",
          selection: Binding(get: { baby.birthDate ?? Date() }, set: { date in save(baby) { $0.birthDate = date } }),
          in: ...Date(), displayedComponents: .date)
        dueDateRows(baby)
        Picker("Feeding", selection: bind(baby, \.feedingMode)) {
          ForEach(FeedingMode.allCases, id: \.self) { Text($0.title).tag($0) }
        }
      } header: {
        Text("Baby")
      } footer: {
        if addingDueDate, snapshot.dueDate == nil {
          Text("Pick the due date to save it. This starts on the birth date.")
        }
      }

      Section {
        HStack(spacing: 14) {
          AvatarEditor(
            subject: Avatar.parentSubject(ownerName), name: ownerName, size: 56, tint: EventKind.nursing.color
          )
          .disabled(ownerName.trimmingCharacters(in: .whitespaces).isEmpty)
          TextField("Your name", text: $ownerName)
            .textContentType(.givenName)
            .onSubmit { commitOwner() }
            .onChange(of: ownerName) { _, _ in commitOwner() }
        }
      } header: {
        Text("This phone")
      } footer: {
        Text("Your photo (or initial) shows on everything you log. Enter your name first, then add a photo.")
      }

      Section("Display") {
        Picker("Units", selection: bind(baby, \.unit)) {
          ForEach(VolumeUnit.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        Picker("Night mode", selection: $nightMode) {
          ForEach(NightModeSetting.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .onChange(of: nightMode) { _, value in DevicePrefs.nightMode = value }
        if nightMode == .automatic {
          DatePicker("Night starts", selection: minutesBinding(baby, \.nightStartMinutes), displayedComponents: .hourAndMinute)
          DatePicker("Night ends", selection: minutesBinding(baby, \.nightEndMinutes), displayedComponents: .hourAndMinute)
        }
      }

      sharingSection(baby)

      alarmSection(baby)
      flagsSection(baby)

      Section {
        Stepper(
          "Wake window default: \(baby.wakeWindowOverrideMinutes.map { "\($0) min" } ?? "by age")",
          value: Binding(
            get: { baby.wakeWindowOverrideMinutes ?? Int(NapPredictor.ageDefaultWakeWindow(ageInDays: ageInDays(baby)) / 60) },
            set: { value in save(baby) { $0.wakeWindowOverrideMinutes = value } }),
          in: 20...300, step: 5)
        if baby.wakeWindowOverrideMinutes != nil {
          Button("Use age-based default") { save(baby) { $0.wakeWindowOverrideMinutes = nil } }
        }
        Toggle("Remind me when a feed window opens", isOn: $feedReminders)
          .onChange(of: feedReminders) { _, on in
            if on { Task { await NotificationService.shared.requestAuthorization() } }
            SideEffects.shared.refresh()
          }
        NavigationLink {
          SleepPlanEditor()
        } label: {
          Label("Sleep plan", systemImage: "calendar.badge.clock")
        }
        NavigationLink {
          WeaningPlanEditor()
        } label: {
          Label("Weaning plan", systemImage: "drop.halffull")
        }
        NavigationLink {
          FeedSizeSettings()
        } label: {
          Label("Feed size guide", systemImage: "waterbottle.fill")
        }
      } header: {
        Text("Predictions")
      } footer: {
        Text("Nap windows use her own last 5 days once there's enough data, blended with this default until then.")
      }

      exportSection(baby)
      Section {
        NavigationLink {
          DeveloperAlarmView()
        } label: {
          Label("Alarm test", systemImage: "alarm.waves.left.and.right")
        }
      } header: {
        Text("Developer")
      } footer: {
        Text("Try the feed alarm for real: its sound, volume and silent-switch behaviour.")
      }

      Section {
        Button("Delete all data", role: .destructive) { confirmingDeleteAll = true }
      } footer: {
        Text("Nested \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
      }
    }
    .sheet(item: $sharedRecord) { record in
      if let syncEngine = NestedBootstrap.syncEngine {
        CloudSharingView(
          sharedRecord: record, availablePermissions: [.allowPrivate, .allowReadWrite], syncEngine: syncEngine)
      }
    }
    .sheet(isPresented: $importingHuckleberry) { HuckleberryImportSheet() }
    .fileImporter(isPresented: $importing, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
      importCSV(result)
    }
    .confirmationDialog(
      "Delete everything?", isPresented: $confirmingDeleteAll, titleVisibility: .visible
    ) {
      Button("Delete all data", role: .destructive) {
        model.perform(nil, haptic: .impact, undo: .none) {
          try model.store.deleteAllData()
          return nil
        }
      }
    } message: {
      Text("This removes \(baby.name.isEmpty ? "the baby" : baby.name) and every entry from this phone, iCloud and your partner's phone. It can't be undone.")
    }
    .confirmationDialog(
      "Remove \(partnerToRemove?.name ?? "this phone")?",
      isPresented: Binding(get: { partnerToRemove != nil }, set: { if !$0 { partnerToRemove = nil } }),
      titleVisibility: .visible, presenting: partnerToRemove
    ) { partner in
      Button("Remove from list", role: .destructive) { removePartner(partner) }
    } message: { _ in
      Text("Their entries stay. If it's a real phone, it shows up again the next time Nested opens there.")
    }
  }

  // MARK: Alarm

  private func alarmSection(_ baby: Baby) -> some View {
    Section {
      Picker("Auto-arm", selection: bind(baby, \.alarmAutoArm)) {
        ForEach(AlarmAutoArm.allCases, id: \.self) { Text($0.title).tag($0) }
      }
      Picker("Interval", selection: bind(baby, \.alarmIntervalMinutes)) {
        ForEach(AlarmSettings.intervalOptions.map { Int($0 / 60) }, id: \.self) { minutes in
          Text(Durations.format(TimeInterval(minutes * 60))).tag(minutes)
        }
      }
      Picker("Measured from", selection: bind(baby, \.alarmMeasuredFrom)) {
        ForEach(AlarmMeasuredFrom.allCases, id: \.self) { Text($0.title).tag($0) }
      }
      Picker("Who rings", selection: bind(baby, \.alarmWhoRings)) {
        ForEach(AlarmWhoRings.allCases, id: \.self) { Text($0.title).tag($0) }
      }
      if baby.alarmWhoRings == .onePhone {
        Picker("Ring on", selection: Binding(
          get: { baby.alarmRingOwner ?? snapshot.me },
          set: { value in save(baby) { $0.alarmRingOwner = value } })
        ) {
          ForEach(ownerNames, id: \.self) { Text($0).tag($0) }
        }
      }
      Picker("Second button", selection: bind(baby, \.alarmSecondary)) {
        ForEach(AlarmSecondaryButton.allCases, id: \.self) { Text($0.title).tag($0) }
      }
      if FeedAlarmService.shared.authorization != .authorized {
        Button("Allow Nested to set alarms") {
          Task {
            await FeedAlarmService.shared.requestAuthorization()
            SideEffects.shared.refresh()
          }
        }
      }
    } header: {
      Text("Night feed alarm")
    } footer: {
      Text("A real alarm on both phones that breaks through silent mode and Focus. A new feed replaces the pending alarm. It uses the system alarm sound.")
    }
  }

  private var ownerNames: [String] {
    var names = snapshot.devices.map(\.ownerName).filter { !$0.isEmpty }
    if !snapshot.me.isEmpty, !names.contains(snapshot.me) { names.insert(snapshot.me, at: 0) }
    return names
  }

  // MARK: Flags

  private func flagsSection(_ baby: Baby) -> some View {
    Section {
      Toggle("Gentle flags", isOn: bind(baby, \.flagsEnabled))
      if baby.flagsEnabled {
        Stepper("Fewer than \(baby.flagMinFeeds) feeds / 24 h", value: bind(baby, \.flagMinFeeds), in: 4...14)
        Stepper("Fewer than \(baby.flagMinWet) wet / 24 h", value: bind(baby, \.flagMinWet), in: 2...10)
        Stepper("Gap by day over \(Durations.format(TimeInterval(baby.flagMaxGapDayMinutes * 60)))",
          value: bind(baby, \.flagMaxGapDayMinutes), in: 60...360, step: 15)
        Stepper("Gap at night over \(Durations.format(TimeInterval(baby.flagMaxGapNightMinutes * 60)))",
          value: bind(baby, \.flagMaxGapNightMinutes), in: 60...480, step: 15)
        Toggle("Notify both phones", isOn: bind(baby, \.flagNotifications))
      }
    } header: {
      Text("Flags")
    } footer: {
      Text("Defaults follow AAP guidance on HealthyChildren.org. Flags point out patterns worth a call to your pediatrician; they never diagnose. Averaging more than \(Volume.format(ml: FeedSizeGuide.formulaDailyLimitMl, unit: baby.unit)) of formula a day is flagged too.")
    }
  }

  // MARK: Export

  private func exportSection(_ baby: Baby) -> some View {
    Section {
      Picker("Report covers", selection: $reportDays) {
        Text("7 days").tag(7)
        Text("14 days").tag(14)
        Text("30 days").tag(30)
      }
      if let reportURL {
        ShareLink(item: reportURL) { Label("Share pediatrician report (PDF)", systemImage: "doc.richtext") }
      } else {
        Button("Create pediatrician report", systemImage: "doc.richtext") { makeReport(baby) }
      }
      if let csvURL {
        ShareLink(item: csvURL) { Label("Share raw data (CSV)", systemImage: "tablecells") }
      } else {
        Button("Export raw data (CSV)", systemImage: "tablecells") { makeCSV(baby) }
      }
      Button("Import from Huckleberry…", systemImage: "square.and.arrow.down.on.square") {
        importingHuckleberry = true
      }
      Button("Import from Nested CSV…", systemImage: "square.and.arrow.down") { importing = true }
    } header: {
      Text("Export and import")
    } footer: {
      Text("Rows already logged at the same time are skipped, so importing twice is harmless.")
    }
    .onChange(of: reportDays) { _, _ in reportURL = nil }
  }

  private func makeReport(_ baby: Baby) {
    do {
      let history = try model.store.history(since: Date().addingTimeInterval(-Double(reportDays + 1) * 86_400))
      let notes = try model.store.entries(from: Date().addingTimeInterval(-Double(reportDays + 1) * 86_400), to: Date())
        .compactMap { entry -> BabyNote? in
          if case .note(let note) = entry { return note }
          return nil
        }
      reportURL = try ReportRenderer.render(
        baby: baby, history: history, notes: notes, questions: try model.store.questions(),
        medications: try model.store.medications(), weights: try model.store.weighings(), days: reportDays)
    } catch {
      model.errorMessage = "Couldn't create the report: \(error.localizedDescription)"
    }
  }

  private func makeCSV(_ baby: Baby) {
    do {
      let csv = try model.store.exportCSV()
      let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("\(baby.name.isEmpty ? "Nested" : baby.name) data \(Date().formatted(.iso8601.year().month().day())).csv")
      try csv.write(to: url, atomically: true, encoding: .utf8)
      csvURL = url
    } catch {
      model.errorMessage = "Couldn't export: \(error.localizedDescription)"
    }
  }

  private func importCSV(_ result: Result<URL, any Error>) {
    do {
      let url = try result.get()
      let accessing = url.startAccessingSecurityScopedResource()
      defer { if accessing { url.stopAccessingSecurityScopedResource() } }
      let text = try String(contentsOf: url, encoding: .utf8)
      let count = try model.store.importCSV(text)
      model.showToast("Imported \(count) entr\(count == 1 ? "y" : "ies")")
    } catch {
      model.errorMessage = "Import failed: \(error)"
    }
  }

  // MARK: Sharing

  private struct Partner: Identifiable {
    let name: String
    let lastSeen: Date
    let alarmsOn: Bool
    let deviceIDs: [UUID]
    var id: String { name }
  }

  /// Everyone else who has joined: another parent's phone appears here once they accept the
  /// invite and open the app, because each phone adds its own row to the shared list.
  private var partners: [Partner] {
    Dictionary(grouping: snapshot.otherDevices, by: \.ownerName)
      .map { name, devices in
        Partner(
          name: name, lastSeen: devices.map(\.updatedAt).max() ?? .distantPast,
          alarmsOn: devices.contains { $0.alarmAuthorized }, deviceIDs: devices.map(\.id))
      }
      .sorted { $0.name < $1.name }
  }

  /// The invite button until a partner has joined; then who has joined instead.
  @ViewBuilder
  private func sharingSection(_ baby: Baby) -> some View {
    if partners.isEmpty {
      Section {
        Button {
          share(baby)
        } label: {
          HStack {
            Label("Share with your partner", systemImage: "person.2.fill")
            if isSharing { Spacer(); ProgressView() }
          }
        }
        .disabled(isSharing)
      } header: {
        Text("Sharing")
      } footer: {
        Text("Sends an iCloud invite. Once accepted, both phones log to the same record and see each other's entries within seconds. Everything stays in your iCloud.")
      }
    } else {
      Section {
        ForEach(partners) { partner in
          HStack(spacing: 12) {
            AvatarView(
              subject: Avatar.parentSubject(partner.name), name: partner.name, size: 44,
              tint: EventKind.nursing.color)
            VStack(alignment: .leading, spacing: 2) {
              Text(partner.name.isEmpty ? "Your partner" : partner.name).font(.headline)
              Text("Sharing \(baby.name.isEmpty ? "the baby" : baby.name) · active \(Text(partner.lastSeen, style: .relative)) ago")
                .font(.caption)
                .foregroundStyle(.secondary)
              if !partner.alarmsOn {
                Label("Alarms are off on their phone", systemImage: "bell.slash")
                  .font(.caption)
                  .foregroundStyle(.orange)
              }
            }
            Spacer()
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
              .accessibilityLabel("Joined")
          }
          .padding(.vertical, 2)
          .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("Remove", systemImage: "person.crop.circle.badge.minus", role: .destructive) {
              partnerToRemove = partner
            }
          }
        }
        Button {
          share(baby)
        } label: {
          HStack {
            Label("Manage sharing…", systemImage: "person.crop.circle.badge.plus")
            if isSharing { Spacer(); ProgressView() }
          }
        }
        .disabled(isSharing)
      } header: {
        Text("Partner")
      } footer: {
        Text("You both log to the same record and see each other's entries within seconds. Everything stays in your iCloud. See a phone that isn't a partner, like an old install of this app? Swipe it left to remove it.")
      }
    }
  }

  private func removePartner(_ partner: Partner) {
    do {
      try model.store.removeDevices(ids: partner.deviceIDs)
      model.showToast("Removed \(partner.name.isEmpty ? "phone" : partner.name)")
    } catch {
      model.errorMessage = "Couldn't remove it: \(error)"
    }
  }

  private func share(_ baby: Baby) {
    isSharing = true
    Task {
      defer { isSharing = false }
      do {
        let title = "Join \(baby.name.isEmpty ? "our baby" : baby.name) in Nested"
        guard let syncEngine = NestedBootstrap.syncEngine else {
          model.errorMessage = NestedBootstrap.problems.last ?? "iCloud sync isn't set up on this device."
          return
        }
        sharedRecord = try await syncEngine.share(record: baby) { share in
          share[CKShare.SystemFieldKey.title] = title
        }
      } catch {
        model.errorMessage = "Sharing needs iCloud: \(error.localizedDescription)"
      }
    }
  }

  // MARK: Bindings

  private func commitOwner() {
    model.setOwner(ownerName)
    SideEffects.shared.reload(me: model.ownerName)
    try? model.store.updateDevice { _ in }
  }

  private func ageInDays(_ baby: Baby) -> Int {
    baby.birthDate.map { AgeMath.days(from: $0, to: Date()) } ?? 14
  }

  /// Writes the whole baby row on change.
  private func save(_ baby: Baby, _ mutate: (inout Baby) -> Void) {
    var updated = baby
    mutate(&updated)
    guard updated != baby else { return }
    model.perform(nil, haptic: .selection, undo: .none) {
      try model.store.updateBaby(updated)
      return nil
    }
  }

  /// One picker for adding and changing, so it stays open when the first pick is saved. A new date
  /// starts on the birth date and is saved only once a later day is picked.
  @ViewBuilder private func dueDateRows(_ baby: Baby) -> some View {
    let known = snapshot.dueDate
    if known != nil || addingDueDate {
      DatePicker("Due date", selection: dueDate(baby), displayedComponents: .date)
      if known != nil {
        Button("Born on time", role: .destructive) {
          addingDueDate = false
          saveDueDate(nil)
        }
      } else {
        Button("Cancel") { addingDueDate = false }
      }
    } else {
      Button("Born early? Add the due date") { addingDueDate = true }
    }
  }

  private func dueDate(_ baby: Baby) -> Binding<Date> {
    Binding(
      get: { snapshot.dueDate ?? baby.birthDate ?? Date() },
      set: { picked in
        guard DueDate.isPicked(picked, birthDate: baby.birthDate) else { return }
        saveDueDate(picked)
      })
  }

  /// The shared settings first, then this phone's copy, only if that worked.
  private func saveDueDate(_ date: Date?) {
    model.perform(nil, haptic: .selection, undo: .none) {
      try model.store.updateFeedingGuide {
        $0.dueDate = date
        $0.dueDateRecorded = true
      }
      DevicePrefs.dueDate = date
      return nil
    }
  }

  private func bind<V>(_ baby: Baby, _ keyPath: WritableKeyPath<Baby, V>) -> Binding<V> {
    Binding(get: { baby[keyPath: keyPath] }, set: { value in save(baby) { $0[keyPath: keyPath] = value } })
  }

  private func minutesBinding(_ baby: Baby, _ keyPath: WritableKeyPath<Baby, Int>) -> Binding<Date> {
    Binding(
      get: {
        Calendar.current.date(byAdding: .minute, value: baby[keyPath: keyPath], to: Calendar.current.startOfDay(for: Date())) ?? Date()
      },
      set: { date in
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        let minutes = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        save(baby) { $0[keyPath: keyPath] = minutes }
      })
  }
}
