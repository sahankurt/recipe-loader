import XCTest
@testable import RecipeCore

final class BatchSendTests: XCTestCase {
    typealias L = XT30III

    private var mono: RecipeSettings { var s = RecipeSettings(film: .acros); s.grain = .strong; s.shadow = 2; return s }
    private func item(_ slot: Int, _ name: String, _ settings: RecipeSettings) -> SendItem { SendItem(slot: slot, name: name, settings: settings) }

    func test_planBatch_editsEveryChosenSlotAndNothingElse() throws {
        let file = try SlotWriterTests.makeFile()
        let batch = try SlotWriter.plan([item(2, "KODACHROME", SlotWriterTests.kodachrome), item(6, "MONO", mono)], in: file)
        let slots = try SlotWriter.slots(in: batch.edited)
        XCTAssertEqual(slots[1].name, "KODACHROME")
        XCTAssertEqual(slots[5].settings, mono.asStored)
        for untouched in [1, 3, 4, 5, 7] { XCTAssertEqual(batch.edited.bytes[L.bank(untouched)], file.bytes[L.bank(untouched)]) }
        let changedOutsideSlots = (0..<L.firstBank).filter { batch.edited.bytes[$0] != file.bytes[$0] }
        XCTAssertTrue(changedOutsideSlots.allSatisfy { SlotWriter.checksumBytes.contains($0) })
        XCTAssertFalse(changedOutsideSlots.isEmpty)
        XCTAssertEqual(Zlib.inflate(batch.packed, expectedSize: L.fileSize), batch.edited.data)
    }

    func test_planBatch_matchesPlanningTheSlotsOneAfterAnother() throws {
        let file = try SlotWriterTests.makeFile()
        let first = try SlotWriter.plan(SlotWriterTests.kodachrome, name: "A", slot: 1, in: file)
        let second = try SlotWriter.plan(mono, name: "B", slot: 3, in: first.edited)
        let batch = try SlotWriter.plan([item(1, "A", SlotWriterTests.kodachrome), item(3, "B", mono)], in: file)
        XCTAssertEqual(batch.edited, second.edited)
    }

    func test_planBatch_refusesTheWholeSendWhenOneRecipeCannotBeWritten() throws {
        var unconfirmed = SlotWriterTests.kodachrome; unconfirmed.color = -2
        let file = try SlotWriterTests.makeFile()
        XCTAssertThrowsError(try SlotWriter.plan([item(1, "A", SlotWriterTests.kodachrome), item(2, "B", unconfirmed)], in: file))
    }

    func test_planBatch_refusesAnEmptySendAndASlotUsedTwice() throws {
        let file = try SlotWriterTests.makeFile()
        XCTAssertThrowsError(try SlotWriter.plan([], in: file))
        XCTAssertThrowsError(try SlotWriter.plan([item(1, "A", mono), item(1, "B", mono)], in: file))
    }

    func test_planBatch_refusesASlotItCannotRead() throws {
        let file = try SlotWriterTests.makeFile { $0[L.record(4) + L.Field.colour] = 9 }   // an unconfirmed Color byte
        XCTAssertThrowsError(try SlotWriter.plan([item(4, "A", mono)], in: file)) {
            guard case .slotUnreadable(let slot, _) = $0 as? CameraError else { return XCTFail("\($0)") }
            XCTAssertEqual(slot, 4)
        }
    }

    func test_verifyBatch_passesForTheEditedFileAndFailsWhenASentSlotDiffers() throws {
        let file = try SlotWriterTests.makeFile()
        let batch = try SlotWriter.plan([item(2, "A", SlotWriterTests.kodachrome), item(5, "B", mono)], in: file)
        XCTAssertTrue(SlotWriter.verify(readBack: batch.edited, against: batch).allSatisfy(\.passed))
        XCTAssertFalse(SlotWriter.verify(readBack: file, against: batch).allSatisfy(\.passed))
    }

    func test_customRecipe_survivesSavingAndLoading() throws {
        var settings = SlotWriterTests.kodachrome; settings.whiteBalance = .kelvin(5500)
        let recipe = Recipe(id: "custom:1", name: "Mine", origin: .custom, pageURL: nil, settings: settings)
        let loaded = try JSONDecoder().decode([Recipe].self, from: JSONEncoder().encode([recipe]))
        XCTAssertEqual(loaded, [recipe])
    }
}
