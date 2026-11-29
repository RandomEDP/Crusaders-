import SwiftUI
import CrusadersKit

/// The character's portrait at the top of their sheet, with a button to change it.
struct CharacterPictureSection: View {
    let character: PlayerCharacter
    @State private var isEditing = false

    var body: some View {
        ThemedSection {
            HStack(spacing: 14) {
                PictureThumbnail(picture: character.picture, systemImage: "person.crop.circle", size: 88)
                    .accessibilityIdentifier("sheet.picture")
                VStack(alignment: .leading, spacing: 6) {
                    Text(character.summary)
                        .font(.serif(.subheadline))
                        .foregroundStyle(Theme.inkSoft)
                    Button(character.picture == nil ? "Add a picture" : "Change picture", systemImage: "photo") {
                        isEditing = true
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("sheet.picture.edit")
                }
            }
            .contentShape(Rectangle())
        }
        .sheet(isPresented: $isEditing) {
            CharacterPictureEditor(character: character)
                .dialogHost()
        }
    }
}

/// Pick, take or remove a character's picture. Saving shares it with the character's campaigns.
struct CharacterPictureEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let character: PlayerCharacter
    @State private var picture: Data?
    @State private var errorMessage: String?
    @State private var isSaving = false

    init(character: PlayerCharacter) {
        self.character = character
        _picture = State(initialValue: character.picture)
    }

    var body: some View {
        NavigationStack {
            Form {
                if let errorMessage {
                    ThemedSection {
                        Text(errorMessage)
                            .foregroundStyle(Theme.crimson)
                            .accessibilityIdentifier("characterPicture.error")
                    }
                }
                ThemedSection {
                    PictureField(picture: $picture, systemImage: "person.crop.circle", identifier: "characterPicture")
                } header: {
                    Text("Picture")
                } footer: {
                    Text("The DM and the party see it in campaigns this character plays in.")
                }
            }
            .navigationTitle(character.name)
            .parchmentScreen()
            .navigationBarTitleDisplayMode(.inline)
            .disabled(isSaving)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .pinnedConfirmation) {
                    Button("Save", systemImage: "checkmark") { save() }
                        .accessibilityIdentifier("characterPicture.save")
                }
            }
        }
        .centredSheet()
    }

    private func save() {
        isSaving = true
        Task {
            defer { isSaving = false }
            do {
                try await model.setPicture(picture, for: character.id)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
