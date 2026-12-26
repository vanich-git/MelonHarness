import SwiftUI

struct MelonMark: View {
    var size: CGFloat = 28
    var glow: Bool = false

    var body: some View {
        ZStack {
            if glow {
                Circle()
                    .fill(GlassTheme.accent.opacity(0.18))
                    .frame(width: size * 2.5, height: size * 2.5)
            }
            Image("MelonMark")
                .resizable()
                .renderingMode(.template)
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .foregroundStyle(GlassTheme.accent)
                .shadow(color: .black.opacity(0.22), radius: size * 0.12, x: 0, y: size * 0.08)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
