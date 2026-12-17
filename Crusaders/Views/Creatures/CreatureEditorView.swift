import SwiftUI
import CrusadersKit

/// Creator-only form for adding a new creature or changing any part of an existing one's stat block.
struct CreatureEditorView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Creature
    /// The creature as it was opened, so actions the creator didn't touch are saved as they were.
    private let original: Creature
    @State private var errorMessage: String?
    @State private var isSaving = false
    @State private var confirmingRemove = false
    @State private var isNamingCategory = false
    /// The part of the stat block whose "List" picker is open.
    @State private var pickingFrom: CreatureFeatureKind?
    private let isNew: Bool
    /// Called after the creator deletes their own creature, so the detail screen can close too.
    private let onDelete: () -> Void

    init(creature: Creature, isNew: Bool, onDelete: @escaping () -> Void = {}) {
        // Built-in actions are only text: fill in their numbers so they show as buttons to set up.
        _draft = State(initialValue: creature.withActionNumbersFilledIn())
        original = creature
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

                ThemedSection {
                    ForEach(Ability.allCases) { ability in
                        abilityRow(ability)
                    }
                } header: {
                    Text("Ability scores")
                } footer: {
                    Text("Tick the box by an ability the creature is proficient in for saving throws. Its saves are worked out for you: the ability modifier, plus its proficiency bonus when ticked.")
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
                    if draft.isCustom && draft.mount == nil && !draft.isNPC {
                        Picker("Category", selection: categorySelection(catalog)) {
                            Text("None").tag("")
                            ForEach(categoryChoices(catalog), id: \.self) { Text($0).tag($0) }
                            Text("New category…").tag(Self.newCategoryTag)
                        }
                        .accessibilityIdentifier("creatureEditor.category")
                    }
                    Stepper("Initiative modifier: \(AbilityScores.signed(draft.initiativeBonus))",
                            value: Binding(get: { draft.initiativeBonus }, set: { draft.initiativeModifier = $0 }),
                            in: -10...20)
                        .accessibilityIdentifier("creatureEditor.initiative")
                    if draft.initiativeModifier == nil {
                        Text("Added to its initiative roll in battles. It follows the Dexterity modifier until you change it.")
                            .font(.serif(.caption))
                            .foregroundStyle(Theme.inkSoft)
                    } else {
                        Button("Reset to Dexterity (\(AbilityScores.signed(draft.abilities.modifier(.dex))))") {
                            draft.initiativeModifier = nil
                        }
                        .buttonStyle(.borderless)
                        .font(.serif(.subheadline))
                        .accessibilityIdentifier("creatureEditor.initiativeReset")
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

                FeatureListEditor(title: "Traits", noun: "trait", features: $draft.traits, idPrefix: "traits",
                                  onList: { pickingFrom = .trait }, showsUses: true)
                ActionListEditor(actions: $draft.actions, creature: draft, onList: { pickingFrom = .action },
                                 showsUses: true)
                FeatureListEditor(title: "Bonus actions", noun: "bonus action", features: $draft.bonusActionList,
                                  idPrefix: "bonusActions", onList: { pickingFrom = .bonusAction }, showsUses: true)
                FeatureListEditor(title: "Reactions", noun: "reaction", features: $draft.reactions, idPrefix: "reactions",
                                  onList: { pickingFrom = .reaction }, showsUses: true)
                FeatureListEditor(title: "Legendary actions", noun: "legendary action", features: $draft.legendaryActions, idPrefix: "legendary")

                ThemedSection("Picture") {
                    PictureField(picture: $draft.picture, systemImage: draft.type.systemImage, identifier: "creatureEditor")
                }

                ThemedSection("Description") {
                    TextEditor(text: optionalText($draft.description))
                        .frame(minHeight: 100)
                        .accessibilityIdentifier("creatureEditor.description")
                }

                if draft.isCustom {
                    npcSection
                    mountSection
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
            // Attacks that use an ability follow its modifier and the proficiency bonus.
            .onChange(of: draft.abilities) { draft = draft.withComputedAttackBonuses() }
            .onChange(of: draft.challengeRating) { draft = draft.withComputedAttackBonuses() }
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
            .sheet(isPresented: $isNamingCategory) {
                NameEntrySheet(title: "New category", placeholder: "e.g. Dinosaurs or NPC ally", confirmTitle: "Use") { name in
                    // Saved to the library's category list along with the creature.
                    draft.category = try CreatureCategories.validated(name, existing: catalog.categories)
                }
                .dialogHost()
            }
            .sheet(item: $pickingFrom) { kind in
                SavedFeaturePickerSheet(kind: kind, features: catalog.savedFeatures(kind), creature: $draft)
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

    /// An ability score with its saving throw proficiency box on the left and the save it makes underneath.
    private func abilityRow(_ ability: Ability) -> some View {
        let proficient = draft.isProficientInSave(ability)
        return HStack(spacing: 12) {
            Button {
                draft.setSaveProficiency(ability, !proficient)
            } label: {
                Image(systemName: proficient ? "checkmark.square.fill" : "square")
                    .font(.title2)
                    .foregroundStyle(Theme.crimson)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("\(ability.name) saving throw proficiency")
            .accessibilityValue(proficient ? "Proficient" : "Not proficient")
            .accessibilityIdentifier("creatureEditor.saveProficiency.\(ability.rawValue)")
            Stepper(value: $draft.abilities[ability], in: 1...30) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(ability.name): \(draft.abilityText(ability))")
                    Text("Save \(AbilityScores.signed(draft.savingThrowBonus(ability)))\(proficient ? " (proficient)" : "")")
                        .font(.serif(.caption))
                        .foregroundStyle(Theme.inkSoft)
                        .accessibilityIdentifier("creatureEditor.save.\(ability.rawValue)")
                }
            }
            .accessibilityIdentifier("creatureEditor.\(ability.rawValue)")
        }
    }

    /// Picker tag for "New category…", which asks for a name instead of picking one.
    private static let newCategoryTag = "\u{1}new-category"

    /// The library's categories, plus a new one typed in this form that isn't saved yet.
    private func categoryChoices(_ catalog: CreatureCatalog) -> [String] {
        guard let category = draft.category, catalog.category(named: category) == nil else { return catalog.categories }
        return CreatureCategories.sorted(catalog.categories + [category])
    }

    private func categorySelection(_ catalog: CreatureCatalog) -> Binding<String> {
        Binding(
            get: { draft.category.map { catalog.category(named: $0) ?? $0 } ?? "" },
            set: { tag in
                if tag == Self.newCategoryTag {
                    isNamingCategory = true
                } else {
                    draft.category = tag.isEmpty ? nil : tag
                }
            }
        )
    }

    /// Whether it's an NPC: listed under NPCs in Library > Custom creatures, and offered first when the DM adds
    /// allies to a fight or NPCs to the Narrative page.
    private var npcSection: some View {
        ThemedSection {
            Toggle("It's an NPC", isOn: Binding(get: { draft.isNPC },
                                                set: { on in
                                                    draft.isNPC = on
                                                    if on { draft.mount = nil }
                                                }))
                .accessibilityIdentifier("creatureEditor.isNPC")
        } header: {
            Text("NPC")
        } footer: {
            Text("NPCs have their own section in Custom creatures. The DM can bring them into a fight on the players' side or against them.")
        }
    }

    /// A mount's levels: the max level and the XP each level after 1 needs. Off for ordinary creatures.
    @ViewBuilder
    private var mountSection: some View {
        ThemedSection {
            Toggle("It's a mount", isOn: Binding(get: { draft.mount != nil },
                                                 set: { on in
                                                     draft.mount = on ? (draft.mount ?? .default) : nil
                                                     if on { draft.isNPC = false }
                                                 }))
                .accessibilityIdentifier("creatureEditor.isMount")
            if let progression = draft.mount {
                Stepper("Max level: \(progression.maxLevel)",
                        value: Binding(get: { progression.maxLevel },
                                       set: { draft.mount = (draft.mount ?? progression).withMaxLevel($0) }),
                        in: MountProgression.levelRange)
                    .accessibilityIdentifier("creatureEditor.mountMaxLevel")
                ForEach(Array(progression.milestones.indices), id: \.self) { index in
                    LabeledField("Level \(index + 2) at XP") {
                        TextField("XP", text: number(milestone(index)), prompt: Text("\(Experience.thresholds[index + 1])"))
                            .keyboardType(.numberPad)
                            .accessibilityIdentifier("creatureEditor.milestone.\(index + 2)")
                    }
                }
            }
        } header: {
            Text("Mount")
        } footer: {
            Text(draft.mount == nil
                 ? "Turn on to give the group this creature as a mount that levels up with XP."
                 : "The DM adds XP to the mount in a campaign and its gauge fills toward each level. The milestones start from the character XP table; change any of them.")
        }
    }

    private func milestone(_ index: Int) -> Binding<Int> {
        Binding(
            get: { draft.mount?.milestones[safe: index] ?? 0 },
            set: { value in
                guard var progression = draft.mount, progression.milestones.indices.contains(index) else { return }
                progression.milestones[index] = value
                draft.mount = progression
            }
        )
    }

    private var title: String {
        if isNew && draft.mount != nil { return "New mount" }
        if isNew && draft.isNPC { return "New NPC" }
        if isNew { return "New creature" }
        return "Edit \(draft.name.isEmpty ? "creature" : draft.name)"
    }

    private func save() {
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                try await model.creatureLibrary.save(draft.droppingUntouchedActionNumbers(original: original))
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
    /// Opens the picker of ones already written. Nil keeps a single Add button (legendary actions).
    var onList: (() -> Void)? = nil
    /// Shows the Limited uses switch under each one.
    var showsUses = false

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
                    if showsUses {
                        UsesEditor(feature: featureBinding(index), identifier: "creatureEditor.\(idPrefix).\(index).uses")
                    }
                }
            }
            if let onList {
                AddFeatureRow(noun: noun, idPrefix: idPrefix, onNew: {
                    features.append(CreatureFeature(name: "", description: ""))
                }, onList: onList)
            } else {
                Button {
                    features.append(CreatureFeature(name: "", description: ""))
                } label: {
                    Label("Add \(noun)", systemImage: "plus.circle")
                }
                .buttonStyle(.borderless)
                .contentShape(Rectangle())
                .accessibilityIdentifier("creatureEditor.\(idPrefix).add")
            }
        } header: {
            Text(title)
        }
    }

    private func featureBinding(_ index: Int) -> Binding<CreatureFeature> {
        Binding(
            get: { features.indices.contains(index) ? features[index] : CreatureFeature(name: "", description: "") },
            set: { if features.indices.contains(index) { features[index] = $0 } }
        )
    }

    /// A binding that stays safe while a row is being removed.
    private func field(_ index: Int, _ keyPath: WritableKeyPath<CreatureFeature, String>) -> Binding<String> {
        Binding(
            get: { features.indices.contains(index) ? features[index][keyPath: keyPath] : "" },
            set: { if features.indices.contains(index) { features[index][keyPath: keyPath] = $0 } }
        )
    }
}

