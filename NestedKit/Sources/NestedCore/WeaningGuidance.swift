import Foundation

/// A phone number or line shown to the mother.
public struct HelpResource: Hashable, Sendable {
  public var name: String
  public var number: String
  public var detail: String

  public init(name: String, number: String, detail: String) {
    self.name = name
    self.number = number
    self.detail = detail
  }
}

/// All user-facing weaning copy, as data. Nothing here is medication dosing or from research rule 7.
public enum WeaningGuidance {
  public static let disclaimer =
    "General guidance from lactation sources, not medical advice. Your doctor or IBCLC knows your situation."

  // rule 12: crisis lines, always reachable.
  public static let crisisResources: [HelpResource] = [
    HelpResource(name: "988 Suicide & Crisis Lifeline", number: "988", detail: "Call or text, any time"),
    HelpResource(name: "Emergency services", number: "911", detail: "If you or your baby are in immediate danger"),
    HelpResource(
      name: "National Maternal Mental Health Hotline", number: "1-833-852-6262", detail: "Call or text, 24/7"),
  ]

  // rule 12: non-urgent support only.
  public static let supportResources: [HelpResource] = [
    HelpResource(
      name: "Postpartum Support International HelpLine", number: "1-800-944-4773",
      detail: "Non-urgent support and referrals")
  ]

  // rule 6: the mother's action at a replaced feed.
  public static let motherActions: [String] = [
    "If you're comfortable, there's nothing to do.",
    "If you're full, hand-express or pump only until you're comfortable, never to empty.",
    "A cold pack wrapped in a thin cloth, 15–20 minutes, can ease fullness.",
    "Wear a supportive bra without underwire.",
    "Ask your doctor or pharmacist about ibuprofen or acetaminophen for discomfort.",
  ]

  // rule 14: replacement milk.
  public static let replacementUnder12 =
    "Under 12 months: infant formula (or stored breast milk). Ask your pediatrician how much your baby needs."
  /// For when the feed size guide's amounts are on screen.
  public static let replacementUnder12WithSize =
    "Under 12 months: infant formula (or stored breast milk). Check amounts with your pediatrician."
  public static let replacementFrom12 =
    "From 12 months: whole cow's milk, offered in a cup; formula isn't needed. Ask your pediatrician about amounts."

  /// The replacement milk text to show, given `text` from the plan's status.
  public static func replacementMilk(_ text: String, showsSize: Bool) -> String {
    showsSize && text == replacementUnder12 ? replacementUnder12WithSize : text
  }

  // rule 15: bottle refusal.
  public static let bottleTips: [String] = [
    "Have another adult offer the bottle, with you out of the room or the house.",
    "Pick a calm moment when your baby isn't too hungry.",
    "Try different nipples, holding positions and milk temperatures.",
    "From 6 months a cup is a fallback; never pour milk into the mouth. If you're worried about weight or intake, call your pediatrician.",
  ]

  // rule 16: bad times to start.
  public static let badTimesToStart: [String] = [
    "Illness (yours or your baby's)",
    "Teething",
    "A move",
    "Returning to work",
    "Starting daycare",
  ]

  // rule 13: higher-risk reminder, shown at setup.
  public static let higherRiskNote =
    "A slower pace is gentler on mood. The National Maternal Mental Health Hotline (1-833-852-6262, call or text, 24/7) is there any time."

  // rule 18: the last feed.
  public static let lastFeedNote =
    "Your last feed has no deadline. It can linger for weeks or months, and keeping it is a valid way to finish."

  // rule 19: after the last drop.
  public static let postWeanNote =
    "Leaking or a few drops of milk for weeks or months is normal. Mood check-ins stay open for about six weeks after your last feed."

  // rule 5: shorten first.
  public static func shortenHint(feed: String) -> String {
    "Before dropping the \(feed) feed, try making it a little shorter each day."
  }

  public static let slipMessage =
    "The current step isn't holding yet. That's information, not failure. We'll hold the next drop until you have two days in a row on plan."

  public static let tooFastMessage =
    "That's faster than lactation sources recommend. Choose a later date, or keep one or two feeds."
  public static let beforeNextDropMessage = "That date is before the next drop can happen. Choose a later date."
  public static let fasterThanGentleMessage = "Faster than the gentle pace. A later date would be easier on your body and mood."
  public static let gentleMessage = "A gentle pace."

  public static let onTrackMessage = "On track."
  public static let tightMessage = "A little tight, but still doable. Moving the date later keeps it gentle."
  public static let atRiskMessage = "The target date is slipping. Moving it later keeps the pace gentle; there's no need to catch up."
  public static let softenedRiskMessage = "No rush on the last feed. It can linger, and that's fine."

  public static let crisisMessage = "You matter, and help is available right now. Please call or text one of these numbers."
  public static let clinicianTodayMessage = "Contact your doctor or IBCLC today. Hold off on dropping any feeds."
  public static let talkToProviderMessage = "Please talk to your provider about how you've been feeling."
  public static let slowDownMessage = "A slower pace may feel better. Consider 10–14 days per step."

  // rule 6: pumping volume rising across steps.
  public static let pumpRisingReminder =
    "You're pumping more than last step. Comfort-only pumping keeps supply falling; pump just until comfortable."

  public static let holdMessage = "Holding the plan: no new drop until you've been symptom-free for 48 hours."
}
