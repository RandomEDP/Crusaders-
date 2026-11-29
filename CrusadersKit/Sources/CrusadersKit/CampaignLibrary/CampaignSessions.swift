import Foundation

/// The start of a numbered play session, as the DM pressed "New session".
public struct SessionStart: Hashable, Sendable, Identifiable {
    /// 2 for the first press (session 1 is the campaign's start), 3 for the next, and so on.
    public let number: Int
    public let date: Date
    public let eventID: UUID

    public var id: UUID { eventID }

    public var title: String { "Session \(number)" }
}

/// One row of a chat: a message, or the line where a new session started.
public enum ChatTimelineItem: Hashable, Sendable, Identifiable {
    case message(ChatMessage)
    case sessionDivider(SessionStart)

    public var id: String {
        switch self {
        case .message(let message): return "message-\(message.id.uuidString)"
        case .sessionDivider(let start): return "session-\(start.eventID.uuidString)"
        }
    }
}

extension Campaign {
    /// Every "New session" the DM pressed, oldest first and numbered from 2.
    /// Only the DM's presses count, whatever number a record claims.
    public var sessionStarts: [SessionStart] {
        let presses = combatEvents.filter { event in
            guard event.authorID == dungeonMaster.id, case .sessionStarted = event.kind else { return false }
            return true
        }
        return presses.enumerated().map { index, event in
            SessionStart(number: index + 2, date: event.date, eventID: event.id)
        }
    }

    /// The session being played now. A campaign starts in session 1.
    public var currentSession: Int { sessionStarts.count + 1 }

    /// Chat messages with a session line drawn after the last message of each earlier session,
    /// e.g. [hello, ────── Session 2 ──────, welcome back].
    public func chatTimeline(_ messages: [ChatMessage]) -> [ChatTimelineItem] {
        var items: [ChatTimelineItem] = []
        var starts = sessionStarts[...]
        for message in messages {
            while let start = starts.first, start.date <= message.sentAt {
                items.append(.sessionDivider(start))
                starts = starts.dropFirst()
            }
            items.append(.message(message))
        }
        items += starts.map { .sessionDivider($0) }
        return items
    }
}

extension CampaignManager {
    /// The DM starts the next session: the chat gets a "Session N" line and everyone's notes allowance starts again.
    /// Saved as a combat event, so iCloud needs no new record type.
    @discardableResult
    public func startNewSession(inCampaign code: String) async throws -> Campaign {
        let campaign = try requireCampaign(code)
        guard campaign.role(of: me.id) == .dungeonMaster else { throw CombatError.onlyDungeonMaster }
        return try await record([CombatEvent(playerID: "", kind: .sessionStarted(number: campaign.currentSession + 1),
                                             authorID: me.id, date: nextDate(campaign),
                                             note: "Session \(campaign.currentSession + 1) started")], code: code)
    }
}
