import Foundation

/// Why a recipe website could not give us a recipe.
public enum RecipeSourceError: LocalizedError, Equatable, Sendable {
    case needsSignIn
    case unparseable(field: String)
    case http(Int)
    case blockedByRobots

    public var errorDescription: String? {
        switch self {
        case .needsSignIn: "This site only shows recipes to signed-in users."
        case .unparseable(let field): "Could not read \"\(field)\" from this recipe, so it was not loaded."
        case .http(let status): "The recipe site answered with an error (HTTP \(status))."
        case .blockedByRobots: "The site's robots.txt asks apps not to fetch this page."
        }
    }
}

/// Strict text-to-value rules shared by both sources. Anything not recognised throws: a guessed
/// value could end up written to a camera.
enum SettingRules {
    static let toneRange: ClosedRange<Double> = -2...4
    static let toneStepsPerUnit = 2.0
    static let levelRange = -4...4
    static let clarityRange = -5...5
    static let wbShiftRange = -9...9
    static let kelvinRange = 2500...10000
    static let monoRange = -18...18

    private static let films: [String: FilmSimulation] = [
        "provia": .provia, "proviastandard": .provia, "proviastd": .provia,
        "velvia": .velvia, "velviavivid": .velvia,
        "astia": .astia, "astiasoft": .astia,
        "classicchrome": .classicChrome, "realaace": .realaAce,
        "proneghi": .proNegHi, "proneghigh": .proNegHi, "pronegativehi": .proNegHi,
        "pronegstd": .proNegStd, "pronegstandard": .proNegStd, "pronegativestd": .proNegStd,
        "classicneg": .classicNeg, "classicnegative": .classicNeg,
        "nostalgicneg": .nostalgicNeg, "nostalgicnegative": .nostalgicNeg,
        "eterna": .eterna, "eternacinema": .eterna, "eternableachbypass": .eternaBleachBypass,
        "acros": .acros, "acros+y": .acrosYe, "acros+ye": .acrosYe, "acros+r": .acrosR, "acros+g": .acrosG,
        "monochrome": .monochrome, "monochrome+y": .monochromeYe, "monochrome+ye": .monochromeYe,
        "monochrome+r": .monochromeR, "monochrome+g": .monochromeG,
        "sepia": .sepia,
    ]
    /// "Off or N/A" and "Off/NA": off, or absent on older cameras, which is the same thing here.
    private static let strengths: [String: Strength] = [
        "off": .off, "weak": .weak, "strong": .strong, "offorna": .off, "offna": .off,
    ]
    private static let grainSizes: [String: GrainSize] = ["small": .small, "large": .large]
    private static let dynamicRanges: [String: DynamicRange] = [
        "auto": .auto, "drauto": .auto, "dr100": .dr100, "dr200": .dr200, "dr400": .dr400,
    ]
    private static let priorities: [String: DRangePriority] = ["off": .off, "weak": .weak, "strong": .strong, "auto": .auto]
    /// What may stand before the level: "DR-P Strong", "D-Range Priority Auto", "D-Range Priority (DR-P) Auto".
    private static let priorityNames = ["drangeprioritydrp", "drangepriority", "drp"]
    private static let whiteBalances: [String: WhiteBalance] = [
        "auto": .auto, "autowhitepriority": .autoWhitePriority,
        "autoambiencepriority": .autoAmbiencePriority, "autoambiancepriority": .autoAmbiencePriority,
        "daylight": .daylight, "shade": .shade, "incandescent": .incandescent, "underwater": .underwater,
        "fluorescent1": .fluorescent1, "fluorescent2": .fluorescent2, "fluorescent3": .fluorescent3,
        // The author's other names for the same presets, each paired with its number in a real post:
        // "Fluorescent 1 (Daylight Fluorescent)", "Warm-White Fluorescent (2)", "Fluorescent 3 (Cool White Fluorescent)".
        "daylightfluorescent": .fluorescent1, "warmwhitefluorescent": .fluorescent2, "coolwhitefluorescent": .fluorescent3,
        // Fujifilm has one cloud-and-shade preset, named Shade; "AWB" is Auto.
        "cloudyshade": .shade, "awb": .auto,
    ]
    static let kelvinPresetNames: Set<String> = ["customkelvin", "kelvin", "colortemperature"]

