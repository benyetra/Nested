import NestedCore
import NestedData
import SQLiteData
import SwiftUI

/// A phone line with real Call / Text buttons. Reused by the plan sheet.
struct HelpResourceRow: View {
  let resource: HelpResource

  private var digits: String { resource.number.filter(\.isNumber) }
  private var canText: Bool { resource.number != "911" && resource.detail.localizedCaseInsensitiveContains("text") }

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(resource.name).font(.subheadline.weight(.semibold))
      Text("\(resource.number) · \(resource.detail)").font(.footnote).foregroundStyle(.secondary)
      HStack(spacing: 12) {
        if let url = URL(string: "tel:\(digits)") {
          Link(destination: url) { Label("Call", systemImage: "phone.fill") }
            .accessibilityLabel("Call \(resource.number)")
        }
        if canText, let url = URL(string: "sms:\(digits)") {
          Link(destination: url) { Label("Text", systemImage: "message.fill") }
            .accessibilityLabel("Text \(resource.number)")
        }
      }
      .buttonStyle(.bordered)
      .font(.footnote.weight(.semibold))
    }
    .padding(.vertical, 2)
  }
}

private extension TargetAssessment.Pace {
  var title: String {
    switch self {
    case .gentle: "Gentle pace"
    case .fasterThanGentle: "Faster than gentle"
    case .tooFast: "Too fast"
    }
  }

  var symbol: String {
    switch self {
    case .gentle: "leaf"
    case .fasterThanGentle: "exclamationmark.triangle"
    case .tooFast: "xmark.octagon"
    }
  }

  var color: Color {
    switch self {
    case .gentle: .green
    case .fasterThanGentle: .orange
    case .tooFast: .red
    }
  }
}

/// Settings → Weaning plan. Pick dates and feeds; a new plan only exists once "Start plan" is tapped.
struct WeaningPlanEditor: View {
  private enum Mode { case new, active, ended }

  @Environment(AppModel.self) private var model
  @State private var plan = WeaningPlan(startDate: .init(.now, calendar: .current), targetDate: .init(.now, calendar: .current), feeds: [])
  @State private var mode: Mode = .new
  @State private var loaded = false
  @State private var targetTouched = false
  @State private var suggestionWasEmpty = false
  @State private var confirmStop = false
  @State private var status: String?
  @State private var failed = false
  /// The plan as last loaded or saved; edits are only stored when Save is tapped.
  @State private var baseline: WeaningPlan?

  private var cal: Calendar { .current }
  private var snapshot: NestedSnapshot { SideEffects.shared.snapshot }

  private var remaining: [WeaningPlan.Feed] { plan.remainingFeeds }
  private var dropped: [WeaningPlan.Feed] { plan.feeds.filter { f in plan.drops.contains { $0.feedID == f.id } } }
  @Fetch(TrendsRequest(days: 14)) private var data = TrendsRequest.Value()

  private var assessment: TargetAssessment {
    if mode == .active {
      // Mid-plan: judge the target from where the plan really is (last drop, holds, lateness).
      return WeaningPlanner.assess(
        plan: plan, target: plan.targetDate, history: data.history, birthDate: snapshot.baby?.birthDate,
        now: .now, calendar: cal)
    }
    return WeaningPlanner.assess(
      start: plan.startDate, target: plan.targetDate,
      feedsToDrop: max(0, remaining.count - plan.keepFeeds), calendar: cal)
  }

