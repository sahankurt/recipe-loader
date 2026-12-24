import XCTest
@testable import RecipeCore

final class FramingTests: XCTestCase {
    /// A file shaped like the real one: mostly zeros with some varied bytes.
    static func sampleFile(seed: UInt8 = 1) -> Data {
        var bytes = [UInt8](repeating: 0, count: 70_524)
        for i in stride(from: 0, to: 3_000, by: 1) { bytes[i] = UInt8(truncatingIfNeeded: i &* 31 &+ Int(seed)) }
        for i in 0xF800..<bytes.count where i % 7 == 0 { bytes[i] = UInt8(truncatingIfNeeded: i >> 3) }
        return Data(bytes)
    }

    func test_pack_roundTripsAndFitsFrames() throws {
        let file = Self.sampleFile()
        let packed = try Framing.pack(file)
        XCTAssertTrue(Framing.fits(packed.count))
        XCTAssertEqual(Zlib.inflate(packed, expectedSize: file.count), file)
    }

    func test_frames_lastFrameIsMarkedAndCarriesSum() throws {
        let packed = try Framing.pack(Self.sampleFile())
        let frames = try Framing.frames(for: packed)
        let last = try XCTUnwrap(frames.last)
        XCTAssertEqual([UInt8](last.prefix(2)), [0xFF, 0xFF])
        XCTAssertTrue(frames.allSatisfy { $0.count <= 6 + Framing.chunkSize })
        XCTAssertEqual([UInt8](frames[0].prefix(6)), [0, 0, 120, 0, 0, 0])
        let sum = Framing.byteSum(packed)
        XCTAssertEqual([UInt8](last.suffix(2)), [UInt8(sum & 0xFF), UInt8(sum >> 8)])
    }

    func test_framesThenParseAndJoin_returnsOriginalPackedBytes() throws {
        let packed = try Framing.pack(Self.sampleFile())
        let bodies = try Framing.frames(for: packed).map { try Framing.parseChunk($0).body }
        XCTAssertEqual(try Framing.join(bodies), packed)
    }

    func test_join_throwsWhenAByteIsCorrupted() throws {
        let packed = try Framing.pack(Self.sampleFile())
        var bodies = try Framing.frames(for: packed).map { try Framing.parseChunk($0).body }
        bodies[0][3] ^= 0x01
        XCTAssertThrowsError(try Framing.join(bodies))
    }

    func test_frames_refuseLengthThatLeavesNoRoomForSum() {
        XCTAssertFalse(Framing.fits(240))   // exact multiple
        XCTAssertFalse(Framing.fits(239))   // 119 left: sum would not fit
        XCTAssertFalse(Framing.fits(100))   // single frame
        XCTAssertTrue(Framing.fits(238))
        XCTAssertThrowsError(try Framing.frames(for: Data(count: 240)))
    }

    func test_parseChunk_throwsOnTruncatedChunk() {
        XCTAssertThrowsError(try Framing.parseChunk(Data([0, 0, 120, 0, 0, 0, 1, 2])))
    }
}
