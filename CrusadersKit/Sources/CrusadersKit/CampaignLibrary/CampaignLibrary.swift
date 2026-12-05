import Foundation

/// What a place on a world map is.
public enum MapPlaceKind: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case kingdom
    case settlement

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .kingdom: return "Kingdom"
        case .settlement: return "Settlement"
        }
    }

    public var pluralLabel: String {
        switch self {
        case .kingdom: return "Kingdoms"
        case .settlement: return "Settlements"
        }
    }
}

/// A kingdom or settlement the character knows of, optionally pinned on the map's picture.
public struct MapPlace: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    public var kind: MapPlaceKind
    public var note: String
    /// Where the pin sits on the map picture, from 0 (left / top) to 1 (right / bottom). Nil: not pinned.
    public var x: Double?
    public var y: Double?

    public init(id: UUID = UUID(), name: String, kind: MapPlaceKind, note: String = "", x: Double? = nil, y: Double? = nil) {
        self.id = id
        self.name = name
        self.kind = kind
        self.note = note
        self.x = x.map(Self.clamp)
        self.y = y.map(Self.clamp)
    }

    public var isPinned: Bool { x != nil && y != nil }

    static func clamp(_ value: Double) -> Double {
        value.isFinite ? min(1, max(0, value)) : 0.5
    }
}

/// One map of the world: a picture (a photo of the DM's map), a drawing made in the app, or both, and its kingdoms
/// and settlements.
public struct WorldMap: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var title: String
    /// A small JPEG (see `MapPictureLimits`). Nil: a list of places with no picture yet.
    public var picture: Data?
    public var places: [MapPlace]
    /// Lines, stamps and labels drawn in the app, on top of the picture or on blank parchment (see `MapDrawing`).
    /// Nil: nothing drawn. Older versions of the app ignore it.
    public var drawing: MapDrawing?
    /// The built-in background the DM picked in the map builder. Nil: none picked (the picture, or plain parchment).
    public var background: MapBackground?
    /// How many miles the map is across, left to right, for measuring distances. Nil: no scale set yet.
    public var scaleMiles: Double?
    /// On a player's map: the DM's map it is a copy of, so a newer send replaces it. Nil: their own map.
    public var sharedFrom: SharedMapSource?
    /// On a DM's map: the chats it was sent to, so revealing a hidden part sends the new version there too.
    public var sharedTo: [ChatChannel]

    public init(id: UUID = UUID(), title: String, picture: Data? = nil, places: [MapPlace] = [],
                drawing: MapDrawing? = nil, background: MapBackground? = nil, scaleMiles: Double? = nil,
                sharedFrom: SharedMapSource? = nil, sharedTo: [ChatChannel] = []) {
        self.id = id
        self.title = title
        self.picture = picture
        self.places = places
        self.drawing = drawing
        self.background = background
        self.scaleMiles = scaleMiles.map(MapScale.clamp)
        self.sharedFrom = sharedFrom
        self.sharedTo = sharedTo
    }

    enum CodingKeys: String, CodingKey { case id, title, picture, places, drawing, background, scaleMiles, sharedFrom, sharedTo }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encodeIfPresent(picture, forKey: .picture)
        try container.encode(places, forKey: .places)
        try container.encodeIfPresent(drawing, forKey: .drawing)
        try container.encodeIfPresent(background, forKey: .background)
        try container.encodeIfPresent(scaleMiles, forKey: .scaleMiles)
        try container.encodeIfPresent(sharedFrom, forKey: .sharedFrom)
        if !sharedTo.isEmpty { try container.encode(sharedTo, forKey: .sharedTo) }
    }

    /// Maps saved before the map builder have no drawing, background or scale. A background or drawing this
    /// version can't read is dropped rather than losing the map.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try container.decode(UUID.self, forKey: .id),
            title: try container.decode(String.self, forKey: .title),
            picture: try container.decodeIfPresent(Data.self, forKey: .picture),
            places: (try? container.decodeIfPresent([MapPlace].self, forKey: .places)) ?? [],
            drawing: try? container.decodeIfPresent(MapDrawing.self, forKey: .drawing),
            background: try? container.decodeIfPresent(MapBackground.self, forKey: .background),
            scaleMiles: try? container.decodeIfPresent(Double.self, forKey: .scaleMiles),
            sharedFrom: try? container.decodeIfPresent(SharedMapSource.self, forKey: .sharedFrom),
            sharedTo: (try? container.decodeIfPresent(Lossy<ChatChannel>.self, forKey: .sharedTo))?.items ?? []
        )
    }

    public func places(_ kind: MapPlaceKind) -> [MapPlace] {
        places.filter { $0.kind == kind }
    }
}

