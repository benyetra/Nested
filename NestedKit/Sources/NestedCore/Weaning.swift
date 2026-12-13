import Foundation

/// A parents' plan to move from nursing to bottles, one feed at a time. Stored as JSON like `SleepPlan`.
public struct WeaningPlan: Codable, Hashable, Sendable {
  /// A calendar day stored as components, so a plan read in another time zone keeps its dates.
  public struct Day: Codable, Hashable, Comparable, Sendable {
    public var year: Int
    public var month: Int
    public var day: Int

    public init(year: Int, month: Int, day: Int) {
      self.year = year
      self.month = month
      self.day = day
    }

    public init(_ date: Date, calendar: Calendar) {
      let c = calendar.dateComponents([.year, .month, .day], from: date)
      self.init(year: c.year ?? 1970, month: c.month ?? 1, day: c.day ?? 1)
    }

    public static func < (a: Day, b: Day) -> Bool {
      (a.year, a.month, a.day) < (b.year, b.month, b.day)
    }

    private func noon(in calendar: Calendar) -> Date {
      calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? .distantPast
    }

    public func start(in calendar: Calendar) -> Date {
      calendar.startOfDay(for: noon(in: calendar))
    }

    public func adding(_ days: Int, calendar: Calendar) -> Day {
      Day(calendar.date(byAdding: .day, value: days, to: noon(in: calendar)) ?? noon(in: calendar), calendar: calendar)
    }

    public static func days(from a: Day, to b: Day, calendar: Calendar) -> Int {
      calendar.dateComponents([.day], from: a.noon(in: calendar), to: b.noon(in: calendar)).day ?? 0
    }
  }

  public struct Feed: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    /// Usual time, in minutes after midnight.
    public var minute: Int
    public var label: String

    public init(id: UUID = UUID(), minute: Int, label: String = "") {
      self.id = id
      self.minute = minute
      self.label = label
    }
  }

  public struct Drop: Codable, Hashable, Sendable {
    public var feedID: UUID
    public var day: Day
    public var confirmedAt: Date

    public init(feedID: UUID, day: Day, confirmedAt: Date) {
      self.feedID = feedID
      self.day = day
      self.confirmedAt = confirmedAt
    }
  }

  public enum Fullness: String, Codable, Hashable, Sendable { case comfortable, full, painful }
  public enum Mood: String, Codable, Hashable, Sendable { case fine, low, veryLow }

  public struct CheckIn: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var at: Date
    public var fullness: Fullness
    public var lump: Bool
    public var redArea: Bool
    public var fever: Bool
    public var selfHarm: Bool
    public var babyUnwell: Bool
    public var mood: Mood
    public var note: String

    public init(
      id: UUID = UUID(), at: Date, fullness: Fullness = .comfortable, lump: Bool = false, redArea: Bool = false,
      fever: Bool = false, selfHarm: Bool = false, babyUnwell: Bool = false, mood: Mood = .fine, note: String = ""
    ) {
      self.id = id
      self.at = at
      self.fullness = fullness
      self.lump = lump
      self.redArea = redArea
      self.fever = fever
      self.selfHarm = selfHarm
      self.babyUnwell = babyUnwell
      self.mood = mood
      self.note = note
    }

    public init(from decoder: Decoder) throws {
      let c = try decoder.container(keyedBy: CodingKeys.self)
      id = try c.decode(UUID.self, forKey: .id)
      at = try c.decode(Date.self, forKey: .at)
      fullness = try c.decodeIfPresent(Fullness.self, forKey: .fullness) ?? .comfortable
      lump = try c.decodeIfPresent(Bool.self, forKey: .lump) ?? false
      redArea = try c.decodeIfPresent(Bool.self, forKey: .redArea) ?? false
      fever = try c.decodeIfPresent(Bool.self, forKey: .fever) ?? false
      selfHarm = try c.decodeIfPresent(Bool.self, forKey: .selfHarm) ?? false
      babyUnwell = try c.decodeIfPresent(Bool.self, forKey: .babyUnwell) ?? false
      mood = try c.decodeIfPresent(Mood.self, forKey: .mood) ?? .fine
      note = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
    }

    /// Comfortable, no symptoms, mood fine, baby well.
    public var isClear: Bool {
      fullness == .comfortable && !lump && !redArea && !fever && mood == .fine && !babyUnwell && !selfHarm
    }

    /// Starts a hold (rule 9). Self-harm also holds, to be conservative.
    public var startsHold: Bool {
      fullness == .painful || lump || redArea || fever || mood != .fine || babyUnwell || selfHarm
    }

    /// Breast symptoms (rule 10).
    var physical: Bool { fullness == .painful || lump || redArea || fever }
  }

  public var startDate: Day
  public var targetDate: Day
  /// Array order is the drop order: index 0 is dropped first.
  public var feeds: [Feed]
  public var higherRisk: Bool
  /// Feeds to keep at the end; 0 is a full wean.
  public var keepFeeds: Int
  public var drops: [Drop]
  public var checkIns: [CheckIn]
  public var endedAt: Date?
  /// Days between drops once the step was changed with `WeaningPlanner.moveTarget`; nil = derived from the target.
  public var stepDays: Int?

  public init(
    startDate: Day, targetDate: Day, feeds: [Feed], higherRisk: Bool = false, keepFeeds: Int = 0,
    drops: [Drop] = [], checkIns: [CheckIn] = [], endedAt: Date? = nil, stepDays: Int? = nil
  ) {
    self.startDate = startDate
    self.targetDate = targetDate
    self.feeds = feeds
    self.higherRisk = higherRisk
    self.keepFeeds = keepFeeds
    self.drops = drops
    self.checkIns = checkIns
    self.endedAt = endedAt
    self.stepDays = stepDays
  }

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    startDate = try c.decode(Day.self, forKey: .startDate)
    targetDate = try c.decode(Day.self, forKey: .targetDate)
    feeds = try c.decode([Feed].self, forKey: .feeds)
    higherRisk = try c.decodeIfPresent(Bool.self, forKey: .higherRisk) ?? false
    keepFeeds = try c.decodeIfPresent(Int.self, forKey: .keepFeeds) ?? 0
    drops = try c.decodeIfPresent([Drop].self, forKey: .drops) ?? []
    checkIns = try c.decodeIfPresent([CheckIn].self, forKey: .checkIns) ?? []
    endedAt = try c.decodeIfPresent(Date.self, forKey: .endedAt)
    stepDays = try c.decodeIfPresent(Int.self, forKey: .stepDays)
  }

  /// Feeds not yet dropped, in drop order.
  public var remainingFeeds: [Feed] { feeds.filter { f in !drops.contains { $0.feedID == f.id } } }
  public var feedsToDrop: Int { max(0, remainingFeeds.count - keepFeeds) }
  public var isFinished: Bool { feedsToDrop == 0 && !drops.isEmpty }
  var lastDropDay: Day? { drops.map(\.day).max() }
  /// Drops whose feed is still in `feeds`.
  var validDropCount: Int { drops.filter { d in feeds.contains { $0.id == d.feedID } }.count }
}

