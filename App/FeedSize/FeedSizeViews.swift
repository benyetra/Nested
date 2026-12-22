import NestedCore
import NestedData
import SwiftUI

/// Under the bottle amount: the suggested size, or why there is none.
struct FeedSuggestionLine: View {
  let result: FeedSizeResult
  let contents: BottleContents
  let usualMl: Double?
  let unit: VolumeUnit
  /// Called with the suggestion, rounded to the unit's step.
  let onUse: (Double) -> Void

  @State private var offerDismissed = DevicePrefs.feedGuideOfferDismissed
  @State private var showsWhy = false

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
    VStack(alignment: .leading, spacing: 0) {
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
        .accessibilityLabel(FeedSizeText.spoken(amount, unit: unit))
        .accessibilityHint("Fills in this amount")

        Button {
          showsWhy = true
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

      if let usualMl {
        Text(FeedSizeText.usual(ml: usualMl, unit: unit))
          .font(.footnote)
          .foregroundStyle(.secondary)
          .monospacedDigit()
      }
    }
    .sheet(isPresented: $showsWhy) {
      FeedSizeWhySheet(amount: amount, contents: contents, unit: unit)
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
    NavigationLink {
      settings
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
      NavigationLink {
        settings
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

  private var settings: some View {
    FeedSizeSettingsInSheet(contents: contents)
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

  var body: some View {
    NavigationStack {
      Form {
        Section(FeedSizeText.suggestion(amount, unit: unit)) {
          ForEach(FeedSizeText.reasons(amount, contents: contents, unit: unit), id: \.self) { Text($0) }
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
