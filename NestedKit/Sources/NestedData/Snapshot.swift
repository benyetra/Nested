import Foundation
import NestedCore
import SQLiteData

/// A running nursing session with its per-side segments.
public struct ActiveNursing: Hashable, Sendable {
  public var session: NursingSession
  public var segments: [NursingSegment]

  public init(session: NursingSession, segments: [NursingSegment]) {
    self.session = session
    self.segments = segments
  }

  public var currentSide: Side { NursingMath.currentSide(segments) ?? .left }
  public var isPaused: Bool { session.isPaused }
  /// Start of the open segment, for a live per-side timer.
  public var currentSegmentStart: Date? { NursingMath.openSegment(segments)?.startedAt }

  /// Seconds fed on each side, counting the open segment up to `now`.
  public func totals(now: Date) -> (left: TimeInterval, right: TimeInterval) {
    NursingMath.sideTotals(segments, now: now)
  }

  /// Anchor for a live total timer that excludes paused time:
  /// `Text(timerInterval: effectiveStart...)` shows elapsed feeding time.
  public func effectiveStart(now: Date) -> Date {
    let (l, r) = totals(now: now)
    return now.addingTimeInterval(-(l + r))
  }
}

/// Everything the Now screen, widgets, controls, Live Activities and Siri answers read.
public struct NestedSnapshot: Hashable, Sendable {
  public var baby: Baby?
  public var me: String
  public var generatedAt: Date
  public var history: History

  public var lastFeed: FeedRecord?
  public var lastBottle: Bottle?
  public var lastDiaper: Diaper?
  public var lastSleep: SleepSession?

  public var activeNursing: ActiveNursing?
  public var activePump: PumpSession?
  public var activeSleep: SleepSession?

  public var feedPrediction: FeedPrediction?
  public var napPrediction: NapPrediction?
  public var nextSide: Side
  public var defaultBottleMl: Double?

  public var totals24h: RollingTotals
  public var todayFeeds: Int
  public var todayWet: Int
  public var todayDirty: Int

  public var feedAlarm: FeedAlarm?
  public var devices: [DeviceToken]

  public var medications: [Medication] = []
  /// The parents' sleep plan, when they have set one up.
  public var sleepPlan: SleepPlan?
  /// The parents' weaning plan, when they have started one.
  public var weaningPlan: WeaningPlan?
  /// The feed size guide settings, when any have been saved.
  public var feedingGuide: FeedingGuide?
  /// Every weigh-in, oldest first.
  public var weights: [WeightRecord] = []
  /// The last two weeks of doses, newest first.
  public var medicationDoses: [MedicationDose] = []

  /// This install's `DeviceToken` row id, so it is never listed as someone else's phone.
  public var myDeviceID: UUID?

  public static let empty = NestedSnapshot(
    baby: nil, me: "", generatedAt: .distantPast, history: History(), lastFeed: nil,
    lastBottle: nil, lastDiaper: nil, lastSleep: nil, activeNursing: nil, activePump: nil,
    activeSleep: nil, feedPrediction: nil, napPrediction: nil, nextSide: .left,
    defaultBottleMl: nil, totals24h: RollingTotals(), todayFeeds: 0, todayWet: 0, todayDirty: 0,
    feedAlarm: nil, devices: [], medications: [], medicationDoses: [])

  public var unit: VolumeUnit { baby?.unit ?? .ml }
  public var babyName: String {
    guard let name = baby?.name, !name.isEmpty else { return "Baby" }
    return name
  }

  public var hasRunningTimer: Bool {
    activeNursing != nil || activePump != nil || activeSleep != nil
  }

  /// Awake since the end of the last sleep; nil while asleep or with no sleep logged.
  public var awakeSince: Date? {
    activeSleep == nil ? lastSleep?.endedAt : nil
  }

  public var isNight: Bool {
    guard let baby else { return false }
    return baby.nightWindow.contains(generatedAt)
  }

  /// What the setup says bottles hold; nil before setup or when it changes from bottle to bottle.
  private var setupBottleContents: BottleContents? {
    guard let feedingGuide, feedingGuide.isSetUp else { return nil }
    return feedingGuide.pattern.defaultContents
  }

  /// Contents for one-tap logging, which repeats the last bottle. The first one ever goes by the setup.
  public var defaultBottleContents: BottleContents { lastBottle?.contents ?? setupBottleContents ?? .formula }