/// The creature's actions, each set up as a button: an attack, a saving throw, a multiattack, or other (text
/// only). The stat block text is written from the numbers until the creator writes their own.
private struct ActionListEditor: View {
    @Binding var actions: [CreatureFeature]
    /// The creature being edited, for attacks whose to-hit comes from an ability.
    let creature: Creature
    /// Opens the picker of actions already written on the creator's creatures.
    let onList: () -> Void
    /// Shows the Limited uses switch under each one.
    var showsUses = false

    var body: some View {
        ThemedSection {
            ForEach(actions.indices, id: \.self) { index in
                ActionRowEditor(actions: $actions, index: index, creature: creature, showsUses: showsUses)
            }
            AddFeatureRow(noun: "action", idPrefix: "actions", onNew: {
                var starter = CreatureActionRoll.starter(.attack)
                starter.attackBonus = creature.attackBonus(using: .str)
                actions.append(CreatureFeature(name: "", description: "").withRoll(starter))
            }, onList: onList)
        } header: {
            Text("Actions")
        } footer: {
            Text("Attacks and saving throws become buttons that roll in battles. A multiattack rolls several of them in one go. List picks one you've written on another creature or mount.")
        }
    }
}

/// One action in the creature form.
private struct ActionRowEditor: View {
    @Binding var actions: [CreatureFeature]
    let index: Int
    let creature: Creature
    var showsUses = false