// MARK: - Results

public struct TargetAssessment: Hashable, Sendable {
  public enum Pace: Hashable, Sendable { case gentle, fasterThanGentle, tooFast }
  public var pace: Pace
  public var daysPerDrop: Double
  public var projectedFinish: WeaningPlan.Day
  public var message: String
  /// True when the chosen target is before the next drop can happen (rejected, not clamped).
  public var beforeNextDrop: Bool = false
}

public struct PlannedDrop: Hashable, Sendable {
  public var feed: WeaningPlan.Feed
  public var day: WeaningPlan.Day
}

public struct WeaningStatus: Hashable, Sendable {
  public enum Phase: Hashable, Sendable {
    case upcoming, active
    case finished(tailUntil: WeaningPlan.Day)
    case over
    public var showsCard: Bool { self != .over }
  }

  public struct FeedToday: Hashable, Sendable {
    public enum Mode: Hashable, Sendable { case nurse, bottle }
    public var feed: WeaningPlan.Feed
    public var mode: Mode
    public var droppedOn: WeaningPlan.Day?
  }

  public enum Blocker: Hashable, Sendable { case notDueYet, needsCheckIn, checkInNotClear, hold, slipping }

  public struct NextDrop: Hashable, Sendable {
    public var feed: WeaningPlan.Feed
    public var dueOn: WeaningPlan.Day
    public var isDue: Bool
    public var canConfirm: Bool
    public var blockers: [Blocker]
    public var shortenHint: String?
  }

  public enum HoldReason: Hashable, Sendable { case painful, lump, redArea, fever, mood, babyUnwell, selfHarm }

  public struct Hold: Hashable, Sendable {
    public var since: Date
    public var reasons: [HoldReason]
    public var releasesAfter: Date
  }

  public struct DayResult: Hashable, Sendable {
    public enum Result: Hashable, Sendable { case onPlan, slip, unknown }
    public var day: WeaningPlan.Day
    public var allowed: Int
    public var nursed: Int
    public var result: Result
  }

  public struct SlipReport: Hashable, Sendable {
    /// Completed days from the start to yesterday.
    public var days: [DayResult]
    public var last7: [DayResult]
    public var onPlanCount: Int
    public var slipCount: Int
    public var unknownCount: Int
    public var notHolding: Bool
    /// Consecutive on-plan days counted toward releasing the slip hold.
    var releaseRun = 0
    public var message: String?
  }

  public struct PumpTrend: Hashable, Sendable {
    public var currentMlPerDay: Double
    public var previousMlPerDay: Double?
    public var rising: Bool
    public var reminder: String?
  }

  public enum RiskLevel: Hashable, Sendable { case onTrack, tight, atRisk }
  public enum RiskReason: Hashable, Sendable { case hold, slips, lateConfirmation, pace }

  public struct Risk: Hashable, Sendable {
    public var level: RiskLevel
    public var projectedFinish: WeaningPlan.Day
    public var reasons: [RiskReason]
    public var gentleTarget: WeaningPlan.Day
    public var message: String
    public var softened: Bool
  }

  public struct Escalation: Hashable, Sendable {
    public enum Kind: Hashable, Sendable { case crisis, clinicianToday, talkToProvider, slowDown }
    public var kind: Kind
    public var message: String
    public var resources: [HelpResource]
    public var suggestedTarget: WeaningPlan.Day?
  }

  public var phase: Phase
  public var today: WeaningPlan.Day
  public var feeds: [FeedToday]
  public var motherActions: [String]
  public var replacementMilk: String
  public var nextDrop: NextDrop?
  public var needsCheckIn: Bool
  public var hold: Hold?
  public var slips: SlipReport
  public var pumping: PumpTrend?
  public var risk: Risk?
  public var escalations: [Escalation]
  /// Set when one feed is left to drop (rule 18).
  public var lastFeedNote: String?
  public var postWeanNote: String?
  public var disclaimer: String
  public var showsCard: Bool { phase.showsCard }
}

// MARK: - Planner

