import Foundation

/// Turns one slot's bytes into menu values and back. Works on a plain byte array; never touches a camera.
enum SlotCodec {
    enum Decoded: Equatable {
        case empty
        case readable(name: String, settings: RecipeSettings)
        /// Valid on the camera, but holds something this app can't show or rewrite (custom white balance, a disputed colour code).
        case unreadable(name: String, reason: String)
    }

    // MARK: Encode

    /// The single-byte writes that put `settings` and `name` into `slot`, keyed by absolute file offset.
    static func writes(for settings: RecipeSettings, name: String, slot: Int, layout: CameraLayout, firmware: String = "") throws -> [Int: UInt8] {
        let record = layout.record(slot)
        let fields = layout.fields
        var writes: [Int: UInt8] = [:]
        func put(_ offset: Int?, _ value: Int) throws {
            guard let offset else { return }
            let at = record + offset
            guard at >= 0 else { throw CameraError.strayChange(offset: at) }
            writes[at] = UInt8(value)
        }

        try put(fields.film, Int(try code(layout.filmCodes, settings.film, "Film simulation", settings.film.rawValue)))
        if settings.film == .realaAce, !layout.allowsReala(firmware: firmware) {
            throw CameraError.unsupportedValue(field: "Film simulation", value: "Reala Ace needs firmware \(layout.realaMinimumFirmware ?? 0).00 or later on the \(layout.model)")
        }
        try put(fields.dynamicRange, Int(try code(CameraLayout.dynamicRangeCodes, settings.dynamicRange, "Dynamic range", settings.dynamicRange.rawValue)))
        guard settings.dRangePriority == .off else {
            throw CameraError.unsupportedValue(field: "D-Range Priority", value: settings.dRangePriority.rawValue)
        }
        if fields.rangePriority != nil { try put(fields.rangePriority, Int(CameraLayout.rangePriorityOff)) }
        guard let colour = CameraLayout.colourCodes[settings.color] else {
            guard (-4...4).contains(settings.color) else { throw CameraError.valueOutOfRange(field: "Color", value: "\(settings.color)") }
            throw CameraError.unsupportedValue(field: "Color", value: "\(settings.color)")
        }
        try put(fields.colour, Int(colour))
        try put(fields.sharpness, 4 - (try ranged(settings.sharpness, -4...4, "Sharpness")))
        try put(fields.highlight, try tone(settings.highlight, "Highlight", layout))
        try put(fields.shadow, try tone(settings.shadow, "Shadow", layout))
        try put(fields.noiseReduction, try ranged(settings.noiseReduction, -4...4, "Noise Reduction") + 4)
        if let clarity = fields.clarity {
            try put(clarity, try ranged(settings.clarity, -5...5, "Clarity") + layout.clarityBias)
        } else if settings.clarity != 0 {
            throw CameraError.unsupportedValue(field: "Clarity", value: "\(settings.clarity)")
        }
        try put(fields.colourChrome, Int(CameraLayout.strengthCodes[settings.colorChrome] ?? 0))
        if fields.fxBlue != nil {
            try put(fields.fxBlue, Int(CameraLayout.strengthCodes[settings.colorChromeBlue] ?? 0))
        } else if settings.colorChromeBlue != .off {
            throw CameraError.unsupportedValue(field: "Color Chrome FX Blue", value: settings.colorChromeBlue.rawValue)
        }
        if fields.smoothSkin != nil {
            try put(fields.smoothSkin, Int(CameraLayout.strengthCodes[settings.smoothSkin] ?? 0))
        } else if settings.smoothSkin != .off {
            throw CameraError.unsupportedValue(field: "Smooth Skin Effect", value: settings.smoothSkin.rawValue)
        }
        try put(fields.grain, Int(CameraLayout.grainCodes[settings.grain] ?? 2))
        if settings.grain != .off {
            if fields.grainSize != nil {
                try put(fields.grainSize, settings.grainSize == .large ? 1 : 0)
            } else if settings.grainSize == .large {
                throw CameraError.unsupportedValue(field: "Grain Size", value: "Large")
            }
        }
        try putWhiteBalance(settings, layout: layout, record: record, put: { offset, value in try put(offset, value) })
        try putMono(settings, layout: layout, put: { offset, value in try put(offset, value) })
        if let nameAt = fields.name {
            for (index, byte) in try SlotName.encode(name, fieldBytes: layout.nameBytes).enumerated() {
                try put(nameAt + index, Int(byte))
            }
        }
        return writes
    }

