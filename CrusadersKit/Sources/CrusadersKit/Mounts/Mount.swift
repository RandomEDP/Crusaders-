import Foundation

// Mounts: the DM gives a character (or the whole party) a creature from the Library to ride, e.g. a Riding Horse
// called "Bramble". It keeps its own hit points between fights, carries saddlebags, and follows the 5e mounted
// combat rules (SRD 5.1, "Mounted Combat"):
// - Mounting or dismounting costs half your speed, once per move.
// - The mount must be at least one size larger than its rider.
// - A controlled mount can only Dash, Disengage or Dodge; an independent one acts as it likes.
// - House rule (Spino): every mount always rolls and keeps its own initiative, even a controlled one.
// - If the mount is knocked prone or drops to 0 hit points, the rider falls off and lands prone.
// Everything is saved as combat events (see CampaignManager+Mounts.swift), so iCloud needs no new record type.

/// A creature the DM gave to a character, or to the whole party, to ride. It keeps a copy of the numbers play
/// needs, so it still works if the Library creature is later edited or removed.
public struct Mount: Identifiable, Codable, Hashable, Sendable {
    public let id: UUID
    /// What the party calls it, e.g. "Bramble".
    public var name: String
    /// The Library creature, e.g. "riding-horse".
    public var creatureID: String
    /// e.g. "Riding Horse"
    public var creatureName: String
    public var size: CreatureSize
    public var armorClass: Int
    public var maxHitPoints: Int
    /// e.g. "60 ft." or "40 ft., fly 80 ft."
    public var speed: String
    /// Its Strength score, for carrying capacity.
    public var strength: Int
    public var initiativeBonus: Int
    /// Its stat block has Beast of Burden (e.g. a Mule): it counts as one size larger for what it can carry.
    public var isBeastOfBurden: Bool
    /// The player the DM handed control to: they ride it and roll its attacks. Nil: the DM controls it.
    public var controllerID: String?
    /// Its levels and XP milestones, from its creature in the Library.
    public var progression: MountProgression
    /// Anything the DM wants the party to know, e.g. "Spooks at loud noises".
    public var notes: String
    public var createdAt: Date

    public init(id: UUID = UUID(), name: String, creatureID: String, creatureName: String, size: CreatureSize,
                armorClass: Int, maxHitPoints: Int, speed: String, strength: Int, initiativeBonus: Int,
                isBeastOfBurden: Bool = false, controllerID: String? = nil, progression: MountProgression = .default,
                notes: String = "", createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.creatureID = creatureID
        self.creatureName = creatureName
        self.size = size
        self.armorClass = armorClass
        self.maxHitPoints = max(1, maxHitPoints)
        self.speed = speed
        self.strength = strength
        self.initiativeBonus = initiativeBonus
        self.isBeastOfBurden = isBeastOfBurden
        self.controllerID = controllerID
        self.progression = progression
        self.notes = notes
        self.createdAt = createdAt
    }

    /// A mount made from a Library creature. With no name it's called after the creature. It levels up as the
    /// creature's mount settings say (a creature that isn't set up as a mount gets `MountProgression.default`).
    public init(_ creature: Creature, name: String? = nil, controllerID: String? = nil, id: UUID = UUID(),
                createdAt: Date = Date()) {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.init(id: id, name: trimmed.isEmpty ? creature.name : trimmed, creatureID: creature.id,
                  creatureName: creature.name, size: creature.size, armorClass: creature.armorClass,
                  maxHitPoints: creature.hitPoints, speed: creature.speed, strength: creature.abilities.str,
                  initiativeBonus: creature.initiativeBonus,
                  isBeastOfBurden: creature.traits.contains { $0.name.localizedCaseInsensitiveContains("beast of burden") },
                  controllerID: controllerID, progression: creature.mount ?? .default, createdAt: createdAt)
    }


    /// Whether this player controls it: rides it and rolls its attacks. The DM controls it until handing it over.
    public func isUsable(by playerID: String) -> Bool {
        controllerID == playerID
    }

    /// The copy of it a fight uses, so it gets the same drop-down as the encounter's creatures.
    public var battleCreature: BattleCreature {
        BattleCreature(id: id, creatureID: creatureID, creatureName: creatureName, name: name,
                       armorClass: armorClass, maxHitPoints: maxHitPoints, initiativeBonus: initiativeBonus)
    }

    // MARK: Carrying (SRD 5.1, "Lifting and Carrying")