public enum WeaningPlanner {
  public typealias Day = WeaningPlan.Day
  public typealias Feed = WeaningPlan.Feed

  // rule 1: days between drops.
  public static let gentleStepDays = 7
  // rule 13: higher-risk step, 7–14 days.
  public static let higherRiskStepDays = 10
  // rule 11: upper bound of the slower step, used for the low-mood target move.
  public static let slowStepDays = 14
  // rule 2: never schedule a drop sooner.
  public static let floorDays = 3
  // rule 9: symptom-free hours before a hold lifts.
  public static let holdReleaseHours = 48
  // rule 10: symptoms persisting this long mean "contact your doctor or IBCLC today".
  public static let clinicianAfterHours = 24
  // rule 11: low mood for longer than this means "talk to your provider".
  public static let providerAfterDays = 14
  // rule 19: mood check-in stays for about 6 weeks after the last feed.
  public static let postWeanTailDays = 42
  // rule 14: formula until this age, then whole cow's milk or a cup.
  public static let replacementMonths = 12
  // rule 5: shorten-first hint window.
  public static let shortenHintDays = 3
  // rule 9 (app choice): known days looked at for slips, and how many must slip.
  public static let slipWindow = 3
  /// Rule 3: check-ins this many days back must not report full or painful breasts.
  public static let fullnessLookbackDays = 2
  public static let slipLimit = 2
  public static let suggestionWindowDays = 7
  public static let clusterGapMinutes = 90
  // rule 10 (>24 h persistence): escalations only show for a check-in this fresh. App choice.
  public static let escalationFreshHours = 48
  // rule 12 (crisis lines) + rule 11 (two-week mood window): app choice
  public static let crisisProminentDays = 14

  public static let crisisResources = WeaningGuidance.crisisResources
  public static let supportResources = WeaningGuidance.supportResources
  public static let disclaimer = WeaningGuidance.disclaimer

  // MARK: Setup

  /// Nursing feeds from the last 7 days of history, clustered by time of day, in default drop order.
  /// Per day, near-together starts merge; k = the median daily count; k-means on the clock circle from the latest day with k feeds.
  public static func suggestFeeds(history: History, now: Date, calendar: Calendar) -> [Feed] {
    let from = calendar.date(byAdding: .day, value: -suggestionWindowDays, to: now) ?? now
    var byDay: [Day: [Date]] = [:]
    for f in history.feeds where f.isNursing && f.startedAt >= from && f.startedAt <= now {
      byDay[Day(f.startedAt, calendar: calendar), default: []].append(f.startedAt)
    }
    guard !byDay.isEmpty else { return [] }
    let perDay = byDay.mapValues { FeedPredictor.mergeClusters($0.sorted()).map { minuteOfDay($0, calendar) } }
    let counts = perDay.values.map(\.count).sorted()
    let k = counts[counts.count / 2]
    guard let seedDay = perDay.filter({ $0.value.count == k }).keys.max() else { return [] }
    let points = perDay.values.flatMap { $0 }
    var centers = perDay[seedDay]!.map(Double.init)

    func circ(_ a: Double, _ b: Double) -> Double {
      let d = abs(a - b).truncatingRemainder(dividingBy: 1440)
      return min(d, 1440 - d)
    }
    var groups: [[Int]] = []
    for _ in 0..<10 {
      groups = Array(repeating: [], count: centers.count)
      for m in points {
        let i = centers.indices.min { circ(Double(m), centers[$0]) < circ(Double(m), centers[$1]) }!
        groups[i].append(m)
      }
      var next = centers
      for i in centers.indices where !groups[i].isEmpty {
        let sx = groups[i].reduce(0.0) { $0 + cos(Double($1) / 1440 * 2 * .pi) }
        let sy = groups[i].reduce(0.0) { $0 + sin(Double($1) / 1440 * 2 * .pi) }
        guard abs(sx) > 1e-9 || abs(sy) > 1e-9 else { continue }
        var a = atan2(sy, sx) / (2 * .pi) * 1440
        if a < 0 { a += 1440 }
        next[i] = a
      }
      if next == centers { break }
      centers = next
    }

    let need = (perDay.count + 1) / 2
    var feeds: [Feed] = []
    for (i, g) in groups.enumerated() where g.count >= need {
      // Median offset from the center, so a stray feed doesn't drag the time.
      let offsets = g.map { m -> Double in
        var d = (Double(m) - centers[i]).truncatingRemainder(dividingBy: 1440)
        if d > 720 { d -= 1440 } else if d < -720 { d += 1440 }
        return d
      }.sorted()
      var mid = Int(((centers[i] + offsets[offsets.count / 2]) / 5).rounded()) * 5 % 1440
      if mid < 0 { mid += 1440 }
      feeds.append(Feed(minute: mid, label: label(mid)))
    }
    return defaultOrder(feeds)
  }

  /// Rule 4: daytime feeds first (nearest midday first), then overnight, then first-morning, bedtime last.
  public static func defaultOrder(_ feeds: [Feed]) -> [Feed] {
    let sorted = feeds.sorted { $0.minute < $1.minute }
    func isDay(_ f: Feed) -> Bool { (5 * 60..<22 * 60).contains(f.minute) }
    var daytime = sorted.filter(isDay)
    var firstMorning: [Feed] = []
    var bedtime: [Feed] = []
    if daytime.count >= 2 {
      firstMorning = [daytime.removeFirst()]
      bedtime = [daytime.removeLast()]
    }
    daytime.sort {
      let a = abs($0.minute - 720), b = abs($1.minute - 720)
      return a != b ? a < b : $0.minute < $1.minute
    }
    let overnight = sorted.filter { !isDay($0) }.sorted {
      (($0.minute - 22 * 60) + 1440) % 1440 < (($1.minute - 22 * 60) + 1440) % 1440
    }
    return daytime + overnight + firstMorning + bedtime
  }

