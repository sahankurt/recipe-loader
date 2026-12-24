import XCTest
@testable import RecipeCore

final class CameraLayoutsTests: XCTestCase {
    func test_table_listsTwentyFourLayoutsIncludingTheOriginalXT30III() {
        XCTAssertEqual(CameraLayouts.all.count, 24)
        XCTAssertEqual(Set(CameraLayouts.all.map(\.model)).count, 20)
        XCTAssertTrue(CameraLayouts.xt30III.tested)
        XCTAssertEqual(CameraLayouts.xt30III.fileSize, 70_524)
        XCTAssertEqual(CameraLayouts.layouts(for: "X-T30").map(\.fileSize).sorted(), [5_628, 33_404])
        XCTAssertEqual(CameraLayouts.layout(model: "x100vi", fileSize: 70_524)?.model, "X100VI")
    }

    func test_sampleFiles_decodeForEveryLayout() throws {
        for layout in CameraLayouts.all {
            let file = try SampleFile.make(layout: layout)
            let slots = try SlotWriter.slots(in: file)
            XCTAssertEqual(slots.count, layout.slotCount, layout.id)
            XCTAssertTrue(slots.allSatisfy(\.inUse), layout.id)
            XCTAssertEqual(slots[0].settings?.film, .provia, layout.id)
        }
    }

    func test_plan_writesARecipeOnAnotherWritableLayout() throws {
        let layout = CameraLayouts.layout(model: "X-T5", fileSize: 38_780)!
        let file = try SampleFile.make(layout: layout)
        var recipe = RecipeSettings(film: .classicChrome)
        recipe.highlight = 1; recipe.shadow = -1; recipe.color = 2
        let edit = try SlotWriter.plan(recipe, name: "K", slot: 2, in: file)
        XCTAssertEqual(try SlotWriter.slots(in: edit.edited)[1].settings, recipe.asStored)
        XCTAssertEqual(edit.edited.bytes[layout.record(2) + layout.fields.film], layout.filmCodes[.classicChrome])
    }

    func test_plan_refusesBluetoothWritesOnAReadOnlyLayout() throws {
        let layout = CameraLayouts.layout(model: "X-T4", fileSize: 38_780)!
        XCTAssertFalse(layout.writable)
        let file = try SampleFile.make(layout: layout)
        XCTAssertThrowsError(try SlotWriter.plan(RecipeSettings(film: .provia), name: "A", slot: 1, in: file)) {
            XCTAssertEqual($0 as? CameraError, .readOnlyCamera("X-T4"))
        }
    }

    func test_zeroBanks_areEmptyOnLayoutsWithoutInUseFlags() throws {
        let layout = CameraLayouts.layout(model: "X100V", fileSize: 38_780)!
        XCTAssertNil(layout.inUseFlags)
        var bytes = try SampleFile.bytes(layout: layout, checksum: 0x0000_4000)
        bytes.replaceSubrange(layout.bank(2), with: [UInt8](repeating: 0, count: layout.bankSize))
        let file = try BackupFile(validating: Data(bytes), allowingUntestedModels: true)
        let slots = try SlotWriter.slots(in: file)
        XCTAssertFalse(slots[1].inUse)
        XCTAssertEqual(slots[0].settings?.film, .provia)
        XCTAssertThrowsError(try SlotWriter.plan(RecipeSettings(film: .provia), name: "A", slot: 2, in: file)) {
            XCTAssertEqual($0 as? CameraError, .slotNotInUse(2))
        }
    }

    func test_tryAnyway_acceptsAnUnknownModelOnlyWhenTheFileSizeMatchesOneLayout() throws {
        let unique = CameraLayouts.layout(model: "X-M5", fileSize: 67_452)!
        var bytes = try SampleFile.bytes(layout: unique, checksum: 0x0000_4000)
        bytes.replaceSubrange(0x14..<0x34, with: Array("X-T2".utf8) + [UInt8](repeating: 0, count: 28))
        XCTAssertThrowsError(try BackupFile(validating: Data(bytes))) {
            XCTAssertEqual($0 as? CameraError, .wrongCamera(found: "X-T2"))
        }
        let file = try BackupFile(validating: Data(bytes), allowingUntestedModels: true)
        XCTAssertEqual(file.layout.id, unique.id)
        XCTAssertEqual(try SlotWriter.slots(in: file).count, unique.slotCount)
    }

