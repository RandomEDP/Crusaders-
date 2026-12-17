import XCTest
@testable import CrusadersKit

/// A campaign directory whose saves can be held back (like a slow connection) or made to fail (like no signal).
/// It remembers the order saves reached it in.
private actor GatedDirectory: CampaignDirectory {
    private let inner = InMemoryCampaignDirectory()
    private var isHolding = false
    private var isFailing = false
    private(set) var savedIDs: [UUID] = []

    func hold() { isHolding = true }
    func release() { isHolding = false }
    func fail(_ failing: Bool) { isFailing = failing }

    private func gate() async throws {
        while isHolding { try await Task.sleep(nanoseconds: 1_000_000) }
        if isFailing { throw CampaignError.directoryUnavailable }
    }

    func publish(_ campaign: Campaign) async throws { try await inner.publish(campaign) }

    func campaign(forJoinCode code: String) async throws -> Campaign? {
        try await inner.campaign(forJoinCode: code)
    }

    func addPlayer(_ player: CampaignMember, toCampaignWithCode code: String) async throws -> Campaign {
        try await inner.addPlayer(player, toCampaignWithCode: code)
    }

    func record(_ change: InventoryChange, inCampaignWithCode code: String) async throws -> Campaign {
        try await gate(); savedIDs.append(change.id)
        return try await inner.record(change, inCampaignWithCode: code)
    }

    func record(_ change: LoadoutChange, inCampaignWithCode code: String) async throws -> Campaign {
        try await gate(); savedIDs.append(change.id)
        return try await inner.record(change, inCampaignWithCode: code)
    }

    func record(_ events: [CombatEvent], inCampaignWithCode code: String) async throws -> Campaign {
        try await gate(); savedIDs += events.map(\.id)
        return try await inner.record(events, inCampaignWithCode: code)
    }

    func record(_ change: CoinChange, inCampaignWithCode code: String) async throws -> Campaign {
        try await gate(); savedIDs.append(change.id)
        return try await inner.record(change, inCampaignWithCode: code)
    }

    func record(_ change: CustomItemChange, inCampaignWithCode code: String) async throws -> Campaign {
        try await gate(); savedIDs.append(change.id)
        return try await inner.record(change, inCampaignWithCode: code)
    }

    func record(_ change: PortraitChange, inCampaignWithCode code: String) async throws -> Campaign {
        try await gate(); savedIDs.append(change.id)
        return try await inner.record(change, inCampaignWithCode: code)
    }
}

/// Buttons answer at once: the DM's phone shows a change straight away and saves it to iCloud in the background.
@MainActor
final class BackgroundSaveTests: XCTestCase {
    private let code = "818181"
    private var directory: GatedDirectory!
    private var dm: CampaignManager!
    private var player: CampaignManager!

