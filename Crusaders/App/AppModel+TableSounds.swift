import Foundation
import CrusadersKit

extension AppModel {
    /// Makes this phone play a sound for every spell, attack and ability rolled in the campaign from now on,
    /// and start the fight playlist when a fight starts. Meant for the DM's phone, connected to the room's speaker.
    func startTableSounds(inCampaign code: String) {
        // Only the DM's phone plays the table's sound and changes its settings.
        guard isDungeonMaster(inCampaign: code) else { return }
        tableAudio.startHub(code: code) { [weak self] in
            await self?.tableState(inCampaign: code) ?? TableAudio.TableState(messages: [], activeFightID: nil)
        }
    }

    /// The party chat and the fight going on, for the table's sound.
    func tableState(inCampaign code: String) async -> TableAudio.TableState {
        let messages = await latestPartyMessages(inCampaign: code)
        return TableAudio.TableState(messages: messages, activeFightID: campaigns.campaign(code: code)?.activeFight?.id)
    }

    /// Whether you're the DM of this campaign: only the DM can change sounds, music, cut scenes and lights.
    func isDungeonMaster(inCampaign code: String) -> Bool {
        campaigns.campaign(code: code).map { campaigns.role(in: $0) == .dungeonMaster } ?? false
    }

    func stopTableSounds() {
        tableAudio.stopHub()
    }

    /// Picks the hub up again when the DM opens the campaign it was playing for last time.
    func resumeTableSoundsIfNeeded(inCampaign code: String) {
        guard tableAudio.hubCampaignCode != code, tableAudio.wasHub(for: code), isDungeonMaster(inCampaign: code) else { return }
        startTableSounds(inCampaign: code)
    }

    /// Loads the party chat and returns it.
    func latestPartyMessages(inCampaign code: String) async -> [ChatMessage] {
        guard let campaign = campaigns.campaign(code: code) else { return [] }
        await chat.load(.party, campaign: campaign, viewer: campaigns.me)
        return chat.messages(in: .party, campaign: campaign, viewer: campaigns.me)
    }
}
