import SwiftUI
import AppKit

/// Shared app-active flag for decorative timelines: they pause while the app
/// is in the background so idle CPU stays low.
final class AppActivity: ObservableObject {
    static let shared = AppActivity()
    @Published private(set) var isActive: Bool = true

    private init() {
        isActive = NSApp?.isActive ?? true
        let center = NotificationCenter.default
        center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.isActive = true
        }
        center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.isActive = false
        }
    }
}

enum GlassSheetMetrics {
    /// Sheet content sizes are capped to the visible screen so no modal is cut
    /// off at the top or bottom on small displays, camera-notch viewports or
    /// when the main window is small.
    @MainActor
    static func size(preferredWidth: CGFloat, preferredHeight: CGFloat) -> CGSize {
        let visible = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let width = min(preferredWidth, max(420, visible.width - 96))
        let height = min(preferredHeight, max(360, visible.height - 128))
        return CGSize(width: width, height: height)
    }
}

// MARK: - Window layout

/// One equal gutter between the rail, every panel and the window edges:
/// 4 pt on the sides, on top and at the bottom.
enum GlassLayout {
    static let gutter: CGFloat = 4
    static let railWidth: CGFloat = 35
    static let panelRadius: CGFloat = 14
    static let composerRadius: CGFloat = 16
    static let topBarHeight: CGFloat = 34
    /// Panels and the rail start below the top bar with the same gutter.
    static let panelTop: CGFloat = gutter + topBarHeight + gutter
}

// MARK: - Palette & type

enum GlassTheme {
    // Dominant sRGB samples from the Display P3 reference. Keep the AppKit
    // window and the SwiftUI title strip on the very same neutral.
    static let background = Color(hex: 0x212121)
    static let windowBackground = NSColor(background)
    static let surface = Color(hex: 0x282828)
    static let chatSurface = Color(hex: 0x121212)
    static let composerSurface = Color(hex: 0x2E2E2E)
    static let userBubble = Color(hex: 0x2C2C2E)
    static let selectedRow = Color(hex: 0x444444)
    static let tile = Color(hex: 0x3D3D3D)
    static let control = Color(hex: 0x525252)
    static let glassTint = surface
    static let codeTint = chatSurface
    static let text = Color(hex: 0xE5E5E5)
    static let heading = Color(hex: 0xD4D4D4)
    static let secondary = Color(hex: 0xBBBBBB)
    static let tertiary = Color(hex: 0xA2A2A2)
    static let faint = Color(hex: 0x898989)

    static let accent = Color(hex: 0xFFDA6C)
    static let accentHover = Color(hex: 0xFFE395)
    static let selectionEdge = Color(hex: 0xF1D895)
    static let accentInk = Color(hex: 0x211C11)

    static let green = Color(hex: 0x8BE5AE)
    static let red = Color(hex: 0xFF7976)
    static let badgeRed = Color(hex: 0xFF4244)
    static let blue = Color(hex: 0x7FB8FF)
    static let link = Color(hex: 0x9EB9FA)
    static let syntaxComment = Color(hex: 0x96A99B)
    static let syntaxString = Color(hex: 0xD9B36C)
    static let syntaxNumber = Color(hex: 0xE79B80)
    static let syntaxKeyword = Color(hex: 0xC792EA)

    static let border = Color.white.opacity(0.09)
    static let borderStrong = Color.white.opacity(0.17)
    static let hairline = Color.white.opacity(0.065)
    static let hairlineStrong = Color.white.opacity(0.12)
    static let hairlineWidth: CGFloat = 0.5

    static func providerColor(_ provider: String) -> Color {
        switch provider {
        case "Anthropic": return Color(hex: 0xEBC08A)
        case "OpenAI": return Color(hex: 0xF2F0E8)
        case "Google": return Color(hex: 0x9AD1FF)
        case "DeepSeek": return Color(hex: 0x97A4FF)
        case "Z.ai": return Color(hex: 0xAAB1FF)
        case "Moonshot": return Color(hex: 0xD7BCFF)
        case "Qwen": return Color(hex: 0xC3A8FF)
        case "Mistral": return Color(hex: 0xFFC08B)
        case "Minimax": return Color(hex: 0xFF7A6B)
        case "xAI": return Color(hex: 0xF4F4F4)
        case "Meta": return Color(hex: 0x8FC8FF)
        default: return accent
        }
    }
}

/// Provider logo for a model, loaded from the asset catalog either in colour
/// or as a monochrome template. Unknown providers fall back to a neutral SF
/// Symbol so every model still has an icon.
struct ModelBrandIcon: View {
    let provider: String
    let modelText: String?
    var size: CGFloat = 16
    var monochrome: Bool = false

    init(provider: String, size: CGFloat = 16, monochrome: Bool = false) {
        self.provider = provider
        self.modelText = nil
        self.size = size
        self.monochrome = monochrome
    }