/// One written entry: a creature, a character the party met, or a note.
public struct LibraryEntry: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    /// The creature's or character's name, or a note's (optional) title.
    public var title: String
    public var text: String
    /// The campaign session it was written in (see `Campaign.currentSession`).
    public var session: Int
    public var updatedAt: Date

    public init(id: UUID = UUID(), title: String, text: String, session: Int = 1, updatedAt: Date = Date()) {
        self.id = id
        self.title = title
        self.text = text
        self.session = session
        self.updatedAt = updatedAt
    }

    public var wordCount: Int { WordCount.count(text) }
}

/// The written sections of a campaign library.
public enum LibraryShelf: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
    case creatures
    case characters
    case notes

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .creatures: return "Creatures"
        case .characters: return "Characters"
        case .notes: return "Notes"
        }
    }

    /// What the title field is called.
    public var titleLabel: String {
        switch self {
        case .creatures: return "Creature name"
        case .characters: return "Character name"
        case .notes: return "Title (optional)"
        }
    }
}

/// Counts words the way people do: anything between spaces or new lines.
public enum WordCount {
    public static func count(_ text: String) -> Int {
        text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
    }
}

/// How much a character can write, from their character sheet.
///
/// - Creatures: 50 words per entry for every point of Nature skill bonus. A bonus of 0 or less
///   still allows 50 words (as if it were +1), so everyone can write something.
/// - Notes: 100 words per session for every point of the higher of Wisdom and Intelligence (scores, not modifiers).
///   The DM's "New session" button in the chat starts a new allowance.
/// - Characters: no rule was given, so a generous fixed limit keeps the character's iCloud record small.
public struct LibraryWordLimits: Hashable, Sendable {
    public static let wordsPerNaturePoint = 50
    public static let wordsPerAbilityPoint = 100
    public static let characterEntryWords = 1000

    public var natureBonus: Int
    public var wisdom: Int
    public var intelligence: Int

    public init(natureBonus: Int, wisdom: Int, intelligence: Int) {
        self.natureBonus = natureBonus
        self.wisdom = wisdom
        self.intelligence = intelligence
    }

    /// Uses the printed sheet for imported characters (D&D Beyond), otherwise the app's own rules.
    public init(sheet: CharacterSheet) {
        if let imported = sheet.character.importedSheet {
            self.init(
                natureBonus: imported.skill(.nature)?.bonus ?? sheet.skillModifier(.nature),
                wisdom: imported.ability(.wis)?.score ?? sheet.abilityScores.wis,
                intelligence: imported.ability(.int)?.score ?? sheet.abilityScores.int
            )
        } else {
            self.init(natureBonus: sheet.skillModifier(.nature), wisdom: sheet.abilityScores.wis,
                      intelligence: sheet.abilityScores.int)
        }
    }

    /// Words allowed in one creature entry.
    public var creatureWords: Int { Self.wordsPerNaturePoint * max(1, natureBonus) }

    /// Words allowed in notes each session.
    public var notesWordsPerSession: Int { Self.wordsPerAbilityPoint * max(1, max(wisdom, intelligence)) }

    /// Which ability sets the notes allowance, for the explanation on screen.
    public var notesAbility: Ability { intelligence > wisdom ? .int : .wis }

    public func words(for shelf: LibraryShelf) -> Int? {
        switch shelf {
        case .creatures: return creatureWords
        case .characters: return Self.characterEntryWords
        case .notes: return nil
        }
    }

    /// e.g. "Up to 150 words each (50 × Nature +3)."
    public func explanation(for shelf: LibraryShelf) -> String {
        switch shelf {
        case .creatures:
            let bonus = AbilityScores.signed(natureBonus)
            if natureBonus < 1 {
                return "Up to \(creatureWords) words each. Your Nature bonus is \(bonus), so you get the minimum of 50."
            }
            return "Up to \(creatureWords) words each (50 × Nature \(bonus))."
        case .characters:
            return "Up to \(Self.characterEntryWords) words each."
        case .notes:
            let score = notesAbility == .int ? intelligence : wisdom
            return "\(notesWordsPerSession) words each session (100 × \(notesAbility.name) \(score))."
        }
    }
}

