import XCTest
@testable import CrusadersKit

final class AudioClipTests: XCTestCase {
    func testSoundIDsRoundTrip() {
        let clip = AudioClip(title: "Door", kind: .effect, fileName: "x.mp3", seconds: 1)
        XCTAssertEqual(AudioClip.clipID(fromSoundID: clip.soundID), clip.id)
        XCTAssertNil(AudioClip.clipID(fromSoundID: "spell-sleep"))
        XCTAssertNil(AudioClip.clipID(fromSoundID: "custom-not-a-uuid"))
    }

    func testTitlesFromFileNames() {
        XCTAssertEqual(AudioClip.title(fromFileName: "dark_forest-ambience.mp3"), "Dark forest ambience")
        XCTAssertEqual(AudioClip.title(fromFileName: "Boss Theme  2.m4a"), "Boss Theme 2")
        XCTAssertEqual(AudioClip.title(fromFileName: ".mp3"), "Untitled")
    }
}

final class PlaylistQueueTests: XCTestCase {
    func testPlaysInOrderAndLoops() {
        var queue = PlaylistQueue(Playlist(name: "Tavern", trackIDs: ["a", "b", "c"]))
        XCTAssertEqual(queue.current, "a")
        XCTAssertEqual(queue.advance(), "b")
        XCTAssertEqual(queue.advance(), "c")
        XCTAssertEqual(queue.advance(), "a")
    }

    func testANonLoopingPlaylistEnds() {
        var queue = PlaylistQueue(Playlist(name: "Intro", trackIDs: ["a", "b"], loops: false))
        XCTAssertEqual(queue.advance(), "b")
        XCTAssertNil(queue.advance())
        XCTAssertNil(queue.current)
    }

    func testShufflePlaysEveryTrackOnceARoundAndNeverRepeatsAtTheSeam() {
        let tracks = (1...6).map { "t\($0)" }
        var queue = PlaylistQueue(Playlist(name: "Battle", trackIDs: tracks, shuffles: true), seed: 42)
        for _ in 0..<5 {
            var round = [queue.current!]
            for _ in 1..<tracks.count { round.append(queue.advance()!) }
            XCTAssertEqual(Set(round), Set(tracks))
            let last = round.last
            XCTAssertNotEqual(queue.advance(), last)
        }
        let again = PlaylistQueue(Playlist(name: "Battle", trackIDs: tracks, shuffles: true), seed: 42)
        XCTAssertEqual(again.order, PlaylistQueue(Playlist(name: "Battle", trackIDs: tracks, shuffles: true), seed: 42).order)
    }

    func testEmptyPlaylist() {
        var queue = PlaylistQueue(Playlist(name: "Nothing"))
        XCTAssertNil(queue.current)
        XCTAssertNil(queue.advance())
    }
}

final class MusicDirectorTests: XCTestCase {
    private let tavern = UUID(), battle = UUID(), victory = UUID()
    private let fight = UUID()

    func testFightMusicStartsAndTheOldMusicComesBack() {
        var director = MusicDirector(fightPlaylistID: battle)
        XCTAssertNil(director.update(activeFightID: nil, playing: tavern))
        XCTAssertEqual(director.update(activeFightID: fight, playing: tavern), .play(battle))
        XCTAssertNil(director.update(activeFightID: fight, playing: battle), "Nothing changes mid-fight")
        XCTAssertEqual(director.update(activeFightID: nil, playing: battle), .play(tavern))
    }

    func testSilenceBeforeTheFightMeansSilenceAfter() {
        var director = MusicDirector(fightPlaylistID: battle)
        _ = director.update(activeFightID: nil, playing: nil)
        XCTAssertEqual(director.update(activeFightID: fight, playing: nil), .play(battle))
        XCTAssertEqual(director.update(activeFightID: nil, playing: battle), .stop)
    }

    func testAfterFightChoices() {
        var stop = MusicDirector(fightPlaylistID: battle, afterFight: .stop)
        _ = stop.update(activeFightID: nil, playing: tavern)
        _ = stop.update(activeFightID: fight, playing: tavern)
        XCTAssertEqual(stop.update(activeFightID: nil, playing: battle), .stop)

        var fanfare = MusicDirector(fightPlaylistID: battle, afterFight: .play(victory))
        _ = fanfare.update(activeFightID: nil, playing: tavern)
        _ = fanfare.update(activeFightID: fight, playing: tavern)
        XCTAssertEqual(fanfare.update(activeFightID: nil, playing: battle), .play(victory))
    }

    func testOpeningTheAppMidFightChangesNothing() {
        var director = MusicDirector(fightPlaylistID: battle)
        XCTAssertNil(director.update(activeFightID: fight, playing: tavern))
        XCTAssertNil(director.update(activeFightID: fight, playing: tavern))
    }

    func testNoFightPlaylistLeavesTheMusicAlone() {
        var director = MusicDirector()
        _ = director.update(activeFightID: nil, playing: tavern)
        XCTAssertNil(director.update(activeFightID: fight, playing: tavern))
        XCTAssertNil(director.update(activeFightID: nil, playing: tavern))
    }
}

final class TableAudioLibraryTests: XCTestCase {
    func testRemovingAClipClearsItsUses() {
        let roar = AudioClip(title: "Roar", kind: .effect, fileName: "r.mp3", seconds: 2)
        let song = AudioClip(title: "Song", kind: .music, fileName: "s.mp3", seconds: 120)
        var library = TableAudioLibrary(clips: [roar, song],
                                        playlists: [Playlist(name: "Tavern", trackIDs: [song.soundID, "music-tavern"])],
                                        cueOverrides: ["ability-breath-weapon": roar.soundID, "spell-sleep": "spell-sleep"])
        XCTAssertEqual(library.clips(.music), [song])
        library.removeClip(song.id)
        XCTAssertEqual(library.playlists[0].trackIDs, ["music-tavern"])
        library.removeClip(roar.id)
        XCTAssertEqual(library.cueOverrides, ["spell-sleep": "spell-sleep"])
    }

    func testRemovingAPlaylistClearsTheFightSettings() {
        let battle = Playlist(name: "Battle")
        var library = TableAudioLibrary(playlists: [battle], fightPlaylistID: battle.id, afterFight: .play(battle.id))
        library.removePlaylist(battle.id)
        XCTAssertNil(library.fightPlaylistID)
        XCTAssertEqual(library.afterFight, .resume)
    }

    func testSavesAndLoads() throws {
        let library = TableAudioLibrary(clips: [AudioClip(title: "Roar", kind: .effect, fileName: "r.mp3", seconds: 2)],
                                        playlists: [Playlist(name: "Battle", trackIDs: ["music-battle"], shuffles: true)],
                                        afterFight: .play(UUID()), musicVolume: 0.4)
        let decoded = try JSONDecoder().decode(TableAudioLibrary.self, from: JSONEncoder().encode(library))
        XCTAssertEqual(decoded, library)
    }

    func testDuckedVolume() {
        XCTAssertEqual(TableAudioLibrary(musicVolume: 0.6, duckDepth: 0.5).duckedMusicVolume, 0.3, accuracy: 0.0001)
        XCTAssertEqual(TableAudioLibrary(musicVolume: 0.6, duckDepth: 2).duckedMusicVolume, 0, accuracy: 0.0001)
    }
}
