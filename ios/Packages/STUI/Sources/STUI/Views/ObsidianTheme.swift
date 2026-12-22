import SwiftUI
import UIKit

/// Native color-scheme preference stored in `power_user.ios_color_scheme`
/// (ignored and preserved by SillyTavern desktop). Dark obsidian is the default.
public enum AppColorScheme: String, CaseIterable, Identifiable, Sendable {
    case dark
    case system
    case light

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .dark: "Oscuro"
        case .system: "Sistema"
        case .light: "Claro"
        }
    }

    public var preferredColorScheme: ColorScheme? {
        switch self {
        case .dark: .dark
        case .system: nil
        case .light: .light
        }
    }

    public var uiInterfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .dark: .dark
        case .system: .unspecified
        case .light: .light
        }
    }
}

/// Native reading font family for chat messages, stored in `power_user.ios_font_family`.
public enum AppFontFamily: String, CaseIterable, Identifiable, Sendable {
    case sans
    case serif
    case rounded

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .sans: "Sans"
        case .serif: "Serif"
        case .rounded: "Redondeada"
        }
    }

    public var fontDesign: Font.Design {
        switch self {
        case .sans: .default
        case .serif: .serif
        case .rounded: .rounded
        }
    }
}

/// Central obsidian/graphite visual tokens (with warm editorial paper in light mode).
public enum ObsidianTheme {
    private static func adaptive(dark: UIColor, light: UIColor) -> Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        })
    }

    /// Deep matte obsidian canvas (#111114 dark, warm paper #F5F5F2 light).
    public static let canvas = adaptive(
        dark: UIColor(red: 0.067, green: 0.067, blue: 0.078, alpha: 1),
        light: UIColor(red: 0.961, green: 0.961, blue: 0.949, alpha: 1)
    )

    /// Primary elevated card surface (#1B1B20 dark, #FFFFFF light).
    public static let surface = adaptive(
        dark: UIColor(red: 0.106, green: 0.106, blue: 0.125, alpha: 1),
        light: UIColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1)
    )

    /// Lifted graphite surface for user bubbles, active pills, and input chrome (#25252D dark, #E9E9EE light).
    public static let surfaceRaised = adaptive(
        dark: UIColor(red: 0.145, green: 0.145, blue: 0.176, alpha: 1),
        light: UIColor(red: 0.914, green: 0.914, blue: 0.933, alpha: 1)
    )

    /// Subtle recessed fill for code blocks, empty slots, and secondary badges (#15151A dark, #EFEFF3 light).
    public static let surfaceMuted = adaptive(
        dark: UIColor(red: 0.082, green: 0.082, blue: 0.102, alpha: 1),
        light: UIColor(red: 0.937, green: 0.937, blue: 0.953, alpha: 1)
    )

    /// Subtle 1pt surface border.
    public static let hairline = adaptive(
        dark: UIColor(white: 1.0, alpha: 0.08),
        light: UIColor(white: 0.0, alpha: 0.08)
    )

    /// Slightly crisper border for interactive capsules and focused controls.
    public static let hairlineStrong = adaptive(
        dark: UIColor(white: 1.0, alpha: 0.16),
        light: UIColor(white: 0.0, alpha: 0.15)
    )

    /// Monochrome high-contrast CTA fill (platinum white in dark, obsidian ink in light).
    public static let primaryAction = adaptive(
        dark: UIColor(red: 0.949, green: 0.949, blue: 0.961, alpha: 1),
        light: UIColor(red: 0.094, green: 0.094, blue: 0.114, alpha: 1)
    )

    /// Foreground color drawn on top of `primaryAction`.
    public static let onPrimaryAction = adaptive(
        dark: UIColor(red: 0.063, green: 0.063, blue: 0.078, alpha: 1),
        light: UIColor(red: 0.973, green: 0.973, blue: 0.980, alpha: 1)
    )

    /// Default reading text when the user has not customized `main_text_color`.
    public static let dialogueText = adaptive(
        dark: UIColor(red: 0.941, green: 0.941, blue: 0.957, alpha: 1),
        light: UIColor(red: 0.094, green: 0.094, blue: 0.110, alpha: 1)
    )

    /// Default `*narration*` italic color when `italics_text_color` is still SillyTavern's default.
    public static let narrationText = adaptive(
        dark: UIColor(red: 0.604, green: 0.604, blue: 0.659, alpha: 1),
        light: UIColor(red: 0.388, green: 0.388, blue: 0.435, alpha: 1)
    )

    /// Default `"quoted"` dialogue accent when `quote_text_color` is still SillyTavern's default.
    public static let quoteText = adaptive(
        dark: UIColor(red: 0.902, green: 0.780, blue: 0.596, alpha: 1),
        light: UIColor(red: 0.541, green: 0.345, blue: 0.110, alpha: 1)
    )

    /// Muted metadata and timestamps.
    public static let mutedText = adaptive(
        dark: UIColor(red: 0.557, green: 0.557, blue: 0.608, alpha: 1),
        light: UIColor(red: 0.427, green: 0.427, blue: 0.471, alpha: 1)
    )

    /// High-contrast semantic tint for `Toggle` tracks so the white iOS thumb stays legible.
    public static let switchOnTint = Color(uiColor: .systemGreen)

    /// Subtle dark/light-aware poster edge (0.5pt hairline only where dark art meets dark canvas).
    public static let posterHairline = adaptive(
        dark: UIColor(white: 1.0, alpha: 0.06),
        light: UIColor(white: 0.0, alpha: 0.06)
    )

    /// Scheme-explicit muted text (respects local `ReadingScheme` over photo backdrops
    /// even when the hosting `UIWindow` uses a different interface style).
    public static func resolvedMutedText(for colorScheme: ColorScheme) -> Color {
        if colorScheme == .dark {
            return Color(red: 0.66, green: 0.66, blue: 0.72)
        }
        return Color(red: 0.36, green: 0.36, blue: 0.42)
    }

    /// Opaque, legible `*narration*` italic color over blurred photos or portrait backdrops.
    public static func narrationBackdropText(for colorScheme: ColorScheme) -> Color {
        if colorScheme == .dark {
            return Color(red: 0.706, green: 0.706, blue: 0.761)
        }
        return Color(red: 0.306, green: 0.306, blue: 0.345)
    }

    /// Card surface resolved explicitly from SwiftUI's effective `colorScheme`,
    /// avoiding `UIWindow` trait mismatch when `ReadingScheme` overrides a chat backdrop.
    public static func cardSurface(overBackdrop: Bool, colorScheme: ColorScheme) -> Color {
        if overBackdrop {
            return colorScheme == .dark
                ? Color(red: 0.090, green: 0.090, blue: 0.110, opacity: 0.78)
                : Color(red: 1.0, green: 1.0, blue: 1.0, opacity: 0.84)
        }
        return colorScheme == .dark
            ? Color(red: 0.106, green: 0.106, blue: 0.125)
            : Color(red: 1.0, green: 1.0, blue: 1.0)
    }

    /// User bubble surface resolved explicitly from SwiftUI's effective `colorScheme`.
    public static func userBubbleSurface(overBackdrop: Bool, colorScheme: ColorScheme) -> Color {
        if overBackdrop {
            return colorScheme == .dark
                ? Color(red: 0.176, green: 0.176, blue: 0.212, opacity: 0.88)
                : Color(red: 0.906, green: 0.906, blue: 0.929, opacity: 0.90)
        }
        return colorScheme == .dark
            ? Color(red: 0.145, green: 0.145, blue: 0.176)
            : Color(red: 0.914, green: 0.914, blue: 0.933)
    }

    /// Recessed neutral surface resolved explicitly from SwiftUI's effective `colorScheme`.
    public static func resolvedSurfaceMuted(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color(red: 0.082, green: 0.082, blue: 0.102)
            : Color(red: 0.937, green: 0.937, blue: 0.953)
    }

    /// Lifted surface resolved explicitly from SwiftUI's effective `colorScheme`.
    public static func resolvedSurfaceRaised(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color(red: 0.145, green: 0.145, blue: 0.176)
            : Color(red: 0.914, green: 0.914, blue: 0.933)
    }

    /// Concise timestamp formatting for recent chat cards and rows.
    public static func shortDate(_ date: Date, relativeTo now: Date = Date()) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if calendar.isDateInYesterday(date) {
            return "Ayer"
        }
        if let weekAgo = calendar.date(byAdding: .day, value: -6, to: now), date >= weekAgo {
            return date.formatted(.dateTime.weekday(.abbreviated))
        }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }
}

