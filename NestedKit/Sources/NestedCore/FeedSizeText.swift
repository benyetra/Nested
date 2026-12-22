import Foundation

/// The feed size guide's fixed copy and formatting. Views only show what's here.
public enum FeedSizeText {
  public static let disclaimer = "General guidance, not medical advice."

  public static let cues = [
    "Hungry: rooting, hands to mouth, licking lips. Crying comes late.",
    "Full: turning away, slowing down, easily distracted. It's fine to leave some.",
    "Smacking lips after an empty bottle? Offer a little more.",
  ]

  /// "4.75 oz"
  public static func amount(_ a: FeedSizeAmount, unit: VolumeUnit) -> String {
    Volume.format(ml: a.ml, unit: unit)
  }

  /// "range 4–5.25"; nil when the amount has none.
  public static func range(_ a: FeedSizeAmount, unit: VolumeUnit) -> String? {
    a.range.map { "range \(number($0.lowerBound, unit))–\(number($0.upperBound, unit))" }
  }

  /// The line under the bottle amount: "Suggested 4.75 oz · range 4–5.25", or
  /// "From your pediatrician: 2 oz · set Nov 3".
  public static func suggestion(
    _ a: FeedSizeAmount, unit: VolumeUnit, calendar: Calendar = .current
  ) -> String {
    if case .pediatrician(_, let at) = a.basis {
      return "From your pediatrician: \(amount(a, unit: unit))\(setOn(at, after: " · ", calendar))"
    }
    let text = "Suggested \(amount(a, unit: unit))"
    return range(a, unit: unit).map { "\(text) · \($0)" } ?? text
  }

  /// "Usually takes 4 oz"
  public static func usual(ml: Double, unit: VolumeUnit) -> String {
    "Usually takes \(Volume.format(ml: ml, unit: unit))"
  }

  /// The VoiceOver form of the amount and range, with `pediatricianCheck` when there is one.
  public static func spoken(
    _ a: FeedSizeAmount, unit: VolumeUnit, now: Date, calendar: Calendar = .current
  ) -> String {
    let value = Volume.displayValue(ml: a.ml, unit: unit)
    let size = unit == .ml ? Volume.spoken(ml: a.ml, unit: unit) : spokenOunces(value)
    // Not the app's estimate, so it mustn't sound like one.
    if case .pediatrician(_, let at) = a.basis {
      let line = "From your pediatrician: \(size)\(setOn(at, after: ", ", calendar))"
      return pediatricianCheck(a, now: now, calendar: calendar).map { "\(line). \($0)" } ?? line
    }
    var text = "Suggested \(size)"
    if let range = a.range {
      let ends = [range.lowerBound, range.upperBound].map { ml in
        unit == .ml ? number(ml, unit) : spokenNumber(Volume.displayValue(ml: ml, unit: unit))
      }
      text += ", range \(ends[0]) to \(ends[1])"
    }
    return text
  }

  /// Asks for a check of a pediatrician's amount set more than four weeks ago; nil otherwise.
  public static func pediatricianCheck(
    _ a: FeedSizeAmount, now: Date, calendar: Calendar = .current
  ) -> String? {
    guard case .pediatrician(_, let at?) = a.basis,
      AgeMath.days(from: at, to: now, calendar: calendar) > 28
    else { return nil }
    return "Set over 4 weeks ago. Check that it's still right."
  }

  /// What the amount was worked out from, one line each.
  public static func reasons(
    _ a: FeedSizeAmount, contents: BottleContents, unit: VolumeUnit, now: Date,
    calendar: Calendar = .current
  ) -> [String] {
    var lines: [String] = []
    let weight = a.weightGrams.map { WeightFormat.format(grams: $0, unit: unit) }
    switch a.basis {
    case .pediatrician(let setBy, let at):
      lines.append(pediatricianSource(setBy: setBy, at: at, calendar: calendar))
      if let check = pediatricianCheck(a, now: now, calendar: calendar) { lines.append(check) }
    case .firstWeek:
      lines.append("In the first week, the amount goes by age alone")
    case .weighed(let on):
      if let weight { lines.append("About \(weight) today, from the weigh-in on \(day(on, calendar))") }
    case .typicalWeight:
      if let weight { lines.append("About \(weight), typical for this age, not measured") }
      lines.append("Add a weigh-in for a better number")
    }
    if let feeds = a.feedsPerDay { lines.append("\(feeds) feeds a day") }
    if let daily = a.dailyMl {
      lines.append("\(contents.title): about \(Volume.format(ml: daily, unit: unit)) a day")
    }
    return lines
  }

  /// "Your pediatrician's amount, added by Sam on Nov 3"
  public static func pediatricianSource(
    setBy: String, at: Date?, calendar: Calendar = .current
  ) -> String {
    var line = "Your pediatrician's amount"
    if !setBy.isEmpty || at != nil { line += ", added" }
    if !setBy.isEmpty { line += " by \(setBy)" }
    if let at { line += " on \(day(at, calendar))" }
    return line
  }

