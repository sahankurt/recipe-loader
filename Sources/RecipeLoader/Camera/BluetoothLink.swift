@preconcurrency import CoreBluetooth
import Foundation
import RecipeCore

/// One pending answer from the camera, with its own timeout.
@MainActor
final class Pending<T> {
    private var continuation: CheckedContinuation<T, Error>?

    func wait(seconds: Double, for what: String, start: () -> Void) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            start()
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(seconds))
                self?.fail(CameraError.timeout(what))
            }
        }
    }

    func succeed(_ value: T) { continuation?.resume(returning: value); continuation = nil }
    func fail(_ error: Error) { continuation?.resume(throwing: error); continuation = nil }
}

/// Thin async wrapper over CoreBluetooth. Knows nothing about recipes or settings files.
@MainActor
final class BluetoothLink: NSObject {
    private var central: CBCentralManager?
    private(set) var peripheral: CBPeripheral?
    private var characteristics: [CBUUID: CBCharacteristic] = [:]

    private var powerWaiter: Pending<Void>?
    private var scanWaiter: Pending<CBPeripheral>?
    private var connectWaiter: Pending<Void>?
    private var discoverWaiter: Pending<Void>?
    private var servicesLeft = 0
    private var readWaiters: [CBUUID: Pending<Data>] = [:]
    private var writeWaiters: [CBUUID: Pending<Void>] = [:]
    private var notifyWaiters: [CBUUID: Pending<Void>] = [:]
    private var noticeWaiters: [CBUUID: Pending<Data>] = [:]
    private var notices: [CBUUID: [Data]] = [:]

    /// Called when the link drops. Set only once the camera is fully connected.
    var onDisconnect: (() -> Void)?
    var isConnected: Bool { peripheral?.state == .connected }

    // MARK: Connecting

    func powerOn() async throws {
        if central == nil { central = CBCentralManager(delegate: self, queue: .main) }
        guard let central else { return }
        switch central.state {
        case .poweredOn: return
        case .unauthorized: throw CameraError.link("Bluetooth access is off for this app. Allow it in System Settings › Privacy & Security › Bluetooth.")
        case .poweredOff: throw CameraError.link("Bluetooth is off on this Mac.")
        case .unsupported: throw CameraError.link("This Mac doesn’t support Bluetooth LE.")
        default:
            let waiter = Pending<Void>()
            powerWaiter = waiter
            try await waiter.wait(seconds: 10, for: "Bluetooth to start") {}
            try await powerOn()
        }
    }

    /// Finds the first Fujifilm camera advertising nearby.
    func findCamera(seconds: Double) async throws -> CBPeripheral {
        try await powerOn()
        let waiter = Pending<CBPeripheral>()
        scanWaiter = waiter
        defer { central?.stopScan(); scanWaiter = nil }
        return try await waiter.wait(seconds: seconds, for: "a camera to appear. Put it in pairing mode or half-press the shutter") {
            central?.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        }
    }

    func connect(_ target: CBPeripheral) async throws {
        peripheral = target
        target.delegate = self
        characteristics = [:]
        notices = [:]
        let waiter = Pending<Void>()
        connectWaiter = waiter
        try await waiter.wait(seconds: 15, for: "the camera to connect") { central?.connect(target) }
        let discovery = Pending<Void>()
        discoverWaiter = discovery
        try await discovery.wait(seconds: 20, for: "the camera to list its services") { target.discoverServices(nil) }
    }

    func disconnect() {
        central?.stopScan()
        scanWaiter?.fail(CameraError.link("Cancelled."))
        powerWaiter?.fail(CameraError.link("Cancelled."))
        if let peripheral { central?.cancelPeripheralConnection(peripheral) }
    }

    // MARK: Characteristics

    var notifiable: [CBUUID] {
        characteristics.values.filter { !$0.properties.intersection([.notify, .indicate]).isEmpty }.map(\.uuid)
    }

    private func characteristic(_ uuid: CBUUID) throws -> (CBPeripheral, CBCharacteristic) {
        guard let peripheral, peripheral.state == .connected else { throw CameraError.link("The camera disconnected.") }
        guard let found = characteristics[uuid] else { throw CameraError.link("This camera doesn’t offer a feature the app needs (\(uuid.uuidString.prefix(8))).") }
        return (peripheral, found)
    }

    func read(_ uuid: CBUUID, seconds: Double = 10) async throws -> Data {
        let (peripheral, target) = try characteristic(uuid)
        let waiter = Pending<Data>()
        readWaiters[uuid] = waiter
        defer { readWaiters[uuid] = nil }
        return try await waiter.wait(seconds: seconds, for: "the camera to answer") { peripheral.readValue(for: target) }
    }

    func write(_ uuid: CBUUID, _ data: Data, seconds: Double = 10) async throws {
        let (peripheral, target) = try characteristic(uuid)
        let waiter = Pending<Void>()
        writeWaiters[uuid] = waiter
        defer { writeWaiters[uuid] = nil }
        try await waiter.wait(seconds: seconds, for: "the camera to accept data") {
            peripheral.writeValue(data, for: target, type: .withResponse)
        }
    }

