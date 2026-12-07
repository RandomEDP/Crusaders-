import SwiftUI
import CrusadersKit

/// Sheet sections every character has: background and alignment, languages, proficiencies and feats,
/// limited uses to tick off, and a link to the character's lore.
struct CharacterDetailsSections: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dialogs) private var dialogs
    let character: PlayerCharacter
    /// The campaign whose party chat gets ability rolls.
    var campaignCode: String? = nil
    /// Show the rest buttons even with no limited uses, so spell slots can come back.
    var hasSpellSlots = false
    var outcome: Binding<ActionOutcome?>? = nil
    var actionError: Binding<String?>? = nil
    @State private var isEditing = false

    var body: some View {
        ThemedSection("Background, languages and feats") {
            row("Background", character.background)
            row("Alignment", character.alignment)
            row("Languages", character.languages.joined(separator: ", "))
            row("Armor", character.armorProficiencies.joined(separator: ", "))
            row("Weapons", character.weaponProficiencies.joined(separator: ", "))
            row("Tools", character.toolProficiencies.joined(separator: ", "))
            row("Feats", character.feats.joined(separator: ", "))
            Button {
                isEditing = true
            } label: {
                Label("Edit details and limited uses", systemImage: "pencil")
            }
            .accessibilityIdentifier("sheet.editDetails")
            .sheet(isPresented: $isEditing) {
                CharacterDetailsEditor(character: character)
                    .dialogHost()
            }
        }

        ThemedSection {
            ForEach(character.resources) { resource in
                // In a campaign only the DM gives uses back (outside rests), so nobody undoes what they spent.
                ResourceRow(resource: resource, canRestore: model.campaigns(playing: character.id).isEmpty) {
                    use(resource)
                } restore: {
                    model.updateCharacter(character.id) { $0.restoreResource(resource.id) }
                }
            }
            Text("Hit dice: \(character.hitDiceRemaining) of \(character.level) left")
                .font(.serif(.subheadline))
                .accessibilityIdentifier("sheet.hitDice")
            HStack {
                Button("Short rest") { shortRest() }
                    .accessibilityIdentifier("sheet.shortRest")
                Spacer()
                Button("Long rest") { Task { await model.rest(long: true, characterID: character.id) } }
                    .accessibilityIdentifier("sheet.longRest")
            }
            .buttonStyle(.borderless)
        } header: {
            Text(character.resources.isEmpty ? "Rests" : "Limited uses and rests")
        } footer: {
            Text(character.resources.isEmpty
                 ? "A short rest can spend hit dice to heal. A long rest brings back hit points, spell slots and half your hit dice."
                 : "Tap − to use an ability. Its roll goes in the party chat. A short rest can spend hit dice to heal; rests bring uses and spell slots back.")
        }

        ThemedSection("Lore") {
            ForEach(character.lore.filled.prefix(3), id: \.label) { entry in
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.label).font(.serifBold(.subheadline))
                    Text(entry.text).font(.serif(.footnote)).lineLimit(3)
                }
            }
            NavigationLink {
                LoreView(characterID: character.id)
            } label: {
                Label(character.lore.isEmpty ? "Write backstory and lore" : "All lore", systemImage: "book.closed")
            }
            .accessibilityIdentifier("sheet.lore")
        }
    }

    /// A short rest: uses that recharge on one come back, and the player can spend hit dice to heal.
    private func shortRest() {
        // Posted in the party chat of every campaign the character plays in, and rests what the player controls.
        Task { await model.rest(long: false, characterID: character.id) }
        let remaining = character.hitDiceRemaining
        guard remaining > 0 else {
            dialogs.present(.notice("Short rest", message: "No hit dice left to spend. A long rest brings half of them back.",
                                    systemImage: "tent", identifier: "rest.noDice"))
            return
        }
        let buttons = (1...min(remaining, 4)).map { count in
            DialogButton(title: count == 1 ? "Spend 1 hit die" : "Spend \(count) hit dice", systemImage: "dice",
                         role: count == 1 ? .primary : .standard, identifier: "rest.spend.\(count)") {
                spendHitDice(count)
            }
        }
        dialogs.present(ThemedDialog(
            title: "Short rest",
            message: "Spend hit dice to heal: each one is a d\(model.sheet(for: character.id)?.hitDie ?? 8) plus your Constitution modifier. \(remaining) left.",
            systemImage: "tent",
            buttons: buttons,
            cancelTitle: "Just rest",
            identifier: "rest.dialog"
        ))
    }

    private func spendHitDice(_ count: Int) {
        Task {
            do {
                let dice = model.hitDiceDice(count, characterID: character.id)
                guard let choice = await dialogs.rollDice("Hit dice", dice: dice) else { return }
                let result = try await model.spendHitDice(count, characterID: character.id, campaignCode: campaignCode,
                                                          roller: choice.roller)
                if let outcome { outcome.wrappedValue = result }
                if let actionError { actionError.wrappedValue = nil }
            } catch {
                if let actionError { actionError.wrappedValue = error.localizedDescription }
            }
        }
    }

    /// Spends one use, rolls any dice in the ability's detail, and posts it in the party chat.
    private func use(_ resource: CharacterResource) {
        Task {
            do {
                // Dice in the ability (Breath Weapon's 1d10) can be rolled in the app or with real dice.
                let dice = model.abilityDice(resource.id, characterID: character.id)
                guard let choice = await dialogs.rollDice(resource.name, dice: dice) else { return }
                let result = try await model.useAbility(resource.id, characterID: character.id, campaignCode: campaignCode,
                                                        roller: choice.roller)
                if let outcome { outcome.wrappedValue = result }
                if let actionError { actionError.wrappedValue = nil }
            } catch {
                if let actionError { actionError.wrappedValue = error.localizedDescription }
            }
        }
    }

    @ViewBuilder
    private func row(_ title: String, _ value: String) -> some View {
        if !value.isEmpty {
            LabeledContent(title, value: value)
        }
    }
}