  /// Contents the bottle sheet starts on: what the setup says bottles hold, else the last bottle's.
  public var startingBottleContents: BottleContents { setupBottleContents ?? defaultBottleContents }

  /// This baby's due date: the recorded one, which may be none, else this phone's copy if it could
  /// be theirs.
  public var dueDate: Date? {
    if let feedingGuide, feedingGuide.dueDateRecorded { return feedingGuide.dueDate }
    guard let local = DevicePrefs.dueDate, DueDate.isPlausible(local, birthDate: baby?.birthDate) else { return nil }
    return local
  }

  /// What the setup page opens with: the saved settings, or a new setup, and this baby's due date.
  public var feedingGuideDraft: FeedingGuide {
    var guide = feedingGuide ?? baby.map { FeedingGuide(mode: $0.feedingMode) } ?? FeedingGuide()
    guide.dueDate = dueDate
    return guide
  }

  /// A suggested size for the next bottle, or why there is none.
  public func feedSuggestion(contents: BottleContents, now: Date, calendar: Calendar = .current) -> FeedSizeResult {
    guard let feedingGuide else { return .none(.needsSetup) }
    return FeedSizeGuide.suggest(
      contents: contents, guide: feedingGuide, birthDate: baby?.birthDate, weights: weights, history: history,
      isNursing: activeNursing != nil, now: now, calendar: calendar)
  }

  /// About how much breast milk a feed holds, for the nursing reference.
  public func averageNursingFeed(now: Date, calendar: Calendar = .current) -> FeedSizeAmount? {
    guard let feedingGuide else { return nil }
    return FeedSizeGuide.averageNursingFeed(
      guide: feedingGuide, birthDate: baby?.birthDate, weights: weights, history: history, now: now,
      calendar: calendar)
  }

  /// The size for a bottle planned for later today, whatever the last feed was; nil when there's no number.
  public func plannedBottleAmount(now: Date, calendar: Calendar = .current) -> FeedSizeAmount? {
    guard let feedingGuide else { return nil }
    let result = FeedSizeGuide.suggest(
      contents: startingBottleContents, guide: feedingGuide, birthDate: baby?.birthDate, weights: weights,
      history: history, isNursing: false, now: now, calendar: calendar, checksTopUp: false)
    if case .amount(let amount) = result { return amount }
    return nil
  }

  /// The lines on the nursing sheet; none until the guide is set up, or for a bottle-fed baby with no
  /// nursing feed logged.
  public func nursingReference(now: Date, calendar: Calendar = .current) -> [String] {
    guard let feedingGuide, feedingGuide.isSetUp else { return [] }
    switch feedingGuide.pattern {
    case .breastMilk, .alternating: break
    case .formula, .mixedBottles:
      guard history.feeds.contains(where: \.isNursing) else { return [] }
    }

    let today = RollingTotals.compute(history: history, since: calendar.startOfDay(for: now), now: now)
    let hasFlags =
      hasIntakeFlag(now: now, calendar: calendar)
      || hasSlowGain(feedingGuide, now: now, calendar: calendar)
    return FeedSizeText.nursing(
      average: averageNursingFeed(now: now, calendar: calendar), feeds: today.feeds, wet: today.wet,
      gainingWell: isGainingWell(feedingGuide, now: now, calendar: calendar),
      hasFlags: hasFlags, unit: unit)
  }

  /// Few feeds or few wet diapers. Feeds aren't few here if they're as many as usual for the age, even
  /// when the parent's limit, which starts at a newborn's 8, is higher.
  private func hasIntakeFlag(now: Date, calendar: Calendar) -> Bool {
    guard let baby else { return false }
    var thresholds = baby.flagThresholds
    if let birthDate = baby.birthDate {
      let ageDays = AgeMath.days(from: birthDate, to: now, calendar: calendar)
      let usual = FeedSizeGuide.defaultFeedsPerDay(ageDays: ageDays)
      thresholds.minFeedsPer24h = min(thresholds.minFeedsPer24h, usual)
    }
    return flags(baby: baby, thresholds: thresholds, now: now, calendar: calendar).contains {
      $0.kind == .fewFeeds || $0.kind == .fewWetDiapers
    }
  }

  private func isGainingWell(_ guide: FeedingGuide, now: Date, calendar: Calendar) -> Bool {
    guard let birthDate = baby?.birthDate else { return false }
    return FeedSizeGuide.isGainingWell(
      birthDate: birthDate, dueDate: guide.dueDate, weights: weights, now: now, calendar: calendar)
  }

