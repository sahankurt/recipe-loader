import Foundation

/// Slot names live in a 26-byte field: up to 25 plain ASCII characters, zero-padded.
public enum SlotName {
    public static let maxLength = 25

    /// The characters FujiPic accepts for this camera: letters, digits, space and a few marks.
    static let marks = Set(" ._-()!'+,&#@/\\".unicodeScalars)

    static func isAllowed(_ scalar: Unicode.Scalar) -> Bool {
        scalar.isASCII && (CharacterSet.alphanumerics.contains(scalar) || marks.contains(scalar))
    }

    /// A camera-safe name made from a recipe title: accents dropped, other characters removed, trimmed to fit.
    public static func suggested(from title: String) -> String {
        let plain = title.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
        let kept = String(String.UnicodeScalarView(plain.unicodeScalars.filter(isAllowed)))
        let trimmed = String(kept.prefix(maxLength)).trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? "RECIPE" : trimmed
    }

    /// Bytes for the name field, or a refusal. Never silently alters what the user typed.
    public static func encode(_ name: String, fieldBytes: Int) throws -> [UInt8] {
        guard name == name.trimmingCharacters(in: .whitespaces) else { throw CameraError.invalidName("it starts or ends with a space") }
        guard !name.isEmpty else { throw CameraError.invalidName("it’s empty") }
        guard name.unicodeScalars.allSatisfy(isAllowed) else { throw CameraError.invalidName("use letters, digits, spaces and . _ - ( ) ! ' + , & # @ / only") }
        guard name.utf8.count <= min(maxLength, fieldBytes - 1) else { throw CameraError.invalidName("it’s longer than \(maxLength) characters") }
        return [UInt8](name.utf8) + [UInt8](repeating: 0, count: fieldBytes - name.utf8.count)
    }

    public static func decode(_ bytes: [UInt8]) -> String {
        String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
    }
}
