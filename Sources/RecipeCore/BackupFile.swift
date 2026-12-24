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
    public let layout: CameraLayout

    public var data: Data { Data(bytes) }

    /// False for a model this app has never been checked against, including a guessed layout for an unknown body.
    public var isTestedModel: Bool { layout.tested && CameraLayouts.squash(model) == CameraLayouts.squash(layout.model) }

    /// True when the user opted in and the file was matched by size rather than by a known model name.
    public let usedGuessedLayout: Bool

    /// `allowingUntestedModels` lets a known layout through even when this app has not been tried on that body.
    /// Unknown models still need the opt-in. A guessed layout is used only when exactly one layout of that size
    /// can decode every slot.
    public init(validating data: Data, allowingUntestedModels: Bool = false) throws {
        let bytes = [UInt8](data)
        guard bytes.count > 0xA8 else { throw CameraError.notABackup("too short") }
        guard String(decoding: bytes[0..<16], as: UTF8.self) == Self.magic else { throw CameraError.notABackup("missing header") }
        guard String(decoding: bytes[16..<20], as: UTF8.self) == Self.version else { throw CameraError.notABackup("unknown version") }
        let model = String(decoding: bytes[Self.modelRange].prefix { $0 != 0 }, as: UTF8.self)
        let payloadStart = Self.le32(bytes, 0x98), payloadLength = Self.le32(bytes, 0xA0)
        guard payloadStart == 0xA8, payloadStart + payloadLength == bytes.count else { throw CameraError.notABackup("inconsistent header") }
        let layout: CameraLayout
        var guessed = false
        if let known = CameraLayouts.layout(model: model, fileSize: bytes.count) {
            layout = known
        } else if CameraLayouts.isKnown(model: model) {
            throw CameraError.wrongSize(found: bytes.count, expected: CameraLayouts.fileSizes(for: model).first ?? bytes.count)
        } else {
            guard allowingUntestedModels else { throw CameraError.wrongCamera(found: model.isEmpty ? "unknown" : model) }
            let matches = CameraLayouts.all.filter { $0.fileSize == bytes.count }
            let decoded = matches.filter { candidate in
                (1...candidate.slotCount).allSatisfy { (try? SlotCodec.decode(slot: $0, in: bytes, layout: candidate)) != nil }
            }
            guard decoded.count == 1, let only = decoded.first else {
                throw CameraError.wrongSize(found: bytes.count, expected: matches.first?.fileSize ?? CameraLayouts.xt30III.fileSize)
            }
            layout = only
            guessed = true
        }
        self.bytes = bytes
        self.model = model
        self.layout = layout
        self.usedGuessedLayout = guessed
    }

    static func le32(_ bytes: [UInt8], _ at: Int) -> Int {
        (0..<4).reduce(0) { $0 | Int(bytes[at + $1]) << (8 * $1) }
    }

    /// Tolerates spacing and case ("X-T30III", "x-t30 iii"). Any model in the layout table is known.
    public static func isSupported(model: String) -> Bool { CameraLayouts.isKnown(model: model) }

    public static func isTested(model: String) -> Bool { CameraLayouts.isTested(model: model) }
}
