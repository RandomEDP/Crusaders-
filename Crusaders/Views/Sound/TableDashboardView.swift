import SwiftUI
import CrusadersKit

/// The DM's table dashboard: cut scenes that set the room's music and lights in one tap, what's playing,
/// the soundboard, the lights, the speaker and the latest rolls, all on one screen.
struct TableDashboardView: View {
    let code: String
    @Environment(AppModel.self) private var model
    @State private var route = AudioRouteWatcher()
    @State private var showsSetup = false
    @State private var editing: CutScene?
    @State private var choosingLights = false

    var body: some View {
        if model.isDungeonMaster(inCampaign: code) {
            dashboard
        } else {
            ContentUnavailableView("Only the Dungeon Master can change the table's sound",
                                   systemImage: "lock", description: Text("Sounds, music, cut scenes and lights are set up by the DM."))
                .parchmentScreen()
        }
    }

    private var dashboard: some View {
        let audio = model.tableAudio
        return List {
            statusSection(audio)
            scenesSection(audio)
            if let now = audio.nowPlaying { nowPlayingSection(audio, now: now) }
            soundboardSection(audio)
            lightsSection(audio)
            if !audio.recentlyPlayed.isEmpty {
                ThemedSection("Latest rolls") {
                    ForEach(audio.recentlyPlayed.prefix(4)) { played in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(played.cue.actor): \(played.cue.name)")
                            Text(played.sounds.map(audio.title(of:)).joined(separator: " + "))
                                .font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
                        }
                    }
                }
            }
        }
        .navigationTitle("Table")
        .parchmentScreen()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Sounds & music", systemImage: "slider.horizontal.3") { showsSetup = true }
                    .accessibilityIdentifier("dashboard.setup")
            }
        }
        .sheet(isPresented: $showsSetup) {
            TableSoundsView(code: code)
                .dialogHost()
        }
        .sheet(item: $editing) { scene in
            CutSceneEditorView(scene: scene, isNew: audio.library.cutScene(scene.id) == nil)
                .dialogHost()
        }
        .sheet(isPresented: $choosingLights) {
            RoomLightsPicker()
                .dialogHost()
        }
        .task {
            model.resumeTableSoundsIfNeeded(inCampaign: code)
            audio.lights.start()
        }
    }

    // MARK: Sections

    private func statusSection(_ audio: TableAudio) -> some View {
        ThemedSection {
            Toggle(isOn: hubBinding) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Table sound")
                    Text(audio.hubCampaignCode == code ? "On: rolls make sounds, fights start the fight scene"
                                                       : "Off: turn on to play rolls and fight scenes here")
                        .font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
                }
            }
            .tint(Theme.crimson)
            .accessibilityIdentifier("dashboard.hub")
            HStack {
                Label(route.speakerName, systemImage: route.isAirPlay ? "airplayaudio" : "iphone")
                    .foregroundStyle(route.isAirPlay ? Theme.crimson : Theme.ink)
                Spacer()
                AirPlayButton().frame(width: 44, height: 44)
            }
            if let fight = model.campaigns.campaign(code: code)?.activeFight {
                Label("Fight on: \(fight.start.creatures.count) creature\(fight.start.creatures.count == 1 ? "" : "s")",
                      systemImage: "flame.fill")
                    .foregroundStyle(Theme.crimson)
                    .accessibilityIdentifier("dashboard.fight")
            }
        }
    }

    private func scenesSection(_ audio: TableAudio) -> some View {
        ThemedSection {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 12)], spacing: 12) {
                ForEach(audio.library.cutScenes) { scene in
                    CutSceneTile(scene: scene, isCurrent: audio.currentSceneID == scene.id,
                                 isFightScene: audio.library.fightSceneID == scene.id) {
                        audio.runCutScene(scene.id)
                    } edit: {
                        editing = scene
                    }
                }
                Button {
                    editing = CutScene(name: "New scene")
                } label: {
                    VStack(spacing: 6) {
                        Image(systemName: "plus").font(.title2)
                        Text("New cut scene").font(.serif(.subheadline))
                    }
                    .frame(maxWidth: .infinity, minHeight: 92)
                    .foregroundStyle(Theme.inkSoft)
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.rule, style: StrokeStyle(lineWidth: 1, dash: [5])))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("dashboard.newScene")
            }
            .padding(.vertical, 6)
        } header: {
            Text("Cut scenes")
        } footer: {
            Text("Tap to set the room. Touch and hold to change what a scene does.")
        }
    }

    private func nowPlayingSection(_ audio: TableAudio, now: TableAudio.NowPlaying) -> some View {
        ThemedSection("Now playing") {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(now.title).font(.serifBold(.body))
                    Text(audio.title(of: now.trackID)).font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
                }
                Spacer()
                Button("Next", systemImage: "forward.fill") { audio.skipTrack() }
                    .labelStyle(.iconOnly)
                    .accessibilityIdentifier("dashboard.skip")
                Button("Stop", systemImage: "stop.fill") { audio.stopMusic() }
                    .labelStyle(.iconOnly)
                    .accessibilityIdentifier("dashboard.stop")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(Theme.crimson)
            Slider(value: Binding(get: { audio.library.musicVolume }, set: { v in audio.update { $0.musicVolume = v } }), in: 0...1) {
                Text("Music volume")
            } minimumValueLabel: {
                Image(systemName: "speaker.fill")
            } maximumValueLabel: {
                Image(systemName: "speaker.wave.3.fill")
            }
            .tint(Theme.crimson)
        }
    }

    private func soundboardSection(_ audio: TableAudio) -> some View {
        ThemedSection {
            let effects = audio.library.clips(.effect)
            if effects.isEmpty {
                Text("Your imported sound effects show here as buttons. Import them in Sounds & music.")
                    .foregroundStyle(Theme.inkSoft)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 10)], spacing: 10) {
                    ForEach(effects) { clip in
                        Button(clip.title) { audio.playEffect(clip.soundID) }
                            .buttonStyle(ParchmentButtonStyle(kind: .secondary))
                    }
                }
                .padding(.vertical, 4)
            }
        } header: {
            Text("Soundboard")
        }
    }

    private func lightsSection(_ audio: TableAudio) -> some View {
        ThemedSection {
            if let problem = audio.lights.problem {
                Text(problem).foregroundStyle(Theme.inkSoft)
                    .accessibilityIdentifier("dashboard.lightsProblem")
            }
            if let home = audio.lights.homeName {
                Button {
                    choosingLights = true
                } label: {
                    HStack {
                        Label("Room lights", systemImage: "lightbulb.2")
                        Spacer()
                        Text(roomLightsSummary(audio, home: home)).foregroundStyle(Theme.inkSoft)
                    }
                }
                .accessibilityIdentifier("dashboard.roomLights")
            }
            if let problem = audio.lightsProblem {
                Text(problem).foregroundStyle(Theme.crimson)
            }
        } header: {
            Text("Lights")
        } footer: {
            Text("Cut scenes colour the room lights you pick here, and can run a scene from Apple's Home app.")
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

    private func roomLightsSummary(_ audio: TableAudio, home: String) -> String {
        let count = audio.library.roomLightIDs.count
        return count == 0 ? "None chosen" : "\(count) in \(home)"
    }
}

/// A cut scene's button on the dashboard.
struct CutSceneTile: View {
    let scene: CutScene
    let isCurrent: Bool
    let isFightScene: Bool
    let run: () -> Void
    let edit: () -> Void

    var body: some View {
        Button(action: run) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: scene.symbol).font(.title2)
                    Spacer()
                    if isFightScene {
                        Image(systemName: "flame.fill").font(.caption).accessibilityLabel("Runs when a fight starts")
                    }
                }
                Text(scene.name).font(.serifBold(.body)).lineLimit(2).multilineTextAlignment(.leading)
                Text(summary).font(.serif(.caption)).lineLimit(1)
                    .foregroundStyle(isCurrent ? Theme.card.opacity(0.9) : Theme.inkSoft)
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 92, alignment: .topLeading)
            .foregroundStyle(isCurrent ? Theme.card : Theme.ink)
            .background(isCurrent ? Theme.crimson : Theme.parchment, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.rule.opacity(0.6)))
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Change", systemImage: "pencil", action: edit)
        }
        .accessibilityIdentifier("dashboard.scene.\(scene.name)")
        .accessibilityValue(isCurrent ? "On" : "")
    }

    private var summary: String {
        var parts: [String] = []
        switch scene.music {
        case .keep: break
        case .stop: parts.append("Silence")
        case .playlist: parts.append("Music")
        }
        if scene.changesLights { parts.append("Lights") }
        if scene.stingID != nil { parts.append("Sting") }
        return parts.isEmpty ? "Does nothing yet" : parts.joined(separator: " · ")
    }
}

