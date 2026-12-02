import XCTest
@testable import CrusadersKit

/// Library > Custom creatures: the creator's own categories and the creatures sorted into them.
@MainActor
final class CreatureCategoryTests: XCTestCase {
    private var srd: [Creature]!

    override func setUpWithError() throws {
        srd = try SRDCreatures.load()
    }

    private func custom(_ name: String, category: String? = nil, type: CreatureType = .beast) -> Creature {
        var creature = Creature.newCustom(id: "custom-" + name.lowercased().replacingOccurrences(of: " ", with: "-"),
                                          category: category)
        creature.name = name
        creature.type = type
        return creature
    }

    private func makeLibrary(creator: Bool = true, store: CreatureStore) -> CreatureLibrary {
        CreatureLibrary(baseCreatures: srd, store: store, creatorAccess: FixedCreatorAccess(isCreator: creator))
    }

    // MARK: Names

    func testNamesAreTidied() {
        XCTAssertEqual(CreatureCategories.tidy("  NPC   ally \n"), "NPC ally")
        XCTAssertEqual(CreatureCategories.tidy("   "), "")
    }

    func testNamesMatchWhateverTheirCase() {
        XCTAssertTrue(CreatureCategories.same("Dinosaurs", "dinosaurs"))
        XCTAssertTrue(CreatureCategories.same("Yuan-ti", "YUAN-TI"))
        XCTAssertFalse(CreatureCategories.same("NPC ally", "NPC enemy"))
    }

    func testValidationRejectsEmptyLongAndDuplicateNames() {
        XCTAssertThrowsError(try CreatureCategories.validated("  ", existing: [])) {
            XCTAssertEqual($0 as? CreatureCategoryError, .emptyName)
        }
        XCTAssertThrowsError(try CreatureCategories.validated(String(repeating: "a", count: 41), existing: [])) {
            XCTAssertEqual($0 as? CreatureCategoryError, .tooLong)
        }
        XCTAssertThrowsError(try CreatureCategories.validated("dinosaurs", existing: ["Dinosaurs"])) {
            XCTAssertEqual($0 as? CreatureCategoryError, .duplicate("Dinosaurs"))
        }
        XCTAssertEqual(try CreatureCategories.validated(" Yuan-ti ", existing: ["Dinosaurs"]), "Yuan-ti")
        XCTAssertEqual(CreatureCategoryError.duplicate("Dinosaurs").errorDescription,
                       "There's already a category called Dinosaurs.")
    }

    func testRenamingToANewSpellingOfItselfIsAllowed() throws {
        XCTAssertEqual(try CreatureCategories.validated("NPC Ally", existing: ["npc ally", "Dinosaurs"], renaming: "npc ally"),
                       "NPC Ally")
        XCTAssertThrowsError(try CreatureCategories.validated("dinosaurs", existing: ["npc ally", "Dinosaurs"], renaming: "npc ally"))
    }

    func testSortedIsAlphabeticalWithoutDuplicates() {
        XCTAssertEqual(CreatureCategories.sorted(["Yuan-ti", "dinosaurs", "NPC ally", "Dinosaurs", " "]),
                       ["dinosaurs", "NPC ally", "Yuan-ti"])
    }

    // MARK: Creature field

    func testNewCustomCreatureCanStartInACategory() {
        XCTAssertEqual(Creature.newCustom(category: "Dinosaurs").category, "Dinosaurs")
        XCTAssertNil(Creature.newCustom().category)
    }

    func testValidationTidiesTheCategoryAndKeepsItOffSRDCreatures() throws {
        XCTAssertEqual(try CreatureValidator.validated(custom("Raptor", category: "  Dinosaurs ")).category, "Dinosaurs")
        XCTAssertNil(try CreatureValidator.validated(custom("Raptor", category: "   ")).category)
        var goblin = try XCTUnwrap(srd.first { $0.id == "goblin" })
        goblin.category = "NPC enemy"
        XCTAssertNil(try CreatureValidator.validated(goblin).category)
        XCTAssertThrowsError(try CreatureValidator.validated(custom("Raptor", category: String(repeating: "x", count: 41)))) {
            XCTAssertEqual($0 as? CreatureValidationError, .categoryTooLong)
        }
    }

