import XCTest
@testable import CrusadersKit

final class LightMoodTests: XCTestCase {
    func testValuesStayInRange() {
        let mood = LightMood(hue: 400, saturation: -5, brightness: 120)
        XCTAssertEqual(mood, LightMood(hue: 360, saturation: 0, brightness: 100))
        XCTAssertTrue(LightMood.off.isOff)
        XCTAssertFalse(LightMood.candlelight.isOff)
        XCTAssertEqual(LightMood.presets.count, 6)
    }
}

final class SceneDirectorTests: XCTestCase {
    private let tavern = UUID(), battle = UUID(), victory = UUID(), fight = UUID()

    func testTheFightSceneRunsAndTheRoomGoesBack() {
        var director = SceneDirector(fightSceneID: battle)
        XCTAssertNil(director.update(activeFightID: nil, currentScene: tavern))
        XCTAssertEqual(director.update(activeFightID: fight, currentScene: tavern), battle)
        XCTAssertNil(director.update(activeFightID: fight, currentScene: battle))
        XCTAssertEqual(director.update(activeFightID: nil, currentScene: battle), tavern)
    }

    func testStayAndFixedSceneAfterTheFight() {
        var stay = SceneDirector(fightSceneID: battle, afterFight: .stay)
        _ = stay.update(activeFightID: nil, currentScene: tavern)
        _ = stay.update(activeFightID: fight, currentScene: tavern)
        XCTAssertNil(stay.update(activeFightID: nil, currentScene: battle))

        var won = SceneDirector(fightSceneID: battle, afterFight: .scene(victory))
        _ = won.update(activeFightID: nil, currentScene: nil)
        _ = won.update(activeFightID: fight, currentScene: nil)
        XCTAssertEqual(won.update(activeFightID: nil, currentScene: battle), victory)
    }

    func testNothingHappensWithoutAFightSceneOrWhenOpenedMidFight() {
        var none = SceneDirector()
        _ = none.update(activeFightID: nil, currentScene: tavern)
        XCTAssertNil(none.update(activeFightID: fight, currentScene: tavern))
        XCTAssertNil(none.update(activeFightID: nil, currentScene: tavern))

        var midFight = SceneDirector(fightSceneID: battle)
        XCTAssertNil(midFight.update(activeFightID: fight, currentScene: nil))
        XCTAssertNil(midFight.update(activeFightID: fight, currentScene: nil))
    }
}

final class CutSceneLibraryTests: XCTestCase {
    func testStarterScenesMatchTheBuiltInPlaylists() {
        let playlists = ["Tavern", "Dungeon", "Forest", "Battle", "My own"].map { Playlist(name: $0) }
        let scenes = TableAudioLibrary.starterCutScenes(for: playlists)
        XCTAssertEqual(scenes.map(\.name), ["Tavern", "Dungeon", "Forest", "Battle"])
        XCTAssertEqual(scenes[0].music, .playlist(playlists[0].id))
        XCTAssertEqual(scenes[3].lightMood, .bloodRed)
        XCTAssertTrue(scenes.allSatisfy(\.changesLights))
    }

    func testALibraryFromBeforeCutScenesGetsThemAndKeepsItsFightMusic() throws {
        let battle = Playlist(name: "Battle", trackIDs: ["music-battle"])
        let tavern = Playlist(name: "Tavern", trackIDs: ["music-tavern"])
        let old = """
        {"clips":[],"playlists":\(String(data: try JSONEncoder().encode([tavern, battle]), encoding: .utf8)!),
         "fightPlaylistID":"\(battle.id.uuidString)","afterFight":{"resume":{}},"cueOverrides":{},
         "musicVolume":0.4,"duckDepth":0.35}
        """
        let library = try JSONDecoder().decode(TableAudioLibrary.self, from: Data(old.utf8))
        XCTAssertEqual(library.musicVolume, 0.4)
        XCTAssertEqual(library.cutScenes.map(\.name), ["Tavern", "Battle"])
        XCTAssertEqual(library.cutScene(library.fightSceneID)?.name, "Battle")
        XCTAssertNil(library.fightPlaylistID, "The fight cut scene takes over")
        XCTAssertEqual(library.afterFightScene, .previousScene)
        XCTAssertEqual(library.roomLightIDs, [])
    }

    func testAnEmptyFileStillLoads() throws {
        let library = try JSONDecoder().decode(TableAudioLibrary.self, from: Data("{}".utf8))
        XCTAssertEqual(library.musicVolume, 0.6)
        XCTAssertTrue(library.cutScenes.isEmpty)
    }

    func testRemovingThingsTidiesCutScenes() {
        let roar = AudioClip(title: "Roar", kind: .effect, fileName: "r.m4a", seconds: 2)
        let battle = Playlist(name: "Battle")
        let scene = CutScene(name: "Ambush", music: .playlist(battle.id), stingID: roar.soundID)
        var library = TableAudioLibrary(clips: [roar], playlists: [battle], cutScenes: [scene], fightSceneID: scene.id,
                                        afterFightScene: .scene(scene.id))
        library.removeClip(roar.id)
        XCTAssertNil(library.cutScenes[0].stingID)
        library.removePlaylist(battle.id)
        XCTAssertEqual(library.cutScenes[0].music, .keep)
        library.removeCutScene(scene.id)
        XCTAssertTrue(library.cutScenes.isEmpty)
        XCTAssertNil(library.fightSceneID)
        XCTAssertEqual(library.afterFightScene, .previousScene)
    }

    func testRoundTrip() throws {
        let scene = CutScene(name: "Crypt", symbol: "skull", music: .stop, homeSceneID: "abc", homeSceneName: "Dim",
                             lightMood: .torchlitDark)
        let library = TableAudioLibrary(cutScenes: [scene], fightSceneID: scene.id, afterFightScene: .stay, roomLightIDs: ["lamp"])
        XCTAssertEqual(try JSONDecoder().decode(TableAudioLibrary.self, from: JSONEncoder().encode(library)), library)
    }
}
