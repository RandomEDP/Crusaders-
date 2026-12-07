import SwiftUI
import CrusadersKit

/// The party's mounts, on a campaign's Party tab: each mount's hit points and rider, and (for the DM) Give a mount.
struct MountsSection: View {
    let campaign: Campaign

    @Environment(AppModel.self) private var model
    @State private var isGiving = false

    var body: some View {
        let isDM = model.campaigns.role(in: campaign) == .dungeonMaster
        let mounts = campaign.mounts
        ThemedSection {
            if mounts.isEmpty {
                Text(isDM ? "No mounts yet. Give the group one of the mounts from Library > Custom creatures > Mounts."
                          : "No mounts yet. The Dungeon Master gives them out.")
                    .foregroundStyle(Theme.inkSoft)
                    .accessibilityIdentifier("mounts.none")
            }
            ForEach(mounts) { state in
                NavigationLink {
                    MountDetailView(code: campaign.joinCode, mountID: state.id)
                } label: {
                    MountRow(state: state, campaign: campaign)
                }
                .accessibilityIdentifier("mounts.row.\(state.mount.name)")
            }
            if isDM {
                Button {
                    isGiving = true
                } label: {
                    Label("Give a mount", systemImage: "plus")
                }
                .accessibilityIdentifier("mounts.give")
                .sheet(isPresented: $isGiving) {
                    GiveMountSheet(code: campaign.joinCode)
                        .dialogHost()
                }
            }
        } header: {
            Text("The group's mounts")
        } footer: {
            if !mounts.isEmpty {
                Text(isDM ? "Tap a mount to give a player control of it, add XP, or change its hit points."
                          : "Tap a mount to ride it, roll its attacks or use its saddlebags. The Dungeon Master decides who controls each one.")
            }
        }
    }
}

/// One mount in a list: its name, kind, whose it is, hit points and rider.
struct MountRow: View {
    let state: MountState
    let campaign: Campaign

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "figure.equestrian.sports")
                .font(.title2)
                .foregroundStyle(state.isDown ? Theme.crimson : Theme.ink)
                .frame(width: 44)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(state.mount.name).font(.serifBold(.body))
                Text("Level \(state.level) \(state.mount.creatureName) · \(MountText.controller(of: state.mount, in: campaign))")
                    .font(.serif(.subheadline))
                    .foregroundStyle(Theme.inkSoft)
                Text(MountText.status(state, in: campaign))
                    .font(.serif(.caption))
                    .foregroundStyle(state.isDown ? Theme.crimson : Theme.inkSoft)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// Words for mounts, shared by the mount screens, the battle page and the combat tab.
enum MountText {
    /// "Aria controls it" or "The DM controls it".
    static func controller(of mount: Mount, in campaign: Campaign) -> String {
        guard let controllerID = mount.controllerID else { return "The DM controls it" }
        return "\(characterName(controllerID, in: campaign)) controls it"
    }

    /// e.g. "13 / 13 HP · Aria riding (controlled)"
    static func status(_ state: MountState, in campaign: Campaign) -> String {
        if state.isDown { return "0 HP: down and can't be ridden" }
        guard let rider = state.riderID else { return "\(state.hitPointsText) · Nobody riding" }
        return "\(state.hitPointsText) · \(characterName(rider, in: campaign)) riding (\(state.control.title.lowercased()))"
    }

    static func characterName(_ playerID: String, in campaign: Campaign) -> String {
        campaign.player(id: playerID).map { $0.character?.name ?? $0.name } ?? "Someone"
    }
}

/// One mount: hit points, riding (mount, dismount, controlled or independent), saddlebags and its stat block.
struct MountDetailView: View {
    let code: String
    let mountID: UUID

    @Environment(AppModel.self) private var model
    @Environment(\.dialogs) private var dialogs
    @Environment(\.dismiss) private var dismiss
    @State private var control: MountControl = .controlled
    @State private var entry: Entry?
    @State private var isEditing = false
    @State private var puttingIn = false
    @State private var isAddingFromLibrary = false
    @State private var isAddingXP = false
    @State private var lastRoll: String?
    @State private var isWorking = false
    @State private var errorMessage: String?

    enum Entry: String, Identifiable {
        case damage, heal
        var id: String { rawValue }
    }