public enum CampaignLibraryError: Error, Equatable, Sendable {
    case emptyTitle
    case emptyText
    case emptyPlaceName
    /// A creature or character entry is longer than its limit.
    case tooManyWords(limit: Int)
    /// This session's notes allowance would run out. `left` is what's left before this note.
    case sessionWordsUsedUp(left: Int)
    /// A note from an earlier session can be corrected but not made longer.
    case earlierNoteCannotGrow(words: Int)
    case mapNotFound
    case placeNotFound
    case entryNotFound
    case pictureTooLarge
    /// All the character's map pictures together are over `MapPictureLimits.totalBytes`.
    case mapPicturesFull
    /// The library is only in a campaign the character plays in.
    case notInCampaign
}

extension CampaignLibraryError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .emptyTitle: return "Give it a name."
        case .emptyText: return "Write something first."
        case .emptyPlaceName: return "Give the place a name."
        case .tooManyWords(let limit): return "That's too long. You can write up to \(limit) words here."
        case .sessionWordsUsedUp(let left):
            return left > 0 ? "You only have \(left) words left for notes this session."
                : "You've used all your notes words this session. They come back when the DM starts a new session."
        case .earlierNoteCannotGrow(let words):
            return "Notes from an earlier session can be corrected but not made longer than \(words) words."
        case .mapNotFound: return "That map isn't in your library any more."
        case .placeNotFound: return "That place isn't on the map any more."
        case .entryNotFound: return "That entry isn't in your library any more."
        case .pictureTooLarge: return "That map picture is too big to save. Try a different one."
        case .mapPicturesFull:
            return "Your map pictures and drawings are using all the room this character has. Remove a picture or erase a drawing to make room."
        case .notInCampaign: return "The campaign library is only in a campaign this character plays in."
        }
    }
}

/// Size rules for map pictures. Maps ride inside the character's own iCloud record (which holds at most 1 MB,
/// and JSON makes pictures a third bigger), so each picture is shrunk and all of them together have a cap.
public enum MapPictureLimits {
    /// Bigger than portraits, so place names on a map stay readable when zoomed.
    public static let maxPixelSize = 1600
    public static let maxBytes = 200_000
    /// Every map picture of one character, across all their campaigns.
    public static let totalBytes = 450_000

    public static func accepts(_ picture: Data?) -> Bool {
        guard let picture else { return true }
        return !picture.isEmpty && picture.count <= maxBytes
    }
}

/// One character's library in one campaign: what they know of the world.
/// It belongs to the character (saved with them in their private iCloud), so nobody else can read it.
public struct CampaignLibrary: Codable, Hashable, Sendable {
    public var maps: [WorldMap]
    public var creatures: [LibraryEntry]
    public var characters: [LibraryEntry]
    public var notes: [LibraryEntry]

    public init(maps: [WorldMap] = [], creatures: [LibraryEntry] = [], characters: [LibraryEntry] = [], notes: [LibraryEntry] = []) {
        self.maps = maps
        self.creatures = creatures
        self.characters = characters
        self.notes = notes
    }

