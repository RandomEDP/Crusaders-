import Foundation

/// One page of the DM's own writing: a session's notes page, or a note about a player.
public struct DMPage: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var title: String
    public var text: String
    /// The session the page belongs to (session pages) or was written in (player notes).
    public var session: Int
    public var createdAt: Date
    public var updatedAt: Date

    public init(id: UUID = UUID(), title: String, text: String, session: Int, createdAt: Date = Date(), updatedAt: Date? = nil) {
        self.id = id
        self.title = title
        self.text = text
        self.session = max(1, session)
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
    }

    public var wordCount: Int { WordCount.count(text) }

    /// The title, or the first words of the text for an untitled page.
    public var heading: String {
        if !title.isEmpty { return title }
        let firstLine = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return firstLine.isEmpty ? "Untitled page" : firstLine
    }
}

/// Where a plot thread is in the story.
public enum PlotThreadStatus: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case planned
    case inPlay
    case resolved

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .planned: return "Planned"
        case .inPlay: return "In play"
        case .resolved: return "Resolved"
        }
    }
}

/// One storyline the DM is planning: a quest, a villain's scheme, a secret to reveal.
public struct PlotThread: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var title: String
    public var notes: String
    public var status: PlotThreadStatus
    /// The session the DM means to bring it in. Nil: not decided yet.
    public var plannedSession: Int?

    public init(id: UUID = UUID(), title: String, notes: String = "", status: PlotThreadStatus = .planned, plannedSession: Int? = nil) {
        self.id = id
        self.title = title
        self.notes = notes
        self.status = status
        self.plannedSession = plannedSession.map { max(1, $0) }
    }
}

/// Which side an NPC in the story is on, as far as the party knows.
public enum NPCAttitude: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case friendly
    case neutral
    case hostile

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .friendly: return "Friendly"
        case .neutral: return "Neutral"
        case .hostile: return "Hostile"
        }
    }
}

/// A person in the campaign's story, on the Narrative page: who they are, what they want, where the party
/// meets them. It can point at an NPC stat block in Library > Custom creatures, for when they fight.
public struct NarrativeNPC: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    public var name: String
    /// e.g. "Innkeeper at the Prancing Stag", "The duke's spymaster".
    public var role: String
    public var notes: String
    public var attitude: NPCAttitude
    /// Their stat block in the Library, if they have one ("custom-…").
    public var creatureID: String?
    /// The session the party first meets them, if planned.
    public var session: Int?

    public init(id: UUID = UUID(), name: String, role: String = "", notes: String = "", attitude: NPCAttitude = .neutral,
                creatureID: String? = nil, session: Int? = nil) {
        self.id = id
        self.name = name
        self.role = role
        self.notes = notes
        self.attitude = attitude
        self.creatureID = creatureID
        self.session = session.map { max(1, $0) }
    }

    /// Starts a story NPC from a Library NPC: same name, linked to its stat block.
    public init(_ creature: Creature) {
        self.init(name: creature.name, attitude: .friendly, creatureID: creature.id)
    }
}

/// The Narrative page: the big picture of the campaign's story, for planning.
public struct CampaignNarrative: Codable, Hashable, Sendable {
    /// The premise, the villain, where the story is heading.
    public var outline: String
    public var threads: [PlotThread]
    /// The people in the story.
    public var npcs: [NarrativeNPC]

    public init(outline: String = "", threads: [PlotThread] = [], npcs: [NarrativeNPC] = []) {
        self.outline = outline
        self.threads = threads
        self.npcs = npcs
    }