    var body: some View {
        let manager = model.campaigns
        Group {
            if let campaign = manager.campaign(code: code), let state = campaign.mount(id: mountID) {
                let isDM = manager.role(in: campaign) == .dungeonMaster
                let me = manager.me.id
                List {
                    if let errorMessage {
                        Text(errorMessage)
                            .foregroundStyle(Theme.crimson)
                            .accessibilityIdentifier("mount.error")
                            .parchmentRow()
                    }
                    overview(state, campaign: campaign, isDM: isDM)
                    experienceSection(state, isDM: isDM)
                    if isDM { controlSection(state, campaign: campaign) }
                    riding(state, campaign: campaign, isDM: isDM, me: me)
                    if isDM || state.mount.isUsable(by: me) {
                        attacks(state, campaign: campaign, isDM: isDM)
                    }
                    limitedUses(state, isDM: isDM, canUse: isDM || state.mount.isUsable(by: me))
                    saddlebags(state, campaign: campaign, isDM: isDM, me: me)
                    if let creature = model.creatureLibrary.catalog.creature(id: state.mount.creatureID) {
                        ThemedSection {
                            DisclosureGroup("Stat block") {
                                StatBlockText(creature: creature)
                            }
                            .font(.serif(.subheadline))
                            .tint(Theme.ink)
                            .accessibilityIdentifier("mount.statBlock")
                        }
                    }
                    if isDM {
                        ThemedSection {
                            Button(role: .destructive) {
                                confirmRelease(state)
                            } label: {
                                Label("Take \(state.mount.name) away", systemImage: "trash")
                            }
                            .accessibilityIdentifier("mount.release")
                        } footer: {
                            Text("For a mount that was sold, ran off or died. Whatever is in its saddlebags goes with it.")
                        }
                    }
                }
                .navigationTitle(state.mount.name)
                .toolbar {
                    if isDM {
                        ToolbarItem(placement: .primaryAction) {
                            Button("Edit") { isEditing = true }
                                .accessibilityIdentifier("mount.edit")
                        }
                    }
                }
                .sheet(isPresented: $isEditing) {
                    MountEditorSheet(code: code, mount: state.mount)
                        .dialogHost()
                }
                .sheet(item: $entry) { entry in
                    hitPointSheet(entry, state: state)
                        .dialogHost()
                }
                .sheet(isPresented: $isAddingXP) {
                    NumberEntrySheet(title: "XP for \(state.mount.name)", prompt: "XP", confirmTitle: "Add",
                                     footer: "A negative number takes XP away.", allowsNegative: true) { amount in
                        _ = try await model.campaigns.awardMountExperience(amount, to: mountID, inCampaign: code)
                    }
                    .dialogHost()
                }
                .sheet(isPresented: $puttingIn) {
                    SaddlebagPackingSheet(code: code, mountID: mountID)
                        .dialogHost()
                }
                .sheet(isPresented: $isAddingFromLibrary) {
                    InventoryItemPicker(player: CampaignMember(id: "", name: state.mount.name),
                                        campaignItems: campaign.customItems) { item, quantity in
                        _ = try await model.campaigns.addToSaddlebags(itemID: item.id, name: item.inventoryName,
                                                                      quantity: quantity, mount: mountID, inCampaign: code)
                    }
                    .dialogHost()
                }
                .onAppear { control = state.control }
            } else {
                ContentUnavailableView("This mount is no longer with the party", systemImage: "figure.equestrian.sports")
                    .navigationTitle("Mount")
            }
        }
        .parchmentScreen()
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: Overview

    private func overview(_ state: MountState, campaign: Campaign, isDM: Bool) -> some View {
        ThemedSection {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text(state.isDown ? "Down (0 HP)" : state.hitPointsText)
                        .font(.serifBold(.title3))
                        .foregroundStyle(state.isDown ? Theme.crimson : Theme.ink)
                        .accessibilityIdentifier("mount.hp")
                    Spacer()
                    Text("AC \(state.mount.armorClass)")
                        .font(.serifBold(.headline))
                        .accessibilityIdentifier("mount.ac")
                }
                ProgressView(value: Double(max(0, state.hitPoints)), total: Double(max(1, state.mount.maxHitPoints)))
                    .tint(state.hitPoints * 2 > state.mount.maxHitPoints ? Theme.ink : Theme.crimson)
                    .accessibilityHidden(true)
                Text("\(state.mount.size.title) \(state.mount.creatureName) · Speed \(state.mount.speed)")
                    .font(.serif(.subheadline))
                    .foregroundStyle(Theme.inkSoft)
                    .accessibilityIdentifier("mount.details")
                Text(MountText.controller(of: state.mount, in: campaign))
                    .font(.serif(.subheadline))
                    .foregroundStyle(Theme.inkSoft)
                    .accessibilityIdentifier("mount.controller")
                if !state.mount.notes.isEmpty {
                    Text(state.mount.notes).font(.serifItalic(.subheadline))
                }
            }
            if isDM {
                HStack {
                    Button {
                        entry = .damage
                    } label: {
                        Label("Damage", systemImage: "burst").font(.serif(.subheadline))
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("mount.damage")
                    Button {
                        entry = .heal
                    } label: {
                        Label("Heal", systemImage: "cross.case").font(.serif(.subheadline))
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("mount.heal")
                    Button {
                        Task { await run { try await model.campaigns.restMount(mountID, inCampaign: code) } }
                    } label: {
                        Label("Rest", systemImage: "moon.zzz").font(.serif(.subheadline))
                    }
                    .buttonStyle(.bordered)
                    .disabled(state.hitPoints >= state.mount.maxHitPoints || isWorking)
                    .accessibilityIdentifier("mount.rest")
                }
            }
        } header: {
            Text(state.mount.name)
        } footer: {
            Text("Its hit points last between fights. It heals fully when \(state.mount.controllerID == nil ? "the party takes" : "whoever controls it takes") a long rest.")
        }
    }

    // MARK: Experience

    private func experienceSection(_ state: MountState, isDM: Bool) -> some View {
        let progress = state.progress
        return ThemedSection {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Level \(progress.level)").font(.serifBold(.headline))
                    Spacer()
                    Text("Max \(state.mount.progression.maxLevel)").font(.serif(.subheadline)).foregroundStyle(Theme.inkSoft)
                }
                ProgressView(value: progress.fraction)
                    .tint(Theme.crimson)
                    .accessibilityLabel("XP gauge")
                    .accessibilityValue(progress.text)
                Text(progress.text)
                    .font(.serif(.subheadline))
                    .foregroundStyle(Theme.inkSoft)
                    .accessibilityIdentifier("mount.xp")
            }
            if isDM {
                Button {
                    isAddingXP = true
                } label: {
                    Label("Add XP", systemImage: "star")
                }
                .accessibilityIdentifier("mount.addXP")
            }
        } header: {
            Text("Experience")
        }
    }

    // MARK: Control (the DM's)

    @ViewBuilder
    private func controlSection(_ state: MountState, campaign: Campaign) -> some View {
        ThemedSection {
            // One button per player rather than a menu: a pop-up menu in a list doesn't open reliably on every iPhone.
            ForEach(campaign.players.filter { $0.id != state.mount.controllerID }) { player in
                let name = player.character?.name ?? player.name
                Button {
                    Task { await run { try await model.campaigns.giveControl(of: mountID, to: player.id, inCampaign: code) } }
                } label: {
                    Label("Give control to \(name)", systemImage: "person.badge.key")
                }
                .accessibilityIdentifier("mount.giveControl.\(name)")
            }
            if campaign.players.isEmpty {
                Text("Players who join can be given control.").foregroundStyle(Theme.inkSoft)
            }
            if state.mount.controllerID != nil {
                Button {
                    Task { await run { try await model.campaigns.giveControl(of: mountID, to: nil, inCampaign: code) } }
                } label: {
                    Label("Take back control", systemImage: "arrow.uturn.backward")
                }
                .accessibilityIdentifier("mount.takeBackControl")
            }
        } header: {
            Text("Control")
        } footer: {
            Text("The player you give control to can ride \(state.mount.name) and roll its attacks on their phone. Take it back whenever you like.")
        }
    }

    // MARK: Attacks

    @ViewBuilder
    private func attacks(_ state: MountState, campaign: Campaign, isDM: Bool) -> some View {
        if let creature = model.creatureLibrary.catalog.creature(id: state.mount.creatureID) {
            let multiattacks = creature.multiattacks
            let options = creature.attackOptions
            ThemedSection {
                ForEach(multiattacks) { multiattack in
                    let limited = limitedFeature(multiattack.name, in: creature)
                    attackButton(multiattack.name,
                                 detail: [multiattack.summary, limited.flatMap { state.usesLeftText(of: $0) }]
                                    .compactMap { $0 }.joined(separator: " · "),
                                 identifier: "mount.multiattack.\(multiattack.name)",
                                 usedUp: limited.map { !state.canUse($0) } ?? false) {
                        chooseMode(for: multiattack.name, state: state) { mode in
                            rollMultiattack(multiattack, mode: mode, state: state, isDM: isDM, spending: limited)
                        }
                    }
                }
                ForEach(options) { attack in
                    let limited = limitedFeature(attack.name, in: creature)
                    attackButton(attack.name,
                                 detail: [attack.attackBonus.map(AbilityScores.signed).map { "\($0) to hit" } ?? attack.saveText,
                                          attack.damage.map { [$0.text, attack.damageType].compactMap { $0 }.joined(separator: " ") },
                                          limited.flatMap { state.usesLeftText(of: $0) }]
                                    .compactMap { $0 }.joined(separator: " · "),
                                 identifier: "mount.attack.\(attack.name)",
                                 usedUp: limited.map { !state.canUse($0) } ?? false) {
                        if attack.attackBonus == nil {
                            rollAttack(attack, mode: .normal, state: state, isDM: isDM, spending: limited)
                        } else {
                            chooseMode(for: attack.name, state: state) { mode in
                                rollAttack(attack, mode: mode, state: state, isDM: isDM, spending: limited)
                            }
                        }
                    }
                }
                if multiattacks.isEmpty && options.isEmpty {
                    Text("Nothing to roll. Set its actions up as attacks in Library > Custom creatures.")
                        .font(.serif(.footnote))
                        .foregroundStyle(Theme.inkSoft)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Saving throws").font(.serifBold(.subheadline))
                    SavingThrowButtons(saves: creature.savingThrowOptions, identifierPrefix: "mount.save") { save in
                        chooseMode(for: "\(save.ability.name) save", state: state) { mode in
                            rollSave(save, mode: mode, state: state, isDM: isDM)
                        }
                    }
                }
                if let lastRoll {
                    Text(lastRoll)
                        .font(.serif(.subheadline))
                        .accessibilityIdentifier("mount.lastRoll")
                    if isDM {
                        Button {
                            Task { _ = await model.shareInPartyChat(lastRoll, inCampaign: code) }
                        } label: {
                            Label("Share in party chat", systemImage: "bubble.left")
                        }
                        .accessibilityIdentifier("mount.shareRoll")
                    }
                }
            } header: {
                Text("Attacks and saves")
            } footer: {
                if state.riderID != nil && state.control == .controlled {
                    Text("While ridden as a controlled mount it can only Dash, Disengage or Dodge.")
                } else {
                    Text(isDM ? "Rolls stay on your phone unless you share them." : "Your rolls go to the party chat.")
                }
            }
        }
    }

    private func attackButton(_ name: String, detail: String, identifier: String, usedUp: Bool = false,
                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.serifBold(.body)).foregroundStyle(Theme.ink)
                    if !detail.isEmpty {
                        Text(detail).font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
                    }
                    if usedUp {
                        Text("No uses left").font(.serif(.caption)).foregroundStyle(Theme.crimson)
                    }
                }
                Spacer()
                Image(systemName: "dice").foregroundStyle(Theme.crimson).accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .disabled(usedUp || isWorking)
        .accessibilityIdentifier(identifier)
    }

    /// The trait or action called `name` when it has limited uses.
    private func limitedFeature(_ name: String, in creature: Creature) -> CreatureFeature? {
        creature.feature(named: name).flatMap { $0.limitedUses == nil ? nil : $0 }
    }

    /// Spends a use after a roll that counted.
    private func spend(_ feature: CreatureFeature?, state: MountState) async {
        guard let feature else { return }
        await run { try await model.campaigns.useMountFeature(feature, of: state.id, inCampaign: code) }
    }

    // MARK: Limited uses

    /// Every limited trait, action, bonus action and reaction: pips and how many are left, a Use button for those
    /// that aren't roll buttons, for the DM a way to give one back, and rest buttons for whoever controls it.
    @ViewBuilder
    private func limitedUses(_ state: MountState, isDM: Bool, canUse: Bool) -> some View {
        if let creature = model.creatureLibrary.catalog.creature(id: state.mount.creatureID), !creature.limitedFeatures.isEmpty {
            let rolled = Set((creature.attackOptions.map(\.name) + creature.multiattacks.map(\.name)).map(MountState.useKey))
            ThemedSection {
                ForEach(creature.limitedFeatures, id: \.name) { feature in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(feature.name).font(.serifBold(.body)).foregroundStyle(Theme.ink)
                            UsePips(name: feature.name, left: state.usesLeft(of: feature) ?? 0,
                                    limit: feature.limitedUses ?? 0, canGiveBack: isDM && !isWorking) {
                                Task { await run { try await model.campaigns.giveBackMountUse(feature, of: state.id, inCampaign: code) } }
                            }
                            if let text = feature.usesText {
                                Text(text).font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
                            }
                            Text(state.usesLeftText(of: feature) ?? "")
                                .font(.serif(.caption))
                                .foregroundStyle(state.canUse(feature) ? Theme.inkSoft : Theme.crimson)
                                .accessibilityIdentifier("mount.usesLeft.\(feature.name)")
                        }
                        Spacer()
                        if isDM, let left = state.usesLeft(of: feature), let limit = feature.limitedUses, left < limit {
                            Button {
                                Task { await run { try await model.campaigns.giveBackMountUse(feature, of: state.id, inCampaign: code) } }
                            } label: {
                                Image(systemName: "arrow.uturn.backward.circle")
                            }
                            .accessibilityLabel("Give back a use of \(feature.name)")
                            .accessibilityIdentifier("mount.giveBackUse.\(feature.name)")
                        }
                        if canUse && !rolled.contains(MountState.useKey(feature.name)) {
                            Button("Use") {
                                Task { await spend(feature, state: state) }
                            }
                            .disabled(!state.canUse(feature) || isWorking)
                            .accessibilityIdentifier("mount.use.\(feature.name)")
                        }
                    }
                    .buttonStyle(.borderless)
                }
                if canUse {
                    HStack {
                        Button {
                            Task { await run { try await model.restCreatures(.shortRest, holderID: state.id.uuidString,
                                                                             name: state.mount.name, inCampaign: code) } }
                        } label: {
                            Label("Short rest", systemImage: "tent")
                        }
                        .accessibilityIdentifier("mount.shortRest")
                        Spacer()
                        Button {
                            Task { await run { try await model.restCreatures(.longRest, holderID: state.id.uuidString,
                                                                             name: state.mount.name, inCampaign: code) } }
                        } label: {
                            Label("Long rest", systemImage: "moon.zzz")
                        }
                        .accessibilityIdentifier("mount.longRest")
                    }
                    .buttonStyle(.borderless)
                    .disabled(isWorking)
                }
            } header: {
                Text("Limited uses")
            } footer: {
                Text("Rests give uses back as each one says (a long rest heals it too). Attack buttons count their own uses when you roll them. Only the DM gives uses back outside a rest; players' rests show in the party chat.")
            }
        }
    }

    /// Normal, advantage or disadvantage.
    private func chooseMode(for name: String, state: MountState, roll: @escaping (RollMode) -> Void) {
        dialogs.present(ThemedDialog(
            title: "\(state.mount.name): \(name)",
            message: nil,
            systemImage: "dice",
            buttons: RollMode.allCases.map { mode in
                DialogButton(title: mode.title, role: mode == .normal ? .primary : .standard,
                             identifier: "mount.attackMode.\(mode.rawValue)") { roll(mode) }
            },
            identifier: "mount.attackDialog"
        ))
    }

    private func rollAttack(_ attack: AttackOption, mode: RollMode, state: MountState, isDM: Bool,
                            spending feature: CreatureFeature? = nil) {
        let name = state.mount.name
        Task {
            guard let choice = await dialogs.rollDice("\(name): \(attack.name)",
                                                      dice: model.creatureAttackDice(attack, mode: mode)) else { return }
            let text = model.rollCreatureAttack(attack, by: name, mode: mode, roller: choice.roller)
            await spend(feature, state: state)
            await show(text, isDM: isDM)
        }
    }

    private func rollSave(_ save: CreatureSave, mode: RollMode, state: MountState, isDM: Bool) {
        let name = state.mount.name
        Task {
            guard let choice = await dialogs.rollDice("\(name): \(save.ability.name) save",
                                                      dice: model.creatureSaveDice(save, mode: mode)) else { return }
            let text = model.rollCreatureSave(save, by: name, mode: mode, roller: choice.roller)
            await show(text, isDM: isDM)
        }
    }

    private func rollMultiattack(_ multiattack: CreatureMultiattack, mode: RollMode, state: MountState, isDM: Bool,
                                 spending feature: CreatureFeature? = nil) {
        let name = state.mount.name
        let modes = Array(repeating: mode, count: multiattack.attacks.count)
        Task {
            guard let choice = await dialogs.rollDice("\(name): \(multiattack.name)",
                                                      dice: model.creatureMultiattackDice(multiattack, modes: modes)) else { return }
            let text = model.rollCreatureMultiattack(multiattack, by: name, modes: modes, roller: choice.roller)
            await spend(feature, state: state)
            await show(text, isDM: isDM)
        }
    }

    /// The DM keeps the roll on their phone (with a Share button); a player's goes to the party chat.
    private func show(_ text: String, isDM: Bool) async {
        lastRoll = text
        if !isDM { _ = await model.shareInPartyChat(text, inCampaign: code) }
    }

    // MARK: Riding

    @ViewBuilder
    private func riding(_ state: MountState, campaign: Campaign, isDM: Bool, me: String) -> some View {
        let canRide = campaign.player(id: me) != nil && state.mount.isUsable(by: me)
        let isMine = state.riderID == me
        ThemedSection {
            Text(ridingStatus(state, campaign: campaign))
                .font(.serifBold(.headline))
                .accessibilityIdentifier("mount.rider")
            if let thrown = state.thrownRiderID, state.riderID == nil {
                Text("\(state.mount.name) dropped to 0 hit points: \(MountText.characterName(thrown, in: campaign)) fell off and landed prone.")
                    .font(.serif(.subheadline))
                    .foregroundStyle(Theme.crimson)
                    .accessibilityIdentifier("mount.thrown")
            }
            if isMine || (canRide && state.riderID == nil) || isDM {
                Picker("Control", selection: $control) {
                    ForEach(MountControl.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("mount.control")
                .onChange(of: control) { _, newValue in
                    // Already riding: switching changes how it's controlled straight away.
                    guard let rider = state.riderID, newValue != state.control, isMine || isDM else { return }
                    Task { await run { try await model.campaigns.ride(mountID, control: newValue, rider: rider, inCampaign: code) } }
                }
                Text(control.rule)
                    .font(.serif(.footnote))
                    .foregroundStyle(Theme.inkSoft)
                    .accessibilityIdentifier("mount.controlRule")
            }
            if isMine {
                Button {
                    Task { await run { try await model.campaigns.dismount(mountID, inCampaign: code) } }
                } label: {
                    Label("Dismount", systemImage: "arrow.down.to.line").frame(maxWidth: .infinity)
                }
                .buttonStyle(ParchmentButtonStyle(kind: .secondary))
                .disabled(isWorking)
                .listRowBackground(Color.clear)
                .accessibilityIdentifier("mount.dismount")
            } else if canRide && state.riderID == nil {
                Button {
                    Task { await run { try await model.campaigns.ride(mountID, control: control, inCampaign: code) } }
                } label: {
                    Label("Mount \(state.mount.name)", systemImage: "figure.equestrian.sports").frame(maxWidth: .infinity)
                }
                .buttonStyle(ParchmentButtonStyle(kind: .primary))
                .disabled(state.isDown || isWorking)
                .listRowBackground(Color.clear)
                .accessibilityIdentifier("mount.ride")
            }
            if isDM {
                dmRiderControls(state, campaign: campaign)
            }
        } header: {
            Text("Riding")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                Text("Getting on or off costs half your speed, once per move. If \(state.mount.name) is knocked prone or drops to 0 HP, its rider falls off and lands prone.")
                if let warning = state.mount.sizeWarning {
                    Text(warning).foregroundStyle(Theme.crimson).accessibilityIdentifier("mount.sizeWarning")
                }
                if !canRide && !isDM {
                    Text(state.mount.controllerID.map { "\(MountText.characterName($0, in: campaign)) controls \(state.mount.name), so only they can get on." }
                         ?? "The Dungeon Master controls \(state.mount.name). Ask them to give you control to ride it.")
                }
            }
        }
    }

    /// The DM can put anyone in the saddle, or take the rider off.
    @ViewBuilder
    private func dmRiderControls(_ state: MountState, campaign: Campaign) -> some View {
        let riders = campaign.players.filter { $0.id != state.riderID }
        if !riders.isEmpty && !state.isDown {
            Menu {
                ForEach(riders) { player in
                    Button(player.character?.name ?? player.name) {
                        Task { await run { try await model.campaigns.ride(mountID, control: control, rider: player.id, inCampaign: code) } }
                    }
                }
            } label: {
                Label(state.riderID == nil ? "Put a rider in the saddle" : "Change rider", systemImage: "person.badge.plus")
            }
            .accessibilityIdentifier("mount.chooseRider")
        }
        if state.riderID != nil {
            Button {
                Task { await run { try await model.campaigns.dismount(mountID, inCampaign: code) } }
            } label: {
                Label("Take the rider off", systemImage: "arrow.down.to.line")
            }
            .accessibilityIdentifier("mount.dmDismount")
        }
    }

    private func ridingStatus(_ state: MountState, campaign: Campaign) -> String {
        guard let rider = state.riderID else { return state.isDown ? "Down: nobody can ride it" : "Nobody is riding" }
        let speed = state.mount.walkingSpeed.map { " · speed \($0) ft." } ?? ""
        return "\(MountText.characterName(rider, in: campaign)) is riding\(speed)"
    }

    // MARK: Saddlebags

    @ViewBuilder
    private func saddlebags(_ state: MountState, campaign: Campaign, isDM: Bool, me: String) -> some View {
        // The saddlebags are the whole group's.
        let canUse = isDM || campaign.player(id: me) != nil
        let catalog = model.itemCatalog(inCampaign: code)
        let load = state.load(catalog: catalog)
        ThemedSection {
            if state.saddlebags.isEmpty {
                Text("Empty").foregroundStyle(Theme.inkSoft).accessibilityIdentifier("saddlebags.empty")
            }
            // Named from the Library and the campaign's items, so a renamed item shows its new name here too.
            ForEach(state.saddlebags(namedFrom: catalog)) { entry in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.quantity > 1 ? "\(entry.name) ×\(entry.quantity)" : entry.name)
                        if let weight = catalog.item(id: entry.itemID)?.weightText {
                            Text(weight).font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("saddlebags.item.\(entry.itemID)")
                    Spacer()
                    if canUse {
                        takeButton(entry, campaign: campaign, isDM: isDM, me: me)
                        Button {
                            Task {
                                await run {
                                    try await model.campaigns.removeFromSaddlebags(itemID: entry.itemID, quantity: 1,
                                                                                   mount: mountID, inCampaign: code)
                                }
                            }
                        } label: {
                            Image(systemName: "trash")
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Throw away one \(entry.name)")
                        .accessibilityIdentifier("saddlebags.remove.\(entry.itemID)")
                    }
                }
            }
            if canUse {
                Button {
                    puttingIn = true
                } label: {
                    Label("Put items in", systemImage: "arrow.down.bag")
                }
                .accessibilityIdentifier("saddlebags.putIn")
            }
            if isDM {
                Button {
                    isAddingFromLibrary = true
                } label: {
                    Label("Add from the Library", systemImage: "plus")
                }
                .accessibilityIdentifier("saddlebags.add")
            }
        } header: {
            Text("Saddlebags")
        } footer: {
            Text(carryingText(state.mount, load: load))
                .accessibilityIdentifier("saddlebags.capacity")
        }
    }

    @ViewBuilder
    private func takeButton(_ entry: InventoryEntry, campaign: Campaign, isDM: Bool, me: String) -> some View {
        if isDM {
            Menu {
                ForEach(campaign.players) { player in
                    Button("Give to \(player.character?.name ?? player.name)") {
                        Task { await take(entry, to: player.id) }
                    }
                }
            } label: {
                Text("Take").font(.serif(.subheadline))
            }
            .disabled(campaign.players.isEmpty)
            .accessibilityIdentifier("saddlebags.take.\(entry.itemID)")
        } else {
            Button("Take") {
                Task { await take(entry, to: me) }
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("saddlebags.take.\(entry.itemID)")
        }
    }

    private func take(_ entry: InventoryEntry, to playerID: String) async {
        await run {
            try await model.campaigns.takeFromSaddlebags(itemID: entry.itemID, quantity: 1, to: playerID,
                                                         mount: mountID, inCampaign: code)
        }
    }

    /// e.g. "Carrying 30 of 480 lb. It can push, drag or lift 960 lb, and pull 2,400 lb in a cart."
    private func carryingText(_ mount: Mount, load: Double) -> String {
        let loadText = load.formatted(.number.precision(.fractionLength(0...1)))
        var text = "Carrying \(loadText) of \(mount.carryingCapacity.formatted()) lb"
        if mount.isBeastOfBurden { text += " (a beast of burden carries like a size bigger)" }
        text += ". It can push, drag or lift \(mount.pushDragLift.formatted()) lb, and pull \(mount.pullingCapacity.formatted()) lb in a cart."
        if load > Double(mount.carryingCapacity) { text += " It's carrying too much to move." }
        return text
    }

    // MARK: Helpers

    @ViewBuilder
    private func hitPointSheet(_ entry: Entry, state: MountState) -> some View {
        switch entry {
        case .damage:
            NumberEntrySheet(title: "Damage \(state.mount.name)", prompt: "Damage", confirmTitle: "Deal") { amount in
                guard amount > 0 else { throw MountError.invalidAmount }
                _ = try await model.campaigns.changeMountHitPoints(mountID, by: -amount, inCampaign: code)
            }
        case .heal:
            NumberEntrySheet(title: "Heal \(state.mount.name)", prompt: "Hit points", confirmTitle: "Heal") { amount in
                guard amount > 0 else { throw MountError.invalidAmount }
                _ = try await model.campaigns.changeMountHitPoints(mountID, by: amount, inCampaign: code)
            }
        }
    }

    private func confirmRelease(_ state: MountState) {
        dialogs.present(ThemedDialog(
            title: "Take \(state.mount.name) away?",
            message: "It leaves the party, with whatever is in its saddlebags.",
            systemImage: "trash",
            buttons: [DialogButton(title: "Take it away", systemImage: "trash", role: .destructive, identifier: "mount.confirmRelease") {
                Task {
                    await run { try await model.campaigns.releaseMount(mountID, inCampaign: code) }
                    if errorMessage == nil { dismiss() }
                }
            }],
            identifier: "mount.releaseDialog"
        ))
    }

    private func run(_ action: () async throws -> Campaign) async {
        isWorking = true
        defer { isWorking = false }
        do {
            _ = try await action()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Moves items from a character's inventory into a mount's saddlebags. Players pack their own items;
/// the DM picks whose.
struct SaddlebagPackingSheet: View {
    let code: String
    let mountID: UUID

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var playerID: String?
    @State private var errorMessage: String?

    var body: some View {
        let manager = model.campaigns
        NavigationStack {
            List {
                if let campaign = manager.campaign(code: code), let state = campaign.mount(id: mountID) {
                    let isDM = manager.role(in: campaign) == .dungeonMaster
                    let choices = isDM ? campaign.players : campaign.players.filter { $0.id == manager.me.id }
                    let selected = playerID ?? choices.first?.id
                    if let errorMessage {
                        Text(errorMessage).foregroundStyle(Theme.crimson).parchmentRow()
                    }
                    if isDM && choices.count > 1 {
                        ThemedSection {
                            Picker("From", selection: Binding(get: { selected ?? "" }, set: { playerID = $0 })) {
                                ForEach(choices) { Text($0.character?.name ?? $0.name).tag($0.id) }
                            }
                            .accessibilityIdentifier("saddlebags.from")
                        }
                    }
                    let items = selected.map { campaign.inventory(of: $0, namedFrom: model.itemLibrary.catalog) } ?? []
                    ThemedSection {
                        if items.isEmpty {
                            Text("Nothing in the inventory to pack.").foregroundStyle(Theme.inkSoft)
                        }
                        ForEach(items) { entry in
                            HStack {
                                Text(entry.quantity > 1 ? "\(entry.name) ×\(entry.quantity)" : entry.name)
                                Spacer()
                                Button("Pack 1") { Task { await pack(entry, quantity: 1, from: selected) } }
                                    .buttonStyle(.bordered)
                                    .accessibilityIdentifier("saddlebags.pack.\(entry.itemID)")
                                if entry.quantity > 1 {
                                    Button("All") { Task { await pack(entry, quantity: entry.quantity, from: selected) } }
                                        .buttonStyle(.borderless)
                                        .accessibilityIdentifier("saddlebags.packAll.\(entry.itemID)")
                                }
                            }
                        }
                    } header: {
                        Text("Inventory")
                    } footer: {
                        Text("Packed items leave the character's inventory and go into \(state.mount.name)'s saddlebags. Unequip worn or held items first.")
                    }
                } else {
                    Text("This mount is no longer with the party.").parchmentRow()
                }
            }
            .navigationTitle("Pack the saddlebags")
            .parchmentScreen()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("saddlebags.done")
                }
            }
        }
    }

    private func pack(_ entry: InventoryEntry, quantity: Int, from playerID: String?) async {
        guard let playerID else { return }
        do {
            _ = try await model.campaigns.putInSaddlebags(itemID: entry.itemID, quantity: quantity, from: playerID,
                                                          mount: mountID, inCampaign: code)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// The DM picks a Library creature to become a mount, names it and says whose it is.
struct GiveMountSheet: View {
    let code: String

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var chosen: Creature?

    var body: some View {
        NavigationStack {
            Group {
                if let chosen {
                    MountForm(code: code, creature: chosen, mount: nil) { dismiss() }
                } else {
                    picker
                }
            }
            .parchmentScreen()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                        .accessibilityIdentifier("giveMount.cancel")
                }
            }
        }
    }

    /// The creator's mounts from Library > Custom creatures > Mounts.
    private var picker: some View {
        let mounts = model.creatureLibrary.catalog.customMounts(matching: query)
        return List {
            ThemedSection {
                if mounts.isEmpty {
                    Text(query.isEmpty ? "No mounts yet. Add them in Library > Custom creatures > Mounts."
                                       : "No mounts match \"\(query)\".")
                        .font(.serif(.footnote))
                        .foregroundStyle(Theme.inkSoft)
                        .accessibilityIdentifier("giveMount.none")
                }
                ForEach(mounts) { creatureRow($0) }
            } header: {
                Text("Mounts")
            } footer: {
                Text("A mount must be at least one size larger than its rider.")
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search mounts")
        .navigationTitle("Give a mount")
    }

    private func creatureRow(_ creature: Creature) -> some View {
        Button {
            chosen = creature
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(creature.name).foregroundStyle(Theme.ink)
                    Text([creature.size.title, "\(creature.hitPoints) HP", creature.speed,
                          creature.mount.map { "max level \($0.maxLevel)" }].compactMap { $0 }.joined(separator: " · "))
                        .font(.serif(.caption))
                        .foregroundStyle(Theme.inkSoft)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Theme.inkSoft).accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("giveMount.creature.\(creature.id)")
    }
}

/// Changes a mount's name, controller and notes.
struct MountEditorSheet: View {
    let code: String
    let mount: Mount

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            MountForm(code: code, creature: model.creatureLibrary.catalog.creature(id: mount.creatureID), mount: mount) {
                dismiss()
            }
            .parchmentScreen()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
            }
        }
    }
}

/// The name, controller and notes for a new mount (from `creature`) or an existing one (`mount`).
struct MountForm: View {
    let code: String
    let creature: Creature?
    let mount: Mount?
    let done: () -> Void

    @Environment(AppModel.self) private var model
    @State private var name = ""
    @State private var controllerID = ""
    @State private var notes = ""
    @State private var startingXP = ""
    @State private var errorMessage: String?
    @State private var isSaving = false
    @State private var loaded = false

    var body: some View {
        let campaign = model.campaigns.campaign(code: code)
        List {
            ThemedSection {
                TextField(creature?.name ?? mount?.creatureName ?? "Name", text: $name)
                    .accessibilityIdentifier("mountForm.name")
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(Theme.crimson).accessibilityIdentifier("mountForm.error")
                }
            } header: {
                Text("Name")
            } footer: {
                Text("What the party calls it, e.g. Bramble. Leave it empty to call it \(creature?.name ?? mount?.creatureName ?? "after the creature").")
            }
            ThemedSection {
                Picker("Controlled by", selection: $controllerID) {
                    Text("Dungeon Master").tag("")
                    ForEach(campaign?.players ?? []) { player in
                        Text(player.character?.name ?? player.name).tag(player.id)
                    }
                }
                .accessibilityIdentifier("mountForm.controller")
            } header: {
                Text("Control")
            } footer: {
                Text("The mount belongs to the whole group. Whoever controls it rides it and rolls its attacks. You can hand control over and take it back on the mount's page.")
            }
            if mount == nil, let creature {
                let progression = creature.mount ?? .default
                let xp = Int(startingXP.trimmingCharacters(in: .whitespaces)) ?? 0
                ThemedSection {
                    TextField("0", text: $startingXP)
                        .keyboardType(.numberPad)
                        .accessibilityIdentifier("mountForm.startingXP")
                } header: {
                    Text("Starting XP")
                } footer: {
                    Text("For a mount that has already seen some action: \(progression.progress(experience: max(0, xp)).text). It starts at level \(progression.level(forExperience: max(0, xp))).")
                }
            }
            ThemedSection("Notes") {
                TextField("e.g. Spooks at loud noises", text: $notes, axis: .vertical)
                    .lineLimit(2...5)
                    .accessibilityIdentifier("mountForm.notes")
            }
            if let creature, mount == nil {
                ThemedSection {
                    Text("\(creature.size.title) \(creature.type.title.lowercased()) · AC \(creature.armorClass) · \(creature.hitPoints) HP · Speed \(creature.speed)")
                        .font(.serif(.subheadline))
                    if let warning = Mount(creature).sizeWarning {
                        Text(warning).font(.serif(.footnote)).foregroundStyle(Theme.crimson)
                    }
                } header: {
                    Text(creature.name)
                }
            }
            Button {
                Task { await save() }
            } label: {
                Text(mount == nil ? "Give mount" : "Save").frame(maxWidth: .infinity)
            }
            .buttonStyle(ParchmentButtonStyle(kind: .primary))
            .disabled(isSaving)
            .listRowBackground(Color.clear)
            .accessibilityIdentifier("mountForm.save")
        }
        .navigationTitle(mount == nil ? "New mount" : "Edit \(mount?.name ?? "mount")")
        .onAppear {
            guard !loaded else { return }
            loaded = true
            name = mount?.name ?? ""
            controllerID = mount?.controllerID ?? ""
            notes = mount?.notes ?? ""
        }
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        do {
            let controller = controllerID.isEmpty ? nil : controllerID
            if var mount {
                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                mount.name = trimmed.isEmpty ? mount.creatureName : trimmed
                mount.controllerID = controller
                mount.notes = notes
                _ = try await model.campaigns.saveMount(mount, inCampaign: code)
            } else if let creature {
                var new = Mount(creature, name: name, controllerID: controller)
                new.notes = notes
                _ = try await model.campaigns.saveMount(new, inCampaign: code)
                if let xp = Int(startingXP.trimmingCharacters(in: .whitespaces)), xp > 0 {
                    _ = try await model.campaigns.awardMountExperience(xp, to: new.id, inCampaign: code)
                }
            }
            done()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
