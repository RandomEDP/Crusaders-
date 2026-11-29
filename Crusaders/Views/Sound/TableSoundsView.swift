import SwiftUI
import UniformTypeIdentifiers
import CrusadersKit

/// The DM's sound and music for a campaign: make this phone the table speaker (AirPlay), play and edit playlists,
/// pick fight music, play their own sound effects, and change which sound a spell or attack makes.
struct TableSoundsView: View {
    let code: String
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var route = AudioRouteWatcher()
    @State private var importing: AudioClip.Kind?
    @State private var editingPlaylist: UUID?

    var body: some View {
        @Bindable var audio = model.tableAudio
        NavigationStack {
            List {
                speakerSection(audio)
                nowPlayingSection(audio)
                if let problem = audio.problem {
                    ThemedSection {
                        Text(problem).foregroundStyle(Theme.crimson)
                    }
                }
                playlistsSection(audio)
                fightMusicSection(audio)
                soundboardSection(audio)
                if !audio.recentlyPlayed.isEmpty { justPlayedSection(audio) }
                myMusicSection(audio)
                ThemedSection {
                    NavigationLink {
                        BuiltInSoundsView()
                    } label: {
                        Label("Built-in sounds and music", systemImage: "music.note.list")
                    }
                    .accessibilityIdentifier("sounds.builtIn")
                } footer: {
                    Text("Original sounds made for this app, including one for each of Ominakna Thirke's spells, attacks and abilities.")
                }
            }
            .navigationTitle("Sounds & music")
            .parchmentScreen()
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(item: $editingPlaylist) { id in
                PlaylistEditorView(playlistID: id)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done", systemImage: "xmark") { dismiss() }
                }
            }
            .fileImporter(isPresented: importingBinding, allowedContentTypes: [.audio], allowsMultipleSelection: true) { result in
                guard let kind = importing, case .success(let urls) = result else { return }
                audio.importFiles(urls, as: kind)
            }
        }
    }

    private var importingBinding: Binding<Bool> {
        Binding(get: { importing != nil }, set: { if !$0 { importing = nil } })
    }

    // MARK: Sections

    @ViewBuilder
    private func speakerSection(_ audio: TableAudio) -> some View {
        @Bindable var audio = audio
        ThemedSection {
            Toggle(isOn: hubBinding) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Play the table's sound here")
                    Text("Effects for everyone's rolls, and fight music")
                        .font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
                }
            }
            .tint(Theme.crimson)
            .accessibilityIdentifier("sounds.hub")
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Speaker")
                    Text(route.speakerName).font(.serif(.caption)).foregroundStyle(route.isAirPlay ? Theme.crimson : Theme.inkSoft)
                }
                Spacer()
                AirPlayButton().frame(width: 44, height: 44)
            }
            .accessibilityElement(children: .contain)
            VStack(alignment: .leading) {
                Text("Effects volume: \(percent(audio.effectsVolume))")
                Slider(value: $audio.effectsVolume, in: 0...1)
                    .tint(Theme.crimson)
                    .accessibilityIdentifier("sounds.effectsVolume")
            }
            VStack(alignment: .leading) {
                Text("Music volume: \(percent(audio.library.musicVolume))")
                Slider(value: libraryBinding(\.musicVolume), in: 0...1)
                    .tint(Theme.crimson)
                    .accessibilityIdentifier("sounds.musicVolume")
            }
            VStack(alignment: .leading) {
                Text("Music dips under effects: \(percent(audio.library.duckDepth))")
                Slider(value: libraryBinding(\.duckDepth), in: 0...0.8)
                    .tint(Theme.crimson)
                    .accessibilityIdentifier("sounds.duckDepth")
            }
            Toggle("Let other apps' music keep playing", isOn: $audio.mixesWithOtherApps)
                .tint(Theme.crimson)
        } header: {
            Text("Table speaker")
        } footer: {
            Text("Tap the AirPlay button to pick the room's speaker, and keep the app open on this phone. The screen stays on while the table's sound is on.")
        }
    }

    @ViewBuilder
    private func nowPlayingSection(_ audio: TableAudio) -> some View {
        if let now = audio.nowPlaying {
            ThemedSection("Now playing") {
                VStack(alignment: .leading, spacing: 2) {
                    Text(now.title).font(.serifBold(.body))
                    Text(audio.title(of: now.trackID)).font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
                }
                .accessibilityIdentifier("sounds.nowPlaying")
                HStack(spacing: 24) {
                    Button("Next", systemImage: "forward.fill") { audio.skipTrack() }
                        .accessibilityIdentifier("sounds.skip")
                    Button("Stop", systemImage: "stop.fill") { audio.stopMusic() }
                        .accessibilityIdentifier("sounds.stop")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(Theme.crimson)
            }
        }
    }

    private func playlistsSection(_ audio: TableAudio) -> some View {
        ThemedSection {
            ForEach(audio.library.playlists) { playlist in
                HStack {
                    Button {
                        if audio.playingPlaylistID == playlist.id { audio.stopMusic() } else { audio.playPlaylist(playlist.id) }
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(playlist.name).foregroundStyle(Theme.ink)
                                Text(trackCount(playlist)).font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
                            }
                        } icon: {
                            Image(systemName: audio.playingPlaylistID == playlist.id ? "stop.circle.fill" : "play.circle")
                                .foregroundStyle(Theme.crimson)
                        }
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("sounds.playlist.\(playlist.name)")
                    Spacer()
                    Button("Edit", systemImage: "slider.horizontal.3") { editingPlaylist = playlist.id }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .foregroundStyle(Theme.inkSoft)
                        .accessibilityIdentifier("sounds.editPlaylist.\(playlist.name)")
                }
            }
            .onDelete { offsets in
                let ids = offsets.map { audio.library.playlists[$0].id }
                if ids.contains(where: { $0 == audio.playingPlaylistID }) { audio.stopMusic() }
                audio.update { library in ids.forEach { library.removePlaylist($0) } }
            }
            Button("New playlist", systemImage: "plus") {
                let playlist = Playlist(name: "New playlist")
                audio.update { $0.playlists.append(playlist) }
                editingPlaylist = playlist.id
            }
            .accessibilityIdentifier("sounds.newPlaylist")
        } header: {
            Text("Playlists")
        } footer: {
            Text("Tap one to play it. Music crossfades from one track to the next and loops until you stop it.")
        }
    }

    private func fightMusicSection(_ audio: TableAudio) -> some View {
        ThemedSection {
            Picker("When a fight starts", selection: libraryBinding(\.fightPlaylistID)) {
                Text("Keep the music").tag(UUID?.none)
                ForEach(audio.library.playlists) { Text($0.name).tag(Optional($0.id)) }
            }
            .accessibilityIdentifier("sounds.fightPlaylist")
            Picker("When it ends", selection: libraryBinding(\.afterFight)) {
                Text("Go back to the earlier music").tag(MusicDirector.AfterFight.resume)
                Text("Stop the music").tag(MusicDirector.AfterFight.stop)
                ForEach(audio.library.playlists) { Text("Play \($0.name)").tag(MusicDirector.AfterFight.play($0.id)) }
            }
            .accessibilityIdentifier("sounds.afterFight")
        } header: {
            Text("Fight music")
        } footer: {
            Text("Starts by itself when you tap Start fight, while the table's sound is on.")
        }
    }

    private func soundboardSection(_ audio: TableAudio) -> some View {
        ThemedSection {
            let effects = audio.library.clips(.effect)
            if effects.isEmpty {
                Text("Import door slams, roars, thunder… and play them with one tap.")
                    .foregroundStyle(Theme.inkSoft)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 10)], spacing: 10) {
                    ForEach(effects) { clip in
                        Button(clip.title) { audio.playEffect(clip.soundID) }
                            .buttonStyle(ParchmentButtonStyle(kind: .secondary))
                            .contextMenu {
                                Button("Delete", systemImage: "trash", role: .destructive) { audio.deleteClip(clip.id) }
                            }
                            .accessibilityIdentifier("sounds.effect.\(clip.title)")
                    }
                }
                .padding(.vertical, 4)
            }
            Button("Import sound effects", systemImage: "square.and.arrow.down") { importing = .effect }
                .accessibilityIdentifier("sounds.importEffects")
        } header: {
            Text("Soundboard")
        } footer: {
            Text("Files are copied onto this phone only, never iCloud, so they don't use your iCloud storage. Touch and hold a button to delete it.")
        }
    }

    private func justPlayedSection(_ audio: TableAudio) -> some View {
        ThemedSection {
            ForEach(audio.recentlyPlayed) { played in
                HStack {
                    Button {
                        audio.play(played.cue)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(played.cue.actor): \(played.cue.name)").foregroundStyle(Theme.ink)
                            Text(played.sounds.map(audio.title(of:)).joined(separator: " + "))
                                .font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
                        }
                    }
                    .buttonStyle(.borderless)
                    Spacer()
                    Menu {
                        if audio.hasOwnSound(for: played.cue) {
                            Button("Use the built-in sound", systemImage: "arrow.uturn.backward") { audio.setSound(nil, for: played.cue) }
                        }
                        ForEach(audio.effectChoices, id: \.id) { choice in
                            Button(choice.title) { audio.setSound(choice.id, for: played.cue) }
                        }
                    } label: {
                        Label("Change sound", systemImage: "waveform.badge.plus").labelStyle(.iconOnly)
                    }
                    .foregroundStyle(Theme.crimson)
                }
            }
        } header: {
            Text("Just played")
        } footer: {
            Text("Change the sound a spell, attack or ability makes, for everyone who uses it.")
        }
    }

    private func myMusicSection(_ audio: TableAudio) -> some View {
        ThemedSection {
            ForEach(audio.library.clips(.music)) { clip in
                Button {
                    audio.playTrack(clip.soundID)
                } label: {
                    HStack {
                        Label(clip.title, systemImage: "play.circle").foregroundStyle(Theme.ink)
                        Spacer()
                        Text(Self.duration(clip.seconds)).font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
                    }
                }
                .buttonStyle(.borderless)
            }
            .onDelete { offsets in
                let ids = offsets.map { audio.library.clips(.music)[$0].id }
                ids.forEach(audio.deleteClip)
            }
            Button("Import music", systemImage: "square.and.arrow.down") { importing = .music }
                .accessibilityIdentifier("sounds.importMusic")
        } header: {
            Text("My music")
        } footer: {
            Text("Music you own or have the rights to play, from Files. Add it to playlists from a playlist's page.")
        }
    }

    // MARK: Helpers

    private var hubBinding: Binding<Bool> {
        Binding(
            get: { model.tableAudio.hubCampaignCode == code },
            set: { on in
                if on { model.startTableSounds(inCampaign: code) } else { model.stopTableSounds() }
            }
        )
    }

    private func libraryBinding<Value>(_ keyPath: WritableKeyPath<TableAudioLibrary, Value>) -> Binding<Value> {
        Binding(get: { model.tableAudio.library[keyPath: keyPath] },
                set: { value in model.tableAudio.update { $0[keyPath: keyPath] = value } })
    }

    private func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }

    private func trackCount(_ playlist: Playlist) -> String {
        let count = playlist.trackIDs.count
        var text = count == 1 ? "1 track" : "\(count) tracks"
        if playlist.shuffles { text += ", shuffled" }
        return text
    }

    static func duration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// Every sound and music bed that comes with the app, to listen to.
