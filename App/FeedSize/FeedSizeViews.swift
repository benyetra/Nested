import NestedCore
import NestedData
import SwiftUI

/// Under the bottle amount: the suggested size, or why there is none. The pages it opens are
/// presented by `feedSizePages`.
struct FeedSuggestionLine: View {
  let result: FeedSizeResult
  let usualMl: Double?
  let unit: VolumeUnit
  /// Called with the suggestion, rounded to the unit's step.
  let onUse: (Double) -> Void
  let onWhy: (FeedSizeAmount) -> Void
  let onSettings: () -> Void

  @State private var offerDismissed = DevicePrefs.feedGuideOfferDismissed

  private let tint = EventKind.bottle.color

  var body: some View {
    switch FeedSuggestionDisplay(result, usualMl: usualMl, offerDismissed: offerDismissed) {
    case .hidden:
      EmptyView()
    case .offer:
      offer
    case .reason(let reason, let opensSettings):
      reasonLine(FeedSizeText.none(reason), opensSettings: opensSettings)
    case .amount(let amount, let usualMl):
      amountLine(amount, usualMl: usualMl)
    }
  }

  private func amountLine(_ amount: FeedSizeAmount, usualMl: Double?) -> some View {
    let now = Date()
    return VStack(alignment: .leading, spacing: 0) {
      HStack(spacing: 12) {
        Button {
          onUse(Volume.roundedMl(amount.ml, unit: unit))
        } label: {
          Text(FeedSizeText.suggestion(amount, unit: unit))
            .font(.subheadline.weight(.semibold))
            .monospacedDigit()
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel(FeedSizeText.spoken(amount, unit: unit, now: now))
        .accessibilityHint("Fills in this amount")

        Button {
          onWhy(amount)
        } label: {
          Text("Why?")
            .font(.subheadline)
            .fixedSize()
            .frame(minWidth: 44, minHeight: 44)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("Why this amount?")
      }
      .foregroundStyle(tint)

      if let check = FeedSizeText.pediatricianCheck(amount, now: now) {
        Text(check)
          .font(.footnote)
          .foregroundStyle(.secondary)
          // Already in the amount's spoken label.
          .accessibilityHidden(true)
      }

      if let usualMl {
        Text(FeedSizeText.usual(ml: usualMl, unit: unit))
          .font(.footnote)
          .foregroundStyle(.secondary)
          .monospacedDigit()
      }
    }
  }

  private var offer: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(FeedSizeText.none(.needsSetup))
        .font(.footnote)
        .foregroundStyle(.secondary)
      // Side by side, or stacked when large text doesn't fit.
      ViewThatFits(in: .horizontal) {
        HStack(spacing: 12) { offerButtons }
        VStack(alignment: .leading, spacing: 8) { offerButtons }
      }
    }
  }

  @ViewBuilder private var offerButtons: some View {
    Button {
      onSettings()
    } label: {
      Text("Set up").frame(minHeight: 44)
    }
    .buttonStyle(.bordered)
    .buttonBorderShape(.capsule)
    .tint(tint)

    Button {
      DevicePrefs.feedGuideOfferDismissed = true
      withNestedAnimation { offerDismissed = true }
    } label: {
      Text("Not now").frame(minWidth: 44, minHeight: 44)
    }
    .buttonStyle(.pressable)
    .foregroundStyle(.secondary)
  }

  @ViewBuilder
  private func reasonLine(_ text: String, opensSettings: Bool) -> some View {
    if opensSettings {
      Button {
        onSettings()
      } label: {
        HStack(spacing: 8) {
          Text(text)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
          Image(systemName: "chevron.right")
            .accessibilityHidden(true)
        }
        .font(.footnote)
        .foregroundStyle(tint)
        .frame(minHeight: 44)
      }
      .buttonStyle(.pressable)
      .accessibilityHint("Opens the feed size guide settings")
    } else {
      Text(text)
        .font(.footnote)
        .foregroundStyle(.secondary)
    }
  }
}

/// Before a nursing feed: cues, an average feed and today's counts, from
/// `NestedSnapshot.nursingReference`. Never goes where nursing minutes show.
struct NursingReference: View {
  let lines: [String]

  var body: some View {
    if !lines.isEmpty {
      VStack(alignment: .leading, spacing: 4) {
        ForEach(lines, id: \.self) { Text($0) }
      }
      .font(.footnote)
      .foregroundStyle(.secondary)
      .monospacedDigit()
      .fixedSize(horizontal: false, vertical: true)
    }
  }
}

/// The amount the Why sheet was opened for; it stays put while the live suggestion changes.
struct FeedSizeWhy: Identifiable {
  let id = UUID()
  let amount: FeedSizeAmount
  let contents: BottleContents
}

extension View {
  /// The pages `FeedSuggestionLine` opens. Goes on a view that is always there: saving, or the other
  /// phone's change, can replace the line, and would close a page the line itself had opened.
  func feedSizePages(
    showsSettings: Binding<Bool>, why: Binding<FeedSizeWhy?>, contents: BottleContents, unit: VolumeUnit
  ) -> some View {
    navigationDestination(isPresented: showsSettings) {
      FeedSizeSettingsInSheet(contents: contents)
    }
    .sheet(item: why) { why in
      FeedSizeWhySheet(amount: why.amount, contents: why.contents, unit: unit)
    }
  }
}

/// The settings page pushed inside a sheet. The root's error alert sits under the sheet, so host it
/// here too.
private struct FeedSizeSettingsInSheet: View {
  @Environment(AppModel.self) private var model
  let contents: BottleContents

  var body: some View {
    FeedSizeSettings(contents: contents)
      .alert(
        "Something went wrong",
        isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })
      ) {
        Button("OK", role: .cancel) {}
      } message: {
        Text(model.errorMessage ?? "")
      }
  }
}

/// What the suggestion was worked out from, and how to follow the baby instead of the number.
struct FeedSizeWhySheet: View {
  @Environment(\.dismiss) private var dismiss
  let amount: FeedSizeAmount
  let contents: BottleContents
  let unit: VolumeUnit

  private static let aapPage = URL(
    string:
      "https://www.healthychildren.org/English/ages-stages/baby/formula-feeding/Pages/amount-and-schedule-of-formula-feedings.aspx"
  )

  private var reasons: [String] {
    FeedSizeText.reasons(amount, contents: contents, unit: unit, now: Date())
  }

  var body: some View {
    NavigationStack {
      Form {
        Section(FeedSizeText.suggestion(amount, unit: unit)) {
          ForEach(reasons, id: \.self) { Text($0) }
        }
        Section("Follow the baby's cues") {
          ForEach(FeedSizeText.cues, id: \.self) { Text($0) }
        }
        Section {
          if let url = Self.aapPage {
            Link(destination: url) {
              Label("AAP: amount and schedule of formula feedings", systemImage: "safari")
            }
          }
        } footer: {
          Text(FeedSizeText.disclaimer)
        }
      }
      .nestedListBackground()
      .navigationTitle("Why this amount?")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
      }
    }
    .presentationDetents([.medium, .large])
    .presentationDragIndicator(.visible)
  }
}