    func testCategoryRoundTripsAndOldPayloadsHaveNone() throws {
        let raptor = custom("Raptor", category: "Dinosaurs")
        let decoded = try JSONDecoder().decode(Creature.self, from: JSONEncoder().encode(raptor))
        XCTAssertEqual(decoded.category, "Dinosaurs")

        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(raptor)) as? [String: Any])
        json["category"] = nil
        let old = try JSONDecoder().decode(Creature.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(old.category)
    }

    // MARK: Catalog

    func testCustomCreaturesLeaveTheCreaturesListButStayFindable() {
        let catalog = CreatureCatalog(baseCreatures: srd, entries: [custom("Ash Wyrm", type: .dragon)])
        XCTAssertEqual(catalog.builtInCount, 334)
        XCTAssertEqual(catalog.count, 335)
        let builtIn = catalog.sections(includeCustom: false).flatMap(\.creatures).map(\.id)
        XCTAssertFalse(builtIn.contains("custom-ash-wyrm"))
        XCTAssertEqual(builtIn.count, 334)
        // Battles and the campaign library still search everything.
        XCTAssertTrue(catalog.sections(matching: "ash wyrm").flatMap(\.creatures).contains { $0.id == "custom-ash-wyrm" })
    }

    func testEditedSRDCreaturesStayInTheCreaturesList() throws {
        var goblin = try XCTUnwrap(srd.first { $0.id == "goblin" })
        goblin.name = "Goblin Chief"
        let catalog = CreatureCatalog(baseCreatures: srd, entries: [goblin])
        XCTAssertTrue(catalog.sections(matching: "chief", includeCustom: false).flatMap(\.creatures).contains { $0.id == "goblin" })
        XCTAssertTrue(catalog.customSections().isEmpty)
    }

    func testCustomSectionsGroupByCategoryWithUncategorisedLast() {
        var catalog = CreatureCatalog(baseCreatures: srd, entries: [
            custom("Raptor", category: "Dinosaurs"),
            custom("Brontosaurus", category: "dinosaurs"),
            custom("Captain Vex", category: "NPC enemy", type: .humanoid),
            custom("Mire Toad"),
        ])
        catalog.replaceCategories(["Dinosaurs", "NPC ally"])

        let sections = catalog.customSections()
        XCTAssertEqual(sections.map(\.title), ["Dinosaurs", "NPC ally", "NPC enemy", "Uncategorised"])
        XCTAssertEqual(sections[0].creatures.map(\.name), ["Brontosaurus", "Raptor"])
        // An empty category still shows, so the creator can fill it.
        XCTAssertEqual(sections[1].creatures, [])
        XCTAssertEqual(sections[2].creatures.map(\.name), ["Captain Vex"])
        XCTAssertNil(sections[3].category)
        XCTAssertEqual(sections[3].id, "")
        XCTAssertEqual(sections[3].creatures.map(\.name), ["Mire Toad"])
        XCTAssertEqual(catalog.categories, ["Dinosaurs", "NPC ally", "NPC enemy"])
        XCTAssertEqual(catalog.category(named: " dinosaurs "), "Dinosaurs")
        XCTAssertNil(catalog.category(named: "Yuan-ti"))
    }

    func testNoUncategorisedHeaderWhenEverythingHasACategory() {
        let catalog = CreatureCatalog(baseCreatures: srd, entries: [custom("Raptor", category: "Dinosaurs")])
        XCTAssertEqual(catalog.customSections().map(\.title), ["Dinosaurs"])
    }

    func testSearchMatchesCreatureOrCategory() {
        var catalog = CreatureCatalog(baseCreatures: srd, entries: [
            custom("Raptor", category: "Dinosaurs"),
            custom("Captain Vex", category: "NPC enemy", type: .humanoid),
            custom("Mire Toad"),
        ])
        catalog.replaceCategories(["Yuan-ti"])

        // A category name shows the whole category.
        XCTAssertEqual(catalog.customSections(matching: "dino").map(\.title), ["Dinosaurs"])
        XCTAssertEqual(catalog.customSections(matching: "dino").first?.creatures.map(\.name), ["Raptor"])
        // A creature name shows only its category, and empty categories hide.
        XCTAssertEqual(catalog.customSections(matching: "vex").map(\.title), ["NPC enemy"])
        XCTAssertEqual(catalog.customSections(matching: "toad").map(\.title), ["Uncategorised"])
        XCTAssertEqual(catalog.customSections(matching: "yuan").map(\.title), ["Yuan-ti"])
        XCTAssertTrue(catalog.customSections(matching: "zzzz").isEmpty)
    }

    // MARK: Library

    func testRefreshLoadsSavedCategories() async throws {
        let store = InMemoryCreatureStore(creatures: [custom("Raptor", category: "Dinosaurs")], categories: ["Dinosaurs", "Yuan-ti"])
        let library = makeLibrary(creator: false, store: store)
        await library.refresh()
        XCTAssertEqual(library.catalog.categories, ["Dinosaurs", "Yuan-ti"])
        XCTAssertEqual(library.catalog.customSections().map(\.title), ["Dinosaurs", "Yuan-ti"])
    }

    func testCreatorAddsAnEmptyCategory() async throws {
        let store = InMemoryCreatureStore()
        let library = makeLibrary(store: store)
        await library.refresh()

        let name = try await library.addCategory(named: "  NPC   ally ")
        XCTAssertEqual(name, "NPC ally")
        try await library.addCategory(named: "Dinosaurs")
        XCTAssertEqual(library.catalog.categories, ["Dinosaurs", "NPC ally"])
        let saved = try await store.loadCategories()
        XCTAssertEqual(saved, ["Dinosaurs", "NPC ally"])

        do {
            try await library.addCategory(named: "dinosaurs")
            XCTFail("a duplicate should be refused")
        } catch {
            XCTAssertEqual(error as? CreatureCategoryError, .duplicate("Dinosaurs"))
        }
    }

    func testPlayersCannotChangeCategories() async throws {
        let library = makeLibrary(creator: false, store: InMemoryCreatureStore(categories: ["Dinosaurs"]))
        await library.refresh()
        do {
            try await library.addCategory(named: "Yuan-ti")
            XCTFail("players can't add categories")
        } catch {
            XCTAssertEqual(error as? CreatureLibraryError, .notCreator)
        }
        do {
            try await library.renameCategory("Dinosaurs", to: "Dinos")
            XCTFail("players can't rename categories")
        } catch {
            XCTAssertEqual(error as? CreatureLibraryError, .notCreator)
        }
        do {
            try await library.deleteCategory("Dinosaurs")
            XCTFail("players can't delete categories")
        } catch {
            XCTAssertEqual(error as? CreatureLibraryError, .notCreator)
        }
        XCTAssertEqual(library.catalog.categories, ["Dinosaurs"])
    }

    func testSavingACreatureInANewCategoryAddsTheCategory() async throws {
        let store = InMemoryCreatureStore(categories: ["Dinosaurs"])
        let library = makeLibrary(store: store)
        await library.refresh()

        let vex = try await library.save(custom("Captain Vex", category: "NPC enemy", type: .humanoid))
        XCTAssertEqual(vex.category, "NPC enemy")
        let saved = try await store.loadCategories()
        XCTAssertEqual(saved, ["Dinosaurs", "NPC enemy"])

        // A different spelling joins the category there is.
        let raptor = try await library.save(custom("Raptor", category: "DINOSAURS"))
        XCTAssertEqual(raptor.category, "Dinosaurs")
        XCTAssertEqual(library.catalog.customCreatures(in: "Dinosaurs").map(\.name), ["Raptor"])

        // Moving a creature out of a category keeps the category.
        var moved = raptor
        moved.category = nil
        try await library.save(moved)
        XCTAssertEqual(library.catalog.categories, ["Dinosaurs", "NPC enemy"])
        XCTAssertEqual(library.catalog.customCreatures(in: nil).map(\.name), ["Raptor"])
    }

    func testRenamingACategoryMovesItsCreatures() async throws {
        let store = InMemoryCreatureStore(
            creatures: [custom("Raptor", category: "Dinos"), custom("Mire Toad")],
            categories: ["Dinos", "Yuan-ti"]
        )
        let library = makeLibrary(store: store)
        await library.refresh()

        let name = try await library.renameCategory("dinos", to: " Dinosaurs ")
        XCTAssertEqual(name, "Dinosaurs")
        XCTAssertEqual(library.catalog.categories, ["Dinosaurs", "Yuan-ti"])
        XCTAssertEqual(library.catalog.customCreatures(in: "Dinosaurs").map(\.name), ["Raptor"])
        let stored = try await store.loadCreatures()
        XCTAssertEqual(stored.first { $0.name == "Raptor" }?.category, "Dinosaurs")
        XCTAssertNil(stored.first { $0.name == "Mire Toad" }?.category)
        let savedCategories = try await store.loadCategories()
        XCTAssertEqual(savedCategories, ["Dinosaurs", "Yuan-ti"])

        do {
            try await library.renameCategory("Dinosaurs", to: "yuan-ti")
            XCTFail("can't rename onto another category")
        } catch {
            XCTAssertEqual(error as? CreatureCategoryError, .duplicate("Yuan-ti"))
        }
        do {
            try await library.renameCategory("Giants", to: "Big folk")
            XCTFail("no such category")
        } catch {
            XCTAssertEqual(error as? CreatureCategoryError, .unknownCategory)
        }
    }

    func testDeletingACategoryKeepsItsCreaturesUncategorised() async throws {
        let store = InMemoryCreatureStore(
            creatures: [custom("Raptor", category: "Dinosaurs"), custom("Brontosaurus", category: "Dinosaurs")],
            categories: ["Dinosaurs", "Yuan-ti"]
        )
        let library = makeLibrary(store: store)
        await library.refresh()

        try await library.deleteCategory("Dinosaurs")
        XCTAssertEqual(library.catalog.categories, ["Yuan-ti"])
        XCTAssertEqual(library.catalog.customCreatures.count, 2)
        XCTAssertEqual(library.catalog.customSections().map(\.title), ["Yuan-ti", "Uncategorised"])
        let stored = try await store.loadCreatures()
        XCTAssertEqual(stored.compactMap(\.category), [])
        let savedCategories = try await store.loadCategories()
        XCTAssertEqual(savedCategories, ["Yuan-ti"])
    }

    func testSaveFailuresAreReported() async throws {
        let library = makeLibrary(store: BrokenCategoryStore())
        await library.refresh()
        do {
            try await library.addCategory(named: "Dinosaurs")
            XCTFail("save should fail")
        } catch {
            XCTAssertEqual(error as? CreatureLibraryError, .saveFailed)
        }
        XCTAssertTrue(library.catalog.categories.isEmpty)
    }
}

/// Loads fine but can't save categories.
private struct BrokenCategoryStore: CreatureStore {
    struct Failure: Error {}
    func loadCreatures() async throws -> [Creature] { [] }
    func save(_ creature: Creature) async throws {}
    func remove(creatureID: String) async throws {}
    func loadCategories() async throws -> [String] { [] }
    func saveCategories(_ names: [String]) async throws { throw Failure() }
}