  /// Why there's no number.
  public static func none(_ reason: FeedSizeResult.Reason) -> String {
    switch reason {
    case .needsSetup: "Set up the feed size guide to see a suggested amount."
    case .topUp: "Top-up after nursing. Start small and follow the baby's cues."
    case .needsBirthDate: "Add a birth date in Settings to see a suggested amount."
    case .overSixMonths:
      "The guide covers the first 6 months. Ask your pediatrician about amounts with solids."
    case .bornEarly: "For a baby born early, add the amount your pediatrician gave you."
    case .slowGain:
      "Weigh-ins show slow gain. Ask your pediatrician how much to offer, then add that amount."
    case .specializedMilk: "For this milk, add the amount your pediatrician gave you."
    case .needsFormulaType: "Choose a formula type to see a suggested amount."
    }
  }

  /// The lines on the nursing sheet. A flag leaves only the first, so nothing reassures over it.
  public static func nursing(
    average: FeedSizeAmount?, feeds: Int, wet: Int, gainingWell: Bool, hasFlags: Bool, unit: VolumeUnit
  ) -> [String] {
    var lines = ["Follow the baby's cues; offer the second side."]
    if hasFlags { return lines }
    if let average {
      lines.append("An average feed at this age is about \(amount(average, unit: unit)).")
    }
    var today = "Today: \(feeds) feed\(feeds == 1 ? "" : "s") · \(wet) wet"
    if gainingWell { today += " · gaining well" }
    lines.append(today)
    return lines
  }

  /// A planned bottle's size: "About 4.75 oz", or "4 oz, from your pediatrician · set Nov 3".
  public static func planned(
    _ a: FeedSizeAmount, unit: VolumeUnit, calendar: Calendar = .current
  ) -> String {
    if case .pediatrician(_, let at) = a.basis {
      return "\(amount(a, unit: unit)), from your pediatrician\(setOn(at, after: " · ", calendar))"
    }
    return "About \(amount(a, unit: unit))"
  }

  /// Under a sleep plan stage's `note`: that any bottle sizes in it are general, then this baby's
  /// amount. nil when there's neither.
  public static func sleepPlanNote(
    _ a: FeedSizeAmount?, under note: String, name: String, unit: VolumeUnit,
    calendar: Calendar = .current
  ) -> String? {
    var parts: [String] = []
    if mentionsSize(note) { parts.append("Bottle sizes in this note are general.") }
    if let a {
      if case .pediatrician = a.basis {
        parts.append("For \(name): \(planned(a, unit: unit, calendar: calendar)).")
      } else {
        parts.append("Suggested for \(name): about \(amount(a, unit: unit)).")
      }
    }
    return parts.isEmpty ? nil : parts.joined(separator: " ")
  }

  /// Whether the text has oz, ounces or ml as a unit, not as part of another word.
  static func mentionsSize(_ text: String) -> Bool {
    text.range(
      of: #"(?<!\p{L})(oz|ounces?|ml)(?!\p{L})"#, options: [.regularExpression, .caseInsensitive]) != nil
  }

  // MARK: - Formatting

  private static func number(_ ml: Double, _ unit: VolumeUnit) -> String {
    Volume.formatNumber(Volume.displayValue(ml: ml, unit: unit))
  }

  /// "4 and three quarter", "a half", "5". `value` is already on a quarter step.
  private static func spokenNumber(_ value: Double) -> String {
    let whole = Int(value)
    let quarters = Int(((value - Double(whole)) * 4).rounded())
    let fraction = ["", "a quarter", "a half", "three quarter"][quarters]
    if fraction.isEmpty { return String(whole) }
    if whole > 0 { return "\(whole) and \(fraction)" }
    return quarters == 3 ? "three quarters" : fraction
  }

  private static func spokenOunces(_ value: Double) -> String {
    switch value {
    case 0.25: "a quarter ounce"
    case 0.5: "half an ounce"
    case 0.75: "three quarters of an ounce"
    case 1: "1 ounce"
    default: "\(spokenNumber(value)) ounces"
    }
  }

  /// "set Nov 3" after a separator; empty when there's no date.
  private static func setOn(_ date: Date?, after separator: String, _ calendar: Calendar) -> String {
    date.map { "\(separator)set \(day($0, calendar))" } ?? ""
  }

  /// "Nov 3", in the calendar's time zone.
  private static func day(_ date: Date, _ calendar: Calendar) -> String {
    date.formatted(
      Date.FormatStyle(
        locale: Locale(identifier: "en_US"), calendar: calendar, timeZone: calendar.timeZone
      ).month(.abbreviated).day())
  }
}

/// What the bottle sheet shows under the amount.
public enum FeedSuggestionDisplay: Hashable, Sendable {
  case hidden
  /// The offer to set up the guide.
  case offer
  case reason(FeedSizeResult.Reason, opensSettings: Bool)
  case amount(FeedSizeAmount, usualMl: Double?)

  public init(_ result: FeedSizeResult, usualMl: Double?, offerDismissed: Bool) {
    switch result {
    case .amount(let amount):
      self = .amount(amount, usualMl: usualMl)
    case .none(.needsSetup):
      self = offerDismissed ? .hidden : .offer
    case .none(let reason):
      switch reason {
      case .bornEarly, .slowGain, .specializedMilk, .needsFormulaType:
        self = .reason(reason, opensSettings: true)
      case .needsSetup, .topUp, .needsBirthDate, .overSixMonths:
        self = .reason(reason, opensSettings: false)
      }
    }
  }
}
