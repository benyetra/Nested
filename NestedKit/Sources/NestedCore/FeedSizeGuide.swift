import Foundation

/// A suggested bottle size and what it was worked out from. Unrounded; only display rounds.
public struct FeedSizeAmount: Hashable, Sendable {
  public enum Basis: Hashable, Sendable {
    case pediatrician(setBy: String, at: Date?)
    case firstWeek
    case weighed(on: Date)
    case typicalWeight
  }

  public var ml: Double
  /// nil for the pediatrician's amount and days 0–1.
  public var range: ClosedRange<Double>?
  public var basis: Basis
  public var ageDays: Int?
  /// The weight used: the last weigh-in carried forward to today, or the typical weight.
  public var weightGrams: Double?
  public var feedsPerDay: Int?
  public var dailyMl: Double?
}

public enum FeedSizeResult: Hashable, Sendable {
  /// Why there is no number.
  public enum Reason: Hashable, Sendable, CaseIterable {
    case needsSetup, topUp, needsBirthDate, overSixMonths, bornEarly, slowGain,
      specializedMilk, needsFormulaType
  }
  case amount(FeedSizeAmount)
  case none(Reason)
}

/// Suggests a bottle size: daily need divided by feeds per day, capped per feed.
public enum FeedSizeGuide {
  public static let formulaMlPerKg = 165.0, formulaDailyLimitMl = 960.0
  public static let breastMilkMlPerKg = 150.0, breastMilkDailyLimitMl = 800.0
  public static let topUpWindow: TimeInterval = 30 * 60
  /// WHO's flags for implausible weight-for-age; a weigh-in outside them is taken as a typo.
  static let plausibleWeightZ = -6.0...5.0

  private struct AgeRow {
    var throughDay: Int
    var defaultFeeds: Int
    var allowed: ClosedRange<Int>
    var maxOz: Double
  }

  private static let ageTable = [
    AgeRow(throughDay: 6, defaultFeeds: 8, allowed: 8...12, maxOz: 2),
    AgeRow(throughDay: 27, defaultFeeds: 8, allowed: 8...12, maxOz: 4),
    AgeRow(throughDay: 60, defaultFeeds: 8, allowed: 7...12, maxOz: 5),
    AgeRow(throughDay: 121, defaultFeeds: 7, allowed: 6...12, maxOz: 6),
    // Up to six months; `suggest` gives no number after that.
    AgeRow(throughDay: .max, defaultFeeds: 6, allowed: 5...10, maxOz: 8),
  ]

  private static func row(ageDays: Int) -> AgeRow {
    ageTable.first { ageDays <= $0.throughDay } ?? ageTable[ageTable.count - 1]
  }

  /// `checksTopUp: false` asks for a full bottle's size even during or just after nursing.
  public static func suggest(
    contents: BottleContents, guide: FeedingGuide, birthDate: Date?, weights: [WeightRecord],
    history: History, isNursing: Bool, now: Date, calendar: Calendar = .current,
    checksTopUp: Bool = true
  ) -> FeedSizeResult {
    guard guide.isSetUp else { return .none(.needsSetup) }
    if checksTopUp, isNursing || nursedRecently(history, now: now) { return .none(.topUp) }
    if let ml = guide.pediatricianMl, ml > 0 {
      return .amount(
        FeedSizeAmount(
          ml: ml, basis: .pediatrician(setBy: guide.pediatricianSetBy, at: guide.pediatricianSetAt)))
    }
    return calculate(
      contents: contents, guide: guide, birthDate: birthDate, weights: weights, history: history,
      now: now, calendar: calendar)
  }

  /// Breast milk amount for the nursing reference: skips the top-up check and the pediatrician's amount.
  public static func averageNursingFeed(
    guide: FeedingGuide, birthDate: Date?, weights: [WeightRecord], history: History, now: Date,
    calendar: Calendar = .current
  ) -> FeedSizeAmount? {
    guard guide.isSetUp else { return nil }
    let result = calculate(
      contents: .breastMilk, guide: guide, birthDate: birthDate, weights: weights, history: history,
      now: now, calendar: calendar)
    if case .amount(let amount) = result { return amount }
    return nil
  }

  /// Median feeds a day over the last three full days, kept inside the limits for the age.
  static func feedsPerDay(history: History, ageDays: Int, now: Date, calendar: Calendar) -> Int {
    let row = row(ageDays: ageDays)
    let starts = history.feeds.map(\.startedAt).sorted()
    guard let first = starts.first else { return row.defaultFeeds }

    let today = calendar.startOfDay(for: now)
    func daysBack(_ days: Int) -> Date? { calendar.date(byAdding: .day, value: -days, to: today) }
    // Neither the birth day nor the first day of logging is a full day.
    let partial = [daysBack(ageDays), calendar.startOfDay(for: first)]
    let fullDays = (1...3).compactMap(daysBack).filter { !partial.contains($0) }

    let feeds = FeedPredictor.mergeClusters(starts).map { calendar.startOfDay(for: $0) }
    let counts = fullDays.map { day in Double(feeds.count { $0 == day }) }.filter { $0 > 0 }
    guard let median = Stats.median(counts) else { return row.defaultFeeds }
    let rounded = Int(median.rounded(.toNearestOrAwayFromZero))
    return min(max(rounded, row.allowed.lowerBound), row.allowed.upperBound)
  }

