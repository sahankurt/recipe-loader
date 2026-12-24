import Foundation

/// Where a recipe came from. Shown in the UI and used to link back to the author.
public enum RecipeOrigin: String, Codable, Sendable, CaseIterable {
    case fujiXWeekly = "Fuji X Weekly"
    /// Made by the user in this app. Kept on this Mac only.
    case custom = "My Recipes"
}

/// Raw values match the film names used in the camera layout table.
public enum FilmSimulation: String, Codable, Sendable, CaseIterable {
    case provia = "Provia", velvia = "Velvia", astia = "Astia"
    case classicChrome = "Classic Chrome", realaAce = "Reala Ace"
    case proNegHi = "Pro Neg Hi", proNegStd = "Pro Neg Std"
    case classicNeg = "Classic Neg", nostalgicNeg = "Nostalgic Neg"
    case eterna = "Eterna", eternaBleachBypass = "Eterna Bleach Bypass"
    case acros = "Acros", acrosYe = "Acros+Y", acrosR = "Acros+R", acrosG = "Acros+G"
    case monochrome = "Monochrome", monochromeYe = "Monochrome+Y"
    case monochromeR = "Monochrome+R", monochromeG = "Monochrome+G"
    case sepia = "Sepia"

    public var isMonochrome: Bool {
        switch self {
        case .acros, .acrosYe, .acrosR, .acrosG, .monochrome, .monochromeYe, .monochromeR, .monochromeG, .sepia: true
        default: false
        }
    }
}

public enum DynamicRange: String, Codable, Sendable, CaseIterable { case auto = "Auto", dr100 = "DR100", dr200 = "DR200", dr400 = "DR400" }
public enum DRangePriority: String, Codable, Sendable, CaseIterable { case off = "Off", weak = "Weak", strong = "Strong", auto = "Auto" }
public enum Strength: String, Codable, Sendable, CaseIterable { case off = "Off", weak = "Weak", strong = "Strong" }
public enum GrainSize: String, Codable, Sendable, CaseIterable { case small = "Small", large = "Large" }

public enum WhiteBalance: Hashable, Codable, Sendable {
    case auto, autoWhitePriority, autoAmbiencePriority
    case daylight, shade, fluorescent1, fluorescent2, fluorescent3, incandescent, underwater
    case kelvin(Int)

    public var label: String {
        switch self {
        case .auto: "Auto"
        case .autoWhitePriority: "Auto White Priority"
        case .autoAmbiencePriority: "Auto Ambience Priority"
        case .daylight: "Daylight"
        case .shade: "Shade"
        case .fluorescent1: "Fluorescent 1"
        case .fluorescent2: "Fluorescent 2"
        case .fluorescent3: "Fluorescent 3"
        case .incandescent: "Incandescent"
        case .underwater: "Underwater"
        case .kelvin(let k): "\(k) K"
        }
    }
}

/// The look itself, in camera-menu terms. No byte encodings here.
public struct RecipeSettings: Hashable, Codable, Sendable {
    public var film: FilmSimulation
    public var dynamicRange: DynamicRange = .dr100
    public var dRangePriority: DRangePriority = .off
    /// −2…+4 in steps of 0.5
    public var highlight: Double = 0
    public var shadow: Double = 0
    /// −4…+4
    public var color: Int = 0
    public var sharpness: Int = 0
    public var noiseReduction: Int = 0
    /// −5…+5
    public var clarity: Int = 0
    public var grain: Strength = .off
    public var grainSize: GrainSize = .small
    public var colorChrome: Strength = .off
    public var colorChromeBlue: Strength = .off
    public var smoothSkin: Strength = .off
    public var whiteBalance: WhiteBalance = .auto
    /// −9…+9
    public var wbShiftRed: Int = 0
    public var wbShiftBlue: Int = 0
    /// −18…+18, monochrome films only
    public var monoWarmCool: Int = 0
    public var monoMagentaGreen: Int = 0

    public init(film: FilmSimulation) { self.film = film }
}

public struct Recipe: Identifiable, Hashable, Codable, Sendable {
    /// Stable and unique across sources, e.g. "fujipic:kodak-gold" or "fxw:kodachrome-64".
    public let id: String
    public let name: String
    public let origin: RecipeOrigin
    /// The author's page. Always shown so the user can read the original.
    public let pageURL: URL?
    public let imageURL: URL?
    /// Free text from the source, e.g. "X-Trans V".
    public let sensor: String?
    /// True when the source keeps the settings behind a paywall. `settings` is then nil.
    public let isLocked: Bool
    /// Nil until loaded (list pages often carry only names) or when locked.
    public let settings: RecipeSettings?
    /// Shown, never written to the camera (ISO, exposure compensation).
    public let notes: [String]

    public init(id: String, name: String, origin: RecipeOrigin, pageURL: URL?, imageURL: URL? = nil,
                sensor: String? = nil, isLocked: Bool = false, settings: RecipeSettings? = nil, notes: [String] = []) {
        self.id = id; self.name = name; self.origin = origin; self.pageURL = pageURL; self.imageURL = imageURL
        self.sensor = sensor; self.isLocked = isLocked; self.settings = settings; self.notes = notes
    }
}

/// One recipe website. Implementations fetch on demand and never store credentials.
public protocol RecipeSource: Sendable {
    var origin: RecipeOrigin { get }
    /// The catalog. Entries may have `settings == nil`; call `details` before sending.
    func list() async throws -> [Recipe]
    /// The full recipe, or the same recipe with `isLocked == true` if the source withholds it.
    func details(for recipe: Recipe) async throws -> Recipe
}
