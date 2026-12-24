import Foundation

/// A fully checked edit of one slot, ready to send. Building one never touches the camera.
public struct SlotEdit: Equatable, Sendable {
    public let slot: Int
    public let name: String
    public let settings: RecipeSettings
    public let original: BackupFile
    public let edited: BackupFile
    /// `edited`, compressed and proven to unpack to the same bytes.
    public let packed: Data
    public let changedBytes: Int
}

/// Several slots edited in one file, so one transfer can carry them all.
public struct BatchEdit: Equatable, Sendable {
    public let items: [SendItem]
    public let original: BackupFile
    public let edited: BackupFile
    /// `edited`, compressed and proven to unpack to the same bytes.
    public let packed: Data
    public let changedBytes: Int
}

/// File-level operations on the settings backup: read the slots, edit exactly one, compare two reads.
public enum SlotWriter {
    static var checksumBytes: Range<Int> { CameraLayouts.xt30III.checksumBytes }

    /// Every slot the layout knows. Throws if any byte falls outside what this app knows, which blocks every write.
    public static func slots(in file: BackupFile) throws -> [CameraSlot] {
        try (1...file.layout.slotCount).map { index in
            switch try SlotCodec.decode(slot: index, in: file.bytes, layout: file.layout) {
            case .empty: CameraSlot(index: index, name: "", inUse: false, settings: nil)
            case .readable(let name, let settings): CameraSlot(index: index, name: name, inUse: true, settings: settings)
            case .unreadable(let name, let reason): CameraSlot(index: index, name: name, inUse: true, settings: nil, problem: reason)
            }
        }
    }

    public static func plan(_ settings: RecipeSettings, name: String, slot: Int, in file: BackupFile, firmware: String = "") throws -> SlotEdit {
        let layout = file.layout
        guard layout.writable else { throw CameraError.readOnlyCamera(layout.model) }
        guard (1...layout.slotCount).contains(slot) else { throw CameraError.valueOutOfRange(field: "Slot", value: "\(slot)") }
        guard try slots(in: file)[slot - 1].inUse else { throw CameraError.slotNotInUse(slot) }
        if layout.requireRangePriorityOff, let current = try slots(in: file)[slot - 1].settings, current.dRangePriority != .off {
            throw CameraError.unsupportedValue(field: "D-Range Priority", value: "must be Off on the \(layout.model) before a recipe goes in")
        }
        let wanted = settings.asStored
        let storedName = layout.fields.name == nil ? (try slots(in: file)[slot - 1].name) : name
        let writes = try SlotCodec.writes(for: wanted, name: storedName.isEmpty ? name : storedName, slot: slot, layout: layout, firmware: firmware)
        if let outside = writes.keys.first(where: { !layout.bank(slot).contains($0) }) { throw CameraError.strayChange(offset: outside) }

        var bytes = file.bytes
        var delta = 0
        for (offset, value) in writes {
            delta += Int(value) - Int(bytes[offset])
            bytes[offset] = value
        }
        let checksum = try updatedChecksum(BackupFile.le32(file.bytes, layout.checksum), by: delta)
        for (index, byte) in Framing.le32(UInt32(checksum)).enumerated() { bytes[layout.checksum + index] = byte }

        let changed = bytes.indices.filter { bytes[$0] != file.bytes[$0] }
        if let stray = changed.first(where: { writes[$0] == nil && !layout.checksumBytes.contains($0) }) { throw CameraError.strayChange(offset: stray) }
        let decoded = try SlotCodec.decode(slot: slot, in: bytes, layout: layout)
        let expectedName = layout.fields.name == nil ? storedName : name
        guard decoded == .readable(name: expectedName, settings: wanted) || (layout.fields.name == nil && matchesWithoutName(decoded, settings: wanted)) else {
            throw CameraError.readBackMismatch("the edited file didn’t decode to the recipe")
        }
        let edited = try BackupFile(validating: Data(bytes), allowingUntestedModels: file.usedGuessedLayout || !file.isTestedModel)
        return SlotEdit(slot: slot, name: name, settings: wanted, original: file, edited: edited,
                        packed: try Framing.pack(edited.data), changedBytes: changed.count)
    }

    /// Plans every item on top of the one before, so each step gets the same checks as a single send.
    /// One item that can't be written refuses the whole batch.
    public static func plan(_ items: [SendItem], in file: BackupFile, firmware: String = "") throws -> BatchEdit {
        let layout = file.layout
        guard !items.isEmpty, Set(items.map(\.slot)).count == items.count else {
            throw CameraError.valueOutOfRange(field: "Slots", value: "(a send needs one recipe per slot)")
        }
        var steps: [SlotEdit] = []
        for item in items {
            let current = steps.last?.edited ?? file
            if (1...layout.slotCount).contains(item.slot), let problem = try slots(in: current)[item.slot - 1].problem {
                throw CameraError.slotUnreadable(slot: item.slot, reason: problem)
            }
            steps.append(try plan(item.settings, name: item.name, slot: item.slot, in: current, firmware: firmware))
        }
        let edited = steps[steps.count - 1].edited
        let changed = file.bytes.indices.filter { file.bytes[$0] != edited.bytes[$0] }
        let allowed = { (offset: Int) in layout.checksumBytes.contains(offset) || items.contains { layout.bank($0.slot).contains(offset) } }
        if let stray = changed.first(where: { !allowed($0) }) { throw CameraError.strayChange(offset: stray) }
        return BatchEdit(items: steps.map { SendItem(slot: $0.slot, name: $0.name, settings: $0.settings) }, original: file,
                         edited: edited, packed: steps[steps.count - 1].packed, changedBytes: changed.count)
    }