    private static func putWhiteBalance(_ settings: RecipeSettings, layout: CameraLayout, record: Int, put: (Int, Int) throws -> Void) throws {
        let fields = layout.fields
        guard let entry = layout.whiteBalanceTable.first(where: { $0.mode == settings.whiteBalance.mode }) else {
            throw CameraError.unsupportedValue(field: "White balance", value: settings.whiteBalance.label)
        }
        try put(fields.whiteBalance, Int(entry.byte))
        if let red = fields.wbShiftRed, let blue = fields.wbShiftBlue {
            try put(red + layout.wbShiftStride * entry.pair, CameraLayout.shiftBias - (try ranged(settings.wbShiftRed, -9...9, "WB shift red")))
            try put(blue + layout.wbShiftStride * entry.pair, CameraLayout.shiftBias - (try ranged(settings.wbShiftBlue, -9...9, "WB shift blue")))
        } else if settings.wbShiftRed != 0 || settings.wbShiftBlue != 0 {
            throw CameraError.unsupportedValue(field: "WB Shift", value: "R \(settings.wbShiftRed) B \(settings.wbShiftBlue)")
        }
        if case .kelvin(let kelvin) = settings.whiteBalance {
            if let table = layout.kelvinTable {
                guard let index = layout.kelvinIndex(for: kelvin) else {
                    throw CameraError.unsupportedValue(field: "Kelvin", value: "\(kelvin) K (this camera takes \(table.map(String.init).joined(separator: ", ")))")
                }
                try put(fields.kelvin, index)
            } else {
                guard (2500...10000).contains(kelvin), kelvin % 10 == 0 else { throw CameraError.valueOutOfRange(field: "Kelvin", value: "\(kelvin)") }
                try put(fields.kelvin, kelvin & 0xFF)
                try put(fields.kelvin + 1, kelvin >> 8)
            }
        }
        _ = record
    }

    private static func putMono(_ settings: RecipeSettings, layout: CameraLayout, put: (Int, Int) throws -> Void) throws {
        guard settings.film.isMonochrome else {
            guard settings.monoWarmCool == 0, settings.monoMagentaGreen == 0 else {
                throw CameraError.valueOutOfRange(field: "Monochromatic Color", value: "only for black-and-white films")
            }
            return
        }
        let fields = layout.fields
        guard let warm = fields.monoWarmCool, let green = fields.monoMagentaGreen else {
            if settings.monoWarmCool != 0 || settings.monoMagentaGreen != 0 {
                throw CameraError.unsupportedValue(field: "Monochromatic Color", value: "this camera can’t store it")
            }
            return
        }
        if layout.mono == .neutralOnly, settings.monoWarmCool != 0 || settings.monoMagentaGreen != 0 {
            throw CameraError.unsupportedValue(field: "Monochromatic Color", value: "this camera only keeps a neutral tint")
        }
        try put(warm, layout.encodeMono(try ranged(settings.monoWarmCool, layout.writableMono, "Monochromatic Color WC")))
        try put(green, layout.encodeMono(try ranged(settings.monoMagentaGreen, layout.writableMono, "Monochromatic Color MG")))
    }

    private static func code<K: Hashable>(_ table: [K: UInt8], _ key: K, _ field: String, _ label: String) throws -> UInt8 {
        guard let byte = table[key] else { throw CameraError.unsupportedValue(field: field, value: label) }
        return byte
    }

    private static func ranged(_ value: Int, _ range: ClosedRange<Int>, _ field: String) throws -> Int {
        guard range.contains(value) else { throw CameraError.valueOutOfRange(field: field, value: "\(value)") }
        return value
    }

