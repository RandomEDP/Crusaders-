import SwiftUI
import PhotosUI
import UIKit
import CrusadersKit

/// The DM's map builder: pick a background and scale, place assets (built-in or imported) with optional names,
/// draw coasts, rivers, roads and borders, erase, move, undo. Nothing is saved until Save.
struct MapBuilderView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let owner: MapOwner
    let map: WorldMap

    enum Tool: String, CaseIterable, Identifiable {
        case map, assets, draw, terrain, hide, erase, select
        var id: String { rawValue }

        var label: String {
            switch self {
            case .map: return "Map"
            case .assets: return "Assets"
            case .draw: return "Draw"
            case .terrain: return "Terrain"
            case .hide: return "Hide"
            case .erase: return "Erase"
            case .select: return "Move"
            }
        }

        var systemImage: String {
            switch self {
            case .map: return "slider.horizontal.3"
            case .assets: return "building.columns"
            case .draw: return "pencil.tip"
            case .terrain: return "mountain.2"
            case .hide: return "eye.slash"
            case .erase: return "eraser"
            case .select: return "hand.point.up.left"
            }
        }
    }

    /// What the next tap on the map places.
    enum Choice: Hashable {
        case builtIn(MapAssetKind)
        case custom(UUID)
        case label
    }

    @State private var session: MapDrawingSession
    @State private var background: MapBackground?
    @State private var scaleMiles: Double
    @State private var tool: Tool = .assets
    @State private var choice: Choice?
    @State private var style = 0
    @State private var itemSize: MapItemSize = .medium
    @State private var pen: MapPen = .coast
    @State private var penSize: MapPenSize = .medium
    @State private var liveStroke: MapStroke?
    @State private var ground: MapTerrain = .forest
    @State private var brush: Double = 0.03
    @State private var lastPaint: MapPoint?
    @State private var selectedID: UUID?
    @State private var nameDraft = ""
    @State private var labelText = ""
    @State private var dragTarget: UUID?
    @State private var dragIsMove = false
    @State private var errorMessage: String?
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var pendingImport: PendingImport?
    @State private var confirmingDiscard = false
    @State private var deletingAsset: MapCustomAsset?
    /// The hidden area being dragged out with the Hide tool.
    @State private var hideStart: MapPoint?
    @State private var hideEnd: MapPoint?
    @State private var renamingAreaID: UUID?
    @State private var areaName = ""
    /// How far in the map is zoomed, and which part shows.
    @State private var viewport = MapViewport()
    /// Two fingers are on the map: one-finger tools wait until every finger is lifted.
    @State private var pinching = false
    /// The current one-finger drag turned into a pinch, so it does nothing more when it ends.
    @State private var dragSpoiled = false
    @State private var dragging = false
    /// Where the last one-finger slide of the map (Map tool) was, in canvas points.
    @State private var lastPan: CGPoint?

    /// What the builder opened with, to tell whether anything changed.
    private let start: MapBuilderSettings

    init(owner: MapOwner, map: WorldMap) {
        self.owner = owner
        self.map = map
        let start = MapBuilderSettings(map: map)
        self.start = start
        _session = State(initialValue: MapDrawingSession(drawing: start.drawing))
        _background = State(initialValue: start.background)
        _scaleMiles = State(initialValue: start.scaleMiles)
    }

    private var assetSet: MapAssetSet { MapScale.assetSet(forMiles: scaleMiles) }
    private var mapAspect: Double {
        map.aspect(pictureAspect: map.picture.flatMap(UIImage.init(data:)).map { Double($0.size.width / max(1, $0.size.height)) })
    }
    /// Compared with what the builder opened with (not the saved map, whose missing background and scale the
    /// builder fills in), plus a name typed for the selected asset that isn't on it yet.
    private var hasChanges: Bool {
        let now = MapBuilderSettings(background: background, scaleMiles: scaleMiles, drawing: session.drawing)
        let typedName = selectedID.flatMap { session.drawing.asset(id: $0) }.map {
            $0.name != nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        } ?? false
        return now != start || typedName
    }

    var body: some View {
        NavigationStack {
            // Upright: the map on top, the build options under it. Sideways: the options on the left, the map on the
            // right. Zoom state lives on this view, so turning the phone keeps the zoom and the part showing.
            GeometryReader { proxy in
                if MapScreenLayout.optionsBeside(width: Double(proxy.size.width), height: Double(proxy.size.height)) {
                    HStack(spacing: 0) {
                        ScrollView {
                            panel(beside: true)
                        }
                        .scrollBounceBehavior(.basedOnSize)
                        .frame(width: MapScreenLayout.optionsWidth(forWidth: Double(proxy.size.width)))
                        .frame(maxHeight: .infinity)
                        .background(Theme.card)
                        Divider()
                        canvas
                    }
                } else {
                    VStack(spacing: 0) {
                        canvas
                        Divider()
                        panel(beside: false)
                    }
                }
            }
            .allowsLandscape()
            .navigationTitle(map.title)
            .navigationBarTitleDisplayMode(.inline)
            .parchmentScreen()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") {
                        if hasChanges { confirmingDiscard = true } else { dismiss() }
                    }
                    .accessibilityIdentifier("mapBuilder.cancel")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .accessibilityIdentifier("mapBuilder.save")
                }
            }
            .themedDialog(isPresented: $confirmingDiscard) {
                ThemedDialog(title: "Throw away your changes?", message: "Everything since you opened the builder is lost.",
                             systemImage: "trash",
                             buttons: [DialogButton(title: "Throw away", role: .destructive, identifier: "mapBuilder.discard") {
                                 dismiss()
                             }])
            }
            .themedDialog(isPresented: Binding(get: { deletingAsset != nil }, set: { if !$0 { deletingAsset = nil } })) {
                let asset = deletingAsset
                return ThemedDialog(title: "Delete \(asset?.name ?? "this asset")?",
                                    message: "It comes off your shelf and off every map it's on.", systemImage: "trash",
                                    buttons: [DialogButton(title: "Delete asset", role: .destructive) {
                                        if let asset { deleteCustomAsset(asset) }
                                    }])
            }
            .sheet(item: $pendingImport) { pending in
                MapAssetImportSheet(prepared: pending.prepared, startingSet: assetSet) { name, sets in
                    let asset = try model.importMapAsset(name: name, picture: pending.prepared.png,
                                                         clearBackground: pending.prepared.clearBackground, sets: sets)
                    if asset.sets.contains(assetSet) { choice = .custom(asset.id) }
                }
                .dialogHost()
            }
            .onChange(of: pickedPhoto) { _, item in
                guard let item else { return }
                load(item)
            }
            .onChange(of: assetSet) { _, set in
                if let choice, !offers(choice, in: set) { self.choice = nil }
                if !MapPen.offered(in: set).contains(pen) { pen = .coast }
            }
        }
    }

    // MARK: The map

    private var canvas: some View {
        GeometryReader { proxy in
            let size = Self.fit(aspect: mapAspect, in: CGSize(width: proxy.size.width - 16, height: proxy.size.height - 16))
            let zoom = viewport.zoom
            ZStack(alignment: .topLeading) {
                // Drawn at the zoomed size (so lines and names stay sharp), slid so the part being looked at shows.
                MapArtworkView(map: map, shelf: model.mapAssetShelf, drawing: session.drawing, background: .some(background),
                               selectedID: tool == .select || tool == .assets ? selectedID : nil, liveStroke: liveStroke,
                               terrainOpacity: tool == .terrain ? 0.5 : MapDrawingLayer.terrainWash)
                    .frame(width: size.width * zoom, height: size.height * zoom)
                    .offset(x: -viewport.originX * size.width * zoom, y: -viewport.originY * size.height * zoom)
                    .allowsHitTesting(false)
                if let start = hideStart, let end = hideEnd {
                    let a = canvasPoint(start, size: size)
                    let b = canvasPoint(end, size: size)
                    Rectangle()
                        .strokeBorder(Theme.crimson, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                        .background(Theme.crimson.opacity(0.1))
                        .frame(width: abs(b.x - a.x), height: abs(b.y - a.y))
                        .offset(x: min(a.x, b.x), y: min(a.y, b.y))
                        .allowsHitTesting(false)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .clipped()
            .overlay(Rectangle().stroke(Theme.rule, lineWidth: 1))
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { value in dragChanged(value, size: size) }
                    .onEnded { value in dragEnded(value, size: size) }
            )
            .mapPinch(onBegin: pinchBegan, onChange: { step in pinchChanged(step, size: size) }, onEnd: pinchEnded)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("mapBuilder.canvas")
            .overlay(alignment: .bottomTrailing) {
                MapZoomControls(viewport: $viewport)
                    .padding(8)
            }
            .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
        }
        .frame(maxHeight: .infinity)
    }

    static func fit(aspect: Double, in box: CGSize) -> CGSize {
        guard box.width > 0, box.height > 0, aspect > 0 else { return .zero }
        let width = min(box.width, box.height * aspect)
        return CGSize(width: width, height: width / aspect)
    }

    /// The map point under a spot on the canvas, at whatever zoom.
    private func point(_ location: CGPoint, size: CGSize) -> MapPoint {
        guard size.width > 0, size.height > 0 else { return MapPoint(x: 0, y: 0) }
        return viewport.mapPoint(canvasX: location.x / size.width, canvasY: location.y / size.height)
    }

    /// Where a map point shows on the canvas, at whatever zoom.
    private func canvasPoint(_ point: MapPoint, size: CGSize) -> CGPoint {
        let position = viewport.canvasPosition(of: point)
        return CGPoint(x: position.x * size.width, y: position.y * size.height)
    }

    // MARK: Zooming

    /// A second finger landed: whatever the first finger started (a line, a dab of paint, a move) is taken back,
    /// and the fingers zoom and slide the map instead.
    private func pinchBegan() {
        pinching = true
        if dragging { dragSpoiled = true }
        liveStroke = nil
        lastPaint = nil
        hideStart = nil
        hideEnd = nil
        lastPan = nil
        session.cancelLiveChange()
        dragTarget = nil
        dragIsMove = false
    }

    private func pinchChanged(_ step: MapPinchStep, size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        viewport.pinch(scale: step.scale,
                       fromX: step.from.x / size.width, fromY: step.from.y / size.height,
                       toX: step.to.x / size.width, toY: step.to.y / size.height)
    }

    private func pinchEnded() {
        pinching = false
        if !dragging { dragSpoiled = false }
    }

    private func isTap(_ value: DragGesture.Value) -> Bool {
        abs(value.translation.width) < 6 && abs(value.translation.height) < 6
    }

    private func dragChanged(_ value: DragGesture.Value, size: CGSize) {
        dragging = true
        if pinching { dragSpoiled = true }
        guard !dragSpoiled else { return }
        let here = point(value.location, size: size)
        switch tool {
        case .draw:
            if liveStroke == nil {
                liveStroke = MapStroke(pen: pen, size: penSize, points: [point(value.startLocation, size: size)])
            }
            liveStroke?.points.append(here)
        case .terrain:
            let from = lastPaint ?? point(value.startLocation, size: size)
            let aspect = mapAspect
            let radius = viewport.brushRadius(brush)
            session.liveChange { $0.paintTerrain(ground, from: from, to: here, radius: radius, aspect: aspect) }
            lastPaint = here
        case .hide:
            if !isTap(value) {
                hideStart = point(value.startLocation, size: size)
                hideEnd = here
            }
        case .erase:
            let reach = viewport.mapReach(Self.eraserReach)
            session.liveChange { $0.erase(near: here, radius: reach) }
        case .select:
            if dragTarget == nil && !dragIsMove {
                commitName()
                dragTarget = session.drawing.item(near: point(value.startLocation, size: size),
                                                  radius: viewport.mapReach(Self.pickReach))
                dragIsMove = true
                select(dragTarget)
            }
            if let dragTarget, !isTap(value) {
                session.liveChange { $0.moveItem(dragTarget, to: here) }
            }
        case .map:
            // With the Map tool one finger slides a zoomed-in map around.
            let from = lastPan ?? value.startLocation
            if size.width > 0, size.height > 0 {
                viewport.pan(dx: (value.location.x - from.x) / size.width, dy: (value.location.y - from.y) / size.height)
            }
            lastPan = value.location
        case .assets:
            break
        }
    }

    /// The eraser's and the picker's reach, as a share of the canvas: about a fingertip.
    static let eraserReach = 0.025
    static let pickReach = 0.03

    private func dragEnded(_ value: DragGesture.Value, size: CGSize) {
        dragging = false
        lastPan = nil
        guard !dragSpoiled else {
            if !pinching { dragSpoiled = false }
            return
        }
        let here = point(value.location, size: size)
        switch tool {
        case .draw:
            if let stroke = liveStroke {
                let spacing = viewport.pointSpacing
                session.change { $0.addStroke(stroke, pointSpacing: spacing) }
            }
            liveStroke = nil
        case .terrain:
            if lastPaint == nil {
                let aspect = mapAspect
                let radius = viewport.brushRadius(brush)
                session.liveChange { $0.paintTerrain(ground, from: here, to: here, radius: radius, aspect: aspect) }
            }
            session.endLiveChange()
            lastPaint = nil
        case .hide:
            if isTap(value) {
                toggleHidden(near: here)
            } else if let start = hideStart {
                let made = session.change { $0.hideArea(named: "", from: start, to: here) }
                if let made {
                    renamingAreaID = made.id
                    areaName = made.name
                }
            }
            hideStart = nil
            hideEnd = nil
        case .erase:
            if isTap(value) {
                let reach = viewport.mapReach(Self.eraserReach)
                session.liveChange { $0.erase(near: here, radius: reach) }
            }
            session.endLiveChange()
        case .select:
            session.endLiveChange()
            dragTarget = nil
            dragIsMove = false
        case .assets:
            if isTap(value) { place(at: here) }
        case .map:
            break
        }
    }

    private func place(at point: MapPoint) {
        guard let choice else {
            errorMessage = "Pick an asset below first."
            return
        }
        commitName()
        let source: MapAssetSource
        switch choice {
        case .builtIn(let kind): source = .builtIn(kind, style: style)
        case .custom(let id): source = .custom(id)
        case .label: source = .label
        }
        do {
            let placed = try session.change {
                try $0.place(source, name: choice == .label ? labelText : "", size: itemSize, at: point)
            }
            errorMessage = nil
            select(placed.id)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func select(_ id: UUID?) {
        selectedID = id
        nameDraft = id.flatMap { session.drawing.asset(id: $0)?.name } ?? ""
    }

    /// Saves a typed name onto the selected asset (names are typed in the panel, then kept when the
    /// selection moves on, or on Save).
    private func commitName() {
        guard let id = selectedID, let asset = session.drawing.asset(id: id) else { return }
        let trimmed = nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != asset.name else { return }
        do {
            try session.change { try $0.edit(id, name: trimmed, size: asset.size) }
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func offers(_ choice: Choice, in set: MapAssetSet) -> Bool {
        switch choice {
        case .builtIn(let kind): return kind.sets.contains(set)
        case .custom(let id): return model.mapAssetShelf.asset(id: id)?.sets.contains(set) ?? false
        case .label: return true
        }
    }

    private func save() {
        commitName()
        do {
            try model.saveMapBuilder(owner: owner, mapID: map.id, background: background, scaleMiles: scaleMiles,
                                     drawing: session.drawing)
            // Revealing something here updates the players' copies, the same as the Reveal list does.
            let hiddenBefore = Set((map.drawing?.hiddenItems() ?? []).map(\.id))
            let hiddenNow = Set(session.drawing.hiddenItems().map(\.id))
            if case .dungeonMaster(let code) = owner, !map.sharedTo.isEmpty, !hiddenBefore.isSubset(of: hiddenNow) {
                let mapID = map.id
                Task { try? await model.resendMap(mapID, code: code) }
            }
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: The panel

    /// The tools, undo and redo: one row under the map, or a grid in the column beside it.
    @ViewBuilder
    private func toolBar(beside: Bool) -> some View {
        if beside {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 5), spacing: 4) {
                toolButtons
                undoButton
                redoButton
            }
        } else {
            HStack(spacing: 4) {
                toolButtons
                Divider().frame(height: 36)
                undoButton
                redoButton
            }
        }
    }

    private var toolButtons: some View {
        ForEach(Tool.allCases) { item in
            Button {
                commitName()
                tool = item
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: item.systemImage).font(.system(size: 18))
                    Text(item.label).font(.serif(.caption2)).lineLimit(1).minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(tool == item ? Theme.parchment : Theme.ink)
                .background(tool == item ? Theme.crimson : Color.clear, in: RoundedRectangle(cornerRadius: 8))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("mapBuilder.tool.\(item.rawValue)")
            .accessibilityAddTraits(tool == item ? .isSelected : [])
        }
    }

    private var undoButton: some View {
        Button("Undo", systemImage: "arrow.uturn.backward") {
            session.undo()
            select(selectedID.flatMap { session.drawing.asset(id: $0) }?.id)
        }
        .labelStyle(.iconOnly)
        .disabled(!session.canUndo)
        .frame(minWidth: 40, minHeight: 44)
        .accessibilityIdentifier("mapBuilder.undo")
    }

    private var redoButton: some View {
        Button("Redo", systemImage: "arrow.uturn.forward") { session.redo() }
            .labelStyle(.iconOnly)
            .disabled(!session.canRedo)
            .frame(minWidth: 40, minHeight: 44)
            .accessibilityIdentifier("mapBuilder.redo")
    }

    private func panel(beside: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            toolBar(beside: beside)

            Group {
                switch tool {
                case .map: mapPanel
                case .assets: assetsPanel
                case .draw: drawPanel
                case .terrain: terrainPanel
                case .hide: hidePanel
                case .erase:
                    Text("Rub over lines or assets to erase them. Undo brings them back.")
                        .font(.serif(.footnote)).foregroundStyle(Theme.inkSoft)
                case .select: selectPanel
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let errorMessage {
                Text(errorMessage).font(.serif(.footnote)).foregroundStyle(Theme.crimson)
                    .accessibilityIdentifier("mapBuilder.error")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Theme.card)
    }

    private var mapPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(MapBackground.allCases) { item in
                        Button {
                            background = item
                        } label: {
                            VStack(spacing: 2) {
                                MapBackgroundView(background: item)
                                    .frame(width: 56, height: 42)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                    .overlay(RoundedRectangle(cornerRadius: 6)
                                        .stroke(background == item ? Theme.crimson : Theme.rule, lineWidth: background == item ? 3 : 1))
                                Text(item.label).font(.serif(.caption2))
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("mapBuilder.background.\(item.rawValue)")
                    }
                }
            }
            if map.picture != nil {
                Text("This map uses your picture as its background. Remove the picture on the map page to use one of these.")
                    .font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(MapScalePreset.allCases) { preset in
                        Button(preset.label) { scaleMiles = preset.miles }
                            .buttonStyle(ParchmentButtonStyle(kind: MapScale.nearestPreset(scaleMiles) == preset ? .primary : .secondary))
                            .accessibilityIdentifier("mapBuilder.scale.\(preset.rawValue)")
                    }
                }
            }
            Slider(value: Binding(get: { MapScale.sliderPosition(forMiles: scaleMiles) },
                                  set: { scaleMiles = MapScale.miles(forSlider: $0) }), in: 0...1)
                .accessibilityLabel("Map scale")
                .accessibilityValue(MapScale.describe(scaleMiles))
                .accessibilityIdentifier("mapBuilder.scaleSlider")
            Text("\(MapScale.describe(scaleMiles)) · \(assetSet.label) assets")
                .font(.serifBold(.footnote))
                .accessibilityIdentifier("mapBuilder.scale")
            Text("Pinch the map to zoom in and slide it with two fingers. With this tool one finger slides it too.")
                .font(.serif(.caption)).foregroundStyle(Theme.inkSoft)
        }
    }

    private var assetsPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    trayButton(.label, title: "Label", identifier: "mapBuilder.asset.label") {
                        Text("Aa").font(.serifBold(.title3)).foregroundStyle(Theme.ink)
                    }
                    ForEach(MapAssetKind.offered(in: assetSet)) { kind in
                        trayButton(.builtIn(kind), title: kind.label, identifier: "mapBuilder.asset.\(kind.rawValue)") {
                            BuiltInAssetGlyph(kind: kind, style: choice == .builtIn(kind) ? style : 0)
                        }
                    }
                    ForEach(model.mapAssetShelf.offered(in: assetSet)) { asset in
                        trayButton(.custom(asset.id), title: asset.name, identifier: "mapBuilder.custom") {
                            if let image = UIImage(data: asset.picture) {
                                Image(uiImage: image).resizable().scaledToFit()
                            }
                        }
                        .contextMenu {
                            Button("Delete from your shelf", systemImage: "trash", role: .destructive) { deletingAsset = asset }
                        }
                    }
                    PhotosPicker(selection: $pickedPhoto, matching: .images, photoLibrary: .shared()) {
                        VStack(spacing: 2) {
                            Image(systemName: "square.and.arrow.down").font(.system(size: 22)).frame(width: 44, height: 44)
                            Text("Import").font(.serif(.caption2))
                        }
                        .frame(width: 64)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("mapBuilder.import")
                }
            }
            HStack {
                Picker("Size", selection: $itemSize) {
                    ForEach(MapItemSize.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                if case .builtIn(let kind)? = choice, kind.styleCount > 1 {
                    Picker("Style", selection: $style) {
                        ForEach(0..<kind.styleCount, id: \.self) { Text("Style \($0 + 1)").tag($0) }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("mapBuilder.style")
                }
            }
            if choice == .label {
                TextField("Label text, e.g. The Sea of Glass", text: $labelText)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("mapBuilder.labelText")
            } else if let id = selectedID, let asset = session.drawing.asset(id: id), !asset.isLabel {
                nameField(for: asset)
            } else {
                Text(choice == nil ? "Pick an asset, then tap the map to place it." : "Tap the map to place it.")
                    .font(.serif(.footnote)).foregroundStyle(Theme.inkSoft)
            }
        }
    }

    private func trayButton<Picture: View>(_ item: Choice, title: String, identifier: String,
                                           @ViewBuilder picture: () -> Picture) -> some View {
        Button {
            commitName()
            choice = item
            style = 0
            selectedID = nil
            errorMessage = nil
        } label: {
            VStack(spacing: 2) {
                picture()
                    .frame(width: 44, height: 44)
                    .padding(2)
                    .background(choice == item ? Theme.crimson.opacity(0.18) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(choice == item ? Theme.crimson : Color.clear, lineWidth: 2))
                Text(title).font(.serif(.caption2)).lineLimit(1)
            }
            .frame(width: 70)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityIdentifier(identifier)
        .accessibilityAddTraits(choice == item ? .isSelected : [])
    }

    private func nameField(for asset: MapPlacedAsset) -> some View {
        TextField(asset.isLabel ? "Label text" : "Name it (optional)", text: $nameDraft)
            .textFieldStyle(.roundedBorder)
            .submitLabel(.done)
            .onSubmit(commitName)
            .accessibilityIdentifier("mapBuilder.name")
    }

    private var drawPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ForEach(MapPen.offered(in: assetSet)) { item in
                    Button {
                        pen = item
                    } label: {
                        VStack(spacing: 4) {
                            Capsule()
                                .fill(MapPalette(dark: false).color(for: item))
                                .frame(width: 34, height: item == .street ? 6 : 4)
                            Text(item.label).font(.serif(.caption))
                        }
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(pen == item ? Theme.crimson.opacity(0.18) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(pen == item ? Theme.crimson : Theme.rule, lineWidth: pen == item ? 2 : 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("mapBuilder.pen.\(item.rawValue)")
                }
            }
            Picker("Line", selection: $penSize) {
                ForEach(MapPenSize.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            Text("Draw with your finger or Apple Pencil.").font(.serif(.footnote)).foregroundStyle(Theme.inkSoft)
        }
    }

    private var terrainPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(MapTerrain.paintable) { item in
                        Button {
                            ground = item
                        } label: {
                            VStack(spacing: 3) {
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(item == .open ? Color.clear : MapPalette.terrainColor(item))
                                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(Theme.rule, lineWidth: 1))
                                    .overlay { if item == .open { Image(systemName: "eraser").font(.caption) } }
                                    .frame(width: 40, height: 26)
                                Text(item == .open ? "Clear" : item.label).font(.serif(.caption2)).lineLimit(1)
                            }
                            .frame(width: 66, height: 52)
                            .background(ground == item ? Theme.crimson.opacity(0.18) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(ground == item ? Theme.crimson : Color.clear, lineWidth: 2))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("mapBuilder.terrain.\(item.label)")
                    }
                }
            }
            Picker("Brush", selection: $brush) {
                Text("Small brush").tag(0.015)
                Text("Medium").tag(0.03)
                Text("Large").tag(0.06)
            }
            .pickerStyle(.segmented)
            Text(groundHint).font(.serif(.footnote)).foregroundStyle(Theme.inkSoft)
        }
    }

    private var groundHint: String {
        if ground == .open { return "Paint to clear terrain back to open ground (75% speed)." }
        if ground == .lava { return "Lava can't be crossed on foot, only at a bridge." }
        guard let share = ground.speedShare else {
            return "Water can only be crossed at a bridge, or by ship between two docks. Rivers you draw and seas count as water too."
        }
        return "\(ground.label): \(Int((share * 100).rounded()))% of the party's speed. Mountain, forest, hill, swamp and desert assets set their ground too."
    }

    /// Tapping a hidden asset or line shows it again; tapping a shown one hides it.
    private func toggleHidden(near point: MapPoint) {
        guard let id = session.drawing.item(near: point, radius: viewport.mapReach(Self.pickReach)) else {
            errorMessage = "Tap an asset or line to hide it, or drag a box over an area."
            return
        }
        let hidden = session.drawing.asset(id: id)?.isHidden ?? session.drawing.strokes.first { $0.id == id }?.isHidden ?? false
        session.change { $0.setHidden(id, !hidden) }
        errorMessage = nil
    }

    private func commitAreaName() {
        guard let id = renamingAreaID else { return }
        let name = areaName
        if session.drawing.hiddenAreas.first(where: { $0.id == id })?.name != name.trimmingCharacters(in: .whitespacesAndNewlines) {
            session.change { $0.renameHiddenArea(id, to: name) }
        }
    }

    private var hidePanel: some View {
        let hidden = session.drawing.hiddenItems(shelf: model.mapAssetShelf)
        return VStack(alignment: .leading, spacing: 8) {
            Text("Drag a box to hide an area. Tap an asset or line to hide or show it. Players never see hidden parts.")
                .font(.serif(.footnote)).foregroundStyle(Theme.inkSoft)
            if let id = renamingAreaID, session.drawing.hiddenAreas.contains(where: { $0.id == id }) {
                TextField("Name this area (only you see it)", text: $areaName)
                    .textFieldStyle(.roundedBorder)
                    .submitLabel(.done)
                    .onSubmit(commitAreaName)
                    .onChange(of: tool) { commitAreaName() }
                    .accessibilityIdentifier("mapBuilder.hiddenAreaName")
            }
            if !hidden.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(hidden) { item in
                            Button {
                                commitAreaName()
                                session.change { $0.reveal(item.id) }
                                if item.id == renamingAreaID { renamingAreaID = nil }
                            } label: {
                                Label(item.title, systemImage: "eye")
                                    .font(.serif(.caption))
                                    .lineLimit(1)
                            }
                            .buttonStyle(.bordered)
                            .accessibilityLabel("Reveal \(item.title)")
                            .accessibilityIdentifier("mapBuilder.reveal")
                        }
                    }
                }
            }
        }
    }

    private var selectPanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let id = selectedID, let asset = session.drawing.asset(id: id) {
                nameField(for: asset)
                HStack {
                    Picker("Size", selection: Binding(get: { asset.size }, set: { size in
                        commitName()
                        try? session.change { try $0.edit(id, name: asset.name, size: size) }
                    })) {
                        ForEach(MapItemSize.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if case .builtIn(let kind, let current) = asset.source, kind.styleCount > 1 {
                        Picker("Style", selection: Binding(get: { current }, set: { newStyle in
                            commitName()
                            try? session.change { try $0.edit(id, name: asset.name, size: asset.size, style: newStyle) }
                        })) {
                            ForEach(0..<kind.styleCount, id: \.self) { Text("Style \($0 + 1)").tag($0) }
                        }
                        .pickerStyle(.menu)
                    }
                    Button(asset.isHidden ? "Show to players" : "Hide from players",
                           systemImage: asset.isHidden ? "eye.slash.fill" : "eye") {
                        session.change { $0.setHidden(id, !asset.isHidden) }
                    }
                    .labelStyle(.iconOnly)
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityIdentifier("mapBuilder.hidden")
                    Button("Delete", systemImage: "trash", role: .destructive) {
                        session.change { $0.removeItem(id) }
                        select(nil)
                    }
                    .labelStyle(.iconOnly)
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityIdentifier("mapBuilder.delete")
                }
            } else {
                Text("Tap an asset to rename it, change its size or delete it. Drag it to move it.")
                    .font(.serif(.footnote)).foregroundStyle(Theme.inkSoft)
            }
        }
    }

    // MARK: Imported assets

    private func load(_ item: PhotosPickerItem) {
        Task {
            defer { pickedPhoto = nil }
            guard let data = try? await item.loadTransferable(type: Data.self),
                  let prepared = MapAssetPicture.prepare(data: data) else {
                errorMessage = MapAssetError.pictureTooLarge.localizedDescription
                return
            }
            guard prepared.clearBackground else {
                errorMessage = MapAssetError.noClearBackground.localizedDescription
                return
            }
            errorMessage = nil
            pendingImport = PendingImport(prepared: prepared)
        }
    }

    private func deleteCustomAsset(_ asset: MapCustomAsset) {
        do {
            try model.deleteMapAsset(asset.id)
            session.change { $0.removeCustomAsset(asset.id) }
            if choice == .custom(asset.id) { choice = nil }
            select(selectedID.flatMap { session.drawing.asset(id: $0) }?.id)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// An imported picture waiting to be named, for `.sheet(item:)`.
private struct PendingImport: Identifiable {
    let id = UUID()
    let prepared: MapAssetPicture.Prepared
}

/// Names an imported asset and picks the scales it shows up at.
struct MapAssetImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    let prepared: MapAssetPicture.Prepared
    let save: (String, Set<MapAssetSet>) throws -> Void

    @State private var name = ""
    @State private var sets: Set<MapAssetSet> = Set(MapAssetSet.allCases)
    @State private var errorMessage: String?

    init(prepared: MapAssetPicture.Prepared, startingSet: MapAssetSet,
         save: @escaping (String, Set<MapAssetSet>) throws -> Void) {
        self.prepared = prepared
        self.save = save
    }

    var body: some View {
        NavigationStack {
            Form {
                ThemedSection {
                    if let image = UIImage(data: prepared.png) {
                        Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 140)
                            .frame(maxWidth: .infinity)
                    }
                    TextField("Name, e.g. Dragon roost", text: $name)
                        .accessibilityIdentifier("assetImport.name")
                }
                ThemedSection {
                    ForEach(MapAssetSet.allCases) { set in
                        Toggle(set.label, isOn: Binding(get: { sets.contains(set) }, set: { on in
                            if on { sets.insert(set) } else { sets.remove(set) }
                        }))
                    }
                } header: {
                    Text("Show it on")
                } footer: {
                    Text("It stays on your shelf for every map you make, until you delete it.")
                }
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(Theme.crimson).parchmentRow()
                }
            }
            .navigationTitle("New asset")
            .navigationBarTitleDisplayMode(.inline)
            .parchmentScreen()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", systemImage: "xmark") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        do {
                            try save(name, sets)
                            dismiss()
                        } catch {
                            errorMessage = error.localizedDescription
                        }
                    }
                    .accessibilityIdentifier("assetImport.save")
                }
            }
        }
    }
}
