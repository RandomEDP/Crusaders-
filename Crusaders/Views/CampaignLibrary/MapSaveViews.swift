import SwiftUI
import UIKit
import UniformTypeIdentifiers
import CrusadersKit

/// A map file ready to hand to the share sheet ("Save to Files"), written to a temporary file named after the map.
struct MapFileExport: Transferable {
    let file: MapFile

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(exportedContentType: .crusadersMap) { export in
            SentTransferredFile(try export.writeTemporaryFile())
        }
    }

    func writeTemporaryFile() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SavedMaps", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(file.fileName)
        try file.encoded().write(to: url, options: .atomic)
        return url
    }
}

/// A big picture of a map, as the user sees it in the app (with its pins), to save to Photos or Files.
enum MapImageExport {
    /// The longest side of the saved picture.
    static let side: CGFloat = 2400

    @MainActor
    static func render(_ map: WorldMap, shelf: MapAssetShelf) -> UIImage? {
        let aspect = MapArtworkView(map: map, shelf: shelf).aspect
        let size = aspect >= 1 ? CGSize(width: side, height: (side / aspect).rounded())
            : CGSize(width: (side * aspect).rounded(), height: side)
        // The pins are drawn at phone size; scale the whole map up so they stay in proportion.
        let viewWidth: CGFloat = 800
        let scale = size.width / viewWidth
        let view = PinnedMapImage(map: map, shelf: shelf)
            .frame(width: viewWidth, height: size.height / scale)
        let renderer = ImageRenderer(content: view)
        renderer.scale = scale
        renderer.isOpaque = true
        return renderer.uiImage
    }
}

/// "Save to phone": the map as a picture, or as a file that can be opened again and edited. Once saved, the map
/// can be deleted in the app to free its room.
struct MapSaveSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    let owner: MapOwner
    let mapID: UUID
    /// "Delete it from the app": the map page deletes it once this sheet has closed (deleting it while the sheet
    /// is up would take away the page the sheet hangs from).
    var onDelete: () -> Void = {}

    @State private var picture: UIImage?
    @State private var file: MapFileExport?
    @State private var errorMessage: String?
    @State private var confirmingDelete = false

    var body: some View {
        NavigationStack {
            List {
                if let map = model.maps(of: owner).map(id: mapID) {
                    if let picture {
                        Image(uiImage: picture)
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                            .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                            .listRowBackground(Theme.card)
                            .accessibilityLabel("Picture of \(map.title)")
                            .accessibilityIdentifier("mapSave.preview")
                    }
                    ThemedSection {
                        if let picture {
                            ShareLink(item: Image(uiImage: picture),
                                      preview: SharePreview(map.title, image: Image(uiImage: picture))) {
                                Label("Save as a picture", systemImage: "photo")
                            }
                            .accessibilityIdentifier("mapSave.picture")
                        } else if map.hasArtwork {
                            ProgressView()
                        }
                    } header: {
                        Text("Picture")
                    } footer: {
                        Text(map.hasArtwork ? "To look at or print. Save Image puts it in Photos; Save to Files keeps it in Files. A picture can't be edited again."
                             : "This map has nothing drawn yet, so there's no picture to save.")
                    }
                    ThemedSection {
                        if let file {
                            ShareLink(item: file, preview: SharePreview(file.file.fileName,
                                                                        image: Image(systemName: "map"))) {
                                Label("Save as a map file", systemImage: "doc.badge.arrow.up")
                            }
                            .accessibilityIdentifier("mapSave.file")
                        }
                    } header: {
                        Text("Map file")
                    } footer: {
                        Text("Choose Save to Files. Everything is kept: the drawing, hidden parts, places and your imported assets. Tap the file in Files (or use \"Open a saved map file\" on the Maps screen) to bring it back and edit it again.")
                    }
                    ThemedSection {
                        Button("Delete it from the app", systemImage: "trash", role: .destructive) {
                            confirmingDelete = true
                        }
                        .accessibilityIdentifier("mapSave.delete")
                    } footer: {
                        Text("Frees the room the map takes. Save the map file first, or it's gone for good.")
                    }
                    if let errorMessage {
                        Text(errorMessage).foregroundStyle(Theme.crimson).parchmentRow()
                            .accessibilityIdentifier("mapSave.error")
                    }
                }
            }
            .navigationTitle("Save to phone")
            .navigationBarTitleDisplayMode(.inline)
            .parchmentScreen()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done", systemImage: "xmark") { dismiss() }.accessibilityIdentifier("mapSave.done")
                }
            }
            .task(id: mapID) { prepare() }
            .themedDialog(isPresented: $confirmingDelete) {
                ThemedDialog(title: "Delete this map from the app?",
                             message: "Only do this once the map file is saved in Files. You can open the file later to get the map back.",
                             systemImage: "trash",
                             buttons: [DialogButton(title: "Delete", systemImage: "trash", role: .destructive,
                                                    identifier: "mapSave.confirmDelete") { delete() }])
            }
        }
    }

    private func prepare() {
        guard let map = model.maps(of: owner).map(id: mapID) else { return }
        do {
            file = MapFileExport(file: try model.mapFile(mapID, of: owner))
        } catch {
            errorMessage = error.localizedDescription
        }
        if map.hasArtwork {
            picture = MapImageExport.render(map, shelf: model.mapAssetShelf)
            if picture == nil { errorMessage = "Couldn't draw a picture of this map." }
        }
    }

    private func delete() {
        onDelete()
        dismiss()
    }
}

