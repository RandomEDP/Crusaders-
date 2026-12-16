import SwiftUI
import CrusadersKit

/// The DM's battle page for the fight going on: whose turn it is, the creature being controlled (hit points,
/// tap-to-roll attacks, stat block), everyone's initiative, and Next turn. The initiative list sits in the top
/// right corner. One tap on Battle / Chat switches to the campaign's chats and back, with the initiative list
/// still showing, so the DM can read the players' rolls without leaving the fight. On a big display (iPhone Duo
/// opened) the chat sits beside the battle instead.
struct BattleScreen: View {
    let code: String

    /// How often the battle page checks for players' initiative rolls and other changes.
    static let refreshInterval: Duration = .seconds(5)

    @Environment(AppModel.self) private var model
    @Environment(\.dialogs) private var dialogs
    @State private var entry: Entry?
    @State private var playerAction: CombatAction?
    @State private var isCornerCollapsed = false
    @State private var isWorking = false
    @State private var errorMessage: String?
    /// The creature the DM is picking a status effect for.
    @State private var conditionTarget: Combatant?
    @State private var hitEffect: PendingHitEffect?
    /// The creature the DM is changing for this fight.
    @State private var modifying: BattleCreature?

    /// A number the DM is about to type in.
    enum Entry: Identifiable {
        case damage(Combatant)
        case heal(Combatant)
        case initiative(Combatant)

        var id: String {
            switch self {
            case .damage(let c): return "damage-\(c.id)"
            case .heal(let c): return "heal-\(c.id)"
            case .initiative(let c): return "initiative-\(c.id)"
            }
        }
    }

    var body: some View {
        let manager = model.campaigns
        Group {
            if let campaign = manager.campaign(code: code), manager.role(in: campaign) == .dungeonMaster {
                AdaptiveColumns(minimumWidth: 700) {
                    single(campaign)
                } primary: {
                    battlePane(campaign)
                        .safeAreaInset(edge: .top) { header(campaign, showsSwitch: false) }
                } secondary: {
                    chatPane(campaign)
                        .safeAreaInset(edge: .top) { channelMenu(campaign).padding(.horizontal, 16).padding(.vertical, 6) }
                }
            } else {
                ContentUnavailableView("Only the Dungeon Master runs battles", systemImage: "flame")
            }
        }
        .navigationTitle(manager.campaign(code: code)?.activeFight?.name ?? "Battle")
        .parchmentScreen()
        .navigationBarTitleDisplayMode(.inline)
        .task(id: code) {
            while !Task.isCancelled {
                await model.campaigns.refresh(code: code)
                try? await Task.sleep(for: Self.refreshInterval)
            }
        }
        .sheet(item: $entry) { entry in
            entrySheet(entry)
                .dialogHost()
        }
        .sheet(item: $conditionTarget) { combatant in
            ConditionPickerSheet(code: code, combatant: combatant)
                .dialogHost()
        }
        .sheet(item: $hitEffect) { pending in
            HitEffectSheet(code: code, pending: pending)
                .dialogHost()
        }
        .sheet(item: $modifying) { creature in
            ModifyCreatureSheet(creature: creature, library: model.creatureLibrary.catalog.creature(id: creature.creatureID),
                                footer: "Only this fight changes, until it ends. Extra max hit points are added to its hit points now. The battle folder and Library > Creatures keep theirs.") { changed in
                _ = try await model.campaigns.modifyFightCreature(changed, inCampaign: code)
            }
            .dialogHost()
        }
        .sheet(item: $playerAction) { action in
            CombatAmountSheet(action: action) { amount, type in
                switch action.kind {
                case .damage: _ = try await model.campaigns.dealDamage(amount, type: type, to: action.player.id, inCampaign: code)
                case .heal: _ = try await model.campaigns.heal(amount, for: action.player.id, inCampaign: code)
                case .temporary: _ = try await model.campaigns.giveTemporaryHitPoints(amount, to: action.player.id, inCampaign: code)
                }
            }
            .dialogHost()
        }
    }

    // MARK: Layout