    func test_usbWrites_refuseSettingsTheLayoutCannotStore() throws {
        let layout = CameraLayouts.layout(model: "X-T30", fileSize: 33_404)!
        var recipe = RecipeSettings(film: .provia)
        recipe.colorChromeBlue = .strong
        XCTAssertNotNil(recipe.writeRefusal(overUSB: true, layout: layout))
        recipe.colorChromeBlue = .off
        recipe.clarity = 3
        XCTAssertNotNil(recipe.writeRefusal(overUSB: true, layout: layout))
        recipe.clarity = 0
        recipe.whiteBalance = .kelvin(5500)
        XCTAssertNotNil(recipe.writeRefusal(overUSB: true, layout: layout))
        recipe.whiteBalance = .kelvin(5600)
        XCTAssertNil(recipe.writeRefusal(overUSB: true, layout: layout))
    }

    func test_usbLayout_picksTheLayoutWithFewerStoredFields() {
        XCTAssertEqual(CameraLayouts.usbLayout(for: "X-H2")?.id, "x-h2-38780")
        XCTAssertEqual(CameraLayouts.usbLayout(for: "X-T30 III")?.id, "x-t30-iii-70524")
    }

    func test_tryAnyway_acceptsASharedFileSizeWhenExactlyOneLayoutDecodes() throws {
        var xt30iii = try SampleFile.bytes(layout: CameraLayouts.xt30III, checksum: 0x0000_4000)
        xt30iii.replaceSubrange(0x14..<0x34, with: Array("X-T2".utf8) + [UInt8](repeating: 0, count: 28))
        let file = try BackupFile(validating: Data(xt30iii), allowingUntestedModels: true)
        XCTAssertEqual(file.layout.id, CameraLayouts.xt30III.id)
        XCTAssertTrue(file.usedGuessedLayout)
        XCTAssertFalse(file.isTestedModel)
    }

    func test_tryAnyway_refusesASharedFileSizeWhenMoreThanOneLayoutDecodesOrNoneDo() throws {
        var empty = [UInt8](repeating: 0, count: 70_524)
        empty.replaceSubrange(0..<16, with: Array(BackupFile.magic.utf8))
        empty.replaceSubrange(16..<20, with: Array(BackupFile.version.utf8))
        empty.replaceSubrange(0x14..<0x18, with: Array("X-T2".utf8))
        empty.replaceSubrange(0x98..<0x9C, with: Framing.le32(0xA8))
        empty.replaceSubrange(0xA0..<0xA4, with: Framing.le32(UInt32(70_524 - 0xA8)))
        XCTAssertThrowsError(try BackupFile(validating: Data(empty), allowingUntestedModels: true))

        var broken = try SampleFile.bytes(layout: CameraLayouts.xt30III, checksum: 0x0000_4000)
        broken.replaceSubrange(0x14..<0x34, with: Array("X-T2".utf8) + [UInt8](repeating: 0, count: 28))
        for slot in 1...CameraLayouts.xt30III.slotCount {
            broken[CameraLayouts.xt30III.record(slot) + CameraLayouts.xt30III.fields.film] = 0xFF
        }
        XCTAssertThrowsError(try BackupFile(validating: Data(broken), allowingUntestedModels: true))
    }

    func test_zeroBanks_areEmptyOnAProviaZeroLayout() throws {
        let layout = CameraLayouts.layout(model: "X-T30", fileSize: 33_404)!
        var bytes = try SampleFile.bytes(layout: layout, checksum: 0x0000_4000)
        bytes.replaceSubrange(layout.bank(3), with: [UInt8](repeating: 0, count: layout.bankSize))
        let file = try BackupFile(validating: Data(bytes))
        let slots = try SlotWriter.slots(in: file)
        XCTAssertFalse(slots[2].inUse)
        XCTAssertEqual(slots[0].settings?.film, .provia)
    }

    func test_wholeStepCameras_refuseHalfTones() throws {
        let layout = CameraLayouts.layout(model: "X100V", fileSize: 38_780)!
        XCTAssertEqual(layout.tones, .wholeSteps)
        var recipe = RecipeSettings(film: .provia)
        recipe.highlight = 0.5
        XCTAssertNotNil(recipe.writeRefusal(overUSB: false, layout: layout))
        recipe.highlight = 1
        XCTAssertNil(recipe.writeRefusal(overUSB: false, layout: layout))
    }
}