    init(model: ModelInfo, size: CGFloat = 16, monochrome: Bool = false) {
        self.provider = model.provider
        self.modelText = model.id + " " + model.title
        self.size = size
        self.monochrome = monochrome
    }

    var body: some View {
        Group {
            if let asset = resolvedAsset {
                Image(asset)
                    .resizable()
                    .renderingMode(monochrome ? .template : .original)
                    .interpolation(.high)
                    .scaledToFit()
                    .frame(width: size, height: size)
                    .foregroundStyle(monochrome ? GlassTheme.text.opacity(0.86) : GlassTheme.text)
            } else {
                Image(systemName: "cpu")
                    .font(.system(size: size * 0.72, weight: .medium))
                    .foregroundStyle(monochrome ? GlassTheme.text.opacity(0.86) : GlassTheme.secondary)
                    .frame(width: size, height: size)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var resolvedAsset: String? {
        if let asset = Self.assetName(for: provider) {
            return monochrome ? Self.monoVariant(asset) : asset
        }
        if let modelText, let asset = Self.assetName(forModel: modelText) {
            return monochrome ? Self.monoVariant(asset) : asset
        }
        return nil
    }

    /// Multi-colour logos with gradients need a dedicated single-colour SVG
    /// to stay legible when rendered as a template.
    static func monoVariant(_ asset: String) -> String {
        switch asset {
        case "BrandGemini": return "BrandGeminiMono"
        case "BrandMeta": return "BrandMetaMono"
        default: return asset
        }
    }

    static func assetName(for provider: String) -> String? {
        switch provider {
        case "Anthropic": return "BrandClaude"
        case "OpenAI": return "BrandOpenAI"
        case "Google": return "BrandGemini"
        case "DeepSeek": return "BrandDeepSeek"
        case "Z.ai": return "BrandZhipu"
        case "Moonshot": return "BrandKimi"
        case "Qwen": return "BrandQwen"
        case "Mistral": return "BrandMistral"
        case "Minimax": return "BrandMinimax"
        case "xAI": return "BrandXAI"
        case "Meta": return "BrandMeta"
        default: return nil
        }
    }

    /// Best-effort brand detection for models grouped under a generic
    /// provider ("custom", "other", ...), based on the model id and title.
    static func assetName(forModel text: String) -> String? {
        let lower = text.lowercased()
        let rules: [(String, [String])] = [
            ("BrandClaude", ["claude", "fable", "opus", "sonnet", "haiku"]),
            ("BrandDeepSeek", ["deepseek"]),
            ("BrandGemini", ["gemini", "gemma"]),
            ("BrandKimi", ["kimi", "moonshot"]),
            ("BrandQwen", ["qwen", "qwq"]),
            ("BrandZhipu", ["glm", "zhipu", "z-ai", "zai"]),
            ("BrandMinimax", ["minimax", "mini-max", "abab"]),
            ("BrandXAI", ["grok"]),
            ("BrandMistral", ["mistral", "mixtral", "devstral", "codestral", "magistral"]),
            ("BrandMeta", ["llama"]),
            ("BrandOpenAI", ["gpt", "codex", "chatgpt", "o1-", "o3-", "o4-", "o1 ", "o3 ", "o4 "])
        ]
        for (asset, needles) in rules where needles.contains(where: { lower.contains($0) }) {
            return asset
        }
        return nil
    }
}

extension Color {
    init(hex: UInt32, alpha: Double = 1.0) {
        let red = Double((hex >> 16) & 0xFF) / 255.0
        let green = Double((hex >> 8) & 0xFF) / 255.0
        let blue = Double(hex & 0xFF) / 255.0
        self.init(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }
}

extension Font {
    static func glass(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .default)
    }

    static func glassMono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

// MARK: - Background

struct AuroraGlassBackground: View {
    var body: some View {
        GlassTheme.background
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

// MARK: - Glass surfaces

/// Material surface that becomes an opaque fill when macOS Reduce
/// Transparency is enabled (`accessibilityReduceTransparency`).
struct GlassAdaptiveMaterial<S: Shape>: View {
    let shape: S
    var fallback: Color = GlassTheme.surface
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if reduceTransparency {
            shape.fill(fallback)
        } else {
            shape.fill(.ultraThinMaterial)
        }
    }
}

struct GlassPanelBackground: View {
    var cornerRadius: CGFloat = 26
    var tint: Double = 0.40
    var baseColor: Color = GlassTheme.surface
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        ZStack {
            if reduceTransparency {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(baseColor)
            } else {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(baseColor.opacity(0.88))
            }
        }
    }
}

extension View {
    func glassPanel(
        cornerRadius: CGFloat = 26,
        tint: Double = 0.40,
        border: Color = GlassTheme.hairline,
        baseColor: Color = GlassTheme.surface,
        elevated: Bool = true
    ) -> some View {
        self
            .background {
                GlassPanelBackground(cornerRadius: cornerRadius, tint: tint, baseColor: baseColor)
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(border, lineWidth: GlassTheme.hairlineWidth)
            )
            .shadow(color: .black.opacity(elevated ? 0.26 : 0), radius: 18, x: 0, y: 8)
    }

    func glassPillBackground(active: Bool = false, tint: Double = 0.20) -> some View {
        self
            .background {
                ZStack {
                    GlassAdaptiveMaterial(shape: Capsule(), fallback: GlassTheme.surface)
                    Capsule().fill(GlassTheme.glassTint.opacity(active ? 0.10 : tint))
                    if active {
                        Capsule().fill(Color.white.opacity(0.14))
                    }
                }
            }
            .clipShape(Capsule())
            .overlay(
                Capsule().strokeBorder(active ? GlassTheme.hairlineStrong : GlassTheme.hairline, lineWidth: GlassTheme.hairlineWidth)
            )
    }

    /// Thin, barely visible hairline frame for any shape a control uses.
    func glassHairline<S: InsettableShape>(_ shape: S, color: Color = GlassTheme.hairline) -> some View {
        overlay(shape.strokeBorder(color, lineWidth: GlassTheme.hairlineWidth))
    }
}

// MARK: - Pill controls

enum GlassPillKind {
    case accent
    case glass
    case quiet
    case danger
    /// Settings modal: no fill so the only background is the modal itself.
    case plain
    case plainDanger
}

struct GlassPillButton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let title: String
    var icon: String? = nil
    var kind: GlassPillKind = .glass
    var compact: Bool = false
    var isEnabled: Bool = true
    var help: String? = nil
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: compact ? 10.5 : 11.5, weight: .semibold))
                }
                if !title.isEmpty {
                    Text(title)
                        .font(.glass(compact ? 11.5 : 12.5, .medium))
                        .lineLimit(1)
                }
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, compact ? 11 : 14)
            .padding(.vertical, compact ? 6.5 : 8)
            .background { background }
            .clipShape(Capsule())
            .overlay(Capsule().strokeBorder(stroke, lineWidth: GlassTheme.hairlineWidth))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.42)
        .help(help ?? "")
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: hovering)
    }

    private var foreground: Color {
        switch kind {
        case .accent: return GlassTheme.accentInk
        case .glass: return hovering ? GlassTheme.text : GlassTheme.text.opacity(0.92)
        case .quiet: return hovering ? GlassTheme.text : GlassTheme.secondary
        case .danger: return GlassTheme.red
        case .plain: return hovering ? GlassTheme.text : GlassTheme.text.opacity(0.92)
        case .plainDanger: return GlassTheme.red
        }
    }

    @ViewBuilder
    private var background: some View {
        switch kind {
        case .accent:
            Capsule().fill(hovering ? GlassTheme.accentHover : GlassTheme.accent)
        case .glass:
            ZStack {
                GlassAdaptiveMaterial(shape: Capsule(), fallback: GlassTheme.surface)
                Capsule().fill(GlassTheme.glassTint.opacity(hovering ? 0.10 : 0.22))
                Capsule().fill(Color.white.opacity(hovering ? 0.09 : 0))
            }
        case .quiet:
            ZStack {
                if hovering {
                    GlassAdaptiveMaterial(shape: Capsule(), fallback: GlassTheme.surface)
                    Capsule().fill(Color.white.opacity(0.08))
                }
            }
        case .danger:
            ZStack {
                GlassAdaptiveMaterial(shape: Capsule(), fallback: GlassTheme.surface)
                Capsule().fill(GlassTheme.red.opacity(hovering ? 0.22 : 0.13))
            }
        case .plain:
            Capsule().fill(Color.white.opacity(hovering ? 0.045 : 0))
        case .plainDanger:
            Capsule().fill(GlassTheme.red.opacity(hovering ? 0.08 : 0))
        }
    }

    private var stroke: Color {
        switch kind {
        case .accent: return Color.white.opacity(0.14)
        case .glass: return hovering ? GlassTheme.hairlineStrong : GlassTheme.hairline
        case .quiet: return hovering ? GlassTheme.hairlineStrong : GlassTheme.hairline.opacity(0.7)
        case .danger: return GlassTheme.red.opacity(0.20)
        case .plain: return hovering ? GlassTheme.hairlineStrong : GlassTheme.hairline
        case .plainDanger: return GlassTheme.red.opacity(0.28)
        }
    }
}

