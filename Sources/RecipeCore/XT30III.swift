import Foundation

/// The X-T30 III layout, kept as named constants so existing tests and sample files stay readable.
/// Offsets come from FujiPic's layout table.
public enum XT30III {
    public static var layout: CameraLayout { CameraLayouts.xt30III }
    public static var fileSize: Int { layout.fileSize }
    static var checksum: Int { layout.checksum }
    static var inUseFlags: Int { layout.inUseFlags! }
    static var firstBank: Int { layout.firstBank }
    static var bankSize: Int { layout.bankSize }
    static var recordOrigin: Int { layout.recordOrigin }
    public static var slotCount: Int { layout.slotCount }
    static var nameBytes: Int { layout.nameBytes }
    static var changesByItself: [ClosedRange<Int>] { layout.changesByItself }

    enum Field {
        static var film: Int { layout.fields.film }
        static var dynamicRange: Int { layout.fields.dynamicRange }
        static var rangePriority: Int { layout.fields.rangePriority! }
        static var colour: Int { layout.fields.colour }
        static var sharpness: Int { layout.fields.sharpness }
        static var highlight: Int { layout.fields.highlight }
        static var shadow: Int { layout.fields.shadow }
        static var colourChrome: Int { layout.fields.colourChrome }
        static var fxBlue: Int { layout.fields.fxBlue! }
        static var grain: Int { layout.fields.grain }
        static var grainSize: Int { layout.fields.grainSize! }
        static var smoothSkin: Int { layout.fields.smoothSkin! }
        static var monoWarmCool: Int { layout.fields.monoWarmCool! }
        static var monoMagentaGreen: Int { layout.fields.monoMagentaGreen! }
        static var noiseReduction: Int { layout.fields.noiseReduction }
        static var clarity: Int { layout.fields.clarity! }
        static var whiteBalance: Int { layout.fields.whiteBalance }
        static var wbShiftRed: Int { layout.fields.wbShiftRed! }
        static var wbShiftBlue: Int { layout.fields.wbShiftBlue! }
        static var wbShiftStride: Int { layout.wbShiftStride }
        static var kelvin: Int { layout.fields.kelvin }
        static var name: Int { layout.fields.name! }
    }

    static func bank(_ slot: Int) -> Range<Int> { layout.bank(slot) }
    static func record(_ slot: Int) -> Int { layout.record(slot) }

    static var filmCodes: [FilmSimulation: UInt8] { layout.filmCodes }
    static let colourCodes = CameraLayout.colourCodes
    static let disputedColourCodes = CameraLayout.disputedColourCodes
    static var whiteBalanceCodes: [(mode: WhiteBalanceMode, byte: UInt8, pair: Int)] {
        layout.whiteBalanceTable.map { ($0.mode, $0.byte, $0.pair) }
    }
    static let customWhiteBalanceBytes = CameraLayout.customWhiteBalanceBytes
    static let dynamicRangeCodes = CameraLayout.dynamicRangeCodes
    static let rangePriorityOff = CameraLayout.rangePriorityOff
    static let rangePriorityCodes = CameraLayout.rangePriorityCodes
    static let strengthCodes = CameraLayout.strengthCodes
    static let grainCodes = CameraLayout.grainCodes
    static var clarityBias: Int { layout.clarityBias }
    static let monoBias = 18
    static let shiftBias = CameraLayout.shiftBias
    static var writableMono: ClosedRange<Int> { layout.writableMono }
}