  private func hasSlowGain(_ guide: FeedingGuide, now: Date, calendar: Calendar) -> Bool {
    // The pediatrician's amount is given before gain is looked at, so leave it out to ask.
    var guide = guide
    guide.pediatricianMl = nil
    let result = FeedSizeGuide.suggest(
      contents: .breastMilk, guide: guide, birthDate: baby?.birthDate, weights: weights, history: history,
      isNursing: false, now: now, calendar: calendar, checksTopUp: false)
    return result == .none(.slowGain)
  }

  /// Usual amount; with no bottles logged, the suggestion; otherwise 90 ml, or once the guide is set
  /// up, the most for the age if that's less. On the unit's step.
  public func startingBottleMl(contents: BottleContents, now: Date, calendar: Calendar = .current) -> Double {
    if let defaultBottleMl { return defaultBottleMl }
    if case .amount(let amount) = feedSuggestion(contents: contents, now: now, calendar: calendar) {
      return Volume.roundedMl(amount.ml, unit: unit)
    }
    var ml = 90.0
    if let feedingGuide, feedingGuide.isSetUp, let birthDate = baby?.birthDate {
      let ageDays = AgeMath.days(from: birthDate, to: now, calendar: calendar)
      ml = min(ml, FeedSizeGuide.maxFeedMl(ageDays: ageDays))
    }
    return Volume.roundedMl(ml, unit: unit)
  }

  public func flags(now: Date, calendar: Calendar = .current) -> [HealthFlag] {
    guard let baby else { return [] }
    return flags(baby: baby, thresholds: baby.flagThresholds, now: now, calendar: calendar)
  }

  private func flags(baby: Baby, thresholds: FlagThresholds, now: Date, calendar: Calendar) -> [HealthFlag] {
    HealthFlagEvaluator.evaluate(
      history: history, birthDate: baby.birthDate, now: now, thresholds: thresholds,
      night: baby.nightWindow, unit: unit, calendar: calendar)
  }

  /// The alarm if one is armed and not handled.
  public func pendingAlarm(now: Date) -> FeedAlarm? {
    guard let feedAlarm, feedAlarm.isPending(now: now) else { return nil }
    return feedAlarm
  }

  /// Phones that belong to someone else. A phone is mine if it's this install or carries my name
  /// (compared ignoring case and spaces), so a stale row from an earlier install of mine is not a
  /// "partner".
  public var otherDevices: [DeviceToken] {
    let mine = Self.normalized(me)
    return devices.filter { $0.id != myDeviceID && (mine.isEmpty || Self.normalized($0.ownerName) != mine) }
  }

  static func normalized(_ name: String) -> String {
    name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
  }
}

public enum SnapshotBuilder {
  /// Days of history loaded for predictions and flags.
  public static let historyDays = 14

