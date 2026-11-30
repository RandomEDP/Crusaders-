import Foundation
import HomeKit
import Observation
import CrusadersKit

/// A light in the DM's Home app.
struct HomeLight: Identifiable, Hashable {
    let id: String
    let name: String
    let room: String
    let canDim: Bool
    let hasColour: Bool
}

/// A scene from the DM's Home app, e.g. "Movie night".
struct HomeScene: Identifiable, Hashable {
    let id: String
    let name: String
}

/// The DM's HomeKit lights and scenes. The app uses `HomeKitLights`; tests and the simulator use `PreviewHomeLights`.
@MainActor
protocol HomeLightsService: AnyObject {
    /// Nil while HomeKit is still loading or the DM hasn't allowed access; then `problem` says why.
    var homeName: String? { get }
    var lights: [HomeLight] { get }
    var scenes: [HomeScene] { get }
    var problem: String? { get }
    /// Asks for access (the first time) and loads the home.
    func start()
    func runScene(id: String) async throws
    func apply(_ mood: LightMood, to lightIDs: [String]) async throws
}

/// Talks to HomeKit: the primary home's lights and scenes.
@MainActor
@Observable
final class HomeKitLights: NSObject, HomeLightsService, HMHomeManagerDelegate {
    private(set) var homeName: String?
    private(set) var lights: [HomeLight] = []
    private(set) var scenes: [HomeScene] = []
    private(set) var problem: String?
    @ObservationIgnored private var manager: HMHomeManager?

    func start() {
        guard manager == nil else { return }
        // Creating the manager shows the "Allow Crusaders to access your Home data?" prompt the first time.
        let manager = HMHomeManager()
        manager.delegate = self
        self.manager = manager
        problem = "Loading your Home…"
    }

    nonisolated func homeManagerDidUpdateHomes(_ manager: HMHomeManager) {
        Task { @MainActor in self.reload() }
    }

    nonisolated func homeManager(_ manager: HMHomeManager, didUpdate status: HMHomeManagerAuthorizationStatus) {
        Task { @MainActor in self.reload() }
    }

    private var home: HMHome? {
        guard let manager else { return nil }
        return manager.homes.first { $0.isPrimary } ?? manager.homes.first
    }

    private func reload() {
        guard let manager else { return }
        if !manager.authorizationStatus.contains(.authorized), manager.authorizationStatus.contains(.determined) {
            problem = "Crusaders isn't allowed to use your Home. Turn it on in Settings > Privacy & Security > HomeKit."
            return
        }
        guard let home else {
            problem = manager.authorizationStatus.contains(.determined)
                ? "No home found. Set up your lights in Apple's Home app first." : "Loading your Home…"
            return
        }
        homeName = home.name
        lights = home.accessories.flatMap { accessory in
            accessory.services.filter { $0.serviceType == HMServiceTypeLightbulb }.map { service in
                let types = Set(service.characteristics.map(\.characteristicType))
                let name = service.name.isEmpty ? accessory.name : service.name
                return HomeLight(id: service.uniqueIdentifier.uuidString, name: name, room: accessory.room?.name ?? "",
                                 canDim: types.contains(HMCharacteristicTypeBrightness),
                                 hasColour: types.contains(HMCharacteristicTypeHue))
            }
        }
        .sorted { ($0.room, $0.name) < ($1.room, $1.name) }
        scenes = home.actionSets.map { HomeScene(id: $0.uniqueIdentifier.uuidString, name: $0.name) }
            .sorted { $0.name < $1.name }
        problem = nil
    }

    func runScene(id: String) async throws {
        guard let home, let set = home.actionSets.first(where: { $0.uniqueIdentifier.uuidString == id }) else {
            throw HomeLightsError.sceneMissing
        }
        try await home.executeActionSet(set)
    }

    func apply(_ mood: LightMood, to lightIDs: [String]) async throws {
        guard let home else { throw HomeLightsError.noHome }
        let wanted = Set(lightIDs)
        let services = home.accessories.flatMap(\.services).filter { wanted.contains($0.uniqueIdentifier.uuidString) }
        var failures = 0
        for service in services {
            func write(_ type: String, _ value: Any) async {
                guard let characteristic = service.characteristics.first(where: { $0.characteristicType == type }) else { return }
                do { try await characteristic.writeValue(value) } catch { failures += 1 }
            }
            if mood.isOff {
                await write(HMCharacteristicTypePowerState, false)
                continue
            }
            await write(HMCharacteristicTypePowerState, true)
            await write(HMCharacteristicTypeHue, mood.hue)
            await write(HMCharacteristicTypeSaturation, mood.saturation)
            await write(HMCharacteristicTypeBrightness, Int(mood.brightness.rounded()))
        }
        if failures > 0 { throw HomeLightsError.someLightsDidNotAnswer }
    }
}

enum HomeLightsError: LocalizedError {
    case noHome, sceneMissing, someLightsDidNotAnswer

    var errorDescription: String? {
        switch self {
        case .noHome: return "Your Home isn't loaded yet."
        case .sceneMissing: return "That Home scene is gone. Pick another in the cut scene."
        case .someLightsDidNotAnswer: return "Some lights didn't answer. Check they're on and reachable in the Home app."
        }
    }
}

/// Lights for tests, previews and builds without HomeKit: remembers what it was asked to do.
@MainActor
@Observable
final class PreviewHomeLights: HomeLightsService {
    var homeName: String? = "Game room"
    var lights: [HomeLight] = [
        HomeLight(id: "lamp", name: "Table lamp", room: "Game room", canDim: true, hasColour: true),
        HomeLight(id: "strip", name: "Light strip", room: "Game room", canDim: true, hasColour: true)
    ]
    var scenes: [HomeScene] = [HomeScene(id: "movie", name: "Movie night")]
    var problem: String?
    private(set) var ranScenes: [String] = []
    private(set) var applied: [(LightMood, [String])] = []

    func start() {}

    func runScene(id: String) async throws {
        guard scenes.contains(where: { $0.id == id }) else { throw HomeLightsError.sceneMissing }
        ranScenes.append(id)
    }

    func apply(_ mood: LightMood, to lightIDs: [String]) async throws {
        applied.append((mood, lightIDs))
    }
}

/// Used until HomeKit is switched on for the app (the HomeKit capability on the App ID, which Ethan turns on, and
/// `HOMEKIT_ENABLED` in project.yml). Touching HomeKit without it would crash the app.
@MainActor
@Observable
final class UnavailableHomeLights: HomeLightsService {
    let homeName: String? = nil
    let lights: [HomeLight] = []
    let scenes: [HomeScene] = []
    let problem: String? = "Home lights aren't switched on for Crusaders yet. Cut scenes still change the music; lights will join in after the next update."

    func start() {}
    func runScene(id: String) async throws { throw HomeLightsError.noHome }
    func apply(_ mood: LightMood, to lightIDs: [String]) async throws { throw HomeLightsError.noHome }
}

enum HomeLightsFactory {
    /// HomeKit when the build has it switched on (Info.plist `CrusadersHomeKitEnabled`), never in tests.
    @MainActor
    static func makeDefault(bundle: Bundle = .main) -> HomeLightsService {
        let enabled = (bundle.object(forInfoDictionaryKey: "CrusadersHomeKitEnabled") as? String).map { $0 == "YES" } ?? false
        let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || ProcessInfo.processInfo.arguments.contains("-previewHomeLights")
        if isTesting { return PreviewHomeLights() }
        return enabled ? HomeKitLights() : UnavailableHomeLights()
    }
}
