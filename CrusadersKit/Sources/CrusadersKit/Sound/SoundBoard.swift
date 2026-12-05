import Foundation

/// Picks which sounds play for a `SoundCue`.
///
/// Built-in sounds are named by what they're for (see scripts/sounds/catalog.py):
/// `spell-<name>`, `attack-<name>`, `ability-<name>` (optionally ending in a damage type, e.g.
/// `ability-breath-weapon-acid`), then fallbacks `damage-<type>`, `school-<school>`, `generic-<kind>`,
/// and `stinger-critical` / `stinger-fumble` layered on top. The most specific sound that exists wins,
/// so any character gets a fitting sound and the two table characters get their own.
public struct SoundBoard: Sendable {
    /// Every sound that can be played, by name.
    public var available: Set<String>
    /// The DM's own choices, by `SoundBoard.key(for:)`, e.g. "spell-fireball" → "custom-<id>". Win over built-ins.
    public var overrides: [String: String]
    /// A spell's school (e.g. "Evocation") by its SRD id, for spells without damage.
    public var schoolOfSpell: @Sendable (String) -> String?

    public init(available: Set<String>, overrides: [String: String] = [:],
                schoolOfSpell: @escaping @Sendable (String) -> String? = { _ in nil }) {
        self.available = available
        self.overrides = overrides
        self.schoolOfSpell = schoolOfSpell
    }

    /// A board whose spell schools come from the SRD rules.
    public static func standard(available: Set<String>, overrides: [String: String] = [:],
                                rules: RulesCatalog = .srd) -> SoundBoard {
        let schools = Dictionary(rules.spells.map { ($0.id, $0.school) }, uniquingKeysWith: { first, _ in first })
        return SoundBoard(available: available, overrides: overrides, schoolOfSpell: { schools[$0] })
    }

    /// The sounds to play together: the main sound, then a stinger for a critical hit or a natural 1.
    public func sounds(for cue: SoundCue) -> [String] {
        var result: [String] = []
        if let main = mainSound(for: cue) { result.append(main) }
        switch cue.outcome {
        case .critical where available.contains("stinger-critical"): result.append("stinger-critical")
        case .fumble where available.contains("stinger-fumble"): result.append("stinger-fumble")
        default: break
        }
        return result
    }

    /// The best sound for the cue, ignoring stingers.
    public func mainSound(for cue: SoundCue) -> String? {
        if let chosen = overrides[Self.key(for: cue)] { return chosen }
        return candidates(for: cue).first(where: available.contains)
    }

    /// Every name tried for the cue, most specific first.
    public func candidates(for cue: SoundCue) -> [String] {
        let slug = Self.slug(cue.name)
        let type = cue.damageType.map(\.rawValue)
        var names: [String] = []
        let own = "\(cue.action.rawValue)-\(slug)"
        if let type { names.append("\(own)-\(type)") }
        names.append(own)
        // Imported sheets list attack cantrips (Ray of Frost) as attacks: use the spell's sound.
        if cue.action == .attack { names.append("spell-\(slug)") }
        if cue.isHealing { names.append("generic-healing") }
        if let type { names.append("damage-\(type)") }
        if let standIn = cue.damageType?.soundStandIn { names.append("damage-\(standIn.rawValue)") }
        if cue.action == .spell, let school = schoolOfSpell(slug) {
            names.append("school-\(Self.slug(school))")
        }
        names.append("generic-\(cue.action.rawValue)")
        return names
    }

    /// The key a DM override is stored under, e.g. "spell-ray-of-frost".
    public static func key(for cue: SoundCue) -> String {
        "\(cue.action.rawValue)-\(slug(cue.name))"
    }

    /// "Dragon's Breath" → "dragons-breath", the same as SRD spell ids.
    public static func slug(_ name: String) -> String {
        let cleaned = name.lowercased()
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: "’", with: "")
        var slug = ""
        var lastWasDash = true
        for character in cleaned {
            if character.isLetter || character.isNumber, character.isASCII {
                slug.append(character)
                lastWasDash = false
            } else if !lastWasDash {
                slug.append("-")
                lastWasDash = true
            }
        }
        while slug.hasSuffix("-") { slug.removeLast() }
        return slug
    }
}

/// Finds the rolls that are new since the table's sound hub started, so each plays once.
/// Messages already in the chat when it starts are never played.
public struct TableSoundWatcher: Sendable {
    /// At most this many sounds start from one check, so a burst of rolls doesn't turn into noise.
    public static let maximumPerCheck = 3
    /// Rolls older than this when they arrive are skipped (a phone catching up after being offline).
    public static let staleAfter: TimeInterval = 120

    private var seen: Set<UUID> = []
    private var hasBaseline = false

    public init() {}

    /// The cues to play from the latest party chat messages, marking them as heard.
    public mutating func newCues(in messages: [ChatMessage], now: Date = Date()) -> [SoundCue] {
        defer { hasBaseline = true }
        var cues: [SoundCue] = []
        for message in messages where !seen.contains(message.id) {
            seen.insert(message.id)
            guard hasBaseline, !message.isNarration, message.channel == .party,
                  now.timeIntervalSince(message.sentAt) < Self.staleAfter,
                  let cue = SoundCue(chatText: message.text) else { continue }
            cues.append(cue)
        }
        return Array(cues.suffix(Self.maximumPerCheck))
    }
}