struct BuiltInSoundsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let audio = model.tableAudio
        List {
            ForEach(groups, id: \.title) { group in
                ThemedSection(group.title) {
                    ForEach(group.sounds) { sound in
                        Button {
                            if sound.isMusic { audio.playTrack(sound.name) } else { audio.playEffect(sound.name) }
                        } label: {
                            HStack {
                                Label(sound.title, systemImage: "play.circle").foregroundStyle(Theme.ink)
                                Spacer()
                                Text(TableSoundsView.duration(sound.seconds)).font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
                            }
                        }
                        .buttonStyle(.borderless)
                        .contentShape(Rectangle())
                        .accessibilityIdentifier("sounds.preview.\(sound.name)")
                    }
                }
            }
        }
        .navigationTitle("Built-in sounds")
        .parchmentScreen()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if audio.nowPlaying != nil {
                ToolbarItem(placement: .primaryAction) {
                    Button("Stop music", systemImage: "stop.fill") { audio.stopMusic() }
                }
            }
        }
    }

    /// Each table character's own sounds first, then the shared ones.
    private var groups: [(title: String, sounds: [BuiltInSound])] {
        let sounds = model.tableAudio.builtIn
        var result: [(String, [BuiltInSound])] = []
        var characters: [String] = []
        for sound in sounds {
            if let name = sound.character, !characters.contains(name) { characters.append(name) }
        }
        for character in characters {
            result.append(("\(character)'s sounds", sounds.filter { $0.character == character }))
        }
        var shared: [String] = []
        for sound in sounds where sound.character == nil && !shared.contains(sound.group) {
            shared.append(sound.group)
        }
        for group in shared {
            result.append((group, sounds.filter { $0.character == nil && $0.group == group }))
        }
        return result
    }
}