private struct ResourceRow: View {
    let resource: CharacterResource
    var canRestore = true
    let use: () -> Void
    let restore: () -> Void

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(resource.name).font(.serifBold(.subheadline))
                Text([("\(resource.remaining) of \(resource.uses) left · \(resource.recharge)"), resource.detail].compactMap { $0 }
                    .joined(separator: " · "))
                    .font(.serif(.caption))
                    .foregroundStyle(Theme.inkSoft)
            }
            Spacer()
            if canRestore {
                Button(action: restore) { Image(systemName: "arrow.uturn.backward.circle") }
                    .disabled(resource.used == 0)
                    .accessibilityLabel("Give back one \(resource.name)")
            }
            Button(action: use) { Image(systemName: "minus.circle.fill") }
                .disabled(resource.remaining == 0)
                .accessibilityLabel("Use one \(resource.name)")
                .accessibilityIdentifier("resource.use")
        }
        .buttonStyle(.borderless)
        .font(.title3)
        .accessibilityElement(children: .contain)
    }
}

/// Edits background, alignment, languages, proficiencies, feats and limited uses.
struct CharacterDetailsEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let characterID: PlayerCharacter.ID

    @State private var background: String
    @State private var alignment: String
    @State private var languages: String
    @State private var armor: String
    @State private var weapons: String
    @State private var tools: String
    @State private var feats: String
    @State private var resources: [CharacterResource]

    init(character: PlayerCharacter) {
        characterID = character.id
        _background = State(initialValue: character.background)
        _alignment = State(initialValue: character.alignment)
        _languages = State(initialValue: character.languages.joined(separator: ", "))
        _armor = State(initialValue: character.armorProficiencies.joined(separator: ", "))
        _weapons = State(initialValue: character.weaponProficiencies.joined(separator: ", "))
        _tools = State(initialValue: character.toolProficiencies.joined(separator: ", "))
        _feats = State(initialValue: character.feats.joined(separator: ", "))
        _resources = State(initialValue: character.resources)
    }

    var body: some View {
        NavigationStack {
            Form {
                ThemedSection("Who they are") {
                    TextField("Background", text: $background).accessibilityIdentifier("details.background")
                    TextField("Alignment", text: $alignment).accessibilityIdentifier("details.alignment")
                }
                ThemedSection {
                    TextField("Languages", text: $languages, axis: .vertical).accessibilityIdentifier("details.languages")
                    TextField("Armor", text: $armor, axis: .vertical)
                    TextField("Weapons", text: $weapons, axis: .vertical)
                    TextField("Tools", text: $tools, axis: .vertical)
                    TextField("Feats", text: $feats, axis: .vertical).accessibilityIdentifier("details.feats")
                } header: {
                    Text("Languages, proficiencies and feats")
                } footer: {
                    Text("Separate entries with commas.")
                }
                ThemedSection {
                    ForEach($resources) { $resource in
                        VStack(alignment: .leading) {
                            TextField("Name", text: $resource.name)
                            Stepper("\(resource.uses) uses", value: $resource.uses, in: 0...99)
                            Picker("Comes back on", selection: $resource.recharge) {
                                ForEach(rechargeChoices(resource.recharge), id: \.self) { Text($0).tag($0) }
                            }
                        }
                    }
                    .onDelete { resources.remove(atOffsets: $0) }
                    Button {
                        resources.append(CharacterResource(name: "", uses: 1))
                    } label: {
                        Label("Add a limited use", systemImage: "plus")
                    }
                    .accessibilityIdentifier("details.addResource")
                } header: {
                    Text("Limited uses")
                } footer: {
                    Text("Things like Sorcery Points or a Breath Weapon. Swipe to remove one.")
                }
            }
            .navigationTitle("Details")
            .navigationBarTitleDisplayMode(.inline)
            .parchmentScreen()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .pinnedConfirmation) {
                    Button("Save", systemImage: "checkmark") { save() }.accessibilityIdentifier("details.save")
                }
            }
        }
    }

    private func rechargeChoices(_ current: String) -> [String] {
        CharacterResource.recharges.contains(current) ? CharacterResource.recharges : [current] + CharacterResource.recharges
    }

    private func save() {
        let kept = resources
            .map { resource -> CharacterResource in
                var trimmed = resource
                trimmed.name = resource.name.trimmingCharacters(in: .whitespaces)
                trimmed.used = min(resource.used, resource.uses)
                return trimmed
            }
            .filter { !$0.name.isEmpty }
        model.updateCharacter(characterID) { character in
            character.background = background.trimmingCharacters(in: .whitespaces)
            character.alignment = alignment.trimmingCharacters(in: .whitespaces)
            character.languages = PlayerCharacter.list(from: languages)
            character.armorProficiencies = PlayerCharacter.list(from: armor)
            character.weaponProficiencies = PlayerCharacter.list(from: weapons)
            character.toolProficiencies = PlayerCharacter.list(from: tools)
            character.feats = PlayerCharacter.list(from: feats)
            character.resources = kept
        }
        dismiss()
    }
}

