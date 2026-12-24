import Foundation

/// One camera settings-file layout from FujiPic's table. Offsets are into that camera's backup.
public struct CameraLayout: Equatable, Sendable {
    public let id: String
    public let model: String
    public let fileSize: Int
    public let slotCount: Int
    public let tested: Bool
    public let writable: Bool
    public let checksum: Int
    public let inUseFlags: Int?
    public let firstBank: Int
    public let bankSize: Int
    public let recordOrigin: Int
    public let fields: Fields
    public let wbShiftStride: Int
    public let nameBytes: Int
    public let filmCodes: [FilmSimulation: UInt8]
    public let otherFilmCodes: Set<UInt8>
    public let changesByItself: [ClosedRange<Int>]
    public let tones: Tones
    public let mono: Mono
    public let clarityBias: Int
    public let whiteBalances: [WhiteBalanceEntry]?
    public let kelvinTable: [Int]?
    public let realaMinimumFirmware: Int?
    public let requireRangePriorityOff: Bool
    public let restore: Restore

    public struct Fields: Equatable, Sendable {
        public let film: Int
        public let dynamicRange: Int
        public let rangePriority: Int?
        public let colour: Int
        public let sharpness: Int
        public let highlight: Int
        public let shadow: Int
        public let colourChrome: Int
        public let fxBlue: Int?
        public let grain: Int
        public let grainSize: Int?
        public let smoothSkin: Int?
        public let monoWarmCool: Int?
        public let monoMagentaGreen: Int?
        public let noiseReduction: Int
        public let clarity: Int?
        public let whiteBalance: Int
        public let wbShiftRed: Int?
        public let wbShiftBlue: Int?
        public let kelvin: Int
        public let name: Int?
        public let heifFormat: Int?
    }

    public struct WhiteBalanceEntry: Equatable, Sendable {
        public let mode: WhiteBalanceMode
        public let byte: UInt8
        public let pair: Int
    }

    public struct Restore: Equatable, Sendable {
        public let reconnect: Bool
        public let firstAskSeconds: Double
        public let askEverySeconds: Double
        public let asks: Int
        public let answerTimeoutSeconds: Double
    }

    public enum Tones: String, Equatable, Sendable { case halves, wholeSteps }
    public enum Mono: String, Equatable, Sendable { case plus18, minus18, neutralOnly }

    public var checksumBytes: Range<Int> { checksum..<(checksum + 4) }
    public var maxNameLength: Int { min(SlotName.maxLength, max(1, nameBytes - 1)) }
    public var writableMono: ClosedRange<Int> { mono == .neutralOnly ? 0...0 : -9...9 }

    public func bank(_ slot: Int) -> Range<Int> {
        let start = firstBank + (slot - 1) * bankSize
        return start..<(start + bankSize)
    }

    public func record(_ slot: Int) -> Int { bank(slot).lowerBound + recordOrigin }

    /// Colour −2…−4 stay unconfirmed: FujiPic and FujiKit disagree on those bytes.
    public static let colourCodes: [Int: UInt8] = [0: 0, 1: 6, 2: 5, 3: 4, 4: 3, -1: 8]
    public static let disputedColourCodes: Set<UInt8> = [7, 9, 10, 11]
    public static let dynamicRangeCodes: [DynamicRange: UInt8] = [.auto: 0, .dr100: 1, .dr200: 2, .dr400: 3]
    public static let rangePriorityOff: UInt8 = 4
    public static let rangePriorityCodes: [UInt8: DRangePriority] = [4: .off, 3: .weak, 2: .strong, 0: .auto]
    public static let strengthCodes: [Strength: UInt8] = [.off: 0, .weak: 1, .strong: 2]
    public static let grainCodes: [Strength: UInt8] = [.off: 2, .weak: 1, .strong: 0]
    public static let shiftBias = 9
    public static let modernWhiteBalances: [WhiteBalanceEntry] = [
        WhiteBalanceEntry(mode: .auto, byte: 0, pair: 0),
        WhiteBalanceEntry(mode: .autoWhitePriority, byte: 1, pair: 1),
        WhiteBalanceEntry(mode: .autoAmbiencePriority, byte: 2, pair: 2),
        WhiteBalanceEntry(mode: .daylight, byte: 3, pair: 7),
        WhiteBalanceEntry(mode: .shade, byte: 4, pair: 8),
        WhiteBalanceEntry(mode: .fluorescent1, byte: 5, pair: 9),
        WhiteBalanceEntry(mode: .fluorescent2, byte: 6, pair: 10),
        WhiteBalanceEntry(mode: .fluorescent3, byte: 7, pair: 11),
        WhiteBalanceEntry(mode: .incandescent, byte: 8, pair: 12),
        WhiteBalanceEntry(mode: .underwater, byte: 9, pair: 13),
        WhiteBalanceEntry(mode: .kelvin, byte: 10, pair: 6),
    ]
    public static let customWhiteBalanceBytes: ClosedRange<UInt8> = 11...13

