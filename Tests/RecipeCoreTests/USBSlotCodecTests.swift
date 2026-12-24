import XCTest
@testable import RecipeCore

final class USBSlotCodecTests: XCTestCase {
    private func snapshot(_ settings: RecipeSettings, name: String) throws -> USBSlotSnapshot {
        let writes = try USBSlotCodec.writes(for: settings, name: name)
        return USBSlotSnapshot(slot: 4, values: Dictionary(uniqueKeysWithValues: writes.map { ($0.code, $0.value) }))
    }

    func test_writes_useTheDocumentedCodesAndOrder() throws {
        let writes = try USBSlotCodec.writes(for: SlotWriterTests.kodachrome, name: "K64")
        XCTAssertEqual(writes.map(\.code), [0xD18D, 0xD191, 0xD190, 0xD192, 0xD195, 0xD196, 0xD197, 0xD198, 0xD199, 0xD19A, 0xD19B,
                                            0xD19D, 0xD19E, 0xD19F, 0xD1A0, 0xD1A1, 0xD1A2])
        let values = Dictionary(uniqueKeysWithValues: writes.map { ($0.code, [UInt8]($0.value)) })
        XCTAssertEqual(values[0xD18D], [4, 0x4B, 0, 0x36, 0, 0x34, 0, 0, 0])
        XCTAssertEqual(values[0xD191], [0, 0])
        XCTAssertEqual(values[0xD190], [200, 0])
        XCTAssertEqual(values[0xD192], [11, 0])              // Classic Chrome
        XCTAssertEqual(values[0xD195], [4, 0])               // weak, large
        XCTAssertEqual(values[0xD196], [3, 0])               // strong
        XCTAssertEqual(values[0xD199], [4, 0])               // Daylight
        XCTAssertEqual(values[0xD19B], [0xFB, 0xFF])         // blue −5
        XCTAssertEqual(values[0xD19D], [5, 0])               // highlight +0.5 → 5
        XCTAssertEqual(values[0xD19E], [0xF6, 0xFF])         // shadow −1 → −10
        XCTAssertEqual(values[0xD1A1], [0x00, 0x80])         // NR −4
        XCTAssertEqual(values[0xD1A2], [30, 0])
    }

    func test_writes_kelvinFollowsWhiteBalanceAndMonoFilmsSkipColour() throws {
        var mono = RecipeSettings(film: .acros)
        mono.whiteBalance = .kelvin(6300); mono.monoWarmCool = -2
        let codes = try USBSlotCodec.writes(for: mono, name: "M").map(\.code)
        XCTAssertEqual(codes.firstIndex(of: 0xD19C), codes.firstIndex(of: 0xD199).map { $0 + 1 })
        XCTAssertTrue(codes.contains(0xD193))
        XCTAssertFalse(codes.contains(0xD19F))
    }

    func test_decode_roundTripsWhatWasEncoded() throws {
        var mono = RecipeSettings(film: .monochromeG)
        mono.whiteBalance = .kelvin(4350); mono.monoMagentaGreen = 4; mono.highlight = -1.5
        for settings in [SlotWriterTests.kodachrome, mono] {
            let slot = USBSlotCodec.decode(try snapshot(settings, name: "ROUND TRIP"))
            XCTAssertEqual(slot.settings, settings.asStored)
            XCTAssertEqual(slot.name, "ROUND TRIP")
            XCTAssertTrue(slot.inUse)
        }
    }

    func test_decode_treatsAnUnsetSlotAsEmptyAndUnknownCodesAsUnreadable() throws {
        var blank = try snapshot(SlotWriterTests.kodachrome, name: "X")
        blank.values[0xD192] = Data([0xFF, 0xFF])
        XCTAssertFalse(USBSlotCodec.decode(blank).inUse)
        var custom = try snapshot(SlotWriterTests.kodachrome, name: "X")
        custom.values[0xD199] = Data([0x08, 0x80])
        XCTAssertNil(USBSlotCodec.decode(custom).settings)
        XCTAssertNotNil(USBSlotCodec.decode(custom).problem)
    }

    func test_decode_unknownStrengthCodeIsUnreadableButAMissingOneCountsAsOff() throws {
        var odd = try snapshot(SlotWriterTests.kodachrome, name: "X")
        odd.values[0xD196] = USBSlotCodec.word(9)
        XCTAssertNil(USBSlotCodec.decode(odd).settings)
        var missing = try snapshot(SlotWriterTests.kodachrome, name: "X")
        missing.values[0xD198] = nil
        XCTAssertEqual(USBSlotCodec.decode(missing).settings?.smoothSkin, .off)
    }

    func test_writes_refuseWhatCannotBeExpressed() {
        func attempt(_ change: (inout RecipeSettings) -> Void) throws {
            var s = SlotWriterTests.kodachrome; change(&s)
            _ = try USBSlotCodec.writes(for: s, name: "K")
        }
        XCTAssertThrowsError(try attempt { $0.dynamicRange = .auto })
        XCTAssertThrowsError(try attempt { $0.dRangePriority = .weak })
        XCTAssertThrowsError(try attempt { $0.shadow = 0.25 })
        XCTAssertThrowsError(try attempt { $0.noiseReduction = 5 })
        XCTAssertThrowsError(try USBSlotCodec.writes(for: SlotWriterTests.kodachrome, name: "bad;name"))
    }

    func test_decode_marksAFilmTheLayoutDoesNotHaveAsUnreadable() throws {
        var snap = try snapshot(SlotWriterTests.kodachrome, name: "X")
        snap.values[0xD192] = USBSlotCodec.word(12)   // Acros on the USB film table
        let layout = CameraLayouts.layout(model: "X-S10", fileSize: 35_708)!
        XCTAssertNil(layout.filmCodes[.acros])
        let slot = USBSlotCodec.decode(snap, layout: layout)
        XCTAssertNil(slot.settings)
        XCTAssertNotNil(slot.problem)
    }

    func test_readBackMatches_acceptsTheCamerasOtherCodesForGrainOff() {
        let off = USBSlotCodec.word(1)
        XCTAssertTrue(USBSlotCodec.readBackMatches(code: 0xD195, wrote: off, read: USBSlotCodec.word(7)))
        XCTAssertFalse(USBSlotCodec.readBackMatches(code: 0xD195, wrote: off, read: USBSlotCodec.word(3)))
        XCTAssertFalse(USBSlotCodec.readBackMatches(code: 0xD192, wrote: off, read: USBSlotCodec.word(7)))
        XCTAssertFalse(USBSlotCodec.readBackMatches(code: 0xD192, wrote: off, read: nil))
    }
}
