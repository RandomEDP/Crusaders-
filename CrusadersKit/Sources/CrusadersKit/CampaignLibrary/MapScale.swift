import Foundation

/// Which built-in assets a map offers, picked by its scale: a continent map has no blacksmiths and a village
/// map has no mountain ranges.
public enum MapAssetSet: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case world
    case kingdom
    case town

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .world: return "World and continent"
        case .kingdom: return "Kingdom and region"
        case .town: return "Town and village"
        }
    }
}

/// The scale buttons above the slider. Tapping one sets the map to that many miles across.
public enum MapScalePreset: String, CaseIterable, Hashable, Sendable, Identifiable {
    case village
    case town
    case region
    case kingdom
    case continent
    case world

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .village: return "Village"
        case .town: return "Town"
        case .region: return "Region"
        case .kingdom: return "Kingdom"
        case .continent: return "Continent"
        case .world: return "World"
        }
    }

    /// How many miles the map is across, left to right.
    public var miles: Double {
        switch self {
        case .village: return 1
        case .town: return 5
        case .region: return 50
        case .kingdom: return 300
        case .continent: return 2_000
        case .world: return 8_000
        }
    }

    public var assetSet: MapAssetSet {
        switch self {
        case .village, .town: return .town
        case .region, .kingdom: return .kingdom
        case .continent, .world: return .world
        }
    }
}

/// How far a map reaches, in miles across. Set with the preset buttons or the slider.
public enum MapScale {
    public static let minimumMiles = MapScalePreset.village.miles
    public static let maximumMiles = MapScalePreset.world.miles
    /// What a new map starts at.
    public static let defaultMiles = MapScalePreset.kingdom.miles

    /// Keeps a scale between a village and the whole world.
    public static func clamp(_ miles: Double) -> Double {
        guard miles.isFinite else { return defaultMiles }
        return min(maximumMiles, max(minimumMiles, miles))
    }

    /// The slider moves in proportion (each step multiplies the miles), so the presets sit evenly along it.
    /// 0 is a village, 1 the whole world.
    public static func miles(forSlider position: Double) -> Double {
        let t = position.isFinite ? min(1, max(0, position)) : 0
        return clamp(minimumMiles * pow(maximumMiles / minimumMiles, t))
    }

    public static func sliderPosition(forMiles miles: Double) -> Double {
        log(clamp(miles) / minimumMiles) / log(maximumMiles / minimumMiles)
    }

    /// The preset closest to a scale, in proportion (so 20 miles is nearer Town than Region).
    public static func nearestPreset(_ miles: Double) -> MapScalePreset {
        let value = log(clamp(miles))
        return MapScalePreset.allCases.min { abs(log($0.miles) - value) < abs(log($1.miles) - value) } ?? .kingdom
    }

    public static func assetSet(forMiles miles: Double) -> MapAssetSet {
        nearestPreset(miles).assetSet
    }

    /// "300 miles across", "2.5 miles across".
    public static func describe(_ miles: Double) -> String {
        "\(MapDistance.format(miles)) across"
    }
}

/// Distances measured on a map.
public enum MapDistance {
    /// Miles between two points of a map `miles` across. `aspect` is the map's width divided by its height,
    /// because points are shares of the width (x) and of the height (y).
    public static func miles(from a: MapPoint, to b: MapPoint, mapMiles: Double, aspect: Double) -> Double {
        let ratio = aspect.isFinite && aspect > 0 ? aspect : 1
        let dx = b.x - a.x
        let dy = (b.y - a.y) / ratio
        return (dx * dx + dy * dy).squareRoot() * MapScale.clamp(mapMiles)
    }

    /// "1 mile", "0.4 miles", "12.5 miles", "1,240 miles".
    public static func format(_ miles: Double) -> String {
        let value = max(0, miles)
        let text: String
        if value < 10 {
            let rounded = (value * 10).rounded() / 10
            text = rounded == rounded.rounded() ? String(Int(rounded)) : String(format: "%.1f", rounded)
        } else {
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            formatter.maximumFractionDigits = 0
            formatter.locale = Locale(identifier: "en_US")
            text = formatter.string(from: NSNumber(value: value.rounded())) ?? String(Int(value.rounded()))
        }
        return text == "1" ? "1 mile" : "\(text) miles"
    }
}

/// How long a journey takes, with 12 hours of travel a day (Spino's table rule: the rest of the day is rest).
public struct TravelTime: Hashable, Sendable {
    public static let travelHoursPerDay = 12

    /// Travel hours in all, rounded to the nearest hour.
    public let totalHours: Int

    public init(totalHours: Int) {
        self.totalHours = max(0, totalHours)
    }

    /// Hours of travel for a distance at a speed in miles per hour. Nil without a usable speed.
    public init?(miles: Double, mph: Double) {
        guard mph.isFinite, mph > 0, miles.isFinite, miles >= 0 else { return nil }
        self.init(totalHours: Int((miles / mph).rounded()))
    }

    /// Full travel days, and hours on the last day.
    public var days: Int { totalHours / Self.travelHoursPerDay }
    public var hours: Int { totalHours % Self.travelHoursPerDay }

    /// "3 days 4 hours", "1 day", "7 hours", "Under an hour".
    public var description: String {
        if totalHours == 0 { return "Under an hour" }
        var parts: [String] = []
        if days > 0 { parts.append(days == 1 ? "1 day" : "\(days) days") }
        if hours > 0 { parts.append(hours == 1 ? "1 hour" : "\(hours) hours") }
        return parts.joined(separator: " ")
    }

    /// Reads a speed typed in the speed box ("3", "4.5", " 30 mph"). Nil if it isn't a positive number.
    public static func speed(from text: String) -> Double? {
        let cleaned = text.lowercased().replacingOccurrences(of: "mph", with: "")
            .replacingOccurrences(of: ",", with: ".")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let value = Double(cleaned), value.isFinite, value > 0, value <= 1_000 else { return nil }
        return value
    }
}