    func subscribe(_ uuid: CBUUID) async throws {
        let (peripheral, target) = try characteristic(uuid)
        let waiter = Pending<Void>()
        notifyWaiters[uuid] = waiter
        defer { notifyWaiters[uuid] = nil }
        try await waiter.wait(seconds: 10, for: "the camera to confirm updates") { peripheral.setNotifyValue(true, for: target) }
    }

    func clearNotices(_ uuid: CBUUID) { notices[uuid] = [] }

    /// The next notification on `uuid`, including any that arrived before the call.
    func nextNotice(_ uuid: CBUUID, seconds: Double, for what: String) async throws -> Data {
        if var queued = notices[uuid], !queued.isEmpty {
            let first = queued.removeFirst()
            notices[uuid] = queued
            return first
        }
        _ = try characteristic(uuid)
        let waiter = Pending<Data>()
        noticeWaiters[uuid] = waiter
        defer { noticeWaiters[uuid] = nil }
        return try await waiter.wait(seconds: seconds, for: what) {}
    }

    private func failEverything(_ error: Error) {
        connectWaiter?.fail(error); discoverWaiter?.fail(error)
        readWaiters.values.forEach { $0.fail(error) }
        writeWaiters.values.forEach { $0.fail(error) }
        notifyWaiters.values.forEach { $0.fail(error) }
        noticeWaiters.values.forEach { $0.fail(error) }
    }

    nonisolated static func isFujifilm(name: String?, advertisement: [String: Any]) -> Bool {
        if let maker = advertisement[CBAdvertisementDataManufacturerDataKey] as? Data, maker.starts(with: [0xD8, 0x04]) { return true }
        guard let name else { return false }
        return name.range(of: #"X-(T|S|E|H|M|A|PRO)\d|X\d{3}|GFX|FUJI"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    nonisolated static func describe(_ error: Error) -> Error {
        let code = (error as NSError).code
        let needsPairing = [CBATTError.insufficientEncryption.rawValue, CBATTError.insufficientAuthentication.rawValue]
        if (error as NSError).domain == CBATTErrorDomain, needsPairing.contains(code) { return PairingNeeded() }
        return CameraError.link(error.localizedDescription)
    }
}

/// Thrown while macOS is still showing its pairing prompt.
struct PairingNeeded: Error {}

extension BluetoothLink: CBCentralManagerDelegate, CBPeripheralDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        MainActor.assumeIsolated { powerWaiter?.succeed(()); powerWaiter = nil }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                                    advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = peripheral.name ?? advertisementData[CBAdvertisementDataLocalNameKey] as? String
        guard BluetoothLink.isFujifilm(name: name, advertisement: advertisementData) else { return }
        MainActor.assumeIsolated { scanWaiter?.succeed(peripheral) }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        MainActor.assumeIsolated { connectWaiter?.succeed(()) }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        let message = error?.localizedDescription ?? "Couldn’t connect to the camera."
        MainActor.assumeIsolated { connectWaiter?.fail(CameraError.link(message)) }
    }

    nonisolated func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        MainActor.assumeIsolated {
            failEverything(CameraError.link("The camera disconnected."))
            onDisconnect?()
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        MainActor.assumeIsolated {
            if let error { discoverWaiter?.fail(BluetoothLink.describe(error)); return }
            let services = peripheral.services ?? []
            servicesLeft = services.count
            if services.isEmpty { discoverWaiter?.fail(CameraError.link("The camera listed no services.")) }
            services.forEach { peripheral.discoverCharacteristics(nil, for: $0) }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        MainActor.assumeIsolated {
            (service.characteristics ?? []).forEach { characteristics[$0.uuid] = $0 }
            servicesLeft -= 1
            if servicesLeft == 0 { discoverWaiter?.succeed(()) }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        let uuid = characteristic.uuid
        let value = characteristic.value ?? Data()
        MainActor.assumeIsolated {
            if let reader = readWaiters[uuid] {
                if let error { reader.fail(BluetoothLink.describe(error)) } else { reader.succeed(value) }
            } else if error == nil {
                if let waiter = noticeWaiters[uuid] { noticeWaiters[uuid] = nil; waiter.succeed(value) }
                else { notices[uuid, default: []].append(value) }
            }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        let uuid = characteristic.uuid
        MainActor.assumeIsolated {
            if let error { writeWaiters[uuid]?.fail(BluetoothLink.describe(error)) } else { writeWaiters[uuid]?.succeed(()) }
        }
    }

    nonisolated func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        let uuid = characteristic.uuid
        MainActor.assumeIsolated {
            if let error { notifyWaiters[uuid]?.fail(BluetoothLink.describe(error)) } else { notifyWaiters[uuid]?.succeed(()) }
        }
    }
}
