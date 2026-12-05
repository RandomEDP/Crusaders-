import Foundation
import SwiftData
import CrusadersKit

/// One saved character. The character itself is stored as JSON, so new character fields
/// never need a database migration.
///
/// Every property has a default and nothing is unique, as CloudKit sync requires.
@Model
final class StoredCharacter {
    var characterID: UUID = UUID()
    var payload: Data = Data()
    var createdAt: Date = Date()
    var updatedAt: Date = Date()

    init(characterID: UUID, payload: Data, createdAt: Date = Date()) {
        self.characterID = characterID
        self.payload = payload
        self.createdAt = createdAt
        self.updatedAt = createdAt
    }
}

/// Keeps characters in SwiftData. With iCloud on, SwiftData mirrors them to the user's
/// private CloudKit database, so they sync to every device signed in to the same Apple ID.
@MainActor
final class SwiftDataCharacterStore: CharacterStore {
    let container: ModelContainer
    private var context: ModelContext { container.mainContext }

    init(container: ModelContainer) {
        self.container = container
    }

    func loadCharacters() throws -> [PlayerCharacter] {
        let descriptor = FetchDescriptor<StoredCharacter>(sortBy: [SortDescriptor(\.createdAt)])
        let records = try context.fetch(descriptor)
        // Two devices can create a record for the same character before they sync. Keep the newest.
        var newest: [UUID: StoredCharacter] = [:]
        for record in records {
            if let existing = newest[record.characterID], existing.updatedAt >= record.updatedAt { continue }
            newest[record.characterID] = record
        }
        var seen = Set<UUID>()
        var characters: [PlayerCharacter] = []
        for record in records where !seen.contains(record.characterID) {
            seen.insert(record.characterID)
            guard let chosen = newest[record.characterID],
                  let character = try? CharacterCoding.decode(chosen.payload) else { continue }
            characters.append(character)
        }
        return characters
    }

    func save(_ character: PlayerCharacter) throws {
        let payload = try CharacterCoding.encode(character)
        let records = try records(for: character.id)
        if records.isEmpty {
            context.insert(StoredCharacter(characterID: character.id, payload: payload))
        } else {
            for record in records where record.payload != payload {
                record.payload = payload
                record.updatedAt = Date()
            }
        }
        try context.save()
    }

    func delete(id: PlayerCharacter.ID) throws {
        for record in try records(for: id) {
            context.delete(record)
        }
        try context.save()
    }

    private func records(for id: UUID) throws -> [StoredCharacter] {
        let descriptor = FetchDescriptor<StoredCharacter>(predicate: #Predicate { $0.characterID == id })
        return try context.fetch(descriptor)
    }
}

/// The DM's libraries ride in the same private records as characters (see `DungeonMasterLibraryRecord`),
/// so iCloud needs no new record type. `loadCharacters` skips them, because they don't read as characters.
extension SwiftDataCharacterStore: DungeonMasterLibraryStore {
    func loadDungeonMasterLibraries() throws -> [String: DungeonMasterLibrary] {
        DungeonMasterLibraryRecord.libraries(from: try newestLibraryRows().map(\.record))
    }

    func saveDungeonMasterLibrary(_ library: DungeonMasterLibrary, code: String) throws {
        let wanted = library.isEmpty ? [] : DungeonMasterLibraryRecord.records(for: library, code: code)
        let wantedIDs = Set(wanted.map(\.recordID))
        let rows = try context.fetch(FetchDescriptor<StoredCharacter>())
        var existing: [UUID: [StoredCharacter]] = [:]
        for row in rows {
            guard let record = DungeonMasterLibraryRecord.decode(row.payload), record.campaignCode == code else { continue }
            if wantedIDs.contains(row.characterID) {
                existing[row.characterID, default: []].append(row)
            } else {
                // A deleted map, or the whole library emptied.
                context.delete(row)
            }
        }
        for record in wanted {
            let payload = try record.encoded()
            if let rows = existing[record.recordID] {
                for row in rows where row.payload != payload {
                    row.payload = payload
                    row.updatedAt = Date()
                }
            } else {
                context.insert(StoredCharacter(characterID: record.recordID, payload: payload))
            }
        }
        try context.save()
    }

    /// Every DM library row, keeping the newest when two devices made the same one before syncing.
    private func newestLibraryRows() throws -> [(row: StoredCharacter, record: DungeonMasterLibraryRecord)] {
        let rows = try context.fetch(FetchDescriptor<StoredCharacter>(sortBy: [SortDescriptor(\.createdAt)]))
        var newest: [UUID: (row: StoredCharacter, record: DungeonMasterLibraryRecord)] = [:]
        var order: [UUID] = []
        for row in rows {
            guard let record = DungeonMasterLibraryRecord.decode(row.payload) else { continue }
            if let current = newest[row.characterID] {
                if current.row.updatedAt < row.updatedAt { newest[row.characterID] = (row, record) }
            } else {
                newest[row.characterID] = (row, record)
                order.append(row.characterID)
            }
        }
        return order.compactMap { newest[$0] }
    }

