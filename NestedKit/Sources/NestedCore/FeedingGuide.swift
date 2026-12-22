import Foundation

/// How the baby is fed, for the feed size guide. Separate from `FeedingMode`, whose synced values
/// older versions have to keep decoding.
public enum FeedingPattern: String, Codable, Sendable, CaseIterable, Hashable {
  case breastMilk
  case formula
  case mixedBottles
  case alternating

  public var title: String {
    switch self {
    case .breastMilk: "Breast milk"
    case .formula: "Formula"
    case .mixedBottles: "Mixed bottles"
    case .alternating: "Breast and bottle"
    }
  }

  /// What a bottle usually holds; nil when it changes from bottle to bottle.
  public var defaultContents: BottleContents? {
    switch self {
    case .breastMilk: .breastMilk
    case .formula: .formula
    case .mixedBottles: .mixed
    case .alternating: nil
    }
  }

  public init(mode: FeedingMode) {
    switch mode {
    case .nursing: self = .breastMilk
    case .bottle: self = .formula
    case .mixed: self = .alternating
    }
  }
}

public enum FormulaType: String, Codable, Sendable, CaseIterable, Hashable {
  case standard
  case gentle
  case soy
  case lactoseFree
  case hypoallergenic
  case aminoAcid
  case antiReflux
  case enriched
  case other

  public var title: String {
    switch self {
    case .standard: "Standard milk-based"
    case .gentle: "Gentle"
    case .soy: "Soy"
    case .lactoseFree: "Lactose-free"
    case .hypoallergenic: "Hypoallergenic"
    case .aminoAcid: "Amino acid"
    case .antiReflux: "Anti-reflux"
    case .enriched: "Enriched or preterm"
    case .other: "Not sure or other"
    }
  }

  /// Whether the guide works out an amount; the others need the pediatrician's.
  public var isCalculated: Bool {
    switch self {
    case .standard, .gentle, .soy, .lactoseFree: true
    case .hypoallergenic, .aminoAcid, .antiReflux, .enriched, .other: false
    }
  }
}

/// A baby's feed size guide settings. Stored as JSON like `WeaningPlan`.
public struct FeedingGuide: Codable, Hashable, Sendable {
  public var isSetUp = false
  public var pattern: FeedingPattern = .alternating
  public var formulaType: FormulaType?
  public var breastMilkFortified = false
  public var pediatricianMl: Double?
  public var pediatricianSetBy = ""
  public var pediatricianSetAt: Date?
  /// Tells "born on time" (recorded, no due date) from "never asked".
  public var dueDateRecorded = false
  public var dueDate: Date?

  public init() {}

  public init(from decoder: Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    isSetUp = try c.decodeIfPresent(Bool.self, forKey: .isSetUp) ?? false
    // Read as strings: a partner on a newer version may sync a value this one doesn't know.
    pattern = try c.decodeIfPresent(String.self, forKey: .pattern).flatMap(FeedingPattern.init) ?? .alternating
    formulaType = try c.decodeIfPresent(String.self, forKey: .formulaType).map { FormulaType(rawValue: $0) ?? .other }
    breastMilkFortified = try c.decodeIfPresent(Bool.self, forKey: .breastMilkFortified) ?? false
    pediatricianMl = try c.decodeIfPresent(Double.self, forKey: .pediatricianMl)
    pediatricianSetBy = try c.decodeIfPresent(String.self, forKey: .pediatricianSetBy) ?? ""
    pediatricianSetAt = try c.decodeIfPresent(Date.self, forKey: .pediatricianSetAt)
    dueDateRecorded = try c.decodeIfPresent(Bool.self, forKey: .dueDateRecorded) ?? false
    dueDate = try c.decodeIfPresent(Date.self, forKey: .dueDate)
  }
}

extension FeedingGuide {
  /// What a new setup starts from.
  public init(mode: FeedingMode) {
    self.init()
    pattern = FeedingPattern(mode: mode)
  }