    enum CodingKeys: String, CodingKey { case outline, threads, npcs }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(outline: (try? container.decodeIfPresent(String.self, forKey: .outline)) ?? "",
                  threads: (try? container.decodeIfPresent([PlotThread].self, forKey: .threads)) ?? [],
                  npcs: (try? container.decodeIfPresent([NarrativeNPC].self, forKey: .npcs)) ?? [])
    }

    public var isEmpty: Bool { outline.isEmpty && threads.isEmpty && npcs.isEmpty }

    /// The story's NPCs, alphabetical.
    public var sortedNPCs: [NarrativeNPC] {
        npcs.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// NPCs the party first meets in a session.
    public func npcs(meetingIn session: Int) -> [NarrativeNPC] {
        sortedNPCs.filter { $0.session == session }
    }

    public func threads(_ status: PlotThreadStatus) -> [PlotThread] {
        threads.filter { $0.status == status }
    }

    /// Threads the DM planned for a session that aren't resolved yet.
    public func threads(plannedFor session: Int) -> [PlotThread] {
        threads.filter { $0.plannedSession == session && $0.status != .resolved }
    }
}

/// The DM's notes about one player. The names are kept so the notes still make sense if the player leaves.
public struct PlayerNotebook: Codable, Hashable, Sendable {
    public var playerName: String
    public var characterName: String?
    public var pages: [DMPage]

    public init(playerName: String, characterName: String? = nil, pages: [DMPage] = []) {
        self.playerName = playerName
        self.characterName = characterName
        self.pages = pages
    }
}

public enum DungeonMasterLibraryError: Error, Equatable, Sendable {
    case onlyDungeonMaster
    case emptyPage
    case emptyTitle
    case pageNotFound
    case threadNotFound
    /// The library's writing has grown too big for its iCloud record.
    case full
}

extension DungeonMasterLibraryError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .onlyDungeonMaster: return "Only the Dungeon Master has a DM library."
        case .emptyPage: return "Write something first."
        case .emptyTitle: return "Give it a name."
        case .pageNotFound: return "That page isn't in your DM library any more."
        case .threadNotFound: return "That plot thread isn't on the Narrative page any more."
        case .full: return "Your DM library for this campaign is full. Delete some old pages to make room."
        }
    }
}

/// The DM's private library in one campaign: maps, session notes, the narrative plan and notes on each player.
/// It is saved in the DM's own private iCloud, so players never see it.
public struct DungeonMasterLibrary: Codable, Hashable, Sendable {
    /// How big the writing (everything but map pictures) may get, so its iCloud record stays under 1 MB.
    public static let maxTextBytes = 700_000

    public var maps: [WorldMap]
    public var sessionPages: [DMPage]
    /// Names the DM gave sessions, e.g. 3: "The Goblin Caves".
    public var sessionNames: [Int: String]
    public var narrative: CampaignNarrative
    /// By campaign member id.
    public var players: [String: PlayerNotebook]

    public init(maps: [WorldMap] = [], sessionPages: [DMPage] = [], sessionNames: [Int: String] = [:],
                narrative: CampaignNarrative = CampaignNarrative(), players: [String: PlayerNotebook] = [:]) {
        self.maps = maps
        self.sessionPages = sessionPages
        self.sessionNames = sessionNames
        self.narrative = narrative
        self.players = players
    }

    enum CodingKeys: String, CodingKey { case maps, sessionPages, sessionNames, narrative, players }