/// A map file opened from Files: pick which library it goes in.
struct MapFileDestinationView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    let pending: PendingMapFile

    @State private var added: (map: WorldMap, place: MapDestination)?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            List {
                ThemedSection {
                    HStack(spacing: 12) {
                        MapThumbnail(map: pending.file.map, shelf: shelfWithFileAssets)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(pending.file.map.title).font(.serifBold(.headline))
                            Text("Saved \(pending.file.savedAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.serif(.footnote)).foregroundStyle(Theme.inkSoft)
                        }
                    }
                    .accessibilityIdentifier("mapOpen.summary")
                }
                if let added {
                    ThemedSection {
                        Label("Added to \(added.place.title): \(added.place.subtitle).", systemImage: "checkmark.circle")
                            .accessibilityIdentifier("mapOpen.added")
                    } footer: {
                        Text("Find it under Maps in that library.")
                    }
                } else {
                    let destinations = model.mapDestinations
                    ThemedSection {
                        if destinations.isEmpty {
                            Text(MapFileError.noPlaceForIt.localizedDescription).foregroundStyle(Theme.inkSoft)
                        }
                        ForEach(destinations) { destination in
                            Button {
                                add(to: destination)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(destination.title).font(.serifBold(.body))
                                    Text(destination.subtitle).font(.serif(.footnote)).foregroundStyle(Theme.inkSoft)
                                }
                            }
                            .accessibilityIdentifier("mapOpen.destination")
                        }
                    } header: {
                        Text("Add it to")
                    }
                }
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(Theme.crimson).parchmentRow()
                        .accessibilityIdentifier("mapOpen.error")
                }
            }
            .navigationTitle("Open saved map")
            .navigationBarTitleDisplayMode(.inline)
            .parchmentScreen()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(added == nil ? "Cancel" : "Done", systemImage: "xmark") { dismiss() }
                        .accessibilityIdentifier("mapOpen.done")
                }
            }
        }
    }

    /// The user's shelf plus the file's own assets, so the preview shows them before they're added.
    private var shelfWithFileAssets: MapAssetShelf {
        var shelf = model.mapAssetShelf
        _ = try? shelf.addAssets(from: pending.file)
        return shelf
    }

    private func add(to destination: MapDestination) {
        do {
            let map = try model.addSavedMap(pending.file, to: destination.owner)
            added = (map, destination)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