/// The title buttons and the rail share the same optical treatment. Only the
/// outer shell uses Liquid Glass; labels, badges and selection sit above it.
private struct NavigationGlass<S: InsettableShape>: ViewModifier {
    let shape: S
    let interactive: Bool
    let accent: Bool
    @Environment(\.accessibilityReduceTransparency) private var opaque

    @ViewBuilder func body(content: Content) -> some View {
        // NSView.cacheDisplay cannot composite WindowServer's glass layers.
        // .glassEffect requires the macOS 26 SDK (Swift 6.2+); older compilers
        // keep the opaque fallback so the documented Xcode 16+ build works.
#if compiler(>=6.2)
        if #available(macOS 26.0, *), !opaque, LaunchOptions.current.screenshotPath == nil {
            content
                .background((accent ? GlassTheme.accent : Color.white.opacity(interactive ? 0.11 : 0.045)), in: shape)
                .glassEffect(accent ? .regular.tint(GlassTheme.accent).interactive() : .regular.interactive(interactive), in: shape)
        } else {
            fallback(content)
        }
#else
        fallback(content)
#endif
    }

    private func fallback(_ content: Content) -> some View {
        content
            .background(accent ? GlassTheme.accent : (interactive ? GlassTheme.control : GlassTheme.tile), in: shape)
            .glassHairline(shape, color: GlassTheme.borderStrong)
    }
}