    override func setUp() async throws {
        directory = GatedDirectory()
        dm = CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence(), isShared: true,
                             savesInBackground: true, makeCode: { "818181" }, newMemberID: { "dm" })
        player = CampaignManager(directory: directory, persistence: InMemoryCampaignPersistence(), newMemberID: { "p1" })
        try await dm.create(name: "Tomb", yourName: "Dana")
        try await player.join(code: code, yourName: "Sam", character: PlayerCharacter(name: "Aria", race: "", characterClass: ""))
        await dm.refresh()
    }

    private func notes(_ manager: CampaignManager) -> [String?] {
        manager.campaign(code: code)?.combatState(of: "p1").events.map(\.note) ?? []
    }

    func testAChangeShowsAtOnceAndReachesTheOtherPhonesOnceSaved() async throws {
        await directory.hold()
        try await dm.dealDamage(4, to: "p1", inCampaign: code)
        // On the DM's screen straight away, while iCloud hasn't got it yet.
        XCTAssertEqual(notes(dm), ["Took 4 damage"])
        XCTAssertEqual(dm.pendingSaveCount, 1)
        let stored = try await directory.campaign(forJoinCode: code)
        XCTAssertEqual(stored?.combatEvents.count, 0)

        await directory.release()
        await dm.waitForSaves()
        XCTAssertEqual(dm.pendingSaveCount, 0)
        XCTAssertNil(dm.saveProblem)
        await player.refresh()
        XCTAssertEqual(notes(player), ["Took 4 damage"])
    }

    func testAFailedSaveIsUndoneAndSaysSo() async throws {
        await directory.hold()
        await directory.fail(true)
        try await dm.dealDamage(4, to: "p1", inCampaign: code)
        XCTAssertEqual(notes(dm), ["Took 4 damage"])

        await directory.release()
        await dm.waitForSaves()
        XCTAssertEqual(notes(dm), [], "a change that wasn't saved doesn't stay on the screen")
        XCTAssertNotNil(dm.saveProblem)
        XCTAssertEqual(dm.pendingSaveCount, 0)

        // Once the signal's back, the next change saves as normal.
        dm.saveProblem = nil
        await directory.fail(false)
        try await dm.heal(2, for: "p1", inCampaign: code)
        await dm.waitForSaves()
        XCTAssertNil(dm.saveProblem)
        await player.refresh()
        XCTAssertEqual(notes(player), ["Regained 2 HP"])
    }

    func testSavesReachICloudInTheOrderTheyWereMade() async throws {
        await directory.hold()
        try await dm.dealDamage(1, to: "p1", inCampaign: code)
        try await dm.dealDamage(2, to: "p1", inCampaign: code)
        try await dm.heal(3, for: "p1", inCampaign: code)
        try await dm.giveCoins(5, of: .gp, to: "p1", inCampaign: code)
        XCTAssertEqual(dm.pendingSaveCount, 4)
        await directory.release()
        await dm.waitForSaves()

        let campaign = try XCTUnwrap(dm.campaign(code: code))
        let expected = campaign.combatEvents.filter { $0.playerID == "p1" }.map(\.id) + campaign.coinChanges.map(\.id)
        let saved = await directory.savedIDs
        XCTAssertEqual(saved, expected)
        await player.refresh()
        XCTAssertEqual(notes(player), ["Took 1 damage", "Took 2 damage", "Regained 3 HP"])
        XCTAssertEqual(player.campaign(code: code)?.purse(of: "p1").counts[.gp], 5)
    }

    func testARefreshWhileSavingKeepsTheChangeOnScreen() async throws {
        await directory.hold()
        try await dm.dealDamage(4, to: "p1", inCampaign: code)
        // The battle screen's refresh fetches a copy from before the save.
        await dm.refresh(code: code)
        await dm.refresh()
        XCTAssertEqual(notes(dm), ["Took 4 damage"])
        await directory.release()
        await dm.waitForSaves()
        await dm.refresh(code: code)
        XCTAssertEqual(notes(dm), ["Took 4 damage"])
    }

    func testRulesAreStillCheckedStraightAway() async throws {
        await directory.hold()
        await assertThrows(CombatError.invalidAmount) {
            try await self.dm.dealDamage(0, to: "p1", inCampaign: self.code)
        }
        await assertThrows(CampaignError.playerNotFound) {
            try await self.dm.dealDamage(3, to: "nobody", inCampaign: self.code)
        }
        XCTAssertEqual(dm.pendingSaveCount, 0)
        await directory.release()
    }

    func testAManagerWithoutBackgroundSavesStillWaitsForEachSave() async throws {
        await directory.fail(true)
        await assertThrows(CampaignError.directoryUnavailable) {
            try await self.player.restOwnCharacter(inCampaign: self.code)
        }
        XCTAssertEqual(player.pendingSaveCount, 0)
    }

    func testRemovingLogEntriesTakesOnlyThoseOff() {
        let keep = CombatEvent(playerID: "p1", kind: .healing(amount: 1), authorID: "dm", date: Date(timeIntervalSince1970: 1))
        let drop = CombatEvent(playerID: "p1", kind: .damage(amount: 2, type: .none), authorID: "dm",
                               date: Date(timeIntervalSince1970: 2))
        let coins = CoinChange(playerID: "p1", deltas: [.gp: 1], authorID: "dm")
        var campaign = Campaign(name: "T", joinCode: code, dungeonMaster: CampaignMember(id: "dm", name: "Dana"),
                                combatEvents: [keep, drop], coinChanges: [coins])
        campaign.removeLogEntries([drop.id, coins.id])
        XCTAssertEqual(campaign.combatEvents.map(\.id), [keep.id])
        XCTAssertEqual(campaign.coinChanges, [])
    }
}

@MainActor
private func assertThrows<E: Error & Equatable>(
    _ expected: E,
    file: StaticString = #filePath,
    line: UInt = #line,
    _ body: () async throws -> Any
) async {
    do {
        _ = try await body()
        XCTFail("expected \(expected)", file: file, line: line)
    } catch {
        XCTAssertEqual(error as? E, expected, file: file, line: line)
    }
}