  public static func stepDays(higherRisk: Bool) -> Int { higherRisk ? higherRiskStepDays : gentleStepDays }

  public static func suggestedTarget(start: Day, feedsToDrop: Int, higherRisk: Bool, calendar: Calendar) -> Day {
    start.adding(stepDays(higherRisk: higherRisk) * max(0, feedsToDrop - 1), calendar: calendar)
  }

  /// Rule 17: how the chosen target compares with a gentle pace.
  public static func assess(start: Day, target: Day, feedsToDrop n: Int, calendar: Calendar) -> TargetAssessment {
    let days = Day.days(from: start, to: target, calendar: calendar)
    guard n > 0 else {
      return TargetAssessment(
        pace: .gentle, daysPerDrop: 0, projectedFinish: start, message: WeaningGuidance.gentleMessage)
    }
    // The first drop is on the start date, so n drops make n - 1 intervals.
    if n == 1 {
      return days >= 0
        ? TargetAssessment(
          pace: .gentle, daysPerDrop: Double(days), projectedFinish: target, message: WeaningGuidance.gentleMessage)
        : TargetAssessment(
          pace: .tooFast, daysPerDrop: Double(days), projectedFinish: start, message: WeaningGuidance.tooFastMessage)
    }
    let gaps = n - 1
    let perDrop = Double(days) / Double(gaps)
    if days < floorDays * gaps {
      return TargetAssessment(
        pace: .tooFast, daysPerDrop: perDrop, projectedFinish: start.adding(floorDays * gaps, calendar: calendar),
        message: WeaningGuidance.tooFastMessage)
    }
    if days < gentleStepDays * gaps {
      return TargetAssessment(
        pace: .fasterThanGentle, daysPerDrop: perDrop, projectedFinish: target,
        message: WeaningGuidance.fasterThanGentleMessage)
    }
    return TargetAssessment(
      pace: .gentle, daysPerDrop: perDrop, projectedFinish: target, message: WeaningGuidance.gentleMessage)
  }

  /// Rule 17 mid-plan: judges a target from today's real position (last drop, holds, lateness).
  public static func assess(
    plan: WeaningPlan, target: Day, history: History, birthDate: Date?, now: Date, calendar: Calendar
  ) -> TargetAssessment {
    let n = plan.feedsToDrop
    var p = plan
    p.targetDate = target
    guard let solve = solveStep(p, history: history, now: now, calendar: calendar), n > 0 else {
      return assess(start: plan.startDate, target: target, feedsToDrop: n, calendar: calendar)
    }
    if target < solve.earliest {
      return TargetAssessment(
        pace: .tooFast, daysPerDrop: Double(Day.days(from: solve.earliest, to: target, calendar: calendar)),
        projectedFinish: solve.earliest.adding(floorDays * solve.rest, calendar: calendar),
        message: WeaningGuidance.beforeNextDropMessage, beforeNextDrop: true)
    }
    if solve.simple { return assess(start: plan.startDate, target: target, feedsToDrop: n, calendar: calendar) }
    if solve.rest == 0 {
      let late = Day.days(from: solve.earliest, to: target, calendar: calendar)
      return late >= 0
        ? TargetAssessment(
          pace: .gentle, daysPerDrop: Double(late), projectedFinish: target, message: WeaningGuidance.gentleMessage)
        : TargetAssessment(
          pace: .tooFast, daysPerDrop: Double(late), projectedFinish: solve.earliest,
          message: WeaningGuidance.tooFastMessage)
    }
    let raw = solve.raw
    if raw < floorDays {
      let first = solve.lastDrop.map { max(solve.earliest, $0.adding(floorDays, calendar: calendar)) } ?? solve.earliest
      return TargetAssessment(
        pace: .tooFast, daysPerDrop: Double(raw),
        projectedFinish: first.adding(floorDays * solve.rest, calendar: calendar), message: WeaningGuidance.tooFastMessage)
    }
    return TargetAssessment(
      pace: raw < gentleStepDays ? .fasterThanGentle : .gentle, daysPerDrop: Double(raw), projectedFinish: target,
      message: raw < gentleStepDays ? WeaningGuidance.fasterThanGentleMessage : WeaningGuidance.gentleMessage)
  }

  // MARK: Schedule

  /// The plan's step and original dates. The k-th drop overall (k = 0…n0−1) was planned for `orig(k)`.
  struct Schedule {
    var n0: Int
    var step: Int
    var stepIsSet: Bool
    var start: Day
    var days: Int
    var hasDrops = false

    func orig(_ k: Int, calendar: Calendar) -> Day {
      // A set step is anchored at the last drop once one exists: the chain rules, not the start date.
      if stepIsSet { return hasDrops ? start : start.adding(k * step, calendar: calendar) }
      guard n0 >= 2 else { return start }
      let offset = days >= floorDays * (n0 - 1) ? k * days / (n0 - 1) : floorDays * k
      return start.adding(offset, calendar: calendar)
    }

    var chainStep: Int { max(step, floorDays) }
  }

  static func schedule(_ plan: WeaningPlan, calendar: Calendar) -> Schedule {
    let n0 = plan.validDropCount + plan.feedsToDrop
    let d = Day.days(from: plan.startDate, to: plan.targetDate, calendar: calendar)
    let step = plan.stepDays ?? (n0 >= 2 ? max(floorDays, d / (n0 - 1)) : 0)
    return Schedule(
      n0: n0, step: step, stepIsSet: plan.stepDays != nil, start: plan.startDate, days: d,
      hasDrops: plan.lastDropDay != nil)
  }

