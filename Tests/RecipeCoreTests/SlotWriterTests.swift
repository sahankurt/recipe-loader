import XCTest
@testable import RecipeCore

final class SlotWriterTests: XCTestCase {
    typealias L = XT30III

    static func makeFile(checksum: UInt32 = 0x0000_4000, mutate: (inout [UInt8]) -> Void = { _ in }) throws -> BackupFile {
        var bytes = try SampleFile.bytes(checksum: checksum)
        mutate(&bytes)
        return try BackupFile(validating: Data(bytes))
    }

    static var kodachrome: RecipeSettings {
        var s = RecipeSettings(film: .classicChrome)
        s.dynamicRange = .dr200; s.highlight = 0.5; s.shadow = -1; s.color = 2; s.sharpness = 1
        s.noiseReduction = -4; s.clarity = 3; s.grain = .weak; s.grainSize = .large
        s.colorChrome = .strong; s.colorChromeBlue = .weak
        s.whiteBalance = .daylight; s.wbShiftRed = 2; s.wbShiftBlue = -5
        return s
    }

    // MARK: Reading

    func test_slots_decodesAllSevenFromAValidFile() throws {
        let slots = try SlotWriter.slots(in: try Self.makeFile())
        XCTAssertEqual(slots.map(\.name), (1...7).map { "SLOT \($0)" })
        XCTAssertTrue(slots.allSatisfy { $0.inUse && $0.settings == RecipeSettings(film: .provia) })
    }

    func test_slots_throwWhenAByteIsOutsideTheKnownTables() throws {
        let file = try Self.makeFile { $0[L.record(2) + L.Field.film] = 77 }
        XCTAssertThrowsError(try SlotWriter.slots(in: file)) { XCTAssertEqual($0 as? CameraError, .unexpectedLayout("C2 film reads 77")) }
    }

    func test_slots_reportEmptySlotAndCustomWhiteBalanceWithoutThrowing() throws {
        let file = try Self.makeFile {
            $0[L.inUseFlags + 3] = 0
            $0[L.record(6) + L.Field.whiteBalance] = 12
        }
        let slots = try SlotWriter.slots(in: file)
        XCTAssertFalse(slots[3].inUse)
        XCTAssertNil(slots[5].settings)
        XCTAssertEqual(slots[5].problem, "Uses a custom white balance")
    }

    func test_slots_throwForAnUnknownByteEvenInASlotWithCustomWhiteBalance() throws {
        let file = try Self.makeFile {
            $0[L.record(6) + L.Field.whiteBalance] = 12
            $0[L.record(6) + L.Field.colour] = 200
        }
        XCTAssertThrowsError(try SlotWriter.slots(in: file)) { XCTAssertEqual($0 as? CameraError, .unexpectedLayout("C6 colour reads 200")) }
    }

    func test_slots_markADisputedColourCodeUnreadableWithoutThrowing() throws {
        let slots = try SlotWriter.slots(in: try Self.makeFile { $0[L.record(2) + L.Field.colour] = 9 })
        XCTAssertNil(slots[1].settings)
        XCTAssertNotNil(slots[1].problem)
        XCTAssertNotNil(slots[0].settings)
    }

    func test_backupFile_refusesOtherModelsWrongSizeAndBadHeader() throws {
        let good = try Self.makeFile().bytes
        var otherModel = good; otherModel.replaceSubrange(0x14..<(0x14 + 9), with: Array("X-T30 II\0".utf8))
        var badMagic = good; badMagic[0] = 0x58
        XCTAssertThrowsError(try BackupFile(validating: Data(otherModel))) { XCTAssertEqual($0 as? CameraError, .wrongCamera(found: "X-T30 II")) }
        XCTAssertThrowsError(try BackupFile(validating: Data(badMagic)))
        XCTAssertThrowsError(try BackupFile(validating: Data(good.dropLast())))
    }

    func test_backupFile_acceptsAnotherModelOnlyWhenOptedIn_andStillChecksSizeAndHeader() throws {
        let good = try Self.makeFile().bytes
        var other = good; other.replaceSubrange(0x14..<(0x14 + 7), with: Array("X100VI\0".utf8))
        var badMagic = other; badMagic[0] = 0x58

        XCTAssertThrowsError(try BackupFile(validating: Data(other)))
        let file = try BackupFile(validating: Data(other), allowingUntestedModels: true)
        XCTAssertEqual(file.model, "X100VI")
        XCTAssertFalse(file.isTestedModel)
        XCTAssertTrue(try Self.makeFile().isTestedModel)
        XCTAssertThrowsError(try BackupFile(validating: Data(other.dropLast()), allowingUntestedModels: true))
        XCTAssertThrowsError(try BackupFile(validating: Data(badMagic), allowingUntestedModels: true))
    }

