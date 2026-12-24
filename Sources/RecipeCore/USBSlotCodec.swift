import Foundation

/// Raw property bytes of one slot as read over USB, keyed by PTP property code.
public struct USBSlotSnapshot: Codable, Equatable, Sendable {
    public let slot: Int
    public var values: [UInt16: Data]

    public init(slot: Int, values: [UInt16: Data]) { self.slot = slot; self.values = values }
}

/// Menu values to USB (PTP) property values and back, for the custom-slot block D18D…D1A4.
/// Codes and order follow FujiPic 1.2.42; the value tables also match the FujiKit reference.
public enum USBSlotCodec {
    public enum Code {
        public static let cursor: UInt16 = 0xD18C, name: UInt16 = 0xD18D
        public static let block: ClosedRange<UInt16> = 0xD18D...0xD1A4
        static let dynamicRange: UInt16 = 0xD190, rangePriority: UInt16 = 0xD191, film: UInt16 = 0xD192
        static let monoWarmCool: UInt16 = 0xD193, monoMagentaGreen: UInt16 = 0xD194, grain: UInt16 = 0xD195
        static let colourChrome: UInt16 = 0xD196, fxBlue: UInt16 = 0xD197, smoothSkin: UInt16 = 0xD198
        static let whiteBalance: UInt16 = 0xD199, shiftRed: UInt16 = 0xD19A, shiftBlue: UInt16 = 0xD19B, kelvin: UInt16 = 0xD19C
        static let highlight: UInt16 = 0xD19D, shadow: UInt16 = 0xD19E, colour: UInt16 = 0xD19F
        static let sharpness: UInt16 = 0xD1A0, noiseReduction: UInt16 = 0xD1A1, clarity: UInt16 = 0xD1A2
    }

    static let films: [FilmSimulation: UInt16] = [
        .provia: 1, .velvia: 2, .astia: 3, .proNegHi: 4, .proNegStd: 5, .monochrome: 6, .monochromeYe: 7,
        .monochromeR: 8, .monochromeG: 9, .sepia: 10, .classicChrome: 11, .acros: 12, .acrosYe: 13, .acrosR: 14,
        .acrosG: 15, .eterna: 16, .classicNeg: 17, .eternaBleachBypass: 18, .nostalgicNeg: 19, .realaAce: 20,
    ]
    static let balances: [(mode: WhiteBalanceMode, code: UInt16)] = [
        (.auto, 0x0002), (.autoWhitePriority, 0x8020), (.autoAmbiencePriority, 0x8021), (.daylight, 0x0004),
        (.shade, 0x8006), (.fluorescent1, 0x8001), (.fluorescent2, 0x8002), (.fluorescent3, 0x8003),
        (.incandescent, 0x0006), (.underwater, 0x0008), (.kelvin, 0x8007),
    ]
    static let noise: [Int: UInt16] = [-4: 0x8000, -3: 0x7000, -2: 0x4000, -1: 0x3000, 0: 0x2000, 1: 0x1000, 2: 0x0000, 3: 0x6000, 4: 0x5000]
    /// DR Auto is left out: only FujiPic states a value for it (0xFFFF) and nothing confirms it.
    static let ranges: [DynamicRange: UInt16] = [.dr100: 100, .dr200: 200, .dr400: 400]
    static let strengths: [Strength: UInt16] = [.off: 1, .weak: 2, .strong: 3]
    static let grainOffReadings: Set<UInt16> = [1, 6, 7]
    static let empty: UInt16 = 0xFFFF
    /// A camera that lacks one of these may refuse it; that's fine when the value is the neutral one.
    public static let neutral: [UInt16: UInt16] = [0xD193: 0, 0xD194: 0, 0xD196: 1, 0xD197: 1, 0xD198: 1, 0xD19A: 0, 0xD19B: 0, 0xD1A2: 0]

    // MARK: Encode

