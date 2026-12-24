import RecipeCore
import SwiftUI

/// Make or change one of your own recipes. Every control only offers values the camera's menu has.
struct RecipeEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var name: String
    @State private var settings: RecipeSettings
    private let original: Recipe
    private let overUSB: Bool
    private let onSave: (Recipe) -> Void

    private static let presets: [WhiteBalance] = [.auto, .autoWhitePriority, .autoAmbiencePriority, .daylight, .shade,
                                                  .fluorescent1, .fluorescent2, .fluorescent3, .incandescent, .underwater]
    private static let kelvinRange = 2500...10000, kelvinStep = 10, startingKelvin = 5500
    /// The grouped form insets its sections by this much; the header and bottom bar line up with them.
    private static let formInset: CGFloat = 20

    init(recipe: Recipe, overUSB: Bool, onSave: @escaping (Recipe) -> Void) {
        original = recipe
        self.overUSB = overUSB
        self.onSave = onSave
        _name = State(initialValue: recipe.name)
        _settings = State(initialValue: recipe.settings ?? RecipeSettings(film: .provia))
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Form {
                Section {
                    TextField("Name", text: $name, prompt: Text("My Recipe"))
                    // Always present, so typing the first letter doesn't push the form down.
                    LabeledContent("On the camera", value: trimmedName.isEmpty ? "—" : SlotName.suggested(from: trimmedName))
                } footer: {
                    Text("Slot names on the camera hold up to \(SlotName.maxLength) plain characters.")
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Section("Film") {
                    Picker("Film Simulation", selection: $settings.film) {
                        ForEach(FilmSimulation.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    strength("Grain Effect", $settings.grain)
                    if settings.grain != .off {
                        Picker("Grain Size", selection: $settings.grainSize) {
                            ForEach(GrainSize.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                    }
                    if settings.film.takesMonoTint {
                        number("Mono Warm/Cool", $settings.monoWarmCool, -9...9)
                        number("Mono Magenta/Green", $settings.monoMagentaGreen, -9...9)
                    }
                    if !settings.film.isMonochrome {
                        strength("Color Chrome Effect", $settings.colorChrome)
                        strength("Color Chrome FX Blue", $settings.colorChromeBlue)
                        number("Color", $settings.color, -4...4)
                    }
                    strength("Smooth Skin Effect", $settings.smoothSkin)
                }
                Section("White Balance") {
                    Picker("White Balance", selection: whiteBalanceChoice) {
                        ForEach(Self.presets.indices, id: \.self) { Text(Self.presets[$0].label).tag($0) }
                        Text("Kelvin").tag(Self.presets.count)
                    }
                    if case .kelvin(let kelvin) = settings.whiteBalance {
                        stepped("Color Temperature", "\(kelvin) K") {
                            Stepper("Color Temperature", value: Binding(get: { kelvin }, set: { settings.whiteBalance = .kelvin($0) }),
                                    in: Self.kelvinRange, step: Self.kelvinStep)
                        }
                    }
                    number("Shift Red", $settings.wbShiftRed, -9...9)
                    number("Shift Blue", $settings.wbShiftBlue, -9...9)
                }
                Section("Tone") {
                    Picker("Dynamic Range", selection: $settings.dynamicRange) {
                        ForEach(DynamicRange.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    tone("Highlight", $settings.highlight)
                    tone("Shadow", $settings.shadow)
                    number("Sharpness", $settings.sharpness, -4...4)
                    number("Noise Reduction", $settings.noiseReduction, -4...4)
                    number("Clarity", $settings.clarity, -5...5)
                }
            }
            .formStyle(.grouped)

            bottomBar
        }
        .frame(width: 480, height: 600)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(original.name.isEmpty ? "New Recipe" : "Edit Recipe")
                .font(.title2.weight(.bold)).tracking(-0.3)
                .accessibilityAddTraits(.isHeader)
            Text("Each control offers only what the camera’s menu has.")
                .font(.callout).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Self.formInset)
        .padding(.top, 24)
        .padding(.bottom, 4)
    }

    private var bottomBar: some View {
        let refusal = settings.writeRefusal(overUSB: overUSB)
        return VStack(alignment: .leading, spacing: 12) {
            if let refusal {
                WarningNote(title: "You can save this, but it can’t be sent yet.", detail: refusal)
                    .transition(.opacity)
            }
            HStack(spacing: 12) {
                if trimmedName.isEmpty {
                    Text("Name the recipe to save it.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    onSave(Recipe(id: original.id, name: trimmedName, origin: .custom, pageURL: nil, settings: settings.asEdited))
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(trimmedName.isEmpty)
            }
        }
        .padding(.horizontal, Self.formInset)
        .padding(.vertical, 16)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
        .animation(reduceMotion ? nil : Motion.settle, value: refusal)
    }

    /// The picker shows the presets and one "Kelvin" entry; the temperature itself has its own row.
    private var whiteBalanceChoice: Binding<Int> {
        Binding {
            Self.presets.firstIndex(of: settings.whiteBalance) ?? Self.presets.count
        } set: { index in
            if index < Self.presets.count { settings.whiteBalance = Self.presets[index] }
            else if case .kelvin = settings.whiteBalance {} else { settings.whiteBalance = .kelvin(Self.startingKelvin) }
        }
    }

    private func strength(_ title: String, _ value: Binding<Strength>) -> some View {
        Picker(title, selection: value) {
            ForEach(Strength.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
    }

    private func number(_ title: String, _ value: Binding<Int>, _ range: ClosedRange<Int>) -> some View {
        stepped(title, value.wrappedValue > 0 ? "+\(value.wrappedValue)" : "\(value.wrappedValue)") { Stepper(title, value: value, in: range) }
    }

    private func tone(_ title: String, _ value: Binding<Double>) -> some View {
        stepped(title, (value.wrappedValue > 0 ? "+" : "") + value.wrappedValue.formatted()) { Stepper(title, value: value, in: -2...4, step: 0.5) }
    }

    /// A row with its value on the right, next to the stepper that changes it.
    /// The stepper carries the row's title for VoiceOver; `labelsHidden` keeps it off screen.
    private func stepped(_ title: String, _ value: String, @ViewBuilder stepper: () -> some View) -> some View {
        LabeledContent(title) {
            HStack(spacing: 8) {
                Text(value).monospacedDigit()
                stepper().labelsHidden()
            }
        }
    }
}

private extension FilmSimulation {
    /// Sepia is black-and-white but has no warm/cool or magenta/green tint of its own.
    var takesMonoTint: Bool { isMonochrome && self != .sepia }
}

private extension RecipeSettings {
    /// Drops values that only apply to the other kind of film, so a hidden control can't leave something behind.
    var asEdited: RecipeSettings {
        var copy = self
        if film.isMonochrome { copy.color = 0; copy.colorChrome = .off; copy.colorChromeBlue = .off }
        if !film.takesMonoTint { copy.monoWarmCool = 0; copy.monoMagentaGreen = 0 }
        if grain == .off { copy.grainSize = .small }
        return copy
    }
}

