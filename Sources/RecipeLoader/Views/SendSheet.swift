import RecipeCore
import SwiftUI

/// The whole send in one sheet: one confirmation, then progress, then the result.
struct SendSheet: View {
    @Bindable var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            switch model.send {
            case .idle: EmptyView()
            case .confirming: confirm(model.sendItems)
            case .sending(let fraction, let status): sending(status, fraction: fraction)
            case .done(let checks, let title, let undone): done(checks, title: title, undone: undone)
            case .failed(let message): stopped(message, wroteNothing: false)
            case .refused(let message): stopped(message, wroteNothing: true)
            }
        }
        .padding(24)
        .frame(width: 520)
        .animation(reduceMotion ? nil : Motion.settle, value: model.send)
        .interactiveDismissDisabled()
    }

    private func heading(_ text: String) -> some View {
        Text(text)
            .font(.title2.weight(.bold)).tracking(-0.3)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    // MARK: Confirm

    private func confirm(_ items: [SendItem]) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            heading(items.count == 1 ? "Replace C\(items[0].slot)?" : "Replace \(items.count) slots?")
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(items) { item in
                        ItemCard(item: item, current: model.slots.first { $0.index == item.slot }, startsOpen: items.count == 1)
                    }
                }
            }
            .frame(maxHeight: 330)
            if model.identity?.isTested == false {
                WarningNote(title: "Untested camera",
                            detail: "This could put wrong values on your camera. Your current settings are backed up first, and Undo puts them back.")
            }
            HStack(spacing: 12) {
                Label("The camera is read first. If anything on it has changed, nothing is sent.", systemImage: "checkmark.shield")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Button("Cancel", role: .cancel) { model.closeSend() }.keyboardShortcut(.cancelAction)
                Button("Send to Camera") { Task { await model.commitSend() } }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    // MARK: Progress and result

    private func sending(_ status: String, fraction: Double) -> some View {
        let progress = min(max(fraction, 0), 1)
        return VStack(alignment: .leading, spacing: 16) {
            heading("Sending to Camera")
            VStack(alignment: .leading, spacing: 8) {
                ProgressView(value: progress).accessibilityLabel("Sending to camera")
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(status).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Text(progress.formatted(.percent.precision(.fractionLength(0))))
                        .monospacedDigit()
                        .transaction { $0.animation = nil }   // the number steps, it doesn't cross-fade
                        .accessibilityHidden(true)            // the bar already reports it
                }
                .font(.callout).foregroundStyle(.secondary)
            }
            WarningNote(title: "Keep the camera on and close by.")
        }
    }

    private func done(_ checks: [SafetyCheck], title: String, undone: Bool) -> some View {
        let allPassed = checks.allSatisfy(\.passed)
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                ResultMark(symbol: allPassed ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                           color: allPassed ? .green : .orange, bouncesOnce: allPassed)
                heading(allPassed ? title : "Sent, but a check didn’t pass")
            }
            CheckSummary(checks: checks)
            HStack {
                if model.canUndo && !undone { Button("Undo") { Task { await model.undoLastSend() } } }
                Spacer()
                Button("Done") { model.closeSend() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
    }

    /// `wroteNothing` separates a refusal by a safety check from a failure partway through a send.
    private func stopped(_ message: String, wroteNothing: Bool) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                ResultMark(symbol: wroteNothing ? "hand.raised.fill" : "xmark.octagon.fill",
                           color: wroteNothing ? .orange : .red, bouncesOnce: false)
                heading(wroteNothing ? "Not Sent" : "Stopped")
            }
            Text(message).fixedSize(horizontal: false, vertical: true)
            if wroteNothing {
                Label("A safety check stopped this before anything was sent. Your camera is unchanged.", systemImage: "checkmark.shield")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                WarningNote(title: "Check the slots on the camera before trying again.")
            }
            HStack {
                if model.canUndo && !wroteNothing { Button("Undo Last Send") { Task { await model.undoLastSend() } } }
                Spacer()
                Button("Close") { model.closeSend() }.keyboardShortcut(.defaultAction)
            }
        }
    }
}

/// The large symbol beside a result title. The title carries the meaning, so the symbol is decorative.
private struct ResultMark: View {
    let symbol: String
    let color: Color
    /// Only the success mark moves, and only once.
    let bouncesOnce: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hasBounced = false