    private static func tone(_ value: Double, _ field: String, _ layout: CameraLayout) throws -> Int {
        if layout.tones == .wholeSteps {
            guard value == value.rounded(), (-2.0...4.0).contains(value) else {
                throw CameraError.valueOutOfRange(field: field, value: "\(value) (this camera takes whole steps)")
            }
            return layout.encodeTone(value)
        }
        let doubled = value * 2
        guard doubled == doubled.rounded(), (-2.0...4.0).contains(value) else { throw CameraError.valueOutOfRange(field: field, value: "\(value)") }
        return layout.encodeTone(value)
    }

    // MARK: Decode

    /// Reads one slot. Throws `unexpectedLayout` for any byte the tables don't know: that means the file
    /// isn't laid out the way this app believes, and nothing should be written to this camera.
    static func decode(slot: Int, in bytes: [UInt8], layout: CameraLayout) throws -> Decoded {
        if let flags = layout.inUseFlags {
            let flag = bytes[flags + slot - 1]
            guard flag <= 1 else { throw unexpected(slot, "in-use flag", flag) }
            if flag == 0 { return .empty }
        } else if layout.bank(slot).allSatisfy({ bytes[$0] == 0 }) {
            // These layouts have no in-use flags. A zeroed bank is an unused slot, not a recipe.
            return .empty
        }
        let record = layout.record(slot)
        let fields = layout.fields
        func at(_ offset: Int) -> UInt8 { bytes[record + offset] }
        func known<V>(_ value: V?, _ what: String, _ offset: Int) throws -> V {
            guard let value else { throw unexpected(slot, what, at(offset)) }
            return value
        }
        func upTo(_ limit: UInt8, _ what: String, _ offset: Int) throws -> Int {
            guard at(offset) <= limit else { throw unexpected(slot, what, at(offset)) }
            return Int(at(offset))
        }

        let name: String
        if let nameAt = fields.name {
            name = SlotName.decode((0..<layout.nameBytes).map { at(nameAt + $0) })
        } else {
            name = ""
        }
        let filmByte = at(fields.film)
        if layout.otherFilmCodes.contains(filmByte) { return .unreadable(name: name, reason: "Uses a film simulation this app can’t name") }
        let film = try known(layout.film(for: filmByte), "film", fields.film)
        var settings = RecipeSettings(film: film)
        settings.dynamicRange = try known(CameraLayout.dynamicRangeCodes.first { $0.value == at(fields.dynamicRange) }?.key, "dynamic range", fields.dynamicRange)
        if let rangePriority = fields.rangePriority {
            settings.dRangePriority = try known(CameraLayout.rangePriorityCodes[at(rangePriority)], "D-Range Priority", rangePriority)
        }
        settings.sharpness = 4 - (try upTo(8, "sharpness", fields.sharpness))
        settings.highlight = layout.decodeTone(try upTo(layout.toneLimit, "highlight", fields.highlight))
        settings.shadow = layout.decodeTone(try upTo(layout.toneLimit, "shadow", fields.shadow))
        settings.noiseReduction = try upTo(8, "noise reduction", fields.noiseReduction) - 4
        if let clarityAt = fields.clarity {
            let clarity = try upTo(UInt8(layout.clarityBias + 5), "clarity", clarityAt)
            guard clarity >= max(0, layout.clarityBias - 5) else { throw unexpected(slot, "clarity", at(clarityAt)) }
            settings.clarity = clarity - layout.clarityBias
        }
        settings.colorChrome = try known(CameraLayout.strengthCodes.first { $0.value == at(fields.colourChrome) }?.key, "colour chrome", fields.colourChrome)
        if let fxBlue = fields.fxBlue {
            settings.colorChromeBlue = try known(CameraLayout.strengthCodes.first { $0.value == at(fxBlue) }?.key, "FX blue", fxBlue)
        }
        if let smoothSkin = fields.smoothSkin {
            settings.smoothSkin = try known(CameraLayout.strengthCodes.first { $0.value == at(smoothSkin) }?.key, "smooth skin", smoothSkin)
        }
        settings.grain = try known(CameraLayout.grainCodes.first { $0.value == at(fields.grain) }?.key, "grain", fields.grain)
        if settings.grain != .off, let grainSize = fields.grainSize {
            settings.grainSize = try upTo(1, "grain size", grainSize) == 1 ? .large : .small
        }
        if film.isMonochrome, let warm = fields.monoWarmCool, let green = fields.monoMagentaGreen {
            settings.monoWarmCool = layout.decodeMono(try upTo(36, "mono warm-cool", warm))
            settings.monoMagentaGreen = layout.decodeMono(try upTo(36, "mono magenta-green", green))
        }

        let disputedColour = CameraLayout.disputedColourCodes.contains(at(fields.colour))
        if !disputedColour { settings.color = try known(CameraLayout.colourCodes.first { $0.value == at(fields.colour) }?.key, "colour", fields.colour) }
        let balanceByte = at(fields.whiteBalance)
        if layout.whiteBalances == nil, CameraLayout.customWhiteBalanceBytes.contains(balanceByte) {
            return .unreadable(name: name, reason: "Uses a custom white balance")
        }
        let balance = try known(layout.whiteBalanceTable.first { $0.byte == balanceByte }, "white balance", fields.whiteBalance)
        let kelvin: Int
        if layout.kelvinTable != nil {
            kelvin = layout.kelvinValue(at: Int(at(fields.kelvin))) ?? 0
            if balance.mode == .kelvin, layout.kelvinValue(at: Int(at(fields.kelvin))) == nil {
                throw unexpected(slot, "Kelvin", at(fields.kelvin))
            }
        } else {
            kelvin = Int(at(fields.kelvin)) | Int(at(fields.kelvin + 1)) << 8
            if balance.mode == .kelvin, !(2500...10000).contains(kelvin) { throw unexpected(slot, "Kelvin low byte", at(fields.kelvin)) }
        }
        settings.whiteBalance = WhiteBalance(mode: balance.mode, kelvin: kelvin)
        if let red = fields.wbShiftRed, let blue = fields.wbShiftBlue {
            settings.wbShiftRed = CameraLayout.shiftBias - (try upTo(18, "WB shift red", red + layout.wbShiftStride * balance.pair))
            settings.wbShiftBlue = CameraLayout.shiftBias - (try upTo(18, "WB shift blue", blue + layout.wbShiftStride * balance.pair))
        }

        if disputedColour { return .unreadable(name: name, reason: "Uses a Color value this app can’t read yet") }
        return .readable(name: name, settings: settings)
    }

