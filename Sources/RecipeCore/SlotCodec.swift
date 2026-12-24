import Foundation

/// Turns one slot's bytes into menu values and back. Works on a plain byte array; never touches a camera.
enum SlotCodec {
    typealias L = XT30III
    typealias F = XT30III.Field

    enum Decoded: Equatable {
        case empty
        case readable(name: String, settings: RecipeSettings)
        /// Valid on the camera, but holds something this app can't show or rewrite (custom white balance, a disputed colour code).
        case unreadable(name: String, reason: String)
    }

    // MARK: Encode

    /// The single-byte writes that put `settings` and `name` into `slot`, keyed by absolute file offset.
    static func writes(for settings: RecipeSettings, name: String, slot: Int) throws -> [Int: UInt8] {
        let record = L.record(slot)
        var writes: [Int: UInt8] = [:]
        func put(_ offset: Int, _ value: Int) { writes[record + offset] = UInt8(value) }

        put(F.film, Int(try code(L.filmCodes, settings.film, "Film simulation", settings.film.rawValue)))
        put(F.dynamicRange, Int(try code(L.dynamicRangeCodes, settings.dynamicRange, "Dynamic range", settings.dynamicRange.rawValue)))
        guard settings.dRangePriority == .off else {
            throw CameraError.unsupportedValue(field: "D-Range Priority", value: settings.dRangePriority.rawValue)
        }
        put(F.rangePriority, Int(L.rangePriorityOff))
        guard let colour = L.colourCodes[settings.color] else {
            guard (-4...4).contains(settings.color) else { throw CameraError.valueOutOfRange(field: "Color", value: "\(settings.color)") }
            throw CameraError.unsupportedValue(field: "Color", value: "\(settings.color)")
        }
        put(F.colour, Int(colour))
        put(F.sharpness, 4 - (try ranged(settings.sharpness, -4...4, "Sharpness")))
        put(F.highlight, try tone(settings.highlight, "Highlight"))
        put(F.shadow, try tone(settings.shadow, "Shadow"))
        put(F.noiseReduction, try ranged(settings.noiseReduction, -4...4, "Noise Reduction") + 4)
        put(F.clarity, try ranged(settings.clarity, -5...5, "Clarity") + L.clarityBias)
        put(F.colourChrome, Int(L.strengthCodes[settings.colorChrome] ?? 0))
        put(F.fxBlue, Int(L.strengthCodes[settings.colorChromeBlue] ?? 0))
        put(F.smoothSkin, Int(L.strengthCodes[settings.smoothSkin] ?? 0))
        put(F.grain, Int(L.grainCodes[settings.grain] ?? 2))
        if settings.grain != .off { put(F.grainSize, settings.grainSize == .large ? 1 : 0) }
        try putWhiteBalance(settings, put)
        try putMono(settings, put)
        for (index, byte) in try SlotName.encode(name, fieldBytes: L.nameBytes).enumerated() { put(F.name + index, Int(byte)) }
        return writes
    }

    private static func putWhiteBalance(_ settings: RecipeSettings, _ put: (Int, Int) -> Void) throws {
        guard let entry = L.whiteBalanceCodes.first(where: { $0.mode == settings.whiteBalance.mode }) else {
            throw CameraError.unsupportedValue(field: "White balance", value: settings.whiteBalance.label)
        }
        put(F.whiteBalance, Int(entry.byte))
        put(F.wbShiftRed + F.wbShiftStride * entry.pair, L.shiftBias - (try ranged(settings.wbShiftRed, -9...9, "WB shift red")))
        put(F.wbShiftBlue + F.wbShiftStride * entry.pair, L.shiftBias - (try ranged(settings.wbShiftBlue, -9...9, "WB shift blue")))
        if case .kelvin(let kelvin) = settings.whiteBalance {
            guard (2500...10000).contains(kelvin), kelvin % 10 == 0 else { throw CameraError.valueOutOfRange(field: "Kelvin", value: "\(kelvin)") }
            put(F.kelvin, kelvin & 0xFF)
            put(F.kelvin + 1, kelvin >> 8)
        }
    }

    private static func putMono(_ settings: RecipeSettings, _ put: (Int, Int) -> Void) throws {
        guard settings.film.isMonochrome else {
            guard settings.monoWarmCool == 0, settings.monoMagentaGreen == 0 else {
                throw CameraError.valueOutOfRange(field: "Monochromatic Color", value: "only for black-and-white films")
            }
            return
        }
        put(F.monoWarmCool, try ranged(settings.monoWarmCool, L.writableMono, "Monochromatic Color WC") + L.monoBias)
        put(F.monoMagentaGreen, try ranged(settings.monoMagentaGreen, L.writableMono, "Monochromatic Color MG") + L.monoBias)
    }

    private static func code<K: Hashable>(_ table: [K: UInt8], _ key: K, _ field: String, _ label: String) throws -> UInt8 {
        guard let byte = table[key] else { throw CameraError.unsupportedValue(field: field, value: label) }
        return byte
    }