    /// The ordered property writes for one slot. The cursor (D18C) is not included.
    public static func writes(for settings: RecipeSettings, name: String, layout: CameraLayout = CameraLayouts.xt30III, firmware: String = "") throws -> [(code: UInt16, value: Data)] {
        if layout.fields.name != nil { _ = try SlotName.encode(name, fieldBytes: layout.nameBytes) }
        guard settings.dRangePriority == .off else { throw CameraError.unsupportedValue(field: "D-Range Priority", value: settings.dRangePriority.rawValue) }
        guard let range = ranges[settings.dynamicRange] else { throw CameraError.unsupportedValue(field: "Dynamic range", value: settings.dynamicRange.rawValue) }
        guard layout.filmCodes[settings.film] != nil, let film = films[settings.film] else { throw CameraError.unsupportedValue(field: "Film simulation", value: settings.film.rawValue) }
        if settings.film == .realaAce, !layout.allowsReala(firmware: firmware) {
            throw CameraError.unsupportedValue(field: "Film simulation", value: "Reala Ace needs firmware \(layout.realaMinimumFirmware ?? 0).00 or later on the \(layout.model)")
        }
        guard layout.whiteBalanceTable.contains(where: { $0.mode == settings.whiteBalance.mode }),
              let balance = balances.first(where: { $0.mode == settings.whiteBalance.mode }) else { throw CameraError.unsupportedValue(field: "White balance", value: settings.whiteBalance.label) }
        if layout.tones == .wholeSteps, settings.highlight != settings.highlight.rounded() || settings.shadow != settings.shadow.rounded() {
            throw CameraError.valueOutOfRange(field: "Highlight or Shadow", value: "this camera takes whole steps")
        }
        if layout.fields.wbShiftRed == nil, settings.wbShiftRed != 0 || settings.wbShiftBlue != 0 {
            throw CameraError.unsupportedValue(field: "WB Shift", value: "this camera can’t store it")
        }
        if layout.fields.fxBlue == nil, settings.colorChromeBlue != .off {
            throw CameraError.unsupportedValue(field: "Color Chrome FX Blue", value: settings.colorChromeBlue.rawValue)
        }
        if layout.fields.smoothSkin == nil, settings.smoothSkin != .off {
            throw CameraError.unsupportedValue(field: "Smooth Skin Effect", value: settings.smoothSkin.rawValue)
        }
        if layout.fields.clarity == nil, settings.clarity != 0 {
            throw CameraError.unsupportedValue(field: "Clarity", value: "\(settings.clarity)")
        }
        if layout.fields.grainSize == nil, settings.grain != .off, settings.grainSize == .large {
            throw CameraError.unsupportedValue(field: "Grain Size", value: "Large")
        }
        if layout.mono == .neutralOnly, settings.film.isMonochrome, settings.monoWarmCool != 0 || settings.monoMagentaGreen != 0 {
            throw CameraError.unsupportedValue(field: "Monochromatic Color", value: "this camera only keeps a neutral tint")
        }
        if layout.fields.monoWarmCool == nil, settings.monoWarmCool != 0 || settings.monoMagentaGreen != 0 {
            throw CameraError.unsupportedValue(field: "Monochromatic Color", value: "this camera can’t store it")
        }
        if case .kelvin(let kelvin) = settings.whiteBalance, let table = layout.kelvinTable, !table.contains(kelvin) {
            throw CameraError.unsupportedValue(field: "Kelvin", value: "\(kelvin) K (this camera takes \(table.map(String.init).joined(separator: ", ")))")
        }
        guard let noiseCode = noise[settings.noiseReduction] else { throw CameraError.valueOutOfRange(field: "Noise Reduction", value: "\(settings.noiseReduction)") }

        var out: [(UInt16, Data)] = []
        if layout.fields.name != nil { out.append((Code.name, ptpString(name))) }
        if layout.fields.rangePriority != nil { out.append((Code.rangePriority, word(0))) }
        out.append(contentsOf: [(Code.dynamicRange, word(range)), (Code.film, word(film))])
        if settings.film.isMonochrome, settings.film != .sepia, layout.fields.monoWarmCool != nil {
            out.append((Code.monoWarmCool, try tenths(Double(settings.monoWarmCool), -9...9, "Monochromatic Color WC")))
            out.append((Code.monoMagentaGreen, try tenths(Double(settings.monoMagentaGreen), -9...9, "Monochromatic Color MG")))
        } else if settings.monoWarmCool != 0 || settings.monoMagentaGreen != 0 {
            throw CameraError.valueOutOfRange(field: "Monochromatic Color", value: "only for black-and-white films")
        }
        out.append((Code.grain, word(grainCode(settings))))
        out.append((Code.colourChrome, word(strengths[settings.colorChrome] ?? 1)))
        if layout.fields.fxBlue != nil { out.append((Code.fxBlue, word(strengths[settings.colorChromeBlue] ?? 1))) }
        if layout.fields.smoothSkin != nil { out.append((Code.smoothSkin, word(strengths[settings.smoothSkin] ?? 1))) }
        out.append((Code.whiteBalance, word(balance.code)))
        if case .kelvin(let kelvin) = settings.whiteBalance {
            guard (2500...10000).contains(kelvin), kelvin % 10 == 0 else { throw CameraError.valueOutOfRange(field: "Kelvin", value: "\(kelvin)") }
            out.append((Code.kelvin, word(UInt16(kelvin))))
        }
        if layout.fields.wbShiftRed != nil {
            out.append((Code.shiftRed, try signed(settings.wbShiftRed, -9...9, "WB shift red")))
            out.append((Code.shiftBlue, try signed(settings.wbShiftBlue, -9...9, "WB shift blue")))
        }
        out.append((Code.highlight, try tenths(settings.highlight, -2...4, "Highlight", halves: layout.tones == .halves)))
        out.append((Code.shadow, try tenths(settings.shadow, -2...4, "Shadow", halves: layout.tones == .halves)))
        if !settings.film.isMonochrome { out.append((Code.colour, try tenths(Double(settings.color), -4...4, "Color"))) }
        out.append((Code.sharpness, try tenths(Double(settings.sharpness), -4...4, "Sharpness")))
        out.append((Code.noiseReduction, word(noiseCode)))
        if layout.fields.clarity != nil { out.append((Code.clarity, try tenths(Double(settings.clarity), -5...5, "Clarity"))) }
        return out.map { (code: $0.0, value: $0.1) }
    }

