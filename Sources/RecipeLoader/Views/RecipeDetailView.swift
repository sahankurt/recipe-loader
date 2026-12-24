import RecipeCore
import SwiftUI

struct RecipeDetailView: View {
    @Bindable var model: AppModel

    @State private var confirmsDelete = false

    var body: some View {
        Group {
            if let recipe = model.selectedRecipe {
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        header(recipe)
                        settings(recipe)
                        if !(recipe.notes + (recipe.settings?.manualSteps ?? [])).isEmpty { notes(recipe) }
                    }
                    .padding(28)
                    .frame(maxWidth: 720, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                .id(recipe)
                .transition(.opacity)
            } else {
                ContentUnavailableView("Choose a Recipe", systemImage: "camera.filters",
                                       description: Text("Pick one from the list, then click a slot on the right to put it there."))
                    .frame(maxHeight: .infinity)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { SendBar(model: model) }
    }

    private func header(_ recipe: Recipe) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if let url = recipe.imageURL {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Rectangle().fill(.quaternary)
                }
                .frame(height: 260)
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            Text(recipe.name)
                .font(.system(size: 34, weight: .bold))
                .tracking(-0.6)
            HStack(spacing: 8) {
                Text(recipe.origin.rawValue)
                if let sensor = recipe.sensor { Text("·"); Text(sensor) }
                if let page = recipe.pageURL {
                    Text("·")
                    Link("View original", destination: page)
                }
                if recipe.origin == .custom {
                    Spacer()
                    Button("Edit") { model.editing = recipe }
                    Button("Delete…", role: .destructive) { confirmsDelete = true }
                        .confirmationDialog("Delete “\(recipe.name)”?", isPresented: $confirmsDelete) {
                            Button("Delete Recipe", role: .destructive) { model.deleteCustom(recipe) }
                        } message: {
                            Text("It’s removed from this Mac. A copy already sent to the camera stays there.")
                        }
                }
            }
            .font(.callout)
            .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func settings(_ recipe: Recipe) -> some View {
        if let settings = recipe.settings {
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(text: "Settings")
                Card { SettingsGrid(settings: settings) }
            }
        } else if recipe.isLocked {
            Card {
                Label("\(recipe.origin.rawValue) keeps this recipe’s settings for its members. Open the original page to view it there.",
                      systemImage: "lock.fill")
                    .foregroundStyle(.secondary)
            }
        } else if let error = model.detailError {
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    Label("These settings couldn’t be read", systemImage: "exclamationmark.triangle.fill")
                        .font(.callout.weight(.semibold)).foregroundStyle(.orange)
                    Text(error).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 12) {
                        Button("Try Again") { Task { await model.loadSelectedDetails() } }
                        if let page = recipe.pageURL { Link("Open the original page", destination: page) }
                    }
                }
            }
        } else {
            // Same shape as the real card, so nothing jumps when the settings arrive.
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(text: "Settings")
                Card { SettingsGrid(settings: RecipeSettings(film: .provia)) }
                    .redacted(reason: .placeholder)
                    .accessibilityLabel("Loading settings")
            }
        }
    }

    private func notes(_ recipe: Recipe) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel(text: "Notes")
            Card {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach((recipe.settings?.manualSteps ?? []) + recipe.notes, id: \.self) { note in
                        // ISO and exposure are never written to a slot; the user sets them on the camera.
                        let manual = note.hasPrefix("ISO") || note.hasPrefix("Exposure") || note.hasPrefix("Set ")
                        Label(note, systemImage: manual ? "hand.point.up.left" : "info.circle")
                            .foregroundStyle(manual ? .primary : .secondary)
                    }
                }
                .font(.callout)
            }
        }
    }
}

/// The one primary action. Shows what is queued, or what to do next.
private struct SendBar: View {
    @Bindable var model: AppModel

    var body: some View {
        let count = model.staged.count
        HStack(spacing: 12) {
            Label(message, systemImage: symbol)
                .foregroundStyle(model.notice == nil ? .secondary : .primary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            if count > 0 {
                Button("Clear") { withAnimation(Motion.settle) { model.clearStaged() } }
                    .controlSize(.large)
                    .help("Take every queued recipe off its slot")
            } else if model.recipeBlocker == nil,
                      let slot = SlotChooser.suggestedSlot(in: model.slots, taken: Set(model.staged.keys)) {
                Button("Add to C\(slot)") { withAnimation(Motion.settle) { model.toggleStage(slot) } }
                    .controlSize(.large)
            }
            Button {
                model.beginSend()
            } label: {
                Text(count <= 1 ? "Send to Camera…" : "Send \(count) to Camera…")
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .padding(.horizontal, 8)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(count == 0)
            .keyboardShortcut(.return, modifiers: .command)
        }
        .font(.callout)
        // Text here changes in step with the slot rows; cross-fading it would show two messages on top of each other.
        .transaction { $0.animation = nil }
        .padding(.horizontal, 28)
        .padding(.vertical, 12)
        .background(Color.window)
        .topHairline()
    }

    private var symbol: String {
        if model.notice != nil { return "exclamationmark.circle" }
        return model.staged.isEmpty ? "info.circle" : "tray.full"
    }

    private var message: String {
        if let notice = model.notice { return notice }
        let queued = model.staged.sorted { $0.key < $1.key }
        if let only = queued.first, queued.count == 1 { return "Ready: “\(only.value.name)” for C\(only.key)" }
        if !queued.isEmpty { return "\(queued.count) recipes ready for \(queued.map { "C\($0.key)" }.joined(separator: ", "))" }
        return model.recipeBlocker ?? "Click a slot on the right to queue this recipe"
    }
}
