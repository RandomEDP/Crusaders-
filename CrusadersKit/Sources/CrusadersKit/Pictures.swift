import Foundation

/// Size rules for pictures on items, creatures and characters.
///
/// Pictures are saved as small JPEGs inside the JSON the app already stores (item and creature
/// records, campaign records, the character's own record), so no new iCloud fields are needed.
/// A CloudKit record holds at most 1 MB, and the free iCloud tier is small, so they stay tiny.
public enum PictureLimits {
    /// The longest side, in pixels, a picture is shrunk to before saving.
    public static let maxPixelSize = 512
    /// The most a saved picture may weigh. JSON stores it as base64, a third bigger again.
    public static let maxBytes = 150_000

    public static let tooLargeMessage = "That picture is too big to save. Try a different one."

    /// Whether a picture can be saved: none at all, or a non-empty one under `maxBytes`.
    public static func accepts(_ picture: Data?) -> Bool {
        guard let picture else { return true }
        return !picture.isEmpty && picture.count <= maxBytes
    }

    /// The width and height a picture of this size is shrunk to, keeping its shape. Never made bigger.
    public static func fittedSize(width: Double, height: Double, maxSide: Int = maxPixelSize) -> (width: Int, height: Int) {
        guard width > 0, height > 0 else { return (0, 0) }
        let scale = min(1, Double(maxSide) / max(width, height))
        return (max(1, Int((width * scale).rounded())), max(1, Int((height * scale).rounded())))
    }
}

public enum PictureError: Error, Equatable, LocalizedError {
    case tooLarge

    public var errorDescription: String? { PictureLimits.tooLargeMessage }
}

/// A player sets, changes or removes their character's picture in one campaign, so the DM and the
/// party see it. Stored in the campaign like the other change logs; the latest one from the player counts.
public struct PortraitChange: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public var playerID: String
    /// The character the picture belongs to, so a picture never sticks to a different character.
    public var characterID: UUID
    /// Nil when the picture was removed.
    public var picture: Data?
    public var authorID: String
    public var date: Date

    public init(id: UUID = UUID(), playerID: String, characterID: UUID, picture: Data?, authorID: String, date: Date = Date()) {
        self.id = id
        self.playerID = playerID
        self.characterID = characterID
        self.picture = picture
        self.authorID = authorID
        self.date = date
    }
}

extension Campaign {
    /// Adds a picture change to the log, once.
    public mutating func apply(_ change: PortraitChange) {
        guard !portraitChanges.contains(where: { $0.id == change.id }) else { return }
        portraitChanges.append(change)
        portraitChanges.sort { ($0.date, $0.id.uuidString) < ($1.date, $1.id.uuidString) }
    }

    /// Only the player can change their own character's picture, and only to a picture of a size the app accepts.
    public func allows(_ change: PortraitChange) -> Bool {
        change.authorID == change.playerID && PictureLimits.accepts(change.picture)
    }

    /// The picture of the character a player plays here, as they last shared it. Nil if they never did.
    public func picture(of playerID: String) -> Data? {
        guard let characterID = player(id: playerID)?.character?.id else { return nil }
        return portraitChanges.last {
            $0.playerID == playerID && $0.characterID == characterID && allows($0)
        }?.picture
    }
}