    enum CodingKeys: String, CodingKey { case maps, creatures, characters, notes }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            maps: (try? container.decodeIfPresent([WorldMap].self, forKey: .maps)) ?? [],
            creatures: (try? container.decodeIfPresent([LibraryEntry].self, forKey: .creatures)) ?? [],
            characters: (try? container.decodeIfPresent([LibraryEntry].self, forKey: .characters)) ?? [],
            notes: (try? container.decodeIfPresent([LibraryEntry].self, forKey: .notes)) ?? []
        )
    }

    public var isEmpty: Bool { maps.isEmpty && creatures.isEmpty && characters.isEmpty && notes.isEmpty }

    /// Bytes every map picture and drawing in this library takes.
    public var mapPictureBytes: Int { maps.reduce(0) { $0 + $1.artworkBytes } }

    // MARK: Entries

    public func entries(_ shelf: LibraryShelf) -> [LibraryEntry] {
        switch shelf {
        case .creatures: return creatures
        case .characters: return characters
        case .notes: return notes
        }
    }

    private mutating func setEntries(_ entries: [LibraryEntry], _ shelf: LibraryShelf) {
        switch shelf {
        case .creatures: creatures = entries
        case .characters: characters = entries
        case .notes: notes = entries
        }
    }

    public func entry(id: UUID, in shelf: LibraryShelf) -> LibraryEntry? {
        entries(shelf).first { $0.id == id }
    }

    /// Words written in notes during a session.
    public func notesWords(inSession session: Int) -> Int {
        notes.filter { $0.session == session }.reduce(0) { $0 + $1.wordCount }
    }

    /// Words left for notes this session.
    public func notesWordsLeft(inSession session: Int, limits: LibraryWordLimits) -> Int {
        max(0, limits.notesWordsPerSession - notesWords(inSession: session))
    }

    /// Adds a new entry (`id` nil) or changes one, checking the word limits.
    /// New notes count against the current session; notes from earlier sessions can be corrected but not lengthened.
    @discardableResult
    public mutating func save(id: UUID? = nil, title rawTitle: String, text rawText: String, in shelf: LibraryShelf,
                              limits: LibraryWordLimits, session: Int, now: Date = Date()) throws -> LibraryEntry {
        let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        if shelf != .notes && title.isEmpty { throw CampaignLibraryError.emptyTitle }
        if shelf == .notes && text.isEmpty { throw CampaignLibraryError.emptyText }
        let words = WordCount.count(text)

        var list = entries(shelf)
        let existingIndex = id.flatMap { id in list.firstIndex { $0.id == id } }
        if id != nil && existingIndex == nil { throw CampaignLibraryError.entryNotFound }
        let existing = existingIndex.map { list[$0] }

        if let limit = limits.words(for: shelf), words > limit {
            throw CampaignLibraryError.tooManyWords(limit: limit)
        }
        var entrySession = session
        if shelf == .notes {
            if let existing, existing.session != session {
                // An earlier session's note keeps its session and can't take any of this session's words.
                guard words <= existing.wordCount else {
                    throw CampaignLibraryError.earlierNoteCannotGrow(words: existing.wordCount)
                }
                entrySession = existing.session
            } else {
                let usedByOthers = notes.filter { $0.session == session && $0.id != existing?.id }
                    .reduce(0) { $0 + $1.wordCount }
                let left = max(0, limits.notesWordsPerSession - usedByOthers)
                guard words <= left else { throw CampaignLibraryError.sessionWordsUsedUp(left: left) }
            }
        } else if let existing {
            entrySession = existing.session
        }

        let entry = LibraryEntry(id: existing?.id ?? UUID(), title: title, text: text, session: entrySession, updatedAt: now)
        if let existingIndex {
            list[existingIndex] = entry
        } else {
            list.append(entry)
        }
        setEntries(list, shelf)
        return entry
    }

    public mutating func deleteEntry(id: UUID, from shelf: LibraryShelf) {
        setEntries(entries(shelf).filter { $0.id != id }, shelf)
    }

    // MARK: Maps

    /// The character's maps, with every map picture of the character sharing `MapPictureLimits.totalBytes`.
    /// `otherCharacterBytes` is what their map pictures in other campaigns already use.
    public func mapBook(otherCharacterBytes: Int = 0) -> WorldMapBook {
        WorldMapBook(maps: maps, pictureAllowance: MapPictureLimits.totalBytes - otherCharacterBytes)
    }

    public func map(id: UUID) -> WorldMap? {
        maps.first { $0.id == id }
    }

    /// Changes the maps through a `WorldMapBook`, keeping the character's picture allowance.
    @discardableResult
    public mutating func changeMaps<T>(otherCharacterBytes: Int = 0, _ change: (inout WorldMapBook) throws -> T) rethrows -> T {
        var book = mapBook(otherCharacterBytes: otherCharacterBytes)
        let result = try change(&book)
        maps = book.maps
        return result
    }

    @discardableResult
    public mutating func addMap(title: String) throws -> WorldMap {
        try changeMaps { try $0.addMap(title: title) }
    }

    public mutating func renameMap(_ id: UUID, to title: String) throws {
        try changeMaps { try $0.renameMap(id, to: title) }
    }

    /// Sets or removes a map's picture. `otherCharacterBytes` is what the character's other map pictures
    /// (in other campaigns) already use, so all of them together stay under `MapPictureLimits.totalBytes`.
    public mutating func setPicture(_ picture: Data?, ofMap id: UUID, otherCharacterBytes: Int = 0) throws {
        try changeMaps(otherCharacterBytes: otherCharacterBytes) { try $0.setPicture(picture, ofMap: id) }
    }

    public mutating func deleteMap(_ id: UUID) {
        changeMaps { $0.deleteMap(id) }
    }

    /// Saves a map's drawing, sharing the character's map room with their pictures (see `setPicture`).
    public mutating func setDrawing(_ drawing: MapDrawing?, ofMap id: UUID, otherCharacterBytes: Int = 0) throws {
        try changeMaps(otherCharacterBytes: otherCharacterBytes) { try $0.setDrawing(drawing, ofMap: id) }
    }

    /// Adds a place (`place.id` new) or changes one.
    public mutating func savePlace(_ place: MapPlace, onMap mapID: UUID) throws {
        try changeMaps { try $0.savePlace(place, onMap: mapID) }
    }

    public mutating func deletePlace(_ placeID: UUID, fromMap mapID: UUID) throws {
        try changeMaps { try $0.deletePlace(placeID, fromMap: mapID) }
    }
}

