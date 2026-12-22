import Charts
import NestedCore
import NestedData
import SQLiteData
import SwiftUI

private let weaningTint = Color.teal

private typealias Day = WeaningPlan.Day

private func dayText(_ day: Day) -> String {
  day.start(in: .current).formatted(.dateTime.month(.abbreviated).day())
}

private func clockText(_ minute: Int) -> String {
  let date = Calendar.current.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: Date()) ?? Date()
  return date.formatted(date: .omitted, time: .shortened)
}

/// "12:00 PM Midday", or just the label when it already carries the time (suggested labels do).
func feedText(_ feed: WeaningPlan.Feed) -> String {
  let clock = clockText(feed.minute)
  if feed.label.isEmpty { return clock }
  return feed.label.contains(clock) ? feed.label : "\(clock) \(feed.label)"
}

/// Days of history the plan needs: at least the snapshot's 14, else back to the plan's start.
func historyDays(_ plan: WeaningPlan, now: Date) -> Int {
  max(14, Day.days(from: plan.startDate, to: Day(now, calendar: .current), calendar: .current) + 1)
}

private extension WeaningStatus.RiskLevel {
  var title: String {
    switch self {
    case .onTrack: "On track"
    case .tight: "Tight"
    case .atRisk: "At risk"
    }
  }

  var symbol: String {
    switch self {
    case .onTrack: "checkmark.circle"
    case .tight: "clock"
    case .atRisk: "exclamationmark.triangle"
    }
  }

  var color: Color {
    switch self {
    case .onTrack: .green
    case .tight: .orange
    case .atRisk: .red
    }
  }
}

private extension WeaningStatus.FeedToday.Mode {
  var title: String { self == .nurse ? "Nurse" : "Bottle" }
  var kind: EventKind { self == .nurse ? .nursing : .bottle }
}

private func holdReasonText(_ r: WeaningStatus.HoldReason) -> String {
  switch r {
  case .painful: "Painful fullness"
  case .lump: "A lump or firm area"
  case .redArea: "A red, hot or tender area"
  case .fever: "Fever or flu-like symptoms"
  case .mood: "Low mood"
  case .babyUnwell: "Baby unwell or teething"
  case .selfHarm: "Thoughts of harming yourself"
  }
}

private func riskReasonText(_ r: WeaningStatus.RiskReason) -> String {
  switch r {
  case .hold: "A hold, or fullness in the last 2 days"
  case .slips: "Some days had more nursing than planned"
  case .lateConfirmation: "A drop was confirmed later than planned"
  case .pace: "The remaining steps are shorter than the gentle pace"
  }
}

private func blockerText(_ b: WeaningStatus.Blocker, status: WeaningStatus) -> String {
  switch b {
  case .notDueYet:
    "Not due until \(status.nextDrop.map { dayText($0.dueOn) } ?? "later")"
  case .needsCheckIn: "Check in first today"
  case .checkInNotClear: "Today's check-in isn't clear, or there was fullness in the last 2 days"
  case .hold:
    status.hold.map {
      "\(WeaningGuidance.holdMessage) Until at least \($0.releasesAfter.formatted(date: .abbreviated, time: .shortened))."
    } ?? WeaningGuidance.holdMessage
  case .slipping: status.slips.message ?? WeaningGuidance.slipMessage
  }
}

/// Applies `change` to the freshest stored plan and saves it, with an undo toast that reverses only
/// that change (so a check-in saved meanwhile, here or on the other phone, survives an undo).
/// Returns false and leaves the error to the caller when the save fails.
@MainActor
func updateWeaningPlan(
  _ model: AppModel, toast: String, change: (inout WeaningPlan) -> Void,
  undo: @escaping (inout WeaningPlan) -> Void
) throws {
  guard var plan = try model.store.weaningPlan() else { return }
  change(&plan)
  try model.store.saveWeaningPlan(plan)
  model.showToast(toast) {
    guard var fresh = try? model.store.weaningPlan() else { return }
    undo(&fresh)
    do { try model.store.saveWeaningPlan(fresh) } catch { model.errorMessage = String(describing: error) }
  }
}