    private var pane: BattlePane { model.battlePane(inCampaign: code) }

    /// One pane at a time, switched with the Battle / Chat control at the top.
    @ViewBuilder
    private func single(_ campaign: Campaign) -> some View {
        Group {
            switch pane {
            case .battle: battlePane(campaign)
            case .chat: chatPane(campaign)
            }
        }
        .safeAreaInset(edge: .top) { header(campaign, showsSwitch: true) }
    }

    /// The top strip: the Battle / Chat switch (or the chat picker) on the left, the initiative list on the right.
    private func header(_ campaign: Campaign, showsSwitch: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 8) {
                if showsSwitch {
                    Picker("Show", selection: Binding(get: { pane }, set: { model.setBattlePane($0, inCampaign: code) })) {
                        Text("Battle").tag(BattlePane.battle)
                        Text("Chat").tag(BattlePane.chat)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("battle.pane")
                }
                if showsSwitch && pane == .chat {
                    channelMenu(campaign)
                } else if let fight = campaign.activeFight {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Round \(fight.round)")
                            .font(.gothic(.title3))
                            .accessibilityIdentifier("battle.round")
                        if let current = fight.current {
                            Text("\(current.name)'s turn")
                                .font(.serifBold(.subheadline))
                                .accessibilityIdentifier("battle.turn")
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let fight = campaign.activeFight {
                InitiativeCorner(fight: fight, isCollapsed: $isCornerCollapsed)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Theme.parchment.opacity(0.97))
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.rule.opacity(0.5)).frame(height: 1) }
        .clearOfReservedRegions()
    }

    /// Party chat by default; the DM can switch to a private chat with one player.
    private func channelMenu(_ campaign: Campaign) -> some View {
        let me = model.campaigns.me
        let channels = campaign.chatChannels(for: me.id)
        let selected = chatChannel(campaign)
        return Menu {
            ForEach(channels) { channel in
                Button(campaign.chatTitle(channel, for: me.id)) { model.battleChatChannels[code] = channel.id }
            }
        } label: {
            Label(campaign.chatTitle(selected, for: me.id), systemImage: selected == .party ? "person.3" : "lock")
                .font(.serif(.subheadline))
        }
        .accessibilityIdentifier("battle.chatChannel")
    }

    private func chatChannel(_ campaign: Campaign) -> ChatChannel {
        guard let id = model.battleChatChannels[code], let channel = ChatChannel(id: id),
              campaign.chatChannels(for: model.campaigns.me.id).contains(channel) else { return .party }
        return channel
    }

    private func chatPane(_ campaign: Campaign) -> some View {
        let channel = chatChannel(campaign)
        return CampaignChatView(code: code, channel: channel, isEmbedded: true)
            .id(channel.id)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("battle.chat")
    }

    // MARK: The battle

    @ViewBuilder
    private func battlePane(_ campaign: Campaign) -> some View {
        if let fight = campaign.activeFight {
            List {
                if let errorMessage {
                    Text(errorMessage)
                        .foregroundStyle(Theme.crimson)
                        .accessibilityIdentifier("battle.error")
                        .parchmentRow()
                }
                if fight.allCreaturesDefeated {
                    ThemedSection {
                        Label("Every creature is down.", systemImage: "trophy")
                            .font(.serifBold(.headline))
                        let experience = fight.experience(catalog: model.creatureLibrary.catalog)
                        if experience > 0 {
                            Text("\(experience) XP to share between the party.")
                                .accessibilityIdentifier("battle.experience")
                            if campaign.experienceWasAwarded(forFight: fight.id) {
                                Label("XP given out", systemImage: "checkmark.seal")
                                    .foregroundStyle(Theme.inkSoft)
                                    .accessibilityIdentifier("battle.xpGiven")
                            } else if !campaign.players.isEmpty {
                                Button {
                                    Task {
                                        await run {
                                            try await model.campaigns.awardExperience(experience, forFight: fight.id,
                                                                                      inCampaign: code)
                                        }
                                    }
                                } label: {
                                    Label("Give \(experience / campaign.players.count) XP to each player", systemImage: "star")
                                }
                                .accessibilityIdentifier("battle.awardXP")
                            }
                        }
                    }
                }
                waitingSection(fight)
                orderSection(fight, campaign: campaign)
                ThemedSection {
                    Button {
                        confirmEnd(fight)
                    } label: {
                        Label("End fight", systemImage: "flag.checkered")
                    }
                    .accessibilityIdentifier("battle.end")
                } footer: {
                    Text("Ending the fight keeps the battle folder, so you can run it again.")
                }
            }
            .safeAreaInset(edge: .bottom) { turnBar(fight) }
        } else {
            List {
                ThemedSection {
                    Text("No fight going on. Open a battle folder and tap Start fight.")
                        .foregroundStyle(Theme.inkSoft)
                        .accessibilityIdentifier("battle.none")
                    NavigationLink {
                        BattleFoldersView(code: code)
                    } label: {
                        Label("Battle folders", systemImage: "folder")
                    }
                }
            }
        }
    }

    /// Next turn (and Back, for a mistake), always at the bottom.
    private func turnBar(_ fight: Fight) -> some View {
        HStack(spacing: 12) {
            Button {
                Task { await run { try await model.campaigns.previousTurn(inCampaign: code) } }
            } label: {
                Label("Back", systemImage: "backward.end")
            }
            .buttonStyle(ParchmentButtonStyle(kind: .secondary))
            .disabled(fight.previousTurn == nil || isWorking)
            .accessibilityIdentifier("battle.previousTurn")

            Button {
                Task {
                    await run { try await model.campaigns.nextTurn(inCampaign: code, roller: model.diceRoller) }
                    model.battleFocus[code] = nil
                }
            } label: {
                Label(fight.nextTurn.map { "Next: \($0.combatant.name)" } ?? "Next turn", systemImage: "forward.end")
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(ParchmentButtonStyle(kind: .primary))
            .disabled(fight.nextTurn == nil || isWorking)
            .accessibilityIdentifier("battle.nextTurn")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Theme.parchment.opacity(0.97))
        .clearOfReservedRegions()
    }

    @ViewBuilder
    private func waitingSection(_ fight: Fight) -> some View {
        if !fight.waiting.isEmpty {
            ThemedSection {
                ForEach(fight.waiting) { player in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(player.name)
                            if player.isMount {
                                Text("Independent mount").font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
                            }
                        }
                        Spacer()
                        if let mount = player.mount {
                            Button("Roll") { Task { await rollMountInitiative(mount) } }
                                .buttonStyle(.bordered)
                                .accessibilityIdentifier("battle.rollMountInitiative.\(mount.name)")
                        }
                        Button("Type in") { entry = .initiative(player) }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("battle.typeInitiative.\(player.id)")
                    }
                }
            } header: {
                Text("Waiting for initiative")
            } footer: {
                Text("Players were asked to roll on their phones. If someone rolled with real dice and told you, type it in.")
            }
        }
    }

