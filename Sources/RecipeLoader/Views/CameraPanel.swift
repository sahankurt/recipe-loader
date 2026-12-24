import RecipeCore
import SwiftUI

struct CameraPanel: View {
    @Bindable var model: AppModel
    @State private var confirmsUndo = false
    @State private var confirmsUntested = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                switch model.cameraState {
                case .disconnected: connectChoices(error: nil)
                case .failed(let message): connectChoices(error: message)
                case .connecting(let status): connecting(status)
                case .connected(let identity): connected(identity)
                case .untested(let name, let transport): untested(name, transport)
                }
            }
            .padding(16)
            .animation(Motion.settle, value: model.cameraState)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if model.identity != nil { footer }
        }
    }

    /// Lines up with the send bar next to it.
    private var footer: some View {
        HStack {
            if model.layoutConfirmed { Button("Slot Settings…") { model.showsCameraProfile = true } }
            Spacer()
            Button("Disconnect") { model.disconnect() }
        }
        .controlSize(.large)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color.window)
        .topHairline()
    }

    // MARK: Not connected

    private func connectChoices(error: String?) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Camera").font(.title2.weight(.semibold))
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            ConnectButton(title: "Connect with Bluetooth", symbol: "dot.radiowaves.left.and.right",
                          steps: "Unplug USB. On the camera choose Bluetooth › Pairing the first time, or half-press the shutter if it’s already paired.") {
                Task { await model.connect(.bluetooth) }
            }
            ConnectButton(title: "Connect with USB", symbol: "cable.connector",
                          steps: "Set CONNECTION MODE to USB RAW CONV./BACKUP RESTORE, plug in the cable and switch the camera on. USB hasn’t been tried on a real camera yet.") {
                Task { await model.connect(.usb) }
            }
            Text("Knows 24 settings-file layouts covering 20 Fujifilm models. Only the X-T30 III has been tried on hardware; any other known model is experimental.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func connecting(_ status: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Camera").font(.title2.weight(.semibold))
            HStack(alignment: .top, spacing: 10) {
                ProgressView().controlSize(.small)
                Text(status).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
            Button("Cancel") { model.disconnect() }
        }
    }

    // MARK: Untested model

    private func untested(_ name: String, _ transport: Transport) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Untested Camera").font(.title2.weight(.semibold)).tracking(-0.2)
            WarningNote(title: "“\(name)” isn’t in the layout table",
                        detail: "This app only knows where the listed Fujifilm models keep their settings. Another model may keep them somewhere else.")
            if transport == .usb {
                Text("USB can’t match an unknown camera to a layout, because it never downloads the settings file. Connect over Bluetooth to try this camera.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Cancel") { model.disconnect() }
            } else {
                Text("You can try it anyway. The app will read the camera and show what it finds. If the slots it shows don’t match the camera’s own menu exactly, the layout is different and you must not send.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Cancel") { model.disconnect() }
                    Spacer()
                    Button("Try Anyway…") { confirmsUntested = true }
                }
                .confirmationDialog("Continue with an untested camera?", isPresented: $confirmsUntested) {
                    Button("Continue at My Own Risk", role: .destructive) {
                        Task { await model.connect(transport, allowingUntestedModels: true) }
                    }
                } message: {
                    Text("On a model this app has no layout for, it may read nonsense, and a send could put wrong values on your camera. Your settings are backed up before every send, and nothing is sent until you press Send.")
                }
            }
        }
    }

    // MARK: Connected

    private func connected(_ identity: CameraIdentity) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Circle().fill(.green).frame(width: 8, height: 8).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(identity.model).font(.title2.weight(.semibold)).tracking(-0.2)
                    Text("Connected over \(identity.transport.rawValue) · firmware \(identity.firmware.isEmpty ? "unknown" : identity.firmware)")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if !identity.isTested {
                WarningNote(title: "Experimental: untested camera",
                            detail: "Only the X-T30 III has been tested. If any slot below differs from the camera’s own menu, don’t send.")
            }
            if identity.transport == .bluetooth, !identity.writable {
                WarningNote(title: "Read only over Bluetooth",
                            detail: "This camera’s slots can be read over Bluetooth, but recipes can’t be sent that way yet. USB writing is experimental and hasn’t been tried on a real camera.")
            }
            if !model.layoutConfirmed { confirmBanner }
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel(text: "Custom slots")
                VStack(spacing: 6) {
                    ForEach(model.slots) { slot in
                        SlotRow(slot: slot, isSelected: model.staged[slot.index] != nil, pending: model.staged[slot.index]?.name) {
                            withAnimation(Motion.settle) { model.toggleStage(slot.index) }
                        }
                    }
                }
                Text(model.staged.isEmpty ? "Click a slot to queue the selected recipe for it."
                                          : "Click a queued slot to take its recipe off.")
                    .font(.caption).foregroundStyle(.secondary)
                    .transaction { $0.animation = nil }   // swap, don't cross-fade two sentences
            }
            if model.canUndo {
                Card {
                    HStack {
                        Label("The last send can be undone", systemImage: "arrow.uturn.backward").font(.callout)
                        Spacer()
                        Button("Undo…") { confirmsUndo = true }
                    }
                }
                .confirmationDialog("Put back the settings from before the last send?", isPresented: $confirmsUndo) {
                    Button("Put Them Back", role: .destructive) { Task { await model.undoLastSend() } }
                } message: {
                    Text("The camera is checked first. If anything has changed on it since the send, nothing is written.")
                }
                .transition(.opacity)
            }
        }
    }

    private var confirmBanner: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                Label("Check before the first send", systemImage: "checklist").font(.callout.weight(.semibold))
                Text("Compare what the app read with EDIT/SAVE CUSTOM SETTING on the camera. If every slot matches, the app is reading your camera correctly.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Compare Slots…") { model.showsCameraProfile = true }
                    .buttonStyle(.borderedProminent)
            }
        }
    }
}

