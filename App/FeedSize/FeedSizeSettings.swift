import NestedCore
import NestedData
import SwiftUI

/// Settings → Feed size guide. Nothing is written until Save is tapped.
struct FeedSizeSettings: View {
  @Environment(AppModel.self) private var model
  /// The bottle this page was opened from, if any.
  private let contents: BottleContents?
  /// The settings as last loaded or saved.
  @State private var opened: FeedingGuide
  @State private var draft: FeedingGuide
  /// "Yes" was chosen; the question stays unanswered until a date is picked.
  @State private var choosingDueDate = false
  @State private var status: String?
  @State private var failed = false

  private var snapshot: NestedSnapshot { SideEffects.shared.snapshot }

  init(contents: BottleContents? = nil) {
    self.contents = contents
    let current = SideEffects.shared.snapshot.feedingGuideDraft
    _opened = State(initialValue: current)
    _draft = State(initialValue: current)
  }

  var body: some View {
    Form {
      milkSection
      pediatricianSection
      birthSection
      aboutSection
    }
    .nestedListBackground()
    .navigationTitle("Feed size guide")
    .navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        Button("Save") { save() }.disabled(!draft.canSaveSetup(opened: opened))
      }
    }
    // Saved on the other phone while this page sits open: pick it up, unless the user is midway
    // through an edit (Save only writes the fields edited here anyway).
    .onChange(of: snapshot.feedingGuide) { _, _ in
      guard draft == opened else { return }
      load(snapshot.feedingGuideDraft)
    }
  }

  // MARK: Sections

  private var milkSection: some View {
    Section("Feeding") {
      Picker("Feeding type", selection: $draft.pattern) {
        ForEach(FeedingPattern.allCases, id: \.self) { Text($0.title).tag($0) }
      }
      if draft.asksFormulaType(bottle: contents) {
        Picker("Formula type", selection: formulaType) {
          ForEach(FormulaType.allCases, id: \.self) { Text($0.title).tag($0) }
        }
      }
      Toggle("Breast milk is fortified", isOn: $draft.breastMilkFortified)
    }
  }

  private var pediatricianSection: some View {
    Section {
      if draft.pediatricianMl == nil {
        Button("Add an amount", systemImage: "plus") {
          withNestedAnimation { draft.pediatricianMl = 0 }
        }
      } else {
        AmountControl(ml: pediatricianMl, unit: snapshot.unit)
          .frame(maxWidth: .infinity)
          .padding(.vertical, 8)
          .listRowInsets(EdgeInsets(top: 0, leading: 8, bottom: 0, trailing: 8))
        Button("Remove this amount", systemImage: "minus.circle") {
          withNestedAnimation { draft.pediatricianMl = nil }
        }
      }
    } header: {
      Text("Pediatrician's amount")
    } footer: {
      pediatricianFooter
    }
  }

  @ViewBuilder private var pediatricianFooter: some View {
    if draft.isPediatricianAmountBlank {
      Text("Set the amount, or remove it, to save.")
    } else if draft.pediatricianMl != nil, draft.pediatricianMl == opened.pediatricianMl {
      Text(FeedSizeText.pediatricianSource(setBy: opened.pediatricianSetBy, at: opened.pediatricianSetAt))
    } else {
      Text("Optional. If your pediatrician gave you an amount for each bottle, it's shown instead of a suggested one.")
    }
  }

  private var birthSection: some View {
    Section {
      Picker("Born before the due date?", selection: bornEarly) {
        if bornEarly.wrappedValue == nil { Text("Choose").tag(Bool?.none) }
        Text("Yes").tag(Bool?.some(true))
        Text("No").tag(Bool?.some(false))
      }
      if bornEarly.wrappedValue == true {
        DatePicker("Due date", selection: dueDate, displayedComponents: .date)
      }
    } header: {
      Text("Birth")
    } footer: {
      birthFooter
    }
  }

  /// Until an answer is saved, this phone can't tell whether the other one has a due date.
  @ViewBuilder private var birthFooter: some View {
    if choosingDueDate, draft.isBornEarly == nil {
      Text("Pick the due date to save. This starts on the birth date.")
    } else if draft.isBornEarly == nil {
      Text("Answer this to save. If the due date is saved on the other phone, choose Yes and enter it here.")
    } else if opened.isBornEarly == nil, draft.isBornEarly == false {
      Text("If the due date is saved on the other phone, choose Yes and enter it here.")
    }
  }

  private var aboutSection: some View {
    Section {
    } footer: {
      VStack(alignment: .leading, spacing: 8) {
        if let status { Text(status).foregroundStyle(failed ? Color.orange : Color.secondary) }
        Text(FeedSizeText.disclaimer)
      }
    }
  }

  // MARK: Bindings

  /// Never having chosen a type is the same as "Not sure or other".
  private var formulaType: Binding<FormulaType> {
    Binding(get: { draft.formulaType ?? .other }, set: { draft.formulaType = $0 })
  }

  private var pediatricianMl: Binding<Double> {
    Binding(get: { draft.pediatricianMl ?? 0 }, set: { draft.pediatricianMl = $0 })
  }

  /// nil while the question is unanswered.
  private var bornEarly: Binding<Bool?> {
    Binding(
      get: { draft.isBornEarly ?? (choosingDueDate ? true : nil) },
      set: { early in
        guard let early, early != bornEarly.wrappedValue else { return }
        withNestedAnimation {
          choosingDueDate = early
          if !early {
            draft.answerBornEarly(due: nil)
          } else if let known = opened.dueDate {
            draft.answerBornEarly(due: known)
          } else {
            draft.pickDueDate(nil, birthDate: birthDate)
          }
        }
      })
  }

  private var birthDate: Date? { snapshot.baby?.birthDate }

  /// Starts on the birth date, so it never looks like a due date somebody chose.
  private var dueDate: Binding<Date> {
    Binding(
      get: { draft.dueDate ?? birthDate ?? Date() },
      set: { picked in
        choosingDueDate = true
        draft.pickDueDate(picked, birthDate: birthDate)
      })
  }

  // MARK: Logic

  private func load(_ guide: FeedingGuide) {
    opened = guide
    draft = guide
    choosingDueDate = false
  }

  private func save() {
    let (edited, before) = (draft, opened)
    do {
      var expected = edited
      try model.store.updateFeedingGuide {
        $0.saveSetup(edited, opened: before)
        expected = $0
      }
      // Read it back: "saved" only means something if it's really in the database.
      if let stored = try model.store.feedingGuide() {
        // The store sets these two itself.
        expected.pediatricianSetBy = stored.pediatricianSetBy
        expected.pediatricianSetAt = stored.pediatricianSetAt
        if stored == expected {
          DevicePrefs.dueDate = stored.dueDate
          failed = false
          status = "Saved on this phone \(Date().formatted(date: .omitted, time: .shortened))."
          model.successTick += 1
          withNestedAnimation { load(stored) }
          return
        }
      }
      failed = true
      status = "The settings didn't stick: they saved but read back different."
      model.errorMessage = "The feed size guide didn't save. Please tell Claude: read-back mismatch."
    } catch {
      failed = true
      status = "Couldn't save: \(error.localizedDescription)"
      model.errorMessage = "Couldn't save the feed size guide: \(String(describing: error))"
    }
  }
}
