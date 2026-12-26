import SwiftUI
import AppKit

/// Glass popover for the agent access mode. Replaces the system Menu in the
/// composer: flat card, even rows, hover contrast and a pointing-hand cursor,
/// matching the model picker next to it.
struct AccessModePopover: View {
    @EnvironmentObject private var model: AppModel
    @Binding var isPresented: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text("ДОСТУП АГЕНТА")
                    .font(.glassMono(10, .semibold))
                    .tracking(1.3)
                    .foregroundStyle(GlassTheme.tertiary)
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 9)
            .padding(.top, 6)
            .padding(.bottom, 5)

            ForEach(AccessMode.allCases) { mode in
                AccessModeRow(mode: mode, selected: model.config.accessMode == mode) {
                    model.setAccessMode(mode)
                    isPresented = false
                }
            }

            Text(AccessMode.scopeNote)
                .font(.glass(10))
                .foregroundStyle(GlassTheme.tertiary)
                .lineSpacing(1.5)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 9)
                .padding(.top, 6)
                .padding(.bottom, 4)
        }
        .padding(8)
        .frame(width: 300)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(GlassTheme.surface.opacity(0.97))
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.07), lineWidth: 0.5)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.45), radius: 22, x: 0, y: 10)
        .preferredColorScheme(.dark)
    }
}

private struct AccessModeRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let mode: AccessMode
    let selected: Bool
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(Color.white.opacity(hovering ? 0.075 : 0.045))
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(GlassTheme.border.opacity(0.7), lineWidth: 0.5)
                    Image(systemName: mode.icon)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(selected ? GlassTheme.accent : GlassTheme.secondary)
                }
                .frame(width: 24, height: 24)

                VStack(alignment: .leading, spacing: 2) {
                    Text(mode.title)
                        .font(.glass(12.5, .medium))
                        .foregroundStyle(GlassTheme.text.opacity(0.96))
                        .lineLimit(1)
                    Text(mode.detail)
                        .font(.glass(10.5))
                        .foregroundStyle(GlassTheme.secondary.opacity(0.86))
                        .lineSpacing(1.6)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(GlassTheme.accent)
                        .padding(.top, 5)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .background {
                if hovering {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.white.opacity(0.055))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onHover { inside in
            hovering = inside
            if inside {
                NSCursor.pointingHand.set()
            } else {
                NSCursor.arrow.set()
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovering)
        .help(mode.detail)
    }
}