    /// Deletes every DM library, for UI tests that start fresh.
    func deleteAllDungeonMasterLibraries() throws {
        for row in try context.fetch(FetchDescriptor<StoredCharacter>())
        where DungeonMasterLibraryRecord.decode(row.payload) != nil {
            context.delete(row)
        }
        try context.save()
    }
}

/// The DM's imported map assets ride in the same private records too, one per asset, under no campaign.
extension SwiftDataCharacterStore: MapAssetStore {
    func loadMapAssets() throws -> [MapCustomAsset] {
        try newestLibraryRows().compactMap(\.record.customAsset)
    }

    func saveMapAsset(_ asset: MapCustomAsset) throws {
        let payload = try DungeonMasterLibraryRecord(asset: asset).encoded()
        let rows = try assetRows(id: asset.id)
        if rows.isEmpty {
            context.insert(StoredCharacter(characterID: asset.id, payload: payload))
        }
        for row in rows where row.payload != payload {
            row.payload = payload
            row.updatedAt = Date()
        }
        try context.save()
    }

    func deleteMapAsset(id: UUID) throws {
        for row in try assetRows(id: id) {
            context.delete(row)
        }
        try context.save()
    }

    private func assetRows(id: UUID) throws -> [StoredCharacter] {
        let descriptor = FetchDescriptor<StoredCharacter>(predicate: #Predicate { $0.characterID == id })
        return try context.fetch(descriptor).filter { DungeonMasterLibraryRecord.decode($0.payload)?.customAsset != nil }
    }
}

/// Picks where characters are saved when the app starts.
@MainActor
enum CharacterPersistence {
    /// How characters are being kept, for the note on the Characters screen.
    enum Mode: Equatable {
        /// Saved on this device and synced through iCloud.
        case iCloud
        /// Saved on this device only, because iCloud isn't set up for this build yet.
        case device
        /// Not saved at all, for UI tests or when the database couldn't open.
        case memory(reason: String?)
    }

    struct Setup {
        let store: CharacterStore
        let mode: Mode

        /// The DM's libraries are kept in the same place as characters.
        var dungeonMasterLibraryStore: DungeonMasterLibraryStore? { store as? DungeonMasterLibraryStore }
    }

    /// Launch argument that keeps characters in memory, for UI tests.
    static let inMemoryArgument = "-inMemoryCharacters"
    /// Launch argument that deletes saved characters on start, for UI tests.
    static let resetArgument = "-resetCharacters"

    static func makeDefault(
        arguments: [String] = ProcessInfo.processInfo.arguments,
        cloudKitEnabled: Bool = ItemLibrary.cloudKitEnabledInBuild
    ) -> Setup {
        if arguments.contains(inMemoryArgument), let setup = try? inMemory(reason: nil) {
            return setup
        }
        #if DEBUG
        let isDebug = true
        #else
        let isDebug = false
        #endif
        // Debug builds only touch CloudKit when asked, same rule as the item library.
        let useCloudKit = cloudKitEnabled && (!isDebug || arguments.contains("-useCloudKit"))
        let setups: [() throws -> Setup] = [
            { try onDisk(cloudKit: useCloudKit) },
            { try onDisk(cloudKit: false) },
            { try inMemory(reason: "Characters couldn't be saved on this device. They'll be lost when the app closes.") }
        ]
        for makeSetup in (useCloudKit ? setups : Array(setups.dropFirst())) {
            if let setup = try? makeSetup() {
                if arguments.contains(resetArgument) { reset(setup.store) }
                return setup
            }
        }
        fatalError("Couldn't create even an in-memory character store")
    }

    static func onDisk(cloudKit: Bool) throws -> Setup {
        let configuration = ModelConfiguration(
            "Characters",
            schema: Schema([StoredCharacter.self]),
            cloudKitDatabase: cloudKit ? ModelConfiguration.CloudKitDatabase.private(CloudConfig.containerID) : ModelConfiguration.CloudKitDatabase.none
        )
        let container = try ModelContainer(for: StoredCharacter.self, configurations: configuration)
        return Setup(store: SwiftDataCharacterStore(container: container), mode: cloudKit ? .iCloud : .device)
    }

    static func inMemory(reason: String?) throws -> Setup {
        let configuration = ModelConfiguration("CharactersInMemory-\(UUID().uuidString)", isStoredInMemoryOnly: true, cloudKitDatabase: ModelConfiguration.CloudKitDatabase.none)
        let container = try ModelContainer(for: StoredCharacter.self, configurations: configuration)
        return Setup(store: SwiftDataCharacterStore(container: container), mode: .memory(reason: reason))
    }

    private static func reset(_ store: CharacterStore) {
        for character in (try? store.loadCharacters()) ?? [] {
            try? store.delete(id: character.id)
        }
        try? (store as? SwiftDataCharacterStore)?.deleteAllDungeonMasterLibraries()
    }
}