    /// How much it can carry, in pounds: Strength × 15, doubled for each size above Medium (halved for Tiny).
    /// A beast of burden counts as one size larger.
    public var carryingCapacity: Int {
        let base = strength * 15
        let sizes = CreatureSize.allCases
        let index = sizes.firstIndex(of: size).map { min(sizes.count - 1, $0 + (isBeastOfBurden ? 1 : 0)) } ?? 2
        switch sizes[index] {
        case .tiny: return base / 2
        case .small, .medium: return base
        case .large: return base * 2
        case .huge: return base * 4
        case .gargantuan: return base * 8
        }
    }

    /// What it can push, drag or lift: twice its carrying capacity.
    public var pushDragLift: Int { carryingCapacity * 2 }

    /// What it can pull in a cart or sled, the vehicle included: five times its carrying capacity.
    public var pullingCapacity: Int { carryingCapacity * 5 }

    // MARK: Riding rules

    /// The 5e rule that the mount must be at least one size larger than its rider, for the riding screen.
    /// Nil when any Small or Medium rider fits (a Large mount or bigger).
    public var sizeWarning: String? {
        switch size {
        case .tiny, .small: return "\(name) is too small to ride: a mount must be at least one size larger than its rider."
        case .medium: return "Only a Small rider (e.g. a halfling or gnome) can ride a Medium mount like \(name)."
        case .large, .huge, .gargantuan: return nil
        }
    }

    /// The first number in its speed, e.g. 60 for "60 ft." Nil when there's none.
    public var walkingSpeed: Int? {
        let digits = speed.drop { !$0.isNumber }.prefix { $0.isNumber }
        return Int(digits)
    }
}

/// How a rider controls their mount (5e mounted combat).
public enum MountControl: String, Codable, CaseIterable, Hashable, Identifiable, Sendable {
    /// Acts on the rider's initiative; moves as the rider directs and can only Dash, Disengage or Dodge.
    /// Trained horses, ponies and other mounts that accept a rider.
    case controlled
    /// Keeps its own initiative and acts as it likes, attacking too. Intelligent mounts, or ones that won't be steered.
    case independent

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .controlled: return "Controlled"
        case .independent: return "Independent"
        }
    }

    /// What the rule means at the table.
    public var rule: String {
        switch self {
        case .controlled:
            return "It moves where you direct it. Its only actions are Dash, Disengage and Dodge."
        case .independent:
            return "It acts as it likes on its turn, including attacking."
        }
    }

    /// The actions a controlled mount can take.
    public static let controlledActions = ["Dash", "Disengage", "Dodge"]
}

/// Items going into (`delta` > 0) or coming out of (`delta` < 0) a mount's saddlebags. When they come from or go to
/// a character's inventory, `playerID` is that player; taking items out goes with an inventory change whose id is
/// `inventoryChangeID`, which the rules then allow even though a player wrote it (see `Campaign.allows`).
public struct SaddlebagChange: Codable, Hashable, Sendable {
    public var mountID: UUID
    public var itemID: String
    public var itemName: String
    public var delta: Int
    /// The character the items came from or went to. Nil when the DM put them in or took them out directly.
    public var playerID: String?
    /// The inventory change that gave a character the items taken out.
    public var inventoryChangeID: UUID?

    public init(mountID: UUID, itemID: String, itemName: String, delta: Int, playerID: String? = nil,
                inventoryChangeID: UUID? = nil) {
        self.mountID = mountID
        self.itemID = itemID
        self.itemName = itemName
        self.delta = delta
        self.playerID = playerID
        self.inventoryChangeID = inventoryChangeID
    }
}

/// A mount as it is now: hit points, who's riding it and how, and what's in its saddlebags.
public struct MountState: Identifiable, Hashable, Sendable {
    public var mount: Mount
    public var hitPoints: Int
    /// The player whose character is in the saddle.
    public var riderID: String?
    public var control: MountControl
    /// Set when it dropped to 0 hit points with someone riding it: they fell off and landed prone.
    public var thrownRiderID: String?
    public var saddlebags: [InventoryEntry]
    /// XP the DM gave it.
    public var experience: Int
    /// Uses of its limited traits and actions spent since its rests.
    public var uses: FeatureUses

    public var id: UUID { mount.id }
    public var isDown: Bool { hitPoints <= 0 }
    public var isRidden: Bool { riderID != nil }

    public init(mount: Mount, hitPoints: Int? = nil, riderID: String? = nil, control: MountControl = .controlled,
                thrownRiderID: String? = nil, saddlebags: [InventoryEntry] = [], experience: Int = 0,
                uses: FeatureUses = .none) {
        self.mount = mount
        self.hitPoints = hitPoints ?? mount.maxHitPoints
        self.riderID = riderID
        self.control = control
        self.thrownRiderID = thrownRiderID
        self.saddlebags = saddlebags
        self.experience = experience
        self.uses = uses
    }