    func test_plan_keepsEveryCheckForAnUntestedModelThatWasOptedIn() throws {
        var other = try Self.makeFile().bytes; other.replaceSubrange(0x14..<(0x14 + 7), with: Array("X100VI\0".utf8))
        let file = try BackupFile(validating: Data(other), allowingUntestedModels: true)
        let edit = try SlotWriter.plan(Self.kodachrome, name: "K", slot: 2, in: file)
        XCTAssertEqual(edit.edited.model, "X100VI")
        XCTAssertEqual(try SlotWriter.slots(in: edit.edited)[1].name, "K")

        var unknownByte = other; unknownByte[L.record(2) + L.Field.film] = 99
        let odd = try BackupFile(validating: Data(unknownByte), allowingUntestedModels: true)
        XCTAssertThrowsError(try SlotWriter.slots(in: odd))   // a layout that doesn't fit is still refused
    }

    // MARK: Planning an edit

    func test_plan_changesOnlyTheChosenSlotAndTheChecksum() throws {
        let file = try Self.makeFile()
        let edit = try SlotWriter.plan(Self.kodachrome, name: "KODACHROME 64", slot: 3, in: file)
        let changed = file.bytes.indices.filter { file.bytes[$0] != edit.edited.bytes[$0] }
        XCTAssertFalse(changed.isEmpty)
        XCTAssertTrue(changed.allSatisfy { L.bank(3).contains($0) || SlotWriter.checksumBytes.contains($0) })
        XCTAssertEqual(edit.changedBytes, changed.count)
    }

    func test_plan_editedFileDecodesBackToTheRecipeAndLeavesOtherSlotsAlone() throws {
        let edit = try SlotWriter.plan(Self.kodachrome, name: "KODACHROME 64", slot: 3, in: try Self.makeFile())
        let slots = try SlotWriter.slots(in: edit.edited)
        XCTAssertEqual(slots[2].name, "KODACHROME 64")
        XCTAssertEqual(slots[2].settings, Self.kodachrome)
        XCTAssertEqual(slots[0].settings, RecipeSettings(film: .provia))
        XCTAssertEqual(slots[6].name, "SLOT 7")
    }

    func test_plan_writesTheByteValuesFujiPicUses() throws {
        let edit = try SlotWriter.plan(Self.kodachrome, name: "K", slot: 1, in: try Self.makeFile())
        let record = L.record(1), bytes = edit.edited.bytes
        XCTAssertEqual(record, 0xF800)
        XCTAssertEqual(bytes[record + 85], 15)            // Classic Chrome
        XCTAssertEqual(bytes[record + 102], 2)            // DR200
        XCTAssertEqual(bytes[record + 104], 4)            // D-Range Priority off
        XCTAssertEqual(bytes[record + 105], 5)            // Color +2
        XCTAssertEqual(bytes[record + 107], 3)            // Sharpness +1 → 4 − 1
        XCTAssertEqual(bytes[record + 109], 5)            // Highlight +0.5 → 2v + 4
        XCTAssertEqual(bytes[record + 111], 2)            // Shadow −1
        XCTAssertEqual(bytes[record + 17], 0)             // NR −4
        XCTAssertEqual(bytes[record + 22], 9)             // Clarity +3 → +6
        XCTAssertEqual(bytes[record + 113], 2)            // Color Chrome strong
        XCTAssertEqual(bytes[record + 114], 1)            // FX Blue weak
        XCTAssertEqual(bytes[record + 115], 1)            // Grain weak
        XCTAssertEqual(bytes[record + 116], 1)            // Grain large
        XCTAssertEqual(bytes[record - 41], 3)             // Daylight
        XCTAssertEqual(bytes[record - 39 + 4 * 7], 7)     // red +2 in Daylight's entry → 9 − 2
        XCTAssertEqual(bytes[record - 37 + 4 * 7], 14)    // blue −5 → 9 + 5
        XCTAssertEqual(bytes[record + 440], UInt8(ascii: "K"))
        XCTAssertEqual(bytes[record + 441], 0)
    }

