import SwiftUI
import PhotosUI
import UIKit
import UniformTypeIdentifiers
import CrusadersKit

/// Shrinks a map photo to a JPEG that fits `MapPictureLimits`, keeping it big enough to read place names.
enum MapPictureProcessing {
    static func prepare(data: Data) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        return prepare(image)
    }

    static func prepare(_ image: UIImage) -> Data? {
        var side = MapPictureLimits.maxPixelSize
        while side >= 400 {
            let resized = resize(image, maxSide: side)
            for quality in [0.75, 0.6, 0.45, 0.3] {
                if let data = resized.jpegData(compressionQuality: quality), data.count <= MapPictureLimits.maxBytes {
                    return data
                }
            }
            side = side * 3 / 4
        }
        return nil
    }

    private static func resize(_ image: UIImage, maxSide: Int) -> UIImage {
        let width = image.size.width * image.scale
        let height = image.size.height * image.scale
        guard width > 0, height > 0 else { return image }
        let scale = min(1, CGFloat(maxSide) / max(width, height))
        let size = CGSize(width: max(1, (width * scale).rounded()), height: max(1, (height * scale).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            UIColor(ThemePalette.parchment).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            image.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

/// Every map in a character's campaign library, or in the DM's library.
struct WorldMapsView: View {
    @Environment(AppModel.self) private var model
    let owner: MapOwner

    @State private var newTitle = ""
    @State private var errorMessage: String?
    @State private var isPickingFile = false
    @State private var openedTitle: String?

    var body: some View {
        let maps = model.maps(of: owner).maps
        List {
            ThemedSection {
                HStack {
                    TextField("New map, e.g. The Northern Kingdoms", text: $newTitle)
                        .submitLabel(.done)
                        .onSubmit(addMap)
                        .accessibilityIdentifier("maps.newTitle")
                    Button("Add", systemImage: "plus", action: addMap)
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                        .disabled(newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .accessibilityIdentifier("maps.add")
                }
                Button("Open a saved map file", systemImage: "folder") { isPickingFile = true }
                    .accessibilityIdentifier("maps.openFile")
                if let openedTitle {
                    Label("Opened \u{201C}\(openedTitle)\u{201D}.", systemImage: "checkmark.circle")
                        .font(.serif(.footnote))
                        .foregroundStyle(Theme.inkSoft)
                        .accessibilityIdentifier("maps.opened")
                }
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(Theme.crimson).accessibilityIdentifier("maps.error")
                }
            } footer: {
                Text(footer)
            }

            if maps.isEmpty {
                Text("No maps yet.")
                    .foregroundStyle(Theme.inkSoft)
                    .parchmentRow()
            }
            ForEach(maps) { map in
                NavigationLink {
                    WorldMapDetailView(owner: owner, mapID: map.id)
                } label: {
                    HStack(spacing: 12) {
                        MapThumbnail(map: map, shelf: model.mapAssetShelf)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(map.title).font(.serifBold(.headline))
                            Text(summary(map)).font(.serif(.footnote)).foregroundStyle(Theme.inkSoft)
                        }
                    }
                }
                .parchmentRow()
                .swipeActions {
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        try? model.updateMaps(of: owner) { $0.deleteMap(map.id) }
                    }
                }
                .accessibilityIdentifier("maps.row")
            }
        }
        .navigationTitle("Maps")
        .parchmentScreen()
        // A map saved to the phone with "Save to phone" comes back here, ready to edit again.
        .fileImporter(isPresented: $isPickingFile, allowedContentTypes: [.crusadersMap]) { result in
            switch result {
            case .success(let url): openFile(url)
            case .failure(let error): errorMessage = error.localizedDescription
            }
        }
    }

    private func openFile(_ url: URL) {
        do {
            let file = try model.readMapFile(at: url)
            let map = try model.addSavedMap(file, to: owner)
            openedTitle = map.title
            errorMessage = nil
        } catch {
            openedTitle = nil
            errorMessage = error.localizedDescription
        }
    }

    private var footer: String {
        switch owner {
        case .character:
            return "Add a photo of a map and pin the kingdoms and settlements you learn about. Save maps to your phone to free up room."
        case .dungeonMaster:
            return "Build your world's maps or add a picture of one, and pin its kingdoms and settlements. Only you can see them. Save maps to your phone to free up room."
        }
    }

    private func summary(_ map: WorldMap) -> String {
        let kingdoms = map.places(.kingdom).count
        let settlements = map.places(.settlement).count
        return "\(kingdoms) \(kingdoms == 1 ? "kingdom" : "kingdoms") · \(settlements) \(settlements == 1 ? "settlement" : "settlements")"
    }

    private func addMap() {
        do {
            try model.updateMaps(of: owner) { try $0.addMap(title: newTitle) }
            newTitle = ""
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

struct MapThumbnail: View {
    let map: WorldMap
    var shelf = MapAssetShelf()
    var size: CGFloat = 56

    var body: some View {
        Group {
            if let picture = map.picture, let image = UIImage(data: picture) {
                Image(uiImage: image).resizable().scaledToFill()
            } else if map.hasArtwork {
                MapArtworkView(map: map, shelf: shelf).scaledToFill()
            } else {
                Image(systemName: "map")
                    .font(.system(size: size * 0.45))
                    .foregroundStyle(Theme.inkSoft)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.card)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(Theme.rule, lineWidth: 1))
        .accessibilityHidden(true)
    }
}

/// One map: its picture with pins, and its kingdoms and settlements.
struct WorldMapDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let owner: MapOwner
    let mapID: UUID

    @State private var pickedPhoto: PhotosPickerItem?
    @State private var isPinning = false
    @State private var editingPlace: MapPlace?
    @State private var showingFullMap = false
    @State private var showingBuilder = false
    @State private var showingMeasure = false
    @State private var showingSave = false
    @State private var deleteWhenSaveCloses = false
    @State private var newTitle = ""
    @State private var errorMessage: String?
    @State private var isWorking = false

    var body: some View {
        if let map = model.maps(of: owner).map(id: mapID) {
            List {
                ThemedSection {
                    TextField("Map name", text: $newTitle)
                        .font(.serifBold(.body))
                        .submitLabel(.done)
                        .onSubmit(rename)
                        .onAppear { newTitle = map.title }
                        // The keyboard's Done button, tapping outside or going back don't submit, so save then too.
                        .onDisappear(perform: renameIfChanged)
                        .accessibilityIdentifier("map.title")
                    if map.hasArtwork {
                        PinnedMapImage(map: map, shelf: model.mapAssetShelf, isPinning: isPinning) { x, y in
                            editingPlace = MapPlace(name: "", kind: .settlement, x: x, y: y)
                            isPinning = false
                        } onTapPlace: { place in
                            editingPlace = place
                        }
                        .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                    }
                    if case .dungeonMaster = owner {
                        Button {
                            showingBuilder = true
                        } label: {
                            Label(map.drawing == nil && map.scaleMiles == nil ? "Build this map" : "Open the map builder",
                                  systemImage: "paintbrush.pointed")
                        }
                        .accessibilityIdentifier("map.build")
                    }
                    if map.hasArtwork {
                        if map.scaleMiles != nil {
                            Button("Measure distance and travel time", systemImage: "ruler") { showingMeasure = true }
                                .accessibilityIdentifier("map.measure")
                        }
                        Button {
                            isPinning.toggle()
                        } label: {
                            Label(isPinning ? "Tap the map where it is" : "Pin a place on the map",
                                  systemImage: isPinning ? "hand.tap" : "mappin.and.ellipse")
                        }
                        .accessibilityIdentifier("map.pin")
                        Button("Open full map", systemImage: "arrow.up.left.and.arrow.down.right") { showingFullMap = true }
                            .accessibilityIdentifier("map.full")
                    }
                    PhotosPicker(selection: $pickedPhoto, matching: .images, photoLibrary: .shared()) {
                        Label(map.picture == nil ? "Add a map picture" : "Change the picture", systemImage: "photo.on.rectangle")
                    }
                    .accessibilityIdentifier("map.picture")
                    if map.picture != nil {
                        Button("Remove picture", systemImage: "trash", role: .destructive) { setPicture(nil) }
                            .accessibilityIdentifier("map.removePicture")
                    }
                    Button("Save to phone", systemImage: "square.and.arrow.down") { showingSave = true }
                        .accessibilityIdentifier("map.save")
                    if isWorking { ProgressView() }
                    if let errorMessage {
                        Text(errorMessage).foregroundStyle(Theme.crimson).accessibilityIdentifier("map.error")
                    }
                    if map.sharedFrom != nil {
                        Label("Sent by your Dungeon Master. It updates when they send a new version.",
                              systemImage: "person.badge.shield.checkmark")
                            .font(.serif(.footnote))
                            .foregroundStyle(Theme.inkSoft)
                            .accessibilityIdentifier("map.sharedNote")
                    }
                }

                if case .dungeonMaster(let code) = owner, map.hasArtwork {
                    MapSharingSection(map: map, code: code)
                }

                ForEach(MapPlaceKind.allCases) { kind in
                    let places = map.places(kind)
                    ThemedSection {
                        if places.isEmpty {
                            Text("None yet.").foregroundStyle(Theme.inkSoft)
                        }
                        ForEach(places) { place in
                            Button {
                                editingPlace = place
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Label(place.name, systemImage: place.isPinned ? "mappin" : "mappin.slash")
                                        .font(.serifBold(.body))
                                    if !place.note.isEmpty {
                                        Text(place.note).font(.serif(.footnote)).foregroundStyle(Theme.inkSoft).lineLimit(2)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .contentShape(Rectangle())
                            .swipeActions {
                                Button("Delete", systemImage: "trash", role: .destructive) {
                                    try? model.updateMaps(of: owner) { try $0.deletePlace(place.id, fromMap: mapID) }
                                }
                            }
                            .accessibilityIdentifier("map.place")
                        }
                        Button {
                            editingPlace = MapPlace(name: "", kind: kind)
                        } label: {
                            Label("Add a \(kind.label.lowercased())", systemImage: "plus")
                        }
                        .accessibilityIdentifier("map.add.\(kind.rawValue)")
                    } header: {
                        Text(kind.pluralLabel)
                    }
                }
            }
            .navigationTitle(map.title)
            .parchmentScreen()
            .onChange(of: pickedPhoto) { _, item in
                guard let item else { return }
                load(item)
            }
            .sheet(item: $editingPlace) { place in
                MapPlaceEditor(place: place, canPin: map.hasArtwork, notePrompt: notePrompt) { saved in
                    try model.updateMaps(of: owner) { try $0.savePlace(saved, onMap: mapID) }
                }
                .dialogHost()
            }
            .fullScreenCover(isPresented: $showingFullMap) {
                FullMapView(map: map, shelf: model.mapAssetShelf)
            }
            .fullScreenCover(isPresented: $showingBuilder) {
                MapBuilderView(owner: owner, map: map)
                    .dialogHost()
            }
            .fullScreenCover(isPresented: $showingMeasure) {
                MapMeasureView(map: map, shelf: model.mapAssetShelf)
            }
            .sheet(isPresented: $showingSave, onDismiss: {
                // "Delete it from the app" on the save sheet: delete, then back to the list of maps.
                guard deleteWhenSaveCloses else { return }
                deleteWhenSaveCloses = false
                try? model.updateMaps(of: owner) { $0.deleteMap(mapID) }
                dismiss()
            }) {
                MapSaveSheet(owner: owner, mapID: mapID) { deleteWhenSaveCloses = true }
                    .dialogHost()
            }
        } else {
            ContentUnavailableView("Map not found", systemImage: "map")
                .parchmentScreen()
        }
    }

    private func load(_ item: PhotosPickerItem) {
        isWorking = true
        Task {
            defer {
                isWorking = false
                pickedPhoto = nil
            }
            guard let data = try? await item.loadTransferable(type: Data.self),
                  let shrunk = MapPictureProcessing.prepare(data: data) else {
                errorMessage = CampaignLibraryError.pictureTooLarge.localizedDescription
                return
            }
            setPicture(shrunk)
        }
    }

    private func setPicture(_ picture: Data?) {
        do {
            try model.updateMaps(of: owner) { try $0.setPicture(picture, ofMap: mapID) }
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Renames the map if the name was changed but never submitted with Return.
    private func renameIfChanged() {
        let title = newTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let map = model.maps(of: owner).map(id: mapID), title != map.title else { return }
        rename()
    }

    private func rename() {
        do {
            try model.updateMaps(of: owner) { try $0.renameMap(mapID, to: newTitle) }
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
            newTitle = model.maps(of: owner).map(id: mapID)?.title ?? newTitle
        }
    }

    private var notePrompt: String {
        switch owner {
        case .character: return "What do you know about it?"
        case .dungeonMaster: return "Who rules it, what's there, what the party can find"
        }
    }
}

/// The map (its picture, or what the DM built) with a pin for each placed kingdom (crown) and settlement (house).
/// The DM sends a map to the players and reveals its hidden parts. Revealing sends the new version to every chat
/// the map went to, so players' copies update by themselves.
struct MapSharingSection: View {
    let map: WorldMap
    let code: String

    @Environment(AppModel.self) private var model
    @State private var isSending = false
    @State private var status: String?
    @State private var errorMessage: String?

    var body: some View {
        let manager = model.campaigns
        let campaign = manager.campaign(code: code)
        let hidden = map.drawing?.hiddenItems(shelf: model.mapAssetShelf) ?? []
        ThemedSection {
            if let campaign {
                ForEach(campaign.chatChannels(for: manager.me.id)) { channel in
                    let place = channel == .party ? "the party chat" : campaign.chatTitle(channel, for: manager.me.id)
                    Button {
                        run { try await model.sendMap(map.id, code: code, to: channel) } done: { "Sent to \(place)." }
                    } label: {
                        Label(channel == .party ? "Send to everyone (party chat)" : "Send only to \(place.replacingOccurrences(of: "Private: ", with: ""))",
                              systemImage: channel == .party ? "paperplane" : "lock")
                    }
                    .disabled(isSending)
                    .accessibilityIdentifier("map.send.\(channel.id)")
                }
                if !map.sharedTo.isEmpty {
                    Text("Sent to: " + map.sharedTo.map { $0 == .party ? "Party" : campaign.chatTitle($0, for: manager.me.id) }
                        .joined(separator: ", "))
                        .font(.serif(.footnote))
                        .foregroundStyle(Theme.inkSoft)
                        .accessibilityIdentifier("map.sentTo")
                    Button("Send the latest version again", systemImage: "arrow.triangle.2.circlepath") {
                        run { try await model.resendMap(map.id, code: code) } done: { "Players' copies are up to date." }
                    }
                    .disabled(isSending)
                    .accessibilityIdentifier("map.resend")
                }
            }
            if isSending { ProgressView() }
            if let status {
                Text(status).font(.serif(.footnote)).foregroundStyle(Theme.inkSoft).accessibilityIdentifier("map.sendStatus")
            }
            if let errorMessage {
                Text(errorMessage).font(.serif(.footnote)).foregroundStyle(Theme.crimson).accessibilityIdentifier("map.sendError")
            }
        } header: {
            Text("Players")
        } footer: {
            Text("Players only get what isn't hidden. Hidden areas show as fog.")
        }

        if !hidden.isEmpty {
            ThemedSection {
                ForEach(hidden) { item in
                    HStack {
                        Label(item.title, systemImage: item.kind == .area ? "rectangle.dashed" : "eye.slash")
                            .font(.serif(.body))
                        Spacer()
                        Button("Reveal") {
                            run { try await model.reveal([item.id], onMap: map.id, code: code) } done: { "\(item.title) revealed." }
                        }
                        .buttonStyle(.bordered)
                        .disabled(isSending)
                        .accessibilityIdentifier("map.reveal.item")
                    }
                }
                Button("Reveal everything", systemImage: "eye") {
                    run { try await model.reveal([], onMap: map.id, code: code) } done: { "Everything is revealed." }
                }
                .disabled(isSending)
                .accessibilityIdentifier("map.revealAll")
            } header: {
                Text("Reveal")
            } footer: {
                Text(map.sharedTo.isEmpty ? "Hidden from players until you reveal it."
                     : "Revealing sends the new version to the chats above, and players' copies update.")
            }
        }
    }

    private func run(_ work: @escaping () async throws -> Void, done: @escaping () -> String) {
        guard !isSending else { return }
        isSending = true
        Task {
            defer { isSending = false }
            do {
                try await work()
                status = done()
                errorMessage = nil
            } catch {
                errorMessage = error.localizedDescription
                status = nil
            }
        }
    }
}

struct PinnedMapImage: View {
    let map: WorldMap
    var shelf = MapAssetShelf()
    var isPinning = false
    var onTapMap: (Double, Double) -> Void = { _, _ in }
    var onTapPlace: (MapPlace) -> Void = { _ in }

    private var places: [MapPlace] { map.places }

    var body: some View {
        MapArtworkView(map: map, shelf: shelf)
            .overlay {
                GeometryReader { proxy in
                    ZStack(alignment: .topLeading) {
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture(coordinateSpace: .local) { location in
                                guard isPinning, proxy.size.width > 0, proxy.size.height > 0 else { return }
                                onTapMap(location.x / proxy.size.width, location.y / proxy.size.height)
                            }
                            .allowsHitTesting(isPinning)
                        ForEach(places.filter(\.isPinned)) { place in
                            MapPin(place: place)
                                .position(x: (place.x ?? 0) * proxy.size.width, y: (place.y ?? 0) * proxy.size.height)
                                .onTapGesture { onTapPlace(place) }
                        }
                    }
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(isPinning ? Theme.crimson : Theme.rule, lineWidth: isPinning ? 3 : 1))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("map.image")
    }
}

struct MapPin: View {
    let place: MapPlace

    var body: some View {
        VStack(spacing: 0) {
            Image(systemName: place.kind == .kingdom ? "crown.fill" : "house.fill")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Theme.parchment)
                .padding(5)
                .background(Circle().fill(place.kind == .kingdom ? Theme.crimson : Theme.ink))
            Text(place.name)
                .font(.serifBold(.caption2))
                .foregroundStyle(Theme.ink)
                .padding(.horizontal, 4)
                .background(Theme.parchment.opacity(0.85), in: Capsule())
                .lineLimit(1)
                .fixedSize()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(place.kind.label): \(place.name)")
        .accessibilityIdentifier("map.pin.\(place.name)")
    }
}

/// The map on its own, with pinch to zoom. Turning the phone sideways makes it bigger: the map fills the width
/// of the screen either way. Pinching in goes as far as showing the whole map at once.
struct FullMapView: View {
    @Environment(\.dismiss) private var dismiss
    let map: WorldMap
    var shelf = MapAssetShelf()

    @State private var zoom: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1

    private var aspect: Double { MapArtworkView(map: map, shelf: shelf).aspect }

    var body: some View {
        NavigationStack {
            GeometryReader { proxy in
                let width = Double(proxy.size.width)
                let whole = MapScreenLayout.fit(aspect: aspect, width: width, height: Double(proxy.size.height))
                // Zoom 1 is as wide as the screen; below 1 (down to the whole map fitting) only when that's smaller.
                let minimum = width > 0 ? min(1, CGFloat(whole.width / width)) : 1
                let shown = min(6, max(minimum, zoom * pinch))
                ScrollView([.horizontal, .vertical]) {
                    PinnedMapImage(map: map, shelf: shelf)
                        .frame(width: proxy.size.width * shown)
                        .frame(minWidth: proxy.size.width, minHeight: proxy.size.height)
                }
                .gesture(
                    MagnifyGesture()
                        .updating($pinch) { value, state, _ in state = value.magnification }
                        .onEnded { value in zoom = min(6, max(minimum, zoom * value.magnification)) }
                )
                .accessibilityIdentifier("fullMap.scroll")
            }
            .navigationTitle(map.title)
            .navigationBarTitleDisplayMode(.inline)
            .parchmentScreen()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done", systemImage: "xmark") { dismiss() }.accessibilityIdentifier("fullMap.done")
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Reset zoom", systemImage: "1.magnifyingglass") { zoom = 1 }
                }
            }
        }
        .allowsLandscape()
    }
}

/// Names a kingdom or settlement and writes what the character knows about it.
struct MapPlaceEditor: View {
    @Environment(\.dismiss) private var dismiss
    let original: MapPlace
    let canPin: Bool
    let notePrompt: String
    let save: (MapPlace) throws -> Void

    @State private var name: String
    @State private var kind: MapPlaceKind
    @State private var note: String
    @State private var keepPin: Bool
    @State private var errorMessage: String?

    init(place: MapPlace, canPin: Bool, notePrompt: String = "What do you know about it?",
         save: @escaping (MapPlace) throws -> Void) {
        self.original = place
        self.canPin = canPin
        self.notePrompt = notePrompt
        self.save = save
        _name = State(initialValue: place.name)
        _kind = State(initialValue: place.kind)
        _note = State(initialValue: place.note)
        _keepPin = State(initialValue: place.isPinned)
    }

    var body: some View {
        NavigationStack {
            Form {
                ThemedSection {
                    TextField("Name", text: $name)
                        .accessibilityIdentifier("place.name")
                    Picker("Kind", selection: $kind) {
                        ForEach(MapPlaceKind.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("place.kind")
                    TextField(notePrompt, text: $note, axis: .vertical)
                        .lineLimit(3...10)
                        .accessibilityIdentifier("place.note")
                    if canPin && original.isPinned {
                        Toggle("Pinned on the map", isOn: $keepPin)
                    }
                } footer: {
                    if canPin && !original.isPinned {
                        Text("To pin it on the map, use \"Pin a place on the map\" and tap where it is.")
                    }
                }
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(Theme.crimson).parchmentRow()
                }
            }
            .navigationTitle(original.name.isEmpty ? "New place" : original.name)
            .navigationBarTitleDisplayMode(.inline)
            .parchmentScreen()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .pinnedConfirmation) {
                    Button("Save", systemImage: "checkmark") { submit() }
                        .accessibilityIdentifier("place.save")
                }
            }
        }
    }

    private func submit() {
        var place = original
        place.name = name
        place.kind = kind
        place.note = note
        if !keepPin {
            place.x = nil
            place.y = nil
        }
        do {
            try save(place)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