/// Which HomeKit lights are in the room where the table plays.
struct RoomLightsPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let audio = model.tableAudio
        let rooms = Dictionary(grouping: audio.lights.lights, by: \.room)
        NavigationStack {
            List {
                if audio.lights.lights.isEmpty {
                    ThemedSection {
                        Text("No lights found in your Home.").foregroundStyle(Theme.inkSoft)
                    }
                }
                ForEach(rooms.keys.sorted(), id: \.self) { room in
                    ThemedSection(room.isEmpty ? "No room" : room) {
                        ForEach(rooms[room] ?? []) { light in
                            Button {
                                audio.update { library in
                                    if let index = library.roomLightIDs.firstIndex(of: light.id) {
                                        library.roomLightIDs.remove(at: index)
                                    } else {
                                        library.roomLightIDs.append(light.id)
                                    }
                                }
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(light.name).foregroundStyle(Theme.ink)
                                        Text(light.hasColour ? "Colour" : light.canDim ? "White, dims" : "On and off")
                                            .font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
                                    }
                                    Spacer()
                                    if audio.library.roomLightIDs.contains(light.id) {
                                        Image(systemName: "checkmark").foregroundStyle(Theme.crimson)
                                    }
                                }
                            }
                            .accessibilityIdentifier("roomLights.\(light.id)")
                        }
                    }
                }
            }
            .navigationTitle("Room lights")
            .parchmentScreen()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done", systemImage: "xmark") { dismiss() }
                }
            }
        }
    }
}