    /// Lowercased letters, digits and "+" only, so "PRO Neg. Hi" and "Pro Neg Hi" compare equal.
    static func key(_ text: String) -> String {
        String(text.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "+" })
    }

    /// "DR400 (DR200 in low contrast)" becomes ("DR400", "DR200 in low contrast").
    /// Nil when brackets appear anywhere but the end, because then the meaning is unclear.
    static func splitRemark(_ text: String) -> (value: String, remark: String?)? {
        guard let match = text.wholeMatch(of: #/\s*([^()]*?)\s*(?:\(([^()]*)\))?\s*/#) else { return nil }
        return (String(match.1), match.2.map { String($0) })
    }

    /// Accepts "Acros (+Y, +R, +G)": the author allows any filter variant, so the plain film is used.
    /// Any other bracketed remark on a film name is rejected.
    static func film(_ text: String) throws -> FilmSimulation {
        guard let parts = splitRemark(text), let film = films[key(parts.value)],
              parts.remark.map(isFilterChoice) ?? true
        else { throw RecipeSourceError.unparseable(field: "film simulation") }
        return film
    }

    private static func isFilterChoice(_ remark: String) -> Bool {
        remark.matches(of: #/\+(?:Ye|Y|R|G)\b/#).count >= 2
    }

    static func strength(_ text: String, field: String) throws -> Strength { try lookup(strengths, text, field) }
    static func grainSize(_ text: String) throws -> GrainSize { try lookup(grainSizes, text, "grain size") }
    static func dynamicRange(_ text: String) throws -> DynamicRange { try lookup(dynamicRanges, text, "dynamic range") }
    static func dRangePriority(_ text: String) throws -> DRangePriority {
        try lookup(priorities, priorityLevel(text) ?? text, "D-range priority")
    }
    static func whiteBalancePreset(_ text: String) throws -> WhiteBalance { try lookup(whiteBalances, text, "white balance") }

    private static func lookup<Value>(_ table: [String: Value], _ text: String, _ field: String) throws -> Value {
        guard let value = table[key(text)] else { throw RecipeSourceError.unparseable(field: field) }
        return value
    }

    /// The level in "DR-P Strong": "strong". Nil when the text does not start with the setting's name.
    private static func priorityLevel(_ text: String) -> String? {
        let key = key(text)
        return priorityNames.first(where: key.hasPrefix).map { String(key.dropFirst($0.count)) }
    }

    /// True for D-Range Priority turned on and written where the dynamic range belongs: "DR-P Auto".
    static func namesDRangePriority(_ text: String) -> Bool {
        priorityLevel(text).flatMap { priorities[$0] }.map { $0 != .off } ?? false
    }

    /// The generation whose value is used when a line gives one per generation, e.g.
    /// "Color Chrome FX Blue: Off (X-Trans V); Weak (X-Trans IV)". The X-T30 III is X-Trans V: the post
    /// with that very line (Expired Kodak Vision2 250D, 2025-12-23) says "for fifth-generation cameras,
    /// which are the X-H2s, X-H2, X-T5, X-S20, X100VI, X-T50, X-M5, X-E5, and X-T30 III, set Color Chrome
    /// FX Blue to Off". Provia Positive and Astia Azure list it among "fifth-generation" cameras too.
    static let targetGeneration = "xtransv"
    /// Cameras an alternative may be for that are not the target. Any other name is not understood.
    static let otherCameras: Set<String> = ["xtransiv", "xt3xt30"]

    /// The target camera's value out of "Strong (X-Trans IV), Weak (X-Trans V)" or "Strong — Weak for
    /// X-Trans V"; "0 — N/A for X-T3/X-T30" is "0". Text without alternatives comes back unchanged.
    /// Nil when there are alternatives but they do not settle on one value for the target.
    static func forTargetCamera(_ text: String) -> String? {
        if let match = text.wholeMatch(of: #/([^()]+?)\s+[—–\-]\s+([^()]+)/#) {
            guard let other = match.2.wholeMatch(of: #/(?i)(.+?)\s+for\s+(.+)/#) else { return nil }
            let camera = key(String(other.2))
            if camera == targetGeneration { return String(other.1) }
            return otherCameras.contains(camera) ? String(match.1) : nil
        }
        let parts = text.split(omittingEmptySubsequences: false) { $0 == "," || $0 == ";" }
            .map { $0.wholeMatch(of: #/\s*([^()]+?)\s*\(([^()]+)\)\s*/#) }
        let alternatives = parts.compactMap { $0 }.map { (value: String($0.1), camera: key(String($0.2))) }
        let isPerCamera = parts.count > 1 && alternatives.count == parts.count
            && alternatives.allSatisfy { $0.camera == targetGeneration || otherCameras.contains($0.camera) }
        guard isPerCamera else { return text }
        let chosen = alternatives.filter { $0.camera == targetGeneration }
        return chosen.count == 1 ? chosen[0].value : nil
    }

    /// A required whole number inside `range`.
    static func whole(_ value: Double?, field: String, in range: ClosedRange<Int>) throws -> Int {
        guard let value, let whole = Int(exactly: value), range.contains(whole) else {
            throw RecipeSourceError.unparseable(field: field)
        }
        return whole
    }

    /// Highlight and shadow: −2…+4 in half steps.
    static func tone(_ value: Double?, field: String) throws -> Double {
        guard let value, toneRange.contains(value), Int(exactly: value * toneStepsPerUnit) != nil else {
            throw RecipeSourceError.unparseable(field: field)
        }
        return value
    }

    static func defaultNote(_ label: String, _ value: String) -> String { "\(label) not listed; using \(value)" }
}

/// A recipe as a website states it, before any checking. Both sources fill this in and then call
/// `validated()`, so the range checks and the "what may be defaulted" policy live in one place.
struct RawSettings: Equatable {
    var film: String?
    var dynamicRange: String?
    var dRangePriority: String?
    var highlight: Double?
    var shadow: Double?
    var color: Double?
    var sharpness: Double?
    var noiseReduction: Double?
    var clarity: Double?
    var grain: String?
    var grainSize: String?
    var colorChrome: String?
    var colorChromeBlue: String?
    var smoothSkin: String?
    var whiteBalancePreset: String?
    var kelvin: Double?
    var wbShiftRed: Double?
    var wbShiftBlue: Double?
    var monoWarmCool: Double?
    var monoMagentaGreen: Double?

    /// Checked settings plus one note per value that was absent and defaulted.
    func validated() throws -> (RecipeSettings, [String]) {
        guard let film else { throw RecipeSourceError.unparseable(field: "film simulation") }
        var notes: [String] = []
        var settings = RecipeSettings(film: try SettingRules.film(film))
        try applyRange(to: &settings, notes: &notes)
        try applyLevels(to: &settings, notes: &notes)
        try applyEffects(to: &settings, notes: &notes)
        try applyWhiteBalance(to: &settings)
        try applyMono(to: &settings, notes: &notes)
        return (settings, notes)
    }

    private func applyRange(to settings: inout RecipeSettings, notes: inout [String]) throws {
        if let dRangePriority {
            settings.dRangePriority = try SettingRules.dRangePriority(dRangePriority)
        } else {
            notes.append(SettingRules.defaultNote("D-Range Priority", "Off"))
        }
        // With D-Range Priority on, the camera ignores these three, so sites often leave them out.
        let priorityIsOn = settings.dRangePriority != .off
        if let dynamicRange {
            settings.dynamicRange = try SettingRules.dynamicRange(dynamicRange)
        } else if priorityIsOn {
            notes.append("Dynamic Range not listed (D-Range Priority is on); using DR100")
        } else {
            throw RecipeSourceError.unparseable(field: "dynamic range")
        }
        if highlight != nil || !priorityIsOn {
            settings.highlight = try SettingRules.tone(highlight, field: "highlight")
        } else {
            notes.append("Highlight not listed (D-Range Priority is on); using 0")
        }
        if shadow != nil || !priorityIsOn {
            settings.shadow = try SettingRules.tone(shadow, field: "shadow")
        } else {
            notes.append("Shadow not listed (D-Range Priority is on); using 0")
        }
    }

    private func applyLevels(to settings: inout RecipeSettings, notes: inout [String]) throws {
        // Black-and-white films have no Color setting, so its absence there is not a default.
        if color != nil || !settings.film.isMonochrome {
            settings.color = try SettingRules.whole(color, field: "color", in: SettingRules.levelRange)
        }
        settings.sharpness = try SettingRules.whole(sharpness, field: "sharpness", in: SettingRules.levelRange)
        settings.noiseReduction = try SettingRules.whole(noiseReduction, field: "noise reduction", in: SettingRules.levelRange)
        if clarity != nil {
            settings.clarity = try SettingRules.whole(clarity, field: "clarity", in: SettingRules.clarityRange)
        } else {
            notes.append(SettingRules.defaultNote("Clarity", "0"))
        }
    }

    private func applyEffects(to settings: inout RecipeSettings, notes: inout [String]) throws {
        if let grain {
            settings.grain = try SettingRules.strength(grain, field: "grain effect")
        } else {
            notes.append(SettingRules.defaultNote("Grain Effect", "Off"))
        }
        if let grainSize {
            settings.grainSize = try SettingRules.grainSize(grainSize)
        } else if settings.grain != .off {
            notes.append(SettingRules.defaultNote("Grain size", "Small"))
        }
        if let colorChrome {
            settings.colorChrome = try SettingRules.strength(colorChrome, field: "color chrome effect")
        } else {
            notes.append(SettingRules.defaultNote("Color Chrome Effect", "Off"))
        }
        if let colorChromeBlue {
            settings.colorChromeBlue = try SettingRules.strength(colorChromeBlue, field: "color chrome FX blue")
        } else {
            notes.append(SettingRules.defaultNote("Color Chrome FX Blue", "Off"))
        }
        if let smoothSkin {
            settings.smoothSkin = try SettingRules.strength(smoothSkin, field: "smooth skin effect")
        } else {
            notes.append(SettingRules.defaultNote("Smooth Skin Effect", "Off"))
        }
    }

    private func applyWhiteBalance(to settings: inout RecipeSettings) throws {
        let presetKey = whiteBalancePreset.map(SettingRules.key)
        if presetKey == nil || presetKey.map(SettingRules.kelvinPresetNames.contains) == true {
            let kelvin = try SettingRules.whole(kelvin, field: "white balance", in: SettingRules.kelvinRange)
            settings.whiteBalance = .kelvin(kelvin)
        } else if let whiteBalancePreset, kelvin == nil {
            settings.whiteBalance = try SettingRules.whiteBalancePreset(whiteBalancePreset)
        } else {
            throw RecipeSourceError.unparseable(field: "white balance")
        }
        settings.wbShiftRed = try SettingRules.whole(wbShiftRed, field: "white balance shift red", in: SettingRules.wbShiftRange)
        settings.wbShiftBlue = try SettingRules.whole(wbShiftBlue, field: "white balance shift blue", in: SettingRules.wbShiftRange)
    }

    private func applyMono(to settings: inout RecipeSettings, notes: inout [String]) throws {
        if monoWarmCool == nil, monoMagentaGreen == nil {
            if settings.film.isMonochrome { notes.append(SettingRules.defaultNote("Monochromatic Color", "WC 0 & MG 0")) }
            return
        }
        settings.monoWarmCool = try SettingRules.whole(monoWarmCool, field: "monochromatic color WC", in: SettingRules.monoRange)
        settings.monoMagentaGreen = try SettingRules.whole(monoMagentaGreen, field: "monochromatic color MG", in: SettingRules.monoRange)
    }
}

extension Recipe {
    /// A copy with some fields replaced; `Recipe` itself is immutable.
    func replacing(name: String? = nil, sensor: String?? = nil, isLocked: Bool? = nil,
                   settings: RecipeSettings?? = nil, notes: [String]? = nil) -> Recipe {
        Recipe(id: id, name: name ?? self.name, origin: origin, pageURL: pageURL, imageURL: imageURL,
               sensor: sensor ?? self.sensor, isLocked: isLocked ?? self.isLocked,
               settings: settings ?? self.settings, notes: notes ?? self.notes)
    }
}
