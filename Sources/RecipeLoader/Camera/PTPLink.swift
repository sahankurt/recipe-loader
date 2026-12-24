import Foundation
@preconcurrency import ImageCaptureCore
import RecipeCore

/// Sends PTP commands to a camera through macOS's own camera service. Knows nothing about recipes.
@MainActor
final class PTPLink: NSObject {
    private enum Operation { static let deviceInfo: UInt16 = 0x1001, getValue: UInt16 = 0x1015, setValue: UInt16 = 0x1016 }
    enum Response { static let ok: UInt16 = 0x2001, busy: UInt16 = 0x2019, notSupported: UInt16 = 0x200A }

    nonisolated private static let fujifilmVendor = 0x04CB
    private static let commandTimeout = 15.0
    private let browser = ICDeviceBrowser()
    private var device: ICCameraDevice?
    private var findWaiter: Pending<ICCameraDevice>?
    private var openWaiter: Pending<Void>?
    private var transaction: UInt32 = 1
    var onDisconnect: () -> Void = {}

    // MARK: Session

    func open() async throws {
        let waiter = Pending<ICCameraDevice>()
        findWaiter = waiter
        defer { findWaiter = nil; browser.stop() }
        let camera = try await waiter.wait(seconds: 20, for: "a Fujifilm camera on USB. Switch it off and on with the cable in") {
            browser.delegate = self
            if let mask = ICDeviceTypeMask(rawValue: ICDeviceTypeMask.camera.rawValue | ICDeviceLocationTypeMask.local.rawValue) {
                browser.browsedDeviceTypeMask = mask
            }
            browser.start()
        }
        if camera.transportType == "ICTransportTypeMassStorage" || !camera.capabilities.contains("ICCameraDeviceCanAcceptPTPCommands") {
            throw CameraError.cameraNotReady("It’s connected as a card reader. Set CONNECTION MODE to USB RAW CONV./BACKUP RESTORE, then switch it off and on.")
        }
        device = camera
        camera.delegate = self
        let opening = Pending<Void>()
        openWaiter = opening
        defer { openWaiter = nil }
        try await opening.wait(seconds: 20, for: "the camera to open over USB") { camera.requestOpenSession() }
        transaction = 1
    }

    func close() {
        browser.stop()
        findWaiter?.fail(CameraError.link("Cancelled."))
        openWaiter?.fail(CameraError.link("Cancelled."))
        device?.requestCloseSession()
        device = nil
    }

    // MARK: Commands

    func send(_ operation: UInt16, parameter: UInt32? = nil, payload: Data? = nil) async throws -> (code: UInt16, data: Data) {
        guard let device else { throw CameraError.link("The camera was unplugged.") }
        var command = Framing.le32(UInt32(12 + (parameter == nil ? 0 : 4))) + Framing.le16(1) + Framing.le16(operation) + Framing.le32(transaction)
        if let parameter { command += Framing.le32(parameter) }
        transaction &+= 1
        let waiter = Pending<(code: UInt16, data: Data)>()
        return try await waiter.wait(seconds: Self.commandTimeout, for: "the camera to answer over USB") {
            device.requestSendPTPCommand(Data(command), outData: payload) { data, response, error in
                let bytes = [UInt8](response)
                let code = bytes.count >= 8 ? UInt16(bytes[6]) | UInt16(bytes[7]) << 8 : 0
                let message = error?.localizedDescription
                Task { @MainActor in
                    if let message { waiter.fail(CameraError.link("The camera refused a USB command (\(message)).")) }
                    else { waiter.succeed((code, data)) }
                }
            }
        }
    }

    /// The property's raw bytes, or nil when the camera has no such property. "Busy" is waited out, never
    /// mistaken for "absent": a property that vanished only because the camera was busy would pass later checks.
    func get(_ property: UInt16) async throws -> Data? {
        for _ in 0..<10 {
            let answer = try await send(Operation.getValue, parameter: UInt32(property))
            if answer.code == Response.busy { try await Task.sleep(for: .milliseconds(100)); continue }
            return answer.code == Response.ok && !answer.data.isEmpty ? answer.data : nil
        }
        throw CameraError.cameraNotReady("It stayed busy. Leave the camera on its shooting screen and try again.")
    }

