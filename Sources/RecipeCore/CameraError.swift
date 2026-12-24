import Foundation

/// Every way a camera operation can be refused or fail. Messages are shown to the user as-is.
public enum CameraError: LocalizedError, Equatable {
    case notABackup(String)
    case wrongCamera(found: String)
    case wrongSize(found: Int, expected: Int)
    case transferDamaged(String)
    case valueOutOfRange(field: String, value: String)
    case unsupportedValue(field: String, value: String)
    case slotNotInUse(Int)
    case invalidName(String)
    case strayChange(offset: Int)
    case readBackMismatch(String)
    case cannotFitFrames
    case checksumOverflow
    case checksumRollover
    case unexpectedLayout(String)
    case slotsChanged
    case cameraChanged
    case sentButUnverified(slot: Int, reason: String)
    case slotUnreadable(slot: Int, reason: String)
    case cameraNotReady(String)
    case timeout(String)
    case unexpectedState(got: Int, expected: Int)
    case link(String)
    case readOnlyCamera(String)

    public var errorDescription: String? {
        switch self {
        case .notABackup(let why): "This isn’t a camera settings backup (\(why)). Nothing was changed."
        case .wrongCamera(let found): "This app doesn’t have a settings layout for “\(found)”. Nothing was changed."
        case .wrongSize(let found, let expected): "The camera’s settings file is \(found) bytes; \(expected) were expected. This model or firmware lays its settings out differently, so the app can’t read it. Nothing was changed."
        case .transferDamaged(let why): "The transfer arrived damaged (\(why)). Nothing was changed."
        case .valueOutOfRange(let field, let value): "\(field) \(value) is outside what the camera accepts."
        case .unsupportedValue(let field, let value): "\(field) “\(value)” isn’t a value this app can write on this camera, so it won’t write it."
        case .readOnlyCamera(let model): "Recipes can’t be sent to the \(model) over Bluetooth yet. Its slots can be read. USB writing hasn’t been tried on a real camera."
        case .slotNotInUse(let n): "C\(n) is empty on the camera. Save any settings to C\(n) on the camera first, then try again."
        case .invalidName(let why): "That slot name can’t be used: \(why)."
        case .strayChange(let offset): "Safety stop: byte \(offset) outside the chosen slot would have changed. Nothing was sent."
        case .readBackMismatch(let what): "The camera did not read back as written (\(what))."
        case .cannotFitFrames: "Safety stop: the edited settings couldn’t be packed the way the camera expects. Nothing was sent."
        case .checksumRollover: "Safety stop: this edit would roll the settings checksum over, a case that hasn’t been confirmed on a camera. Nothing was sent. Rename any slot on the camera, then try again."
        case .unexpectedLayout(let what): "The camera’s settings don’t look the way this app expects (\(what)). Its firmware may be newer than this app knows, so nothing can be written."
        case .slotsChanged: "The camera’s slots changed since they were last read. Review them and try again."
        case .cameraChanged: "The camera’s settings have changed since the last send, so undoing would overwrite newer changes. Nothing was sent."
        case .sentButUnverified(let slot, let reason): "The settings were sent, but the camera couldn’t be read back to confirm it (\(reason)) Check C\(slot) on the camera before doing anything else."
        case .slotUnreadable(let slot, let reason): "C\(slot) holds something this app can’t read (\(reason)), so it won’t overwrite it. Save C\(slot) again on the camera with ordinary settings, then retry."
        case .checksumOverflow: "Safety stop: the settings checksum went out of range. Nothing was sent."
        case .cameraNotReady(let why): "The camera isn’t ready: \(why)"
        case .timeout(let what): "Timed out waiting for \(what)."
        case .unexpectedState(let got, let expected): "The camera answered state \(got); expected \(expected). The transfer was stopped."
        case .link(let why): why
        }
    }
}
