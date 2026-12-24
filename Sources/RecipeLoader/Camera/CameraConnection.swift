import Foundation
import RecipeCore

enum Transport: String, Sendable {
    case bluetooth = "Bluetooth"
    case usb = "USB"
}

struct CameraIdentity: Equatable, Sendable {
    let model: String
    let firmware: String
    let transport: Transport
    /// False when the user chose to continue with a model this app has never been checked against.
    var isTested = true
    var slotCount = 7
    /// False when this layout can be read over Bluetooth but not written that way.
    var writable = true
    /// Settings-file size of the layout in use. USB uses the layout that stores the fewest fields.
    var fileSize = CameraLayouts.xt30III.fileSize
}

/// What the app needs from a camera, whichever cable (or none) is used.
/// `send` and `undo` are the only calls that change the camera.
@MainActor
protocol CameraConnection: AnyObject {
    var transport: Transport { get }
    var onStatus: (String) -> Void { get set }
    /// Called when the camera goes away on its own (switched off, unplugged, out of range).
    var onDisconnect: () -> Void { get set }
    var canUndo: Bool { get }
    /// Set before `connect` when the user has opted in to trying a model this app has no layout for.
    var allowsUntestedModels: Bool { get set }
    /// True once the latest `send` began changing the camera. An error before that means nothing was written.
    var writeStarted: Bool { get }

    func connect() async throws -> CameraIdentity
    func readSlots() async throws -> [CameraSlot]
    /// Reads the camera, refuses if it differs from what `readSlots` last returned, then writes every item and reads back.
    func send(_ items: [SendItem], progress: @escaping (Double) -> Void) async throws -> [SafetyCheck]
    func undo(progress: @escaping (Double) -> Void) async throws -> [SafetyCheck]
    func disconnect()
}
