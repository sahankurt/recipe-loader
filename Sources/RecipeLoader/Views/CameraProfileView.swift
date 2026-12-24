import RecipeCore
import SwiftUI

/// What the camera holds right now. View only: nothing here writes to the camera,
/// and browsing slots here never changes which slot a send would go to.
struct CameraProfileView: View {
    @Bindable var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shownSlot = 1

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            // Both columns open with a label, so the first slot row and the settings card start on the same line.
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    SectionLabel(text: "Custom slots")
                    VStack(spacing: 4) {
                        ForEach(model.slots) { slot in
                            SlotRow(slot: slot, isSelected: shownSlot == slot.index, emptyHint: "Nothing saved here") {
                                withAnimation(reduceMotion ? nil : Motion.settle) { shownSlot = slot.index }
                            }
                        }
                    }
                }
                .frame(width: 250)
                VStack(alignment: .leading, spacing: 8) {
                    SectionLabel(text: "Slot C\(shownSlot)")
                    ScrollView { detail.frame(maxWidth: .infinity, alignment: .topLeading) }
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            footer
        }
        .padding(24)
        .frame(width: 740, height: 640)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("On Your Camera").font(.title2.weight(.bold)).tracking(-0.3).accessibilityAddTraits(.isHeader)
                if let identity = model.identity {
                    Text("\(identity.model) · read over \(identity.transport.rawValue)").font(.callout).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            Label("View only", systemImage: "eye")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8).padding(.vertical, 4)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .help("Nothing on this screen can change the camera.")
        }
    }

    /// Always one card, whatever the slot holds, so the right column keeps its shape while browsing.
    @ViewBuilder private var detail: some View {
        if let slot = model.slots.first(where: { $0.index == shownSlot }) {
            Card {
                if slot.inUse { contents(of: slot) } else { emptySlot(slot) }
            }
            .id(slot.index)
            .transition(.opacity)
        }
    }

    private func contents(of slot: CameraSlot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(slot.name.isEmpty ? "Unnamed" : slot.name)
                .font(.title3.weight(.semibold)).lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Divider()
            if let problem = slot.problem {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityLabel("Warning")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(problem).fontWeight(.medium)
                        Text("This app won’t write to C\(slot.index).").foregroundStyle(.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .font(.callout)
                .accessibilityElement(children: .combine)
            }
            if let settings = slot.settings { SettingsGrid(settings: settings) }
        }
    }

    private func emptySlot(_ slot: CameraSlot) -> some View {
        VStack(spacing: 8) {
            Image(systemName: "square.dashed").font(.largeTitle).foregroundStyle(.tertiary).accessibilityHidden(true)
            Text("C\(slot.index) Is Empty").font(.headline)
            Text("Nothing is saved in this slot. To send a recipe here, save to it on the camera first.")
                .font(.callout).foregroundStyle(.secondary)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .accessibilityElement(children: .combine)
    }

    private var footer: some View {
        VStack(spacing: 16) {
            Divider().padding(.horizontal, -24)
            HStack(spacing: 12) {
                if model.layoutConfirmed {
                    Text("Read when the camera connected. Reconnect to read it again.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Done") { model.showsCameraProfile = false }.keyboardShortcut(.defaultAction)
                } else {
                    // The one instruction that gates the first send: full contrast, not caption grey.
                    Label {
                        Text("Compare each slot with EDIT/SAVE CUSTOM SETTING on the camera. If anything differs, don’t send. Disconnect instead.")
                            .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "checklist").foregroundStyle(.tint)
                    }
                    .font(.callout)
                    Spacer(minLength: 0)
                    Button("Close") { model.showsCameraProfile = false }.keyboardShortcut(.cancelAction)
                    Button("They Match") { model.confirmLayout(); model.showsCameraProfile = false }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
    }
}