  /// Remaining drops: the original dates, or after a drop a chain that only ever pushes later (never squeezes).
  public static func plannedDrops(plan: WeaningPlan, calendar: Calendar) -> [PlannedDrop] {
    let feeds = Array(plan.remainingFeeds.prefix(plan.feedsToDrop))
    guard !feeds.isEmpty else { return [] }
    let sch = schedule(plan, calendar: calendar)
    let k0 = plan.validDropCount
    guard var prev = plan.lastDropDay else {
      return feeds.enumerated().map { i, feed in PlannedDrop(feed: feed, day: sch.orig(k0 + i, calendar: calendar)) }
    }
    return feeds.enumerated().map { i, feed in
      let day = max(sch.orig(k0 + i, calendar: calendar), prev.adding(sch.chainStep, calendar: calendar))
      prev = day
      return PlannedDrop(feed: feed, day: day)
    }
  }

  struct Solve {
    var simple: Bool
    var rest: Int
    var raw: Int
    var earliest: Day
    var lastDrop: Day?
  }

  /// Earliest next drop from delays alone (hold, fullness, slips, lateness), ignoring the planned step.
  private static func delayOnlyEarliest(
    plan: WeaningPlan, history: History, now: Date, calendar: Calendar
  ) -> Projection {
    let today = Day(now, calendar: calendar)
    let slips = slipReport(plan: plan, history: history, today: today, calendar: calendar)
    let base = plan.lastDropDay.map { $0.adding(floorDays, calendar: calendar) } ?? plan.startDate
    return projection(
      dueOn: base, plan: plan, today: today, hold: holdState(plan), slips: slips, calendar: calendar)
  }

  /// The step (before the floor clamp) that lands the chain on `plan.targetDate`.
  static func solveStep(_ plan: WeaningPlan, history: History, now: Date, calendar: Calendar) -> Solve? {
    let n = plan.feedsToDrop
    guard n > 0 else { return nil }
    let rest = n - 1
    let e = delayOnlyEarliest(plan: plan, history: history, now: now, calendar: calendar).earliest
    let last = plan.lastDropDay
    if last == nil && e == plan.startDate {
      return Solve(simple: true, rest: rest, raw: 0, earliest: e, lastDrop: nil)
    }
    var raw = 0
    if rest > 0 {
      let t = plan.targetDate
      if let a = last {
        let step = Day.days(from: a, to: t, calendar: calendar) / (rest + 1)
        raw = a.adding(step, calendar: calendar) >= e ? step : Day.days(from: e, to: t, calendar: calendar) / rest
      } else {
        raw = Day.days(from: e, to: t, calendar: calendar) / rest
      }
    }
    return Solve(simple: false, rest: rest, raw: raw, earliest: e, lastDrop: last)
  }

  /// The only way the step changes mid-plan: sets the target and re-solves the step from today's position.
  public static func moveTarget(
    _ plan: WeaningPlan, to target: Day, history: History, birthDate: Date?, now: Date, calendar: Calendar
  ) -> WeaningPlan {
    var p = plan
    p.targetDate = target
    guard let solve = solveStep(p, history: history, now: now, calendar: calendar) else { return p }
    if target < solve.earliest { return plan }  // before the next possible drop: rejected
    if solve.simple {
      p.stepDays = nil
    } else if solve.rest == 0 {
      let old = schedule(plan, calendar: calendar).step
      p.stepDays = old > 0 ? old : nil
    } else {
      p.stepDays = max(floorDays, solve.raw)
    }
    return p
  }

  // MARK: Actions

  public static func confirmDrop(
    _ plan: WeaningPlan, history: History, birthDate: Date?, now: Date, calendar: Calendar
  ) -> WeaningPlan? {
    let s = status(plan: plan, history: history, birthDate: birthDate, now: now, calendar: calendar)
    guard let next = s.nextDrop, next.canConfirm else { return nil }
    var p = plan
    p.drops.append(WeaningPlan.Drop(feedID: next.feed.id, day: s.today, confirmedAt: now))
    if p.feedsToDrop == 0 { p.endedAt = now }
    return p
  }

  public static func stop(_ plan: WeaningPlan, now: Date) -> WeaningPlan {
    var p = plan
    p.endedAt = now
    return p
  }

  // MARK: Status