extension View {
    func navigationGlass<S: InsettableShape>(_ shape: S, interactive: Bool = false, accent: Bool = false) -> some View {
        modifier(NavigationGlass(shape: shape, interactive: interactive, accent: accent))
    }
}

enum NavigationButtonSurface {
    case standard, circularGlass, grouped, plain
}

struct GlassIconButton: View {
    let icon: String
    var navigation: NavigationButtonSurface = .standard
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var size: CGFloat = 36
    var iconSize: CGFloat = 12.5
    var active: Bool = false
    var accent: Bool = false
    var isEnabled: Bool = true
    var badge: String? = nil
    var help: String? = nil
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(foreground)
                .frame(width: size, height: size)
                .background { buttonSurface }
                .contentShape(Circle())
                .overlay(alignment: .topTrailing) {
                    if let badge, !badge.isEmpty {
                        Text(badge)
                            .font(.glassMono(10, .bold))
                            .foregroundStyle(Color.white.opacity(0.96))
                            .padding(.horizontal, 4)
                            .frame(minWidth: 16, minHeight: 16)
                            .background(Capsule().fill(GlassTheme.badgeRed))
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.5))
                            .offset(x: 5, y: -4)
                    }
                }
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.38)
        .scaleEffect(hovering && isEnabled && !reduceMotion && navigation == .standard ? 1.03 : 1)
        .help(help ?? "")
        .accessibilityLabel(help ?? icon)
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: hovering)
    }

    @ViewBuilder private var buttonSurface: some View {
        switch navigation {
        case .circularGlass:
            Color.clear.navigationGlass(Circle(), interactive: true, accent: accent)
                .overlay(Circle().fill(Color.white.opacity(hovering ? 0.09 : 0)))
        case .grouped:
            Circle().inset(by: 2).fill(active ? GlassTheme.background : Color.white.opacity(hovering ? 0.12 : 0))
        case .standard:
            if accent {
                Circle().fill(hovering ? GlassTheme.accentHover : GlassTheme.accent)
            } else {
                Circle().fill(GlassTheme.tile.opacity(active || hovering ? 1 : 0.58))
                    .glassHairline(Circle(), color: active ? GlassTheme.accent.opacity(0.32) : GlassTheme.hairline)
            }
        case .plain:
            Color.clear
                .overlay(Circle().fill(Color.white.opacity(hovering ? 0.05 : 0)))
                .overlay(
                    Circle().strokeBorder(
                        hovering ? GlassTheme.hairlineStrong : GlassTheme.hairline,
                        lineWidth: GlassTheme.hairlineWidth
                    )
                )
        }
    }

    private var foreground: Color {
        if accent { return GlassTheme.accentInk }
        if active { return GlassTheme.accent }
        return hovering || (navigation != .standard && navigation != .plain) ? GlassTheme.text : GlassTheme.secondary
    }
}

struct GlassBadge: View {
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
        .background {
            ZStack {
                GlassAdaptiveMaterial(shape: Capsule(), fallback: GlassTheme.surface)
                Capsule().fill(color.opacity(0.12))
            }
        }
        .clipShape(Capsule())
        .overlay(Capsule().strokeBorder(color.opacity(0.18), lineWidth: GlassTheme.hairlineWidth))
    }
}

struct GlassToggle: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var isOn: Bool
    var isEnabled: Bool = true

    var body: some View {
        Button {
            guard isEnabled else { return }
            withAnimation(reduceMotion ? nil : .spring(response: 0.26, dampingFraction: 0.82)) {
                isOn.toggle()
            }
        } label: {
            ZStack(alignment: isOn ? .trailing : .leading) {
                Capsule()
                    .fill(isOn ? GlassTheme.accent.opacity(0.92) : Color.white.opacity(0.14))
                    .frame(width: 38, height: 22)
                    .overlay(Capsule().strokeBorder(Color.white.opacity(isOn ? 0.14 : 0.07), lineWidth: GlassTheme.hairlineWidth))
                Circle()
                    .fill(Color.white.opacity(isOn ? 0.96 : 0.82))
                    .frame(width: 17, height: 17)
                    .shadow(color: .black.opacity(0.22), radius: 3, x: 0, y: 1)
                    .padding(2.5)
            }
            .frame(width: 38, height: 22)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .opacity(isEnabled ? 1 : 0.4)
        .accessibilityLabel(isOn ? "Включено" : "Выключено")
    }
}