    /// The camera adds each changed byte's difference to a running sum. FujiPic carries into the upper half,
    /// FujiKit wraps the lower half; they agree unless the lower 16 bits roll over, so that case is refused.
    static func updatedChecksum(_ old: Int, by delta: Int) throws -> Int {
        let new = old + delta
        guard (0...0xFFFF_FFFF).contains(new) else { throw CameraError.checksumOverflow }
        guard new >> 16 == old >> 16 else { throw CameraError.checksumRollover }
        return new
    }

    // MARK: Comparing two reads

    /// True when every slot bank and in-use flag is byte-identical.
    public static func slotsMatch(_ a: BackupFile, _ b: BackupFile) -> Bool {
        let layout = a.layout
        let banks = a.bytes[layout.firstBank...] == b.bytes[layout.firstBank...]
        guard let flags = layout.inUseFlags else { return banks }
        let range = flags..<(flags + layout.slotCount)
        return banks && a.bytes[range] == b.bytes[range]
    }

    /// Differing bytes outside the slot banks, not counting the ones the camera changes by itself.
    public static func strayDifferences(_ a: BackupFile, _ b: BackupFile) -> Int {
        let layout = a.layout
        return (0..<layout.firstBank).filter { index in
            a.bytes[index] != b.bytes[index] && !layout.changesByItself.contains { $0.contains(index) }
        }.count
    }

    /// Checks a fresh read from the camera against what was sent.
    public static func verify(readBack: BackupFile, against expected: BackupFile, slot: Int, name: String, settings: RecipeSettings) -> [SafetyCheck] {
        let layout = readBack.layout
        let decoded = try? SlotCodec.decode(slot: slot, in: readBack.bytes, layout: layout)
        let slotOK = decoded == .readable(name: name, settings: settings.asStored) || (layout.fields.name == nil && matchesWithoutName(decoded, settings: settings.asStored))
        let others = (1...layout.slotCount).filter { $0 != slot }.allSatisfy { readBack.bytes[layout.bank($0)] == expected.bytes[layout.bank($0)] }
        let stray = strayDifferences(readBack, expected)
        let otherCount = layout.slotCount - 1
        return [
            SafetyCheck("C\(slot) read back from the camera", slotOK ? "It holds “\(name)” with every setting as sent." : "The camera’s C\(slot) doesn’t match what was sent.", passed: slotOK),
            SafetyCheck("Other slots untouched", others ? "The other \(otherCount) slots are byte-for-byte as before." : "Another slot differs from before.", passed: others),
            SafetyCheck("Other settings untouched", stray == 0 ? "Nothing outside the custom slots changed." : "\(stray) bytes outside the slots differ from what was sent.", passed: stray == 0),
        ]
    }

    /// Checks a fresh read from the camera against a batch that was sent.
    public static func verify(readBack: BackupFile, against batch: BatchEdit) -> [SafetyCheck] {
        let layout = readBack.layout
        let sent = Set(batch.items.map(\.slot))
        let slotChecks = batch.items.map { item in
            let decoded = try? SlotCodec.decode(slot: item.slot, in: readBack.bytes, layout: layout)
            let landed = decoded == .readable(name: item.name, settings: item.settings) || (layout.fields.name == nil && matchesWithoutName(decoded, settings: item.settings))
            return SafetyCheck("C\(item.slot) read back from the camera", landed ? "It holds “\(item.name)” with every setting as sent." : "The camera’s C\(item.slot) doesn’t match what was sent.", passed: landed)
        }
        let others = (1...layout.slotCount).filter { !sent.contains($0) }.allSatisfy { readBack.bytes[layout.bank($0)] == batch.edited.bytes[layout.bank($0)] }
        let stray = strayDifferences(readBack, batch.edited)
        return slotChecks + [
            SafetyCheck("Other slots untouched", others ? "Every slot that wasn’t sent is byte-for-byte as before." : "A slot that wasn’t sent differs from before.", passed: others),
            SafetyCheck("Other settings untouched", stray == 0 ? "Nothing outside the custom slots changed." : "\(stray) bytes outside the slots differ from what was sent.", passed: stray == 0),
        ]
    }

    private static func matchesWithoutName(_ decoded: SlotCodec.Decoded?, settings: RecipeSettings) -> Bool {
        if case .readable(_, let found) = decoded { return found == settings }
        return false
    }
}