  public static func status(
    plan: WeaningPlan, history: History, birthDate: Date?, now: Date, calendar: Calendar
  ) -> WeaningStatus {
    typealias S = WeaningStatus
    let today = Day(now, calendar: calendar)
    let n = plan.feedsToDrop

    let phase: S.Phase
    if plan.isFinished, let last = plan.lastDropDay {
      let until = last.adding(postWeanTailDays, calendar: calendar)
      phase = today <= until ? .finished(tailUntil: until) : .over
    } else if plan.endedAt != nil || (n == 0 && plan.drops.isEmpty) {
      phase = .over
    } else {
      phase = today < plan.startDate ? .upcoming : .active
    }
    let running = phase == .upcoming || phase == .active

    let feeds = plan.feeds.sorted { $0.minute < $1.minute }.map { f -> S.FeedToday in
      let on = plan.drops.first { $0.feedID == f.id }?.day
      return S.FeedToday(feed: f, mode: (on.map { $0 <= today } ?? false) ? .bottle : .nurse, droppedOn: on)
    }

    let todays = plan.checkIns.filter { Day($0.at, calendar: calendar) == today }.sorted { $0.at < $1.at }
    let hold = running ? holdState(plan) : nil
    let slips = slipReport(plan: plan, history: history, today: today, calendar: calendar)

    var nextDrop: S.NextDrop?
    if running, let first = plannedDrops(plan: plan, calendar: calendar).first {
      let isDue = today >= first.day
      var blockers: [S.Blocker] = []
      if !isDue {
        blockers.append(.notDueYet)
      } else if todays.isEmpty {
        blockers.append(.needsCheckIn)
      } else if todays.contains(where: { !$0.isClear }) {
        // Every check-in today counts, not just the latest.
        blockers.append(.checkInNotClear)
      }
      // rule 3: no full/painful check-in in the previous `fullnessLookbackDays` days.
      if isDue, !blockers.contains(.checkInNotClear),
        fullDay(plan: plan, today: today, includeToday: false, calendar: calendar) != nil
      {
        blockers.append(.checkInNotClear)
      }
      if hold != nil { blockers.append(.hold) }
      if slips.notHolding { blockers.append(.slipping) }
      let away = Day.days(from: today, to: first.day, calendar: calendar)
      nextDrop = S.NextDrop(
        feed: first.feed, dueOn: first.day, isDue: isDue, canConfirm: blockers.isEmpty, blockers: blockers,
        shortenHint: (1...shortenHintDays).contains(away) ? WeaningGuidance.shortenHint(feed: first.feed.label) : nil)
    }

    let proj = nextDrop.map {
      projection(dueOn: $0.dueOn, plan: plan, today: today, hold: hold, slips: slips, calendar: calendar)
    }
    let rest = max(0, n - 1)

    var risk: S.Risk?
    if let nd = nextDrop, let proj {
      risk = riskFor(
        plan: plan, nextDrop: nd, proj: proj, rest: rest, n: n, today: today, calendar: calendar)
    }

    let anyBottle = feeds.contains { $0.mode == .bottle }
    let months = birthDate.flatMap { calendar.dateComponents([.month], from: $0, to: now).month }
    let needsCheckIn =
      running && todays.isEmpty && ((nextDrop?.isDue ?? false) || hold != nil)

    return S(
      phase: phase, today: today, feeds: feeds,
      motherActions: anyBottle ? WeaningGuidance.motherActions : [],
      replacementMilk: (months ?? 0) >= replacementMonths
        ? WeaningGuidance.replacementFrom12 : WeaningGuidance.replacementUnder12,
      nextDrop: nextDrop, needsCheckIn: needsCheckIn, hold: hold, slips: slips,
      pumping: pumpTrend(plan: plan, history: history, today: today, calendar: calendar), risk: risk,
      escalations: escalations(plan: plan, proj: proj, rest: rest, now: now, calendar: calendar),
      lastFeedNote: running && n == 1 && plan.keepFeeds == 0 ? WeaningGuidance.lastFeedNote : nil,
      postWeanNote: phase.isFinished ? WeaningGuidance.postWeanNote : nil,
      disclaimer: WeaningGuidance.disclaimer)
  }

  // MARK: Pieces

  private static func minuteOfDay(_ date: Date, _ calendar: Calendar) -> Int {
    let c = calendar.dateComponents([.hour, .minute], from: date)
    return (c.hour ?? 0) * 60 + (c.minute ?? 0)
  }

  private static func label(_ minute: Int) -> String {
    let period: String
    switch minute {
    case ..<300, 1320...: period = "Overnight"
    case ..<600: period = "Morning"
    case ..<840: period = "Midday"
    case ..<1080: period = "Afternoon"
    default: period = "Evening"
    }
    let h = minute / 60 % 12 == 0 ? 12 : minute / 60 % 12
    return "\(period) \(h):\(String(format: "%02d", minute % 60)) \(minute < 720 ? "AM" : "PM")"
  }

  /// Rule 9: the latest symptomatic check-in holds the plan until a clear one 48 h or more after it.
  private static func holdState(_ plan: WeaningPlan) -> WeaningStatus.Hold? {
    let sorted = plan.checkIns.sorted { $0.at < $1.at }
    guard let sick = sorted.last(where: \.startsHold) else { return nil }
    let release = sick.at.addingTimeInterval(Double(holdReleaseHours) * 3600)
    if sorted.contains(where: { $0.isClear && $0.at >= release }) { return nil }
    var reasons: [WeaningStatus.HoldReason] = []
    if sick.fullness == .painful { reasons.append(.painful) }
    if sick.lump { reasons.append(.lump) }
    if sick.redArea { reasons.append(.redArea) }
    if sick.fever { reasons.append(.fever) }
    if sick.mood != .fine { reasons.append(.mood) }
    if sick.babyUnwell { reasons.append(.babyUnwell) }
    if sick.selfHarm { reasons.append(.selfHarm) }
    return WeaningStatus.Hold(since: sick.at, reasons: reasons, releasesAfter: release)
  }

  /// Symptom-hold spans as day ranges: a `startsHold` check-in starts (or extends) a hold released 48 h later; it ends
  /// at the first clear check-in at/after release, or runs to today while still open.
  private static func holdIntervals(_ plan: WeaningPlan, today: Day, calendar: Calendar) -> [ClosedRange<Day>] {
    var out: [ClosedRange<Day>] = []
    var open: (since: Day, release: Date)?
    for c in plan.checkIns.sorted(by: { $0.at < $1.at }) {
      let day = Day(c.at, calendar: calendar)
      if c.startsHold {
        open = (open?.since ?? day, c.at.addingTimeInterval(Double(holdReleaseHours) * 3600))
      } else if c.isClear, let o = open, c.at >= o.release {
        out.append(o.since...max(o.since, day))
        open = nil
      }
    }
    if let o = open { out.append(o.since...max(o.since, today)) }
    return out
  }

