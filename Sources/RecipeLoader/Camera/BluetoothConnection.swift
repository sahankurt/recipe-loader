import Foundation
import RecipeCore

/// Bluetooth: download the whole settings file, edit the chosen slots on the Mac, restore the file, read it back.
/// Because a restore replaces the whole file, the read happens immediately before the upload, and the upload
/// is refused if the slots differ from what the user was last shown.
@MainActor
final class BluetoothConnection: CameraConnection {
    typealias Download = (file: BackupFile, wire: Data)

    let transport = Transport.bluetooth
    var onStatus: (String) -> Void = { _ in } { didSet { camera.onStatus = onStatus } }
    var onDisconnect: () -> Void = {}
    var canUndo: Bool { undoable != nil }

    /// Seconds to wait before each attempt to read the camera back after a restore. The second is the fallback.
    /// 2 s is what worked on a real X-T30 III; at 0.5 s the camera dropped the Bluetooth link.
    private static let readBackWaits = [2.0, 3.0]
    private(set) var writeStarted = false
    var allowsUntestedModels = false
    private let camera = BluetoothCamera()
    private var latest: Download?
    /// The camera's settings from just before the last send, and the edit that was sent.
    private var undoable: (before: Download, edit: BatchEdit)?

    func connect() async throws -> CameraIdentity {
        try await camera.connect()
        let first = try await download()
        camera.restore = first.file.layout.restore
        // An untouched copy on the Mac before anything else happens. No copy, no connection.
        // ponytail: one file per connect, never pruned; prune by age if the folder grows.
        _ = try BackupStore.save(first.file.data, label: "at connect", fileExtension: "fujibackup")
        latest = first
        // Wired only now: during pairing the camera drops the link on purpose.
        camera.link.onDisconnect = { [weak self] in self?.onDisconnect() }
        return CameraIdentity(model: first.file.model, firmware: camera.firmware, transport: transport, isTested: first.file.isTestedModel, slotCount: first.file.layout.slotCount, writable: first.file.layout.writable, fileSize: first.file.layout.fileSize)
    }

    func readSlots() async throws -> [CameraSlot] {
        guard let latest else { throw CameraError.link("The camera hasn’t been read yet.") }
        return try SlotWriter.slots(in: latest.file)
    }

    func send(_ items: [SendItem], progress: @escaping (Double) -> Void) async throws -> [SafetyCheck] {
        writeStarted = false
        guard let known = latest else { throw CameraError.link("The camera hasn’t been read yet.") }
        let clock = ContinuousClock()
        var times: [String] = []
        func timed<T>(_ label: String, _ work: () async throws -> T) async throws -> T {
            let start = clock.now
            defer { times.append("\(label) \((clock.now - start).formatted(.units(allowed: [.seconds], fractionalPart: .show(length: 1))))") }
            return try await work()
        }

        onStatus("Reading the camera")
        let fresh = try await timed("read") { try await download() }
        latest = fresh
        guard SlotWriter.slotsMatch(fresh.file, known.file) else { throw CameraError.slotsChanged }
        let batch = try SlotWriter.plan(items, in: fresh.file, firmware: camera.firmware)
        let slots = batch.items.map { "C\($0.slot)" }.joined(separator: " ")
        let saved = try BackupStore.save(fresh.file.data, label: "before \(slots)", fileExtension: "fujibackup")

        try await timed("send") {
            try await camera.restoreSettings(packed: batch.packed, progress: progress) {
                // Only now does this send replace the previous one as the thing Undo puts back.
                undoable = (fresh, batch)
                writeStarted = true
            }
        }
        let readBack = try await timed("check") { try await downloadAfterRestore(slot: batch.items[0].slot) }
        latest = readBack
        return [
            SafetyCheck("Camera accepted the settings", "It confirmed every part and the final file. Timing: \(times.joined(separator: ", "))."),
            SafetyCheck("Backup saved first", "The settings from before this send are in \(saved.lastPathComponent)."),
        ] + SlotWriter.verify(readBack: readBack.file, against: batch)
    }

    func undo(progress: @escaping (Double) -> Void) async throws -> [SafetyCheck] {
        guard let last = undoable else { throw CameraError.link("There’s nothing to undo.") }
        let current = try await download()
        latest = current
        if Self.same(current.file, last.before.file) {
            undoable = nil
            return [SafetyCheck("Nothing to put back", "The camera already holds the settings from before the send.")]
        }
        // Only undo the exact state the send left. Anything else means newer changes would be lost.
        guard Self.same(current.file, last.edit.edited) else { throw CameraError.cameraChanged }
        _ = try BackupStore.save(current.file.data, label: "before undo", fileExtension: "fujibackup")
        // The camera's own bytes go back untouched when they fit the frames; otherwise repacked and re-proven.
        let packed = Framing.fits(last.before.wire.count) ? last.before.wire : try Framing.pack(last.before.file.data)
        try await camera.restoreSettings(packed: packed, progress: progress)
        let readBack = try await downloadAfterRestore(slot: last.edit.items[0].slot)
        latest = readBack
        let slotsBack = SlotWriter.slotsMatch(readBack.file, last.before.file)
        let stray = SlotWriter.strayDifferences(readBack.file, last.before.file)
        if slotsBack && stray == 0 { undoable = nil }   // keep Undo available if it didn't verify
        return [
            SafetyCheck("All \(current.file.layout.slotCount) slots restored", slotsBack ? "Every slot is byte-for-byte as it was before the send." : "The slots don’t match the saved backup.", passed: slotsBack),
            SafetyCheck("Other settings untouched", stray == 0 ? "Nothing outside the custom slots changed." : "\(stray) bytes outside the slots differ from the backup.", passed: stray == 0),
        ]
    }

    func disconnect() {
        camera.link.onDisconnect = nil
        camera.disconnect()
    }

    /// Identical slots, flags and other settings, ignoring only the bytes the camera changes by itself.
    private static func same(_ a: BackupFile, _ b: BackupFile) -> Bool {
        SlotWriter.slotsMatch(a, b) && SlotWriter.strayDifferences(a, b) == 0
    }

    private func download() async throws -> Download {
        let sizes = CameraLayouts.fileSizes(for: camera.modelName)
        let allowed = sizes.isEmpty ? CameraLayouts.all.map(\.fileSize) : sizes
        let result = try await camera.downloadSettings(allowedSizes: Array(Set(allowed)).sorted())
        let file = try BackupFile(validating: result.file, allowingUntestedModels: allowsUntestedModels)
        camera.restore = file.layout.restore
        return (file, result.wire)
    }

    /// Reads the camera back soon after a restore, and once more after a longer wait if it wasn't ready.
    /// A failure here must not read as "nothing was changed": the upload has already happened.
    private func downloadAfterRestore(slot: Int) async throws -> Download {
        onStatus("Reading the camera back")
        var failure: Error = CameraError.timeout("the camera to be read back")
        for wait in Self.readBackWaits {
            do {
                try await Task.sleep(for: .seconds(wait))
                if latest?.file.layout.restore.reconnect == true, !camera.link.isConnected {
                    try await camera.connect()
                }
                return try await download()
            } catch {
                failure = error
            }
        }
        throw CameraError.sentButUnverified(slot: slot, reason: failure.localizedDescription)
    }
}
