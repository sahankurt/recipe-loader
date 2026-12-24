import Foundation

/// One custom slot (C1–C7) as read from the camera.
public struct CameraSlot: Identifiable, Equatable, Sendable {
    public var id: Int { index }
    /// 1…7
    public let index: Int
    public let name: String
    public let inUse: Bool
    /// Nil when the slot holds something this app can't read. `problem` then says what, and the slot is never written.
    public let settings: RecipeSettings?
    public let problem: String?

    public init(index: Int, name: String, inUse: Bool, settings: RecipeSettings?, problem: String? = nil) {
        self.index = index; self.name = name; self.inUse = inUse; self.settings = settings; self.problem = problem
    }
}

/// One line of the safety checklist shown before and after a send.
public struct SafetyCheck: Identifiable, Equatable, Sendable {
    public var id: String { title }
    public let title: String
    public let detail: String
    public let passed: Bool

    public init(_ title: String, _ detail: String, passed: Bool = true) {
        self.title = title; self.detail = detail; self.passed = passed
    }
}

/// One setting that will change, in menu terms.
public struct FieldChange: Identifiable, Equatable, Sendable {
    public var id: String { field }
    public let field: String
    public let before: String
    public let after: String

    public init(field: String, before: String, after: String) {
        self.field = field; self.before = before; self.after = after
    }
}

/// One recipe headed for one slot.
public struct SendItem: Identifiable, Equatable, Sendable {
    public var id: Int { slot }
    public let slot: Int
    /// The name as it will be stored on the camera.
    public let name: String
    public let settings: RecipeSettings

    public init(slot: Int, name: String, settings: RecipeSettings) {
        self.slot = slot; self.name = name; self.settings = settings
    }
}

public extension RecipeSettings {
    /// Menu-style rows, used for display and for before/after comparison.
    var rows: [(field: String, value: String)] {
        func signed(_ v: Int) -> String { v > 0 ? "+\(v)" : "\(v)" }
        func tone(_ v: Double) -> String { (v > 0 ? "+" : "") + (v == v.rounded() ? String(Int(v)) : String(v)) }
        var rows: [(String, String)] = [
            ("Film Simulation", film.rawValue),
            ("Grain Effect", grain == .off ? "Off" : "\(grain.rawValue), \(grainSize.rawValue)"),
            ("Color Chrome Effect", colorChrome.rawValue),
            ("Color Chrome FX Blue", colorChromeBlue.rawValue),
            ("Smooth Skin Effect", smoothSkin.rawValue),
            ("White Balance", whiteBalance.label),
            ("WB Shift", "R \(signed(wbShiftRed))  B \(signed(wbShiftBlue))"),
            ("Dynamic Range", dynamicRange.rawValue),
            ("D-Range Priority", dRangePriority.rawValue),
            ("Highlight", tone(highlight)),
            ("Shadow", tone(shadow)),
            ("Color", signed(color)),
            ("Sharpness", signed(sharpness)),
            ("Noise Reduction", signed(noiseReduction)),
            ("Clarity", signed(clarity)),
        ]
        if film.isMonochrome {
            rows.removeAll { ["Color", "Color Chrome Effect", "Color Chrome FX Blue"].contains($0.0) }
            rows.append(("Monochromatic Color", "WC \(signed(monoWarmCool))  MG \(signed(monoMagentaGreen))"))
        }
        return rows.map { (field: $0.0, value: $0.1) }
    }

    func changes(from old: RecipeSettings?) -> [FieldChange] {
        let before = Dictionary(uniqueKeysWithValues: (old?.rows ?? []).map { ($0.field, $0.value) })
        return rows.compactMap { row in
            let was = before[row.field] ?? "—"
            return was == row.value ? nil : FieldChange(field: row.field, before: was, after: row.value)
        }
    }
}