    /// Anything a newer version wrote that can't be read is left out, never stopping the rest loading.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            maps: (try? container.decodeIfPresent([WorldMap].self, forKey: .maps)) ?? [],
            sessionPages: (try? container.decodeIfPresent([DMPage].self, forKey: .sessionPages)) ?? [],
            sessionNames: (try? container.decodeIfPresent([Int: String].self, forKey: .sessionNames)) ?? [:],
            narrative: (try? container.decodeIfPresent(CampaignNarrative.self, forKey: .narrative)) ?? CampaignNarrative(),
            players: (try? container.decodeIfPresent([String: PlayerNotebook].self, forKey: .players)) ?? [:]
        )
    }

    public var isEmpty: Bool {
        maps.isEmpty && sessionPages.isEmpty && sessionNames.isEmpty && narrative.isEmpty
            && players.values.allSatisfy { $0.pages.isEmpty }
    }

    /// The DM's maps have no shared picture cap: each map is saved in an iCloud record of its own.
    public var mapBook: WorldMapBook { WorldMapBook(maps: maps) }

    @discardableResult
    public mutating func changeMaps<T>(_ change: (inout WorldMapBook) throws -> T) rethrows -> T {
        var book = mapBook
        let result = try change(&book)
        maps = book.maps
        return result
    }

    /// Everything but the maps, which is what goes in the library's own record.
    public var writing: DungeonMasterLibrary {
        var copy = self
        copy.maps = []
        return copy
    }

    // MARK: Sessions

    /// The sessions to list: every one played so far, plus the next one to plan ahead.
    public static func sessionNumbers(currentSession: Int) -> [Int] {
        Array((1...max(1, currentSession) + 1).reversed())
    }

    public func pages(inSession session: Int) -> [DMPage] {
        sessionPages.filter { $0.session == session }.sorted { $0.createdAt < $1.createdAt }
    }

    public func sessionName(_ session: Int) -> String {
        sessionNames[session] ?? ""
    }

    public mutating func nameSession(_ session: Int, _ rawName: String) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        sessionNames[session] = name.isEmpty ? nil : name
    }

    /// Adds a notes page to a session (`id` nil) or changes one.
    @discardableResult
    public mutating func saveSessionPage(id: UUID? = nil, title: String, text: String, session: Int,
                                         now: Date = Date()) throws -> DMPage {
        try Self.save(id: id, title: title, text: text, session: session, now: now, in: &sessionPages)
    }

    public mutating func deleteSessionPage(_ id: UUID) {
        sessionPages.removeAll { $0.id == id }
    }

    // MARK: Narrative

    public mutating func setOutline(_ text: String) {
        narrative.outline = text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Adds a plot thread (new id) or changes one.
    public mutating func saveThread(_ thread: PlotThread) throws {
        var cleaned = thread
        cleaned.title = thread.title.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned.notes = thread.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned.plannedSession = thread.plannedSession.map { max(1, $0) }
        guard !cleaned.title.isEmpty else { throw DungeonMasterLibraryError.emptyTitle }
        if let index = narrative.threads.firstIndex(where: { $0.id == cleaned.id }) {
            narrative.threads[index] = cleaned
        } else {
            narrative.threads.append(cleaned)
        }
    }

    public mutating func setStatus(_ status: PlotThreadStatus, ofThread id: UUID) throws {
        guard let index = narrative.threads.firstIndex(where: { $0.id == id }) else {
            throw DungeonMasterLibraryError.threadNotFound
        }
        narrative.threads[index].status = status
    }

    public mutating func deleteThread(_ id: UUID) {
        narrative.threads.removeAll { $0.id == id }
    }

    /// Adds an NPC to the story (new id) or changes one.
    public mutating func saveNPC(_ npc: NarrativeNPC) throws {
        var cleaned = npc
        cleaned.name = npc.name.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned.role = npc.role.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned.notes = npc.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        cleaned.session = npc.session.map { max(1, $0) }
        if cleaned.creatureID?.isEmpty == true { cleaned.creatureID = nil }
        guard !cleaned.name.isEmpty else { throw DungeonMasterLibraryError.emptyTitle }
        if let index = narrative.npcs.firstIndex(where: { $0.id == cleaned.id }) {
            narrative.npcs[index] = cleaned
        } else {
            narrative.npcs.append(cleaned)
        }
    }

    public mutating func deleteNPC(_ id: UUID) {
        narrative.npcs.removeAll { $0.id == id }
    }

    // MARK: Players

    public func notebook(for playerID: String) -> PlayerNotebook? {
        players[playerID]
    }

    /// Notes about a player, newest first.
    public func notes(about playerID: String) -> [DMPage] {
        (players[playerID]?.pages ?? []).sorted { ($0.session, $0.createdAt) > ($1.session, $1.createdAt) }
    }

    /// Adds a note about a player (`id` nil) or changes one. The player's current names are kept with it.
    @discardableResult
    public mutating func savePlayerNote(id: UUID? = nil, title: String, text: String, about player: CampaignMember,
                                        session: Int, now: Date = Date()) throws -> DMPage {
        var notebook = players[player.id] ?? PlayerNotebook(playerName: player.name)
        let page = try Self.save(id: id, title: title, text: text, session: session, now: now, in: &notebook.pages)
        notebook.playerName = player.name
        notebook.characterName = player.character?.name ?? notebook.characterName
        players[player.id] = notebook
        return page
    }

    public mutating func deletePlayerNote(_ id: UUID, about playerID: String) {
        guard var notebook = players[playerID] else { return }
        notebook.pages.removeAll { $0.id == id }
        players[playerID] = notebook.pages.isEmpty ? nil : notebook
    }

    /// A player who left the campaign but still has notes.
    public struct FormerPlayer: Identifiable, Hashable, Sendable {
        public let id: String
        public let notebook: PlayerNotebook
    }

    /// Players who left the campaign but still have notes, so the DM doesn't lose them.
    public func formerPlayers(current: [CampaignMember]) -> [FormerPlayer] {
        let ids = Set(current.map(\.id))
        return players.filter { !ids.contains($0.key) && !$0.value.pages.isEmpty }
            .map { FormerPlayer(id: $0.key, notebook: $0.value) }
            .sorted { $0.notebook.playerName.localizedCaseInsensitiveCompare($1.notebook.playerName) == .orderedAscending }
    }

    // MARK: Size

    /// Bytes the writing takes in its iCloud record.
    public var writingBytes: Int {
        (try? JSONEncoder().encode(writing).count) ?? 0
    }

    /// Throws if the writing is too big to save.
    public func checkSize() throws {
        if writingBytes > Self.maxTextBytes { throw DungeonMasterLibraryError.full }
    }

    // MARK: Pages

    private static func save(id: UUID?, title rawTitle: String, text rawText: String, session: Int, now: Date,
                             in pages: inout [DMPage]) throws -> DMPage {
        let title = rawTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty || !text.isEmpty else { throw DungeonMasterLibraryError.emptyPage }
        if let id {
            guard let index = pages.firstIndex(where: { $0.id == id }) else { throw DungeonMasterLibraryError.pageNotFound }
            pages[index].title = title
            pages[index].text = text
            pages[index].updatedAt = now
            return pages[index]
        }
        let page = DMPage(title: title, text: text, session: session, createdAt: now)
        pages.append(page)
        return page
    }
}

