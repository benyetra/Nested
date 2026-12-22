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
    edited.dueDate = nil
    var stored = FeedingGuide()
    stored.saveSetup(edited, opened: opened)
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

  @Test("A first setup can be saved as it stands; later only an edit can")
  func canSave() {
    var opened = FeedingGuide()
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
}