// MARK: - Now card

/// Now tab: today's next weaning action and the target's risk level.
struct WeaningCard: View {
  let plan: WeaningPlan
  let birthDate: Date?
  let now: Date
  var open: () -> Void
  @Fetch(TrendsRequest(days: 14)) private var data = TrendsRequest.Value()

  var body: some View {
    let status = WeaningPlanner.status(
      plan: plan, history: data.history, birthDate: birthDate, now: now, calendar: .current)
    let days = historyDays(plan, now: now)
    Group {
      if status.showsCard {
        Button(action: open) {
          Card(tint: weaningTint) {
            VStack(alignment: .leading, spacing: 8) {
              HStack {
                Label("Weaning", systemImage: "arrow.triangle.2.circlepath")
                  .font(.subheadline.weight(.semibold)).foregroundStyle(weaningTint)
                Spacer()
                // No "On track" next to a crisis, a call-today message or a hold.
                if let risk = status.risk, status.hold == nil,
                  !status.escalations.contains(where: { $0.kind == .crisis || $0.kind == .clinicianToday })
                {
                  riskLabel(risk)
                }
              }
              if let crisis = status.escalations.first(where: { $0.kind == .crisis }) {
                Label(crisis.message, systemImage: "heart.fill")
                  .font(.callout.weight(.semibold)).foregroundStyle(.red)
                  .fixedSize(horizontal: false, vertical: true)
                Text("Tap for the numbers").font(.footnote.weight(.semibold)).foregroundStyle(.red)
              } else {
                Text(actionLine(status)).font(.callout.weight(.semibold))
                  .fixedSize(horizontal: false, vertical: true)
                Text("See the plan").font(.footnote.weight(.semibold)).foregroundStyle(weaningTint)
              }
            }
          }
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the weaning plan")
      }
    }
    .task(id: days) { _ = try? await $data.load(TrendsRequest(days: days)) }
  }

  private func riskLabel(_ risk: WeaningStatus.Risk) -> some View {
    Label(risk.level.title, systemImage: risk.level.symbol)
      .font(.caption.weight(.semibold))
      .foregroundStyle(risk.softened ? Color.secondary : risk.level.color)
  }

  private func actionLine(_ s: WeaningStatus) -> String {
    if s.needsCheckIn { return "Check in today." }
    if s.hold != nil { return WeaningGuidance.holdMessage }
    switch s.phase {
    case .upcoming: return "Starts \(dayText(plan.startDate))."
    case .finished: return WeaningGuidance.postWeanNote
    case .over: return ""
    case .active:
      guard let next = s.nextDrop else { return s.lastFeedNote ?? "Nothing left to drop." }
      if next.canConfirm { return "Next drop is ready: the \(clockText(next.feed.minute)) feed." }
      if next.isDue { return "Next drop is due: the \(clockText(next.feed.minute)) feed." }
      return "Next drop on \(dayText(next.dueOn))."
    }
  }
}

// MARK: - Sheet

struct WeaningSheet: View {
  @Environment(\.dismiss) private var dismiss
  @Environment(AppModel.self) private var model
  @Fetch(TrendsRequest(days: 14)) private var data = TrendsRequest.Value()
  /// Until the plan's full history has loaded, slips look unknown; keep "Confirm drop" off till then.
  @State private var historyLoaded = false
  @State private var checkingIn: Bool
  /// The feed a drop was just confirmed for, so a quick second tap can't drop again.
  @State private var confirmingFeed: UUID?
  @State private var scrollTarget: String?
  /// DEBUG screenshots only: pre-ticks the check-in form's self-harm toggle.
  private let presetSelfHarm: Bool