// MARK: - Saving

/// How the DM's libraries are kept between launches. Each campaign's library is saved on its own.
@MainActor
public protocol DungeonMasterLibraryStore: AnyObject {
    /// Every saved library, by campaign join code.
    func loadDungeonMasterLibraries() throws -> [String: DungeonMasterLibrary]
    /// Saves a campaign's library, replacing what was saved. An empty library is deleted.
    func saveDungeonMasterLibrary(_ library: DungeonMasterLibrary, code: String) throws
}

/// Keeps DM libraries in memory only. For previews and tests.
@MainActor
public final class InMemoryDungeonMasterLibraryStore: DungeonMasterLibraryStore {
    public private(set) var libraries: [String: DungeonMasterLibrary]
    public var failure: Error?

    public init(libraries: [String: DungeonMasterLibrary] = [:]) {
        self.libraries = libraries
    }

    public func loadDungeonMasterLibraries() throws -> [String: DungeonMasterLibrary] {
        if let failure { throw failure }
        return libraries
    }

    public func saveDungeonMasterLibrary(_ library: DungeonMasterLibrary, code: String) throws {
        if let failure { throw failure }
        libraries[code] = library.isEmpty ? nil : library
    }
}

/// One saved piece of a DM library: its writing, one of its maps, or one of the DM's imported map assets.
///
/// These ride in the same private iCloud records as characters (`StoredCharacter`), so iCloud needs no new
/// record type. Each map gets a record of its own, so map pictures never crowd the 1 MB record limit.
/// The JSON has no top-level `id`, so older versions of the app, reading it as a character, skip it.
public struct DungeonMasterLibraryRecord: Codable, Hashable, Sendable {
    public static let marker = "dmLibrary"

