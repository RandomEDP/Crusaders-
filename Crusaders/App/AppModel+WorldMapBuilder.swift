import Foundation
import CrusadersKit

/// The DM's map builder: saving what they built, and their shelf of imported assets (kept in their private
/// iCloud beside the DM library, one record per asset, shared by every map in every campaign they run).
extension AppModel {
    private var mapAssetStore: MapAssetStore? { dungeonMasterLibraryStore as? MapAssetStore }

    func reloadMapAssets() {
        guard let mapAssetStore else { return }
        do {
            mapAssetShelf = MapAssetShelf(assets: try mapAssetStore.loadMapAssets())
        } catch {
            dungeonMasterLibraryProblem = "Couldn't load your map assets: \(error.localizedDescription)"
        }
    }

    /// Saves the background, scale and drawing from the map builder in one go.
    func saveMapBuilder(owner: MapOwner, mapID: UUID, background: MapBackground?, scaleMiles: Double,
                        drawing: MapDrawing) throws {
        try updateMaps(of: owner) {
            try $0.saveBuilder(ofMap: mapID, background: background, scaleMiles: scaleMiles, drawing: drawing)
        }
    }

    /// Adds an imported picture to the DM's shelf. `picture` is a PNG already shrunk by `MapAssetPicture`.
    @discardableResult
    func importMapAsset(name: String, picture: Data, clearBackground: Bool, sets: Set<MapAssetSet>) throws -> MapCustomAsset {
        var shelf = mapAssetShelf
        let asset = try shelf.add(name: name, picture: picture, clearBackground: clearBackground, sets: sets)
        try mapAssetStore?.saveMapAsset(asset)
        mapAssetShelf = shelf
        return asset
    }

    func editMapAsset(_ id: UUID, name: String, sets: Set<MapAssetSet>) throws {
        var shelf = mapAssetShelf
        try shelf.edit(id, name: name, sets: sets)
        if let asset = shelf.asset(id: id) { try mapAssetStore?.saveMapAsset(asset) }
        mapAssetShelf = shelf
    }

    /// Deletes an imported asset from the shelf and takes it off every map of the DM's that uses it.
    func deleteMapAsset(_ id: UUID) throws {
        try mapAssetStore?.deleteMapAsset(id: id)
        mapAssetShelf.delete(id)
        for code in dungeonMasterLibraries.keys {
            let uses = dungeonMasterLibrary(code: code).maps.contains { map in
                map.drawing?.assets.contains { $0.source == .custom(id) } ?? false
            }
            if uses {
                try? updateDungeonMasterLibrary(code: code) { $0.changeMaps { $0.removeCustomAsset(id) } }
            }
        }
    }
}