    private static func grainCode(_ settings: RecipeSettings) -> UInt16 {
        switch (settings.grain, settings.grainSize) {
        case (.off, _): 1
        case (.weak, .small): 2
        case (.strong, .small): 3
        case (.weak, .large): 4
        case (.strong, .large): 5
        }
    }

    /// True when the camera's read-back of `code` means the same as what was written.
    public static func readBackMatches(code: UInt16, wrote: Data, read: Data?) -> Bool {
        if code == Code.grain, u16(wrote) == 1, let seen = read.flatMap(u16) { return grainOffReadings.contains(seen) }
        return read == wrote
    }

    // MARK: Decode

    public static func decode(_ snapshot: USBSlotSnapshot, layout: CameraLayout = CameraLayouts.xt30III) -> CameraSlot {
        func value(_ code: UInt16) -> UInt16? { snapshot.values[code].flatMap(u16) }
        func level(_ code: UInt16) -> Int? { value(code).map { Int(Int16(bitPattern: $0)) / 10 } }
        let name = snapshot.values[Code.name].map(string) ?? ""
        guard let filmCode = value(Code.film), filmCode != empty else { return CameraSlot(index: snapshot.slot, name: name, inUse: false, settings: nil) }
        func unreadable(_ what: String) -> CameraSlot {
            CameraSlot(index: snapshot.slot, name: name, inUse: true, settings: nil, problem: "Uses a \(what) this app can’t read")
        }
        guard let film = films.first(where: { $0.value == filmCode })?.key, layout.filmCodes[film] != nil else { return unreadable("film simulation") }
        var settings = RecipeSettings(film: film)
        guard let rangeCode = value(Code.dynamicRange) else { return unreadable("dynamic range") }
        if rangeCode == empty { settings.dynamicRange = .auto }
        else if let range = ranges.first(where: { $0.value == rangeCode })?.key { settings.dynamicRange = range }
        else { return unreadable("dynamic range") }
        switch value(Code.rangePriority) {
        case 0?, nil: settings.dRangePriority = .off
        case 1?: settings.dRangePriority = .weak
        case 2?: settings.dRangePriority = .strong
        case 0x8000?: settings.dRangePriority = .auto
        default: return unreadable("D-Range Priority value")
        }
        guard let balanceCode = value(Code.whiteBalance), let balance = balances.first(where: { $0.code == balanceCode }) else { return unreadable("white balance") }
        settings.whiteBalance = WhiteBalance(mode: balance.mode, kelvin: Int(value(Code.kelvin) ?? 0))
        guard let grain = value(Code.grain), (1...7).contains(grain) else { return unreadable("grain setting") }
        settings.grain = grainOffReadings.contains(grain) ? .off : (grain == 2 || grain == 4 ? .weak : .strong)
        settings.grainSize = grain >= 4 && grain <= 5 ? .large : .small
        // A property the camera lacks reads as nothing and counts as Off; a code outside the table does not.
        func strength(_ code: UInt16) -> Strength? { value(code) == nil ? .off : strengths.first { $0.value == value(code) }?.key }
        guard let chrome = strength(Code.colourChrome), let blue = strength(Code.fxBlue), let skin = strength(Code.smoothSkin) else { return unreadable("Color Chrome or Smooth Skin value") }
        settings.colorChrome = chrome
        settings.colorChromeBlue = blue
        settings.smoothSkin = skin
        settings.wbShiftRed = value(Code.shiftRed).map { Int(Int16(bitPattern: $0)) } ?? 0
        settings.wbShiftBlue = value(Code.shiftBlue).map { Int(Int16(bitPattern: $0)) } ?? 0
        settings.highlight = value(Code.highlight).map { Double(Int16(bitPattern: $0)) / 10 } ?? 0
        settings.shadow = value(Code.shadow).map { Double(Int16(bitPattern: $0)) / 10 } ?? 0
        settings.color = film.isMonochrome ? 0 : level(Code.colour) ?? 0
        settings.sharpness = level(Code.sharpness) ?? 0
        settings.clarity = level(Code.clarity) ?? 0
        guard let noiseLevel = noise.first(where: { $0.value == value(Code.noiseReduction) })?.key else { return unreadable("noise reduction value") }
        settings.noiseReduction = noiseLevel
        if film.isMonochrome, film != .sepia {
            settings.monoWarmCool = level(Code.monoWarmCool) ?? 0
            settings.monoMagentaGreen = level(Code.monoMagentaGreen) ?? 0
        }
        return CameraSlot(index: snapshot.slot, name: name, inUse: true, settings: settings.asStored)
    }