    public var whiteBalanceTable: [WhiteBalanceEntry] { whiteBalances ?? Self.modernWhiteBalances }

    public func film(for byte: UInt8) -> FilmSimulation? { filmCodes.first { $0.value == byte }?.key }

    public func encodeTone(_ value: Double) -> Int {
        tones == .halves ? Int(value * 2) + 4 : Int(value) + 2
    }

    public func decodeTone(_ raw: Int) -> Double {
        tones == .halves ? Double(raw) / 2 - 2 : Double(raw) - 2
    }

    public var toneLimit: UInt8 { tones == .halves ? 12 : 6 }

    public func encodeMono(_ value: Int) -> Int {
        switch mono {
        case .plus18, .neutralOnly: value + 18
        case .minus18: 18 - value
        }
    }

    public func decodeMono(_ raw: Int) -> Int {
        switch mono {
        case .plus18, .neutralOnly: raw - 18
        case .minus18: 18 - raw
        }
    }

    public func kelvinIndex(for kelvin: Int) -> Int? { kelvinTable?.firstIndex(of: kelvin) }

    public func kelvinValue(at index: Int) -> Int? {
        guard let table = kelvinTable, table.indices.contains(index) else { return nil }
        return table[index]
    }

    /// Firmware "4.32" or "4" meets a minimum of 4. Unknown firmware fails a required minimum.
    public func allowsReala(firmware: String) -> Bool {
        guard let minimum = realaMinimumFirmware else { return true }
        guard let major = firmware.split(separator: ".").first.flatMap({ Int($0) }) else { return false }
        return major >= minimum
    }
}

/// White-balance modes stored in a settings file. Shared by every layout.
public enum WhiteBalanceMode: Equatable, Sendable {
    case auto, autoWhitePriority, autoAmbiencePriority, daylight, shade
    case fluorescent1, fluorescent2, fluorescent3, incandescent, underwater, kelvin
}

extension WhiteBalance {
    public var mode: WhiteBalanceMode {
        switch self {
        case .auto: .auto
        case .autoWhitePriority: .autoWhitePriority
        case .autoAmbiencePriority: .autoAmbiencePriority
        case .daylight: .daylight
        case .shade: .shade
        case .fluorescent1: .fluorescent1
        case .fluorescent2: .fluorescent2
        case .fluorescent3: .fluorescent3
        case .incandescent: .incandescent
        case .underwater: .underwater
        case .kelvin: .kelvin
        }
    }

    init(mode: WhiteBalanceMode, kelvin: Int) {
        switch mode {
        case .auto: self = .auto
        case .autoWhitePriority: self = .autoWhitePriority
        case .autoAmbiencePriority: self = .autoAmbiencePriority
        case .daylight: self = .daylight
        case .shade: self = .shade
        case .fluorescent1: self = .fluorescent1
        case .fluorescent2: self = .fluorescent2
        case .fluorescent3: self = .fluorescent3
        case .incandescent: self = .incandescent
        case .underwater: self = .underwater
        case .kelvin: self = .kelvin(kelvin)
        }
    }
}

/// The 24 layouts FujiPic ships, keyed by model name and file size.
public enum CameraLayouts {
    public static let all: [CameraLayout] = load()
    public static let models: [String] = Array(Set(all.map(\.model))).sorted()

    public static func squash(_ model: String) -> String { model.uppercased().filter { !$0.isWhitespace } }

    public static func layouts(for model: String) -> [CameraLayout] {
        let key = squash(model)
        return all.filter { squash($0.model) == key }
    }

    public static func layout(model: String, fileSize: Int) -> CameraLayout? {
        layouts(for: model).first { $0.fileSize == fileSize }
    }

    public static func isKnown(model: String) -> Bool { !layouts(for: model).isEmpty }

    public static func isTested(model: String) -> Bool { layouts(for: model).contains(where: \.tested) }

    public static func fileSizes(for model: String) -> [Int] { layouts(for: model).map(\.fileSize) }

    public static func slotCount(for model: String) -> Int { layouts(for: model).map(\.slotCount).max() ?? 7 }

    /// USB never sees the settings file, so dual-size models use the layout that stores the fewest fields.
    public static func usbLayout(for model: String) -> CameraLayout? {
        layouts(for: model).min { storedFieldCount($0) < storedFieldCount($1) }
    }

    private static func storedFieldCount(_ layout: CameraLayout) -> Int {
        let fields = layout.fields
        return [fields.rangePriority, fields.fxBlue, fields.grainSize, fields.smoothSkin, fields.monoWarmCool,
                fields.clarity, fields.wbShiftRed, fields.name].compactMap { $0 }.count
    }

    public static let xt30III: CameraLayout = layout(model: "X-T30 III", fileSize: 70_524)!