/// A set of maps being edited: a character's in their campaign library, or the DM's in their DM library.
/// Both use the same map screens, so the rules for maps, places and pins live here once.
public struct WorldMapBook: Hashable, Sendable {
    public var maps: [WorldMap]
    /// How many bytes all these map pictures together may use. Nil: each picture only has to fit
    /// `MapPictureLimits.maxBytes` (the DM's maps are each saved in a record of their own).
    public var pictureAllowance: Int?

    public init(maps: [WorldMap] = [], pictureAllowance: Int? = nil) {
        self.maps = maps
        self.pictureAllowance = pictureAllowance
    }

    /// Bytes all these maps' pictures and drawings take.
    public var pictureBytes: Int { maps.reduce(0) { $0 + $1.artworkBytes } }

    public func map(id: UUID) -> WorldMap? {
        maps.first { $0.id == id }
    }

    @discardableResult
    public mutating func addMap(title rawTitle: String) throws -> WorldMap {
        let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw CampaignLibraryError.emptyTitle }
        let map = WorldMap(title: title)
        maps.append(map)
        return map
    }

    public mutating func renameMap(_ id: UUID, to rawTitle: String) throws {
        let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { throw CampaignLibraryError.emptyTitle }
        try changeMap(id) { $0.title = title }
    }

    /// Sets or removes a map's picture, keeping every picture within `pictureAllowance`.
    public mutating func setPicture(_ picture: Data?, ofMap id: UUID) throws {
        guard MapPictureLimits.accepts(picture) else { throw CampaignLibraryError.pictureTooLarge }
        guard let map = map(id: id) else { throw CampaignLibraryError.mapNotFound }
        if let picture, let allowance = pictureAllowance,
           pictureBytes - (map.picture?.count ?? 0) + picture.count > allowance {
            throw CampaignLibraryError.mapPicturesFull
        }
        try changeMap(id) { $0.picture = picture }
    }

    public mutating func deleteMap(_ id: UUID) {
        maps.removeAll { $0.id == id }
    }

    /// Adds a place (`place.id` new) or changes one.
    public mutating func savePlace(_ place: MapPlace, onMap mapID: UUID) throws {
        var cleaned = place
        cleaned.name = place.name.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned.note = place.note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.name.isEmpty else { throw CampaignLibraryError.emptyPlaceName }
        cleaned.x = place.x.map(MapPlace.clamp)
        cleaned.y = place.y.map(MapPlace.clamp)
        try changeMap(mapID) { map in
            if let index = map.places.firstIndex(where: { $0.id == cleaned.id }) {
                map.places[index] = cleaned
            } else {
                map.places.append(cleaned)
            }
        }
    }

    public mutating func deletePlace(_ placeID: UUID, fromMap mapID: UUID) throws {
        try changeMap(mapID) { $0.places.removeAll { $0.id == placeID } }
    }

    mutating func changeMap(_ id: UUID, _ change: (inout WorldMap) -> Void) throws {
        guard let index = maps.firstIndex(where: { $0.id == id }) else { throw CampaignLibraryError.mapNotFound }
        change(&maps[index])
    }
}

extension PlayerCharacter {
    /// The character's library in a campaign (empty if they haven't written anything yet).
    public func campaignLibrary(_ code: String) -> CampaignLibrary {
        campaignLibraries[code] ?? CampaignLibrary()
    }

    /// Map picture bytes the character uses in every campaign except `code`.
    public func mapPictureBytes(excluding code: String) -> Int {
        campaignLibraries.filter { $0.key != code }.values.reduce(0) { $0 + $1.mapPictureBytes }
    }

    /// Changes the character's library in one campaign. An emptied library is removed.
    @discardableResult
    public mutating func updateCampaignLibrary<T>(_ code: String, _ change: (inout CampaignLibrary) throws -> T) rethrows -> T {
        var library = campaignLibrary(code)
        let result = try change(&library)
        campaignLibraries[code] = library.isEmpty ? nil : library
        return result
    }
}
