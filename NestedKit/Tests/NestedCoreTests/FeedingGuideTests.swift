import Foundation
import Testing

@testable import NestedCore

@Test func patternFromMode() {
  #expect(FeedingPattern(mode: .nursing) == .breastMilk)
  #expect(FeedingPattern(mode: .bottle) == .formula)
  #expect(FeedingPattern(mode: .mixed) == .alternating)
  #expect(FeedingPattern.mixedBottles.defaultContents == .mixed)
  #expect(FeedingPattern.alternating.defaultContents == nil)
}

@Test func onlyOrdinaryFormulasAreCalculated() {
  #expect(FormulaType.allCases.filter(\.isCalculated) == [.standard, .gentle, .soy, .lactoseFree])
}

@Test("Missing keys get defaults; unknown values never lose the row")
func lenientDecoding() throws {
  let json = #"{"isSetUp":true,"pattern":"future","formulaType":"future","pediatricianMl":120}"#
  let g = try JSONDecoder().decode(FeedingGuide.self, from: Data(json.utf8))
  #expect(g.isSetUp && g.pattern == .alternating && g.formulaType == .other && g.pediatricianMl == 120)
}

@Test("A formula type nobody chose stays unset", arguments: ["{}", #"{"formulaType":null}"#])
func unsetFormulaType(json: String) throws {
  let g = try JSONDecoder().decode(FeedingGuide.self, from: Data(json.utf8))
  #expect(g == FeedingGuide())
  #expect(g.formulaType == nil)
}

@Test func feedingGuideRoundTrips() throws {
  var g = FeedingGuide()
  g.isSetUp = true
  g.pattern = .mixedBottles
  g.formulaType = .soy
  g.breastMilkFortified = true
  g.pediatricianMl = 90
  g.pediatricianSetBy = "Sam"
  g.pediatricianSetAt = Date(timeIntervalSince1970: 1_000)
  g.dueDateRecorded = true
  g.dueDate = Date(timeIntervalSince1970: 2_000)
  #expect(try JSONDecoder().decode(FeedingGuide.self, from: JSONEncoder().encode(g)) == g)
}

@Test("A due date is plausible within 120 days of birth, either side")
func plausibleDueDate() {
  var utc = Calendar(identifier: .gregorian)
  utc.timeZone = TimeZone(identifier: "UTC")!
  let birth = Date(timeIntervalSince1970: 1_700_000_000)
  func plausible(_ days: Double) -> Bool {
    DueDate.isPlausible(birth.addingTimeInterval(days * 86_400), birthDate: birth, calendar: utc)
  }
  #expect(plausible(0))
  #expect(plausible(120))
  #expect(!plausible(121))
  #expect(plausible(-120))
  #expect(!plausible(-121))
  #expect(!plausible(-400))
  #expect(!DueDate.isPlausible(birth, birthDate: nil, calendar: utc))
}

@Suite("Saving the setup page")
struct FeedingGuideSetupTests {
  let due = Date(timeIntervalSince1970: 1_700_000_000)

  @Test("The first save records everything the page showed, even fields nobody touched")
  func firstSave() {
    var opened = FeedingGuide()
    opened.pattern = .formula
    opened.dueDate = due
    var stored = FeedingGuide()
    stored.saveSetup(opened, opened: opened)
    #expect(stored.isSetUp && stored.pattern == .formula)
    #expect(stored.dueDateRecorded && stored.dueDate == due)
  }

  @Test("Born on time is recorded as no due date")
  func bornOnTime() {
    var opened = FeedingGuide()
    opened.dueDate = due
    var edited = opened
    edited.answerBornEarly(due: nil)
    var stored = FeedingGuide()
    stored.saveSetup(edited, opened: opened)
    #expect(stored.dueDateRecorded && stored.dueDate == nil)
  }

  @Test("Born early is unanswered until a date is known or a parent says no")
  func bornEarlyAnswer() {
    var guide = FeedingGuide()
    #expect(guide.isBornEarly == nil)
    guide.dueDate = due
    #expect(guide.isBornEarly == true)
    guide.answerBornEarly(due: nil)
    #expect(guide.isBornEarly == false)
    guide.answerBornEarly(due: due)
    #expect(guide.isBornEarly == true)
    #expect(guide.dueDateRecorded && guide.dueDate == due)
  }

  @Test("Saying yes isn't an answer until a day after the birth is picked")
  func pickedDueDate() {
    let calendar = Calendar(identifier: .gregorian)
    let birth = due.addingTimeInterval(-30 * 86_400)
    var guide = FeedingGuide()
    guide.answerBornEarly(due: nil)
    guide.pickDueDate(nil, birthDate: birth, calendar: calendar)
    #expect(guide.isBornEarly == nil && !guide.canSaveSetup(opened: FeedingGuide()))
    // The picker starts on the birth date, so that day means nothing was picked.
    guide.pickDueDate(birth, birthDate: birth, calendar: calendar)
    #expect(guide.isBornEarly == nil && !guide.canSaveSetup(opened: FeedingGuide()))
    guide.pickDueDate(due, birthDate: birth, calendar: calendar)
    #expect(guide.dueDate == due && guide.canSaveSetup(opened: FeedingGuide()))
    guide.pickDueDate(birth.addingTimeInterval(-86_400), birthDate: birth, calendar: calendar)
    #expect(guide.isBornEarly == nil)
    // With no birth date to compare, any day picked counts.
    guide.pickDueDate(birth, birthDate: nil, calendar: calendar)
    #expect(guide.dueDate == birth)
  }

  @Test("Saving never records an unanswered question as born on time")
  func unansweredIsNotRecorded() {
    var stored = FeedingGuide()
    stored.saveSetup(FeedingGuide(), opened: FeedingGuide())
    #expect(!stored.dueDateRecorded && stored.dueDate == nil)

    // The other phone recorded a date while the page was open.
    stored.answerBornEarly(due: due)
    stored.saveSetup(FeedingGuide(), opened: FeedingGuide())
    #expect(stored.dueDateRecorded && stored.dueDate == due)
  }

  @Test("An answer given on this page is saved, even over the other phone's")
  func answerWins() {
    var stored = FeedingGuide()
    stored.answerBornEarly(due: due)
    var edited = FeedingGuide()
    edited.answerBornEarly(due: nil)
    stored.saveSetup(edited, opened: FeedingGuide())
    #expect(stored.dueDateRecorded && stored.dueDate == nil)
  }

  @Test("Every edited field is saved")
  func editedFields() {
    var edited = FeedingGuide()
    edited.pattern = .mixedBottles
    edited.formulaType = .soy
    edited.breastMilkFortified = true
    edited.pediatricianMl = 90
    edited.dueDate = due
    var stored = FeedingGuide()
    stored.saveSetup(edited, opened: FeedingGuide())
    edited.isSetUp = true
    edited.dueDateRecorded = true
    #expect(stored == edited)

    var removed = edited
    removed.pediatricianMl = nil
    stored.saveSetup(removed, opened: edited)
    #expect(stored.pediatricianMl == nil)
  }

  @Test("A partner's change made while the page was open survives")
  func keepsPartnerChanges() {
    var opened = FeedingGuide()
    opened.isSetUp = true
    opened.dueDateRecorded = true
    var stored = opened
    stored.pattern = .formula
    stored.formulaType = .hypoallergenic
    stored.pediatricianMl = 90
    stored.pediatricianSetBy = "Sam"
    stored.dueDate = due
    var edited = opened
    edited.breastMilkFortified = true

    var expected = stored
    expected.breastMilkFortified = true
    stored.saveSetup(edited, opened: opened)
    #expect(stored == expected)
  }

  @Test("Save waits for an answer to whether the baby was born early")
  func canSaveNeedsAnswer() {
    var opened = FeedingGuide()
    var edited = opened
    edited.pattern = .formula
    #expect(!edited.canSaveSetup(opened: opened))
    edited.answerBornEarly(due: nil)
    #expect(edited.canSaveSetup(opened: opened))
    edited.answerBornEarly(due: due)
    #expect(edited.canSaveSetup(opened: opened))
    // A date this phone already had is an answer.
    opened.dueDate = due
    #expect(opened.canSaveSetup(opened: opened))
  }

  @Test("A first setup can be saved as it stands once answered; later only an edit can")
  func canSave() {
    var opened = FeedingGuide()
    opened.answerBornEarly(due: nil)
    #expect(opened.canSaveSetup(opened: opened))
    opened.isSetUp = true
    #expect(!opened.canSaveSetup(opened: opened))
    var edited = opened
    edited.breastMilkFortified = true
    #expect(edited.canSaveSetup(opened: opened))
  }

  @Test("A blank pediatrician's amount can't be saved")
  func blankAmount() {
    var guide = FeedingGuide()
    guide.answerBornEarly(due: nil)
    #expect(!guide.isPediatricianAmountBlank)
    guide.pediatricianMl = 0
    #expect(guide.isPediatricianAmountBlank)
    #expect(!guide.canSaveSetup(opened: FeedingGuide()))
    guide.pediatricianMl = 90
    #expect(!guide.isPediatricianAmountBlank)
    #expect(guide.canSaveSetup(opened: FeedingGuide()))
  }

  @Test("Formula type is asked for unless every bottle is breast milk")
  func asksFormulaType() {
    var guide = FeedingGuide()
    for pattern in FeedingPattern.allCases {
      guide.pattern = pattern
      #expect(guide.asksFormulaType() == (pattern != .breastMilk))
    }
    guide.pattern = .breastMilk
    #expect(!guide.asksFormulaType(bottle: .breastMilk))
    // Opened from a formula bottle that has no number for want of a type.
    #expect(guide.asksFormulaType(bottle: .formula))
    #expect(guide.asksFormulaType(bottle: .mixed))
    guide.formulaType = .soy
    #expect(guide.asksFormulaType())
    guide.formulaType = .other
    #expect(!guide.asksFormulaType())
  }

  @Test("The bottle sheet starts over only after a first setup from it, with nothing changed")
  func bottleSheetAdoptsSetup() {
    var edits = BottleSheetEdits()
    #expect(!edits.adoptsSetup(wasSetUp: false, isSetUp: true))
    edits.openedSettings = true
    #expect(edits.adoptsSetup(wasSetUp: false, isSetUp: true))
    #expect(!edits.adoptsSetup(wasSetUp: true, isSetUp: true))
    #expect(!edits.adoptsSetup(wasSetUp: false, isSetUp: false))
    edits.changedBottle = true
    #expect(!edits.adoptsSetup(wasSetUp: false, isSetUp: true))
  }
}