    public enum Content: Codable, Hashable, Sendable {
        case writing(DungeonMasterLibrary)
        case map(WorldMap)
        /// One of the DM's imported map assets. Older versions of the app can't read this case, so they skip it.
        case asset(MapCustomAsset)
    }

    /// Asset records belong to no campaign: the shelf is shared by all the DM's maps.
    public static let assetShelfCode = "-map-assets-"

    /// Always `marker`, so these records are told apart from characters.
    public var crusadersRecord: String
    public var campaignCode: String
    public var content: Content

    public init(campaignCode: String, content: Content) {
        self.crusadersRecord = Self.marker
        self.campaignCode = campaignCode
        self.content = content
    }

    /// The record's id among the stored rows: the map's own id, or one made from the join code for the writing,
    /// so two devices saving the same campaign's writing update one record.
    public var recordID: UUID {
        switch content {
        case .map(let map): return map.id
        case .asset(let asset): return asset.id
        case .writing: return Self.writingID(code: campaignCode)
        }
    }

    /// A record for one of the DM's imported map assets.
    public init(asset: MapCustomAsset) {
        self.init(campaignCode: Self.assetShelfCode, content: .asset(asset))
    }

    /// The imported asset this record holds, if it holds one.
    public var customAsset: MapCustomAsset? {
        if case .asset(let asset) = content { return asset }
        return nil
    }

    public static func writingID(code: String) -> UUID {
        // A stable UUID from the code: two 64-bit FNV-1a hashes with different starting values fill its
        // 16 bytes, so it's the same on every device and version and different for every code.
        func fnv1a(_ seed: UInt64) -> UInt64 {
            var hash = seed
            for byte in "crusaders-dm-library-\(code)".utf8 {
                hash = (hash ^ UInt64(byte)) &* 0x100000001b3
            }
            return hash
        }
        let halves = [fnv1a(0xcbf29ce484222325), fnv1a(0x84222325cbf29ce4)]
        var bytes = halves.flatMap { half in (0..<8).map { UInt8(truncatingIfNeeded: half >> (8 * UInt64($0))) } }
        bytes[6] = (bytes[6] & 0x0F) | 0x80 // a "custom" (version 8) UUID
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    /// The records to save for a campaign's library: its writing, then one per map.
    public static func records(for library: DungeonMasterLibrary, code: String) -> [DungeonMasterLibraryRecord] {
        [DungeonMasterLibraryRecord(campaignCode: code, content: .writing(library.writing))]
            + library.maps.map { DungeonMasterLibraryRecord(campaignCode: code, content: .map($0)) }
    }

    /// Puts libraries back together from their records. Maps keep the order of `records`.
    public static func libraries(from records: [DungeonMasterLibraryRecord]) -> [String: DungeonMasterLibrary] {
        var libraries: [String: DungeonMasterLibrary] = [:]
        for record in records {
            if case .writing(let writing) = record.content {
                let maps = libraries[record.campaignCode]?.maps ?? []
                libraries[record.campaignCode] = writing
                libraries[record.campaignCode]?.maps = maps
            }
        }
        for record in records {
            if case .map(let map) = record.content {
                libraries[record.campaignCode, default: DungeonMasterLibrary()].maps.append(map)
            }
        }
        return libraries
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    /// Nil when the data is a character (or anything else), not a DM library record.
    public static func decode(_ data: Data) -> DungeonMasterLibraryRecord? {
        guard let record = try? JSONDecoder().decode(DungeonMasterLibraryRecord.self, from: data),
              record.crusadersRecord == marker else { return nil }
        return record
    }
}
