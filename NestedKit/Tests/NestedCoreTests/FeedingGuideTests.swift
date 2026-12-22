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
