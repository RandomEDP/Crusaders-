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
                if let focus = focused(fight) {
                    controls(for: focus, fight: fight, campaign: campaign)
                }
                orderSection(fight)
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
                    await run { try await model.campaigns.nextTurn(inCampaign: code) }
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

    /// The DM is controlling whoever they tapped, or whoever's turn it is.
    private func focused(_ fight: Fight) -> Combatant? {
        if let id = model.battleFocus[code], let picked = fight.combatant(id: id) { return picked }
        return fight.current
    }

    @ViewBuilder
    private func waitingSection(_ fight: Fight) -> some View {
        if !fight.waiting.isEmpty {
            ThemedSection {
                ForEach(fight.waiting) { player in
                    HStack {
                        Text(player.name)
                        Spacer()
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

    @ViewBuilder
    private func controls(for combatant: Combatant, fight: Fight, campaign: Campaign) -> some View {
        let isCurrent = combatant.id == fight.current?.id
        if let creature = combatant.creature {
            CreatureControls(code: code, combatant: combatant, battleCreature: creature,
                             isCurrent: isCurrent, entry: $entry, errorMessage: $errorMessage)
        } else if let player = combatant.player {
            ThemedSection {
                Text(playerHealth(player, campaign: campaign))
                    .font(.serifBold(.headline))
                    .accessibilityIdentifier("battle.playerHP")
                HStack {
                    playerButton("Damage", "burst", .damage, player)
                    playerButton("Heal", "cross.case", .heal, player)
                    playerButton("Temp HP", "shield.lefthalf.filled", .temporary, player)
                }
                Button {
                    entry = .initiative(combatant)
                } label: {
                    Label("Change initiative (\(combatant.initiative.map(String.init) ?? "none"))", systemImage: "number")
                }
                .accessibilityIdentifier("battle.changeInitiative")
            } header: {
                Text(isCurrent ? "\(combatant.name)'s turn" : combatant.name)
            } footer: {
                Text("Players roll their own attacks on their phones. Their rolls show up in the party chat.")
            }
        }
        if !isCurrent, fight.current != nil {
            Button {
                model.battleFocus[code] = nil
            } label: {
                Label("Back to whoever's turn it is", systemImage: "arrow.uturn.backward")
            }
            .accessibilityIdentifier("battle.focusCurrent")
            .parchmentRow()
        }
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

    /// Everyone in initiative order. Tap someone to control them.
    private func orderSection(_ fight: Fight) -> some View {
        ThemedSection {
            ForEach(fight.ranked) { combatant in
                Button {
                    model.battleFocus[code] = combatant.id
                } label: {
                    InitiativeRow(combatant: combatant, isCurrent: combatant.id == fight.current?.id,
                                  isFocused: combatant.id == focused(fight)?.id)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("battle.order.\(combatant.name)")
            }
        } header: {
            Text("Initiative order")
        } footer: {
            Text("Tap a creature or player to control them. Creatures at 0 HP are skipped.")
        }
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
    var isFocused = false
    /// Players don't see creatures' hit points, only whether they're down.
    var showsHitPoints = true

    var body: some View {
        HStack(spacing: 10) {
            Text(combatant.initiative.map(String.init) ?? "–")
                .font(.serifBold(.headline).monospacedDigit())
                .frame(minWidth: 28, alignment: .trailing)
            VStack(alignment: .leading, spacing: 2) {
                Text(combatant.name)
                    .font(isCurrent ? Font.serifBold(.body) : Font.serif(.body))
                    .strikethrough(combatant.isDefeated)
                if let hp = combatant.hitPointsText, showsHitPoints || combatant.isDefeated {
                    Text(combatant.isDefeated ? "Defeated" : hp)
                        .font(.serif(.caption))
                        .foregroundStyle(combatant.isDefeated ? Theme.crimson : Theme.inkSoft)
                } else if combatant.player != nil {
                    Text("Player").font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
                }
            }
            Spacer()
            if isCurrent {
                Image(systemName: "flame.fill").foregroundStyle(Theme.crimson)
                    .accessibilityLabel("Their turn")
            } else if isFocused {
                Image(systemName: "hand.point.left").foregroundStyle(Theme.inkSoft)
                    .accessibilityLabel("Controlling")
            }
        }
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

/// The creature the DM is controlling: hit points, AC and speed, Damage and Heal, tap-to-roll attacks,
/// and the rest of its stat block.
struct CreatureControls: View {
    let code: String
    let combatant: Combatant
    let battleCreature: BattleCreature
    let isCurrent: Bool
    @Binding var entry: BattleScreen.Entry?
    @Binding var errorMessage: String?

    @Environment(AppModel.self) private var model
    @Environment(\.dialogs) private var dialogs
    @State private var isSharing = false

    var body: some View {
        let creature = model.creature(for: battleCreature)
        ThemedSection {
            VStack(alignment: .leading, spacing: 4) {
                Text(combatant.isDefeated ? "Defeated" : (combatant.hitPointsText ?? ""))
                    .font(.serifBold(.title3))
                    .foregroundStyle(combatant.isDefeated ? Theme.crimson : Theme.ink)
                    .accessibilityIdentifier("battle.creatureHP")
                Text(["AC \(battleCreature.armorClass)", creature.map { "Speed \($0.speed)" }]
                        .compactMap { $0 }.joined(separator: " · "))
                    .font(.serif(.subheadline))
                    .foregroundStyle(Theme.inkSoft)
            }
            HStack {
                Button {
                    entry = .damage(combatant)
                } label: {
                    Label("Damage", systemImage: "burst").font(.serif(.subheadline))
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("battle.creatureDamage")
                Button {
                    entry = .heal(combatant)
                } label: {
                    Label("Heal", systemImage: "cross.case").font(.serif(.subheadline))
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("battle.creatureHeal")
            }
            if let lastRoll = model.battleRolls[code] {
                VStack(alignment: .leading, spacing: 6) {
                    Text(lastRoll)
                        .font(.serif(.subheadline))
                        .accessibilityIdentifier("battle.lastRoll")
                    HStack {
                        Button {
                            Task { await share(lastRoll) }
                        } label: {
                            Label("Share in party chat", systemImage: "bubble.left")
                        }
                        .disabled(isSharing)
                        .accessibilityIdentifier("battle.shareRoll")
                        Spacer()
                        Button("Clear") { model.battleRolls[code] = nil }
                            .accessibilityIdentifier("battle.clearRoll")
                    }
                    .buttonStyle(.borderless)
                    .font(.serif(.subheadline))
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(Theme.card))
            }
            if let creature {
                ForEach(creature.attackOptions) { attack in
                    Button {
                        chooseHowToAttack(attack)
                    } label: {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(attack.name).font(.serifBold(.headline))
                                if let damage = attack.damage {
                                    Text([damage.text, attack.damageType].compactMap { $0 }.joined(separator: " "))
                                        .font(.serif(.subheadline))
                                }
                            }
                            Spacer()
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(attack.attackBonus.map(AbilityScores.signed) ?? attack.saveText ?? "")
                                    .font(.serifBold(.headline))
                                    .monospacedDigit()
                                Image(systemName: "dice").foregroundStyle(Theme.crimson).accessibilityHidden(true)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(combatant.isDefeated)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("battle.attack.\(attack.name)")
                }
                DisclosureGroup("Stat block") {
                    StatBlockText(creature: creature)
                }
                .font(.serif(.subheadline))
                .accessibilityIdentifier("battle.statBlock")
            } else {
                Text("This creature isn't in the Library any more, so only its hit points and AC are here.")
                    .font(.serif(.footnote))
                    .foregroundStyle(Theme.inkSoft)
            }
        } header: {
            Text(isCurrent ? "\(combatant.name)'s turn" : "Controlling \(combatant.name)")
        } footer: {
            Text("Rolls stay on your phone unless you share them.")
        }
    }

    private func chooseHowToAttack(_ attack: AttackOption) {
        guard attack.attackBonus != nil else {
            roll(attack, mode: .normal)
            return
        }
        dialogs.present(ThemedDialog(
            title: "\(combatant.name): \(attack.name)",
            message: nil,
            systemImage: "dice",
            buttons: RollMode.allCases.map { mode in
                DialogButton(title: mode.title, systemImage: mode.systemImage,
                             role: mode == .normal ? .primary : .standard,
                             identifier: "battle.attackMode.\(mode.rawValue)") {
                    roll(attack, mode: mode)
                }
            },
            identifier: "battle.attackDialog"
        ))
    }

    private func roll(_ attack: AttackOption, mode: RollMode) {
        let name = combatant.name
        Task {
            let title = mode == .normal ? "\(name): \(attack.name)" : "\(name): \(attack.name), \(mode.shortTitle)"
            guard let choice = await dialogs.rollDice(title, dice: model.creatureAttackDice(attack, mode: mode)) else { return }
            model.battleRolls[code] = model.rollCreatureAttack(attack, by: name, mode: mode, roller: choice.roller)
        }
    }

    private func share(_ text: String) async {
        isSharing = true
        defer { isSharing = false }
        let outcome = await model.shareInPartyChat(text, inCampaign: code)
        if let problem = outcome.problem {
            errorMessage = problem
        } else {
            model.battleRolls[code] = nil
            errorMessage = nil
        }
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
                        Text("\(Text(feature.name + ".").bold()) \(feature.description)").font(.serif(.caption))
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
            ("Saving throws", creature.savingThrows), ("Skills", creature.skills),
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
         FeatureGroup(title: "Reactions", features: creature.reactions),
         FeatureGroup(title: "Legendary actions", features: creature.legendaryActions)]
    }
}