  var body: some View {
    Group {
      if snapshot.baby == nil {
        ContentUnavailableView("Add your baby first", systemImage: "drop.halffull",
          description: Text("The weaning plan is made for one baby. Set one up in Settings."))
      } else {
        form
      }
    }
    .navigationTitle("Weaning plan")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      if mode != .ended && plan.feeds.count > 1 { ToolbarItem(placement: .topBarLeading) { EditButton() } }
      if mode == .active {
        ToolbarItem(placement: .confirmationAction) {
          Button("Save") { persist(plan) }.disabled(!isDirty || saveBlocker != nil)
        }
      }
    }
    .task {
      guard !loaded else { return }
      do {
        if let saved = try model.store.weaningPlan() {
          load(saved)
        } else {
          resetToNew()
        }
      } catch {
        failed = true
        status = "Couldn't read the saved plan: \(error.localizedDescription)"
      }
      loaded = true
    }
    // A drop or check-in saved from the plan sheet (or the other phone) while this screen sits open:
    // pick it up, unless the user is midway through an edit (Save merges onto the stored plan anyway).
    .onChange(of: snapshot.weaningPlan) { _, stored in
      guard loaded, mode != .new, !isDirty, let stored else { return }
      load(stored)
    }
    .task(id: historyDays(plan, now: .now)) {
      _ = try? await $data.load(TrendsRequest(days: historyDays(plan, now: .now)))
    }
    .onChange(of: plan) { old, new in
      guard loaded else { return }
      if mode == .new {
        if !targetTouched, old.feeds != new.feeds || old.keepFeeds != new.keepFeeds
          || old.higherRisk != new.higherRisk || old.startDate != new.startDate
        {
          plan.targetDate = suggestedTarget(for: new)
        }
      }
      if new.keepFeeds > max(0, new.remainingFeeds.count - 1) {
        plan.keepFeeds = max(0, new.remainingFeeds.count - 1)
      }
    }
  }

  // MARK: Sections

  private var form: some View {
    ScrollViewReader { proxy in
      formBody
        #if DEBUG
          .task {
            // Screenshots: `-weaningScroll assessment`.
            guard let id = UserDefaults.standard.string(forKey: "weaningScroll") else { return }
            try? await Task.sleep(for: .milliseconds(400))
            proxy.scrollTo(id, anchor: .top)
          }
        #endif
    }
  }

  private var formBody: some View {
    Form {
      if mode == .ended {
        endedSection
      } else {
        datesSection
        feedsSection
        paceSection
        assessmentSection.id("assessment")
        beforeSection
      }
      helpSection
      if mode != .ended { actionSection }
    }
  }

  private var endedSection: some View {
    Section {
      Label("Plan ended \(plan.endedAt.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "")", systemImage: "checkmark.circle")
      Button("Start a new plan") { withNestedAnimation { resetToNew() } }
    } footer: { statusFooter }
  }

  private var datesSection: some View {
    Section {
      if plan.drops.isEmpty {
        if mode == .new {
          // A new plan can't start in the past; an existing one keeps its date.
          DatePicker(
            "Start", selection: dayBinding(\.startDate), in: cal.startOfDay(for: .now)..., displayedComponents: .date)
        } else {
          DatePicker("Start", selection: dayBinding(\.startDate), displayedComponents: .date)
        }
      } else {
        LabeledContent("Start", value: plan.startDate.start(in: cal).formatted(date: .abbreviated, time: .omitted))
      }
      DatePicker(
        "Target", selection: dayBinding(\.targetDate, touchesTarget: true),
        in: plan.startDate.start(in: cal)..., displayedComponents: .date)
    } header: {
      Text("Dates")
    } footer: {
      if mode == .new { statusFooter }
    }
  }

  private var feedsSection: some View {
    Section {
      ForEach(dropped) { feed in
        HStack {
          Text(feedText(feed))
          Spacer()
          if let drop = plan.drops.first(where: { $0.feedID == feed.id }) {
            Text("dropped \(drop.day.start(in: cal).formatted(date: .abbreviated, time: .omitted))")
              .font(.footnote).foregroundStyle(.secondary)
          }
        }
        .accessibilityElement(children: .combine)
      }
      ForEach(remaining.map(\.id), id: \.self) { id in
        if let feed = feedBinding(id) {
          HStack {
            TextField("Label", text: feed.label).accessibilityLabel("Feed label")
            DatePicker("Time", selection: minuteBinding(feed.minute), displayedComponents: .hourAndMinute)
              .labelsHidden().accessibilityLabel("Feed time")
          }
        }
      }
      .onDelete { offsets in
        let ids = offsets.map { remaining[$0].id }
        withNestedAnimation { plan.feeds.removeAll { ids.contains($0.id) } }
      }
      .onMove { from, to in
        var r = remaining
        r.move(fromOffsets: from, toOffset: to)
        withNestedAnimation { plan.feeds = dropped + r }
      }
      Button("Add a feed", systemImage: "plus") {
        withNestedAnimation { plan.feeds.append(.init(minute: 12 * 60)) }
      }
      Button("Reset to suggested order") {
        withNestedAnimation { plan.feeds = dropped + WeaningPlanner.defaultOrder(remaining) }
      }
      .disabled(remaining.count < 2)
    } header: {
      Text("Nursing feeds")
    } footer: {
      Text("The order top to bottom is the order feeds get dropped. Tap Edit to drag them around.")
      if mode == .new && suggestionWasEmpty && plan.feeds.isEmpty {
        Text("No nursing was logged in the last week, so add your feeds by hand.")
      }
    }
  }

  private var paceSection: some View {
    Section {
      Toggle("Go slower (history of depression or anxiety, or weaning feels forced)", isOn: $plan.higherRisk)
      Stepper(
        plan.keepFeeds == 0 ? "Full wean" : "Keep \(plan.keepFeeds) \(plan.keepFeeds == 1 ? "feed" : "feeds")",
        value: $plan.keepFeeds, in: 0...max(0, remaining.count - 1))
    } header: {
      Text("Pace")
    } footer: {
      if plan.higherRisk { Text(WeaningGuidance.higherRiskNote) }
    }
  }

  private var assessmentSection: some View {
    let a = assessment
    return Section("How this looks") {
      Label(a.pace.title, systemImage: a.pace.symbol)
        .font(.subheadline.weight(.semibold)).foregroundStyle(a.pace.color)
      Text(a.message)
      if remaining.count - plan.keepFeeds > 1 {
        Text("About \(a.daysPerDrop.formatted(.number.precision(.fractionLength(0...1)))) days between drops")
          .font(.footnote).foregroundStyle(.secondary)
      }
      if a.pace == .tooFast {
        let day = a.projectedFinish.start(in: cal).formatted(date: .abbreviated, time: .omitted)
        Button("Use \(day)") {
          withNestedAnimation { targetTouched = true; plan.targetDate = a.projectedFinish }
        }
      }
    }
  }

  private var beforeSection: some View {
    Section("Before you start") {
      DisclosureGroup("Maybe wait if there's…") {
        ForEach(WeaningGuidance.badTimesToStart, id: \.self) { Text($0) }
      }
      DisclosureGroup("Bottle tips") {
        ForEach(WeaningGuidance.bottleTips, id: \.self) { Text($0) }
      }
    }
  }

  private var helpSection: some View {
    Section {
      ForEach(WeaningPlanner.crisisResources, id: \.self) { HelpResourceRow(resource: $0) }
      ForEach(WeaningPlanner.supportResources, id: \.self) { HelpResourceRow(resource: $0) }
    } header: {
      Text("Help")
    } footer: {
      if mode == .ended { Text(WeaningGuidance.disclaimer) }
    }
  }

  private var actionSection: some View {
    Section {
      if mode == .new {
        Button("Start plan") { start() }.disabled(startBlocker != nil)
        if let reason = startBlocker { Text(reason).font(.footnote).foregroundStyle(.secondary) }
      } else {
        Button("Stop plan", role: .destructive) { confirmStop = true }
          .confirmationDialog("Stop the weaning plan?", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("Stop plan", role: .destructive) { stop() }
            Button("Keep going", role: .cancel) {}
          } message: {
            Text("The plan ends and its history is kept.")
          }
      }
    } footer: {
      if mode == .active {
        if let reason = saveBlocker, isDirty { Text(reason) }
        statusFooter
      }
      Text(WeaningGuidance.disclaimer)
    }
  }

  @ViewBuilder private var statusFooter: some View {
    if let status { Text(status).foregroundStyle(failed ? Color.red : Color.secondary) }
  }

  // MARK: Logic

  private var startBlocker: String? {
    if plan.feeds.isEmpty { return "Add at least one feed to start." }
    if assessment.pace == .tooFast { return assessment.message }
    return nil
  }

  private var isDirty: Bool { baseline.map { $0 != plan } ?? false }

  /// A too-fast target (including one before the next drop can happen) is never stored.
  private var saveBlocker: String? {
    if plan.remainingFeeds.isEmpty && plan.drops.isEmpty { return "Add at least one feed." }
    return assessment.pace == .tooFast ? assessment.message : nil
  }

  private func load(_ saved: WeaningPlan) {
    plan = saved
    baseline = saved
    mode = saved.endedAt == nil ? .active : .ended
  }

  private func suggestedTarget(for p: WeaningPlan) -> WeaningPlan.Day {
    WeaningPlanner.suggestedTarget(
      start: p.startDate, feedsToDrop: max(0, p.remainingFeeds.count - p.keepFeeds),
      higherRisk: p.higherRisk, calendar: cal)
  }

  private func resetToNew() {
    let feeds = WeaningPlanner.suggestFeeds(history: snapshot.history, now: .now, calendar: cal)
    suggestionWasEmpty = feeds.isEmpty
    var p = WeaningPlan(startDate: .init(.now, calendar: cal), targetDate: .init(.now, calendar: cal), feeds: feeds)
    p.targetDate = suggestedTarget(for: p)
    targetTouched = false
    #if DEBUG
      // Screenshots: `-weaningTargetDays N` starts with a chosen (e.g. too-fast) target.
      let days = UserDefaults.standard.integer(forKey: "weaningTargetDays")
      if days > 0 {
        p.targetDate = p.startDate.adding(days, calendar: cal)
        targetTouched = true
      }
    #endif
    plan = p
    baseline = nil
    mode = .new
    status = nil
    failed = false
  }

  /// Starts the plan. Starting over an older plan replaces its row, so the toast's undo puts the old
  /// plan (and its history) back.
  private func start() {
    let fresh = plan
    do {
      let old = try model.store.weaningPlan()
      try model.store.saveWeaningPlan(fresh)
      model.showToast(old == nil ? "Weaning plan started" : "New weaning plan started") {
        guard let old else { return }
        do { try model.store.saveWeaningPlan(old) } catch { model.errorMessage = String(describing: error) }
      }
      Task { await NotificationService.shared.requestAuthorization() }
      failed = false
      status = "Saved on this phone \(Date().formatted(date: .omitted, time: .shortened))."
      withNestedAnimation { load(fresh) }
    } catch {
      failed = true
      status = "Couldn't save: \(error.localizedDescription)"
      model.errorMessage = "Couldn't save the weaning plan: \(String(describing: error))"
    }
  }

  private func stop() {
    let at = Date()
    do {
      try updateWeaningPlan(model, toast: "Weaning plan stopped") {
        $0 = WeaningPlanner.stop($0, now: at)
      } undo: {
        if $0.endedAt == at { $0.endedAt = nil }
      }
      if let stored = try model.store.weaningPlan() { withNestedAnimation { load(stored) } }
    } catch {
      failed = true
      status = "Couldn't save: \(error.localizedDescription)"
      model.errorMessage = "Couldn't stop the weaning plan: \(String(describing: error))"
    }
  }

  /// The stored plan with this screen's editable fields on top, so check-ins and drops saved from the
  /// plan sheet while this screen sat open are never overwritten by its older copy.
  private func merged(_ edited: WeaningPlan) throws -> WeaningPlan {
    guard mode != .new, var stored = try model.store.weaningPlan() else { return edited }
    stored.startDate = edited.startDate
    // Feeds already dropped in the stored plan stay, even if this screen's copy predates the drop.
    let droppedIDs = Set(stored.drops.map(\.feedID))
    stored.feeds =
      stored.feeds.filter { droppedIDs.contains($0.id) }
      + edited.feeds.filter { !droppedIDs.contains($0.id) }
    stored.higherRisk = edited.higherRisk
    stored.keepFeeds = edited.keepFeeds
    stored.endedAt = edited.endedAt ?? stored.endedAt
    if edited.targetDate != stored.targetDate {
      // Mid-plan target changes go through the engine, which re-spaces the remaining drops.
      stored = WeaningPlanner.moveTarget(
        stored, to: edited.targetDate, history: data.history, birthDate: snapshot.baby?.birthDate,
        now: .now, calendar: cal)
    }
    return stored
  }

  private func persist(_ edited: WeaningPlan) {
    do {
      let new = try merged(edited)
      try model.store.saveWeaningPlan(new)
      // Read it back: "saved" only means something if it's really in the database.
      if try model.store.weaningPlan() == new {
        failed = false
        status = "Saved on this phone \(Date().formatted(date: .omitted, time: .shortened))."
        baseline = new
        plan = new
        Task { await NotificationService.shared.requestAuthorization() }
      } else {
        failed = true
        status = "The plan didn't stick: it saved but read back different."
        model.errorMessage = "The weaning plan didn't save. Please tell Claude: read-back mismatch."
      }
    } catch {
      failed = true
      status = "Couldn't save: \(error.localizedDescription)"
      model.errorMessage = "Couldn't save the weaning plan: \(String(describing: error))"
    }
  }

  // MARK: Bindings

  private func dayBinding(_ key: WritableKeyPath<WeaningPlan, WeaningPlan.Day>, touchesTarget: Bool = false) -> Binding<Date> {
    Binding(
      get: { plan[keyPath: key].start(in: cal) },
      set: {
        if touchesTarget { targetTouched = true }
        plan[keyPath: key] = .init($0, calendar: cal)
      })
  }

  private func feedBinding(_ id: UUID) -> Binding<WeaningPlan.Feed>? {
    guard let i = plan.feeds.firstIndex(where: { $0.id == id }) else { return nil }
    return $plan.feeds[i]
  }

  private func minuteBinding(_ minute: Binding<Int>) -> Binding<Date> {
    Binding(
      get: {
        cal.date(bySettingHour: minute.wrappedValue / 60, minute: minute.wrappedValue % 60, second: 0, of: .now) ?? .now
      },
      set: { minute.wrappedValue = cal.component(.hour, from: $0) * 60 + cal.component(.minute, from: $0) })
  }
}