private struct ConnectButton: View {
    let title: String
    let symbol: String
    let steps: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Card {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: symbol).font(.title3).foregroundStyle(.tint).frame(width: 26)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(.callout.weight(.semibold))
                        Text(steps).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(PressableStyle())
    }
}

struct SlotRow: View {
    let slot: CameraSlot
    let isSelected: Bool
    var emptyHint = "Save to it on the camera first"
    /// The recipe waiting to replace this slot, if any.
    var pending: String?
    let action: () -> Void

    private static let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Text("C\(slot.index)")
                    .font(.caption.weight(.bold)).monospacedDigit()
                    .frame(width: 32, height: 24)
                    .background(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .foregroundStyle(isSelected ? .white : .primary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(slot.inUse ? (slot.name.isEmpty ? "Unnamed" : slot.name) : "Empty")
                        .font(.callout.weight(.medium)).lineLimit(1)
                    Text(subtitle).font(.caption).lineLimit(1)
                        .foregroundStyle(pending == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
                        .transaction { $0.animation = nil }   // swap, don't cross-fade two lines of text
                }
                Spacer(minLength: 0)
                trailingMark
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .background(isSelected ? AnyShapeStyle(.tint.opacity(0.14)) : AnyShapeStyle(.quaternary.opacity(0.4)), in: Self.shape)
            .overlay { if isSelected { Self.shape.strokeBorder(.tint.opacity(0.35), lineWidth: 1) } }
            .contentShape(Self.shape)
            .opacity(slot.inUse ? 1 : 0.55)
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("Slot C\(slot.index), \(slot.inUse ? slot.name : "empty")" + (pending.map { ", will become \($0)" } ?? ""))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// Decorative: the row's label and selected trait already say the same thing.
    @ViewBuilder private var trailingMark: some View {
        Group {
            if pending != nil {
                Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
            } else if isSelected {
                Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(.tint)
            } else if slot.problem != nil {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
        }
        .accessibilityHidden(true)
    }

    private var subtitle: String {
        if let pending { return "Becomes “\(pending)”" }
        if let problem = slot.problem { return problem }
        if !slot.inUse { return emptyHint }
        return slot.settings?.film.rawValue ?? ""
    }
}
