import SwiftUI
import CrusadersKit

/// The DM's battle folders for a campaign, one per session, each holding that session's fights.
struct BattleFoldersView: View {
    let code: String
    @Environment(AppModel.self) private var model
    @Environment(\.dialogs) private var dialogs
    @State private var isNaming = false
    @State private var errorMessage: String?

    var body: some View {
        let campaign = model.campaigns.campaign(code: code)
        let folders = campaign?.battleFolders ?? []
        List {
            if let fight = campaign?.activeFight {
                ThemedSection {
                    NavigationLink {
                        BattleScreen(code: code)
                    } label: {
                        ActiveFightRow(fight: fight)
                    }
                    .accessibilityIdentifier("battles.activeFight")
                } header: {
                    Text("Fight going on")
                }
            }
            if let errorMessage {
                Text(errorMessage)
                    .foregroundStyle(Theme.crimson)
                    .accessibilityIdentifier("battles.error")
                    .parchmentRow()
            }
            ThemedSection {
                if folders.isEmpty {
                    Text("No battle folders yet. Tap + to make one for your next session, then add its fights.")
                        .foregroundStyle(Theme.inkSoft)
                }
                ForEach(folders) { folder in
                    NavigationLink {
                        BattleFolderView(code: code, folderID: folder.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Label(folder.name, systemImage: "folder")
                                .font(.serifBold(.headline))
                            Text(folder.summary)
                                .font(.serif(.subheadline))
                                .foregroundStyle(Theme.inkSoft)
                        }
                    }
                    .accessibilityIdentifier("battles.folder.\(folder.name)")
                    .swipeActions {
                        Button("Delete", systemImage: "trash", role: .destructive) { confirmDelete(folder) }
                    }
                }
            } footer: {
                Text("A session can have more than one fight. Only you can see your battle folders.")
            }
        }
        .navigationTitle("Battle folders")
        .parchmentScreen()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    isNaming = true
                } label: {
                    Label("New battle folder", systemImage: "plus")
                }
                .accessibilityIdentifier("battles.newFolder")
            }
        }
        .sheet(isPresented: $isNaming) {
            NameEntrySheet(title: "New battle folder", placeholder: "e.g. Session 3", confirmTitle: "Create") { name in
                _ = try await model.campaigns.createBattleFolder(named: name, inCampaign: code)
            }
            .dialogHost()
        }
    }

    private func confirmDelete(_ folder: BattleFolder) {
        dialogs.present(ThemedDialog(
            title: "Delete \(folder.name)?",
            message: "The folder and all its fights are deleted. A fight that's going on keeps running.",
            systemImage: "trash",
            buttons: [DialogButton(title: "Delete", systemImage: "trash", role: .destructive, identifier: "battles.confirmDelete") {
                Task {
                    do {
                        try await model.campaigns.deleteBattleFolder(folder.id, inCampaign: code)
                        errorMessage = nil
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
            }],
            identifier: "battles.deleteDialog"
        ))
    }
}

/// "Ambush · Round 2 · Goblin 1's turn", for links back into the fight.
struct ActiveFightRow: View {
    let fight: Fight

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label(fight.name, systemImage: "flame")
                .font(.serifBold(.headline))
            Text(fight.current.map { "Round \(fight.round) · \($0.name)'s turn" } ?? "Round \(fight.round)")
                .font(.serif(.subheadline))
                .foregroundStyle(Theme.inkSoft)
        }
    }
}

/// One session's fights. The DM adds creatures to each fight and starts it from here.
struct BattleFolderView: View {
    let code: String
    let folderID: UUID
    @Environment(AppModel.self) private var model
    @Environment(\.dialogs) private var dialogs
    @State private var naming: Naming?
    @State private var addingTo: AddingCreatures?
    @State private var modifying: ModifyingCreature?
    @State private var showsFight = false
    @State private var isWorking = false
    @State private var errorMessage: String?

    /// The fight the DM is adding creatures to, and on which side.
    struct AddingCreatures: Identifiable {
        let encounter: Encounter
        let asAlly: Bool
        var id: String { "\(encounter.id.uuidString)-\(asAlly)" }
    }

