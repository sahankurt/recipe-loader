import Foundation
import RecipeCore

/// USB: set each chosen slot's properties one at a time, checking each, and put a slot back if anything is refused.
@MainActor
final class USBConnection: CameraConnection {
    private typealias Code = USBSlotCodec.Code
    private typealias Write = (code: UInt16, value: Data)

    let transport = Transport.usb
    var onStatus: (String) -> Void = { _ in }
    var onDisconnect: () -> Void = {} { didSet { link.onDisconnect = onDisconnect } }
    var canUndo: Bool { !undoable.isEmpty }
    private(set) var writeStarted = false
    var allowsUntestedModels = false

    private static let gapBetweenWrites = Duration.milliseconds(20)
    private static let settleAfterSelect = Duration.milliseconds(100)

    private let link = PTPLink()
    private var snapshots: [USBSlotSnapshot] = []
    private var layout = CameraLayouts.xt30III
    private var firmware = ""
    private typealias Job = (item: SendItem, before: USBSlotSnapshot, writes: [Write])
    /// Each slot as it was before the last send, what was written, and what the send left (nil if it failed midway).
    private var undoable: [(before: USBSlotSnapshot, codes: [UInt16], after: USBSlotSnapshot?)] = []

    func connect() async throws -> CameraIdentity {
        onStatus("Looking for your camera on USB")
        try await link.open()
        let identity = try await link.identity()
        guard CameraLayouts.isKnown(model: identity.model) else { throw CameraError.wrongCamera(found: identity.model) }
        layout = CameraLayouts.usbLayout(for: identity.model) ?? CameraLayouts.xt30III
        firmware = identity.firmware
        snapshots = try await readAll()
        return CameraIdentity(model: identity.model, firmware: identity.firmware, transport: transport,
                              isTested: CameraLayouts.isTested(model: identity.model), slotCount: layout.slotCount, writable: true, fileSize: layout.fileSize)
    }

    func readSlots() async throws -> [CameraSlot] { snapshots.map { USBSlotCodec.decode($0, layout: layout) } }

    func send(_ items: [SendItem], progress: @escaping (Double) -> Void) async throws -> [SafetyCheck] {
        writeStarted = false
        let fresh = try await readAll()
        guard fresh == snapshots else { snapshots = fresh; throw CameraError.slotsChanged }
        // Everything is validated before the first write, so one bad recipe refuses the whole send.
        let jobs: [Job] = try items.map { item in
            guard let known = fresh.first(where: { $0.slot == item.slot }) else { throw CameraError.valueOutOfRange(field: "Slot", value: "\(item.slot)") }
            let before = USBSlotCodec.decode(known, layout: layout)
            guard before.inUse else { throw CameraError.slotNotInUse(item.slot) }
            if let problem = before.problem { throw CameraError.slotUnreadable(slot: item.slot, reason: problem) }
            return (item, known, try USBSlotCodec.writes(for: item.settings.asStored, name: item.name, layout: layout, firmware: firmware))
        }
        let label = "before " + items.map { "C\($0.slot)" }.joined(separator: " ")
        let saved = try BackupStore.save(try JSONEncoder().encode(fresh), label: label, fileExtension: "json")

        var accepted: [Int: Set<UInt16>] = [:]
        for (index, job) in jobs.enumerated() {
            accepted[job.item.slot] = try await write(job, done: jobs.prefix(index).map(\.item.slot)) { progress((Double(index) + $0) / Double(jobs.count)) }
        }
        onStatus("Reading the camera back")
        let after: [USBSlotSnapshot]
        do { after = try await readAll() } catch { throw CameraError.sentButUnverified(slot: jobs[0].item.slot, reason: error.localizedDescription) }
        let sent = Set(jobs.map(\.item.slot))
        let others = fresh.filter { !sent.contains($0.slot) } == after.filter { !sent.contains($0.slot) }
        let checks = jobs.flatMap { verify($0, accepted: accepted[$0.item.slot] ?? [], after: after) }
        snapshots = after
        return [SafetyCheck("Backup saved first", "All \(layout.slotCount) slots from before this send are in \(saved.lastPathComponent).")] + checks
            + [SafetyCheck("Other slots untouched", others ? "Every slot that wasn’t sent reads exactly as before." : "A slot that wasn’t sent reads differently from before.", passed: others)]
    }

    /// Writes one slot. If the camera refuses a setting, the slot is put back and the send stops there.
    private func write(_ job: Job, done: [Int], progress: (Double) -> Void) async throws -> Set<UInt16> {
        let slot = job.item.slot
        let earlier = done.isEmpty ? "" : " \(done.map { "C\($0)" }.joined(separator: ", ")) had already been sent."
        do {
            // Selecting the slot and reading the same contents as before is the proof the right slot is selected.
            guard try await read(slot) == job.before else { throw CameraError.slotsChanged }
        } catch where !done.isEmpty {
            if let fresh = try? await readAll() { snapshots = fresh }
            throw CameraError.link("\(error.localizedDescription) C\(slot) was not written.\(earlier)")
        }
        let codes = job.writes.map(\.code)
        // Only now does this send replace the previous one as the thing Undo puts back.
        if !writeStarted { undoable = [] }
        undoable.append((job.before, codes, nil))
        writeStarted = true
        do {
            let accepted = try await write(job.writes, progress: progress)
            // What the send left in this slot, so Undo can tell later whether the camera has moved on.
            undoable[undoable.count - 1].after = try await read(slot)
            return accepted
        } catch {
            let restored = (try? await putBack(job.before, codes: codes)) ?? false
            if restored { undoable.removeLast() }
            if let fresh = try? await readAll() { snapshots = fresh }
            throw CameraError.link("\(error.localizedDescription) " + (restored ? "C\(slot) was put back as it was." : "C\(slot) may be partly written. Use Undo, or check it on the camera.") + earlier)
        }
    }