  /// The setup page has an amount field open with nothing in it.
  public var isPediatricianAmountBlank: Bool { pediatricianMl.map { $0 <= 0 } ?? false }

  /// Whether the baby was born before the due date: yes when a date is known, no only when a parent
  /// said so, nil when nobody has answered.
  public var isBornEarly: Bool? {
    if dueDate != nil { return true }
    return dueDateRecorded ? false : nil
  }

  /// A parent's answer: the due date, or nil for a baby who wasn't early.
  public mutating func answerBornEarly(due: Date?) {
    dueDate = due
    dueDateRecorded = true
  }

  /// A parent said yes and is choosing the date. Until it's a day after the birth, the question goes
  /// back to unanswered, so a date nobody picked is never saved.
  public mutating func pickDueDate(_ picked: Date?, birthDate: Date?, calendar: Calendar = .current) {
    if let picked, DueDate.isPicked(picked, birthDate: birthDate, calendar: calendar) {
      answerBornEarly(due: picked)
    } else {
      dueDate = nil
      dueDateRecorded = false
    }
  }

  /// Whether the setup page has something to save. Once "born early" is answered, a first setup can
  /// be saved as it stands.
  public func canSaveSetup(opened: FeedingGuide) -> Bool {
    (!opened.isSetUp || self != opened) && !isPediatricianAmountBlank && isBornEarly != nil
  }

  /// Whether the setup page asks for a formula type. `bottle` is the bottle the page was opened from.
  public func asksFormulaType(bottle: BottleContents? = nil) -> Bool {
    if pattern != .breastMilk { return true }
    if let formulaType, formulaType != .other { return true }
    return bottle == .formula || bottle == .mixed
  }

  /// Records the setup page's fields. `opened` is what the page started from: a field nobody edited
  /// keeps its stored value, so a change the other phone made meanwhile isn't undone.
  public mutating func saveSetup(_ edited: FeedingGuide, opened: FeedingGuide) {
    if !isSetUp || edited.pattern != opened.pattern { pattern = edited.pattern }
    if edited.formulaType != opened.formulaType { formulaType = edited.formulaType }
    if edited.breastMilkFortified != opened.breastMilkFortified {
      breastMilkFortified = edited.breastMilkFortified
    }
    if edited.pediatricianMl != opened.pediatricianMl { pediatricianMl = edited.pediatricianMl }
    // Never records an unanswered question: a "no" replaces the due date on both phones.
    if let answer = edited.isBornEarly {
      if !dueDateRecorded || answer != opened.isBornEarly || edited.dueDate != opened.dueDate {
        dueDate = edited.dueDate
      }
      dueDateRecorded = true
    }
    isSetUp = true
  }
}

/// What a parent has done on an open bottle sheet, which decides whether a first setup may start its
/// fields over.
public struct BottleSheetEdits: Hashable, Sendable {
  public var openedSettings = false
  /// The contents or the amount was changed, even if it was changed back.
  public var changedBottle = false

  public init() {}

  public func adoptsSetup(wasSetUp: Bool, isSetUp: Bool) -> Bool {
    openedSettings && !changedBottle && !wasSetUp && isSetUp
  }
}

public enum DueDate {
  public static let plausibleDays = 120

  /// Whether a parent has moved a due date picker off the birth date it starts on, to a later day.
  public static func isPicked(_ due: Date, birthDate: Date?, calendar: Calendar = .current) -> Bool {
    guard let birthDate else { return true }
    return calendar.startOfDay(for: due) > calendar.startOfDay(for: birthDate)
  }

  /// Whether `due` could belong to a baby born on `birthDate`, rather than to an earlier baby.
  public static func isPlausible(_ due: Date, birthDate: Date?, calendar: Calendar = .current) -> Bool {
    guard let birthDate else { return false }
    // Signed, unlike `AgeMath.days`, so a date well before the birth counts too.
    let days = calendar.dateComponents(
      [.day], from: calendar.startOfDay(for: birthDate), to: calendar.startOfDay(for: due)
    ).day ?? 0
    return abs(days) <= plausibleDays
  }
}