    private static func ranged(_ value: Int, _ range: ClosedRange<Int>, _ field: String) throws -> Int {
        guard range.contains(value) else { throw CameraError.valueOutOfRange(field: field, value: "\(value)") }
        return value
    }

    private static func tone(_ value: Double, _ field: String) throws -> Int {
        let doubled = value * 2
        guard doubled == doubled.rounded(), (-2.0...4.0).contains(value) else { throw CameraError.valueOutOfRange(field: field, value: "\(value)") }
        return Int(doubled) + 4
    }

    // MARK: Decode

    /// Reads one slot. Throws `unexpectedLayout` for any byte the tables don't know: that means the file
    /// isn't laid out the way this app believes, and nothing should be written to this camera.
    static func decode(slot: Int, in bytes: [UInt8]) throws -> Decoded {
        let flag = bytes[L.inUseFlags + slot - 1]
        guard flag <= 1 else { throw unexpected(slot, "in-use flag", flag) }
        if flag == 0 { return .empty }
        let record = L.record(slot)
        func at(_ offset: Int) -> UInt8 { bytes[record + offset] }
        func known<V>(_ value: V?, _ what: String, _ offset: Int) throws -> V {
            guard let value else { throw unexpected(slot, what, at(offset)) }
            return value
        }
        func upTo(_ limit: UInt8, _ what: String, _ offset: Int) throws -> Int {
            guard at(offset) <= limit else { throw unexpected(slot, what, at(offset)) }
            return Int(at(offset))
        }

        let name = SlotName.decode((0..<L.nameBytes).map { at(F.name + $0) })
        let film = try known(L.filmCodes.first { $0.value == at(F.film) }?.key, "film", F.film)
        var settings = RecipeSettings(film: film)
        settings.dynamicRange = try known(L.dynamicRangeCodes.first { $0.value == at(F.dynamicRange) }?.key, "dynamic range", F.dynamicRange)
        settings.dRangePriority = try known(L.rangePriorityCodes[at(F.rangePriority)], "D-Range Priority", F.rangePriority)
        settings.sharpness = 4 - (try upTo(8, "sharpness", F.sharpness))
        settings.highlight = Double(try upTo(12, "highlight", F.highlight)) / 2 - 2
        settings.shadow = Double(try upTo(12, "shadow", F.shadow)) / 2 - 2
        settings.noiseReduction = try upTo(8, "noise reduction", F.noiseReduction) - 4
        let clarity = try upTo(11, "clarity", F.clarity)
        guard clarity >= 1 else { throw unexpected(slot, "clarity", at(F.clarity)) }
        settings.clarity = clarity - L.clarityBias
        settings.colorChrome = try known(L.strengthCodes.first { $0.value == at(F.colourChrome) }?.key, "colour chrome", F.colourChrome)
        settings.colorChromeBlue = try known(L.strengthCodes.first { $0.value == at(F.fxBlue) }?.key, "FX blue", F.fxBlue)
        settings.smoothSkin = try known(L.strengthCodes.first { $0.value == at(F.smoothSkin) }?.key, "smooth skin", F.smoothSkin)
        settings.grain = try known(L.grainCodes.first { $0.value == at(F.grain) }?.key, "grain", F.grain)
        if settings.grain != .off { settings.grainSize = try upTo(1, "grain size", F.grainSize) == 1 ? .large : .small }
        if film.isMonochrome {
            settings.monoWarmCool = try upTo(36, "mono warm-cool", F.monoWarmCool) - L.monoBias
            settings.monoMagentaGreen = try upTo(36, "mono magenta-green", F.monoMagentaGreen) - L.monoBias
        }

        let disputedColour = L.disputedColourCodes.contains(at(F.colour))
        if !disputedColour { settings.color = try known(L.colourCodes.first { $0.value == at(F.colour) }?.key, "colour", F.colour) }
        if L.customWhiteBalanceBytes.contains(at(F.whiteBalance)) { return .unreadable(name: name, reason: "Uses a custom white balance") }
        let balance = try known(L.whiteBalanceCodes.first { $0.byte == at(F.whiteBalance) }, "white balance", F.whiteBalance)
        let kelvin = Int(at(F.kelvin)) | Int(at(F.kelvin + 1)) << 8
        if balance.mode == .kelvin, !(2500...10000).contains(kelvin) { throw unexpected(slot, "Kelvin low byte", at(F.kelvin)) }
        settings.whiteBalance = WhiteBalance(mode: balance.mode, kelvin: kelvin)
        settings.wbShiftRed = L.shiftBias - (try upTo(18, "WB shift red", F.wbShiftRed + F.wbShiftStride * balance.pair))
        settings.wbShiftBlue = L.shiftBias - (try upTo(18, "WB shift blue", F.wbShiftBlue + F.wbShiftStride * balance.pair))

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
    func writeRefusal(overUSB: Bool) -> String? {
        do {
            if overUSB { _ = try USBSlotCodec.writes(for: asStored, name: "A") }
            else { _ = try SlotCodec.writes(for: asStored, name: "A", slot: 1) }
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}