    var body: some View {
        Image(systemName: symbol)
            .font(.largeTitle)
            .foregroundStyle(color)
            .symbolEffect(.bounce, value: hasBounced)
            .accessibilityHidden(true)
            .onAppear { if bouncesOnce && !reduceMotion { hasBounced = true } }
    }
}

/// A disclosure whose whole label is the click target, with hover and pressed feedback.
private struct DisclosureRow: View {
    let title: String
    @Binding var isOpen: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        Button {
            withAnimation(reduceMotion ? nil : Motion.settle) { isOpen.toggle() }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .frame(width: 12)
                Text(title).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(.quaternary.opacity(isHovered ? 0.6 : 0), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(PressableStyle())
        .padding(.horizontal, -8).padding(.vertical, -4)   // the hover fill bleeds out; the text stays on the card's edge
        .onHover { isHovered = $0 }
        .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
    }
}

/// The checks behind a result. Passed checks stay folded away; a failed one is always in view.
private struct CheckSummary: View {
    let checks: [SafetyCheck]
    @State private var showsPassed = false

    var body: some View {
        let failed = checks.filter { !$0.passed }
        let passed = checks.filter(\.passed)
        if !checks.isEmpty {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if !failed.isEmpty { Card { rows(failed) } }
                    if !passed.isEmpty {
                        Card {
                            VStack(alignment: .leading, spacing: 12) {
                                DisclosureRow(title: passedTitle(passed.count, anyFailed: !failed.isEmpty), isOpen: $showsPassed)
                                if showsPassed { rows(passed).transition(.opacity) }
                            }
                        }
                    }
                }
            }
            .frame(maxHeight: 300)
        }
    }

    private func passedTitle(_ count: Int, anyFailed: Bool) -> String {
        if anyFailed { return count == 1 ? "1 other check passed" : "\(count) other checks passed" }
        return count == 1 ? "1 check passed" : "All \(count) checks passed"
    }

    private func rows(_ checks: [SafetyCheck]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(checks) {
                ChecklistRow(title: $0.title, detail: $0.detail, passed: $0.passed)
                    .accessibilityElement(children: .combine)
            }
        }
    }
}

/// One slot's replacement: what it holds now, what it will hold, and the settings that differ.
private struct ItemCard: View {
    let item: SendItem
    let current: CameraSlot?
    @State private var isOpen: Bool

    init(item: SendItem, current: CameraSlot?, startsOpen: Bool) {
        self.item = item
        self.current = current
        _isOpen = State(initialValue: startsOpen)
    }

    var body: some View {
        let changes = item.settings.asStored.changes(from: current?.settings)
        let oldName = (current?.name).flatMap { $0.isEmpty ? nil : "“\($0)”" } ?? "Unnamed"
        let newName = "“\(item.name)”"
        Card {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text("C\(item.slot)").font(.caption.weight(.bold)).monospacedDigit()
                        .frame(width: 30, height: 22)
                        .background(.tint, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .foregroundStyle(.white)
                    Text(oldName).strikethrough().foregroundStyle(.secondary).lineLimit(1)
                    Image(systemName: "arrow.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    // The new name is the one that matters: it keeps its width and the old one truncates.
                    Text(newName).fontWeight(.semibold).lineLimit(1).layoutPriority(1)
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Slot C\(item.slot): \(oldName) becomes \(newName)")
                .help("C\(item.slot): \(oldName) → \(newName)")
                ForEach(item.settings.manualSteps, id: \.self) { step in
                    Label {
                        Text(step).fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: "hand.point.up.left").foregroundStyle(.orange)
                    }
                    .font(.callout)
                }
                if changes.isEmpty {
                    Text("No settings change").font(.callout).foregroundStyle(.secondary)
                } else {
                    DisclosureRow(title: changes.count == 1 ? "1 setting changes" : "\(changes.count) settings change", isOpen: $isOpen)
                    if isOpen { changeGrid(changes).transition(.opacity) }
                }
            }
        }
    }

    private func changeGrid(_ changes: [FieldChange]) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
            ForEach(changes) { change in
                GridRow {
                    Text(change.field).foregroundStyle(.secondary)
                    Text(change.before).strikethrough().foregroundStyle(.secondary).accessibilityLabel("was \(change.before)")
                    Image(systemName: "arrow.right").font(.caption).foregroundStyle(.tertiary).accessibilityHidden(true)
                    Text(change.after).fontWeight(.medium).accessibilityLabel("now \(change.after)")
                }
            }
        }
        .font(.callout).monospacedDigit()
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 4)
    }
}
