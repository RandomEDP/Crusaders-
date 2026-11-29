import SwiftUI
import CrusadersKit

/// The DM's sound settings for a campaign: turn this phone into the table's speaker, set how loud effects are,
/// see what just played, and listen to every built-in sound.
struct TableSoundsView: View {
    let code: String
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var audio = model.tableAudio
        NavigationStack {
            List {
                ThemedSection {
                    Toggle(isOn: hubBinding) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Play sounds for rolls")
                            Text("On this phone, for everyone's spells, attacks and abilities")
                                .font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
                        }
                    }
                    .tint(Theme.crimson)
                    .accessibilityIdentifier("sounds.hub")
                } header: {
                    Text("Table speaker")
                } footer: {
                    Text("Connect this phone to the room's speaker (Control Centre, then the AirPlay button) and keep the app open. The screen stays on while sounds are on.")
                }

                ThemedSection {
                    VStack(alignment: .leading) {
                        Text("Effects volume: \(Int((audio.effectsVolume * 100).rounded()))%")
                        Slider(value: $audio.effectsVolume, in: 0...1)
                            .tint(Theme.crimson)
                            .accessibilityIdentifier("sounds.effectsVolume")
                    }
                    Toggle("Let other apps' music keep playing", isOn: $audio.mixesWithOtherApps)
                        .tint(Theme.crimson)
                } header: {
                    Text("Mix")
                } footer: {
                    Text("Effects are made soft-edged and level so they blend in with background music.")
                }

                if let problem = audio.problem {
                    ThemedSection {
                        Text(problem).foregroundStyle(Theme.crimson)
                    }
                }

                if !audio.recentlyPlayed.isEmpty {
                    ThemedSection("Just played") {
                        ForEach(audio.recentlyPlayed) { played in
                            Button {
                                audio.play(played.cue)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(played.cue.actor): \(played.cue.name)").foregroundStyle(Theme.ink)
                                    Text(played.sounds.map(audio.title(of:)).joined(separator: " + "))
                                        .font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
                                }
                            }
                        }
                    }
                }

                ForEach(groups, id: \.title) { group in
                    ThemedSection(group.title) {
                        ForEach(group.sounds) { sound in
                            Button {
                                audio.preview(sound.name)
                            } label: {
                                Label(sound.title, systemImage: "play.circle")
                                    .foregroundStyle(Theme.ink)
                            }
                            .contentShape(Rectangle())
                            .accessibilityIdentifier("sounds.preview.\(sound.name)")
                        }
                    }
                }
            }
            .navigationTitle("Sounds")
            .parchmentScreen()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done", systemImage: "xmark") { dismiss() }
                }
            }
        }
    }

    private var hubBinding: Binding<Bool> {
        Binding(
            get: { model.tableAudio.hubCampaignCode == code },
            set: { on in
                if on { model.startTableSounds(inCampaign: code) } else { model.stopTableSounds() }
            }
        )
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
