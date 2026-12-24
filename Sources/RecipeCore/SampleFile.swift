import Foundation

/// A made-up settings file for trying the editor without a camera: a valid header and
/// in-use slots holding a plain Provia look. It is NOT a real camera file; everything outside
/// the header and slots is zero.
public enum SampleFile {
    public static func make(checksum: UInt32 = 0x0000_4000) throws -> BackupFile {
        try BackupFile(validating: Data(try bytes(checksum: checksum)))
    }

    public static func make(layout: CameraLayout, checksum: UInt32 = 0x0000_4000) throws -> BackupFile {
        try BackupFile(validating: Data(try bytes(layout: layout, checksum: checksum)), allowingUntestedModels: true)
    }

    static func bytes(checksum: UInt32) throws -> [UInt8] {
        try bytes(layout: CameraLayouts.xt30III, checksum: checksum)
    }

    static func bytes(layout: CameraLayout, checksum: UInt32) throws -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: layout.fileSize)
        bytes.replaceSubrange(0..<16, with: Array(BackupFile.magic.utf8))
        bytes.replaceSubrange(16..<20, with: Array(BackupFile.version.utf8))
        let model = Array(layout.model.utf8)
        bytes.replaceSubrange(0x14..<(0x14 + model.count), with: model)
        bytes.replaceSubrange(0x98..<0x9C, with: Framing.le32(0xA8))
        bytes.replaceSubrange(0xA0..<0xA4, with: Framing.le32(UInt32(layout.fileSize - 0xA8)))
        bytes.replaceSubrange(layout.checksum..<(layout.checksum + 4), with: Framing.le32(checksum))
        let pairs = (layout.whiteBalanceTable.map(\.pair).max() ?? -1) + 1
        for slot in 1...layout.slotCount {
            if let flags = layout.inUseFlags { bytes[flags + slot - 1] = 1 }
            let name = layout.fields.name == nil ? "A" : "SLOT \(slot)"
            for (offset, value) in try SlotCodec.writes(for: RecipeSettings(film: .provia), name: name, slot: slot, layout: layout) {
                bytes[offset] = value
            }
            if let red = layout.fields.wbShiftRed, let blue = layout.fields.wbShiftBlue {
                for pair in 0..<pairs {
                    bytes[layout.record(slot) + red + layout.wbShiftStride * pair] = 9
                    bytes[layout.record(slot) + blue + layout.wbShiftStride * pair] = 9
                }
            }
            if let clarity = layout.fields.clarity {
                bytes[layout.record(slot) + clarity] = UInt8(layout.clarityBias)
            }
            if let warm = layout.fields.monoWarmCool { bytes[layout.record(slot) + warm] = 18 }
            if let green = layout.fields.monoMagentaGreen { bytes[layout.record(slot) + green] = 18 }
        }
        return bytes
    }
}
