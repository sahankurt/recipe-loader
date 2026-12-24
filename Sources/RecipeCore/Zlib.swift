import Foundation
import zlib

/// zlib streams (2-byte header + deflate + Adler-32), which is what the camera sends and expects.
public enum Zlib {
    static let maxInflatedSize = 1 << 20   // settings files are ~70 KB; refuse anything absurd

    public static func deflate(_ input: Data, level: Int32) -> Data? {
        var destLen = compressBound(uLong(input.count))
        var output = Data(count: Int(destLen))
        let status = output.withUnsafeMutableBytes { out in
            input.withUnsafeBytes { src in
                compress2(out.bindMemory(to: Bytef.self).baseAddress, &destLen,
                          src.bindMemory(to: Bytef.self).baseAddress, uLong(input.count), level)
            }
        }
        guard status == Z_OK else { return nil }
        return output.prefix(Int(destLen))
    }

    public static func inflate(_ input: Data, expectedSize: Int) -> Data? {
        guard expectedSize > 0, expectedSize <= maxInflatedSize else { return nil }
        var destLen = uLong(expectedSize)
        var output = Data(count: expectedSize)
        let status = output.withUnsafeMutableBytes { out in
            input.withUnsafeBytes { src in
                uncompress(out.bindMemory(to: Bytef.self).baseAddress, &destLen,
                           src.bindMemory(to: Bytef.self).baseAddress, uLong(input.count))
            }
        }
        guard status == Z_OK, Int(destLen) == expectedSize else { return nil }
        return output
    }

    /// Unpacks a settings file whose size is one of the known camera layouts.
    public static func inflate(_ input: Data, allowedSizes: [Int]) -> Data? {
        for size in allowedSizes {
            if let file = inflate(input, expectedSize: size) { return file }
        }
        return nil
    }
}
