import Foundation

/// Where things live in the X-T30 III settings file, and how menu values map to bytes.
/// Offsets come from FujiPic 1.2.42's layout table; value codes from its patcher, cross-checked
/// against the open-source FujiKit reference. Not yet confirmed on hardware by this app.
public enum XT30III {
    public static let fileSize = 70_524
    static let checksum = 288
    static let inUseFlags = 3008
    static let firstBank = 63_356
    static let bankSize = 1024
    static let recordOrigin = 132
    public static let slotCount = 7
    static let nameBytes = 26
    /// Bytes the camera changes without being asked. Ignored when comparing two reads.
    static let changesByItself: [ClosedRange<Int>] = [63_164...63_174, 63_268...63_270]

    /// Offsets relative to a slot's record.
    enum Field {
        static let film = 85, dynamicRange = 102, rangePriority = 104, colour = 105, sharpness = 107
        static let highlight = 109, shadow = 111, colourChrome = 113, fxBlue = 114
        static let grain = 115, grainSize = 116, smoothSkin = 117
        static let monoWarmCool = 100, monoMagentaGreen = 98, noiseReduction = 17, clarity = 22
        static let whiteBalance = -41, wbShiftRed = -39, wbShiftBlue = -37, wbShiftStride = 4
        static let kelvin = -124, name = 440
    }

    static func bank(_ slot: Int) -> Range<Int> {
        let start = firstBank + (slot - 1) * bankSize
        return start..<(start + bankSize)
    }

    static func record(_ slot: Int) -> Int { bank(slot).lowerBound + recordOrigin }

    static let filmCodes: [FilmSimulation: UInt8] = [
        .provia: 1, .astia: 2, .velvia: 4, .sepia: 6,
        .monochrome: 9, .monochromeR: 10, .monochromeYe: 11, .monochromeG: 12,
        .proNegStd: 13, .proNegHi: 14, .classicChrome: 15, .classicNeg: 16, .nostalgicNeg: 17,
        .realaAce: 18, .eterna: 19, .eternaBleachBypass: 20,
        .acros: 22, .acrosR: 23, .acrosYe: 24, .acrosG: 25,
    ]

    /// Colour −2…−4 is left out on purpose: FujiPic stores 7/9/10 and FujiKit expects 9/10/11.
    static let colourCodes: [Int: UInt8] = [0: 0, 1: 6, 2: 5, 3: 4, 4: 3, -1: 8]
    static let disputedColourCodes: Set<UInt8> = [7, 9, 10, 11]

    /// Stored byte and the index of the mode's own red/blue shift entry.
    static let whiteBalanceCodes: [(mode: WhiteBalanceMode, byte: UInt8, pair: Int)] = [
        (.auto, 0, 0), (.autoWhitePriority, 1, 1), (.autoAmbiencePriority, 2, 2), (.daylight, 3, 7), (.shade, 4, 8),
        (.fluorescent1, 5, 9), (.fluorescent2, 6, 10), (.fluorescent3, 7, 11), (.incandescent, 8, 12),
        (.underwater, 9, 13), (.kelvin, 10, 6),
    ]
    static let customWhiteBalanceBytes: ClosedRange<UInt8> = 11...13

    static let dynamicRangeCodes: [DynamicRange: UInt8] = [.auto: 0, .dr100: 1, .dr200: 2, .dr400: 3]
    static let rangePriorityOff: UInt8 = 4
    static let rangePriorityCodes: [UInt8: DRangePriority] = [4: .off, 3: .weak, 2: .strong, 0: .auto]
    static let strengthCodes: [Strength: UInt8] = [.off: 0, .weak: 1, .strong: 2]
    static let grainCodes: [Strength: UInt8] = [.off: 2, .weak: 1, .strong: 0]
    static let clarityBias = 6, monoBias = 18, shiftBias = 9
    static let writableMono = -9...9
}

enum WhiteBalanceMode: Equatable {
    case auto, autoWhitePriority, autoAmbiencePriority, daylight, shade
    case fluorescent1, fluorescent2, fluorescent3, incandescent, underwater, kelvin
}

extension WhiteBalance {
    var mode: WhiteBalanceMode {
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