    func test_plan_writesKelvinLittleEndianAndMonoTintOnlyForMonoFilms() throws {
        var mono = RecipeSettings(film: .acrosR)
        mono.whiteBalance = .kelvin(5200); mono.monoWarmCool = 3; mono.monoMagentaGreen = -2
        let edit = try SlotWriter.plan(mono, name: "TRI-X", slot: 7, in: try Self.makeFile())
        let record = L.record(7), bytes = edit.edited.bytes
        XCTAssertEqual(bytes[record + 85], 23)
        XCTAssertEqual(bytes[record - 41], 10)
        XCTAssertEqual([bytes[record - 124], bytes[record - 123]], [0x50, 0x14])   // 5200 = 0x1450
        XCTAssertEqual(bytes[record + 100], 21)
        XCTAssertEqual(bytes[record + 98], 16)
        XCTAssertEqual(try SlotWriter.slots(in: edit.edited)[6].settings, mono)
    }

    func test_plan_movesTheChecksumByExactlyTheSumOfByteChanges() throws {
        let file = try Self.makeFile()
        let edit = try SlotWriter.plan(Self.kodachrome, name: "KODACHROME 64", slot: 3, in: file)
        let delta = L.bank(3).reduce(0) { $0 + Int(edit.edited.bytes[$1]) - Int(file.bytes[$1]) }
        XCTAssertEqual(BackupFile.le32(edit.edited.bytes, L.checksum), BackupFile.le32(file.bytes, L.checksum) + delta)
    }

    func test_plan_packedBytesUnpackToTheEditedFile() throws {
        let edit = try SlotWriter.plan(Self.kodachrome, name: "KODACHROME 64", slot: 3, in: try Self.makeFile())
        XCTAssertEqual(Zlib.inflate(edit.packed, expectedSize: L.fileSize), edit.edited.data)
    }

    // MARK: Refusals

    func test_plan_refusesAnEmptySlot() throws {
        let file = try Self.makeFile { $0[L.inUseFlags + 1] = 0 }
        XCTAssertThrowsError(try SlotWriter.plan(Self.kodachrome, name: "K", slot: 2, in: file)) { XCTAssertEqual($0 as? CameraError, .slotNotInUse(2)) }
    }

    func test_plan_refusesAChecksumRollover() throws {
        let file = try Self.makeFile(checksum: 0x0000_FFFE)
        XCTAssertThrowsError(try SlotWriter.plan(Self.kodachrome, name: "KODACHROME 64", slot: 3, in: file)) {
            XCTAssertEqual($0 as? CameraError, .checksumRollover)
        }
    }

    func test_plan_refusesDisputedAndOutOfRangeValues() throws {
        let file = try Self.makeFile()
        func attempt(_ change: (inout RecipeSettings) -> Void) throws {
            var s = Self.kodachrome; change(&s)
            _ = try SlotWriter.plan(s, name: "K", slot: 1, in: file)
        }
        XCTAssertThrowsError(try attempt { $0.color = -3 }) { XCTAssertEqual($0 as? CameraError, .unsupportedValue(field: "Color", value: "-3")) }
        XCTAssertThrowsError(try attempt { $0.highlight = 4.5 })
        XCTAssertThrowsError(try attempt { $0.highlight = 0.3 })
        XCTAssertThrowsError(try attempt { $0.clarity = 6 })
        XCTAssertThrowsError(try attempt { $0.wbShiftRed = 10 })
        XCTAssertThrowsError(try attempt { $0.whiteBalance = .kelvin(2000) })
        XCTAssertThrowsError(try attempt { $0.whiteBalance = .kelvin(5205) })
    }

    func test_plan_refusesBadNames() throws {
        let file = try Self.makeFile()
        for name in ["", " PADDED", "ÜBER", String(repeating: "A", count: 26), "SEMI;COLON"] {
            XCTAssertThrowsError(try SlotWriter.plan(Self.kodachrome, name: name, slot: 1, in: file), name)
        }
        XCTAssertNoThrow(try SlotWriter.plan(Self.kodachrome, name: String(repeating: "A", count: 25), slot: 1, in: file))
    }

