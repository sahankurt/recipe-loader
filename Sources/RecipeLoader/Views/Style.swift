import AppKit
import RecipeCore
import SwiftUI

extension Color {
    /// The one background every column, bar and the title bar share, so the window reads as a single surface.
    static let window = Color(nsColor: .windowBackgroundColor)
}

enum Motion {
    /// Critically damped: settles without overshoot. Used for every state change.
    static let settle = Animation.spring(response: 0.35, dampingFraction: 1)
}

/// Feedback on press, not on release, plus a quiet highlight under the pointer. Neither changes the layout.
struct PressableStyle: ButtonStyle {
    var cornerRadius: CGFloat = 10

    func makeBody(configuration: Configuration) -> some View {
        PressableBody(configuration: configuration, cornerRadius: cornerRadius)
    }
}

private struct PressableBody: View {
    let configuration: ButtonStyle.Configuration
    let cornerRadius: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        configuration.label
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(.primary.opacity(isHovered && isEnabled ? 0.05 : 0))
                    .allowsHitTesting(false)
            }
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .onHover { isHovered = $0 }
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
            .animation(.easeOut(duration: 0.12), value: isHovered)
    }
}

struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct SectionLabel: View {
    let text: String
    var body: some View {
        Text(text.uppercased())
            .font(.caption.weight(.semibold))
            .tracking(0.6)
            .foregroundStyle(.secondary)
    }
}

struct ChecklistRow: View {
    let title: String
    let detail: String
    let passed: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: passed ? "checkmark.circle.fill" : "xmark.octagon.fill")
                .foregroundStyle(passed ? Color.green : Color.red)
                .accessibilityLabel(passed ? "Passed" : "Failed")
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.medium))
                Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A recipe's settings in the camera's menu order.
struct SettingsGrid: View {
    let settings: RecipeSettings

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 9) {
            ForEach(settings.rows, id: \.field) { row in
                GridRow {
                    Text(row.field).foregroundStyle(.secondary)
                    Text(row.value).fontWeight(.medium).monospacedDigit()
                }
            }
        }
    }
}

extension View {
    /// A one-point line along the top edge. A `Divider` here would turn vertical inside the window's side-by-side layout.
    func topHairline() -> some View {
        overlay(alignment: .top) { Rectangle().fill(.separator).frame(height: 1).accessibilityHidden(true) }
    }
}

/// An orange-tinted row for something the user must not miss. The symbol carries the meaning as well as the colour.
struct WarningNote: View {
    let title: String
    var detail: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityLabel("Warning")
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.medium))
                if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