    /// Everyone in initiative order. Tapping someone opens their drop-down under their row (one at a time);
    /// whoever's turn it is starts open.
    private func orderSection(_ fight: Fight, campaign: Campaign) -> some View {
        let open = model.openCombatant(in: fight, campaign: code)
        return ThemedSection {
            ForEach(fight.ranked) { combatant in
                let isOpen = combatant.id == open?.id
                Button {
                    withAnimation(.snappy) { model.toggleCombatant(combatant.id, in: fight, campaign: code) }
                } label: {
                    InitiativeRow(combatant: combatant, isCurrent: combatant.id == fight.current?.id,
                                  isOpen: isOpen, showsChevron: true, round: fight.round,
                                  controllerName: combatant.controllerID.map { campaign.characterName(of: $0) })
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("battle.order.\(combatant.name)")
                .accessibilityValue(isOpen ? "Open" : "Closed")
                if isOpen {
                    dropDown(for: combatant, fight: fight, campaign: campaign)
                }
            }
        } header: {
            Text("Initiative order")
        } footer: {
            Text("Tap a creature or player to open their controls. Creatures at 0 HP are skipped.")
        }
    }

    /// Who runs an ally: the DM by default, or a player the DM hands it to when there's a lot going on.
    /// One button per player (Menus in Lists don't open reliably on iPhone Duo).
    private func allyControl(_ ally: Combatant, campaign: Campaign) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(ally.controllerID.map { "\(campaign.characterName(of: $0)) runs \(ally.name)" } ?? "You run \(ally.name)")
                .font(.serifBold(.subheadline))
                .accessibilityIdentifier("battle.allyController")
            FlowLayout(spacing: 6) {
                ForEach(campaign.players.filter { $0.id != ally.controllerID }) { player in
                    Button("Give to \(player.character?.name ?? player.name)") {
                        Task { await giveAlly(ally, to: player.id) }
                    }
                    .buttonStyle(.bordered)
                    .font(.serif(.caption))
                    .disabled(isWorking)
                    .accessibilityIdentifier("battle.giveAlly.\(player.character?.name ?? player.name)")
                }
                if ally.controllerID != nil {
                    Button("Take back") {
                        Task { await giveAlly(ally, to: nil) }
                    }
                    .buttonStyle(.bordered)
                    .font(.serif(.caption))
                    .disabled(isWorking)
                    .accessibilityIdentifier("battle.takeBackAlly")
                }
            }
            Text("A player you hand them to rolls their actions and changes their hit points from the Combat tab. You can still do both.")
                .font(.serif(.caption))
                .foregroundStyle(Theme.inkSoft)
        }
    }

    private func giveAlly(_ ally: Combatant, to playerID: String?) async {
        guard let creatureID = ally.creature?.id else { return }
        await run { try await model.campaigns.giveAllyControl(creatureID, to: playerID, inCampaign: code) }
    }

    /// Rolls an independent mount's initiative in the app or with real dice.
    private func rollMountInitiative(_ mount: Mount) async {
        let bonus = mount.initiativeBonus
        guard let choice = await dialogs.rollDice("\(mount.name)'s initiative", dice: { roller in
            _ = D20Roll.roll(bonus: bonus, mode: .normal, using: roller, purpose: "Initiative")
        }) else { return }
        await run {
            try await model.campaigns.rollMountInitiative(mount.id, inCampaign: code, roller: choice.roller ?? model.diceRoller)
        }
    }

    @ViewBuilder
    private func dropDown(for combatant: Combatant, fight: Fight, campaign: Campaign) -> some View {
        if let mount = combatant.mount {
            VStack(alignment: .leading, spacing: 4) {
                Text(mountLine(combatant, mount: mount, campaign: campaign))
                    .font(.serifBold(.subheadline))
                    .accessibilityIdentifier("battle.mountRider")
                Text(mountRule(combatant, mount: mount, campaign: campaign))
                    .font(.serif(.caption))
                    .foregroundStyle(Theme.inkSoft)
            }
            .dropDownRow()
        }
        if combatant.isAlly {
            allyControl(combatant, campaign: campaign).dropDownRow()
        }
        if let creature = combatant.creature {
            CreatureDropDown(code: code, combatant: combatant, battleCreature: creature, round: fight.round,
                             entry: $entry, conditionTarget: $conditionTarget, hitEffect: $hitEffect,
                             errorMessage: $errorMessage, modifyCreature: { modifying = $0 })
        } else if let player = combatant.player {
            VStack(alignment: .leading, spacing: 10) {
                Text(playerHealth(player, campaign: campaign))
                    .font(.serifBold(.headline))
                    .accessibilityIdentifier("battle.playerHP")
                OngoingDamageList(code: code, combatant: combatant, errorMessage: $errorMessage)
                if let initiative = combatant.initiativeText {
                    Text("Initiative \(initiative)")
                        .font(.serif(.subheadline))
                        .foregroundStyle(Theme.inkSoft)
                }
                HStack {
                    playerButton("Damage", "burst", .damage, player)
                    playerButton("Heal", "cross.case", .heal, player)
                    playerButton("Temp HP", "shield.lefthalf.filled", .temporary, player)
                }
                Button {
                    entry = .initiative(combatant)
                } label: {
                    Label("Change initiative (\(combatant.initiative.map(String.init) ?? "none"))", systemImage: "number")
                        .font(.serif(.subheadline))
                }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("battle.changeInitiative")
                Text("Players roll their own attacks on their phones. Their rolls show up in the party chat.")
                    .font(.serif(.caption))
                    .foregroundStyle(Theme.inkSoft)
            }
            .dropDownPanel()
        }
    }

    private func mountRule(_ combatant: Combatant, mount: Mount, campaign: Campaign) -> String {
        let controlled = combatant.riderID != nil && campaign.mount(id: mount.id)?.control == .controlled
        let rule = controlled
            ? "Controlled by its rider: on its turn it can only \(MountControl.controlledActions.joined(separator: ", "))."
            : "It acts as it likes on its turn."
        return rule + " Its wounds last after the fight."
    }

    private func mountLine(_ combatant: Combatant, mount: Mount, campaign: Campaign) -> String {
        guard let rider = combatant.riderID else { return "\(mount.name), the party's \(mount.creatureName) (no rider)" }
        return "\(mount.creatureName) ridden by \(MountText.characterName(rider, in: campaign))"
    }

    private func playerButton(_ title: String, _ image: String, _ kind: CombatAction.Kind, _ player: CampaignMember) -> some View {
        Button {
            playerAction = CombatAction(kind: kind, player: player)
        } label: {
            Label(title, systemImage: image).font(.serif(.subheadline))
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("battle.player.\(kind.rawValue)")
    }

    private func playerHealth(_ player: CampaignMember, campaign: Campaign) -> String {
        let state = campaign.combatState(of: player.id)
        if let report = state.lastReport {
            return "\(state.health(maxHitPoints: report.maxHitPoints).text) · AC \(report.armorClass)"
        }
        let net = state.netDamage
        return net > 0 ? "\(net) damage taken" : "No damage taken"
    }

    @ViewBuilder
    private func entrySheet(_ entry: Entry) -> some View {
        switch entry {
        case .damage(let combatant):
            NumberEntrySheet(title: "Damage \(combatant.name)", prompt: "Damage", confirmTitle: "Deal") { amount in
                guard amount > 0, let creature = combatant.creature else { throw BattleError.invalidAmount }
                _ = try await model.campaigns.changeCreatureHitPoints(creature.id, by: -amount, inCampaign: code)
            }
        case .heal(let combatant):
            NumberEntrySheet(title: "Heal \(combatant.name)", prompt: "Hit points", confirmTitle: "Heal") { amount in
                guard amount > 0, let creature = combatant.creature else { throw BattleError.invalidAmount }
                _ = try await model.campaigns.changeCreatureHitPoints(creature.id, by: amount, inCampaign: code)
            }
        case .initiative(let combatant):
            NumberEntrySheet(title: "\(combatant.name)'s initiative", prompt: "Total", confirmTitle: "Add",
                             footer: "The total they rolled, with their bonus added.", allowsNegative: true) { total in
                _ = try await model.campaigns.setInitiative(total, for: combatant.id, inCampaign: code)
            }
        }
    }

    private func confirmEnd(_ fight: Fight) {
        dialogs.present(ThemedDialog(
            title: "End \(fight.name)?",
            message: "The initiative list closes for everyone.",
            systemImage: "flag.checkered",
            buttons: [DialogButton(title: "End fight", systemImage: "flag.checkered", role: .primary, identifier: "battle.confirmEnd") {
                Task {
                    await run { try await model.campaigns.endFight(inCampaign: code) }
                    model.battleFocus[code] = nil
                }
            }],
            identifier: "battle.endDialog"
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

/// One line of the initiative order: the number, the name and, for creatures, hit points.
struct InitiativeRow: View {
    let combatant: Combatant
    var isCurrent = false
    /// Its drop-down is open on the DM's battle page.
    var isOpen = false
    /// Shows the drop-down arrow (the DM's battle page).
    var showsChevron = false
    /// The fight's round, for how long conditions have left.
    var round = 1
    /// Players don't see creatures' hit points, only whether they're down (allies' they do).
    var showsHitPoints = true
    /// For an ally a player runs: their character's name.
    var controllerName: String?

    var body: some View {
        HStack(spacing: 10) {
            Text(combatant.initiative.map(String.init) ?? "–")
                .font(.serifBold(.headline).monospacedDigit())
                .frame(minWidth: 28, alignment: .trailing)
            VStack(alignment: .leading, spacing: 2) {
                Text(combatant.name)
                    .font(isCurrent ? Font.serifBold(.body) : Font.serif(.body))
                    .strikethrough(combatant.isDefeated)
                if let hp = combatant.hitPointsText, showsHitPoints || combatant.isDefeated || combatant.isAlly {
                    Text(combatant.isDefeated ? "Defeated" : hp)
                        .font(.serif(.caption))
                        .foregroundStyle(combatant.isDefeated ? Theme.crimson : Theme.inkSoft)
                } else if combatant.player != nil {
                    Text(combatant.mountName.map { "Player · riding \($0)" } ?? "Player")
                        .font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
                }
                if combatant.isAlly {
                    Text(controllerName.map { "NPC ally · \($0) runs them" } ?? "NPC ally")
                        .font(.serifItalic(.caption))
                        .foregroundStyle(Theme.inkSoft)
                }
                if combatant.followsRider {
                    Text("Mount · acts on its rider's turn").font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
                } else if combatant.isMount {
                    Text("Mount · own turn").font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
                }
                if !combatant.ongoingDamage.isEmpty {
                    Text("Bleeding")
                        .font(.serifItalic(.caption))
                        .foregroundStyle(Theme.crimson)
                        .accessibilityIdentifier("battle.bleeding.\(combatant.name)")
                }
                if showsHitPoints, !combatant.conditions.isEmpty {
                    Text(combatant.conditions.map(\.condition.name).joined(separator: ", "))
                        .font(.serifItalic(.caption))
                        .foregroundStyle(Theme.crimson)
                        .accessibilityLabel("Status effects: \(combatant.conditions.map(\.condition.name).joined(separator: ", "))")
                }
            }
            Spacer()
            if isCurrent {
                Image(systemName: "flame.fill").foregroundStyle(Theme.crimson)
                    .accessibilityLabel("Their turn")
            }
            if showsChevron {
                Image(systemName: "chevron.down")
                    .rotationEffect(.degrees(isOpen ? 0 : -90))
                    .foregroundStyle(Theme.inkSoft)
                    .accessibilityHidden(true)
            }
        }
        .padding(.leading, combatant.followsRider ? 24 : 0)
        .foregroundStyle(combatant.isDefeated ? Theme.inkSoft : Theme.ink)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// The little initiative list in the top right corner: everyone when the fight is small, otherwise whose turn
/// it is and the next 4. Tap it to shrink it to just the current turn.
struct InitiativeCorner: View {
    let fight: Fight
    @Binding var isCollapsed: Bool

    var body: some View {
        let current = fight.current
        let rows = isCollapsed ? fight.upcoming(1) : fight.cornerList()
        let hidden = fight.turnOrder.count - rows.count
        Button {
            withAnimation(.snappy) { isCollapsed.toggle() }
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text("Initiative").font(.serifBold(.caption))
                    Spacer(minLength: 4)
                    Image(systemName: isCollapsed ? "chevron.down" : "chevron.up").font(.caption2)
                }
                .foregroundStyle(Theme.inkSoft)
                ForEach(rows) { combatant in
                    let isNow = combatant.id == current?.id
                    HStack(spacing: 6) {
                        Text(combatant.initiative.map(String.init) ?? "–")
                            .monospacedDigit()
                            .frame(minWidth: 20, alignment: .trailing)
                        Text(combatant.name).lineLimit(1)
                        if isNow { Image(systemName: "flame.fill").font(.caption2) }
                    }
                    .font(isNow ? Font.serifBold(.subheadline) : Font.serif(.subheadline))
                    .foregroundStyle(isNow ? Theme.crimson : Theme.ink)
                }
                if rows.isEmpty {
                    Text("No one has rolled yet").font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
                }
                if hidden > 0 && !isCollapsed {
                    Text("+\(hidden) more").font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
                }
                if !fight.waiting.isEmpty {
                    Text("Waiting: \(fight.waiting.map(\.name).joined(separator: ", "))")
                        .font(.serif(.caption))
                        .foregroundStyle(Theme.crimson)
                        .lineLimit(2)
                }
            }
            .padding(10)
            .frame(width: 176, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(ThemePalette.card)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.rule, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(Self.spokenSummary(fight, rows: rows)))
        .accessibilityHint(isCollapsed ? "Shows the next turns" : "Shows only the current turn")
        .accessibilityIdentifier("initiative.corner")
    }

    /// e.g. "Initiative, round 2: Goblin 1 (now), Wolf, Aria. Waiting for Bram."
    static func spokenSummary(_ fight: Fight, rows: [Combatant]) -> String {
        let names = rows.map { $0.id == fight.current?.id ? "\($0.name) (now)" : $0.name }
        var text = "Initiative, round \(fight.round): " + (names.isEmpty ? "no one yet" : names.joined(separator: ", ")) + "."
        if !fight.waiting.isEmpty {
            text += " Waiting for \(fight.waiting.map(\.name).joined(separator: ", "))."
        }
        return text
    }
}

/// The parts of a stat block the DM may need mid-fight: abilities, senses, resistances, traits and actions.
struct StatBlockText: View {
    let creature: Creature

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(creature.typeLine).font(.serifItalic(.subheadline))
            Text(Ability.allCases.map { "\($0.rawValue.uppercased()) \(creature.abilityText($0))" }.joined(separator: "  "))
                .font(.serif(.caption))
            ForEach(lines) { line in
                Text("\(Text(line.label).bold()) \(line.value)").font(.serif(.caption))
            }
            ForEach(groups) { group in
                if !group.features.isEmpty {
                    Text(group.title).font(.serifBold(.subheadline)).padding(.top, 4)
                    ForEach(group.features) { feature in
                        Text("\(Text(feature.nameWithUses + ".").bold()) \(feature.statBlockLine)").font(.serif(.caption))
                        if !feature.effectText.isEmpty {
                            Text(feature.effectText).font(.serifItalic(.caption))
                        }
                        if let effect = feature.hitEffect {
                            Text(effect.summary).font(.serifItalic(.caption))
                        }
                    }
                }
            }
        }
        .foregroundStyle(Theme.ink)
        .padding(.vertical, 4)
    }

    private struct Line: Identifiable {
        let label: String
        let value: String
        var id: String { label }
    }

    private struct FeatureGroup: Identifiable {
        let title: String
        let features: [CreatureFeature]
        var id: String { title }
    }

    private var lines: [Line] {
        let all: [(String, String?)] = [
            ("Initiative", creature.initiativeText), ("Saving throws", creature.savingThrowsText), ("Skills", creature.skills),
            ("Vulnerable", creature.damageVulnerabilities), ("Resists", creature.damageResistances),
            ("Immune", creature.damageImmunities), ("Condition immunities", creature.conditionImmunities),
            ("Senses", creature.senses), ("Languages", creature.languages)
        ]
        return all.compactMap { pair in
            guard let value = pair.1, !value.isEmpty else { return nil }
            return Line(label: pair.0, value: value)
        }
    }

    private var groups: [FeatureGroup] {
        [FeatureGroup(title: "Traits", features: creature.traits), FeatureGroup(title: "Actions", features: creature.actions),
         FeatureGroup(title: "Bonus actions", features: creature.bonusActionList),
         FeatureGroup(title: "Reactions", features: creature.reactions),
         FeatureGroup(title: "Legendary actions", features: creature.legendaryActions)]
    }
}