    func test_plan_ignoresMonoTintOnAColourFilm() throws {
        var tinted = Self.kodachrome; tinted.monoWarmCool = 2
        let edit = try SlotWriter.plan(tinted, name: "K", slot: 1, in: try Self.makeFile())
        XCTAssertEqual(edit.settings.monoWarmCool, 0)
        XCTAssertEqual(edit.edited.bytes[L.record(1) + L.Field.monoWarmCool], 0)
    }

    func test_plan_writesNeutralColourForAMonochromeFilm() throws {
        var mono = RecipeSettings(film: .acros); mono.color = -2
        let edit = try SlotWriter.plan(mono, name: "BW", slot: 1, in: try Self.makeFile())
        XCTAssertEqual(edit.settings.color, 0)
        XCTAssertEqual(edit.edited.bytes[L.record(1) + L.Field.colour], 0)
    }

    func test_plan_stillRefusesAnUnconfirmedColourOnAColourFilm() throws {
        var vivid = Self.kodachrome; vivid.color = -2
        XCTAssertThrowsError(try SlotWriter.plan(vivid, name: "K", slot: 1, in: try Self.makeFile()))
    }

    func test_writeRefusal_namesTheUnconfirmedValueAndIsNilForAWritableRecipe() {
        var vivid = Self.kodachrome; vivid.color = -3
        XCTAssertNil(Self.kodachrome.writeRefusal(overUSB: false))
        XCTAssertEqual(vivid.writeRefusal(overUSB: false)?.contains("Color “-3”"), true)
    }

    func test_plan_sendsDRangePriorityAsOffAndLeavesAManualStep() throws {
        var recipe = Self.kodachrome; recipe.dRangePriority = .auto
        let edit = try SlotWriter.plan(recipe, name: "K", slot: 1, in: try Self.makeFile())
        XCTAssertEqual(edit.edited.bytes[L.record(1) + L.Field.rangePriority], L.rangePriorityOff)
        XCTAssertEqual(recipe.manualSteps.count, 1)
        XCTAssertTrue(Self.kodachrome.manualSteps.isEmpty)
    }

    func test_suggestedName_isAlwaysEncodable() throws {
        for title in ["Kodachrome 64 — Vintage Look (v2)", "Café Crème", "  ", "日本", String(repeating: "Long name ", count: 6)] {
            XCTAssertNoThrow(try SlotName.encode(SlotName.suggested(from: title), fieldBytes: 26), title)
        }
    }

    // MARK: After sending

    func test_verify_passesWhenTheCameraHoldsWhatWasSentEvenIfVolatileBytesMoved() throws {
        let edit = try SlotWriter.plan(Self.kodachrome, name: "KODACHROME 64", slot: 3, in: try Self.makeFile())
        var drifted = edit.edited.bytes; drifted[63_166] ^= 0xFF
        let checks = SlotWriter.verify(readBack: try BackupFile(validating: Data(drifted)), against: edit.edited, slot: 3, name: edit.name, settings: edit.settings)
        XCTAssertTrue(checks.allSatisfy(\.passed))
    }

    func test_verify_failsWhenTheSlotAnotherSlotOrAnotherSettingDiffers() throws {
        let edit = try SlotWriter.plan(Self.kodachrome, name: "KODACHROME 64", slot: 3, in: try Self.makeFile())
        func checks(_ mutate: (inout [UInt8]) -> Void) throws -> [Bool] {
            var bytes = edit.edited.bytes; mutate(&bytes)
            return SlotWriter.verify(readBack: try BackupFile(validating: Data(bytes)), against: edit.edited, slot: 3, name: edit.name, settings: edit.settings).map(\.passed)
        }
        XCTAssertEqual(try checks { $0[L.record(3) + L.Field.sharpness] = 4 }, [false, true, true])
        XCTAssertEqual(try checks { $0[L.record(5) + L.Field.sharpness] = 5 }, [true, false, true])
        XCTAssertEqual(try checks { $0[0x200] = 1 }, [true, true, false])
    }

    func test_slotsMatch_ignoresBytesOutsideTheSlots() throws {
        let a = try Self.makeFile(), b = try Self.makeFile { $0[0x300] = 9 }, c = try Self.makeFile { $0[L.record(4) + 200] = 9 }
        XCTAssertTrue(SlotWriter.slotsMatch(a, b))
        XCTAssertFalse(SlotWriter.slotsMatch(a, c))
    }
}