  /// Completed days from the start to yesterday, nursing sessions (clusters merged) against the feeds still allowed.
  /// Slips start a hold (2 of the last 3 known days); it lifts after 2 consecutive on-plan days. Days inside a hold
  /// are never slips: an on-plan one counts toward release, anything else is neutral and resets the run.
  private static func slipReport(
    plan: WeaningPlan, history: History, today: Day, calendar: Calendar
  ) -> WeaningStatus.SlipReport {
    typealias R = WeaningStatus.DayResult.Result
    var starts: [Day: [Date]] = [:]
    var any: Set<Day> = []
    for f in history.feeds {
      let d = Day(f.startedAt, calendar: calendar)
      any.insert(d)
      if f.isNursing { starts[d, default: []].append(f.startedAt) }
    }
    let count = max(0, Day.days(from: plan.startDate, to: today, calendar: calendar))
    let holdDays = holdIntervals(plan, today: today, calendar: calendar)
    var holding = false
    var run = 0
    var window: [Bool] = []
    var days: [WeaningStatus.DayResult] = []
    for i in 0..<count {
      let d = plan.startDate.adding(i, calendar: calendar)
      // A drop counts from the day after it was confirmed.
      let allowed = plan.feeds.count - plan.drops.filter { x in x.day < d && plan.feeds.contains { $0.id == x.feedID } }.count
      let n = FeedPredictor.mergeClusters((starts[d] ?? []).sorted()).count
      var result: R = !any.contains(d) ? .unknown : (n <= allowed ? .onPlan : .slip)
      // Days inside a symptom hold are never slips (and never feed the 2-of-3 window).
      if result == .slip, holdDays.contains(where: { $0.lowerBound <= d && d <= $0.upperBound }) { result = .unknown }
      if holding {
        if result == .onPlan {
          run += 1
          window.append(false)
          if run >= 2 {
            holding = false
            run = 0
          }
        } else {
          run = 0
          result = .unknown
        }
      } else if result != .unknown {
        window.append(result == .slip)
        if window.suffix(slipWindow).filter({ $0 }).count >= slipLimit {
          holding = true
          run = 0
        }
      }
      days.append(.init(day: d, allowed: allowed, nursed: n, result: result))
    }
    return WeaningStatus.SlipReport(
      days: days, last7: Array(days.suffix(7)),
      onPlanCount: days.filter { $0.result == .onPlan }.count, slipCount: days.filter { $0.result == .slip }.count,
      unknownCount: days.filter { $0.result == .unknown }.count, notHolding: holding, releaseRun: run,
      message: holding ? WeaningGuidance.slipMessage : nil)
  }

  private static func pumpTrend(
    plan: WeaningPlan, history: History, today: Day, calendar: Calendar
  ) -> WeaningStatus.PumpTrend? {
    let anchors = [plan.startDate] + plan.drops.map(\.day).sorted()
    func perDay(_ from: Day, _ to: Day) -> Double? {
      let ml = history.pumps.filter {
        let d = Day($0.startedAt, calendar: calendar)
        return d >= from && d <= to
      }
      guard !ml.isEmpty else { return nil }
      return ml.reduce(0) { $0 + $1.totalMl } / Double(max(1, Day.days(from: from, to: to, calendar: calendar) + 1))
    }
    let start = anchors[anchors.count - 1]
    let current = perDay(start, today)
    let previous = anchors.count >= 2 ? perDay(anchors[anchors.count - 2], start.adding(-1, calendar: calendar)) : nil
    guard current != nil || previous != nil else { return nil }
    let cur = current ?? 0
    let rising = previous.map { $0 > 0 && cur > $0 } ?? false
    return .init(
      currentMlPerDay: cur, previousMlPerDay: previous, rising: rising,
      reminder: rising ? WeaningGuidance.pumpRisingReminder : nil)
  }

  /// Latest day within the lookback window with a full or painful check-in (today too when asked).
  private static func fullDay(plan: WeaningPlan, today: Day, includeToday: Bool, calendar: Calendar) -> Day? {
    plan.checkIns.filter { $0.fullness != .comfortable }.map { Day($0.at, calendar: calendar) }
      .filter {
        ($0 < today || (includeToday && $0 == today))
          && Day.days(from: $0, to: today, calendar: calendar) <= fullnessLookbackDays
      }.max()
  }

  struct Projection {
    var earliest: Day
    var reasons: [WeaningStatus.RiskReason]
  }

  /// The earliest day the next drop could happen, and why it isn't the planned day.
  private static func projection(
    dueOn: Day, plan: WeaningPlan, today: Day, hold: WeaningStatus.Hold?, slips: WeaningStatus.SlipReport,
    calendar: Calendar
  ) -> Projection {
    var earliest = dueOn
    var reasons: [WeaningStatus.RiskReason] = []
    if let hold {
      let release = max(today, Day(hold.releasesAfter, calendar: calendar))
      if release > earliest {
        earliest = release
        reasons.append(.hold)
      }
    }
    if let full = fullDay(plan: plan, today: today, includeToday: true, calendar: calendar) {
      let day = full.adding(fullnessLookbackDays + 1, calendar: calendar)
      if day > earliest {
        earliest = day
        if !reasons.contains(.hold) { reasons.append(.hold) }
      }
    }
    if slips.notHolding {
      // Two on-plan days in a row release it; a run already started counts.
      let day = today.adding(2 - slips.releaseRun, calendar: calendar)
      if day > earliest {
        earliest = day
        reasons.append(.slips)
      }
    }
    if reasons.isEmpty && today > earliest {
      earliest = today
      reasons.append(.lateConfirmation)
    }
    return Projection(earliest: earliest, reasons: reasons)
  }

