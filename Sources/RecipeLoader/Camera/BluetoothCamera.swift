@preconcurrency import CoreBluetooth
import Foundation
import RecipeCore

/// The Fujifilm conversation on top of `BluetoothLink`: pair, download the settings file, upload it back.
/// Sequence and constants follow FujiPic 1.2.42 (tested by its authors on the X-T30 III) and the
/// open-source FujiKit and fuji-bridge references. Not yet verified on hardware by this app.
@MainActor
final class BluetoothCamera {
    private enum ID {
        static let status = CBUUID(string: "f557d96b-8284-4667-8793-b971c1deca2a")
        static let clientName = CBUUID(string: "85b9163e-62d1-49ff-a6f5-054b4630d4a1")
        static let backupRequest = CBUUID(string: "f14e7a88-6f57-4872-a69b-b47ef3295c9b")
        static let backupState = CBUUID(string: "11438c83-cfb0-4511-841b-759e0d2321c8")
        static let restoreRequest = CBUUID(string: "f1897eb9-a9aa-40f0-8ce6-2fa7915bc459")
        static let restoreState = CBUUID(string: "4b3a413c-230f-42bc-b3ed-b1db2eadee82")
        static let chunkSize = CBUUID(string: "7f3400fe-17e7-4b80-8a0e-81b0343c1b49")
        static let fileIndex = CBUUID(string: "051dd980-df9d-4472-a2e1-35811dd24ee1")
        static let fileInfo = CBUUID(string: "c922ac69-9480-4348-8f4b-9ee29bc30d1d")
        static let fileData = CBUUID(string: "ac0c799a-fa6c-4df5-bbc5-bb95cce7e6ea")
        static let result = CBUUID(string: "68052e8a-fb91-404f-8847-0eb4be24308c")
        static let transaction = CBUUID(string: "2e27ed9f-5506-41cd-ba48-dac06669ad95")
        static let modelName = CBUUID(string: "2A24")
        static let firmware = CBUUID(string: "2A26")
    }

    private enum Word {
        static let request = Data([0x01, 0x00])
        static let ready = Data([0x01, 0x00])
        static let cancel = Data([0x02, 0x00])
        static let end = Data([0x03, 0x00])
        static let fail = Data([0x00, 0x00])
    }

    /// Pairing and transfer waits. Restore pacing comes from the connected camera's layout.
    private enum Pace {
        static let stateTimeout = 20.0
        static let settleBeforeFirstRequest = 3.0
        static let pairingRetries = 45, pairingRetryEvery = 2.0
        static let fileInfoNameBytes = 40
    }

    private enum State { static let start = 1, next = 2, end = 3, accepted = 5 }

    let link = BluetoothLink()
    private var cancelled = false
    private(set) var modelName = ""
    private(set) var firmware = ""
    var restore = CameraLayouts.xt30III.restore
    var onStatus: (String) -> Void = { _ in }

    // MARK: Connect and pair

    func connect() async throws {
        onStatus("Looking for your camera")
        let camera = try await link.findCamera(seconds: 30)
        for attempt in 1...3 {
            onStatus("Connecting")
            try await link.connect(camera)
            do {
                try await handshake()
                return
            } catch is CameraError where !link.isConnected && attempt < 3 && !cancelled {
                // The camera drops the link right after the pairing code is confirmed. Reconnect once bonded.
                onStatus("Paired. Reconnecting")
                try await Task.sleep(for: .seconds(1.5))
            }
        }
        throw CameraError.link("Couldn’t finish pairing. On the camera choose Bluetooth › Pairing and try again.")
    }

    func disconnect() {
        cancelled = true
        link.disconnect()
    }

    private func handshake() async throws {
        let status = try await readStatusOncePaired()
        guard status.count == 4 else { throw CameraError.link("The camera’s pairing answer wasn’t understood.") }
        var answer = [UInt8](status)
        answer[3] = 0x20
        try await link.write(ID.status, Data(answer))
        try await link.write(ID.clientName, Data("Recipe Loader".utf8) + Data([0]))
        let required: Set<CBUUID> = [ID.transaction, ID.backupState, ID.restoreState]
        for uuid in link.notifiable {
            do { try await link.subscribe(uuid) } catch {
                if required.contains(uuid) { throw error }   // optional updates (time, location) may be refused
            }
        }
        modelName = (try? await readText(ID.modelName)) ?? ""
        firmware = (try? await readText(ID.firmware)) ?? ""
        onStatus("Connected")
        try await Task.sleep(for: .seconds(Pace.settleBeforeFirstRequest))
    }

    /// The first encrypted read makes macOS show the pairing code. Keep the link and retry while the user compares.
    private func readStatusOncePaired() async throws -> Data {
        for _ in 0..<Pace.pairingRetries {
            do { return try await link.read(ID.status) } catch is PairingNeeded {
                onStatus("Check the code on the camera matches the one on this Mac, then confirm on both")
                try await Task.sleep(for: .seconds(Pace.pairingRetryEvery))
            }
        }
        throw CameraError.timeout("pairing to be confirmed")
    }

