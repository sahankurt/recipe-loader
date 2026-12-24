import Foundation

/// How the settings file travels over Bluetooth: 120-byte pieces, each prefixed with
/// `u16 sequence | u32 length`. The last piece is numbered 0xFFFF and ends with a 16-bit byte sum.
public enum Framing {
    public static let chunkSize = 120
    static let lastSequence: UInt16 = 0xFFFF
    /// Order in which compression levels are tried when packing an edited file.
    static let levels: [Int32] = [6, 7, 5, 8, 4, 9, 3, 2, 1]

    public static func byteSum(_ data: Data) -> UInt16 {
        UInt16(truncatingIfNeeded: data.reduce(0) { $0 &+ Int($1) })
    }

    /// The last frame must have room for the 2-byte sum, and there must be more than one frame.
    public static func fits(_ length: Int) -> Bool {
        length > chunkSize && (1...(chunkSize - 2)).contains(length % chunkSize)
    }

    /// Compresses `file` so it fits the camera's frames, and proves it unpacks to the same bytes.
    public static func pack(_ file: Data) throws -> Data {
        for level in levels {
            guard let packed = Zlib.deflate(file, level: level), fits(packed.count) else { continue }
            guard Zlib.inflate(packed, expectedSize: file.count) == file else { continue }
            return packed
        }
        throw CameraError.cannotFitFrames
    }

    public static func frames(for packed: Data) throws -> [Data] {
        guard fits(packed.count) else { throw CameraError.cannotFitFrames }
        let bytes = [UInt8](packed)
        let pieces = stride(from: 0, to: bytes.count, by: chunkSize).map { Array(bytes[$0..<min($0 + chunkSize, bytes.count)]) }
        let sum = byteSum(packed)
        return pieces.enumerated().map { index, piece in
            let isLast = index == pieces.count - 1
            let body = isLast ? piece + [UInt8(sum & 0xFF), UInt8(sum >> 8)] : piece
            let sequence = isLast ? lastSequence : UInt16(index)
            return Data(le16(sequence) + le32(UInt32(body.count)) + body)
        }
    }

    /// One downloaded chunk. `isLast` chunks still carry the trailing sum inside `body`.
    public static func parseChunk(_ chunk: Data) throws -> (isLast: Bool, body: Data) {
        let bytes = [UInt8](chunk)
        guard bytes.count >= 6 else { throw CameraError.transferDamaged("short chunk") }
        let sequence = UInt16(bytes[0]) | UInt16(bytes[1]) << 8
        let length = Int(bytes[2]) | Int(bytes[3]) << 8 | Int(bytes[4]) << 16 | Int(bytes[5]) << 24
        guard length >= 0, 6 + length <= bytes.count else { throw CameraError.transferDamaged("chunk length") }
        return (sequence == lastSequence, Data(bytes[6..<(6 + length)]))
    }

    /// Joins downloaded chunk bodies, checks the trailing sum and returns the compressed file.
    public static func join(_ bodies: [Data]) throws -> Data {
        let all = bodies.reduce(Data(), +)
        guard all.count > 2 else { throw CameraError.transferDamaged("empty transfer") }
        let packed = all.prefix(all.count - 2)
        let tail = [UInt8](all.suffix(2))
        let stated = UInt16(tail[0]) | UInt16(tail[1]) << 8
        guard byteSum(Data(packed)) == stated else { throw CameraError.transferDamaged("sum mismatch") }
        return Data(packed)
    }

    public static func le16(_ v: UInt16) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8)] }
    public static func le32(_ v: UInt32) -> [UInt8] { (0..<4).map { UInt8((v >> (8 * UInt32($0))) & 0xFF) } }
}
