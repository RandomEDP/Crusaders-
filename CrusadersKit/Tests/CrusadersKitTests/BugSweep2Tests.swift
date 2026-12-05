import XCTest
@testable import CrusadersKit

// Bugs found in the second bug sweep (5 December 2026), each with the test that shows it's fixed.

/// A campaign directory whose search for players lags behind the saves that list them, as iCloud's can for a
/// few seconds: players in `hidden` are saved, but every campaign it answers with leaves them off the party list.
private actor PlayerListLagDirectory: CampaignDirectory {
    private let inner = InMemoryCampaignDirectory()
    private var hidden: Set<String> = []

    func hide(_ playerID: String) { hidden.insert(playerID) }
    func catchUp() { hidden = [] }

    private func lagging(_ campaign: Campaign) -> Campaign {
        var copy = campaign
        for id in hidden { copy.removePlayer(id: id) }
        return copy
    }

    func publish(_ campaign: Campaign) async throws { try await inner.publish(campaign) }

    func campaign(forJoinCode code: String) async throws -> Campaign? {
        try await inner.campaign(forJoinCode: code).map(lagging)
    }

    func addPlayer(_ player: CampaignMember, toCampaignWithCode code: String) async throws -> Campaign {
        lagging(try await inner.addPlayer(player, toCampaignWithCode: code))
    }

    func record(_ change: InventoryChange, inCampaignWithCode code: String) async throws -> Campaign {
        lagging(try await inner.record(change, inCampaignWithCode: code))
    }

    func record(_ change: LoadoutChange, inCampaignWithCode code: String) async throws -> Campaign {
        lagging(try await inner.record(change, inCampaignWithCode: code))
    }

    func record(_ events: [CombatEvent], inCampaignWithCode code: String) async throws -> Campaign {
        lagging(try await inner.record(events, inCampaignWithCode: code))
    }

    func record(_ change: CoinChange, inCampaignWithCode code: String) async throws -> Campaign {
        lagging(try await inner.record(change, inCampaignWithCode: code))
    }

    func record(_ change: CustomItemChange, inCampaignWithCode code: String) async throws -> Campaign {
        lagging(try await inner.record(change, inCampaignWithCode: code))
    }

    func record(_ change: PortraitChange, inCampaignWithCode code: String) async throws -> Campaign {
        lagging(try await inner.record(change, inCampaignWithCode: code))
    }

    func removePlayer(_ memberID: String, fromCampaignWithCode code: String) async throws {
        try await inner.removePlayer(memberID, fromCampaignWithCode: code)
    }

    func deleteCampaign(code: String) async throws {
        try await inner.deleteCampaign(code: code)
    }
}

@MainActor
final class JoiningWhileICloudLagsTests: XCTestCase {
    private let code = "717171"

    func testAPlayerWhoJustJoinedIsInTheCampaignOnTheirOwnPhone() async throws {
        let directory = PlayerListLagDirectory()
        let dm = CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence(),
                                 makeCode: { "717171" }, newMemberID: { "dm" })
        let player = CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence(), newMemberID: { "p1" })
        try await dm.create(name: "Road", yourName: "Dana")

        // iCloud saves the new player straight away, but its search doesn't list them for a few seconds.
        await directory.hide("p1")
        var aria = PlayerCharacter(name: "Aria", race: "", characterClass: "")
        let joined = try await player.join(code: code, yourName: "Sam", character: aria)

        // The joining phone used to get a campaign without its own player in it: no role, no chat, no initiative.
        XCTAssertEqual(joined.role(of: "p1"), .player)
        XCTAssertEqual(player.campaign(code: code)?.role(of: "p1"), .player)

        // The campaign screen's refreshes, the campaign list's refresh and saves all come back lagging too.
        await player.refresh(code: code)
        XCTAssertEqual(player.campaign(code: code)?.role(of: "p1"), .player)
        await player.refresh()
        XCTAssertEqual(player.campaign(code: code)?.role(of: "p1"), .player)
        try await player.reportStatus(maxHitPoints: 12, armorClass: 14, inCampaign: code)
        XCTAssertEqual(player.campaign(code: code)?.role(of: "p1"), .player)
        XCTAssertEqual(player.campaign(code: code)?.player(id: "p1")?.character?.name, "Aria")

        // A new name (or level) shows on this phone straight away, not after the search catches up.
        aria.name = "Aria the Bold"
        try await player.updateCharacter(aria, inCampaign: code)
        XCTAssertEqual(player.campaign(code: code)?.player(id: "p1")?.character?.name, "Aria the Bold")

        // Once it catches up, everyone sees the player.
        await directory.catchUp()
        await dm.refresh()
        XCTAssertEqual(dm.campaign(code: code)?.player(id: "p1")?.character?.name, "Aria the Bold")

        // Leaving still takes the campaign off the player's phone.
        try await player.leaveCampaign(code: code)
        XCTAssertNil(player.campaign(code: code))
    }

    func testOnlyTheUserIsKeptOnTheListOtherPlayersComeFromICloud() async throws {
        let directory = PlayerListLagDirectory()
        let dm = CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence(),
                                 makeCode: { "717171" }, newMemberID: { "dm" })
        let player = CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence(), newMemberID: { "p1" })
        try await dm.create(name: "Road", yourName: "Dana")
        try await player.join(code: code, yourName: "Sam", character: PlayerCharacter(name: "Aria", race: "", characterClass: ""))
        await dm.refresh()
        XCTAssertNotNil(dm.campaign(code: code)?.player(id: "p1"))

        // Someone who left really goes from the DM's list.
        try await player.leaveCampaign(code: code)
        await dm.refresh()
        XCTAssertNil(dm.campaign(code: code)?.player(id: "p1"))
        XCTAssertEqual(dm.campaign(code: code)?.role(of: "dm"), .dungeonMaster)
    }
}