    func undo(progress: @escaping (Double) -> Void) async throws -> [SafetyCheck] {
        guard !undoable.isEmpty else { throw CameraError.link("There’s nothing to undo.") }
        // Look at every slot before touching any, so a refusal really means nothing was written.
        var needsRestore: Set<Int> = []
        for entry in undoable {
            let current = try await read(entry.before.slot)
            if current == entry.before { continue }
            // Only undo the exact state the send left. (A slot that failed midway has no such state: it is half-written.)
            if let after = entry.after, current != after { throw CameraError.cameraChanged }
            needsRestore.insert(entry.before.slot)
        }
        var checks: [SafetyCheck] = []
        var stillUndoable: [(before: USBSlotSnapshot, codes: [UInt16], after: USBSlotSnapshot?)] = []
        for entry in undoable.reversed() {
            let slot = entry.before.slot
            guard needsRestore.contains(slot) else {
                checks.append(SafetyCheck("C\(slot) already as before", "It holds what it did before the send."))
                continue
            }
            let restored = (try? await putBack(entry.before, codes: entry.codes)) ?? false
            checks.append(SafetyCheck("C\(slot) restored", restored ? "Every setting reads back as it was before the send." : "C\(slot) doesn’t match the saved backup.", passed: restored))
            if !restored { stillUndoable.insert(entry, at: 0) }   // keep Undo available for what didn't verify
        }
        undoable = stillUndoable
        if let fresh = try? await readAll() { snapshots = fresh }
        progress(1)
        return checks
    }

    func disconnect() {
        link.onDisconnect = {}
        link.close()
    }

    // MARK: Reading

    private func select(_ slot: Int) async throws {
        let code = try await link.set(Code.cursor, USBSlotCodec.word(UInt16(slot)))
        guard code == PTPLink.Response.ok else { throw CameraError.cameraNotReady("It wouldn’t select C\(slot). Check CONNECTION MODE is USB RAW CONV./BACKUP RESTORE.") }
        try await Task.sleep(for: Self.settleAfterSelect)
        // Some bodies don't answer a read of the cursor. When this one does, it must agree.
        if let answer = try await link.get(Code.cursor), USBSlotCodec.u16(answer) != UInt16(slot) {
            throw CameraError.cameraNotReady("It did not switch to C\(slot). Nothing was changed.")
        }
    }

    private func read(_ slot: Int) async throws -> USBSlotSnapshot {
        try await select(slot)
        var values: [UInt16: Data] = [:]
        for code in Code.block { values[code] = try await link.get(code) }
        return USBSlotSnapshot(slot: slot, values: values)
    }

    private func readAll() async throws -> [USBSlotSnapshot] {
        var all: [USBSlotSnapshot] = []
        for slot in 1...layout.slotCount {
            onStatus("Reading C\(slot)")
            all.append(try await read(slot))
        }
        return all
    }

    // MARK: Writing

    /// Sends each property and stops at the first one the camera refuses. Returns the codes it accepted.
    private func write(_ writes: [Write], progress: (Double) -> Void) async throws -> Set<UInt16> {
        var accepted: Set<UInt16> = []
        for (index, item) in writes.enumerated() {
            onStatus("Sending setting \(index + 1) of \(writes.count)")
            let answer = try await link.set(item.code, item.value)
            let neutral = USBSlotCodec.neutral[item.code].map { USBSlotCodec.word($0) == item.value } ?? false
            if answer == PTPLink.Response.ok {
                accepted.insert(item.code)
            } else if !(answer == PTPLink.Response.notSupported && neutral) {
                // "Not supported" is fine only for a neutral value: the camera lacks that setting altogether.
                throw CameraError.link(String(format: "The camera refused setting %04X (answer %04X).", item.code, answer))
            }
            progress(Double(index + 1) / Double(writes.count))
            try await Task.sleep(for: Self.gapBetweenWrites)
        }
        return accepted
    }

    /// Writes a slot's saved values back and confirms the whole block matches the snapshot again.
    private func putBack(_ snapshot: USBSlotSnapshot, codes: [UInt16]) async throws -> Bool {
        onStatus("Putting C\(snapshot.slot) back")
        try await select(snapshot.slot)
        for code in codes {
            guard let value = snapshot.values[code] else { continue }
            _ = try await link.set(code, value)
            try await Task.sleep(for: Self.gapBetweenWrites)
        }
        return try await read(snapshot.slot) == snapshot
    }

    private func verify(_ job: Job, accepted: Set<UInt16>, after: [USBSlotSnapshot]) -> [SafetyCheck] {
        let slot = job.item.slot
        let old = job.before.values
        let new = after.first { $0.slot == slot }?.values ?? [:]
        // Every accepted write must read back as written. Everything else, including settings the camera said
        // it doesn't have, must read exactly as it did before.
        let wrong = job.writes.filter { accepted.contains($0.code) && !USBSlotCodec.readBackMatches(code: $0.code, wrote: $0.value, read: new[$0.code]) }
        let untouched = Code.block.filter { !accepted.contains($0) }.allSatisfy { old[$0] == new[$0] }
        return [
            SafetyCheck("C\(slot) read back from the camera", wrong.isEmpty ? "It holds “\(job.item.name)” and all \(accepted.count) settings as sent." : "\(wrong.count) settings read back differently from what was sent.", passed: wrong.isEmpty),
            SafetyCheck("C\(slot)’s other settings untouched", untouched ? "Image size, quality and the rest read as before." : "A setting that wasn’t sent has changed.", passed: untouched),
        ]
    }
}