  public static func build(
    _ db: Database, me: String, deviceID: UUID = DevicePrefs.deviceID, now: Date, calendar: Calendar
  ) throws -> NestedSnapshot {
    guard let baby = try LiveEventStore.currentBaby(db) else {
      var empty = NestedSnapshot.empty
      empty.me = me
      empty.generatedAt = now
      return empty
    }
    let since = now.addingTimeInterval(-Double(historyDays) * 86_400)
    let history = try EntryQueries.history(db, babyID: baby.id, since: since, now: now)

    let lastBottle = try Bottle.where { $0.babyID.eq(baby.id) }.order { $0.startedAt.desc() }.fetchOne(db)
    let lastDiaper = try Diaper.where { $0.babyID.eq(baby.id) }.order { $0.occurredAt.desc() }.fetchOne(db)
    let lastSleep = try SleepSession.where { $0.babyID.eq(baby.id) && $0.endedAt.isNot(nil) }
      .order { $0.endedAt.desc() }.fetchOne(db)
    let activeSleep = try SleepSession.where { $0.babyID.eq(baby.id) && $0.endedAt.is(nil) }
      .order { $0.startedAt.desc() }.fetchOne(db)
    let activePump = try PumpSession.where { $0.babyID.eq(baby.id) && $0.endedAt.is(nil) }
      .order { $0.startedAt.desc() }.fetchOne(db)

    var activeNursing: ActiveNursing?
    if let session = try NursingSession.where({ $0.babyID.eq(baby.id) && $0.endedAt.is(nil) })
      .order(by: { $0.startedAt.desc() }).fetchOne(db)
    {
      let segments = try NursingSegment.where { $0.sessionID.eq(session.id) }
        .order { $0.startedAt.asc() }.fetchAll(db)
      activeNursing = ActiveNursing(session: session, segments: segments)
    }

    // Next side from the last finished session.
    var nextSide = Side.left
    if let last = try NursingSession.where({ $0.babyID.eq(baby.id) && $0.endedAt.isNot(nil) })
      .order(by: { $0.startedAt.desc() }).fetchOne(db)
    {
      let segments = try NursingSegment.where { $0.sessionID.eq(last.id) }.fetchAll(db)
      let (l, r) = NursingMath.sideTotals(segments, now: now)
      nextSide = SidePredictor.nextSide(endedOn: last.endedOnSide, lastSessionDuration: l + r)
    }

    let recentBottles = try Bottle.where { $0.babyID.eq(baby.id) }.order { $0.startedAt.desc() }
      .limit(5).fetchAll(db)
    let defaultBottle = BottlePredictor.defaultAmountMl(
      recentAmountsMl: recentBottles.reversed().map(\.amountMl), unit: baby.unit)

    let feedPrediction = FeedPredictor.predict(
      feedStarts: history.feeds.map(\.startedAt), now: now, calendar: calendar)
    let sleepPlan = try SleepPlanRow.where { $0.babyID.eq(baby.id) }.fetchOne(db)?.decoded
    let ageDaysNow = baby.birthDate.map { AgeMath.days(from: $0, to: now, calendar: calendar) } ?? 14
    // A wake window set by hand wins, then the plan's for her age.
    let planWindow = sleepPlan.flatMap { plan -> Int? in
      guard plan.enabled, let stage = plan.stage(ageWeeks: ageDaysNow / 7), stage.wakeWindow > 0 else { return nil }
      return stage.wakeWindow
    }
    let napPrediction = NapPredictor.predict(
      sleeps: history.sleeps,
      ageInDays: baby.birthDate.map { AgeMath.days(from: $0, to: now, calendar: calendar) } ?? 14,
      now: now,
      defaultOverride: (baby.wakeWindowOverrideMinutes ?? planWindow).map { TimeInterval($0 * 60) },
      calendar: calendar)

    let startOfToday = calendar.startOfDay(for: now)
    let today = RollingTotals.compute(history: history, since: startOfToday, now: now)

    let feedAlarm = try FeedAlarm.find(baby.id).fetchOne(db)
    let devices = try DeviceToken.where { $0.babyID.eq(baby.id) }.order { $0.ownerName.asc() }.fetchAll(db)

    let medications = try Medication.where { $0.babyID.eq(baby.id) }.order { $0.createdAt.asc() }.fetchAll(db)
    let doseSince = now.addingTimeInterval(-14 * 86_400)
    let medicationDoses = try MedicationDose.where { $0.babyID.eq(baby.id) && $0.takenAt.gte(doseSince) }
      .order { $0.takenAt.desc() }.fetchAll(db)

    var snapshot = NestedSnapshot(
      baby: baby,
      me: me,
      generatedAt: now,
      history: history,
      lastFeed: history.feeds.last,
      lastBottle: lastBottle,
      lastDiaper: lastDiaper,
      lastSleep: lastSleep,
      activeNursing: activeNursing,
      activePump: activePump,
      activeSleep: activeSleep,
      feedPrediction: feedPrediction,
      napPrediction: napPrediction,
      nextSide: nextSide,
      defaultBottleMl: defaultBottle,
      totals24h: RollingTotals.compute(history: history, since: now.addingTimeInterval(-86_400), now: now),
      todayFeeds: today.feeds,
      todayWet: today.wet,
      todayDirty: today.dirty,
      feedAlarm: feedAlarm,
      devices: devices,
      medications: medications,
      medicationDoses: medicationDoses
    )
    snapshot.myDeviceID = deviceID
    snapshot.sleepPlan = sleepPlan
    snapshot.weaningPlan = try WeaningPlanRow.where { $0.babyID.eq(baby.id) }.fetchOne(db)?.decoded
    snapshot.feedingGuide = try FeedingGuideRow.find(baby.id).fetchOne(db)?.decoded
    snapshot.weights = try Weighing.where { $0.babyID.eq(baby.id) }.order { $0.measuredAt.asc() }.fetchAll(db)
      .map(\.record)
    return snapshot
  }
}