    /// Sets a property, waiting out "busy". Returns the camera's response code.
    func set(_ property: UInt16, _ value: Data) async throws -> UInt16 {
        for _ in 0..<10 {
            let code = try await send(Operation.setValue, parameter: UInt32(property), payload: value).code
            guard code == Response.busy else { return code }
            try await Task.sleep(for: .milliseconds(100))
        }
        return Response.busy
    }

    /// Model and firmware from the camera's own description.
    func identity() async throws -> (model: String, firmware: String) {
        for attempt in 1...4 {
            let answer = try await send(Operation.deviceInfo)
            if answer.code == Response.ok, let parsed = Self.parseDeviceInfo([UInt8](answer.data)) { return parsed }
            try await Task.sleep(for: .milliseconds(200 * attempt))
        }
        throw CameraError.cameraNotReady("Another app may be using it. Quit Photos, Image Capture and Fujifilm apps, then try again.")
    }

    /// PTP DeviceInfo: fixed fields, five arrays, then manufacturer, model, version and serial strings.
    static func parseDeviceInfo(_ bytes: [UInt8]) -> (model: String, firmware: String)? {
        var cursor = 8
        func string() -> String? {
            guard cursor < bytes.count else { return nil }
            let length = 1 + Int(bytes[cursor]) * 2
            guard cursor + length <= bytes.count else { return nil }
            defer { cursor += length }
            return USBSlotCodec.string(Data(bytes[cursor..<(cursor + length)]))
        }
        func skipArray(elementSize: Int) -> Bool {
            guard cursor + 4 <= bytes.count else { return false }
            let count = (0..<4).reduce(0) { $0 | Int(bytes[cursor + $1]) << (8 * $1) }
            cursor += 4 + count * elementSize
            return cursor <= bytes.count
        }
        guard string() != nil else { return nil }               // vendor extension description
        cursor += 2                                              // functional mode
        for _ in 0..<5 where !skipArray(elementSize: 2) { return nil }
        guard string() != nil, let model = string(), let firmware = string() else { return nil }
        return (model, firmware)
    }
}

extension PTPLink: ICDeviceBrowserDelegate, ICCameraDeviceDelegate {
    nonisolated func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        guard let camera = device as? ICCameraDevice, camera.usbVendorID == PTPLink.fujifilmVendor else { return }
        MainActor.assumeIsolated { findWaiter?.succeed(camera) }
    }

    nonisolated func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {}

    nonisolated func device(_ device: ICDevice, didOpenSessionWithError error: Error?) {
        let message = error?.localizedDescription
        MainActor.assumeIsolated {
            if let message { openWaiter?.fail(CameraError.link("The camera wouldn’t open over USB (\(message)).")) } else { openWaiter?.succeed(()) }
        }
    }

    nonisolated func didRemove(_ device: ICDevice) {
        MainActor.assumeIsolated {
            guard self.device != nil else { return }
            self.device = nil
            onDisconnect()
        }
    }

    nonisolated func device(_ device: ICDevice, didCloseSessionWithError error: Error?) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didAdd items: [ICCameraItem]) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didRemove items: [ICCameraItem]) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didReceiveThumbnail thumbnail: CGImage?, for item: ICCameraItem, error: Error?) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didReceiveMetadata metadata: [AnyHashable: Any]?, for item: ICCameraItem, error: Error?) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didRenameItems items: [ICCameraItem]) {}
    nonisolated func cameraDeviceDidChangeCapability(_ camera: ICCameraDevice) {}
    nonisolated func cameraDevice(_ camera: ICCameraDevice, didReceivePTPEvent eventData: Data) {}
    nonisolated func deviceDidBecomeReady(withCompleteContentCatalog device: ICCameraDevice) {}
    nonisolated func cameraDeviceDidRemoveAccessRestriction(_ device: ICDevice) {}
    nonisolated func cameraDeviceDidEnableAccessRestriction(_ device: ICDevice) {}
}