    private func readText(_ uuid: CBUUID) async throws -> String {
        let data = try await link.read(uuid)
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .controlCharacters.union(.whitespaces))
    }

    // MARK: Download

    /// Downloads the settings file: the bytes as sent (`wire`) and unpacked (`file`). Reads only; changes nothing on the camera.
    func downloadSettings(allowedSizes: [Int]) async throws -> (wire: Data, file: Data) {
        onStatus("Asking the camera for its settings")
        [ID.transaction, ID.backupState].forEach(link.clearNotices)
        try await link.write(ID.backupRequest, Word.request)
        try await waitUntilReady(ID.backupState, seconds: 10, what: "the camera to prepare its settings. Unplug any USB cable and half-press the shutter")
        try await link.write(ID.chunkSize, Data(Framing.le32(UInt32(Framing.chunkSize))))
        try await link.write(ID.fileIndex, Data(Framing.le32(0)))

        do {
            var bodies: [Data] = []
            while true {
                let state = try await nextState(what: "the camera to send its settings")
                if state == State.end { break }
                guard state == State.start || state == State.next else { throw CameraError.unexpectedState(got: state, expected: State.next) }
                bodies.append(try Framing.parseChunk(try await link.read(ID.fileData)).body)
                onStatus("Reading settings (part \(bodies.count))")
            }
            let packed = try Framing.join(bodies)
            guard let file = Zlib.inflate(packed, allowedSizes: allowedSizes) else {
                let sizes = allowedSizes.map(String.init).joined(separator: " or ")
                throw CameraError.transferDamaged("it didn’t unpack to the \(sizes) bytes this camera’s layout uses; a camera that lays its settings out differently can’t be read")
            }
            try await link.write(ID.result, Word.end)
            return (packed, file)
        } catch {
            try? await link.write(ID.result, Word.fail)
            throw error
        }
    }

    // MARK: Upload

    /// Sends an already-verified, already-packed settings file through the camera's restore function.
    /// `onFirstPart` runs just before the first part of the file goes out; until then the camera has received no settings data.
    func restoreSettings(packed: Data, progress: (Double) -> Void, onFirstPart: () -> Void = {}) async throws {
        let frames = try Framing.frames(for: packed)
        var committed = false
        do {
            onStatus("Preparing the camera")
            try await link.write(ID.result, Word.cancel)          // clears any stale transfer first
            [ID.transaction, ID.restoreState].forEach(link.clearNotices)
            try await askUntilReadyToRestore()
            try await link.write(ID.chunkSize, Data(Framing.le32(UInt32(Framing.chunkSize))))
            try await link.write(ID.fileIndex, Data(Framing.le32(0)))
            try await link.write(ID.fileInfo, fileInfo(size: packed.count))
            try await expect(State.start, what: "the camera to start the transfer")
            for (index, frame) in frames.enumerated() {
                if index == 0 { onFirstPart() }
                try await link.write(ID.fileData, frame)
                progress(Double(index + 1) / Double(frames.count))
                onStatus("Sending (\(index + 1) of \(frames.count))")
                try await expect(index == frames.count - 1 ? State.end : State.next, what: "the camera to confirm part \(index + 1)")
            }
            committed = true
            try await link.write(ID.result, Word.end)
            try await expect(State.accepted, what: "the camera to accept the settings")
        } catch {
            // Once "end" has gone out the camera may be applying the file; cancelling then could interrupt it.
            if !committed { try? await link.write(ID.result, Word.cancel) }
            throw error
        }
    }

    private func askUntilReadyToRestore() async throws {
        try await Task.sleep(for: .seconds(restore.firstAskSeconds))
        for _ in 0..<restore.asks {
            guard link.isConnected else { throw CameraError.link("The camera disconnected.") }
            try await link.write(ID.restoreRequest, Word.request)
            if let answer = try? await link.nextNotice(ID.restoreState, seconds: restore.answerTimeoutSeconds, for: "restore readiness"), answer == Word.ready { return }
            if let current = try? await link.read(ID.restoreState), current == Word.ready { return }
            try await Task.sleep(for: .seconds(restore.askEverySeconds))
        }
        throw CameraError.cameraNotReady("Half-press the shutter, stay on the shooting screen (no menus) and try again.")
    }

    private func waitUntilReady(_ uuid: CBUUID, seconds: Double, what: String) async throws {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            guard link.isConnected else { throw CameraError.link("The camera disconnected.") }
            if let notice = try? await link.nextNotice(uuid, seconds: 2, for: what), notice == Word.ready { return }
            if let current = try? await link.read(uuid), current == Word.ready { return }
        }
        throw CameraError.timeout(what)
    }

    private func nextState(what: String) async throws -> Int {
        let notice = [UInt8](try await link.nextNotice(ID.transaction, seconds: Pace.stateTimeout, for: what))
        guard notice.count >= 2 else { throw CameraError.transferDamaged("short state notice") }
        return Int(notice[0]) | Int(notice[1]) << 8
    }

    private func expect(_ wanted: Int, what: String) async throws {
        let got = try await nextState(what: what)
        guard got == wanted else { throw CameraError.unexpectedState(got: got, expected: wanted) }
    }

    /// 40-byte name (a UTC timestamp, as FujiPic sends) followed by the packed size.
    private func fileInfo(size: Int) -> Data {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "ddMMyyyy_HHmmss"
        let name = [UInt8](formatter.string(from: Date()).utf8)
        let padded = name + [UInt8](repeating: 0, count: Pace.fileInfoNameBytes - name.count)
        return Data(padded + Framing.le32(UInt32(size)))
    }
}
