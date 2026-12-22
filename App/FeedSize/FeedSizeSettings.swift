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
  @State private var status: String?
  @State private var failed = false

  private var snapshot: NestedSnapshot { SideEffects.shared.snapshot }

  init(contents: BottleContents? = nil) {
    self.contents = contents
    let current = Self.current(SideEffects.shared.snapshot)
    _opened = State(initialValue: current)
    _draft = State(initialValue: current)
  }

  /// The saved settings, or what a new setup starts from.
  private static func current(_ snapshot: NestedSnapshot) -> FeedingGuide {
    var guide = snapshot.feedingGuide ?? FeedingGuide()
    if snapshot.feedingGuide == nil, let baby = snapshot.baby {
      guide.pattern = FeedingPattern(mode: baby.feedingMode)
    }
    guide.dueDate = snapshot.dueDate
    return guide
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
        Button("Save") { save() }.disabled(!canSave)
      }
    }
    // Saved on the other phone while this page sits open: pick it up, unless the user is midway
    // through an edit (Save only writes the fields edited here anyway).
    .onChange(of: snapshot.feedingGuide) { _, _ in
      guard draft == opened else { return }
      load(Self.current(snapshot))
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
    if amountIsBlank {
      Text("Set the amount, or remove it, to save.")
    } else if draft.pediatricianMl != nil, draft.pediatricianMl == opened.pediatricianMl {
      Text(FeedSizeText.pediatricianSource(setBy: opened.pediatricianSetBy, at: opened.pediatricianSetAt))
    } else {
      Text("Optional. If your pediatrician gave you an amount for each bottle, it's shown instead of a suggested one.")
    }
  }

  private var birthSection: some View {
    Section("Birth") {
      Toggle("Born early", isOn: bornEarly)
      if let due = draft.dueDate {
        DatePicker(
          "Due date", selection: Binding(get: { due }, set: { draft.dueDate = $0 }),
          displayedComponents: .date)
      }
    }
  }

  private var aboutSection: some View {
    Section {
    } footer: {
      VStack(alignment: .leading, spacing: 8) {
        if let status { Text(status).foregroundStyle(failed ? Color.red : Color.secondary) }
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

  private var bornEarly: Binding<Bool> {
    Binding(
      get: { draft.dueDate != nil },
      set: { early in
        // Starts four weeks after the birth, like Settings.
        let start = snapshot.baby?.birthDate.map { $0.addingTimeInterval(28 * 86_400) } ?? Date()
        withNestedAnimation { draft.dueDate = early ? start : nil }
      })
  }

  // MARK: Logic

  private var amountIsBlank: Bool { draft.pediatricianMl.map { $0 <= 0 } ?? false }

  /// A first setup can be saved as it stands.
  private var canSave: Bool { (!opened.isSetUp || draft != opened) && !amountIsBlank }

  private func load(_ guide: FeedingGuide) {
    opened = guide
    draft = guide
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
