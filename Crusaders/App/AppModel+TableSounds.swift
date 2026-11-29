import Foundation
import CrusadersKit

extension AppModel {
    /// Makes this phone play a sound for every spell, attack and ability rolled in the campaign from now on.
    /// Meant for the DM's phone, connected to the room's speaker.
    func startTableSounds(inCampaign code: String) {
        tableAudio.startHub(code: code) { [weak self] in
            await self?.latestPartyMessages(inCampaign: code) ?? []
        }
    }

    func stopTableSounds() {
        tableAudio.stopHub()
    }

    /// Picks the hub up again when the DM opens the campaign it was playing for last time.
    func resumeTableSoundsIfNeeded(inCampaign code: String) {
        guard tableAudio.hubCampaignCode != code, tableAudio.wasHub(for: code),
              campaigns.campaign(code: code).map({ campaigns.role(in: $0) == .dungeonMaster }) == true else { return }
        startTableSounds(inCampaign: code)
    }

    /// Loads the party chat and returns it.
    func latestPartyMessages(inCampaign code: String) async -> [ChatMessage] {
        guard let campaign = campaigns.campaign(code: code) else { return [] }
        await chat.load(.party, campaign: campaign, viewer: campaigns.me)
        return chat.messages(in: .party, campaign: campaign, viewer: campaigns.me)
    }
}
