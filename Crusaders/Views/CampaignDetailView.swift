import SwiftUI
import CrusadersKit

/// One campaign, in tabs: Party (code, DM, players and their characters), Inventory, Combat, Mounts and Chat.
/// On a big display (iPhone Duo opened) the party chat sits beside the tabs, so the DM can run combat
/// and talk to the table at once.
struct CampaignDetailView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case party = "Party"
        case inventory = "Inventory"
        case combat = "Combat"
        case mounts = "Mounts"
        case chat = "Chat"
        var id: String { rawValue }
    }

    let code: String
    @Environment(AppModel.self) private var model
    @Environment(\.dialogs) private var dialogs
    @Environment(\.dismiss) private var dismiss
    @State private var addingTo: CampaignMember?
    @State private var errorMessage: String?
    @State private var choosingBase: BaseChoice?
    @State private var combatAction: CombatAction?
    /// Damage or healing a player is typing in for an ally the DM handed them.
    @State private var allyEntry: BattleScreen.Entry?
    @State private var coinAction: CoinAction?
    @State private var campaignItemRoute: CampaignItemRoute?
    @State private var showsBattle = false
    @State private var showsTable = false

    /// How often an open campaign checks for changes, such as a fight starting or a player's initiative.
    static let refreshInterval: Duration = .seconds(10)

    /// A magic item like "Armor, +1" waiting for the player to say which armour or weapon it is.
    struct BaseChoice: Identifiable {
        let itemID: String
        let itemName: String
        let playerID: String
        let options: [EquipmentItem]
        var id: String { "\(playerID)-\(itemID)" }
    }

    var body: some View {
        let manager = model.campaigns
        if let campaign = manager.campaign(code: code) {
            AdaptiveColumns(minimumWidth: 700) {
                tabs(campaign, manager: manager)
            } primary: {
                tabs(campaign, manager: manager)
            } secondary: {
                CampaignChatView(code: code, channel: .party, isEmbedded: true)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("campaign.sideChat")
            }
            .navigationTitle(campaign.name)
            .parchmentScreen()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // The DM's table dashboard: cut scenes, music, lights and the sound for everyone's rolls.
                if manager.role(in: campaign) == .dungeonMaster {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            showsTable = true
                        } label: {
                            Label("Table", systemImage: model.tableAudio.hubCampaignCode == code
                                  ? "speaker.wave.3.fill" : "theatermasks")
                        }
                        .accessibilityIdentifier("campaign.table")
                    }
                }
                // The DM's shortcut back into the fight from any tab, e.g. after reading rolls in Chat.
                if manager.role(in: campaign) == .dungeonMaster, campaign.activeFight != nil {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            showsBattle = true
                        } label: {
                            Label("Fight", systemImage: "flame")
                        }
                        .accessibilityIdentifier("campaign.openFight")
                    }
                }
            }
            .navigationDestination(isPresented: $showsBattle) {
                BattleScreen(code: code)
            }
            .navigationDestination(isPresented: $showsTable) {
                TableDashboardView(code: code)
            }
            .task(id: code) {
                // The DM's phone picks up playing the table's sounds where it left off.
                model.resumeTableSoundsIfNeeded(inCampaign: code)
                while !Task.isCancelled {
                    try? await Task.sleep(for: Self.refreshInterval)
                    if Task.isCancelled { break }
                    await manager.refresh(code: code)
                }
            }
            // A player is asked to roll initiative once, as soon as a fight starts.
            .task(id: model.needsInitiative(inCampaign: code)?.id) {
                guard let fight = model.needsInitiative(inCampaign: code),
                      !model.initiativePrompted.contains(fight.id) else { return }
                model.initiativePrompted.insert(fight.id)
                await rollInitiative()
            }
            .sheet(item: $addingTo) { player in
                InventoryItemPicker(player: player, campaignItems: campaign.customItems) { item, quantity in
                    _ = try await model.addItem(item, quantity: quantity, to: player.id, inCampaign: code)
                }
                .dialogHost()
            }
            // Whenever the character's max HP or AC changes (gear, a level-up, a potion), the DM's screen hears about it.
            .task(id: model.statusToReport(inCampaign: code)) {
                await model.reportStatus(inCampaign: code)
                // And the character's name and level for everyone's party list (changed since joining, maybe offline).
                if let characterID = campaign.player(id: manager.me.id)?.character?.id {
                    await model.syncCharacterToCampaigns(characterID)
                }
            }
            // What the character has left, so the DM can give a use back (only the DM can, in a campaign).
            .task(id: model.usesToReport(inCampaign: code)) {
                await model.reportUses(inCampaign: code)
            }
            // The DM's long rests and XP awards reach the character on this phone, once each.
            .task(id: campaign.combatEvents.count) {
                let notes = model.applyCampaignEvents(inCampaign: code)
                if !notes.isEmpty {
                    dialogs.present(.notice("From the Dungeon Master", message: notes.joined(separator: "\n"),
                                            systemImage: "star", identifier: "campaign.awards"))
                }
            }
            .task(id: campaign.coinChanges.count) {
                await model.bringImportedCoins(inCampaign: code)
            }
            .task(id: campaign.portraitChanges.count) {
                await model.sharePicture(inCampaign: code)
            }
            .sheet(item: $allyEntry) { entry in
                allyEntrySheet(entry)
                    .dialogHost()
            }
            .sheet(item: $combatAction) { action in
                CombatAmountSheet(action: action) { amount, type in
                    switch action.kind {
                    case .damage: try await model.campaigns.dealDamage(amount, type: type, to: action.player.id, inCampaign: code)
                    case .heal: try await model.campaigns.heal(amount, for: action.player.id, inCampaign: code)
                    case .temporary: try await model.campaigns.giveTemporaryHitPoints(amount, to: action.player.id, inCampaign: code)
                    }
                }
                .dialogHost()
            }
            .sheet(item: $coinAction) { action in
                CoinAmountSheet(action: action) { amount, coin in
                    switch action.kind {
                    case .give: try await model.campaigns.giveCoins(amount, of: coin, to: action.player.id, inCampaign: code)
                    case .spend: try await model.campaigns.spend(Cost(amount: amount, coin: coin), for: action.player.id, inCampaign: code)
                    }
                }
                .dialogHost()
            }
            .sheet(item: $campaignItemRoute) { route in
                CampaignItemsSection.sheet(for: route, campaign: campaign) { campaignItemRoute = $0 }
                    .dialogHost()
            }
            .sheet(item: $choosingBase) { choice in
                BaseItemPicker(choice: choice) { base in
                    await equip(choice, as: base)
                }
                .dialogHost()
            }
        } else {
            ContentUnavailableView("Campaign not found", systemImage: "map")
                .parchmentScreen()
        }
    }

    /// The tab picker and the open tab. The open tab is kept in the model, so it survives fold and unfold.
    private func tabs(_ campaign: Campaign, manager: CampaignManager) -> some View {
        List {
                Section {
                    Picker("View", selection: tabBinding) {
                        ForEach(Tab.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("campaign.tabs")
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())

                if let errorMessage {
                    Text(errorMessage)
                        .foregroundStyle(Theme.crimson)
                        .accessibilityIdentifier("campaign.error")
                        .parchmentRow()
                }

                switch tab {
                case .party: party(campaign, manager: manager)
                case .inventory: inventory(campaign, manager: manager)
                case .combat: combat(campaign, manager: manager)
                case .mounts: MountsSection(campaign: campaign)
                case .chat: chats(campaign, manager: manager)
                }
            }
            .refreshable { await manager.refresh() }
    }

    private var tab: Tab {
        model.campaignTabs[code].flatMap(Tab.init(rawValue:)) ?? .party
    }

    private var tabBinding: Binding<Tab> {
        Binding(get: { tab }, set: { model.campaignTabs[code] = $0.rawValue })
    }

    // MARK: - Party

    @ViewBuilder
    private func party(_ campaign: Campaign, manager: CampaignManager) -> some View {
        ThemedSection {
            VStack(spacing: 8) {
                Text("Join code").font(.serif(.subheadline)).foregroundStyle(Theme.inkSoft)
                Text(JoinCode.display(campaign.joinCode))
                    .font(.joinCode)
                    .accessibilityIdentifier("campaign.code")
                ShareLink(
                    item: "Join my Crusaders campaign \"\(campaign.name)\" with code \(campaign.joinCode)",
                    preview: SharePreview(campaign.name)
                ) {
                    Label("Share code", systemImage: "square.and.arrow.up")
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
        } footer: {
            Text(manager.role(in: campaign) == .dungeonMaster
                 ? "Players enter this code in Join campaign."
                 : "You joined as a player.")
        }

        ThemedSection("Dungeon Master") {
            memberRow(campaign.dungeonMaster, isMe: campaign.dungeonMaster.id == manager.me.id)
        }

        ThemedSection("Players") {
            if campaign.players.isEmpty {
                Text("No players yet. Share the code to invite your party.")
                    .foregroundStyle(Theme.inkSoft)
            }
            ForEach(campaign.players) { player in
                memberRow(player, isMe: player.id == manager.me.id, picture: campaign.picture(of: player.id))
            }
        }

        // The DM's own maps, session notes, narrative plan and player notes. Players never see it.
        // Below the party, so the code, the DM and the players stay at the top of the page.
        if manager.role(in: campaign) == .dungeonMaster {
            DungeonMasterLibrarySection(campaign: campaign)
        }

        if !manager.isShared {
            ThemedSection {
                Text("Until iCloud is switched on, campaigns stay on this phone, so friends can't join yet. Try joining the sample campaign with code \(JoinCode.display(InMemoryCampaignDirectory.sampleCode)).")
                    .font(.serif(.footnote))
                    .foregroundStyle(Theme.inkSoft)
            }
        }

        let isDM = manager.role(in: campaign) == .dungeonMaster
        ThemedSection {
            Button(role: .destructive) {
                confirmLeaving(campaign, isDM: isDM)
            } label: {
                Label(isDM ? "Delete campaign" : "Leave campaign",
                      systemImage: isDM ? "trash" : "rectangle.portrait.and.arrow.right")
            }
            .accessibilityIdentifier("campaign.leave")
        } footer: {
            Text(isDM
                 ? "Deletes it for everyone. Players' phones drop it the next time they refresh."
                 : "You come off the party list. Rejoin with the same code and character to pick up your items again.")
        }
    }

    private func confirmLeaving(_ campaign: Campaign, isDM: Bool) {
        dialogs.present(ThemedDialog(
            title: isDM ? "Delete \(campaign.name)?" : "Leave \(campaign.name)?",
            message: isDM ? "Nobody will be able to open or join it any more. This can't be undone."
                          : "It leaves this phone and the DM's party list.",
            systemImage: isDM ? "trash" : "rectangle.portrait.and.arrow.right",
            buttons: [DialogButton(title: isDM ? "Delete campaign" : "Leave campaign",
                                   systemImage: isDM ? "trash" : "rectangle.portrait.and.arrow.right",
                                   role: .destructive, identifier: "campaign.confirmLeave") {
                Task {
                    do {
                        if isDM {
                            try await model.campaigns.deleteCampaign(code: code)
                        } else {
                            try await model.campaigns.leaveCampaign(code: code)
                        }
                        dismiss()
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
            }],
            identifier: "campaign.leaveDialog"
        ))
    }

    private func memberRow(_ member: CampaignMember, isMe: Bool, picture: Data? = nil) -> some View {
        HStack(spacing: 10) {
            if member.character != nil {
                PictureThumbnail(picture: picture, systemImage: "person.crop.circle", size: 44)
                    .accessibilityIdentifier("campaign.player.picture")
            }
            memberDetails(member, isMe: isMe)
        }
    }

    private func memberDetails(_ member: CampaignMember, isMe: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(member.name)
                if isMe {
                    Text("(you)").foregroundStyle(Theme.inkSoft)
                }
            }
            if let character = member.character {
                Text("\(character.name), \(character.summary)")
                    .font(.serif(.subheadline))
                    .foregroundStyle(Theme.inkSoft)
            }
        }
    }

    // MARK: - Chat

    /// The party chat, then the private chats this person can see (one per player for the DM; their own for a player).
    @ViewBuilder
    private func chats(_ campaign: Campaign, manager: CampaignManager) -> some View {
        let me = manager.me
        let channels = campaign.chatChannels(for: me.id)
        ThemedSection {
            ForEach(channels.filter { $0 == .party }) { channel in
                chatRow(channel, campaign: campaign, me: me)
            }
        } header: {
            Text("Everyone")
        }
        ThemedSection {
            let whispers = channels.filter { $0 != .party }
            if whispers.isEmpty {
                Text("No players yet. Once players join, you can message each of them privately here.")
                    .foregroundStyle(Theme.inkSoft)
            }
            ForEach(whispers) { channel in
                chatRow(channel, campaign: campaign, me: me)
            }
        } header: {
            Text("Private")
        } footer: {
            Text(manager.role(in: campaign) == .dungeonMaster
                 ? "Each private chat is only between you and that player. Use Narrate for things only they experience."
                 : "Only you and the Dungeon Master can read your private chat.")
        }
        .task(id: campaign.players.count) {
            for channel in channels {
                await model.chat.load(channel, campaign: campaign, viewer: me)
            }
        }
    }

    private func chatRow(_ channel: ChatChannel, campaign: Campaign, me: CampaignMember) -> some View {
        NavigationLink {
            CampaignChatView(code: campaign.joinCode, channel: channel)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Label(campaign.chatTitle(channel, for: me.id),
                      systemImage: channel == .party ? "person.3" : "lock")
                    .font(.serifBold(.headline))
                if let last = model.chat.messages(in: channel, campaign: campaign, viewer: me).last {
                    Text(last.isNarration ? last.text : "\(last.senderName): \(last.text)")
                        .font(.serif(.subheadline))
                        .foregroundStyle(Theme.inkSoft)
                        .lineLimit(1)
                }
            }
        }
        .accessibilityIdentifier("chat.channel.\(channel.id)")
    }

    // MARK: - Combat

    /// The round counter, and each character's hit points and effects. The DM deals damage and heals here.
    @ViewBuilder
    private func combat(_ campaign: Campaign, manager: CampaignManager) -> some View {
        let isDM = manager.role(in: campaign) == .dungeonMaster
        let players = isDM ? campaign.players : campaign.players.filter { $0.id == manager.me.id }

        if isDM {
            ThemedSection {
                if let fight = campaign.activeFight {
                    NavigationLink {
                        BattleScreen(code: code)
                    } label: {
                        ActiveFightRow(fight: fight)
                    }
                    .accessibilityIdentifier("combat.activeFight")
                }
                NavigationLink {
                    BattleFoldersView(code: code)
                } label: {
                    Label("Battle folders", systemImage: "folder")
                }
                .accessibilityIdentifier("combat.battleFolders")
            } header: {
                Text("Battles")
            } footer: {
                Text("Plan each session's fights with creatures from the Library, then start one: the creatures roll initiative and the players are asked for theirs.")
            }
        } else if let fight = campaign.activeFight {
            playerFight(fight, me: manager.me, campaign: campaign)
            ForEach(fight.allies(controlledBy: manager.me.id)) { ally in
                if let creature = ally.creature {
                    ThemedSection {
                        CreatureDropDown(code: code, combatant: ally, battleCreature: creature, round: fight.round,
                                         entry: $allyEntry, conditionTarget: .constant(nil), hitEffect: .constant(nil),
                                         errorMessage: $errorMessage,
                                         managesConditions: false)
                    } header: {
                        Text("You run \(ally.name)")
                    } footer: {
                        Text("The DM handed you this NPC ally for the fight. Roll their actions and track their hit points here.")
                    }
                    .accessibilityIdentifier("combat.ally.\(ally.name)")
                }
            }
        }

        ThemedSection {
            Text("Round \(campaign.round)")
                .font(.gothic(.title2))
                .accessibilityIdentifier("combat.round")
            if isDM {
                Button {
                    Task { await run { try await manager.advanceRounds(1, inCampaign: code) } }
                } label: {
                    Label("Next round", systemImage: "forward.end")
                }
                .accessibilityIdentifier("combat.nextRound")
                Button {
                    Task { await run { try await manager.advanceRounds(PotionEffect.minute, inCampaign: code) } }
                } label: {
                    Label("1 minute passes (10 rounds)", systemImage: "clock")
                }
                .accessibilityIdentifier("combat.nextMinute")
                HStack {
                    Button {
                        Task { await run { try await model.restCreatures(.shortRest, inCampaign: code) } }
                    } label: {
                        Label("Short rest", systemImage: "tent")
                    }
                    .accessibilityIdentifier("combat.creaturesShortRest")
                    Spacer()
                    Button {
                        Task { await run { try await model.restCreatures(.longRest, inCampaign: code) } }
                    } label: {
                        Label("Long rest", systemImage: "moon.zzz")
                    }
                    .accessibilityIdentifier("combat.creaturesLongRest")
                }
                .buttonStyle(.borderless)
            }
        } footer: {
            Text(isDM
                 ? "1 round is 6 seconds. Potion effects count down as you move rounds on. Short rest and Long rest give the creatures, NPCs and mounts their limited uses back (a long rest heals the mounts too); players rest from their own sheets."
                 : "1 round is 6 seconds. Potion effects count down as the Dungeon Master moves rounds on.")
        }

        if players.isEmpty {
            Text(isDM ? "No players yet." : "You're not in this campaign's party.")
                .foregroundStyle(Theme.inkSoft)
                .parchmentRow()
        }

        ForEach(players) { player in
            let state = campaign.combatState(of: player.id)
            ThemedSection {
                Text(healthText(for: player, state: state, campaign: campaign, manager: manager))
                    .font(.serifBold(.headline))
                    .accessibilityIdentifier("combat.hp.\(player.id)")
                if let ridden = campaign.mount(riddenBy: player.id) {
                    NavigationLink {
                        MountDetailView(code: code, mountID: ridden.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Label("Riding \(ridden.mount.name) (\(ridden.control.title.lowercased()))",
                                  systemImage: "figure.equestrian.sports")
                            Text("\(ridden.hitPointsText) · AC \(ridden.mount.armorClass) · Speed \(ridden.mount.speed)")
                                .font(.serif(.caption))
                                .foregroundStyle(Theme.inkSoft)
                        }
                    }
                    .accessibilityIdentifier("combat.riding.\(player.id)")
                }
                ForEach(state.activeEffects) { effect in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(effect.name)
                            Text(ActiveEffect.timeLeftText(effect.roundsLeft(atRound: state.round)))
                                .font(.serif(.caption))
                                .foregroundStyle(Theme.inkSoft)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("combat.effect")
                        Spacer()
                        if isDM || player.id == manager.me.id {
                            Button("End") {
                                Task { await run { try await manager.endEffect(effect.id, for: player.id, inCampaign: code) } }
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
                if isDM {
                    HStack {
                        combatButton("Damage", "burst", .damage, player)
                        combatButton("Heal", "cross.case", .heal, player)
                        combatButton("Temp HP", "shield.lefthalf.filled", .temporary, player)
                    }
                    Button {
                        Task { await run { try await manager.longRest(player.id, inCampaign: code) } }
                    } label: {
                        Label("Long rest (full HP, end effects)", systemImage: "moon.zzz")
                    }
                    .accessibilityIdentifier("combat.longRest.\(player.id)")
                    if let report = campaign.usesReport(of: player.id), !report.isEmpty {
                        GiveBackUses(report: report) { giveBack in
                            Task { await run { try await manager.giveBackUse(giveBack, to: player.id, inCampaign: code) } }
                        }
                    }
                }
                ForEach(Array(state.events.suffix(5).reversed())) { event in
                    if let note = event.note {
                        Text(note).font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
                    }
                }
            } header: {
                Text(player.character.map { "\($0.name) (\(player.name))" } ?? player.name)
            }
        }
    }

    /// A player's view of the fight: the initiative order (no creature hit points) and their roll.
    @ViewBuilder
    private func playerFight(_ fight: Fight, me: CampaignMember, campaign: Campaign) -> some View {
        ThemedSection {
            ForEach(fight.ranked) { combatant in
                InitiativeRow(combatant: combatant, isCurrent: combatant.id == fight.current?.id, showsHitPoints: false,
                              controllerName: combatant.controllerID.map { campaign.characterName(of: $0) })
                    .accessibilityIdentifier("combat.initiative.\(combatant.name)")
            }
            if fight.waiting.contains(where: { $0.id == me.id }) {
                Button {
                    Task { await rollInitiative() }
                } label: {
                    Label("Roll initiative", systemImage: "dice")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(ParchmentButtonStyle(kind: .primary))
                .listRowBackground(Color.clear)
                .accessibilityIdentifier("combat.rollInitiative")
            }
        } header: {
            Text("\(fight.name) · Round \(fight.round)")
        } footer: {
            if !fight.waiting.isEmpty {
                Text("Waiting for \(fight.waiting.map(\.name).joined(separator: ", ")) to roll initiative.")
            }
        }
    }

    /// Damage or healing for an ally the player runs.
    @ViewBuilder
    private func allyEntrySheet(_ entry: BattleScreen.Entry) -> some View {
        switch entry {
        case .damage(let ally):
            NumberEntrySheet(title: "Damage \(ally.name)", prompt: "Damage", confirmTitle: "Deal") { amount in
                guard amount > 0, let creature = ally.creature else { throw BattleError.invalidAmount }
                _ = try await model.campaigns.changeCreatureHitPoints(creature.id, by: -amount, inCampaign: code)
            }
        case .heal(let ally):
            NumberEntrySheet(title: "Heal \(ally.name)", prompt: "Hit points", confirmTitle: "Heal") { amount in
                guard amount > 0, let creature = ally.creature else { throw BattleError.invalidAmount }
                _ = try await model.campaigns.changeCreatureHitPoints(creature.id, by: amount, inCampaign: code)
            }
        case .initiative:
            EmptyView()
        }
    }

    /// Rolls the player's initiative in the app or with real dice (typed in), for the DM's list and the party chat.
    private func rollInitiative() async {
        guard let choice = await dialogs.rollDice("Roll initiative", dice: model.initiativeDice(inCampaign: code)) else { return }
        do {
            _ = try await model.rollInitiative(inCampaign: code, roller: choice.roller)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func combatButton(_ title: String, _ image: String, _ kind: CombatAction.Kind, _ player: CampaignMember) -> some View {
        Button {
            combatAction = CombatAction(kind: kind, player: player)
        } label: {
            Label(title, systemImage: image).font(.serif(.subheadline))
        }
        .buttonStyle(.bordered)
        .contentShape(Rectangle())
        .accessibilityIdentifier("combat.\(kind.rawValue).\(player.id)")
    }

    /// The player's own phone knows the full sheet; the DM uses the max HP and AC the player's phone reported.
    private func healthText(for player: CampaignMember, state: CombatState, campaign: Campaign, manager: CampaignManager) -> String {
        if player.id == manager.me.id, let characterID = player.character?.id,
           let sheet = model.sheet(for: characterID, campaignCode: campaign.joinCode) {
            return "\(sheet.health.text) · AC \(sheet.armorClass)"
        }
        if let report = state.lastReport {
            return "\(state.health(maxHitPoints: report.maxHitPoints).text) · AC \(report.armorClass)"
        }
        let net = state.netDamage
        return net > 0 ? "\(net) damage taken" : "No damage taken"
    }

    private func run(_ action: () async throws -> Campaign) async {
        do {
            _ = try await action()
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Inventory

    @ViewBuilder
    private func inventory(_ campaign: Campaign, manager: CampaignManager) -> some View {
        let isDM = manager.role(in: campaign) == .dungeonMaster
        // The DM sees every character; a player sees their own.
        let players = isDM ? campaign.players : campaign.players.filter { $0.id == manager.me.id }

        let catalog = campaign.itemCatalog(base: model.itemLibrary.catalog)

        if players.isEmpty {
            Text(isDM ? "No players yet. Once players join, you can give their characters items here."
                      : "You're not in this campaign's party.")
                .foregroundStyle(Theme.inkSoft)
        }

        ForEach(players) { player in
            let entries = campaign.inventory(of: player.id, namedFrom: model.itemLibrary.catalog)
            let loadout = campaign.loadout(of: player.id).sanitized(inventory: entries, catalog: catalog)
            let canEquip = isDM || player.id == manager.me.id
            ThemedSection {
                if let characterID = player.character?.id, player.id == manager.me.id,
                   let sheet = model.sheet(for: characterID, campaignCode: code) {
                    NavigationLink {
                        CharacterSheetView(characterID: characterID, campaignCode: code)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("AC \(sheet.armorClass) · Speed \(sheet.speed) ft")
                                .font(.serifBold(.headline))
                                .accessibilityIdentifier("inventory.summary")
                            Text("Open character sheet").font(.serif(.subheadline)).foregroundStyle(Theme.inkSoft)
                        }
                    }
                    .accessibilityIdentifier("inventory.sheet")
                }
                let purse = campaign.purse(of: player.id)
                VStack(alignment: .leading, spacing: 6) {
                    Label(purse.text, systemImage: "dollarsign.circle")
                        .accessibilityIdentifier("inventory.purse.\(player.id)")
                    HStack {
                        if isDM {
                            Button {
                                coinAction = CoinAction(kind: .give, player: player)
                            } label: {
                                Label("Give coins", systemImage: "plus.circle").font(.serif(.subheadline))
                            }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("inventory.giveCoins.\(player.id)")
                        }
                        if canEquip && !purse.isEmpty {
                            Button {
                                coinAction = CoinAction(kind: .spend, player: player)
                            } label: {
                                Label("Spend", systemImage: "minus.circle").font(.serif(.subheadline))
                            }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("inventory.spendCoins.\(player.id)")
                        }
                    }
                }
                if entries.isEmpty {
                    Text("No items yet.").foregroundStyle(Theme.inkSoft)
                }
                ForEach(entries) { entry in
                    InventoryRow(
                        entry: entry,
                        loadout: loadout,
                        catalog: catalog,
                        canEquip: canEquip,
                        perform: { action in Task { await perform(action, on: entry, for: player) } },
                        remove: { Task { await remove(entry, from: player) } }
                    )
                }
                if isDM {
                    Button {
                        addingTo = player
                    } label: {
                        Label("Add item", systemImage: "plus")
                    }
                    .accessibilityIdentifier("inventory.add")
                }
            } header: {
                Text(player.character.map { "\($0.name) (\(player.name))" } ?? player.name)
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if !loadout.attunedIDs.isEmpty {
                        Text("Attuned to \(loadout.attunedIDs.count) of \(Loadout.maxAttuned) magic items.")
                            .accessibilityIdentifier("inventory.attunement")
                    }
                    if !isDM {
                        Text("Only the Dungeon Master can add items. Tap the shield to wear, wield or attune, and − when you use or drop one.")
                    }
                }
            }
        }

        // Below the characters, so their inventories stay at the top.
        if isDM {
            CampaignItemsSection(campaign: campaign, route: $campaignItemRoute)
        }
    }

    private func perform(_ action: InventoryRow.Action, on entry: InventoryEntry, for player: CampaignMember) async {
        do {
            switch action {
            case .equip(let slot):
                try await model.equip(entry.itemID, in: slot, for: player.id, inCampaign: code)
            case .use:
                // Healing and other potion dice can be rolled in the app or with real dice.
                let dice = model.potionDice(entry.itemID, named: entry.name, inCampaign: code)
                guard let choice = await dialogs.rollDice("Drink \(entry.name)", dice: dice) else { return }
                try await model.usePotion(entry.itemID, for: player.id, inCampaign: code, roller: choice.roller)
            case .chooseBase:
                let catalog = model.itemCatalog(inCampaign: code)
                guard let item = catalog.item(id: entry.itemID) else { return }
                choosingBase = BaseChoice(itemID: item.id, itemName: item.name, playerID: player.id,
                                          options: GearItem.baseOptions(for: item, in: catalog))
                return
            case .unequip:
                try await model.unequip(entry.itemID, for: player.id, inCampaign: code)
            case .bothHands(let both):
                try await model.setUsesBothHands(both, for: player.id, inCampaign: code)
            case .attune:
                try await model.attune(entry.itemID, for: player.id, inCampaign: code)
            case .endAttunement:
                try await model.endAttunement(entry.itemID, for: player.id, inCampaign: code)
            }
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Equips a magic item as the armour or weapon picked for it.
    private func equip(_ choice: BaseChoice, as base: EquipmentItem) async {
        let catalog = model.itemCatalog(inCampaign: code)
        guard let item = catalog.item(id: choice.itemID),
              let slot = GearItem(item: item, base: base).allowedSlots.first else { return }
        do {
            try await model.equip(choice.itemID, in: slot, base: base.id, for: choice.playerID, inCampaign: code)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func remove(_ entry: InventoryEntry, from player: CampaignMember) async {
        do {
            try await model.removeItem(entry.itemID, from: player.id, inCampaign: code)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// The DM picks one of the campaign's own items or a Library item, and how many to give a character.
struct InventoryItemPicker: View {
    let player: CampaignMember
    /// Items the DM made for this campaign, listed first.
    var campaignItems: [EquipmentItem] = []
    let add: (EquipmentItem, Int) async throws -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var quantity = 1
    @State private var errorMessage: String?

    var body: some View {
        let matches: (EquipmentItem) -> Bool = { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
        let items = model.itemLibrary.catalog.items.filter(matches)
        let ownItems = campaignItems.filter(matches)
        NavigationStack {
            List {
                ThemedSection {
                    Stepper("Quantity: \(quantity)", value: $quantity, in: 1...99)
                        .accessibilityIdentifier("itemPicker.quantity")
                    if let errorMessage {
                        Text(errorMessage).foregroundStyle(Theme.crimson)
                    }
                } footer: {
                    Text("Tap an item to give it to \(player.character?.name ?? player.name).")
                }
                if !ownItems.isEmpty {
                    ThemedSection("This campaign's items") {
                        ForEach(ownItems) { item in
                            Button {
                                Task { await choose(item) }
                            } label: {
                                HStack {
                                    Text(item.name).foregroundStyle(Theme.ink)
                                    Spacer()
                                    Text(item.category.title).font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
                                }
                                .contentShape(Rectangle())
                            }
                            .accessibilityIdentifier("itemPicker.item.\(item.id)")
                        }
                    }
                }
                ThemedSection(ownItems.isEmpty ? "" : "Library") {
                    ForEach(items) { item in
                        Button {
                            Task { await choose(item) }
                        } label: {
                            HStack {
                                Text(item.name).foregroundStyle(Theme.ink)
                                Spacer()
                                Text(item.category.title).font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
                            }
                        }
                        .accessibilityIdentifier("itemPicker.item.\(item.id)")
                    }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search items")
            .navigationTitle("Add item")
            .parchmentScreen()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
            }
        }
    }

    private func choose(_ item: EquipmentItem) async {
        do {
            try await add(item, quantity)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// One inventory line: name, quantity, where it's worn or held, and the equip menu.
struct InventoryRow: View {
    enum Action {
        /// Drink a potion.
        case use
        case equip(EquipSlot)
        /// Pick which armour or weapon a magic item is, then equip it.
        case chooseBase
        case unequip
        case bothHands(Bool)
        case attune
        case endAttunement
    }

    let entry: InventoryEntry
    let loadout: Loadout
    /// Library items plus the campaign's own.
    let catalog: ItemCatalog
    let canEquip: Bool
    let perform: (Action) -> Void
    let remove: () -> Void

    @Environment(AppModel.self) private var model

    var body: some View {
        let gear = loadout.gear(entry.itemID, catalog: catalog)
        let baseOptions = catalog.item(id: entry.itemID).map { GearItem.baseOptions(for: $0, in: catalog) } ?? []
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(entry.name) ×\(entry.quantity)")
                    .accessibilityIdentifier("inventory.item.\(entry.itemID)")
                if let status = status(gear) {
                    Text(status)
                        .font(.serif(.caption))
                        .foregroundStyle(Theme.inkSoft)
                        .accessibilityIdentifier("inventory.status.\(entry.itemID)")
                }
                // The campaign's own items aren't in the Library, so show what they are here.
                if CustomItems.isCustom(entry.itemID), let item = catalog.item(id: entry.itemID) {
                    CustomItemDetail(item: item)
                }
            }
            Spacer()
            if canEquip, PotionEffect.srd(catalog.item(id: entry.itemID)?.traitsID ?? entry.itemID) != nil {
                Button {
                    perform(.use)
                } label: {
                    Image(systemName: "flask")
                        .padding(.horizontal, 6)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Use \(entry.name)")
                .accessibilityIdentifier("inventory.use.\(entry.itemID)")
            }
            if canEquip, let gear, !gear.allowedSlots.isEmpty || gear.item.requiresAttunement || !baseOptions.isEmpty {
                Menu {
                    menuItems(gear, baseOptions: baseOptions)
                } label: {
                    Image(systemName: loadout.isEquipped(entry.itemID) ? "shield.fill" : "shield")
                        .padding(.horizontal, 6)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Equip \(entry.name)")
                .accessibilityIdentifier("inventory.equip.\(entry.itemID)")
            }
            Button(action: remove) {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Remove one \(entry.name)")
            .accessibilityIdentifier("inventory.remove.\(entry.itemID)")
        }
    }

    /// e.g. "Worn", "Main hand · Off hand", "Both hands · Attuned"
    private func status(_ gear: GearItem?) -> String? {
        var parts: [String] = []
        for slot in loadout.slots(of: entry.itemID) {
            if slot == .mainHand, let gear, gear.isTwoHanded || (loadout.usesBothHands && gear.isVersatile) {
                parts.append("Both hands")
            } else {
                parts.append(slot.title)
            }
        }
        if let gear, gear.base != nil, gear.item.weapon == nil, gear.item.armour == nil, !parts.isEmpty {
            parts.insert(gear.name, at: 0)
        }
        if loadout.isAttuned(entry.itemID) { parts.append("Attuned") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func menuItems(_ gear: GearItem, baseOptions: [EquipmentItem]) -> some View {
        let slots = loadout.slots(of: entry.itemID)
        if gear.allowedSlots.isEmpty && !baseOptions.isEmpty {
            Button("Choose what it is and equip…") { perform(.chooseBase) }
        }
        if gear.allowedSlots.contains(.armour) && !slots.contains(.armour) {
            Button("Wear") { perform(.equip(.armour)) }
        }
        if gear.allowedSlots.contains(.shield) && !slots.contains(.shield) {
            Button("Hold shield") { perform(.equip(.shield)) }
        }
        if gear.allowedSlots.contains(.mainHand) && !slots.contains(.mainHand) {
            Button(gear.isTwoHanded ? "Hold in both hands" : "Hold in main hand") { perform(.equip(.mainHand)) }
        }
        if gear.allowedSlots.contains(.offHand) && !slots.contains(.offHand) {
            Button("Hold in off hand") { perform(.equip(.offHand)) }
        }
        if gear.isVersatile && slots.contains(.mainHand) {
            if loadout.usesBothHands {
                Button("Use with one hand") { perform(.bothHands(false)) }
            } else {
                Button("Use with both hands") { perform(.bothHands(true)) }
            }
        }
        if !slots.isEmpty {
            Button(gear.armour != nil && gear.armour?.kind != .shield ? "Take off" : "Put away") { perform(.unequip) }
        }
        if baseOptions.count > 1 && !gear.allowedSlots.isEmpty {
            Button("Change what it is…") { perform(.chooseBase) }
        }
        if gear.item.requiresAttunement {
            if gear.isAttuned {
                Button("End attunement") { perform(.endAttunement) }
            } else {
                Button("Attune (\(loadout.attunedIDs.count) of \(Loadout.maxAttuned) used)") { perform(.attune) }
            }
        }
    }
}

/// Picks which armour or weapon a magic item is, e.g. "Armor, +1" as Chain Mail.
struct BaseItemPicker: View {
    let choice: CampaignDetailView.BaseChoice
    let pick: (EquipmentItem) async -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ThemedSection {
                    ForEach(choice.options) { option in
                        Button {
                            Task {
                                await pick(option)
                                dismiss()
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(option.name).foregroundStyle(Theme.ink)
                                Text(option.summary).font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
                            }
                        }
                        .accessibilityIdentifier("basePicker.item.\(option.id)")
                    }
                } footer: {
                    Text("Which armour or weapon is your \(choice.itemName)?")
                }
            }
            .navigationTitle(choice.itemName)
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

/// Damage, healing or temporary hit points the DM is about to give a player.
struct CombatAction: Identifiable {
    enum Kind: String {
        case damage, heal, temporary
    }

    let kind: Kind
    let player: CampaignMember
    var id: String { "\(kind.rawValue)-\(player.id)" }

    var title: String {
        switch kind {
        case .damage: return "Deal damage"
        case .heal: return "Heal"
        case .temporary: return "Temporary HP"
        }
    }
}

/// Asks the DM how much damage (and what type), healing or temporary HP to give.
struct CombatAmountSheet: View {
    let action: CombatAction
    let apply: (Int, DamageType) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var amountText = ""
    @State private var damageType: DamageType = .none
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                ThemedSection {
                    TextField("Amount", text: $amountText)
                        .keyboardType(.numberPad)
                        .accessibilityIdentifier("combat.amount")
                    if action.kind == .damage {
                        Picker("Damage type", selection: $damageType) {
                            ForEach(DamageType.allCases) { Text($0.title).tag($0) }
                        }
                    }
                    if let errorMessage {
                        Text(errorMessage).foregroundStyle(Theme.crimson)
                    }
                } footer: {
                    Text(footer)
                }
            }
            .navigationTitle(action.title)
            .parchmentScreen()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .pinnedConfirmation) {
                    Button("Apply", systemImage: "checkmark") { Task { await submit() } }
                        .accessibilityIdentifier("combat.apply")
                }
            }
        }
    }

    private var footer: String {
        let name = action.player.character?.name ?? action.player.name
        switch action.kind {
        case .damage: return "\(name) loses temporary hit points first, then hit points. HP never goes below 0."
        case .heal: return "\(name) can't go above their hit point maximum."
        case .temporary: return "Temporary hit points don't stack: \(name) keeps the higher amount."
        }
    }

    private func submit() async {
        guard let amount = Int(amountText.trimmingCharacters(in: .whitespaces)), amount > 0 else {
            errorMessage = CombatError.invalidAmount.localizedDescription
            return
        }
        do {
            try await apply(amount, damageType)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Coins the DM gives, or a character pays.
struct CoinAction: Identifiable {
    enum Kind: String {
        case give, spend
    }

    let kind: Kind
    let player: CampaignMember
    var id: String { "\(kind.rawValue)-\(player.id)" }
}

/// Asks how many coins of which type to give or pay. Paying breaks bigger coins and gives change if needed.
struct CoinAmountSheet: View {
    let action: CoinAction
    let apply: (Int, Coin) async throws -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var amountText = ""
    @State private var coin: Coin = .gp
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                ThemedSection {
                    TextField("Amount", text: $amountText)
                        .keyboardType(.numberPad)
                        .accessibilityIdentifier("coins.amount")
                    Picker("Coin", selection: $coin) {
                        ForEach(Coin.allCases) { Text($0.title).tag($0) }
                    }
                    .accessibilityIdentifier("coins.coin")
                    if let errorMessage {
                        Text(errorMessage).foregroundStyle(Theme.crimson)
                    }
                } footer: {
                    Text(action.kind == .spend
                         ? "If you don't have the right coins, a bigger coin is broken and you get change. 1 gp = 100 sp, 1 sp = 100 cp."
                         : "1 gp = 100 sp, 1 sp = 100 cp.")
                }
            }
            .navigationTitle(action.kind == .give ? "Give coins" : "Spend coins")
            .parchmentScreen()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .pinnedConfirmation) {
                    Button(action.kind == .give ? "Give" : "Pay", systemImage: action.kind == .give ? "plus.circle" : "minus.circle") { Task { await submit() } }
                        .accessibilityIdentifier("coins.apply")
                }
            }
        }
    }

    private func submit() async {
        guard let amount = Int(amountText.trimmingCharacters(in: .whitespaces)), amount > 0 else {
            errorMessage = CoinError.invalidAmount.localizedDescription
            return
        }
        do {
            try await apply(amount, coin)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// On the DM's Combat tab, under a player: what their character has left of its abilities and spell slots (as
/// their phone last reported it), with a button to give one back. In a campaign only the DM can.
struct GiveBackUses: View {
    let report: PlayerUsesReport
    let giveBack: (UseGiveBack) -> Void

    var body: some View {
        DisclosureGroup("Limited uses and spell slots") {
            ForEach(report.resources) { resource in
                row(resource.name, left: resource.left, of: resource.uses, giveBack: .resource(resource))
            }
            ForEach(report.spellSlots) { slots in
                row("\(Spell.ordinal(slots.level))-level slots", left: slots.left, of: slots.maximum,
                    giveBack: .spellSlot(level: slots.level))
            }
        }
        .font(.serif(.subheadline))
        .tint(Theme.ink)
        .accessibilityIdentifier("combat.playerUses")
    }

    private func row(_ name: String, left: Int, of total: Int, giveBack use: UseGiveBack) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.serifBold(.subheadline))
                Text("\(left) of \(total) left").font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
            }
            Spacer()
            Button {
                giveBack(use)
            } label: {
                Image(systemName: "arrow.uturn.backward.circle")
            }
            .buttonStyle(.borderless)
            .disabled(left >= total)
            .accessibilityLabel("Give back one \(name)")
            .accessibilityIdentifier("combat.giveBack.\(name)")
        }
    }
}