public extension View {
    /// Applies the app's matte obsidian/paper canvas behind scrollable screens.
    func obsidianCanvas() -> some View {
        background(ObsidianTheme.canvas.ignoresSafeArea())
    }

    /// Styles native SwiftUI `Form` / `List` screens to inherit the obsidian canvas
    /// and keeps switch tracks readable against the white iOS thumb.
    func obsidianFormStyle() -> some View {
        scrollContentBackground(.hidden)
            .background(ObsidianTheme.canvas.ignoresSafeArea())
            .toggleStyle(ObsidianSwitchToggleStyle())
    }
}

extension View {
    /// Keeps what scrolls from running into the clock and the bar's buttons:
    /// the canvas goes over it, up to the screen's edge, with a soft end.
    func topBarCover(isShown: Bool = true) -> some View {
        scrollEdgeEffectHidden(true, for: .top)
            .overlay(alignment: .top) {
                VStack(spacing: 0) {
                    Color.clear
                        .frame(height: 0)
                        .frame(maxWidth: .infinity)
                        .background(ObsidianTheme.canvas, ignoresSafeAreaEdges: .top)
                    LinearGradient(colors: [ObsidianTheme.canvas, ObsidianTheme.canvas.opacity(0)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 12)
                }
                .opacity(isShown ? 1 : 0)
                .animation(.easeOut(duration: 0.18), value: isShown)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
    }

    /// For screens opened from a tab: the tab bar would sit on their last rows.
    func coversTabBar() -> some View {
        toolbar(.hidden, for: .tabBar)
    }
}

private struct ObsidianSwitchToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration)
            .toggleStyle(.switch)
            .tint(ObsidianTheme.switchOnTint)
    }
}

/// Keeps the hosting `UIWindow` aligned with the selected appearance mode so
/// keyboards, alerts, dialogs, and modal sheets never flash light in obsidian mode.
struct WindowAppearanceBridge: UIViewRepresentable {
    let style: UIUserInterfaceStyle

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.isHidden = true
        view.isUserInteractionEnabled = false
        view.style = style
        return view
    }

    func updateUIView(_ uiView: ProbeView, context: Context) {
        uiView.style = style
        uiView.applyIfAttached()
    }

    final class ProbeView: UIView {
        var style: UIUserInterfaceStyle = .unspecified

        override func didMoveToWindow() {
            super.didMoveToWindow()
            applyIfAttached()
        }

        func applyIfAttached() {
            guard let window, window.overrideUserInterfaceStyle != style else { return }
            window.overrideUserInterfaceStyle = style
        }
    }
}