    private var id: String { "creatureEditor.actions.\(index)" }

    private var action: CreatureFeature {
        actions.indices.contains(index) ? actions[index] : CreatureFeature(name: "", description: "")
    }

    private var roll: CreatureActionRoll { action.roll ?? .starter(.other) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("Name", text: nameBinding, prompt: Text("Scimitar"))
                    .font(.serifBold(.body))
                    .accessibilityIdentifier("\(id).name")
                Button(role: .destructive) {
                    if actions.indices.contains(index) { actions.remove(at: index) }
                } label: {
                    Image(systemName: "minus.circle.fill")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Remove action")
                .accessibilityIdentifier("\(id).remove")
            }
            Picker("Kind", selection: kindBinding) {
                ForEach(CreatureActionKind.allCases) { Text($0.title).tag($0) }
            }
            .accessibilityIdentifier("\(id).kind")
            if showsUses {
                UsesEditor(feature: Binding(get: { action }, set: { value in update { $0 = value } }),
                           identifier: "\(id).uses")
            }

            switch roll.kind {
            case .attack: attackFields
            case .savingThrow: saveFields
            case .multiattack: multiattackFields
            case .other: EmptyView()
            }

            if roll.kind == .attack {
                attackLineAndEffect
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text(roll.kind == .other ? "What it does" : "Stat block text")
                        .font(.serif(.footnote))
                        .foregroundStyle(Theme.inkSoft)
                    TextField("What it does", text: descriptionBinding, axis: .vertical)
                        .lineLimit(2...8)
                        .accessibilityIdentifier("\(id).description")
                    if !action.textMatchesNumbers {
                        Button("Rewrite the text from the numbers") {
                            update { $0 = $0.rewritingText() }
                        }
                        .buttonStyle(.borderless)
                        .font(.serif(.caption))
                        .accessibilityIdentifier("\(id).rewrite")
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: Fields for each kind

    /// The line the attack's numbers make (always shown on the sheet) and its own box for what a hit does after.
    @ViewBuilder
    private var attackLineAndEffect: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Stat block line")
                .font(.serif(.footnote))
                .foregroundStyle(Theme.inkSoft)
            Text(roll.statBlockText)
                .font(.serif(.subheadline))
                .accessibilityIdentifier("\(id).line")
        }
        VStack(alignment: .leading, spacing: 4) {
            Text("On hit effect")
                .font(.serif(.footnote))
                .foregroundStyle(Theme.inkSoft)
            TextField("On hit effect", text: field(\.onHit),
                      prompt: Text("e.g. The target must succeed on a DC 15 Constitution saving throw or bleed…"),
                      axis: .vertical)
                .lineLimit(2...8)
                .accessibilityIdentifier("\(id).onHit")
            Text("Optional. Shown under the attack line and with its rolls.")
                .font(.serif(.caption))
                .foregroundStyle(Theme.inkSoft)
        }
        hitEffectFields
    }

    // MARK: Venom and bleed

    /// None, Venom or Bleed, and the numbers the app needs to apply it on a hit.
    @ViewBuilder
    private var hitEffectFields: some View {
        Picker("Automatic effect", selection: hitEffectKindBinding) {
            Text("None").tag(HitEffectKind?.none)
            ForEach(HitEffectKind.allCases) { Text($0.title).tag(HitEffectKind?.some($0)) }
        }
        .accessibilityIdentifier("\(id).hitEffect")
        if let effect = roll.hitEffect {
            Toggle("Saving throw to resist", isOn: Binding(get: { effect.saveDC != nil }, set: { on in
                updateEffect { $0.saveDC = on ? ($0.saveDC ?? 12) : nil }
            }))
            .accessibilityIdentifier("\(id).hitEffect.hasSave")
            if let dc = effect.saveDC {
                Stepper("Save DC: \(dc)", value: effectField(\.saveDC, default: 12), in: HitEffect.saveDCRange)
                    .accessibilityIdentifier("\(id).hitEffect.dc")
                Picker("Save", selection: effectField(\.saveAbility)) {
                    ForEach(Ability.allCases) { Text($0.name).tag($0) }
                }
                .accessibilityIdentifier("\(id).hitEffect.ability")
            }
            textRow(effect.kind == .bleed ? "Damage each turn" : "Damage", effectField(\.damage),
                    prompt: effect.kind == .bleed ? "1d4" : "2d8", identifier: "hitEffect.damage")
            if !effect.damageIsReadable {
                Text("Write damage as dice, such as 1d4 or 2d8.")
                    .font(.serif(.caption))
                    .foregroundStyle(Theme.crimson)
            }
            damageTypePicker("Its damage type", effectField(\.damageType), identifier: "hitEffect.damageType")
            switch effect.kind {
            case .venom:
                if effect.saveDC != nil {
                    Toggle("Half damage on a successful save", isOn: effectField(\.halfOnSave))
                        .accessibilityIdentifier("\(id).hitEffect.half")
                }
                Stepper(effect.poisonedRounds == 0 ? "Poisoned: no" : "Poisoned for \(effect.poisonedRounds) rounds",
                        value: effectField(\.poisonedRounds), in: 0...HitEffect.roundsRange.upperBound)
                    .accessibilityIdentifier("\(id).hitEffect.poisoned")
            case .bleed:
                Toggle("Stops after some turns", isOn: Binding(get: { effect.turns != nil }, set: { on in
                    updateEffect { $0.turns = on ? ($0.turns ?? 3) : nil }
                }))
                .accessibilityIdentifier("\(id).hitEffect.hasTurns")
                if let turns = effect.turns {
                    Stepper("Bleeds for \(turns) turn\(turns == 1 ? "" : "s")", value: effectField(\.turns, default: 3),
                            in: HitEffect.roundsRange)
                        .accessibilityIdentifier("\(id).hitEffect.turns")
                }
                Toggle("Healing stops it", isOn: effectField(\.endsOnHealing))
                    .accessibilityIdentifier("\(id).hitEffect.endsOnHealing")
            }
            Text(effect.summary)
                .font(.serifItalic(.caption))
                .foregroundStyle(Theme.inkSoft)
                .accessibilityIdentifier("\(id).hitEffect.summary")
            Text("In a fight, press Hit under this attack to apply it to whoever it hit.")
                .font(.serif(.caption))
                .foregroundStyle(Theme.inkSoft)
        }
    }

    private var hitEffectKindBinding: Binding<HitEffectKind?> {
        Binding(get: { roll.hitEffect?.kind }, set: { kind in
            update { feature in
                var changed = feature.roll ?? .starter(.attack)
                if let kind {
                    if changed.hitEffect?.kind != kind {
                        var effect = HitEffect.starter(kind)
                        // A creature's own DC: 8 + proficiency bonus + Constitution modifier.
                        effect.saveDC = 8 + creature.proficiencyBonus + creature.abilities.modifier(.con)
                        changed.hitEffect = effect
                    }
                } else {
                    changed.hitEffect = nil
                }
                feature = feature.withRoll(changed)
            }
        })
    }

    private func updateEffect(_ change: (inout HitEffect) -> Void) {
        update { feature in
            guard var changed = feature.roll, var effect = changed.hitEffect else { return }
            change(&effect)
            changed.hitEffect = effect
            feature = feature.withRoll(changed)
        }
    }

    private func effectField<Value>(_ keyPath: WritableKeyPath<HitEffect, Value>) -> Binding<Value> {
        Binding(get: { (roll.hitEffect ?? .starter(.venom))[keyPath: keyPath] },
                set: { value in updateEffect { $0[keyPath: keyPath] = value } })
    }

    /// For an optional number shown only while it's set (the stepper never makes it nil).
    private func effectField(_ keyPath: WritableKeyPath<HitEffect, Int?>, default value: Int) -> Binding<Int> {
        Binding(get: { (roll.hitEffect ?? .starter(.venom))[keyPath: keyPath] ?? value },
                set: { newValue in updateEffect { $0[keyPath: keyPath] = newValue } })
    }

    @ViewBuilder
    private var attackFields: some View {
        Picker("Uses", selection: abilityBinding) {
            ForEach(Ability.allCases) { ability in
                Text("\(ability.name) (\(AbilityScores.signed(creature.abilities.modifier(ability))))").tag(Ability?.some(ability))
            }
            Text("Set the number by hand").tag(Ability?.none)
        }
        .accessibilityIdentifier("\(id).ability")
        if let ability = roll.attackAbility {
            VStack(alignment: .leading, spacing: 2) {
                Text("To hit: \(AbilityScores.signed(roll.attackBonus))")
                    .accessibilityIdentifier("\(id).toHit")
                Text("\(ability.shortName) \(AbilityScores.signed(creature.abilities.modifier(ability))) + proficiency \(AbilityScores.signed(creature.proficiencyBonus))")
                    .font(.serif(.caption))
                    .foregroundStyle(Theme.inkSoft)
            }
        } else {
            Stepper("To hit: \(AbilityScores.signed(roll.attackBonus))", value: field(\.attackBonus), in: -5...30)
                .accessibilityIdentifier("\(id).toHit")
        }
        Picker("Melee or ranged", selection: field(\.reach)) {
            ForEach(AttackReach.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("\(id).reach")
        textRow(roll.reach == .melee ? "Reach" : "Range", field(\.distance),
                prompt: roll.reach == .melee ? "5 ft." : "80/320 ft.", identifier: "distance")
        textRow("Min range", field(\.minimumDistance), prompt: "10 ft. (optional)", identifier: "minimumDistance")
        textRow("Target", field(\.target), prompt: "one target", identifier: "target")
        damageFields
        textRow("Extra damage", field(\.extraDamage), prompt: "2d6 (optional)", identifier: "extraDamage")
        if !roll.extraDamage.trimmingCharacters(in: .whitespaces).isEmpty {
            damageTypePicker("Extra damage type", field(\.extraDamageType), identifier: "extraDamageType")
        }
    }

    @ViewBuilder
    private var saveFields: some View {
        Stepper("Save DC: \(roll.saveDC)", value: field(\.saveDC), in: 1...30)
            .accessibilityIdentifier("\(id).dc")
        Picker("Saving throw", selection: field(\.saveAbility)) {
            ForEach(Ability.allCases) { Text($0.name).tag($0) }
        }
        .accessibilityIdentifier("\(id).ability")
        damageFields
        Toggle("Half damage on a successful save", isOn: field(\.halfOnSave))
            .accessibilityIdentifier("\(id).half")
    }

    @ViewBuilder
    private var damageFields: some View {
        textRow("Damage", field(\.damage), prompt: "1d6 + 2", identifier: "damage")
        if !roll.damageIsReadable {
            Text("Write damage as dice, such as 1d6 + 2 or 2d8.")
                .font(.serif(.caption))
                .foregroundStyle(Theme.crimson)
        }
        damageTypePicker("Damage type", field(\.damageType), identifier: "damageType")
    }

    /// A drop-down of the 13 5e damage types. A type written by hand before the drop-down stays as its own
    /// choice until another is picked, so saved creatures read the same.
    private func damageTypePicker(_ label: String, _ text: Binding<String>, identifier: String) -> some View {
        let selection = Binding<String>(get: { DamageTypeChoice.selection(for: text.wrappedValue) },
                                        set: { text.wrappedValue = $0 })
        let written = DamageTypeChoice.handWritten(text.wrappedValue)
        return Picker(label, selection: selection) {
            Text(DamageTypeChoice.title(for: "")).tag("")
            ForEach(DamageTypeChoice.all) { type in
                Text(type.title).tag(type.rawValue)
            }
            if let written {
                Text(DamageTypeChoice.title(for: written)).tag(written)
            }
        }
        .pickerStyle(.menu)
        .accessibilityIdentifier("\(id).\(identifier)")
    }

    /// A count for each of the creature's other attacks.
    @ViewBuilder
    private var multiattackFields: some View {
        let choices = actions.enumerated()
            .filter { $0.offset != index && !$0.element.name.trimmingCharacters(in: .whitespaces).isEmpty }
            .filter { [CreatureActionKind.attack, .savingThrow].contains($0.element.roll?.kind ?? .other) }
            .map(\.element.name)
        if choices.isEmpty {
            Text("Add the attacks it can make first, then pick how many times it uses each.")
                .font(.serif(.caption))
                .foregroundStyle(Theme.inkSoft)
        }
        ForEach(choices, id: \.self) { name in
            let count = roll.steps.first { $0.actionName == name }?.count ?? 0
            Stepper("\(name) × \(count)", value: stepCount(name), in: 0...10)
                .accessibilityIdentifier("\(id).uses.\(name)")
        }
    }

    private func textRow(_ label: String, _ text: Binding<String>, prompt: String, identifier: String) -> some View {
        LabeledContent(label) {
            TextField(label, text: text, prompt: Text(prompt))
                .multilineTextAlignment(.trailing)
                .textInputAutocapitalization(.never)
                .accessibilityIdentifier("\(id).\(identifier)")
        }
    }

    // MARK: Bindings

    /// Changes the action safely while a row is being removed.
    private func update(_ change: (inout CreatureFeature) -> Void) {
        guard actions.indices.contains(index) else { return }
        change(&actions[index])
    }

    private var nameBinding: Binding<String> {
        Binding(get: { action.name }, set: { value in
            // Keep multiattacks pointing at this action when it's renamed.
            let old = action.name
            update { $0.name = value }
            guard !old.isEmpty, old != value else { return }
            for other in actions.indices where other != index {
                guard var otherRoll = actions[other].roll, otherRoll.kind == .multiattack else { continue }
                for step in otherRoll.steps.indices where otherRoll.steps[step].actionName == old {
                    otherRoll.steps[step].actionName = value
                }
                actions[other] = actions[other].withRoll(otherRoll)
            }
        })
    }

    /// Picking an ability works the to-hit out from it; "by hand" keeps the number for the stepper.
    private var abilityBinding: Binding<Ability?> {
        Binding(get: { roll.attackAbility }, set: { ability in
            update { feature in
                var changed = feature.roll ?? .starter(.attack)
                changed.attackAbility = ability
                if let ability { changed.attackBonus = creature.attackBonus(using: ability) }
                feature = feature.withRoll(changed)
            }
        })
    }

    private var descriptionBinding: Binding<String> {
        Binding(get: { action.description }, set: { value in update { $0.description = value } })
    }

    private var kindBinding: Binding<CreatureActionKind> {
        Binding(get: { roll.kind }, set: { kind in
            update { feature in
                let starter = CreatureActionRoll.starter(kind)
                var changed = feature.roll ?? starter
                changed.kind = kind
                if kind == .attack || kind == .savingThrow, changed.damage.trimmingCharacters(in: .whitespaces).isEmpty {
                    changed.damage = starter.damage
                    changed.damageType = starter.damageType
                }
                if kind == .attack, feature.roll?.kind != .attack {
                    changed.attackAbility = changed.attackAbility ?? creature.abilityMatching(attackBonus: changed.attackBonus) ?? .str
                    if let ability = changed.attackAbility { changed.attackBonus = creature.attackBonus(using: ability) }
                }
                feature = feature.withRoll(changed)
            }
        })
    }

    private func field<Value>(_ keyPath: WritableKeyPath<CreatureActionRoll, Value>) -> Binding<Value> {
        Binding(get: { roll[keyPath: keyPath] }, set: { value in
            update { feature in
                var changed = feature.roll ?? .starter(.other)
                changed[keyPath: keyPath] = value
                feature = feature.withRoll(changed)
            }
        })
    }

    private func stepCount(_ name: String) -> Binding<Int> {
        Binding(get: { roll.steps.first { $0.actionName == name }?.count ?? 0 }, set: { count in
            update { feature in
                var changed = feature.roll ?? .starter(.multiattack)
                if let step = changed.steps.firstIndex(where: { $0.actionName == name }) {
                    changed.steps[step].count = count
                } else {
                    changed.steps.append(MultiattackStep(actionName: name, count: count))
                }
                changed.steps.removeAll { $0.count <= 0 }
                feature = feature.withRoll(changed)
            }
        })
    }
}

/// Uses per long rest for a mount's trait or action: "No limit", or 1 to 20.
/// The Limited uses switch for a trait or action, and once it's on: the most uses, and how many a short rest and a
/// long rest each give back, e.g. 3 uses, 1 back on a short rest, all 3 on a long rest.
private struct UsesEditor: View {
    @Binding var feature: CreatureFeature
    let identifier: String

    var body: some View {
        let limit = feature.limitedUses
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Limited uses", isOn: Binding(
                get: { limit != nil },
                set: { feature = feature.withUses($0 ? 1 : nil) }
            ))
            .font(.serif(.subheadline))
            .accessibilityIdentifier("\(identifier).limited")
            if let limit {
                Stepper(value: Binding(get: { limit }, set: { setUses($0) }), in: CreatureFeature.usesRange) {
                    Text("Uses: \(limit)").font(.serif(.subheadline))
                }
                .accessibilityIdentifier("\(identifier).count")
                regainStepper(.shortRest, limit: limit)
                regainStepper(.longRest, limit: limit)
                if let text = feature.usesText {
                    Text("Shows as \(text)").font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
                        .accessibilityIdentifier("\(identifier).text")
                }
            }
        }
    }