    /// Its level and XP gauge.
    public var progress: MountLevelProgress { mount.progression.progress(experience: experience) }
    public var level: Int { progress.level }

    /// e.g. "13 / 13 HP"
    public var hitPointsText: String { "\(max(0, hitPoints)) / \(mount.maxHitPoints) HP" }

    /// What's in its saddlebags, each item called by its current name in `catalog` (the Library plus the campaign's
    /// own items), so renaming an item renames it here too. Items no longer in the catalog keep the name they went in with.
    public func saddlebags(namedFrom catalog: ItemCatalog) -> [InventoryEntry] {
        saddlebags.map { entry in
            var entry = entry
            if let item = catalog.item(id: entry.itemID) { entry.name = item.inventoryName }
            return entry
        }
    }

    /// How much its saddlebags weigh, in pounds, from the items' weights in `catalog`. Items with no weight count as 0.
    public func load(catalog: ItemCatalog) -> Double {
        saddlebags.reduce(0) { total, entry in
            total + (catalog.item(id: entry.itemID)?.weight ?? 0) * Double(entry.quantity)
        }
    }
}

/// An item a player took out of a mount's saddlebags, which their inventory may then gain.
struct SaddlebagTransfer: Hashable, Sendable {
    var playerID: String
    var authorID: String
    var itemID: String
    var quantity: Int
}

public enum MountError: Error, Equatable, Sendable {
    /// Only the DM gives, changes and takes away mounts, and changes their hit points.
    case onlyDungeonMaster
    case mountNotFound
    /// The DM hasn't given the user control of it.
    case notYourMount
    /// Someone else is riding it.
    case alreadyRidden
    case notRiding
    /// It's at 0 hit points.
    case mountIsDown
    case emptyName
    case invalidAmount
    case itemNotInSaddlebags
    case itemNotInInventory
    /// A mount levels up to at most 20, with an XP milestone above the last for each level.
    case invalidProgression
    /// That trait or action has no limited uses to count.
    case noUseLimit
    /// Every use of it is spent until a rest gives some back.
    case noUsesLeft(name: String)
}

extension MountError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .onlyDungeonMaster: return "Only the Dungeon Master can do that."
        case .mountNotFound: return "That mount is no longer with the party."
        case .notYourMount: return "The Dungeon Master controls that mount. Ask them to give you control."
        case .alreadyRidden: return "Someone else is riding it."
        case .notRiding: return "Nobody is riding it."
        case .mountIsDown: return "It's at 0 hit points and can't be ridden until it's healed."
        case .emptyName: return "Give it a name."
        case .invalidAmount: return "Enter an amount of 1 or more."
        case .itemNotInSaddlebags: return "That item isn't in the saddlebags."
        case .itemNotInInventory: return "That item isn't in the character's inventory."
        case .invalidProgression: return "Each level needs more XP than the one before it, and the max level is 1 to 20."
        case .noUseLimit: return "That has no limited uses to count."
        case .noUsesLeft(let name): return "\(name.isEmpty ? "That" : name) has no uses left. A rest may bring some back."
        }
    }
}

// MARK: - Working mounts out from the combat log

extension Campaign {
    /// Whether an event is about mounts.
    static func isMount(_ kind: CombatEvent.Kind) -> Bool {
        switch kind {
        case .mountSaved, .mountReleased, .mountHitPoints, .mounted, .dismounted, .saddlebagChanged,
             .mountInitiativeRolled, .mountExperience, .mountFeatureUsed:
            return true
        default:
            return false
        }
    }

    /// The party's mounts as they are now, oldest first.
    public var mounts: [MountState] { mountReplay().mounts }

    public func mount(id: UUID) -> MountState? {
        mounts.first { $0.id == id }
    }

    /// The mount a player's character is riding, if any.
    public func mount(riddenBy playerID: String) -> MountState? {
        mounts.first { $0.riderID == playerID }
    }

    /// The mounts a player controls.
    public func mounts(usableBy playerID: String) -> [MountState] {
        mounts.filter { $0.mount.isUsable(by: playerID) }
    }

    /// Items players took out of saddlebags, by the id of the inventory change that gives them the items.
    var saddlebagTransfers: [UUID: SaddlebagTransfer] { mountReplay().transfers }