    private static func load() -> [CameraLayout] {
        guard let url = Bundle.module.url(forResource: "camera-layouts", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let document = try? JSONDecoder().decode(Document.self, from: data) else {
            fatalError("camera-layouts.json is missing from RecipeCore")
        }
        return document.cameras.map(CameraLayout.init)
    }

    struct Document: Decodable { let cameras: [RawCamera] }

    struct RawCamera: Decodable {
        let id, model: String
        let fileSize, slotCount, checksum, firstBank, bankSize, recordOrigin, wbShiftStride, nameBytes, clarityBias: Int
        let tested, writable, requireRangePriorityOff: Bool
        let inUseFlags: Int?
        let fieldsFromTheRecord: RawFields
        let filmCodes: [String: Int]
        let otherFilmCodes: [Int]
        let changesByItself: [[Int]]
        let tones, mono: String
        let whiteBalances: [String: RawBalance]?
        let kelvinTable: [Int]?
        let realaMinimumFirmware: Int?
        let restore: CameraLayout.Restore
    }

    struct RawFields: Decodable {
        let film, dynamicRange, colour, sharpness, highlight, shadow, colourChrome, grain, noiseReduction, whiteBalance, kelvin: Int
        let rangePriority, fxBlue, grainSize, smoothSkin, monoWarmCool, monoMagentaGreen, clarity: Int?
        let wbShiftRed, wbShiftBlue, name, heifFormat: Int?
    }

    struct RawBalance: Decodable { let stored, shiftPair: Int }
}

extension CameraLayout.Restore: Decodable {}

private extension CameraLayout {
    init(_ raw: CameraLayouts.RawCamera) {
        id = raw.id
        model = raw.model
        fileSize = raw.fileSize
        slotCount = raw.slotCount
        tested = raw.tested
        writable = raw.writable
        checksum = raw.checksum
        inUseFlags = raw.inUseFlags
        firstBank = raw.firstBank
        bankSize = raw.bankSize
        recordOrigin = raw.recordOrigin
        fields = Fields(
            film: raw.fieldsFromTheRecord.film, dynamicRange: raw.fieldsFromTheRecord.dynamicRange,
            rangePriority: raw.fieldsFromTheRecord.rangePriority, colour: raw.fieldsFromTheRecord.colour,
            sharpness: raw.fieldsFromTheRecord.sharpness, highlight: raw.fieldsFromTheRecord.highlight,
            shadow: raw.fieldsFromTheRecord.shadow, colourChrome: raw.fieldsFromTheRecord.colourChrome,
            fxBlue: raw.fieldsFromTheRecord.fxBlue, grain: raw.fieldsFromTheRecord.grain,
            grainSize: raw.fieldsFromTheRecord.grainSize, smoothSkin: raw.fieldsFromTheRecord.smoothSkin,
            monoWarmCool: raw.fieldsFromTheRecord.monoWarmCool, monoMagentaGreen: raw.fieldsFromTheRecord.monoMagentaGreen,
            noiseReduction: raw.fieldsFromTheRecord.noiseReduction, clarity: raw.fieldsFromTheRecord.clarity,
            whiteBalance: raw.fieldsFromTheRecord.whiteBalance, wbShiftRed: raw.fieldsFromTheRecord.wbShiftRed,
            wbShiftBlue: raw.fieldsFromTheRecord.wbShiftBlue, kelvin: raw.fieldsFromTheRecord.kelvin,
            name: raw.fieldsFromTheRecord.name, heifFormat: raw.fieldsFromTheRecord.heifFormat
        )
        wbShiftStride = raw.wbShiftStride
        nameBytes = raw.nameBytes
        filmCodes = Dictionary(uniqueKeysWithValues: raw.filmCodes.compactMap { name, code in
            FilmSimulation(rawValue: name).map { ($0, UInt8(code)) }
        })
        otherFilmCodes = Set(raw.otherFilmCodes.map(UInt8.init))
        changesByItself = raw.changesByItself.compactMap { pair in
            pair.count == 2 ? pair[0]...pair[1] : nil
        }
        tones = Tones(rawValue: raw.tones) ?? .halves
        mono = Mono(rawValue: raw.mono) ?? .plus18
        clarityBias = raw.clarityBias
        whiteBalances = raw.whiteBalances.map { table in
            table.compactMap { name, value in
                Self.mode(named: name).map { WhiteBalanceEntry(mode: $0, byte: UInt8(value.stored), pair: value.shiftPair) }
            }
        }
        kelvinTable = raw.kelvinTable
        realaMinimumFirmware = raw.realaMinimumFirmware
        requireRangePriorityOff = raw.requireRangePriorityOff
        restore = raw.restore
    }

    static func mode(named name: String) -> WhiteBalanceMode? {
        switch name {
        case "Auto": .auto
        case "Daylight": .daylight
        case "Shade": .shade
        case "Fluorescent 1": .fluorescent1
        case "Fluorescent 2": .fluorescent2
        case "Fluorescent 3": .fluorescent3
        case "Incandescent": .incandescent
        case "Underwater": .underwater
        case "Kelvin": .kelvin
        default: nil
        }
    }
}
