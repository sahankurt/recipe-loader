import Foundation

/// A camera settings backup that has passed the identity checks. Construction is the gate:
/// nothing else in the app accepts raw bytes.
public struct BackupFile: Equatable, Sendable {
    public static let magic = "FUJIFILMX-BACKUP"
    public static let version = "0100"
    static let modelRange = 0x14..<0x34
    public static let expectedModel = "X-T30 III"

    public let bytes: [UInt8]
    public let model: String

    public var data: Data { Data(bytes) }

    /// False for a model this app has never been checked against.
    public var isTestedModel: Bool { Self.isSupported(model: model) }

    /// `allowingUntestedModels` skips only the model-name check, and only after the user has opted in.
    /// The header and size checks always apply: a file of another size has a different layout altogether.
    public init(validating data: Data, allowingUntestedModels: Bool = false) throws {
        let bytes = [UInt8](data)
        guard bytes.count > 0xA8 else { throw CameraError.notABackup("too short") }
        guard String(decoding: bytes[0..<16], as: UTF8.self) == Self.magic else { throw CameraError.notABackup("missing header") }
        guard String(decoding: bytes[16..<20], as: UTF8.self) == Self.version else { throw CameraError.notABackup("unknown version") }
        let model = String(decoding: bytes[Self.modelRange].prefix { $0 != 0 }, as: UTF8.self)
        guard allowingUntestedModels || Self.isSupported(model: model) else { throw CameraError.wrongCamera(found: model.isEmpty ? "unknown" : model) }
        let payloadStart = Self.le32(bytes, 0x98), payloadLength = Self.le32(bytes, 0xA0)
        guard payloadStart == 0xA8, payloadStart + payloadLength == bytes.count else { throw CameraError.notABackup("inconsistent header") }
        guard bytes.count == XT30III.fileSize else { throw CameraError.wrongSize(found: bytes.count, expected: XT30III.fileSize) }
        self.bytes = bytes
        self.model = model
    }

    static func le32(_ bytes: [UInt8], _ at: Int) -> Int {
        (0..<4).reduce(0) { $0 | Int(bytes[at + $1]) << (8 * $1) }
    }

    /// Tolerates spacing and case ("X-T30III", "x-t30 iii") but nothing else: an X-T30 or X-T30 II is refused.
    public static func isSupported(model: String) -> Bool {
        func squash(_ s: String) -> String { s.uppercased().filter { !$0.isWhitespace } }
        return squash(model) == squash(expectedModel)
    }
}