  // MARK: - Steps

  private static func nursedRecently(_ history: History, now: Date) -> Bool {
    history.feeds.contains { feed in
      guard feed.isNursing, let ended = feed.endedAt else { return false }
      return (0...topUpWindow).contains(now.timeIntervalSince(ended))
    }
  }

  /// Everything after the top-up check and the pediatrician's amount.
  private static func calculate(
    contents: BottleContents, guide: FeedingGuide, birthDate: Date?, weights: [WeightRecord],
    history: History, now: Date, calendar: Calendar
  ) -> FeedSizeResult {
    guard let birthDate else { return .none(.needsBirthDate) }
    let months = calendar.dateComponents(
      [.month], from: calendar.startOfDay(for: birthDate), to: calendar.startOfDay(for: now)
    ).month ?? 0
    if months >= 6 { return .none(.overSixMonths) }
    if let due = guide.dueDate, AgeMath.days(from: birthDate, to: due, calendar: calendar) >= 21 {
      return .none(.bornEarly)
    }

    // The age on the growth curve, corrected for an early arrival.
    func growthAge(_ date: Date) -> Double {
      let days = DevelopmentGuide.ageDays(
        birth: birthDate, due: guide.dueDate, now: date, calendar: calendar)
      return Double(max(0, days))
    }
    let weighIns = weights.filter {
      $0.at <= now && $0.grams > 0
        && plausibleWeightZ.contains(WeightReference.zScore(grams: $0.grams, ageDays: growthAge($0.at)))
    }.sorted { $0.at < $1.at }
    if gainsSlowly(weighIns, birth: birthDate, due: guide.dueDate, now: now, calendar: calendar) {
      return .none(.slowGain)
    }

    if contents != .breastMilk {
      guard let type = guide.formulaType, type != .other else { return .none(.needsFormulaType) }
      if !type.isCalculated { return .none(.specializedMilk) }
    }
    if contents != .formula, guide.breastMilkFortified { return .none(.specializedMilk) }

    // Days since birth, not corrected for an early arrival.
    let ageDays = AgeMath.days(from: birthDate, to: now, calendar: calendar)
    if ageDays <= 6 {
      let firstDays = ageDays <= 1
      return .amount(
        FeedSizeAmount(
          ml: Volume.ml(fromOunces: firstDays ? 0.5 : 1.5),
          range: firstDays ? nil : Volume.ml(fromOunces: 1)...Volume.ml(fromOunces: 2),
          basis: .firstWeek, ageDays: ageDays))
    }

    // Carry the last weigh-in forward along the baby's own growth curve.
    let grams: Double
    let basis: FeedSizeAmount.Basis
    if let last = weighIns.last {
      let z = WeightReference.zScore(grams: last.grams, ageDays: growthAge(last.at))
      grams = WeightReference.grams(zScore: z, ageDays: growthAge(now))
      basis = .weighed(on: last.at)
    } else {
      grams = WeightReference.median(ageDays: growthAge(now))
      basis = .typicalWeight
    }

    let formula = min(grams / 1000 * formulaMlPerKg, formulaDailyLimitMl)
    let breastMilk = min(grams / 1000 * breastMilkMlPerKg, breastMilkDailyLimitMl)
    let daily =
      switch contents {
      case .formula: formula
      case .breastMilk: breastMilk
      case .mixed: (formula + breastMilk) / 2
      }

    let feeds = feedsPerDay(history: history, ageDays: ageDays, now: now, calendar: calendar)
    let cap = Volume.ml(fromOunces: row(ageDays: ageDays).maxOz)
    let ml = min(daily / Double(feeds), cap)
    let spread = basis == .typicalWeight ? 0.25 : 0.15
    return .amount(
      FeedSizeAmount(
        ml: ml, range: ml * (1 - spread)...min(ml * (1 + spread), cap), basis: basis,
        ageDays: ageDays, weightGrams: grams, feedsPerDay: feeds, dailyMl: daily))
  }

  /// Slow gain as of the latest weigh-in, or still under birth weight now.
  private static func gainsSlowly(
    _ weighIns: [WeightRecord], birth: Date, due: Date?, now: Date, calendar: Calendar
  ) -> Bool {
    guard let latest = weighIns.last else { return false }
    func flagged(_ id: String, at date: Date) -> Bool {
      GrowthEngine.insights(
        weights: weighIns, history: History(), birth: birth, due: due, now: date, unit: .ml,
        calendar: calendar
      ).contains { $0.id == id && $0.severity == .attention }
    }
    return flagged("weight.gain", at: latest.at) || flagged("weight.regain", at: now)
  }
}