/// The character's profile lore: backstory, beliefs, looks and other world-building. Saved as you type.
struct LoreView: View {
    @Environment(AppModel.self) private var model
    let characterID: PlayerCharacter.ID

    var body: some View {
        Form {
            ThemedSection {
                ForEach(Array(CharacterLore.fields.enumerated()), id: \.offset) { _, field in
                    if field.isLong {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(field.label).font(.serifBold(.subheadline))
                            TextField(field.label, text: binding(field.keyPath), axis: .vertical)
                                .lineLimit(3...12)
                                .accessibilityIdentifier("lore.\(field.label)")
                        }
                    } else {
                        LabeledContent(field.label) {
                            TextField(field.label, text: binding(field.keyPath))
                                .multilineTextAlignment(.trailing)
                                .accessibilityIdentifier("lore.\(field.label)")
                        }
                    }
                }
            } footer: {
                Text("Backstory, beliefs, looks and anything else about who your character is.")
            }
        }
        .navigationTitle("Lore")
        .parchmentScreen()
    }

    private func binding(_ keyPath: WritableKeyPath<CharacterLore, String>) -> Binding<String> {
        Binding(
            get: { model.character(id: characterID)?.lore[keyPath: keyPath] ?? "" },
            set: { text in model.updateCharacter(characterID) { $0.lore[keyPath: keyPath] = text } }
        )
    }
}
