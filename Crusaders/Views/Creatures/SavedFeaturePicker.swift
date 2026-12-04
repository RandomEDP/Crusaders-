import SwiftUI
import CrusadersKit

/// The add row under traits, actions and reactions in the creature and mount form: "New" writes one, "List" picks
/// one already written on another of the creator's creatures.
struct AddFeatureRow: View {
    let noun: String
    let idPrefix: String
    let onNew: () -> Void
    let onList: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Label("Add \(noun)", systemImage: "plus.circle")
                .foregroundStyle(Theme.ink)
            Spacer(minLength: 4)
            Button("New", action: onNew)
                .buttonStyle(.bordered)
                .accessibilityLabel("New \(noun)")
                .accessibilityIdentifier("creatureEditor.\(idPrefix).new")
            Button("List", action: onList)
                .buttonStyle(.bordered)
                .accessibilityLabel("Pick a \(noun) from the list")
                .accessibilityIdentifier("creatureEditor.\(idPrefix).list")
        }
        .font(.serifBold(.body))
    }
}

/// A scrolling list of the traits, actions or reactions the creator has already written, with a search at the top.
/// Each row shows the name, a + to add it to the creature, and an arrow that opens its description.
struct SavedFeaturePickerSheet: View {
    let kind: CreatureFeatureKind
    /// Everything already written of this kind (see `CreatureCatalog.savedFeatures`).
    let features: [CreatureFeature]
    @Binding var creature: Creature

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    /// Rows whose description is open.
    @State private var expanded: Set<String> = []
    /// Rows added while the list is open. An attack's line changes when it's added (its to-hit follows this
    /// creature's abilities), so the creature alone can't always tell it was this row.
    @State private var addedHere: Set<CreatureFeature> = []

    var body: some View {
        let shown = SavedFeatures.filter(features, query: query)
        NavigationStack {
            List {
                ThemedSection {
                    HStack {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(Theme.inkSoft)
                        TextField("Search \(kind.pluralTitle.lowercased())", text: $query)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.search)
                            .accessibilityIdentifier("featurePicker.search")
                        if !query.isEmpty {
                            Button {
                                query = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(Theme.inkSoft)
                            }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Clear search")
                            .accessibilityIdentifier("featurePicker.clear")
                        }
                    }
                }

                ThemedSection {
                    if features.isEmpty {
                        Text("You haven't written any \(kind.pluralTitle.lowercased()) on your creatures or mounts yet. Use New to write one; once the creature is saved it shows up here.")
                            .font(.serif(.subheadline))
                            .foregroundStyle(Theme.inkSoft)
                            .accessibilityIdentifier("featurePicker.empty")
                    } else if shown.isEmpty {
                        Text("Nothing called \u{201C}\(query.trimmingCharacters(in: .whitespaces))\u{201D}.")
                            .font(.serif(.subheadline))
                            .foregroundStyle(Theme.inkSoft)
                            .accessibilityIdentifier("featurePicker.noMatches")
                    }
                    ForEach(shown, id: \.self) { feature in
                        row(feature)
                    }
                } header: {
                    Text(kind.pluralTitle)
                }
            }
            .navigationTitle("Pick \(kind == .action ? "an" : "a") \(kind.noun)")
            .parchmentScreen()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .font(.serifBold(.body))
                        .accessibilityIdentifier("featurePicker.done")
                }
            }
        }
        .centredSheet()
    }

    private func row(_ feature: CreatureFeature) -> some View {
        let isOpen = expanded.contains(feature.id)
        let added = addedHere.contains(feature) || SavedFeatures.creature(creature, has: feature, as: kind)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.15)) { toggle(feature) }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.semibold))
                            .rotationEffect(.degrees(isOpen ? 0 : -90))
                            .foregroundStyle(Theme.crimson)
                            .frame(width: 20)
                        Text(feature.name)
                            .font(.serifBold(.body))
                            .foregroundStyle(Theme.ink)
                            .multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(feature.name)
                .accessibilityHint(isOpen ? "Hides its description" : "Shows its description")
                .accessibilityIdentifier("featurePicker.expand.\(feature.name)")

                Button {
                    creature = SavedFeatures.adding(feature, as: kind, to: creature)
                    addedHere.insert(feature)
                } label: {
                    Image(systemName: added ? "checkmark.circle.fill" : "plus.circle.fill")
                        .font(.title2)
                        .foregroundStyle(added ? Theme.inkSoft : Theme.crimson)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .disabled(added)
                .accessibilityLabel(added ? "\(feature.name) added" : "Add \(feature.name)")
                .accessibilityIdentifier("featurePicker.add.\(feature.name)")
            }
            if isOpen {
                Text(feature.pickerDescription)
                    .font(.serif(.subheadline))
                    .foregroundStyle(Theme.inkSoft)
                    .padding(.leading, 28)
                    .padding(.bottom, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("featurePicker.description.\(feature.name)")
            }
        }
    }

    private func toggle(_ feature: CreatureFeature) {
        if expanded.contains(feature.id) {
            expanded.remove(feature.id)
        } else {
            expanded.insert(feature.id)
        }
    }
}
