import SwiftUI

// MARK: - Shared settings chrome

extension View {
    /// Card on the single modal background: no extra material or fill, just a
    /// barely visible hairline like the chat transcript frames.
    func settingsPanel(cornerRadius: CGFloat = 16) -> some View {
        overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(GlassTheme.hairline, lineWidth: GlassTheme.hairlineWidth)
        )
    }

    /// Flat row inside a settings panel with the same faint hairline.
    func settingsRow(cornerRadius: CGFloat = 12) -> some View {
        overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(GlassTheme.hairline, lineWidth: GlassTheme.hairlineWidth)
        )
    }

    /// Input surface without any fill: the only background is the modal itself.
    func settingsField(cornerRadius: CGFloat = 12) -> some View {
        overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(GlassTheme.hairline, lineWidth: GlassTheme.hairlineWidth)
        )
    }
}

/// Consistent tab heading: neutral icon, one title and at most one short line.
struct SettingsTabHeader<Trailing: View>: View {
    let icon: String
    let title: String
    var subtitle: String = ""
    private let trailing: () -> Trailing

    init(
        icon: String,
        title: String,
        subtitle: String = "",
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.icon = icon
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            SettingsIconBadge(icon: icon, size: 34, iconSize: 12)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.glass(16, .semibold))
                    .foregroundStyle(GlassTheme.text)
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.glass(11))
                        .foregroundStyle(GlassTheme.tertiary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 6)
            trailing()
        }
    }
}

extension SettingsTabHeader where Trailing == EmptyView {
    init(icon: String, title: String, subtitle: String = "") {
        self.init(icon: icon, title: title, subtitle: subtitle, trailing: { EmptyView() })
    }
}

/// Titled group of settings on one hairline panel.
struct SettingsSection<Content: View, Trailing: View>: View {
    let title: String
    private let trailing: () -> Trailing
    private let content: () -> Content

    init(
        title: String,
        @ViewBuilder trailing: @escaping () -> Trailing,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.trailing = trailing
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.glass(12, .semibold))
                    .foregroundStyle(GlassTheme.secondary)
                Spacer(minLength: 6)
                trailing()
            }
            .padding(.horizontal, 2)

            VStack(alignment: .leading, spacing: 12) {
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .settingsPanel(cornerRadius: 16)
        }
    }
}

extension SettingsSection where Trailing == EmptyView {
    init(title: String, @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, trailing: { EmptyView() }, content: content)
    }
}

/// Label + short subtitle on the left, a single control on the right.
struct SettingsRow<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    var monoSubtitle: Bool = false
    private let trailing: () -> Trailing

    init(
        title: String,
        subtitle: String? = nil,
        monoSubtitle: Bool = false,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.title = title
        self.subtitle = subtitle
        self.monoSubtitle = monoSubtitle
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.glass(12.5, .medium))
                    .foregroundStyle(GlassTheme.text)
                    .lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(monoSubtitle ? .glassMono(10) : .glass(11))
                        .foregroundStyle(GlassTheme.tertiary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
    }
}

extension SettingsRow where Trailing == EmptyView {
    init(title: String, subtitle: String? = nil, monoSubtitle: Bool = false) {
        self.init(title: title, subtitle: subtitle, monoSubtitle: monoSubtitle, trailing: { EmptyView() })
    }
}

/// Collapsible group for rarely changed or advanced settings.
struct SettingsDisclosure<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title: String
    var subtitle: String? = nil
    var framed: Bool = true
    @Binding var isExpanded: Bool
    private let content: () -> Content

    init(
        title: String,
        subtitle: String? = nil,
        framed: Bool = true,
        isExpanded: Binding<Bool>,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.framed = framed
        self._isExpanded = isExpanded
        self.content = content
    }

    var body: some View {
        if framed {
            disclosure.settingsPanel(cornerRadius: 16)
        } else {
            disclosure
        }
    }

    private var disclosure: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.16)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.glass(12.5, .medium))
                            .foregroundStyle(GlassTheme.text)
                        if let subtitle, !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.glass(11))
                                .foregroundStyle(GlassTheme.tertiary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(GlassTheme.tertiary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                }
                .padding(.horizontal, framed ? 14 : 0)
                .padding(.vertical, framed ? 11 : 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                SettingsDivider()
                    .padding(.top, framed ? 0 : 8)
                VStack(alignment: .leading, spacing: 12) {
                    content()
                }
                .padding(framed ? 14 : 0)
                .padding(.top, framed ? 0 : 12)
            }
        }
    }
}

struct SettingsDivider: View {
    var body: some View {
        Rectangle()
            .fill(GlassTheme.hairline)
            .frame(height: 0.5)
    }
}

/// Neutral icon in a thin circle; settings never paint icons amber.
struct SettingsIconBadge: View {
    let icon: String
    var size: CGFloat = 32
    var iconSize: CGFloat = 11.5

    var body: some View {
        ZStack {
            Circle().strokeBorder(GlassTheme.hairline, lineWidth: GlassTheme.hairlineWidth)
            Image(systemName: icon)
                .font(.system(size: iconSize, weight: .medium))
                .foregroundStyle(GlassTheme.secondary)
        }
        .frame(width: size, height: size)
    }
}

/// Plain badge on the modal background: hairline only, no capsule fill.
struct SettingsBadge: View {
    let text: String
    var color: Color = GlassTheme.secondary
    var icon: String? = nil
    var dot: Bool = false
    var mono: Bool = false

    var body: some View {
        HStack(spacing: 5) {
            if dot {
                Circle().fill(color).frame(width: 6, height: 6)
            }
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 9, weight: .bold))
            }
            Text(text)
                .font(mono ? .glassMono(10, .medium) : .glass(10.5, .medium))
                .lineLimit(1)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .overlay(Capsule().strokeBorder(GlassTheme.hairline, lineWidth: GlassTheme.hairlineWidth))
    }
}

/// Compact Low/High/Max switch used in settings and provider model editors.
struct SettingsEffortPicker: View {
    @Binding var effort: ReasoningEffort
    var compact: Bool = true

    var body: some View {
        HStack(spacing: 2) {
            ForEach(ReasoningEffort.allCases) { item in
                let selected = effort == item
                Button {
                    effort = item
                } label: {
                    Text(item.title)
                        .font(.glass(compact ? 10.5 : 12, selected ? .semibold : .medium))
                        .foregroundStyle(selected ? GlassTheme.text : GlassTheme.secondary)
                        .padding(.horizontal, compact ? 7 : 10)
                        .padding(.vertical, compact ? 4 : 6)
                        .overlay {
                            if selected {
                                Capsule().strokeBorder(GlassTheme.hairlineStrong, lineWidth: GlassTheme.hairlineWidth)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .overlay(Capsule().strokeBorder(GlassTheme.hairline, lineWidth: GlassTheme.hairlineWidth))
    }
}