  /// First drop at least `last + step` (when a drop exists), then `rest` more steps.
  private static func gentleFinish(from e: Day, last: Day?, rest: Int, step: Int, calendar: Calendar) -> Day {
    let first = last.map { max(e, $0.adding(step, calendar: calendar)) } ?? e
    return first.adding(rest * step, calendar: calendar)
  }

  private static func riskFor(
    plan: WeaningPlan, nextDrop: WeaningStatus.NextDrop, proj: Projection, rest: Int, n: Int, today: Day,
    calendar: Calendar
  ) -> WeaningStatus.Risk {
    var reasons = proj.reasons
    let sch = schedule(plan, calendar: calendar)
    let k0 = plan.validDropCount
    // Chain from the earliest day: each next drop is no earlier than its original date and a full step after the last.
    var projected = proj.earliest
    if rest > 0 {
      for i in 1...rest {
        projected = max(sch.orig(k0 + i, calendar: calendar), projected.adding(sch.chainStep, calendar: calendar))
      }
    }
    let softened = n == 1 && plan.keepFeeds == 0
    let paceOK = rest == 0 || sch.step >= gentleStepDays
    var level: WeaningStatus.RiskLevel
    if projected <= plan.targetDate {
      level = paceOK ? .onTrack : .tight
    } else {
      level = Day.days(from: plan.targetDate, to: projected, calendar: calendar) <= 3 ? .tight : .atRisk
    }
    if rest > 0 && sch.step < gentleStepDays { reasons.append(.pace) }
    if softened { level = .onTrack }
    let message: String
    if softened {
      message = WeaningGuidance.softenedRiskMessage
    } else {
      switch level {
      case .onTrack: message = WeaningGuidance.onTrackMessage
      case .tight: message = WeaningGuidance.tightMessage
      case .atRisk: message = WeaningGuidance.atRiskMessage
      }
    }
    // Never offer a target that shortens the current step or lands before today's target.
    let gentle = max(
      gentleFinish(
        from: proj.earliest, last: plan.lastDropDay, rest: rest,
        step: max(sch.step, stepDays(higherRisk: plan.higherRisk)), calendar: calendar),
      projected, plan.targetDate)
    return WeaningStatus.Risk(
      level: level, projectedFinish: projected, reasons: reasons,
      gentleTarget: gentle,
      message: message, softened: softened)
  }

  private static func escalations(
    plan: WeaningPlan, proj: Projection?, rest: Int, now: Date, calendar: Calendar
  ) -> [WeaningStatus.Escalation] {
    typealias E = WeaningStatus.Escalation
    let sorted = plan.checkIns.sorted { $0.at < $1.at }
    guard let latest = sorted.last else { return [] }
    var out: [E] = []

    // Crisis lines stay up for `crisisProminentDays` after any self-harm check-in, whatever came later.
    if sorted.contains(where: { $0.selfHarm && now.timeIntervalSince($0.at) <= Double(crisisProminentDays) * 86400 }) {
      out.append(E(kind: .crisis, message: WeaningGuidance.crisisMessage, resources: crisisResources, suggestedTarget: nil))
    }

    // The rest only speak while the latest check-in is fresh.
    guard now.timeIntervalSince(latest.at) <= Double(escalationFreshHours) * 3600 else { return out }

    // Rule 10: fever now, or breast symptoms more than 24 h apart within the current episode.
    let episode = sorted.suffix(from: (sorted.lastIndex(where: \.isClear).map { $0 + 1 }) ?? 0).filter(\.physical)
    let persistent =
      (episode.last?.at.timeIntervalSince(episode.first?.at ?? .distantFuture) ?? 0)
      > Double(clinicianAfterHours) * 3600
    if latest.fever || persistent {
      out.append(E(kind: .clinicianToday, message: WeaningGuidance.clinicianTodayMessage, resources: [], suggestedTarget: nil))
    }

    // Rule 11: very low mood, or non-fine mood across more than 14 days.
    let streak = sorted.suffix(from: (sorted.lastIndex(where: { $0.mood == .fine }).map { $0 + 1 }) ?? 0)
    var spanDays = 0
    if let a = streak.first, let b = streak.last {
      spanDays = Day.days(from: Day(a.at, calendar: calendar), to: Day(b.at, calendar: calendar), calendar: calendar)
    }
    if latest.mood == .veryLow || spanDays > providerAfterDays {
      out.append(E(kind: .talkToProvider, message: WeaningGuidance.talkToProviderMessage, resources: supportResources, suggestedTarget: nil))
    }
    if latest.mood != .fine {
      out.append(
        E(
          kind: .slowDown, message: WeaningGuidance.slowDownMessage, resources: supportResources,
          suggestedTarget: proj.map {
            max(
              gentleFinish(
                from: $0.earliest, last: plan.lastDropDay, rest: rest,
                step: max(schedule(plan, calendar: calendar).step, slowStepDays), calendar: calendar),
              plan.targetDate)
          }))
    }
    return out
  }
}

extension WeaningStatus.Phase {
  var isFinished: Bool {
    if case .finished = self { return true }
    return false
  }
}