    // MARK: Wire formats

    public static func word(_ value: UInt16) -> Data { Data(Framing.le16(value)) }
    public static func u16(_ data: Data) -> UInt16? {
        let bytes = [UInt8](data)
        return bytes.count >= 2 ? UInt16(bytes[0]) | UInt16(bytes[1]) << 8 : nil
    }

    private static func signed(_ value: Int, _ range: ClosedRange<Int>, _ field: String) throws -> Data {
        guard range.contains(value) else { throw CameraError.valueOutOfRange(field: field, value: "\(value)") }
        return word(UInt16(bitPattern: Int16(value)))
    }

    private static func tenths(_ value: Double, _ range: ClosedRange<Double>, _ field: String, halves: Bool = false) throws -> Data {
        let steps = value * (halves ? 2 : 1)
        guard range.contains(value), steps == steps.rounded() else { throw CameraError.valueOutOfRange(field: field, value: "\(value)") }
        return word(UInt16(bitPattern: Int16((value * 10).rounded())))
    }

    /// PTP string: a count byte (characters + terminator), UTF-16LE characters, a zero terminator.
    public static func ptpString(_ text: String) -> Data {
        let units = Array(text.utf16)
        return Data([UInt8(units.count + 1)] + units.flatMap(Framing.le16) + [0, 0])
    }

    public static func string(_ data: Data) -> String {
        let bytes = [UInt8](data)
        guard let count = bytes.first, count > 0 else { return "" }
        let units = stride(from: 1, to: min(bytes.count - 1, Int(count) * 2), by: 2).map { UInt16(bytes[$0]) | UInt16(bytes[$0 + 1]) << 8 }
        return String(decoding: units.prefix { $0 != 0 }, as: UTF16.self)
    }
}