final class InitiativeTieTests: XCTestCase {
    func testAPlayersInitiativeModifierBreaksTiesLikeACreatures() throws {
        let dm = CampaignMember(id: "dm", name: "Dana")
        let wolf = BattleCreature(creatureID: "wolf", creatureName: "Wolf", name: "Wolf", armorClass: 13,
                                  maxHitPoints: 11, initiativeBonus: 2)
        let start = FightStart(folderID: UUID(), encounterID: UUID(), name: "Ambush", creatures: [wolf],
                               creatureInitiatives: [CreatureInitiative(creatureID: wolf.id, natural: 13, total: 15)],
                               playerIDs: ["quick", "slow", "typed"])
        let begin = Date(timeIntervalSince1970: 1_000)
        func rolled(_ id: String, total: Int, natural: Int?, at offset: Double) -> CombatEvent {
            CombatEvent(playerID: id, kind: .initiativeRolled(fightID: start.fightID, total: total, natural: natural),
                        authorID: id, date: begin.addingTimeInterval(offset))
        }
        let campaign = Campaign(
            name: "Road", joinCode: "727272", dungeonMaster: dm,
            players: [CampaignMember(id: "quick", name: "Sam", character: CampaignCharacter(id: UUID(), name: "Quick", summary: "")),
                      CampaignMember(id: "slow", name: "Lee", character: CampaignCharacter(id: UUID(), name: "Slow", summary: "")),
                      CampaignMember(id: "typed", name: "Kim", character: CampaignCharacter(id: UUID(), name: "Typed", summary: ""))],
            combatEvents: [
                CombatEvent(playerID: "", kind: .fightStarted(start), authorID: "dm", date: begin),
                // All three tie with the wolf's 15. Quick rolled 11 + 4, Slow rolled 15 + 0.
                rolled("quick", total: 15, natural: 11, at: 1),
                rolled("slow", total: 15, natural: 15, at: 2),
                // The DM typed in a total without the d20: no modifier is known.
                rolled("typed", total: 15, natural: nil, at: 3)
            ])
        let fight = try XCTUnwrap(campaign.activeFight)
        // Players used to count as +0 in a tie, so the wolf (+2) always went before a quicker character (+4).
        XCTAssertEqual(fight.ranked.map(\.name), ["Quick", "Wolf", "Slow", "Typed"])
        XCTAssertEqual(fight.combatant(id: "quick")?.initiativeBonus, 4)
        XCTAssertEqual(fight.combatant(id: "typed")?.initiativeBonus, 0)
    }
}

@MainActor
final class LeftPlayerChatHistoryTests: XCTestCase {
    private let code = "737373"

    private func campaign() -> Campaign {
        // "gone" played here (their phone reported their max HP and AC) and then left.
        Campaign(name: "Road", joinCode: code, dungeonMaster: CampaignMember(id: "dm", name: "Dana"),
                 players: [CampaignMember(id: "p1", name: "Sam")],
                 combatEvents: [CombatEvent(playerID: "gone", kind: .statusReport(maxHitPoints: 10, armorClass: 12),
                                            authorID: "gone")])
    }

    func testWhatAPlayerWhoLeftSaidStaysInThePartyChat() async throws {
        let campaign = campaign()
        let before = Date(timeIntervalSince1970: 1_000)
        let goodbye = ChatMessage(channel: .party, senderID: "gone", senderName: "Kim", text: "See you all!", sentAt: before)
        let stranger = ChatMessage(channel: .party, senderID: "stranger", senderName: "?", text: "Hi",
                                   sentAt: before.addingTimeInterval(1))
        let sam = ChatMessage(channel: .party, senderID: "p1", senderName: "Sam", text: "Bye Kim",
                              sentAt: before.addingTimeInterval(2))
        XCTAssertTrue(campaign.allows(goodbye))
        XCTAssertFalse(campaign.allows(stranger), "someone who never played here")
        XCTAssertFalse(campaign.allows(ChatMessage(channel: .party, senderID: "gone", senderName: "Kim", text: "Boo",
                                                   isNarration: true)), "only the DM narrates")
        XCTAssertFalse(campaign.allows(ChatMessage(channel: .whisper(playerID: "gone"), senderID: "gone", senderName: "Kim",
                                                   text: "Psst")), "their private chat went with them")

        // Loading the party chat used to drop everything they'd said, leaving half a conversation.
        let service = InMemoryChatService(messages: [InMemoryChatService.key(code, .party): [goodbye, stranger, sam]])
        let chat = CampaignChat(service: service)
        await chat.load(.party, campaign: campaign, viewer: CampaignMember(id: "p1", name: "Sam"))
        XCTAssertEqual(chat.messages(in: .party, campaign: campaign, viewer: CampaignMember(id: "p1", name: "Sam")).map(\.text),
                       ["See you all!", "Bye Kim"])

        // They can't send anything new.
        do {
            try await chat.send("Still here", in: .party, campaign: campaign, as: CampaignMember(id: "gone", name: "Kim"))
            XCTFail("a player who left can't post")
        } catch let error as ChatError {
            XCTAssertEqual(error, .notAllowed)
        }
    }
}
