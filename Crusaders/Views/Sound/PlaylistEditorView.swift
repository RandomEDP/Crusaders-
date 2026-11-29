import SwiftUI
import CrusadersKit

/// One playlist: its name, its tracks in order, shuffle and loop, and which music to add.
struct PlaylistEditorView: View {
    let playlistID: UUID
    @Environment(AppModel.self) private var model

    var body: some View {
        let audio = model.tableAudio
        if let playlist = audio.library.playlist(playlistID) {
            List {
                ThemedSection {
                    TextField("Name", text: field(\.name, default: playlist.name))
                        .accessibilityIdentifier("playlist.name")
                    Toggle("Shuffle", isOn: field(\.shuffles, default: false)).tint(Theme.crimson)
                    Toggle("Loop", isOn: field(\.loops, default: true)).tint(Theme.crimson)
                    Button {
                        audio.playPlaylist(playlistID)
                    } label: {
                        Label("Play now", systemImage: "play.fill")
                    }
                    .disabled(playlist.trackIDs.isEmpty)
                    .accessibilityIdentifier("playlist.play")
                }

                ThemedSection {
                    if playlist.trackIDs.isEmpty {
                        Text("No music yet. Add some below.").foregroundStyle(Theme.inkSoft)
                    }
                    ForEach(Array(playlist.trackIDs.enumerated()), id: \.offset) { _, trackID in
                        Text(audio.title(of: trackID))
                    }
                    .onMove { from, to in
                        audio.update { library in
                            guard let index = library.playlists.firstIndex(where: { $0.id == playlistID }) else { return }
                            library.playlists[index].trackIDs.move(fromOffsets: from, toOffset: to)
                        }
                    }
                    .onDelete { offsets in
                        audio.update { library in
                            guard let index = library.playlists.firstIndex(where: { $0.id == playlistID }) else { return }
                            library.playlists[index].trackIDs.remove(atOffsets: offsets)
                        }
                    }
                } header: {
                    Text("Tracks")
                } footer: {
                    Text("Drag to reorder, swipe to remove.")
                }

                ThemedSection {
                    ForEach(audio.musicChoices, id: \.id) { choice in
                        Button {
                            audio.update { library in
                                guard let index = library.playlists.firstIndex(where: { $0.id == playlistID }) else { return }
                                library.playlists[index].trackIDs.append(choice.id)
                            }
                        } label: {
                            HStack {
                                Label(choice.title, systemImage: "plus.circle").foregroundStyle(Theme.ink)
                                Spacer()
                                if playlist.trackIDs.contains(choice.id) {
                                    Image(systemName: "checkmark").foregroundStyle(Theme.crimson)
                                }
                            }
                        }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("playlist.add.\(choice.title)")
                    }
                } header: {
                    Text("Add music")
                } footer: {
                    Text("Import your own music on the Sounds & music page.")
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle(playlist.name)
            .parchmentScreen()
            .navigationBarTitleDisplayMode(.inline)
        } else {
            ContentUnavailableView("Playlist deleted", systemImage: "music.note.list")
                .parchmentScreen()
        }
    }

    private func field<Value>(_ keyPath: WritableKeyPath<Playlist, Value>, default value: Value) -> Binding<Value> {
        Binding(
            get: { model.tableAudio.library.playlist(playlistID)?[keyPath: keyPath] ?? value },
            set: { newValue in
                model.tableAudio.update { library in
                    guard let index = library.playlists.firstIndex(where: { $0.id == playlistID }) else { return }
                    library.playlists[index][keyPath: keyPath] = newValue
                }
            }
        )
    }
}