    /// A creature in a planned fight the DM is changing.
    struct ModifyingCreature: Identifiable {
        let creature: BattleCreature
        let encounterID: UUID
        var id: UUID { creature.id }
    }

    enum Naming: Identifiable {
        case newEncounter
        case renameFolder
        case renameEncounter(UUID)

        var id: String {
            switch self {
            case .newEncounter: return "new"
            case .renameFolder: return "folder"
            case .renameEncounter(let id): return id.uuidString
            }
        }
    }

    var body: some View {
        let campaign = model.campaigns.campaign(code: code)
        if let folder = campaign?.battleFolder(id: folderID) {
            List {
                if let errorMessage {
                    Text(errorMessage)
                        .foregroundStyle(Theme.crimson)
                        .accessibilityIdentifier("battleFolder.error")
                        .parchmentRow()
                }
                if folder.encounters.isEmpty {
                    Text("No fights yet. Tap + to add one, like \"Goblin ambush\".")
                        .foregroundStyle(Theme.inkSoft)
                        .parchmentRow()
                }
                ForEach(folder.encounters) { encounter in
                    encounterSection(encounter, folder: folder, activeFight: campaign?.activeFight)
                }
            }
            .navigationTitle(folder.name)
            .parchmentScreen()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        naming = .newEncounter
                    } label: {
                        Label("New fight", systemImage: "plus")
                    }
                    .accessibilityIdentifier("battleFolder.newEncounter")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        naming = .renameFolder
                    } label: {
                        Label("Rename folder", systemImage: "pencil")
                    }
                    .accessibilityIdentifier("battleFolder.rename")
                }
            }
            .sheet(item: $naming) { naming in
                nameSheet(naming, folder: folder)
                    .dialogHost()
            }
            .sheet(item: $addingTo) { adding in
                CreaturePickerSheet(encounterName: adding.encounter.name, asAlly: adding.asAlly) { creature, count in
                    _ = try await model.campaigns.addCreature(creature, count: count, asAlly: adding.asAlly,
                                                          toEncounter: adding.encounter.id, inFolder: folderID, inCampaign: code)
                }
                .dialogHost()
            }
            .sheet(item: $modifying) { modifying in
                ModifyCreatureSheet(creature: modifying.creature,
                                    library: model.creatureLibrary.catalog.creature(id: modifying.creature.creatureID),
                                    footer: "Only this fight changes, every time you run it. Library > Creatures keeps the creature as it is.") { changed in
                    _ = try await model.campaigns.modifyCreature(changed, inEncounter: modifying.encounterID,
                                                                 inFolder: folderID, inCampaign: code)
                }
                .dialogHost()
            }
            .navigationDestination(isPresented: $showsFight) {
                BattleScreen(code: code)
            }
        } else {
            ContentUnavailableView("Battle folder not found", systemImage: "folder")
                .parchmentScreen()
        }
    }

    @ViewBuilder
    private func encounterSection(_ encounter: Encounter, folder: BattleFolder, activeFight: Fight?) -> some View {
        ThemedSection {
            if encounter.enemies.isEmpty {
                Text("No creatures yet.").foregroundStyle(Theme.inkSoft)
            }
            ForEach(encounter.enemies) { creature in
                creatureRow(creature, encounter: encounter, folder: folder)
            }
            Button {
                addingTo = AddingCreatures(encounter: encounter, asAlly: false)
            } label: {
                Label("Add creatures or NPCs", systemImage: "plus")
            }
            .accessibilityIdentifier("battleFolder.addCreatures.\(encounter.name)")

            Label("Players' side", systemImage: "person.3")
                .font(.serifBold(.subheadline))
                .padding(.top, 4)
                .accessibilityIdentifier("battleFolder.alliesHeader.\(encounter.name)")
            ForEach(encounter.allies) { creature in
                creatureRow(creature, encounter: encounter, folder: folder)
            }
            Button {
                addingTo = AddingCreatures(encounter: encounter, asAlly: true)
            } label: {
                Label("Add NPC allies", systemImage: "person.crop.circle.badge.plus")
            }
            .accessibilityIdentifier("battleFolder.addAllies.\(encounter.name)")

            let isRunning = activeFight?.start.encounterID == encounter.id
            Button {
                Task { await start(encounter, isRunning: isRunning) }
            } label: {
                Label(isRunning ? "Back to the fight" : "Start fight", systemImage: isRunning ? "arrow.forward.circle" : "flame")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(ParchmentButtonStyle(kind: .primary))
            .disabled(encounter.enemies.isEmpty || isWorking)
            .listRowBackground(Color.clear)
            .accessibilityIdentifier("battleFolder.start.\(encounter.name)")
        } header: {
            HStack {
                Text(encounter.name)
                Spacer()
                Menu {
                    Button("Rename", systemImage: "pencil") { naming = .renameEncounter(encounter.id) }
                    Button("Delete fight", systemImage: "trash", role: .destructive) { confirmDelete(encounter, folder: folder) }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .accessibilityLabel("\(encounter.name) options")
                .accessibilityIdentifier("battleFolder.encounterMenu.\(encounter.name)")
            }
        } footer: {
            Text(encounter.summary)
        }
    }

    /// One creature in a fight, with buttons to change it for this fight and to take it out.
    private func creatureRow(_ creature: BattleCreature, encounter: Encounter, folder: BattleFolder) -> some View {
        let changes = creature.changes(from: model.creatureLibrary.catalog.creature(id: creature.creatureID))
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(creature.name)
                Text("AC \(creature.armorClass) · \(creature.maxHitPoints) HP · Initiative \(AbilityScores.signed(creature.initiativeBonus))")
                    .font(.serif(.caption))
                    .foregroundStyle(Theme.inkSoft)
                if !changes.isEmpty {
                    Text("Changed for this fight: " + changes.joined(separator: ", "))
                        .font(.serifItalic(.caption))
                        .foregroundStyle(Theme.crimson)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(creature.isAlly ? "battleFolder.ally" : "battleFolder.creature")
            Spacer()
            Button {
                modifying = ModifyingCreature(creature: creature, encounterID: encounter.id)
            } label: {
                Image(systemName: "slider.horizontal.3")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Modify \(creature.name)")
            .accessibilityIdentifier(creature.isAlly ? "battleFolder.modifyAlly" : "battleFolder.modifyCreature")
            Button {
                Task {
                    await change(folder) { folder in
                        if let index = folder.encounters.firstIndex(where: { $0.id == encounter.id }) {
                            folder.encounters[index].remove(creature.id)
                        }
                    }
                }
            } label: {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Remove \(creature.name)")
            .accessibilityIdentifier(creature.isAlly ? "battleFolder.removeAlly" : "battleFolder.removeCreature")
        }
    }

    @ViewBuilder
    private func nameSheet(_ naming: Naming, folder: BattleFolder) -> some View {
        switch naming {
        case .newEncounter:
            NameEntrySheet(title: "New fight", placeholder: "e.g. Goblin ambush", confirmTitle: "Add") { name in
                _ = try await model.campaigns.addEncounter(named: name, toFolder: folderID, inCampaign: code)
            }
        case .renameFolder:
            NameEntrySheet(title: "Rename folder", placeholder: "Folder name", confirmTitle: "Save", initial: folder.name) { name in
                _ = try await model.campaigns.updateBattleFolder(folderID, inCampaign: code) { $0.name = name }
            }
        case .renameEncounter(let id):
            let current = folder.encounter(id: id)?.name ?? ""
            NameEntrySheet(title: "Rename fight", placeholder: "Fight name", confirmTitle: "Save", initial: current) { name in
                _ = try await model.campaigns.updateBattleFolder(folderID, inCampaign: code) { folder in
                    guard let index = folder.encounters.firstIndex(where: { $0.id == id }) else {
                        throw BattleError.encounterNotFound
                    }
                    folder.encounters[index].name = name
                }
            }
        }
    }

    private func confirmDelete(_ encounter: Encounter, folder: BattleFolder) {
        dialogs.present(ThemedDialog(
            title: "Delete \(encounter.name)?",
            message: "Its creatures are taken out of this folder.",
            systemImage: "trash",
            buttons: [DialogButton(title: "Delete", systemImage: "trash", role: .destructive, identifier: "battleFolder.confirmDelete") {
                Task { await change(folder) { folder in folder.encounters.removeAll { $0.id == encounter.id } } }
            }],
            identifier: "battleFolder.deleteDialog"
        ))
    }

    private func change(_ folder: BattleFolder, _ edit: (inout BattleFolder) -> Void) async {
        var edited = folder
        edit(&edited)
        do {
            try await model.campaigns.saveBattleFolder(edited, inCampaign: code)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Starts the fight (every creature rolls initiative and players are asked for theirs) and opens it.
    /// If a different fight is going on, the DM is asked first, since starting ends it.
    private func start(_ encounter: Encounter, isRunning: Bool) async {
        if isRunning {
            showsFight = true
            return
        }
        if let other = model.campaigns.campaign(code: code)?.activeFight {
            dialogs.present(ThemedDialog(
                title: "End \(other.name)?",
                message: "\(other.name) is still going. Starting \(encounter.name) ends it.",
                systemImage: "flame",
                buttons: [DialogButton(title: "Start \(encounter.name)", systemImage: "flame", role: .primary,
                                       identifier: "battleFolder.confirmStart") {
                    Task { await reallyStart(encounter) }
                }],
                identifier: "battleFolder.startDialog"
            ))
            return
        }
        await reallyStart(encounter)
    }

    private func reallyStart(_ encounter: Encounter) async {
        isWorking = true
        defer { isWorking = false }
        do {
            try await model.campaigns.startFight(encounter.id, inFolder: folderID, inCampaign: code,
                                                library: model.creatureLibrary.catalog, roller: model.diceRoller)
            errorMessage = nil
            showsFight = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Picks creatures from Library > Creatures to add to a fight: as enemies, or (`asAlly`) on the players' side.
/// The creator's NPCs are listed first on both sides.
struct CreaturePickerSheet: View {
    let encounterName: String
    var asAlly = false
    let add: (Creature, Int) async throws -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var count = 1
    @State private var added: [String] = []
    @State private var errorMessage: String?

    var body: some View {
        let catalog = model.creatureLibrary.catalog
        let (npcs, creatures) = catalog.fightPicker(matching: query)
        NavigationStack {
            List {
                ThemedSection {
                    Stepper("How many: \(count)", value: $count, in: 1...20)
                        .accessibilityIdentifier("creaturePicker.count")
                    if !added.isEmpty {
                        Text("Added: \(added.joined(separator: ", "))")
                            .font(.serif(.subheadline))
                            .foregroundStyle(Theme.inkSoft)
                            .accessibilityIdentifier("creaturePicker.added")
                    }
                    // Also here, not only in the toolbar: while the search field is open the toolbar's
                    // Done can be hidden.
                    if !added.isEmpty {
                        Button {
                            dismiss()
                        } label: {
                            Label("Done adding", systemImage: "checkmark")
                        }
                        .accessibilityIdentifier("creaturePicker.finish")
                    }
                    if let errorMessage {
                        Text(errorMessage).foregroundStyle(Theme.crimson)
                    }
                } footer: {
                    Text(asAlly
                         ? "Tap an NPC to add them to \(encounterName) on the players' side. They roll initiative with the creatures and you run them, or hand one to a player during the fight."
                         : "Tap a creature to add it to \(encounterName). Add as many kinds as you like, then tap Done.")
                }
                // NPCs first on both sides: on the players' side as allies, here as enemies the DM runs. While
                // searching, the section goes when no NPC matches, so the matching creatures sit near the top.
                let showsNPCs = !npcs.isEmpty || query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                if showsNPCs {
                    ThemedSection {
                        if npcs.isEmpty {
                            Text("No NPCs yet. Make them in Library > Custom creatures > NPCs.")
                                .foregroundStyle(Theme.inkSoft)
                        }
                        ForEach(npcs) { creature in pickButton(creature) }
                    } header: {
                        Text("NPCs")
                    }
                }
                ThemedSection {
                    if creatures.isEmpty {
                        Text("No creatures match.").foregroundStyle(Theme.inkSoft)
                    }
                    ForEach(creatures) { creature in pickButton(creature) }
                } header: {
                    // Only with the NPCs above it: a search that matches no NPC lists the creatures as before,
                    // as near the top as possible, so they stay above the keyboard.
                    if showsNPCs { Text("Other creatures") }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search NPCs and creatures")
            .navigationTitle(asAlly ? "Add NPC allies" : "Add enemies")
            .parchmentScreen()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .pinnedConfirmation) {
                    Button("Done", systemImage: "checkmark") { dismiss() }
                        .accessibilityIdentifier("creaturePicker.done")
                }
            }
        }
        .centredSheet()
    }

    private func pickButton(_ creature: Creature) -> some View {
        Button {
            Task { await choose(creature) }
        } label: {
            HStack {
                CreatureRow(creature: creature, isEdited: false,
                            isCustom: model.creatureLibrary.catalog.isCustom(creature.id))
                    .foregroundStyle(Theme.ink)
                Spacer()
                Text("AC \(creature.armorClass) · \(creature.hitPoints) HP")
                    .font(.serif(.caption))
                    .foregroundStyle(Theme.inkSoft)
            }
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("creaturePicker.creature.\(creature.id)")
    }

    private func choose(_ creature: Creature) async {
        do {
            try await add(creature, count)
            added.append(count == 1 ? creature.name : "\(count) × \(creature.name)")
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Asks for a name: a new battle folder or fight, or a new name for one.
struct NameEntrySheet: View {
    let title: String
    let placeholder: String
    let confirmTitle: String
    var initial = ""
    let save: (String) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                ThemedSection {
                    TextField(placeholder, text: $name)
                        .textInputAutocapitalization(.words)
                        .submitLabel(.done)
                        .onSubmit { Task { await submit() } }
                        .accessibilityIdentifier("nameEntry.field")
                    if let errorMessage {
                        Text(errorMessage).foregroundStyle(Theme.crimson)
                    }
                }
            }
            .navigationTitle(title)
            .parchmentScreen()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .pinnedConfirmation) {
                    Button(confirmTitle, systemImage: "checkmark") { Task { await submit() } }
                        .accessibilityIdentifier("nameEntry.save")
                }
            }
            .onAppear { if name.isEmpty { name = initial } }
        }
        .centredSheet()
    }

    private func submit() async {
        do {
            try await save(name)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Asks for a number: damage or healing for a creature, or a player's initiative typed in by the DM.
struct NumberEntrySheet: View {
    let title: String
    let prompt: String
    let confirmTitle: String
    var footer: String?
    var allowsNegative = false
    let save: (Int) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                ThemedSection {
                    TextField(prompt, text: $text)
                        .keyboardType(allowsNegative ? .numbersAndPunctuation : .numberPad)
                        .font(.serifBold(.title2).monospacedDigit())
                        .accessibilityIdentifier("numberEntry.field")
                    if let errorMessage {
                        Text(errorMessage).foregroundStyle(Theme.crimson)
                    }
                } footer: {
                    if let footer { Text(footer) }
                }
            }
            .navigationTitle(title)
            .parchmentScreen()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .pinnedConfirmation) {
                    Button(confirmTitle, systemImage: "checkmark") { Task { await submit() } }
                        .accessibilityIdentifier("numberEntry.save")
                }
            }
        }
        .centredSheet()
    }

    private func submit() async {
        let cleaned = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "−", with: "-")
        guard let value = Int(cleaned) else {
            errorMessage = "Enter a whole number."
            return
        }
        do {
            try await save(value)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// The DM changes a creature for one fight: its name, AC, max hit points, and what it adds to hit and to damage. e.g.
/// bandits with more hit points to ambush a stronger party. The Library creature is never changed.
struct ModifyCreatureSheet: View {
    let creature: BattleCreature
    /// The Library creature, for "was" values and going back to them. Nil when it's gone from the Library.
    let library: Creature?
    let footer: String
    let save: (BattleCreature) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var armorClass = 10
    @State private var hitPointsText = ""
    @State private var toHit = 0
    @State private var damage = 0
    @State private var errorMessage: String?
    @State private var isSaving = false
    @State private var loaded = false

    var body: some View {
        NavigationStack {
            List {
                if let errorMessage {
                    Text(errorMessage)
                        .foregroundStyle(Theme.crimson)
                        .accessibilityIdentifier("modifyCreature.error")
                        .parchmentRow()
                }
                ThemedSection {
                    TextField("Name", text: $name)
                        .accessibilityIdentifier("modifyCreature.name")
                } header: {
                    Text("Name")
                }
                ThemedSection {
                    HStack {
                        Text("Max hit points")
                        Spacer()
                        TextField("HP", text: $hitPointsText)
                            .keyboardType(.numberPad)
                            .multilineTextAlignment(.trailing)
                            .font(.serifBold(.title3).monospacedDigit())
                            .frame(maxWidth: 110)
                            .accessibilityIdentifier("modifyCreature.hitPoints")
                    }
                    HStack(spacing: 8) {
                        quickHitPoints("+5", identifier: "plus5") { $0 + 5 }
                        quickHitPoints("+10", identifier: "plus10") { $0 + 10 }
                        quickHitPoints("+50%", identifier: "plus50") { $0 + max(1, $0 / 2) }
                        quickHitPoints("× 2", identifier: "double") { $0 * 2 }
                    }
                    Stepper(value: $armorClass, in: BattleCreature.armorClassRange) {
                        Text("AC \(armorClass)").monospacedDigit()
                    }
                    .accessibilityIdentifier("modifyCreature.armorClass")
                } header: {
                    Text("Toughness")
                } footer: {
                    if let library { Text("Library: AC \(library.armorClass), \(library.hitPoints) HP.") }
                }
                ThemedSection {
                    Stepper(value: $toHit, in: BattleCreature.bonusChangeRange) {
                        Text("To hit \(AbilityScores.signed(toHit))").monospacedDigit()
                    }
                    .accessibilityIdentifier("modifyCreature.toHit")
                    Stepper(value: $damage, in: BattleCreature.bonusChangeRange) {
                        Text("Damage \(AbilityScores.signed(damage))").monospacedDigit()
                    }
                    .accessibilityIdentifier("modifyCreature.damage")
                } header: {
                    Text("Attacks")
                } footer: {
                    Text("Added to every attack it makes, on top of its stat block.")
                }
                ThemedSection {
                    if let library {
                        Button("Back to the Library's numbers", systemImage: "arrow.uturn.backward") {
                            armorClass = library.armorClass
                            hitPointsText = String(max(1, library.hitPoints))
                            toHit = 0
                            damage = 0
                        }
                        .accessibilityIdentifier("modifyCreature.reset")
                    }
                } footer: {
                    Text(footer)
                }
            }
            .navigationTitle("Modify \(creature.name)")
            .parchmentScreen()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .pinnedConfirmation) {
                    Button("Save", systemImage: "checkmark") { Task { await submit() } }
                        .disabled(isSaving)
                        .accessibilityIdentifier("modifyCreature.save")
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                name = creature.name
                armorClass = creature.armorClass
                hitPointsText = String(creature.maxHitPoints)
                toHit = creature.attackBonusChange ?? 0
                damage = creature.damageBonusChange ?? 0
            }
        }
        .centredSheet()
    }

    private func quickHitPoints(_ title: String, identifier: String, _ change: @escaping (Int) -> Int) -> some View {
        Button(title) {
            let now = Int(hitPointsText.trimmingCharacters(in: .whitespaces)) ?? creature.maxHitPoints
            hitPointsText = String(min(BattleCreature.hitPointsRange.upperBound, change(now)))
        }
        .buttonStyle(.bordered)
        .font(.serifBold(.subheadline))
        .accessibilityIdentifier("modifyCreature.\(identifier)")
    }

    private func submit() async {
        guard let hitPoints = Int(hitPointsText.trimmingCharacters(in: .whitespaces)) else {
            errorMessage = "Enter the max hit points as a whole number."
            return
        }
        isSaving = true
        defer { isSaving = false }
        do {
            let changed = try creature.modified(name: name, armorClass: armorClass, maxHitPoints: hitPoints,
                                                attackBonusChange: toHit, damageBonusChange: damage)
            try await save(changed)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