    private static func unexpected(_ slot: Int, _ what: String, _ byte: UInt8) -> CameraError {
        .unexpectedLayout("C\(slot) \(what) reads \(byte)")
    }
}

public extension RecipeSettings {
    /// What the app can't send, for the user to set on the camera by hand.
    var manualSteps: [String] {
        dRangePriority == .off ? [] : ["Set D-Range Priority to \(dRangePriority.rawValue) on the camera after sending. The app always sends it as Off."]
    }

    /// The form this app writes: no grain size without grain, no mono tint on colour films,
    /// neutral Color on black-and-white films (the camera ignores it), and D-Range Priority Off
    /// (the only value whose byte is confirmed; see `manualSteps`).
    var asStored: RecipeSettings {
        var copy = self
        copy.dRangePriority = .off
        if copy.grain == .off { copy.grainSize = .small }
        if copy.film.isMonochrome { copy.color = 0 } else { copy.monoWarmCool = 0; copy.monoMagentaGreen = 0 }
        return copy
    }

    /// Why these settings can't be written to a slot, or nil when they can. Never touches a camera.
    func writeRefusal(overUSB: Bool, layout: CameraLayout = CameraLayouts.xt30III, firmware: String = "") -> String? {
        do {
            if overUSB { _ = try USBSlotCodec.writes(for: asStored, name: layout.fields.name == nil ? "" : "A", layout: layout, firmware: firmware) }
            else { _ = try SlotCodec.writes(for: asStored, name: layout.fields.name == nil ? "" : "A", slot: 1, layout: layout, firmware: firmware) }
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}