// MARK: - Status bits

struct PulsingDots: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var activity = AppActivity.shared
    var color: Color = GlassTheme.accent
    var width: CGFloat = 34

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 10.0, paused: reduceMotion || !activity.isActive)) { timeline in
            let t = timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, size in
                let step = size.width / 3
                for index in 0..<3 {
                    let phase = (sin(t * 4.4 - Double(index) * 0.8) + 1) / 2
                    let radius = 1.8 + 1.5 * phase
                    let center = CGPoint(x: step * CGFloat(index) + step / 2, y: size.height / 2)
                    let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
                    context.opacity = 0.3 + 0.7 * phase
                    context.fill(Path(ellipseIn: rect), with: .color(color))
                }
            }
        }
        .frame(width: width, height: 16)
        .accessibilityHidden(true)
    }
}

struct GlassToastView: View {
    let toast: ToastMessage

    private var color: Color {
        switch toast.kind {
        case .success: return GlassTheme.green
        case .error: return GlassTheme.red
        case .info: return GlassTheme.accent
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: toast.kind.icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(color)
            Text(toast.text)
                .font(.glass(12.5, .medium))
                .foregroundStyle(GlassTheme.text)
                .lineLimit(3)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .glassPanel(cornerRadius: 18, tint: 0.34, border: color.opacity(0.26))
    }
}

struct GlassHint: View {
    let icon: String
    let title: String
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 12) {
            ZStack {
                GlassAdaptiveMaterial(shape: Circle(), fallback: GlassTheme.surface)
                    .overlay(Circle().fill(Color.white.opacity(0.07)))
                    .overlay(Circle().strokeBorder(GlassTheme.hairline, lineWidth: GlassTheme.hairlineWidth))
                    .frame(width: 54, height: 54)
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(GlassTheme.accent)
            }
            Text(title)
                .font(.glass(17, .semibold))
                .foregroundStyle(GlassTheme.text)
            Text(message)
                .font(.glass(12.5))
                .foregroundStyle(GlassTheme.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(2.5)
                .frame(maxWidth: 340)
                .fixedSize(horizontal: false, vertical: true)
            if let actionTitle, let action {
                GlassPillButton(title: actionTitle, icon: "arrow.right", kind: .accent, action: action)
                    .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(26)
    }
}

// MARK: - Wrapping pills

struct PillFlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? 360
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0
        for size in sizes {
            if x > 0, x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(
            width: subviews.isEmpty ? 0 : min(widest, proposal.width ?? widest),
            height: subviews.isEmpty ? 0 : y + rowHeight
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: - Window

struct GlassWindowConfigurator: NSViewRepresentable {
    @Binding var windowControls: CGPoint
    var minSize: NSSize = NSSize(width: 980, height: 640)

    final class Coordinator {
        weak var window: NSWindow?
        var observers: [NSObjectProtocol] = []

        deinit {
            observers.forEach { NotificationCenter.default.removeObserver($0) }
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let coordinator = context.coordinator
        DispatchQueue.main.async { [weak window = view.window] in
            guard let window = window ?? view.window else { return }
            window.title = "Melon Harness"
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            window.styleMask.insert(.fullSizeContentView)
            window.styleMask.insert([.titled, .closable, .miniaturizable, .resizable])
            window.backgroundColor = GlassTheme.windowBackground
            window.isOpaque = true
            window.hasShadow = true
            window.minSize = minSize
            window.maxSize = NSSize(width: 10000, height: 10000)
            window.tabbingMode = .disallowed
            window.isMovableByWindowBackground = false
            window.acceptsMouseMovedEvents = true
            window.setFrameAutosaveName("MelonHarnessV2MainWindow")

            // AppKit owns the traffic lights; read their real horizontal
            // position and center them vertically in the top strip.
            window.layoutIfNeeded()
            if let zoom = window.standardWindowButton(.zoomButton) {
                let rect = zoom.convert(zoom.bounds, to: nil)
                windowControls = CGPoint(x: rect.maxX + 22, y: GlassLayout.panelTop / 2)
            }

            // Never restore a frame that extends under the menu bar, Dock or
            // off the screen: clamp and recenter it to the visible area.
            if let screen = window.screen ?? NSScreen.main {
                let visible = screen.visibleFrame
                let frame = window.frame
                let tooWide = frame.width > visible.width - 80
                let tooTall = frame.height > visible.height - 120
                let offscreen = frame.minX < visible.minX - 20
                    || frame.maxX > visible.maxX + 20
                    || frame.minY < visible.minY - 20
                    || frame.maxY > visible.maxY + 20
                if tooWide || tooTall || offscreen {
                    let width = min(1220, max(minSize.width, visible.width - 80))
                    let height = min(800, max(minSize.height, visible.height - 120))
                    let safeWidth = max(minSize.width, min(width, visible.width))
                    let safeHeight = max(minSize.height, min(height, visible.height))
                    let rect = NSRect(
                        x: visible.midX - safeWidth / 2,
                        y: visible.midY - safeHeight / 2,
                        width: safeWidth,
                        height: safeHeight
                    )
                    window.setFrame(rect, display: true)
                }
            }

            coordinator.window = window
            Self.centerTrafficLights(in: window)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak window] in
                guard let window else { return }
                Self.centerTrafficLights(in: window)
            }
            Self.observeTrafficLightLayout(in: window, coordinator: coordinator)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    /// Centers the standard window buttons in the strip between the top edge
    /// of the window and the top edge of the chat panel, matching the app's
    /// own top-bar controls (GlassLayout.panelTop / 2).
    private static func centerTrafficLights(in window: NSWindow) {
        guard window.styleMask.contains(.fullSizeContentView),
              !window.styleMask.contains(.fullScreen) else { return }
        let targetFromTop = GlassLayout.panelTop / 2
        for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            guard let button = window.standardWindowButton(type) else { continue }
            let rect = button.convert(button.bounds, to: nil)
            let currentFromTop = window.frame.height - rect.midY
            let delta = targetFromTop - currentFromTop
            guard abs(delta) > 0.25 else { continue }
            var frame = button.frame
            frame.origin.y -= delta
            button.frame = frame
        }
    }

    private static func observeTrafficLightLayout(in window: NSWindow, coordinator: Coordinator) {
        let handler: (Notification) -> Void = { [weak window] _ in
            DispatchQueue.main.async {
                guard let window else { return }
                Self.centerTrafficLights(in: window)
            }
        }
        let names: [Notification.Name] = [
            NSWindow.didResizeNotification,
            NSWindow.didBecomeKeyNotification,
            NSWindow.didBecomeMainNotification,
            NSWindow.didExitFullScreenNotification
        ]
        for name in names {
            let token = NotificationCenter.default.addObserver(
                forName: name,
                object: window,
                queue: .main,
                using: handler
            )
            coordinator.observers.append(token)
        }
    }
}

enum GlassWindowCapture {
    @MainActor
    static func capture(to path: String) -> Bool {
        let allWindows = NSApp.windows.filter { $0.contentView != nil }
        let sheet = allWindows.first(where: {
            ($0.sheetParent != nil || String(describing: type(of: $0)).contains("SheetPresentation"))
                && $0.frame.width > 300
        })
        let popover = allWindows.first(where: { String(describing: type(of: $0)).localizedCaseInsensitiveContains("popover") })
        let visibleWindows = allWindows.filter { $0.isVisible }
        let mainWindow = visibleWindows.first(where: { $0.title == "Melon Harness" })
            ?? visibleWindows.first(where: { $0.styleMask.contains(.titled) && $0.frame.width > 500 })
            ?? allWindows.first(where: { $0.title == "Melon Harness" })
            ?? allWindows.first(where: { $0.styleMask.contains(.titled) && $0.frame.width > 500 })
            ?? visibleWindows.first
            ?? allWindows.first
        guard let window = sheet ?? popover ?? mainWindow,
              let view = window.contentView else {
            print("Melon Harness: снимок: нет окна (окон: \(allWindows.count))")
            return false
        }
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
        let bounds = view.bounds
        guard bounds.width > 10, bounds.height > 10 else {
            print("Melon Harness: снимок: пустые границы \(bounds)")
            return false
        }
        guard let rep = view.bitmapImageRepForCachingDisplay(in: bounds) else {
            print("Melon Harness: снимок: нет bitmap-представления")
            return false
        }
        view.cacheDisplay(in: bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else {
            print("Melon Harness: снимок: PNG не создан")
            return false
        }
        do {
            try data.write(to: URL(fileURLWithPath: path), options: .atomic)
            return true
        } catch {
            print("Melon Harness: не удалось сохранить снимок: \(error)")
            return false
        }
    }
}

// MARK: - Melon slice

/// The Free quota consumes the flesh from its upper edge down to the rind.
struct MelonSliceView: View {
    var size: CGFloat = 64
    /// Spent percent of the token limit (0...100): round bites grow at the
    /// top of the slice as tokens are spent.
    var spentPercent: Double = 0
    var animated: Bool = false
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let biteSlots = 7

    /// Each scallop advances at the same time. Stagger the leading edge a
    /// little so that the first bite is in the middle, not a straight cut.
    static func biteDepth(for spentPercent: Double, slot: Int) -> CGFloat {
        let progress = CGFloat(min(100, max(0, spentPercent))) / 100
        let delay = CGFloat(abs(slot - biteSlots / 2)) * 0.035
        return max(0, (progress - delay) / (1 - delay))
    }

    var body: some View {
        MelonSliceArtwork(spentPercent: spentPercent)
            .frame(width: size, height: size)
            .scaleEffect(animated ? (appeared ? 1 : 0.45) : 1)
            .rotationEffect(.degrees(animated ? (appeared ? 0 : -28) : 0))
            .opacity(animated && !appeared ? 0 : 1)
            .modifier(MelonSliceMotion(moving: !reduceMotion))
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.48), value: spentPercent)
            .onAppear {
                guard animated, !appeared else { return }
                withAnimation(reduceMotion ? nil : .spring(response: 0.62, dampingFraction: 0.58)) {
                    appeared = true
                }
            }
            .accessibilityHidden(true)
    }
}

/// Gentle life of the slice: a slow sway and breath. Disabled when the system
/// asks to reduce motion.
private struct MelonSliceMotion: ViewModifier {
    let moving: Bool
    @State private var sway = false

    func body(content: Content) -> some View {
        content
            .rotationEffect(.degrees(moving ? (sway ? 2.4 : -2.4) : 0))
            .scaleEffect(moving ? (sway ? 1.02 : 0.985) : 1)
            .offset(y: moving ? (sway ? -1.2 : 1.1) : 0)
            .onChange(of: moving, initial: true) { _, enabled in
                guard enabled else { sway = false; return }
                withAnimation(.easeInOut(duration: 2.6).repeatForever(autoreverses: true)) {
                    sway = true
                }
            }
    }
}

/// Vector drawing of the melon slice, animatable by `spentPercent` so bites
/// grow smoothly when the limit changes.
private struct MelonSliceArtwork: View, Animatable {
    var spentPercent: Double

    var animatableData: Double {
        get { spentPercent }
        set { spentPercent = newValue }
    }

    var body: some View {
        Canvas { context, canvasSize in
            let unit = min(canvasSize.width, canvasSize.height) / 100
            guard unit > 0 else { return }

            var layer = context
            layer.scaleBy(x: unit, y: unit)
            layer.translateBy(x: 50, y: 50)
            layer.rotate(by: .degrees(-16))
            layer.translateBy(x: -50, y: -50)

            let center = CGPoint(x: 50, y: 47)
            let radius: CGFloat = 43

            func halfDisc(_ r: CGFloat) -> Path {
                var path = Path()
                path.move(to: CGPoint(x: center.x - r, y: center.y))
                path.addLine(to: CGPoint(x: center.x + r, y: center.y))
                path.addArc(center: center, radius: r, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: false)
                path.closeSubpath()
                return path
            }

            // Rind: pale sage-tan skin, deeper towards the bottom.
            let rind = halfDisc(radius)
            layer.fill(
                rind,
                with: .linearGradient(
                    Gradient(colors: [Color(hex: 0xDCE8BC), Color(hex: 0xC6D79E), Color(hex: 0xA8BD80)]),
                    startPoint: CGPoint(x: center.x - radius * 0.65, y: center.y + radius * 0.15),
                    endPoint: CGPoint(x: center.x + radius * 0.55, y: center.y + radius)
                )
            )

            // Raised net of the cantaloupe skin: cream dashes across the rind.
            var net = layer
            net.clip(to: rind)
            let netColor = Color(hex: 0xF3F6E0)
            for index in 0..<9 {
                let angle = Double.pi * (Double(index) + 0.6) / 9.4
                let inner = CGPoint(
                    x: center.x - CGFloat(cos(angle)) * (radius - 8),
                    y: center.y + CGFloat(sin(angle)) * (radius - 8)
                )
                let outer = CGPoint(
                    x: center.x - CGFloat(cos(angle)) * (radius + 2),
                    y: center.y + CGFloat(sin(angle)) * (radius + 2)
                )
                var thread = Path()
                thread.move(to: inner)
                thread.addLine(to: outer)
                net.stroke(
                    thread,
                    with: .color(netColor.opacity(0.6)),
                    style: StrokeStyle(lineWidth: 1.3, lineCap: .round, dash: [1.8, 2.4])
                )
            }
            var mesh = Path()
            mesh.addArc(
                center: center,
                radius: radius - 3.4,
                startAngle: .degrees(6),
                endAngle: .degrees(174),
                clockwise: false
            )
            net.stroke(
                mesh,
                with: .color(netColor.opacity(0.45)),
                style: StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [1.8, 2.6])
            )

            // Inner rind: soft cream-green layer between the skin and the flesh.
            let pith = halfDisc(radius - 4.6)
            layer.fill(
                pith,
                with: .linearGradient(
                    Gradient(colors: [Color(hex: 0xF8F4DF), Color(hex: 0xEDE5C4), Color(hex: 0xE0D5AC)]),
                    startPoint: center,
                    endPoint: CGPoint(x: center.x, y: center.y + radius)
                )
            )

            // Flesh: juicy cantaloupe orange, lighter in the middle.
            let flesh = halfDisc(radius - 7.4)
            layer.fill(
                flesh,
                with: .radialGradient(
                    Gradient(colors: [Color(hex: 0xFFE4B8), Color(hex: 0xFFC47E), Color(hex: 0xF7A04A), Color(hex: 0xE5822F)]),
                    center: CGPoint(x: center.x, y: center.y + 10),
                    startRadius: 2,
                    endRadius: radius - 8
                )
            )

            // Soft light spot and a wet shine along the cut.
            layer.fill(
                Path(ellipseIn: CGRect(x: center.x - 14, y: center.y + 2, width: 18, height: 8)),
                with: .color(Color.white.opacity(0.2))
            )
            var shine = Path()
            shine.move(to: CGPoint(x: center.x - 20, y: center.y + 4))
            shine.addQuadCurve(
                to: CGPoint(x: center.x - 1, y: center.y + 5),
                control: CGPoint(x: center.x - 11, y: center.y + 1)
            )
            layer.stroke(
                shine,
                with: .color(Color.white.opacity(0.3)),
                style: StrokeStyle(lineWidth: 1.6, lineCap: .round)
            )

            // Seeds: cream teardrops with a tan outline, going in an arc closer
            // to the rind, not piled up in the middle. Each seed points to the center.
            let seeds: [(offset: CGPoint, angle: Double, scale: CGFloat)] = [
                (CGPoint(x: -26, y: 10.5), 68, 0.9),
                (CGPoint(x: -18, y: 21.4), 40, 0.94),
                (CGPoint(x: -5.8, y: 27.4), 12, 0.9),
                (CGPoint(x: 5.8, y: 27.4), -12, 0.92),
                (CGPoint(x: 18, y: 21.4), -40, 0.88),
                (CGPoint(x: 26, y: 10.5), -68, 0.9)
            ]
            for seed in seeds {
                var seedLayer = layer
                seedLayer.translateBy(x: center.x + seed.offset.x, y: center.y + seed.offset.y)
                seedLayer.rotate(by: .degrees(seed.angle))
                seedLayer.fill(Self.seedPath(scale: seed.scale), with: .color(Color(hex: 0xC59B5B)))
                seedLayer.fill(Self.seedPath(scale: seed.scale * 0.72), with: .color(Color(hex: 0xFBF2DA)))
            }

            // Cut the flesh, highlights and seeds together, without punching
            // through the rind. The quadratic arcs meet at the tooth marks.
            guard spentPercent > 0 else { return }
            let slots = MelonSliceView.biteSlots
            let r = radius - 7.4
            let step = 2 * r / CGFloat(slots)
            var cut = Path()
            cut.move(to: CGPoint(x: center.x - r, y: center.y - 1))
            let depth = (0..<slots).map { MelonSliceView.biteDepth(for: spentPercent, slot: $0) }
            for i in 0..<slots {
                let x = center.x - r + CGFloat(i) * step
                let y = center.y + depth[i] * (r + 1)
                let notch = min(4, depth[i] * 26, (1 - depth[i]) * 26)
                let endY = center.y + min(depth[i], depth[min(i + 1, slots - 1)]) * (r + 1)
                if i == 0 { cut.addLine(to: CGPoint(x: x, y: y - notch * 0.5)) }
                cut.addQuadCurve(to: CGPoint(x: x + step, y: endY - notch * 0.5),
                                 control: CGPoint(x: x + step / 2, y: y + notch * 1.5))
            }
            cut.addLine(to: CGPoint(x: center.x + r, y: center.y - 1))
            cut.closeSubpath()
            // A full ellipse extends above the cut. A half disc would clip
            // the eraser on the original edge, leaving a hairline across the gap.
            let clipRadius = r + 0.5
            layer.clip(to: Path(ellipseIn: CGRect(x: center.x - clipRadius, y: center.y - clipRadius,
                                                  width: clipRadius * 2, height: clipRadius * 2)))
            layer.blendMode = .destinationOut
            layer.fill(cut, with: .color(.black))
        }
    }

    /// Teardrop seed shape around the origin: round at the bottom, pointed
    /// at the top.
    private static func seedPath(scale: CGFloat) -> Path {
        let w = 2.3 * scale
        let h = 3.8 * scale
        var path = Path()
        path.move(to: CGPoint(x: 0, y: -h))
        path.addCurve(
            to: CGPoint(x: w, y: h * 0.25),
            control1: CGPoint(x: w * 0.55, y: -h * 0.55),
            control2: CGPoint(x: w, y: -h * 0.25)
        )
        path.addCurve(
            to: CGPoint(x: 0, y: h),
            control1: CGPoint(x: w, y: h * 0.8),
            control2: CGPoint(x: w * 0.55, y: h)
        )
        path.addCurve(
            to: CGPoint(x: -w, y: h * 0.25),
            control1: CGPoint(x: -w * 0.55, y: h),
            control2: CGPoint(x: -w, y: h * 0.8)
        )
        path.addCurve(
            to: CGPoint(x: 0, y: -h),
            control1: CGPoint(x: -w, y: -h * 0.25),
            control2: CGPoint(x: -w * 0.55, y: -h * 0.55)
        )
        path.closeSubpath()
        return path
    }
}
