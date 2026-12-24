import Foundation

/// A made-up X-T30 III settings file for trying the editor without a camera: a valid header and
/// seven in-use slots holding a plain Provia look. It is NOT a real camera file; everything outside
/// the header and slots is zero.
public enum SampleFile {
    public static func make(checksum: UInt32 = 0x0000_4000) throws -> BackupFile {
        try BackupFile(validating: Data(try bytes(checksum: checksum)))
    }

    static func bytes(checksum: UInt32) throws -> [UInt8] {
        typealias L = XT30III
        var bytes = [UInt8](repeating: 0, count: L.fileSize)
        bytes.replaceSubrange(0..<16, with: Array(BackupFile.magic.utf8))
        bytes.replaceSubrange(16..<20, with: Array(BackupFile.version.utf8))
        bytes.replaceSubrange(0x14..<(0x14 + 9), with: Array(BackupFile.expectedModel.utf8))
        bytes.replaceSubrange(0x98..<0x9C, with: Framing.le32(0xA8))
        bytes.replaceSubrange(0xA0..<0xA4, with: Framing.le32(UInt32(L.fileSize - 0xA8)))
        bytes.replaceSubrange(L.checksum..<(L.checksum + 4), with: Framing.le32(checksum))
        for slot in 1...L.slotCount {
            bytes[L.inUseFlags + slot - 1] = 1
            for (offset, value) in try SlotCodec.writes(for: RecipeSettings(film: .provia), name: "SLOT \(slot)", slot: slot) { bytes[offset] = value }
            // Every white-balance mode keeps its own shift entry; neutral is stored as 9.
            for pair in 0..<14 {
                bytes[L.record(slot) + L.Field.wbShiftRed + L.Field.wbShiftStride * pair] = 9
                bytes[L.record(slot) + L.Field.wbShiftBlue + L.Field.wbShiftStride * pair] = 9
            }
        }
        return bytes
    }
}
