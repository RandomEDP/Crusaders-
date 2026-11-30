import SwiftUI
import CrusadersKit

/// Sets up one cut scene: its name and icon, the music, a sting, a Home scene and a colour for the room's lights,
/// and whether it runs when a fight starts.
struct CutSceneEditorView: View {
    @State var scene: CutScene
    let isNew: Bool
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let audio = model.tableAudio
        NavigationStack {
            List {
                ThemedSection {
                    TextField("Name, e.g. Into the crypt", text: $scene.name)
                        .accessibilityIdentifier("cutScene.name")
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 8)], spacing: 8) {
                        ForEach(CutScene.symbols, id: \.self) { symbol in
                            Button {
                                scene.symbol = symbol
                            } label: {
                                Image(systemName: symbol)
                                    .frame(width: 40, height: 40)
                                    .foregroundStyle(scene.symbol == symbol ? Theme.card : Theme.ink)
                                    .background(scene.symbol == symbol ? Theme.crimson : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(symbol)
                        }
                    }
                    .padding(.vertical, 4)
                } header: {
                    Text("Scene")
                }

                ThemedSection {
                    Picker("Music", selection: $scene.music) {
                        Text("Keep what's playing").tag(CutScene.Music.keep)
                        Text("Silence").tag(CutScene.Music.stop)
                        ForEach(audio.library.playlists) { Text($0.name).tag(CutScene.Music.playlist($0.id)) }
                    }
                    .accessibilityIdentifier("cutScene.music")
                    Picker("Sound as it starts", selection: $scene.stingID) {
                        Text("None").tag(String?.none)
                        ForEach(audio.effectChoices, id: \.id) { Text($0.title).tag(Optional($0.id)) }
                    }
                    .accessibilityIdentifier("cutScene.sting")
                } header: {
                    Text("Sound")
                }

                lightsSection(audio)

                ThemedSection {
                    Toggle("Runs when a fight starts", isOn: fightBinding(audio))
                        .tint(Theme.crimson)
                        .accessibilityIdentifier("cutScene.fight")
                } footer: {
                    Text("When the fight ends the room goes back to the scene before it.")
                }

                ThemedSection {
                    Button("Try it now", systemImage: "play.fill") {
                        audio.saveCutScene(scene)
                        audio.runCutScene(scene.id)
                    }
                    if !isNew {
                        Button("Delete cut scene", systemImage: "trash", role: .destructive) {
                            audio.deleteCutScene(scene.id)
                            dismiss()
                        }
                        .accessibilityIdentifier("cutScene.delete")
                    }
                }
            }
            .navigationTitle(isNew ? "New cut scene" : scene.name)
            .parchmentScreen()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .pinnedConfirmation) {
                    Button("Save", systemImage: "checkmark") {
                        audio.saveCutScene(scene)
                        dismiss()
                    }
                    .disabled(scene.name.trimmingCharacters(in: .whitespaces).isEmpty)
                    .accessibilityIdentifier("cutScene.save")
                }
            }
        }
        .centredSheet()
    }

    @ViewBuilder
    private func lightsSection(_ audio: TableAudio) -> some View {
        ThemedSection {
            if let problem = audio.lights.problem {
                Text(problem).font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
            }
            Picker("Home scene", selection: homeSceneBinding(audio)) {
                Text("None").tag(String?.none)
                ForEach(audio.lights.scenes) { Text($0.name).tag(Optional($0.id)) }
                if let id = scene.homeSceneID, !audio.lights.scenes.contains(where: { $0.id == id }) {
                    Text(scene.homeSceneName ?? "Missing scene").tag(Optional(id))
                }
            }
            .accessibilityIdentifier("cutScene.homeScene")
            Picker("Room light colour", selection: moodChoice) {
                Text("Leave the lights").tag(-1)
                ForEach(Array(LightMood.presets.enumerated()), id: \.offset) { index, preset in
                    Text(preset.name).tag(index)
                }
                if scene.lightMood != nil, moodChoice.wrappedValue == -2 {
                    Text("Custom").tag(-2)
                }
            }
            .accessibilityIdentifier("cutScene.mood")
            if let mood = scene.lightMood, !mood.isOff {
                HStack {
                    Circle().fill(Color(hue: mood.hue / 360, saturation: mood.saturation / 100, brightness: 0.5 + mood.brightness / 200))
                        .frame(width: 28, height: 28)
                        .overlay(Circle().strokeBorder(Theme.rule))
                    VStack {
                        Slider(value: moodBinding(\.hue), in: 0...360) { Text("Colour") }
                        Slider(value: moodBinding(\.brightness), in: 1...100) { Text("Brightness") }
                    }
                    .tint(Theme.crimson)
                }
            }
        } header: {
            Text("Lights")
        } footer: {
            Text("The colour goes to the room lights picked on the dashboard. A Home scene runs first, so the colour can adjust it.")
        }
    }

    // MARK: Bindings

    private func fightBinding(_ audio: TableAudio) -> Binding<Bool> {
        Binding(get: { audio.library.fightSceneID == scene.id },
                set: { on in
                    audio.saveCutScene(scene)
                    audio.update { $0.fightSceneID = on ? scene.id : ($0.fightSceneID == scene.id ? nil : $0.fightSceneID) }
                })
    }

    private func homeSceneBinding(_ audio: TableAudio) -> Binding<String?> {
        Binding(get: { scene.homeSceneID },
                set: { id in
                    scene.homeSceneID = id
                    scene.homeSceneName = audio.lights.scenes.first { $0.id == id }?.name
                })
    }

    /// -1 leaves the lights, 0... a preset, -2 a custom colour.
    private var moodChoice: Binding<Int> {
        Binding(get: {
            guard let mood = scene.lightMood else { return -1 }
            return LightMood.presets.firstIndex { $0.mood == mood } ?? -2
        }, set: { index in
            if index == -1 { scene.lightMood = nil } else if LightMood.presets.indices.contains(index) {
                scene.lightMood = LightMood.presets[index].mood
            }
        })
    }

    private func moodBinding(_ keyPath: WritableKeyPath<LightMood, Double>) -> Binding<Double> {
        Binding(get: { scene.lightMood?[keyPath: keyPath] ?? 0 },
                set: { value in
                    guard var mood = scene.lightMood else { return }
                    mood[keyPath: keyPath] = value
                    scene.lightMood = mood
                })
    }
}
