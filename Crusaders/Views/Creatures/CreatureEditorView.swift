import SwiftUI
import CrusadersKit

/// Creator-only form for adding a new creature or changing any part of an existing one's stat block.
struct CreatureEditorView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Creature
    @State private var errorMessage: String?
    @State private var isSaving = false
    @State private var confirmingRemove = false
    private let isNew: Bool
    /// Called after the creator deletes their own creature, so the detail screen can close too.
    private let onDelete: () -> Void

    init(creature: Creature, isNew: Bool, onDelete: @escaping () -> Void = {}) {
        _draft = State(initialValue: creature)
        self.isNew = isNew
        self.onDelete = onDelete
    }

    var body: some View {
        let catalog = model.creatureLibrary.catalog
        let canReset = !isNew && catalog.isEdited(draft.id)
        let canDelete = !isNew && catalog.isCustom(draft.id)
        NavigationStack {
            Form {
                if let errorMessage {
                    ThemedSection {
                        Text(errorMessage)
                            .foregroundStyle(Theme.crimson)
                            .accessibilityIdentifier("creatureEditor.error")
                    }
                }

                ThemedSection("Basics") {
                    LabeledField("Name") {
                        TextField("Name", text: $draft.name, prompt: Text("Goblin"))
                            .accessibilityIdentifier("creatureEditor.name")
                    }
                    Picker("Size", selection: $draft.size) {
                        ForEach(CreatureSize.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("Type", selection: $draft.type) {
                        ForEach(CreatureType.allCases) { Text($0.title).tag($0) }
                    }
                    .accessibilityIdentifier("creatureEditor.type")
                    LabeledField("Subtype") {
                        TextField("Subtype", text: optionalText($draft.subtype), prompt: Text("goblinoid"))
                            .textInputAutocapitalization(.never)
                    }
                    LabeledField("Alignment") {
                        TextField("Alignment", text: $draft.alignment, prompt: Text("neutral evil"))
                            .textInputAutocapitalization(.never)
                    }
                }

                ThemedSection("Defences and speed") {
                    Stepper("Armour Class: \(draft.armorClass)", value: $draft.armorClass, in: 1...30)
                        .accessibilityIdentifier("creatureEditor.ac")
                    LabeledField("Armour note") {
                        TextField("Armour note", text: optionalText($draft.armorNote), prompt: Text("natural armor"))
                            .textInputAutocapitalization(.never)
                    }
                    // A flat number: creatures made here don't roll hit dice.
                    LabeledField("Hit points") {
                        TextField("Hit points", text: number($draft.hitPoints), prompt: Text("10"))
                            .keyboardType(.numberPad)
                            .accessibilityIdentifier("creatureEditor.hp")
                    }
                    LabeledField("Speed") {
                        TextField("Speed", text: $draft.speed, prompt: Text("30 ft., fly 60 ft."))
                            .textInputAutocapitalization(.never)
                            .accessibilityIdentifier("creatureEditor.speed")
                    }
                }

                ThemedSection("Ability scores") {
                    ForEach(Ability.allCases) { ability in
                        Stepper("\(ability.name): \(draft.abilityText(ability))", value: $draft.abilities[ability], in: 1...30)
                            .accessibilityIdentifier("creatureEditor.\(ability.rawValue)")
                    }
                }

                ThemedSection("Challenge") {
                    Picker("Challenge rating", selection: $draft.challengeRating) {
                        ForEach(ChallengeRating.all, id: \.self) { rating in
                            Text("\(ChallengeRating.text(rating)) (\(ChallengeRating.experience(rating).formatted()) XP)").tag(rating)
                        }
                    }
                    .accessibilityIdentifier("creatureEditor.cr")
                    LabeledContent("Proficiency bonus", value: AbilityScores.signed(draft.proficiencyBonus))
                }

                ThemedSection("Details") {
                    LabeledField("Saving throws", stacked: true) {
                        TextField("Saving throws", text: optionalText($draft.savingThrows), prompt: Text("Dex +5, Wis +3"), axis: .vertical)
                    }
                    LabeledField("Skills", stacked: true) {
                        TextField("Skills", text: optionalText($draft.skills), prompt: Text("Stealth +6"), axis: .vertical)
                    }
                    LabeledField("Damage vulnerabilities", stacked: true) {
                        TextField("Damage vulnerabilities", text: optionalText($draft.damageVulnerabilities), prompt: Text("None"), axis: .vertical)
                    }
                    LabeledField("Damage resistances", stacked: true) {
                        TextField("Damage resistances", text: optionalText($draft.damageResistances), prompt: Text("None"), axis: .vertical)
                    }
                    LabeledField("Damage immunities", stacked: true) {
                        TextField("Damage immunities", text: optionalText($draft.damageImmunities), prompt: Text("None"), axis: .vertical)
                    }
                    LabeledField("Condition immunities", stacked: true) {
                        TextField("Condition immunities", text: optionalText($draft.conditionImmunities), prompt: Text("None"), axis: .vertical)
                    }
                    LabeledField("Senses", stacked: true) {
                        TextField("Senses", text: $draft.senses, prompt: Text("darkvision 60 ft., passive Perception 10"), axis: .vertical)
                    }
                    LabeledField("Languages", stacked: true) {
                        TextField("Languages", text: $draft.languages, prompt: Text("Common, Goblin"), axis: .vertical)
                    }
                }

                FeatureListEditor(title: "Traits", noun: "trait", features: $draft.traits, idPrefix: "traits")
                FeatureListEditor(title: "Actions", noun: "action", features: $draft.actions, idPrefix: "actions")
                FeatureListEditor(title: "Reactions", noun: "reaction", features: $draft.reactions, idPrefix: "reactions")
                FeatureListEditor(title: "Legendary actions", noun: "legendary action", features: $draft.legendaryActions, idPrefix: "legendary")

                ThemedSection("Picture") {
                    PictureField(picture: $draft.picture, systemImage: draft.type.systemImage, identifier: "creatureEditor")
                }

                ThemedSection("Description") {
                    TextEditor(text: optionalText($draft.description))
                        .frame(minHeight: 100)
                        .accessibilityIdentifier("creatureEditor.description")
                }

                if canReset {
                    ThemedSection {
                        Button("Reset to SRD stats", role: .destructive) { confirmingRemove = true }
                            .accessibilityIdentifier("creatureEditor.reset")
                    }
                } else if canDelete {
                    ThemedSection {
                        Button("Delete creature", role: .destructive) { confirmingRemove = true }
                            .accessibilityIdentifier("creatureEditor.delete")
                    }
                }
            }
            .navigationTitle(title)
            .parchmentScreen()
            .navigationBarTitleDisplayMode(.inline)
            .disabled(isSaving)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                        .accessibilityIdentifier("creatureEditor.cancel")
                }
                ToolbarItem(placement: .pinnedConfirmation) {
                    Button(isNew ? "Add" : "Save", systemImage: isNew ? "plus" : "checkmark") { save() }
                        .accessibilityIdentifier("creatureEditor.save")
                }
            }
            .themedDialog(isPresented: $confirmingRemove) {
                ThemedDialog(title: canDelete ? "Delete this creature?" : "Reset this creature?",
                             message: canDelete
                                ? "\(draft.name) will be removed from the library for everyone."
                                : "Your edits to \(draft.name) will be removed for everyone.",
                             systemImage: canDelete ? "trash" : "arrow.counterclockwise",
                             buttons: [DialogButton(title: canDelete ? "Delete creature" : "Reset to SRD stats",
                                                    role: .destructive, identifier: "creatureEditor.confirmRemove") {
                                 remove(deleting: canDelete)
                             }])
            }
        }
        // A centred sheet on big displays, not one stretched across.
        .centredSheet()
    }

    private var title: String {
        if isNew { return "New creature" }
        return "Edit \(draft.name.isEmpty ? "creature" : draft.name)"
    }

    private func save() {
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                try await model.creatureLibrary.save(draft)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func remove(deleting: Bool) {
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                try await model.creatureLibrary.remove(id: draft.id)
                dismiss()
                if deleting { onDelete() }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    /// Edits a whole number as text, keeping the old value while the field is blank or not a number.
    private func number(_ value: Binding<Int>) -> Binding<String> {
        Binding(
            get: { String(value.wrappedValue) },
            set: { if let number = Int($0.trimmingCharacters(in: .whitespaces)) { value.wrappedValue = number } }
        )
    }
}

/// Add, edit and remove the named entries of one part of a stat block (traits, actions...).
private struct FeatureListEditor: View {
    let title: String
    let noun: String
    @Binding var features: [CreatureFeature]
    let idPrefix: String

    var body: some View {
        ThemedSection {
            ForEach(features.indices, id: \.self) { index in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        TextField("Name", text: field(index, \.name))
                            .font(.serifBold(.body))
                            .accessibilityIdentifier("creatureEditor.\(idPrefix).\(index).name")
                        Button(role: .destructive) {
                            features.remove(at: index)
                        } label: {
                            Image(systemName: "minus.circle.fill")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Remove \(noun)")
                        .accessibilityIdentifier("creatureEditor.\(idPrefix).\(index).remove")
                    }
                    TextField("What it does", text: field(index, \.description), axis: .vertical)
                        .lineLimit(2...8)
                        .accessibilityIdentifier("creatureEditor.\(idPrefix).\(index).description")
                }
            }
            Button {
                features.append(CreatureFeature(name: "", description: ""))
            } label: {
                Label("Add \(noun)", systemImage: "plus.circle")
            }
            .buttonStyle(.borderless)
            .contentShape(Rectangle())
            .accessibilityIdentifier("creatureEditor.\(idPrefix).add")
        } header: {
            Text(title)
        }
    }

    /// A binding that stays safe while a row is being removed.
    private func field(_ index: Int, _ keyPath: WritableKeyPath<CreatureFeature, String>) -> Binding<String> {
        Binding(
            get: { features.indices.contains(index) ? features[index][keyPath: keyPath] : "" },
            set: { if features.indices.contains(index) { features[index][keyPath: keyPath] = $0 } }
        )
    }
}

/// A form row that always shows what the field is, even once it has a value in it.
/// Short values sit on the right of the label; longer text (`stacked`) goes underneath it.
private struct LabeledField<Field: View>: View {
    let label: String
    var stacked = false
    @ViewBuilder let field: () -> Field

    init(_ label: String, stacked: Bool = false, @ViewBuilder field: @escaping () -> Field) {
        self.label = label
        self.stacked = stacked
        self.field = field
    }

    var body: some View {
        if stacked {
            VStack(alignment: .leading, spacing: 4) {
                Text(label)
                    .font(.serif(.footnote))
                    .foregroundStyle(Theme.inkSoft)
                field()
            }
        } else {
            LabeledContent(label) {
                field()
                    .multilineTextAlignment(.trailing)
            }
        }
    }
}

/// Edits optional text: blank clears it.
private func optionalText(_ value: Binding<String?>) -> Binding<String> {
    Binding(
        get: { value.wrappedValue ?? "" },
        set: { value.wrappedValue = $0.isEmpty ? nil : $0 }
    )
}