    private func regainStepper(_ rest: UsesReset, limit: Int) -> some View {
        let value = feature.regain(on: rest)
        return Stepper(value: Binding(get: { value }, set: { setRegain($0, on: rest) }), in: 0...limit) {
            Text("\(rest.title) gives back: \(value == limit ? "all (\(limit))" : "\(value)")")
                .font(.serif(.subheadline))
        }
        .accessibilityIdentifier("\(identifier).\(rest == .shortRest ? "short" : "long")")
    }

    /// A new limit keeps a long rest giving back all of them if it did before.
    private func setUses(_ uses: Int) {
        let short = feature.regain(on: .shortRest)
        let long = feature.longRestRegain == nil ? uses : feature.regain(on: .longRest)
        feature = feature.withUses(uses, shortRestRegain: short, longRestRegain: long)
    }

    private func setRegain(_ value: Int, on rest: UsesReset) {
        let short = rest == .shortRest ? value : feature.regain(on: .shortRest)
        let long = rest == .longRest ? value : feature.regain(on: .longRest)
        feature = feature.withUses(feature.limitedUses, shortRestRegain: short, longRestRegain: long)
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
private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}

private func optionalText(_ value: Binding<String?>) -> Binding<String> {
    Binding(
        get: { value.wrappedValue ?? "" },
        set: { value.wrappedValue = $0.isEmpty ? nil : $0 }
    )
}