  init(checkingIn: Bool = false, scrollTo: String? = nil, presetSelfHarm: Bool = false) {
    _checkingIn = State(initialValue: checkingIn)
    _scrollTarget = State(initialValue: scrollTo)
    self.presetSelfHarm = presetSelfHarm
  }

  private var snapshot: NestedSnapshot { SideEffects.shared.snapshot }

  var body: some View {
    @Bindable var model = model
    NavigationStack {
      TimelineView(.periodic(from: .now, by: 60)) { context in
        ScrollViewReader { proxy in
          ScrollView {
            if let plan = snapshot.weaningPlan {
              content(plan: plan, now: context.date)
                .task(id: historyDays(plan, now: context.date)) {
                  _ = try? await $data.load(TrendsRequest(days: historyDays(plan, now: context.date)))
                  historyLoaded = true
                }
            } else {
              Text("No weaning plan.").foregroundStyle(.secondary).padding()
            }
          }
          .scrollIndicators(.hidden)
          .onChange(of: scrollTarget) { _, id in
            guard let id else { return }
            withNestedAnimation { proxy.scrollTo(id, anchor: .top) }
            scrollTarget = nil
          }
          .task {
            // A target passed in at open (debug screenshots) needs the content laid out first.
            if let id = scrollTarget {
              try? await Task.sleep(for: .milliseconds(400))
              proxy.scrollTo(id, anchor: .top)
              scrollTarget = nil
            }
          }
        }
      }
      .nestedBackground()
      .navigationTitle("Weaning")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .topBarLeading) {
          Button("Help", systemImage: "phone.fill") { scrollTarget = "help" }
            .accessibilityLabel("Help numbers")
        }
        ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
      }
      .sheet(isPresented: $checkingIn) {
        WeaningCheckInForm(presetSelfHarm: presetSelfHarm) { selfHarm in
          // Bring the crisis banner into view the moment the form closes.
          if selfHarm { scrollTarget = "top" }
        }
      }
      // The tab's toast and the root alert sit under this sheet, so host both here too.
      .undoToastHost()
      .alert(
        "Something went wrong",
        isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })
      ) {
        Button("OK", role: .cancel) {}
      } message: {
        Text(model.errorMessage ?? "")
      }
    }
  }

  @ViewBuilder
  private func content(plan: WeaningPlan, now: Date) -> some View {
    let status = WeaningPlanner.status(
      plan: plan, history: data.history, birthDate: snapshot.baby?.birthDate, now: now, calendar: .current)
    let crisis = status.escalations.first { $0.kind == .crisis }
    VStack(alignment: .leading, spacing: 14) {
      Color.clear.frame(height: 0).id("top")
      if let crisis { crisisBanner(crisis) }
      ForEach(Array(status.escalations.enumerated()), id: \.offset) { _, e in
        if e.kind != .crisis { escalationCard(e, plan: plan) }
      }
      phaseCard(status, plan: plan)
      if status.phase == .active || status.phase == .upcoming {
        feedsCard(status, bottle: snapshot.plannedBottleAmount(now: now))
        nextDropCard(status, plan: plan, now: now)
        if status.hold != nil { holdCard(status) }
        progressCard(status).id("progress")
        targetCard(status, plan: plan)
        stepsCard(status, plan: plan).id("steps")
      } else {
        checkInButton(prominent: false)
      }
      guidanceCard
      helpCard.id("help")
      Text(status.disclaimer).font(.footnote).foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }
    .padding(.horizontal)
    .padding(.bottom, 24)
    .nestedAnimation(value: status)
    .onChange(of: plan.drops.count) { confirmingFeed = nil }
  }

  // MARK: Blocks

  private func crisisBanner(_ e: WeaningStatus.Escalation) -> some View {
    Card(tint: .red) {
      VStack(alignment: .leading, spacing: 8) {
        Label("You're not alone", systemImage: "heart.fill").font(.headline).foregroundStyle(.red)
        Text(e.message).fixedSize(horizontal: false, vertical: true)
        ForEach(e.resources, id: \.number) { HelpResourceRow(resource: $0) }
      }
    }
  }

  private func escalationCard(_ e: WeaningStatus.Escalation, plan: WeaningPlan) -> some View {
    Card(tint: .orange) {
      VStack(alignment: .leading, spacing: 8) {
        Text(e.message).font(.callout.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
        if e.kind == .slowDown, let target = e.suggestedTarget, target > plan.targetDate {
          moveTargetButton(target, plan: plan)
        }
        if e.kind == .talkToProvider || e.kind == .clinicianToday {
          ForEach(e.resources, id: \.number) { HelpResourceRow(resource: $0) }
        }
      }
    }
  }

  private func moveTargetButton(_ target: Day, plan: WeaningPlan) -> some View {
    Button {
      let (oldTarget, oldStep) = (plan.targetDate, plan.stepDays)
      let history = data.history
      let birth = snapshot.baby?.birthDate
      do {
        try withNestedAnimation {
          try updateWeaningPlan(model, toast: "Target moved to \(dayText(target))") {
            $0 = WeaningPlanner.moveTarget($0, to: target, history: history, birthDate: birth, now: Date(), calendar: .current)
          } undo: {
            $0.targetDate = oldTarget
            $0.stepDays = oldStep
          }
        }
      } catch {
        model.errorMessage = String(describing: error)
      }
    } label: {
      Label("Move target to \(dayText(target))", systemImage: "calendar.badge.clock")
    }
    .buttonStyle(.bordered)
  }

  /// Rule 5's hint, built from the feed's time so a hand-added feed without a label still reads well.
  private func shortenHint(_ next: WeaningStatus.NextDrop) -> String? {
    next.shortenHint == nil ? nil : WeaningGuidance.shortenHint(feed: feedText(next.feed))
  }

  @ViewBuilder
  private func phaseCard(_ s: WeaningStatus, plan: WeaningPlan) -> some View {
    switch s.phase {
    case .upcoming:
      Card {
        VStack(alignment: .leading, spacing: 6) {
          Text("Starts \(dayText(plan.startDate))").font(.headline)
          if let hint = s.nextDrop.flatMap(shortenHint) { Text(hint).font(.subheadline).foregroundStyle(.secondary) }
          if let first = s.nextDrop?.feed {
            Text("First feed to replace: \(feedText(first))")
              .font(.subheadline)
          }
        }
      }
    case .finished:
      Card(tint: weaningTint) {
        VStack(alignment: .leading, spacing: 6) {
          Label("Finished", systemImage: "checkmark.circle.fill").font(.headline).foregroundStyle(weaningTint)
          if let note = s.postWeanNote { Text(note).font(.subheadline) }
        }
      }
    case .active, .over:
      EmptyView()
    }
  }

  /// `bottle` is the size to show under each bottle feed, when the feed size guide has one.
  private func feedsCard(_ s: WeaningStatus, bottle: FeedSizeAmount?) -> some View {
    let size = bottle.map { FeedSizeText.planned($0, unit: snapshot.unit) }
    let showsSize = size != nil && s.feeds.contains { $0.mode == .bottle }
    let milk = WeaningGuidance.replacementMilk(s.replacementMilk, showsSize: showsSize)
    return Card {
      VStack(alignment: .leading, spacing: 10) {
        Text("Today's feeds").font(.headline)
        ForEach(s.feeds, id: \.feed.id) { f in
          HStack(spacing: 10) {
            Image(systemName: f.mode.kind.symbol)
              .font(.footnote.weight(.bold)).foregroundStyle(.white)
              .frame(width: 28, height: 28)
              .background(Circle().fill(f.mode.kind.color.gradient))
              .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
              Text("\(feedText(f.feed))").font(.subheadline.weight(.semibold))
              if f.mode == .bottle, let size {
                Text(size).font(.caption).foregroundStyle(.secondary).monospacedDigit()
              }
            }
            Spacer()
            Text(f.mode.title).font(.subheadline.weight(.semibold)).foregroundStyle(f.mode.kind.color)
          }
          .accessibilityElement(children: .combine)
        }
        if !s.motherActions.isEmpty {
          VStack(alignment: .leading, spacing: 4) {
            ForEach(s.motherActions, id: \.self) { Text("• \($0)").font(.footnote) }
          }
          .fixedSize(horizontal: false, vertical: true)
          Text(milk).font(.footnote).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
    }
  }

  private func checkInButton(prominent: Bool) -> some View {
    Button {
      checkingIn = true
    } label: {
      Label("Check in", systemImage: "heart.text.square").frame(maxWidth: .infinity)
    }
    .buttonStyle(.borderedProminent)
    .tint(prominent ? weaningTint : .gray)
  }

  private func nextDropCard(_ s: WeaningStatus, plan: WeaningPlan, now: Date) -> some View {
    Card {
      VStack(alignment: .leading, spacing: 10) {
        Text("Next drop").font(.headline)
        if let next = s.nextDrop {
          Text("\(feedText(next.feed)) · due \(dayText(next.dueOn))")
            .font(.subheadline.weight(.semibold))
          if let hint = shortenHint(next) {
            Text(hint).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
          }
          if let note = s.lastFeedNote {
            Text(note).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
          }
          checkInButton(prominent: s.needsCheckIn)
          Button {
            guard let new = WeaningPlanner.confirmDrop(
              plan, history: data.history, birthDate: snapshot.baby?.birthDate, now: Date(), calendar: .current),
              let drop = new.drops.last
            else { return }
            confirmingFeed = drop.feedID
            do {
              try withNestedAnimation {
                try updateWeaningPlan(model, toast: "Drop confirmed") {
                  guard !$0.drops.contains(where: { $0.feedID == drop.feedID }) else { return }
                  $0.drops.append(drop)
                  if new.endedAt != nil { $0.endedAt = new.endedAt }
                } undo: {
                  $0.drops.removeAll { $0.feedID == drop.feedID && $0.confirmedAt == drop.confirmedAt }
                  if new.endedAt != nil, $0.endedAt == new.endedAt { $0.endedAt = nil }
                }
              }
            } catch {
              confirmingFeed = nil
              model.errorMessage = String(describing: error)
            }
          } label: {
            Label("Confirm drop", systemImage: "checkmark.circle").frame(maxWidth: .infinity)
          }
          .buttonStyle(.borderedProminent)
          .disabled(!next.canConfirm || !historyLoaded || confirmingFeed == next.feed.id)
          if !next.canConfirm {
            ForEach(next.blockers, id: \.self) { b in
              Text(blockerText(b, status: s)).font(.footnote).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
          }
        } else {
          Text(s.lastFeedNote ?? "No more feeds to drop.").font(.subheadline)
          checkInButton(prominent: s.needsCheckIn)
        }
      }
    }
  }

  private func holdCard(_ s: WeaningStatus) -> some View {
    Card(tint: .orange) {
      VStack(alignment: .leading, spacing: 6) {
        Label("On hold", systemImage: "pause.circle").font(.headline).foregroundStyle(.orange)
        Text(WeaningGuidance.holdMessage).font(.subheadline).fixedSize(horizontal: false, vertical: true)
        if let hold = s.hold {
          ForEach(hold.reasons, id: \.self) { Text("• \(holdReasonText($0))").font(.footnote) }
          Text("Earliest release: \(hold.releasesAfter.formatted(date: .abbreviated, time: .shortened))")
            .font(.footnote).foregroundStyle(.secondary)
        }
      }
    }
  }

  // MARK: Progress

  private func progressCard(_ s: WeaningStatus) -> some View {
    let report = s.slips
    return Card {
      VStack(alignment: .leading, spacing: 10) {
        Text("Progress").font(.headline)
        if report.days.isEmpty {
          Text(s.phase == .upcoming ? "Progress is scored once the plan starts." : "Progress starts tomorrow.").font(.subheadline).foregroundStyle(.secondary)
        } else {
          let recent = Array(report.days.suffix(14))
          Text("Nursing sessions per day, last \(recent.count) days").font(.caption).foregroundStyle(.secondary)
          WeaningProgressChart(days: recent)
          let l7 = report.last7
          Text(
            "Last 7 days: \(l7.filter { $0.result == .onPlan }.count) on plan, \(l7.filter { $0.result == .slip }.count) slips, \(l7.filter { $0.result == .unknown }.count) not scored."
          ).font(.footnote)
          Text(
            "Whole plan: \(report.onPlanCount) on plan, \(report.slipCount) slips, \(report.unknownCount) not scored."
          ).font(.footnote)
          if let message = report.message {
            Text(message).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
          }
        }
        if let pump = s.pumping {
          let current = Int(pump.currentMlPerDay.rounded())
          Text(
            "Pumping: \(current) ml/day"
              + (pump.previousMlPerDay.map { " (previous step \(Int($0.rounded())) ml/day)" } ?? "")
          ).font(.footnote)
          if let reminder = pump.reminder {
            Text(reminder).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
          }
        }
      }
    }
  }

  @ViewBuilder
  private func targetCard(_ s: WeaningStatus, plan: WeaningPlan) -> some View {
    let pastTarget = s.today > plan.targetDate && !plan.isFinished
    if let risk = s.risk {
      Card {
        VStack(alignment: .leading, spacing: 8) {
          HStack {
            Text("Target \(dayText(plan.targetDate))").font(.headline)
            Spacer()
            Label(risk.level.title, systemImage: risk.level.symbol)
              .font(.subheadline.weight(.semibold))
              .foregroundStyle(risk.softened ? Color.secondary : risk.level.color)
          }
          Text("Projected finish: \(dayText(risk.projectedFinish))").font(.subheadline)
          Text(risk.message).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
          ForEach(risk.reasons, id: \.self) { Text("• \(riskReasonText($0))").font(.footnote) }
          if pastTarget {
            Text("The target date has passed.")
              .font(.footnote).fixedSize(horizontal: false, vertical: true)
          }
          // Only ever later: the engine's gentle target never shortens the step.
          if risk.gentleTarget > plan.targetDate && !risk.softened {
            moveTargetButton(risk.gentleTarget, plan: plan)
          }
        }
      }
    }
  }

  private func stepsCard(_ s: WeaningStatus, plan: WeaningPlan) -> some View {
    let planned = WeaningPlanner.plannedDrops(plan: plan, calendar: .current)
    let kept = Array(plan.remainingFeeds.dropFirst(plan.feedsToDrop))
    return Card {
      VStack(alignment: .leading, spacing: 8) {
        Text("Steps").font(.headline)
        ForEach(Array(plan.drops.enumerated()), id: \.offset) { _, d in
          let feed = plan.feeds.first { $0.id == d.feedID }
          stepRow(
            symbol: "checkmark.circle.fill", color: .green, title: "Done",
            detail: "\(feed.map { "\(feedText($0))" } ?? "Feed") · \(dayText(d.day))")
        }
        ForEach(Array(planned.enumerated()), id: \.offset) { i, p in
          stepRow(
            symbol: i == 0 ? "arrow.right.circle.fill" : "circle", color: i == 0 ? weaningTint : .secondary,
            title: i == 0 ? "Next" : "Planned", detail: "\(feedText(p.feed)) · \(dayText(p.day))")
        }
        ForEach(kept) { f in
          stepRow(symbol: "heart.circle", color: .secondary, title: "Kept", detail: "\(feedText(f))")
        }
      }
    }
  }

  private func stepRow(symbol: String, color: Color, title: String, detail: String) -> some View {
    HStack(spacing: 10) {
      Image(systemName: symbol).foregroundStyle(color).accessibilityHidden(true)
      VStack(alignment: .leading, spacing: 1) {
        Text(title).font(.subheadline.weight(.semibold))
        Text(detail).font(.footnote).foregroundStyle(.secondary)
      }
    }
    .accessibilityElement(children: .combine)
  }

  // MARK: Guidance + help

  private var guidanceCard: some View {
    Card {
      VStack(alignment: .leading, spacing: 4) {
        DisclosureGroup("If baby refuses the bottle") {
          VStack(alignment: .leading, spacing: 4) {
            ForEach(WeaningGuidance.bottleTips, id: \.self) { Text("• \($0)").font(.footnote) }
          }
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        DisclosureGroup("Not great times to start") {
          VStack(alignment: .leading, spacing: 4) {
            ForEach(WeaningGuidance.badTimesToStart, id: \.self) { Text("• \($0)").font(.footnote) }
          }
          .frame(maxWidth: .infinity, alignment: .leading)
        }
      }
      .font(.subheadline.weight(.semibold))
    }
  }

  private var helpCard: some View {
    Card {
      VStack(alignment: .leading, spacing: 8) {
        Text("Help, any time").font(.headline)
        ForEach(WeaningGuidance.crisisResources + WeaningGuidance.supportResources, id: \.number) {
          HelpResourceRow(resource: $0)
        }
      }
    }
  }
}

// MARK: - Chart

private struct WeaningProgressChart: View {
  let days: [WeaningStatus.DayResult]
  /// Grows with Dynamic Type so the axis labels don't collide.
  @ScaledMetric(relativeTo: .caption) private var height: CGFloat = 140

  private func date(_ d: WeaningStatus.DayResult) -> Date { d.day.start(in: .current) }

  private func label(_ d: WeaningStatus.DayResult) -> String {
    let when = dayText(d.day)
    switch d.result {
    case .unknown: return "\(when): not scored (not logged, or on hold)"
    case .onPlan: return "\(when): \(d.nursed) nursed of \(d.allowed) allowed, on plan"
    case .slip: return "\(when): \(d.nursed) nursed of \(d.allowed) allowed, slip"
    }
  }

  var body: some View {
    Chart {
      ForEach(days, id: \.day) { d in
        BarMark(x: .value("Day", date(d), unit: .day), y: .value("Nursed", d.result == .unknown ? 0 : d.nursed))
          .foregroundStyle(EventKind.nursing.color)
          .annotation(position: .top, spacing: 2) {
            switch d.result {
            case .slip: Image(systemName: "exclamationmark.triangle.fill").font(.caption2).foregroundStyle(.orange)
            case .unknown: Image(systemName: "minus.circle").font(.caption2).foregroundStyle(.secondary)
            case .onPlan: EmptyView()
            }
          }
          .accessibilityLabel(label(d))
        LineMark(
          x: .value("Day", date(d), unit: .day), y: .value("Allowed", d.allowed), series: .value("Series", "Allowed")
        )
        .interpolationMethod(.stepCenter)
        .foregroundStyle(.primary.opacity(0.6))
        .lineStyle(StrokeStyle(lineWidth: 2, dash: [4, 3]))
        .accessibilityHidden(true)
      }
    }
    .chartYScale(domain: 0...(max(days.map { max($0.allowed, $0.nursed) }.max() ?? 1, 1) + 1))
    .dayAxis(days: days.count)
    .frame(height: height)
    .nestedAnimation(value: days)
  }
}

// MARK: - Check-in form

struct WeaningCheckInForm: View {
  /// Called after a successful save with whether self-harm thoughts were reported.
  var saved: (Bool) -> Void = { _ in }
  @Environment(\.dismiss) private var dismiss
  @Environment(AppModel.self) private var model
  @State private var fullness = WeaningPlan.Fullness.comfortable
  @State private var lump = false
  @State private var redArea = false
  @State private var fever = false
  @State private var babyUnwell = false
  @State private var mood = WeaningPlan.Mood.fine
  @State private var selfHarm: Bool
  @State private var note = ""
  @State private var error: String?
  @Environment(\.dynamicTypeSize) private var typeSize

  /// A menu picker truncates its value at accessibility text sizes; list the options inline there.
  @ViewBuilder
  private func wrappingPicker<V: Hashable, C: View>(
    _ title: String, selection: Binding<V>, @ViewBuilder content: () -> C
  ) -> some View {
    if typeSize.isAccessibilitySize {
      Picker(title, selection: selection, content: content).pickerStyle(.inline)
    } else {
      Picker(title, selection: selection, content: content)
    }
  }

  init(presetSelfHarm: Bool = false, saved: @escaping (Bool) -> Void = { _ in }) {
    _selfHarm = State(initialValue: presetSelfHarm)
    self.saved = saved
  }

  var body: some View {
    NavigationStack {
      Form {
        if let error {
          Section {
            Label("Couldn't save: \(error)", systemImage: "exclamationmark.triangle.fill")
              .foregroundStyle(.red)
          } footer: {
            Text("Nothing you entered is lost. Try Save again.")
          }
        }
        Section("Breasts") {
          wrappingPicker("Fullness", selection: $fullness) {
            Text("Comfortable").tag(WeaningPlan.Fullness.comfortable)
            Text("Full").tag(WeaningPlan.Fullness.full)
            Text("Painful").tag(WeaningPlan.Fullness.painful)
          }
          Toggle("A lump or firm area", isOn: $lump)
          Toggle("A red, hot or tender area", isOn: $redArea)
          Toggle("Fever or flu-like symptoms", isOn: $fever)
        }
        Section("Baby") {
          Toggle("Baby unwell or teething", isOn: $babyUnwell)
        }
        Section("How are you feeling?") {
          wrappingPicker("Mood", selection: $mood) {
            Text("Fine").tag(WeaningPlan.Mood.fine)
            Text("Low").tag(WeaningPlan.Mood.low)
            Text("Very low").tag(WeaningPlan.Mood.veryLow)
          }
          Toggle("Thoughts of harming yourself", isOn: $selfHarm.animation(Motion.standard))
          // Shown the moment the toggle is on, before and regardless of Save.
          if selfHarm {
            Text(WeaningGuidance.crisisMessage).font(.subheadline.weight(.semibold))
              .fixedSize(horizontal: false, vertical: true)
            ForEach(WeaningPlanner.crisisResources, id: \.number) { HelpResourceRow(resource: $0) }
          }
        }
        Section("Note") {
          TextField("Optional", text: $note, axis: .vertical)
        }
        Section {
          Text(WeaningGuidance.disclaimer).font(.footnote).foregroundStyle(.secondary)
        }
      }
      .scrollContentBackground(.hidden)
      .nestedBackground()
      .navigationTitle("Check in")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
        ToolbarItem(placement: .confirmationAction) { Button("Save", action: save) }
      }
    }
  }

  private func save() {
    let checkIn = WeaningPlan.CheckIn(
      at: .now, fullness: fullness, lump: lump, redArea: redArea, fever: fever, selfHarm: selfHarm,
      babyUnwell: babyUnwell, mood: mood, note: note.trimmingCharacters(in: .whitespacesAndNewlines))
    do {
      guard try model.store.weaningPlan() != nil else {
        error = "the weaning plan wasn't found."
        return
      }
      try updateWeaningPlan(model, toast: "Check-in saved") {
        $0.checkIns.append(checkIn)
      } undo: {
        $0.checkIns.removeAll { $0.id == checkIn.id }
      }
      saved(checkIn.selfHarm)
      dismiss()
    } catch {
      self.error = error.localizedDescription
    }
  }
}