    /// Replays the combat log's mount events. Events the rules don't allow are skipped.
    func mountReplay() -> (mounts: [MountState], transfers: [UUID: SaddlebagTransfer]) {
        var states: [UUID: MountState] = [:]
        var order: [UUID] = []
        var transfers: [UUID: SaddlebagTransfer] = [:]
        for event in combatEvents where allows(event) {
            let byDM = event.authorID == dungeonMaster.id
            switch event.kind {
            case .mountSaved(let mount):
                if var state = states[mount.id] {
                    state.mount = mount
                    state.hitPoints = min(state.hitPoints, mount.maxHitPoints)
                    states[mount.id] = state
                } else {
                    states[mount.id] = MountState(mount: mount)
                    order.append(mount.id)
                }
            case .mountReleased(let id):
                states[id] = nil
                order.removeAll { $0 == id }
            case .mountHitPoints(let id, let change):
                guard var state = states[id] else { break }
                state.hitPoints = min(state.mount.maxHitPoints, max(0, state.hitPoints + change))
                if state.isDown, let rider = state.riderID {
                    state.thrownRiderID = rider
                    state.riderID = nil
                }
                states[id] = state
            case .mounted(let id, let control):
                let rider = event.playerID
                guard var state = states[id], !state.isDown, !rider.isEmpty,
                      byDM || state.mount.isUsable(by: rider),
                      byDM || state.riderID == nil || state.riderID == rider else { break }
                // Getting on one mount means getting off any other.
                for other in order where other != id && states[other]?.riderID == rider { states[other]?.riderID = nil }
                state.riderID = rider
                state.control = control
                state.thrownRiderID = nil
                states[id] = state
            case .dismounted(let id):
                guard var state = states[id], let rider = state.riderID, byDM || rider == event.playerID else { break }
                state.riderID = nil
                states[id] = state
            case .longRest:
                // Mounts rest with the party: its controller's long rest (anyone's, while the DM controls it) heals it fully.
                for id in order {
                    guard let state = states[id],
                          state.mount.controllerID == nil || state.mount.controllerID == event.playerID else { continue }
                    states[id]?.hitPoints = state.mount.maxHitPoints
                    states[id]?.uses.rest(.longRest)
                }
            case .creaturesRested(let rest, let holderID):
                // The DM rests every mount (or one); a player only the ones the DM handed them. A long rest heals too.
                for id in order where holderID == nil || holderID == id.uuidString {
                    guard let state = states[id], byDM || state.mount.isUsable(by: event.playerID) else { continue }
                    if rest == .longRest { states[id]?.hitPoints = state.mount.maxHitPoints }
                    states[id]?.uses.rest(rest)
                }
            case .mountFeatureUsed(let id, let name, let count):
                // The DM spends or gives back uses; a player only spends them, on a mount the DM handed them.
                guard var state = states[id], count != 0 else { break }
                guard byDM || (count > 0 && state.mount.isUsable(by: event.playerID)) else { break }
                state.uses.spend(name, count: count)
                states[id] = state
            case .mountExperience(let id, let amount):
                guard var state = states[id] else { break }
                state.experience = max(0, state.experience + amount)
                states[id] = state
            case .saddlebagChanged(let change):
                // The saddlebags are the whole party's.
                guard var state = states[change.mountID], change.delta != 0 else { break }
                guard byDM || player(id: event.playerID) != nil else { break }
                if change.delta > 0 {
                    if let index = state.saddlebags.firstIndex(where: { $0.itemID == change.itemID }) {
                        state.saddlebags[index].quantity += change.delta
                    } else {
                        state.saddlebags.append(InventoryEntry(itemID: change.itemID, name: change.itemName,
                                                               quantity: change.delta))
                    }
                } else {
                    guard let index = state.saddlebags.firstIndex(where: { $0.itemID == change.itemID }),
                          state.saddlebags[index].quantity >= -change.delta else { break }
                    state.saddlebags[index].quantity += change.delta
                    if state.saddlebags[index].quantity == 0 { state.saddlebags.remove(at: index) }
                    if let playerID = change.playerID, let inventoryID = change.inventoryChangeID,
                       byDM || playerID == event.playerID {
                        transfers[inventoryID] = SaddlebagTransfer(playerID: playerID, authorID: event.authorID,
                                                                   itemID: change.itemID, quantity: -change.delta)
                    }
                }
                states[change.mountID] = state
            default:
                break
            }
        }
        // A rider who left the campaign is no longer in the saddle, and a mount whose controller left goes back
        // to the DM (so the DM can still edit it or hand it to someone else). If they rejoin, it's theirs again.
        for id in order {
            if let rider = states[id]?.riderID, player(id: rider) == nil { states[id]?.riderID = nil }
            if let controller = states[id]?.mount.controllerID, player(id: controller) == nil {
                states[id]?.mount.controllerID = nil
            }
        }
        return (order.compactMap { states[$0] }, transfers)
    }
}
