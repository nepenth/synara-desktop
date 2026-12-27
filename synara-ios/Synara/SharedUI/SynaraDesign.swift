import Combine
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

enum SynaraSpacing {
    static let xSmall: CGFloat = 4
    static let small: CGFloat = 8
    static let medium: CGFloat = 12
    static let large: CGFloat = 16
    static let xLarge: CGFloat = 24
    static let xxLarge: CGFloat = 32
    static let xxxLarge: CGFloat = 48
}

/// The floating system tab bar intentionally floats over edge-to-edge content.
/// A clear scroll tail lets the final actionable row move fully above that glass
/// without painting an opaque footer or duplicating screen-specific estimates.
enum SynaraTabRootContentReachability {
    // Keep more than the eight-point assertion boundary. Accessibility-sized
    // List rows settle on one-third-point coordinates, so an exact eight-point
    // tail can round to 7.999... and leave the final action geometrically
    // touching the floating chrome even when it looks separated.
    static let minimumSeparation: CGFloat = SynaraSpacing.medium

    static func scrollTailHeight(
        windowBounds: CGRect,
        tabBarFrame: CGRect,
        isVisible: Bool
    ) -> CGFloat {
        guard isVisible,
              isFinite(windowBounds),
              isFinite(tabBarFrame),
              windowBounds.width > 0,
              windowBounds.height > 0,
              tabBarFrame.width > 0,
              tabBarFrame.height > 0
        else {
            return 0
        }
        let visibleTabBar = tabBarFrame.intersection(windowBounds)
        guard visibleTabBar.isNull == false,
              isFinite(visibleTabBar),
              visibleTabBar.height > 0
        else {
            return 0
        }
        let rawHeight = windowBounds.maxY - visibleTabBar.minY + minimumSeparation
        guard rawHeight.isFinite else {
            return 0
        }
        return min(max(0, rawHeight), windowBounds.height + minimumSeparation)
    }

    static func sanitizedScrollTailHeight(_ height: CGFloat) -> CGFloat {
        guard height.isFinite else {
            return 0
        }
        return max(0, height)
    }

    private static func isFinite(_ rect: CGRect) -> Bool {
        rect.origin.x.isFinite
            && rect.origin.y.isFinite
            && rect.size.width.isFinite
            && rect.size.height.isFinite
    }
}

extension View {
    func synaraTabRootContentReachability(scrollTailHeight: CGFloat) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            Color.clear
                .frame(height: SynaraTabRootContentReachability.sanitizedScrollTailHeight(scrollTailHeight))
                .accessibilityHidden(true)
        }
    }

}

struct SynaraThemeTokens: Equatable {
    let groupedSurface: String
    let secondarySurface: String
    let surface: String
    let elevatedSurface: String
    let headingText: String
    let primaryText: String
    let secondaryText: String
    let tertiaryText: String
    let separator: String
    let mutedControl: String
    let agentReviewBackground: String
    let agentReviewSurface: String
    let richTextInlineCodeBackground: String
    let richTextInlineCodeBorder: String
    let richTextInlineCodeForeground: String
    let richTextCodeBlockBackground: String
    let richTextCodeBlockBorder: String
    let richTextSpoilerBackground: String
    let richTextSpoilerBorder: String
    let richTextTableHeader: String
    let richTextTableOdd: String
    let richTextTableEven: String
}

enum SynaraThemeRamp {
    static let defaultBaseHex = "#2b2d31"
    static let storageKey = SynaraSharedConstants.themeBaseColorKey
    struct Preset {
        /// The stable English name behind accessibility identifiers.
        let key: String
        /// The localized name people see and hear.
        let label: String
        let hex: String
    }

    static let presets: [Preset] = [
        Preset(key: "Graphite", label: String(localized: "Graphite"), hex: "#2b2d31"),
        Preset(key: "Blurple", label: String(localized: "Blurple"), hex: "#5865f2"),
        Preset(key: "Teal", label: String(localized: "Teal"), hex: "#0d9488"),
        Preset(key: "Slate", label: String(localized: "Slate"), hex: "#64748b"),
        Preset(key: "Amber", label: String(localized: "Amber"), hex: "#b45309"),
        Preset(key: "Rose", label: String(localized: "Rose"), hex: "#be123c"),
    ]


    static func normalize(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), trimmed.isEmpty == false else {
            return nil
        }
        guard trimmed.count == 7,
              trimmed.hasPrefix("#"),
              trimmed.unicodeScalars.dropFirst().allSatisfy({ CharacterSet(charactersIn: "0123456789abcdefABCDEF").contains($0) })
        else {
            return nil
        }
        return trimmed.lowercased()
    }

    static func resolve(_ value: String?) -> String {
        normalize(value) ?? defaultBaseHex
    }

    static func storedBaseHex(
        defaults: UserDefaults = SynaraSharedConstants.appGroupDefaults() ?? .standard
    ) -> String {
        resolve(defaults.string(forKey: storageKey))
    }

    static func persist(
        _ value: String?,
        defaults: UserDefaults = SynaraSharedConstants.appGroupDefaults() ?? .standard
    ) {
        if let hex = normalize(value) {
            defaults.set(hex, forKey: storageKey)
        } else if value == nil {
            defaults.removeObject(forKey: storageKey)
        } else {
            return
        }
        SynaraThemePaint.shared.reload()
    }

    static func tokens(
        baseHex: String,
        dark: Bool,
        increasedContrast: Bool = false
    ) -> SynaraThemeTokens {
        let resolved = resolve(baseHex)
        let hsl = synaraHSL(from: resolved)
        let hue = hsl.hue.isNaN ? 220.0 : hsl.hue

        if dark {
            let saturation = min(0.145, max(0.045, hsl.saturation * 0.45))
            let mixRatio = min(0.22, max(0.1, 0.1 + hsl.saturation * 0.12))
            return SynaraThemeTokens(
                groupedSurface: synaraMix(synaraHex(hue: hue, saturation: saturation, lightness: 0.075), resolved, mixRatio),
                secondarySurface: synaraMix(synaraHex(hue: hue, saturation: saturation * 0.92, lightness: 0.10), resolved, mixRatio),
                surface: synaraMix(synaraHex(hue: hue, saturation: saturation * 0.88, lightness: 0.104), resolved, mixRatio),
                elevatedSurface: synaraMix(synaraHex(hue: hue, saturation: saturation * 0.80, lightness: 0.135), resolved, mixRatio),
                headingText: synaraHex(hue: hue, saturation: saturation * 0.18, lightness: increasedContrast ? 0.99 : 0.97),
                primaryText: synaraHex(hue: hue, saturation: saturation * 0.22, lightness: increasedContrast ? 0.94 : 0.80),
                secondaryText: synaraHex(hue: hue, saturation: saturation * 0.18, lightness: increasedContrast ? 0.80 : 0.66),
                tertiaryText: synaraHex(hue: hue, saturation: saturation * 0.14, lightness: increasedContrast ? 0.72 : 0.60),
                separator: synaraMix(
                    synaraHex(hue: hue, saturation: saturation * 0.80, lightness: increasedContrast ? 0.46 : 0.31),
                    resolved,
                    mixRatio
                ),
                mutedControl: synaraMix(
                    synaraHex(hue: hue, saturation: saturation * 0.80, lightness: increasedContrast ? 0.30 : 0.24),
                    resolved,
                    mixRatio
                ),
                agentReviewBackground: synaraHex(hue: hue, saturation: min(0.22, saturation + 0.06), lightness: 0.08),
                agentReviewSurface: synaraHex(hue: hue, saturation: min(0.24, saturation + 0.08), lightness: 0.13),
                richTextInlineCodeBackground: synaraMix(
                    synaraHex(hue: hue, saturation: saturation * 0.82, lightness: increasedContrast ? 0.22 : 0.17),
                    resolved,
                    mixRatio
                ),
                richTextInlineCodeBorder: synaraMix(
                    synaraHex(hue: hue, saturation: saturation * 0.76, lightness: increasedContrast ? 0.50 : 0.30),
                    resolved,
                    mixRatio
                ),
                richTextInlineCodeForeground: synaraHex(
                    hue: hue,
                    saturation: saturation * 0.18,
                    lightness: increasedContrast ? 0.99 : 0.90
                ),
                richTextCodeBlockBackground: synaraMix(
                    synaraHex(hue: hue, saturation: saturation * 0.88, lightness: 0.072),
                    resolved,
                    mixRatio
                ),
                richTextCodeBlockBorder: synaraMix(
                    synaraHex(hue: hue, saturation: saturation * 0.76, lightness: increasedContrast ? 0.50 : 0.30),
                    resolved,
                    mixRatio
                ),
                richTextSpoilerBackground: synaraMix(
                    synaraHex(hue: hue, saturation: saturation * 0.84, lightness: increasedContrast ? 0.23 : 0.18),
                    resolved,
                    mixRatio
                ),
                richTextSpoilerBorder: synaraMix(
                    synaraHex(hue: hue, saturation: saturation * 0.72, lightness: increasedContrast ? 0.51 : 0.31),
                    resolved,
                    mixRatio
                ),
                richTextTableHeader: synaraMix(
                    synaraHex(hue: hue, saturation: saturation * 0.80, lightness: increasedContrast ? 0.21 : 0.18),
                    resolved,
                    mixRatio
                ),
                richTextTableOdd: synaraMix(
                    synaraHex(hue: hue, saturation: saturation * 0.88, lightness: 0.105),
                    resolved,
                    mixRatio
                ),
                richTextTableEven: synaraMix(
                    synaraHex(hue: hue, saturation: saturation * 0.84, lightness: increasedContrast ? 0.17 : 0.145),
                    resolved,
                    mixRatio
                )
            )
        }

        // Light appearance needs a much quieter chrome stack than Dark Mode.
        // Mixing the raw theme base into these stops made the default graphite
        // theme look like a translucent gray veil over entire screens. Keep the
        // chosen hue, but build near-white opaque surfaces so hierarchy comes
        // from small luminance steps instead of a dark cast.
        let saturation = min(0.045, max(0.012, hsl.saturation * 0.14))
        return SynaraThemeTokens(
            groupedSurface: synaraHex(hue: hue, saturation: saturation, lightness: 0.955),
            secondarySurface: synaraHex(hue: hue, saturation: saturation * 0.70, lightness: 0.975),
            surface: synaraHex(hue: hue, saturation: saturation * 0.40, lightness: 0.995),
            elevatedSurface: synaraHex(hue: hue, saturation: saturation * 0.55, lightness: 0.985),
            headingText: synaraHex(hue: hue, saturation: min(saturation * 1.4, 0.12), lightness: increasedContrast ? 0.01 : 0.06),
            primaryText: synaraHex(hue: hue, saturation: min(saturation * 1.4, 0.12), lightness: increasedContrast ? 0.04 : 0.12),
            secondaryText: synaraHex(hue: hue, saturation: saturation, lightness: increasedContrast ? 0.20 : 0.34),
            tertiaryText: synaraHex(hue: hue, saturation: saturation, lightness: increasedContrast ? 0.27 : 0.40),
            separator: synaraHex(hue: hue, saturation: saturation * 0.70, lightness: increasedContrast ? 0.62 : 0.86),
            mutedControl: synaraHex(hue: hue, saturation: saturation * 0.70, lightness: increasedContrast ? 0.85 : 0.93),
            agentReviewBackground: synaraHex(hue: 196, saturation: 0.12, lightness: 0.94),
            agentReviewSurface: synaraHex(hue: 196, saturation: 0.14, lightness: 0.90),
            richTextInlineCodeBackground: synaraHex(
                hue: hue,
                saturation: saturation * 0.85,
                lightness: increasedContrast ? 0.80 : 0.86
            ),
            richTextInlineCodeBorder: synaraHex(
                hue: hue,
                saturation: saturation * 0.80,
                lightness: increasedContrast ? 0.42 : 0.70
            ),
            richTextInlineCodeForeground: synaraHex(
                hue: hue,
                saturation: min(saturation * 1.4, 0.12),
                lightness: increasedContrast ? 0.01 : 0.08
            ),
            richTextCodeBlockBackground: synaraHex(
                hue: hue,
                saturation: saturation * 0.62,
                lightness: increasedContrast ? 0.90 : 0.93
            ),
            richTextCodeBlockBorder: synaraHex(
                hue: hue,
                saturation: saturation * 0.74,
                lightness: increasedContrast ? 0.42 : 0.76
            ),
            richTextSpoilerBackground: synaraHex(
                hue: hue,
                saturation: saturation * 0.82,
                lightness: increasedContrast ? 0.79 : 0.87
            ),
            richTextSpoilerBorder: synaraHex(
                hue: hue,
                saturation: saturation * 0.76,
                lightness: increasedContrast ? 0.40 : 0.69
            ),
            richTextTableHeader: synaraHex(
                hue: hue,
                saturation: saturation * 0.78,
                lightness: increasedContrast ? 0.82 : 0.88
            ),
            richTextTableOdd: synaraHex(hue: hue, saturation: saturation * 0.40, lightness: 0.995),
            richTextTableEven: synaraHex(
                hue: hue,
                saturation: saturation * 0.58,
                lightness: increasedContrast ? 0.91 : 0.95
            )
        )
    }

    static func relativeLuminance(hex: String) -> Double {
        guard let color = synaraRGB(from: hex) else { return 0 }
        func channel(_ value: Double) -> Double {
            value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(color.red) + 0.7152 * channel(color.green) + 0.0722 * channel(color.blue)
    }

    static func contrastRatio(foreground: String, background: String) -> Double {
        let first = relativeLuminance(hex: foreground)
        let second = relativeLuminance(hex: background)
        let lighter = max(first, second)
        let darker = min(first, second)
        return (lighter + 0.05) / (darker + 0.05)
    }

    static func colorHex(
        _ keyPath: KeyPath<SynaraThemeTokens, String>,
        baseHex: String,
        dark: Bool
    ) -> String {
        tokens(baseHex: baseHex, dark: dark)[keyPath: keyPath]
    }
}

struct SynaraRichTextColorResolution: Equatable {
    let foreground: String
    let background: String
    let preservedAuthoredForeground: Bool
    let preservedAuthoredBackground: Bool
}

/// Resolves Matrix-authored colors against the surface that will actually be
/// painted. Valid author colors are retained when they remain readable. Unsafe
/// foregrounds are moved the minimum distance toward black or white needed to
/// meet the requested contrast; an unsafe authored background is discarded if
/// no readable foreground can be produced without compromising the semantic
/// fallback surface.
enum SynaraRichTextColorPolicy {
    static let standardTextContrast = 4.5
    static let increasedTextContrast = 7.0

    static func resolve(
        authoredForeground: String?,
        authoredBackground: String?,
        fallbackForeground: String,
        fallbackBackground: String,
        increasedContrast: Bool
    ) -> SynaraRichTextColorResolution {
        let normalizedForeground = SynaraThemeRamp.normalize(authoredForeground)
        let normalizedBackground = SynaraThemeRamp.normalize(authoredBackground)
        let target = increasedContrast ? increasedTextContrast : standardTextContrast
        let preferredForeground = normalizedForeground ?? fallbackForeground
        let preferredBackground = normalizedBackground ?? fallbackBackground

        if SynaraThemeRamp.contrastRatio(
            foreground: preferredForeground,
            background: preferredBackground
        ) >= target {
            return SynaraRichTextColorResolution(
                foreground: preferredForeground,
                background: preferredBackground,
                preservedAuthoredForeground: normalizedForeground != nil,
                preservedAuthoredBackground: normalizedBackground != nil
            )
        }

        if let adjusted = minimallyAdjustedForeground(
            preferredForeground,
            background: preferredBackground,
            targetContrast: target
        ) {
            return SynaraRichTextColorResolution(
                foreground: adjusted,
                background: preferredBackground,
                preservedAuthoredForeground: false,
                preservedAuthoredBackground: normalizedBackground != nil
            )
        }

        // Mid-luminance custom fills cannot always reach 7:1 even with pure
        // black or white. Revert only that fill, then retain or clamp the
        // authored foreground against the semantic reading surface.
        let safeForeground = minimallyAdjustedForeground(
            preferredForeground,
            background: fallbackBackground,
            targetContrast: target
        ) ?? fallbackForeground
        return SynaraRichTextColorResolution(
            foreground: safeForeground,
            background: fallbackBackground,
            preservedAuthoredForeground: normalizedForeground != nil && safeForeground == normalizedForeground,
            preservedAuthoredBackground: false
        )
    }

    static func standardOwnMessageBackground(
        tokens: SynaraThemeTokens,
        dark: Bool,
        reduceTransparency: Bool
    ) -> String {
        if reduceTransparency {
            return tokens.elevatedSurface
        }
        return synaraMix(tokens.surface, dark ? "#0a84ff" : "#007aff", 0.12)
    }

    /// Ordinary inline code is identified by its native monospaced intent and
    /// semantic fill. Increased Contrast adds a measurable baseline boundary;
    /// matching the fill in standard contrast keeps that boundary optically
    /// absent without replacing the wrap-safe attributed-string renderer.
    static func inlineCodeBoundary(
        tokens: SynaraThemeTokens,
        increasedContrast: Bool
    ) -> String {
        increasedContrast
            ? tokens.richTextInlineCodeBorder
            : tokens.richTextInlineCodeBackground
    }

    #if canImport(UIKit)
    static func adaptiveColors(
        authoredForeground: String?,
        authoredBackground: String?,
        fallbackForeground: KeyPath<SynaraThemeTokens, String>,
        fallbackBackground: KeyPath<SynaraThemeTokens, String>,
        appliesStandardOwnMessageTint: Bool = false
    ) -> (foreground: Color, background: Color) {
        let resolver: (UITraitCollection) -> SynaraRichTextColorResolution = { traits in
            let increasedContrast = traits.accessibilityContrast == .high
            let tokens = SynaraThemeRamp.tokens(
                // Read at resolution time so existing visible attributed runs
                // follow an in-app theme change without reconstructing their
                // Matrix source or clipboard payload.
                baseHex: SynaraThemePaint.shared.baseHex,
                dark: traits.userInterfaceStyle == .dark,
                increasedContrast: increasedContrast
            )
            let semanticBackground: String
            if appliesStandardOwnMessageTint {
                // `SynaraMessageBubble` paints Color.accentColor at 12%
                // over the chat canvas. No accent asset is configured, so
                // these are UIKit's adaptive system-blue endpoints.
                semanticBackground = standardOwnMessageBackground(
                    tokens: tokens,
                    dark: traits.userInterfaceStyle == .dark,
                    reduceTransparency: UIAccessibility.isReduceTransparencyEnabled
                )
            } else {
                semanticBackground = tokens[keyPath: fallbackBackground]
            }
            return resolve(
                authoredForeground: authoredForeground,
                authoredBackground: authoredBackground,
                fallbackForeground: tokens[keyPath: fallbackForeground],
                fallbackBackground: semanticBackground,
                increasedContrast: increasedContrast
            )
            }
            return (
                Color(uiColor: UIColor { traits in
                    UIColor(synaraHex: resolver(traits).foreground) ?? .label
                }),
                Color(uiColor: UIColor { traits in
                    UIColor(synaraHex: resolver(traits).background) ?? .systemBackground
                })
            )
        }
    #endif

    private static func minimallyAdjustedForeground(
        _ foreground: String,
        background: String,
        targetContrast: Double
    ) -> String? {
        let black = "#000000"
        let white = "#ffffff"
        let endpoint = SynaraThemeRamp.contrastRatio(foreground: black, background: background)
            >= SynaraThemeRamp.contrastRatio(foreground: white, background: background)
            ? black
            : white
        guard SynaraThemeRamp.contrastRatio(foreground: endpoint, background: background) >= targetContrast else {
            return nil
        }

        var low = 0.0
        var high = 1.0
        for _ in 0 ..< 24 {
            let midpoint = (low + high) / 2
            let candidate = synaraMix(foreground, endpoint, midpoint)
            if SynaraThemeRamp.contrastRatio(foreground: candidate, background: background) >= targetContrast {
                high = midpoint
            } else {
                low = midpoint
            }
        }
        return synaraMix(foreground, endpoint, high)
    }
}

private struct SynaraThemeBaseHexKey: EnvironmentKey {
    static let defaultValue = SynaraThemeRamp.defaultBaseHex
}

extension EnvironmentValues {
    var synaraThemeBaseHex: String {
        get { self[SynaraThemeBaseHexKey.self] }
        set { self[SynaraThemeBaseHexKey.self] = newValue }
    }
}

final class SynaraThemePaint: ObservableObject {
    static let shared = SynaraThemePaint()

    @Published private(set) var baseHex: String

    private init() {
        baseHex = SynaraThemeRamp.storedBaseHex()
    }

    func reload() {
        let next = SynaraThemeRamp.storedBaseHex()
        if next != baseHex {
            baseHex = next
        }
    }
}

struct SynaraTokenFill: View {
    @Environment(\.synaraThemeBaseHex) private var baseHex
    @Environment(\.colorScheme) private var colorScheme
    let keyPath: KeyPath<SynaraThemeTokens, String>

    init(_ keyPath: KeyPath<SynaraThemeTokens, String>) {
        self.keyPath = keyPath
    }

    var body: some View {
        Color(
            synaraHex: SynaraThemeRamp.colorHex(
                keyPath,
                baseHex: baseHex,
                dark: colorScheme == .dark
            )
        )
    }
}

enum SynaraChrome {
    static let railToken = \SynaraThemeTokens.groupedSurface
    static let roomListToken = \SynaraThemeTokens.secondarySurface
    static let chatToken = \SynaraThemeTokens.surface
    static let composerToken = \SynaraThemeTokens.elevatedSurface
    static let settingsToken = \SynaraThemeTokens.groupedSurface
    static let agentReviewToken = \SynaraThemeTokens.agentReviewBackground

    static var rail: SynaraTokenFill { SynaraTokenFill(railToken) }
    static var roomList: SynaraTokenFill { SynaraTokenFill(roomListToken) }
    static var chat: SynaraTokenFill { SynaraTokenFill(chatToken) }
    static var composer: SynaraTokenFill { SynaraTokenFill(composerToken) }
    static var settings: SynaraTokenFill { SynaraTokenFill(settingsToken) }
    static var agentReview: SynaraTokenFill { SynaraTokenFill(agentReviewToken) }
}

enum SynaraColor {
    static var surface: Color { synaraAdaptive(\.surface) }
    static var secondarySurface: Color { synaraAdaptive(\.secondarySurface) }
    static var elevatedSurface: Color { synaraAdaptive(\.elevatedSurface) }
    static var groupedSurface: Color { synaraAdaptive(\.groupedSurface) }
    static var headingText: Color { synaraAdaptive(\.headingText) }
    static var primaryText: Color { synaraAdaptive(\.primaryText) }
    static var secondaryText: Color { synaraAdaptive(\.secondaryText) }
    static var tertiaryText: Color { synaraAdaptive(\.tertiaryText) }
    static let accent = Color.accentColor
    /// A mention of you: gold, as distinct from other people's blue pills.
    /// The same `#F5B400` as desktop's `--mention-gold`; the text is that
    /// gold mixed toward warm so it clears the 22 % fill in both modes.
    static let mentionGold = Color(red: 0xF5 / 255.0, green: 0xB4 / 255.0, blue: 0x00 / 255.0)
    static let selfMentionText = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0xF8 / 255.0, green: 0xCC / 255.0, blue: 0x5C / 255.0, alpha: 1)
            : UIColor(red: 0x5C / 255.0, green: 0x3D / 255.0, blue: 0x00 / 255.0, alpha: 1)
    })
    static let selfMentionFill = mentionGold.opacity(0.22)
    static let agent = Color(.systemTeal)
    static let success = Color(.systemGreen)
    static let warning = Color(.systemOrange)
    static let critical = Color(.systemRed)
    static var separator: Color { synaraAdaptive(\.separator) }
    static let secure = Color(.systemOrange)
    static let design = Color(.systemPurple)
    static let ops = Color(.systemTeal)
    static var mutedControl: Color { synaraAdaptive(\.mutedControl) }
    static var agentReviewBackground: Color { synaraAdaptive(\.agentReviewBackground) }
    static var agentReviewSurface: Color { synaraAdaptive(\.agentReviewSurface) }
    static var richTextInlineCodeBackground: Color { synaraAdaptive(\.richTextInlineCodeBackground) }
    static var richTextInlineCodeBorder: Color { synaraAdaptive(\.richTextInlineCodeBorder) }
    static var richTextInlineCodeBoundary: Color { synaraAdaptiveRichTextInlineCodeBoundary() }
    static var richTextInlineCodeForeground: Color { synaraAdaptive(\.richTextInlineCodeForeground) }
    static var richTextCodeBlockBackground: Color { synaraAdaptive(\.richTextCodeBlockBackground) }
    static var richTextCodeBlockBorder: Color { synaraAdaptive(\.richTextCodeBlockBorder) }
    static var richTextSpoilerBackground: Color { synaraAdaptive(\.richTextSpoilerBackground) }
    static var richTextSpoilerBorder: Color { synaraAdaptive(\.richTextSpoilerBorder) }
    static var richTextTableHeader: Color { synaraAdaptive(\.richTextTableHeader) }
    static var richTextTableOdd: Color { synaraAdaptive(\.richTextTableOdd) }
    static var richTextTableEven: Color { synaraAdaptive(\.richTextTableEven) }
    /// Status hues for text. `success` / `warning` / `critical` / `accent`
    /// stay the fills and icon tints; as caption text they fall under 4.5:1
    /// in light mode.
    static var successText: Color { synaraStatusText(SynaraStatusTextPalette.success) }
    static var warningText: Color { synaraStatusText(SynaraStatusTextPalette.warning) }
    static var criticalText: Color { synaraStatusText(SynaraStatusTextPalette.critical) }
    static var accentText: Color { synaraStatusText(SynaraStatusTextPalette.accent) }
    static var agentText: Color { synaraStatusText(SynaraStatusTextPalette.agent) }
    /// Fill behind white labels on a primary button; `accent` itself is
    /// under 4.5:1 with white.
    static var accentFill: Color { synaraStatusText(SynaraStatusTextPalette.accentFill) }
    /// ADR 0006 >=3:1 resting interactive outline (distinct from decorative `separator`).
    static var controlOutline: Color {
        synaraAdaptiveControl(
            light: "#64748b",
            lightHighContrast: "#334155",
            dark: "#6e7a94",
            darkHighContrast: "#c7d2e6"
        )
    }
    /// ADR 0006 interactive Input Well fill (pure white in Light, deeply recessed in Dark).
    static var inputWell: Color {
        synaraAdaptiveControl(
            light: "#ffffff",
            lightHighContrast: "#ffffff",
            dark: "#0c0f15",
            darkHighContrast: "#05070a"
        )
    }
    /// ADR 0006 elevated tonal push-button fill.
    static var pushButton: Color {
        synaraAdaptiveControl(
            light: "#ffffff",
            lightHighContrast: "#ffffff",
            dark: "#1d2230",
            darkHighContrast: "#1e2636"
        )
    }
    /// ADR 0006 muted disabled control surface.
    static var disabledControl: Color {
        synaraAdaptiveControl(
            light: "#eef2f6",
            lightHighContrast: "#e2e8f0",
            dark: "#151922",
            darkHighContrast: "#151922"
        )
    }
}

private func synaraAdaptiveControl(
    light: String,
    lightHighContrast: String,
    dark: String,
    darkHighContrast: String
) -> Color {
    #if canImport(UIKit)
    Color(uiColor: UIColor { traits in
        let isDark = traits.userInterfaceStyle == .dark
        let isHigh = traits.accessibilityContrast == .high
        let hex: String
        switch (isDark, isHigh) {
        case (false, false): hex = light
        case (false, true): hex = lightHighContrast
        case (true, false): hex = dark
        case (true, true): hex = darkHighContrast
        }
        return UIColor(synaraHex: hex) ?? .secondarySystemBackground
    })
    #else
    Color(synaraHex: light)
    #endif
}

/// Text variants of the system status colors: darker in light mode, lighter
/// in dark mode, same hue. Each clears WCAG AA (4.5:1) on the chrome
/// surfaces and on a 14% tint of its own status color.
enum SynaraStatusTextPalette {
    struct Pair: Equatable {
        let light: String
        let dark: String

        func hex(dark isDark: Bool) -> String {
            isDark ? dark : light
        }
    }

    static let success = Pair(light: "#1a6b2d", dark: "#30d158")
    static let warning = Pair(light: "#9a4500", dark: "#ff9f0a")
    static let critical = Pair(light: "#b3141a", dark: "#ff7f78")
    /// Desktop Primary (`synara/src/colors.css.ts`), the same pair as the
    /// `AccentColor` asset, so accent text matches accent fills on both clients.
    static let accent = Pair(light: "#1245a8", dark: "#8db4f5")
    static let agent = Pair(light: "#00616e", dark: "#5ad8e6")
    /// A fill, not text: white on it clears 4.5:1 in both modes.
    static let accentFill = Pair(light: "#0062cc", dark: "#1a6fd8")

    static let all: [(name: String, pair: Pair)] = [
        ("success", success),
        ("warning", warning),
        ("critical", critical),
        ("accent", accent),
        ("agent", agent),
    ]
}

/// Smallest comfortable touch target (Apple HIG).
enum SynaraHitTarget {
    static let minimum: CGFloat = 44
}

/// Shared shell geometry. Both split-canvas columns size their top row from
/// `columnHeaderHeight` so the room list and the conversation header align.
enum SynaraMetrics {
    static let columnHeaderHeight: CGFloat = 44
    /// Width of the `#` / person glyph column in list rows.
    static let roomGlyph: CGFloat = 20
    /// Slack-density room rows: ~56 pt with the preview line.
    static let roomRowMinHeight: CGFloat = 44
    static let roomRowVerticalPadding: CGFloat = 4
    /// Extra gap between collapsible sections (iOS 17 `listSectionSpacing`).
    /// Zero since wave 3: each header after the first carries
    /// `roomListSectionHeaderTopSpacing` itself.
    static let roomListSectionSpacing: CGFloat = 0
    /// Space above every room-list section header but the first (wave 3,
    /// desktop's 16 px section gap).
    static let roomListSectionHeaderTopSpacing: CGFloat = 16
    /// Section header tracking: 0.02 em of the 12 pt caption (wave 3).
    static let roomListSectionHeaderTracking: CGFloat = 0.24
    /// The unread gutter marker: a 3 x 16 capsule in the row's leading inset.
    static let unreadMarkerWidth: CGFloat = 3
    static let unreadMarkerHeight: CGFloat = 16
    /// Presence dot on a direct message's letter circle.
    static let presenceDot: CGFloat = 8
    /// Opacity of the accent fill behind the open conversation's row; the
    /// press highlight (`SynaraListRowButtonStyle`, 10 % grey) stays weaker.
    static let selectedRowFillOpacity: CGFloat = 0.16
    /// Settings on a regular-width canvas never stretch past this.
    static let readableSettingsWidth: CGFloat = 720
}

/// A small bordered capsule that keeps a 44-point touch area around it, for
/// actions inside compact chrome such as the connection banner.
struct SynaraCompactBorderedButtonStyle: ButtonStyle {
    var tint: Color = SynaraColor.primaryText

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(SynaraTypography.fineMetaBold)
            .foregroundStyle(tint)
            .padding(.horizontal, SynaraSpacing.medium)
            .padding(.vertical, SynaraSpacing.small)
            .background(
                Capsule()
                    .fill(SynaraColor.secondaryText.opacity(configuration.isPressed ? 0.22 : 0.12))
            )
            .frame(minWidth: SynaraHitTarget.minimum, minHeight: SynaraHitTarget.minimum)
            .contentShape(Rectangle())
    }
}

#if canImport(UIKit)
private func synaraStatusText(_ pair: SynaraStatusTextPalette.Pair) -> Color {
    Color(uiColor: UIColor { traits in
        UIColor(synaraHex: pair.hex(dark: traits.userInterfaceStyle == .dark)) ?? .label
    })
}
#else
private func synaraStatusText(_ pair: SynaraStatusTextPalette.Pair) -> Color {
    Color(synaraHex: pair.light)
}
#endif

#if canImport(UIKit)
extension SynaraThemeRamp {
    static func uiColor(
        _ keyPath: KeyPath<SynaraThemeTokens, String>,
        baseHex: String,
        dark: Bool
    ) -> UIColor {
        UIColor(synaraHex: colorHex(keyPath, baseHex: baseHex, dark: dark)) ?? .systemBackground
    }
}

private func synaraAdaptive(_ keyPath: KeyPath<SynaraThemeTokens, String>) -> Color {
    synaraAdaptive(keyPath, baseHex: SynaraThemePaint.shared.baseHex)
}

private func synaraAdaptive(_ keyPath: KeyPath<SynaraThemeTokens, String>, baseHex: String) -> Color {
    Color(uiColor: UIColor { traits in
        let tokens = SynaraThemeRamp.tokens(
            baseHex: baseHex,
            dark: traits.userInterfaceStyle == .dark,
            increasedContrast: traits.accessibilityContrast == .high
        )
        return UIColor(synaraHex: tokens[keyPath: keyPath]) ?? .systemBackground
    })
}

private func synaraAdaptiveRichTextInlineCodeBoundary() -> Color {
    Color(uiColor: UIColor { traits in
        let increasedContrast = traits.accessibilityContrast == .high
        let tokens = SynaraThemeRamp.tokens(
            baseHex: SynaraThemePaint.shared.baseHex,
            dark: traits.userInterfaceStyle == .dark,
            increasedContrast: increasedContrast
        )
        let hex = SynaraRichTextColorPolicy.inlineCodeBoundary(
            tokens: tokens,
            increasedContrast: increasedContrast
        )
        return UIColor(synaraHex: hex) ?? .clear
    })
}

private extension UIColor {
    convenience init?(synaraHex: String) {
        guard let rgb = synaraRGB(from: synaraHex) else { return nil }
        self.init(red: rgb.red, green: rgb.green, blue: rgb.blue, alpha: 1)
    }
}

extension Color {
    init(synaraHex: String) {
        self.init(uiColor: UIColor(synaraHex: synaraHex) ?? .label)
    }

    func synaraHexString() -> String? {
        let uiColor = UIColor(self)
        let srgb = uiColor.cgColor.converted(
            to: CGColorSpaceCreateDeviceRGB(),
            intent: .defaultIntent,
            options: nil
        ).map(UIColor.init(cgColor:)) ?? uiColor
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        guard srgb.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else {
            return nil
        }
        let clampedRed = min(max(red, 0), 1)
        let clampedGreen = min(max(green, 0), 1)
        let clampedBlue = min(max(blue, 0), 1)
        return String(
            format: "#%02x%02x%02x",
            Int((clampedRed * 255).rounded()),
            Int((clampedGreen * 255).rounded()),
            Int((clampedBlue * 255).rounded())
        )
    }
}
#else
private func synaraAdaptive(_ keyPath: KeyPath<SynaraThemeTokens, String>) -> Color {
    Color(
        synaraHex: SynaraThemeRamp.colorHex(
            keyPath,
            baseHex: SynaraThemePaint.shared.baseHex,
            dark: false
        )
    )
}

private func synaraAdaptiveRichTextInlineCodeBoundary() -> Color {
    let tokens = SynaraThemeRamp.tokens(
        baseHex: SynaraThemePaint.shared.baseHex,
        dark: false
    )
    return Color(
        synaraHex: SynaraRichTextColorPolicy.inlineCodeBoundary(
            tokens: tokens,
            increasedContrast: false
        )
    )
}
#endif

private struct SynaraRGB {
    let red: Double
    let green: Double
    let blue: Double
}

private struct SynaraHSL {
    let hue: Double
    let saturation: Double
    let lightness: Double
}

private func synaraRGB(from hex: String) -> SynaraRGB? {
    var value = hex.trimmingCharacters(in: .whitespacesAndNewlines)
    if value.hasPrefix("#") {
        value.removeFirst()
    }
    guard value.count == 6, let int = UInt32(value, radix: 16) else {
        return nil
    }
    return SynaraRGB(
        red: Double((int >> 16) & 0xff) / 255,
        green: Double((int >> 8) & 0xff) / 255,
        blue: Double(int & 0xff) / 255
    )
}

private func synaraHSL(from hex: String) -> SynaraHSL {
    guard let rgb = synaraRGB(from: hex) else {
        return SynaraHSL(hue: 220, saturation: 0.06, lightness: 0.18)
    }
    let maxChannel = max(rgb.red, rgb.green, rgb.blue)
    let minChannel = min(rgb.red, rgb.green, rgb.blue)
    let lightness = (maxChannel + minChannel) / 2
    let delta = maxChannel - minChannel
    guard delta > 0 else {
        return SynaraHSL(hue: 220, saturation: 0, lightness: lightness)
    }
    let saturation = delta / (1 - abs(2 * lightness - 1))
    let hue: Double
    if maxChannel == rgb.red {
        hue = 60 * (((rgb.green - rgb.blue) / delta).truncatingRemainder(dividingBy: 6))
    } else if maxChannel == rgb.green {
        hue = 60 * (((rgb.blue - rgb.red) / delta) + 2)
    } else {
        hue = 60 * (((rgb.red - rgb.green) / delta) + 4)
    }
    return SynaraHSL(hue: hue < 0 ? hue + 360 : hue, saturation: saturation, lightness: lightness)
}

private func synaraMix(_ left: String, _ right: String, _ ratio: Double) -> String {
    guard let first = synaraRGB(from: left), let second = synaraRGB(from: right) else {
        return left
    }
    let amount = min(max(ratio, 0), 1)
    return String(
        format: "#%02x%02x%02x",
        Int(((first.red * (1 - amount) + second.red * amount) * 255).rounded()),
        Int(((first.green * (1 - amount) + second.green * amount) * 255).rounded()),
        Int(((first.blue * (1 - amount) + second.blue * amount) * 255).rounded())
    )
}

private func synaraHex(hue: Double, saturation: Double, lightness: Double) -> String {
    let clampedSaturation = min(max(saturation, 0), 1)
    let clampedLightness = min(max(lightness, 0), 1)
    let chroma = (1 - abs(2 * clampedLightness - 1)) * clampedSaturation
    let huePrime = (hue.isNaN ? 220 : hue) / 60
    let x = chroma * (1 - abs(huePrime.truncatingRemainder(dividingBy: 2) - 1))
    let match = clampedLightness - chroma / 2
    let rgb: SynaraRGB
    switch huePrime {
    case 0..<1:
        rgb = SynaraRGB(red: chroma, green: x, blue: 0)
    case 1..<2:
        rgb = SynaraRGB(red: x, green: chroma, blue: 0)
    case 2..<3:
        rgb = SynaraRGB(red: 0, green: chroma, blue: x)
    case 3..<4:
        rgb = SynaraRGB(red: 0, green: x, blue: chroma)
    case 4..<5:
        rgb = SynaraRGB(red: x, green: 0, blue: chroma)
    default:
        rgb = SynaraRGB(red: chroma, green: 0, blue: x)
    }
    return String(
        format: "#%02x%02x%02x",
        Int(((rgb.red + match) * 255).rounded()),
        Int(((rgb.green + match) * 255).rounded()),
        Int(((rgb.blue + match) * 255).rounded())
    )
}

/// Flat, muted fallback avatar colours, picked deterministically from a
/// Matrix ID so a person keeps the same colour on every device. Every entry
/// keeps white initials at 4.5:1 or better.
enum SynaraAvatarPalette {
    static let hues: [Double] = [212, 248, 285, 330, 8, 28, 140, 195]
    static let saturation = 0.34
    static let lightness = 0.37

    static func hex(for seed: String) -> String {
        // FNV-1a: stable across launches, unlike `Hasher`.
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in seed.lowercased().utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x100000001b3
        }
        // The high half mixes better than FNV's low bits.
        let hue = hues[Int((hash >> 32) % UInt64(hues.count))]
        return synaraHex(hue: hue, saturation: saturation, lightness: lightness)
    }

    static func color(for seed: String) -> Color {
        #if canImport(UIKit)
        Color(uiColor: UIColor(synaraHex: hex(for: seed)) ?? .systemGray)
        #else
        Color.gray
        #endif
    }
}

enum SynaraRadius {
    static let small: CGFloat = 4
    static let card: CGFloat = 12
    static let control: CGFloat = 8
    static let composer: CGFloat = 22

    /// Avatars are rounded squares at 22 % of their side, on every size of
    /// the ladder (`SynaraAvatarSize`), matching desktop (review-2 DS-11).
    static let avatarFraction: CGFloat = 0.22

    static func avatar(_ size: CGFloat) -> CGFloat {
        (size * avatarFraction).rounded()
    }
}

/// The shared avatar ladder (review-2 DS-11): 20 row glyph, 24 dense,
/// 28 lists and the reaction viewer, 36-40 timeline, 44 profile row, 64 hero.
enum SynaraAvatarSize {
    static let rowGlyph: CGFloat = 20
    static let dense: CGFloat = 24
    static let list: CGFloat = 28
    static let profileRow: CGFloat = 44
    static let hero: CGFloat = 64
}

enum SynaraDepthLevel: String, CaseIterable {
    case content
    case collection
    case layered
    case raised
    case floating
    case avatar
    case critical

    func metrics(
        dark: Bool,
        increasedContrast: Bool,
        reduceTransparency: Bool
    ) -> SynaraDepthMetrics {
        if self == .content {
            return SynaraDepthMetrics(
                shadowOpacity: 0,
                shadowRadius: 0,
                shadowOffsetY: 0,
                edgeOpacity: 0,
                boundaryOpacity: 0,
                boundaryWidth: 0
            )
        }

        if increasedContrast {
            switch self {
            case .content:
                preconditionFailure("Content depth is handled before increased-contrast metrics")
            case .collection, .layered:
                return SynaraDepthMetrics(
                    shadowOpacity: 0,
                    shadowRadius: 0,
                    shadowOffsetY: 0,
                    edgeOpacity: 0,
                    boundaryOpacity: 0.78,
                    boundaryWidth: 0.8
                )
            case .avatar, .raised:
                return SynaraDepthMetrics(
                    shadowOpacity: 0,
                    shadowRadius: 0,
                    shadowOffsetY: 0,
                    edgeOpacity: 0,
                    boundaryOpacity: 0.88,
                    boundaryWidth: 1
                )
            case .floating:
                return SynaraDepthMetrics(
                    shadowOpacity: 0,
                    shadowRadius: 0,
                    shadowOffsetY: 0,
                    edgeOpacity: 0,
                    boundaryOpacity: 0.96,
                    boundaryWidth: 1.25
                )
            case .critical:
                return SynaraDepthMetrics(
                    shadowOpacity: 0,
                    shadowRadius: 0,
                    shadowOffsetY: 0,
                    edgeOpacity: 0,
                    boundaryOpacity: 1,
                    boundaryWidth: 1.5
                )
            }
        }

        let transparencyScale = reduceTransparency ? 0.72 : 1.0
        let boundaryScale = reduceTransparency ? 1.18 : 1.0
        switch self {
        case .content:
            preconditionFailure("Content depth is handled before standard metrics")
        case .collection:
            // Repeated rows need only a faint boundary. Casting a shadow from
            // every room makes the list read as a stack of floating cards.
            return SynaraDepthMetrics(
                shadowOpacity: 0,
                shadowRadius: 0,
                shadowOffsetY: 0,
                edgeOpacity: 0,
                boundaryOpacity: (dark ? 0.20 : 0.12) * boundaryScale,
                boundaryWidth: 0.5
            )
        case .layered:
            // Ordinary messages sit on the reading plane: a hairline, no
            // shadow, so elevation stays meaningful for what is selected,
            // floating or critical.
            return SynaraDepthMetrics(
                shadowOpacity: 0,
                shadowRadius: 0,
                shadowOffsetY: 0,
                edgeOpacity: 0,
                boundaryOpacity: (dark ? 0.34 : 0.20) * boundaryScale,
                boundaryWidth: 0.5
            )
        case .avatar:
            return SynaraDepthMetrics(
                shadowOpacity: 0,
                shadowRadius: 0,
                shadowOffsetY: 0,
                edgeOpacity: 0,
                boundaryOpacity: (dark ? 0.36 : 0.22) * boundaryScale,
                boundaryWidth: 0.5
            )
        case .raised:
            return SynaraDepthMetrics(
                shadowOpacity: (dark ? 0.22 : 0.05) * transparencyScale,
                shadowRadius: dark ? 4 : 3,
                shadowOffsetY: 1,
                edgeOpacity: 0,
                boundaryOpacity: (dark ? 0.46 : 0.26) * boundaryScale,
                boundaryWidth: 0.6
            )
        case .floating:
            return SynaraDepthMetrics(
                shadowOpacity: (dark ? 0.32 : 0.10) * transparencyScale,
                shadowRadius: dark ? 12 : 10,
                shadowOffsetY: dark ? 4 : 3,
                edgeOpacity: dark ? 0.10 : 0.08,
                boundaryOpacity: (dark ? 0.54 : 0.32) * boundaryScale,
                boundaryWidth: 0.7
            )
        case .critical:
            return SynaraDepthMetrics(
                shadowOpacity: (dark ? 0.36 : 0.12) * transparencyScale,
                shadowRadius: dark ? 14 : 12,
                shadowOffsetY: dark ? 5 : 4,
                edgeOpacity: dark ? 0.12 : 0.10,
                boundaryOpacity: (dark ? 0.60 : 0.38) * boundaryScale,
                boundaryWidth: 0.8
            )
        }
    }
}

/// Semantic depth roles keep core surfaces consistent when visual metrics evolve.
enum SynaraSurfaceDepthRole {
    static let roomRow: SynaraDepthLevel = .collection
    static let standardMessage: SynaraDepthLevel = .layered
    static let emphasizedMessage: SynaraDepthLevel = .raised
    /// Message text sits on the canvas as flat rows, without a bubble.
    static let standardMessageShowsBackground = false
}

struct SynaraDepthMetrics: Equatable {
    let shadowOpacity: Double
    let shadowRadius: CGFloat
    let shadowOffsetY: CGFloat
    let edgeOpacity: Double
    let boundaryOpacity: Double
    let boundaryWidth: CGFloat
}

private struct SynaraDepthModifier<Outline: Shape>: ViewModifier {
    let level: SynaraDepthLevel
    let outline: Outline
    let boundaryColor: Color
    let shadowVerticalDirection: CGFloat
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder
    func body(content: Content) -> some View {
        if level == .content {
            content
        } else {
            let metrics = level.metrics(
                dark: colorScheme == .dark,
                increasedContrast: colorSchemeContrast == .increased,
                reduceTransparency: reduceTransparency
            )

            content
                .overlay {
                    outline
                        .stroke(boundaryColor.opacity(metrics.boundaryOpacity), lineWidth: metrics.boundaryWidth)
                        .allowsHitTesting(false)
                }
                .overlay {
                    // A faint top edge light on floating and critical planes
                    // only; ordinary surfaces get no bevel.
                    if metrics.edgeOpacity > 0 {
                        outline
                            .stroke(
                                LinearGradient(
                                    colors: [Color.white.opacity(metrics.edgeOpacity), Color.clear],
                                    startPoint: .top,
                                    endPoint: UnitPoint(x: 0.5, y: 0.35)
                                ),
                                lineWidth: metrics.boundaryWidth
                            )
                            .allowsHitTesting(false)
                    }
                }
                .shadow(
                    color: Color.black.opacity(metrics.shadowOpacity),
                    radius: metrics.shadowRadius,
                    x: 0,
                    y: metrics.shadowOffsetY * shadowVerticalDirection
                )
        }
    }
}

private struct SynaraDockedDepthModifier: ViewModifier {
    let level: SynaraDepthLevel
    let boundaryColor: Color
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder
    func body(content: Content) -> some View {
        if level == .content {
            content
        } else {
            let metrics = level.metrics(
                dark: colorScheme == .dark,
                increasedContrast: colorSchemeContrast == .increased,
                reduceTransparency: reduceTransparency
            )

            content
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(boundaryColor.opacity(metrics.boundaryOpacity))
                        .frame(height: metrics.boundaryWidth)
                        .allowsHitTesting(false)
                }
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(Color.white.opacity(metrics.edgeOpacity))
                        .frame(height: 0.5)
                        .allowsHitTesting(false)
                }
                .shadow(
                    color: Color.black.opacity(metrics.shadowOpacity),
                    radius: metrics.shadowRadius,
                    x: 0,
                    y: -metrics.shadowOffsetY
                )
        }
    }
}

struct SynaraTactileButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && reduceMotion == false ? 0.985 : 1)
            .offset(y: configuration.isPressed && reduceMotion == false ? 1 : 0)
            .opacity(configuration.isPressed ? 0.88 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

private struct SynaraAccessibleSurfaceFillModifier: ViewModifier {
    let standardFill: Color
    let opaqueFill: Color
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        if reduceTransparency {
            content.background {
                ZStack {
                    opaqueFill
                    standardFill
                }
            }
        } else {
            content.background(standardFill)
        }
    }
}

extension View {
    /// Preserves a surface's semantic color while replacing alpha-composited
    /// fills with an opaque plane when Reduce Transparency is enabled.
    func synaraAccessibleSurfaceFill(
        _ standardFill: Color,
        opaqueFill: Color
    ) -> some View {
        modifier(
            SynaraAccessibleSurfaceFillModifier(
                standardFill: standardFill,
                opaqueFill: opaqueFill
            )
        )
    }

    func synaraDepth<Outline: Shape>(
        _ level: SynaraDepthLevel,
        shape: Outline,
        boundaryColor: Color = SynaraColor.separator,
        shadowVerticalDirection: CGFloat = 1
    ) -> some View {
        modifier(
            SynaraDepthModifier(
                level: level,
                outline: shape,
                boundaryColor: boundaryColor,
                shadowVerticalDirection: shadowVerticalDirection
            )
        )
    }

    func synaraDepth(
        _ level: SynaraDepthLevel,
        cornerRadius: CGFloat,
        boundaryColor: Color = SynaraColor.separator,
        shadowVerticalDirection: CGFloat = 1
    ) -> some View {
        synaraDepth(
            level,
            shape: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous),
            boundaryColor: boundaryColor,
            shadowVerticalDirection: shadowVerticalDirection
        )
    }

    /// Adds upward occlusion and a top separator to a full-width bottom
    /// surface without outlining the screen edges like a floating card.
    func synaraDockedDepth(
        _ level: SynaraDepthLevel,
        boundaryColor: Color = SynaraColor.separator
    ) -> some View {
        modifier(SynaraDockedDepthModifier(level: level, boundaryColor: boundaryColor))
    }
}

private struct SynaraChromeGlassModifier<S: Shape>: ViewModifier {
    let shape: S
    let interactive: Bool
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder
    func body(content: Content) -> some View {
        if reduceTransparency {
            content
                .background(SynaraColor.elevatedSurface, in: shape)
                .overlay(
                    shape
                        .stroke(SynaraColor.controlOutline, lineWidth: 1)
                        .allowsHitTesting(false)
                )
        } else if #available(iOS 26.0, *) {
            content.glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            content.background(SynaraColor.secondarySurface, in: shape)
        }
    }
}

extension View {
    /// Room chrome (header pieces, composer field): Liquid Glass where the
    /// system has it, an opaque surface with interactive edge when Reduce
    /// Transparency is enabled, and a quiet filled shape on earlier OS versions.
    func synaraChromeGlass<S: Shape>(in shape: S, interactive: Bool = false) -> some View {
        modifier(SynaraChromeGlassModifier(shape: shape, interactive: interactive))
    }
}

enum SynaraTypography {
    static let screenTitle = Font.title2.weight(.semibold)
    static let sectionTitle = Font.headline
    static let body = Font.body
    static let supporting = Font.callout
    static let emphasis = Font.body.weight(.semibold)
    static let messageBody = Font.body.leading(.tight)
    static let messageMeta = Font.caption
    static let messageSender = Font.body.weight(.bold)
    static let messageTime = Font.footnote
    static let dayHeader = Font.headline.weight(.bold)
    /// Extra leading between wrapped message lines; SF's own is enough.
    static let messageLineSpacing: CGFloat = 0.5
    static let roomPreview = Font.subheadline
    static let chipLabel = Font.caption.weight(.semibold)
    /// Room-list and Activity section headers (wave 3): 12 pt scaled, semibold.
    static let sectionCaption = Font.caption.weight(.semibold)
    static let fineMeta = Font.caption2
    static let fineMetaBold = Font.caption2.weight(.bold)
    static let monoBody = Font.system(.callout, design: .monospaced)
    /// The composer types at the message body size (IOST-15).
    static let composerPlaceholder = Font.body
}

struct SynaraAvatar: View {
    let title: String
    let systemImage: String?
    let tint: Color
    var size: CGFloat

    init(title: String, systemImage: String? = nil, tint: Color = SynaraColor.accent, size: CGFloat = SynaraAvatarSize.profileRow) {
        self.title = title
        self.systemImage = systemImage
        self.tint = tint
        self.size = size
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: SynaraRadius.avatar(size), style: .continuous)

        ZStack {
            shape
                .fill(tint.opacity(0.18))

            if let systemImage {
                Image(systemName: systemImage)
                    .font(.system(size: size * 0.44, weight: .semibold))
                    .foregroundStyle(tint)
            } else {
                Text(initials)
                    .font(.system(size: size * 0.34, weight: .semibold))
                    .foregroundStyle(tint)
                    .minimumScaleFactor(0.7)
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .synaraDepth(.avatar, shape: shape)
        .accessibilityHidden(true)
    }

    private var initials: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else {
            return "#"
        }

        let words = trimmed.replacingOccurrences(of: "#", with: "").split(separator: " ")
        if words.count >= 2 {
            return words.prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
        }

        return String(trimmed.prefix(2)).uppercased()
    }
}

struct SynaraBrandMark: View {
    /// Brand moments (sign-in, the homeserver screen) show the mark as a
    /// centred hero above the wordmark; About and empty panes use the
    /// secondary size. Dense chrome such as the room list header stays at 38.
    static let heroSize: CGFloat = 96
    static let secondaryHeroSize: CGFloat = 80

    var assetName = "SynaraLogo"
    var size: CGFloat = 48
    var hasBackground = true

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: max(SynaraRadius.card, size * 0.22), style: .continuous)

        Image(assetName)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .padding(size * 0.12)
            .frame(width: size, height: size)
            .background {
                if hasBackground {
                    shape.fill(SynaraColor.secondarySurface)
                }
            }
            .clipShape(shape)
            .accessibilityHidden(true)
    }
}

struct SynaraStatusChip: View {
    let title: String
    let tint: Color
    var textColor: Color? = nil
    var systemImage: String?

    var body: some View {
        Label {
            Text(title)
                .font(SynaraTypography.chipLabel)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        } icon: {
            if let systemImage {
                Image(systemName: systemImage)
                    .font(SynaraTypography.chipLabel)
            }
        }
        .labelStyle(.titleAndIcon)
        .padding(.horizontal, SynaraSpacing.small)
        .padding(.vertical, SynaraSpacing.xSmall)
        .background(tint.opacity(0.14))
        .foregroundStyle(textColor ?? tint)
        .clipShape(RoundedRectangle(cornerRadius: SynaraRadius.small))
    }
}

/// Count badge. `highlighted` (a mention, or an unread direct message) is the
/// solid Critical pill desktop's `UnreadBadge` draws; anything else is a quiet
/// neutral count. Plain unread channels show no badge at all: the bold room
/// name is the signal (DS-2).
struct SynaraUnreadBadge: View {
    let count: Int
    let highlighted: Bool

    var body: some View {
        if count > 0 {
            Text(count > 99 ? "99+" : "\(count)")
                .font(SynaraTypography.fineMetaBold)
                .monospacedDigit()
                .padding(.horizontal, SynaraSpacing.small)
                .frame(minWidth: 24, minHeight: 20)
                .background(highlighted ? SynaraColor.critical : SynaraColor.headingText.opacity(0.12))
                .foregroundStyle(highlighted ? Color.white : SynaraColor.headingText)
                .clipShape(Capsule())
                .accessibilityLabel("\(count) unread")
        }
    }
}

struct SynaraListRowButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: SynaraRadius.card, style: .continuous)
                    .fill(configuration.isPressed ? SynaraColor.secondaryText.opacity(0.10) : Color.clear)
            )
            .scaleEffect(configuration.isPressed && reduceMotion == false ? 0.995 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: configuration.isPressed)
    }
}

struct SynaraFilterChip: View {
    let title: String
    var badgeCount: Int? = nil
    let isSelected: Bool
    let action: () -> Void
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor

    var body: some View {
        Button(action: action) {
            HStack(spacing: SynaraSpacing.xSmall) {
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(SynaraTypography.fineMetaBold)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .font(SynaraTypography.chipLabel.weight(isSelected ? .semibold : .medium))
                    .lineLimit(1)

                if let badgeCount, badgeCount > 0 {
                    Text(badgeCount > 99 ? "99+" : "\(badgeCount)")
                        .font(SynaraTypography.fineMetaBold)
                        .monospacedDigit()
                        .padding(.horizontal, SynaraSpacing.xSmall)
                        .frame(minWidth: 18, minHeight: 18)
                        .background(isSelected ? Color.white.opacity(0.22) : SynaraColor.accent.opacity(0.14))
                        .foregroundStyle(isSelected ? Color.white : SynaraColor.accentText)
                        .clipShape(Capsule())
                }
            }
            .padding(.horizontal, SynaraSpacing.medium)
            .padding(.vertical, SynaraSpacing.xSmall)
            .frame(minHeight: 32)
            .background(isSelected ? SynaraColor.accentFill : SynaraColor.pushButton)
            .foregroundStyle(isSelected ? Color.white : SynaraColor.primaryText)
            .clipShape(Capsule())
            .overlay {
                Capsule()
                    .stroke(
                        isSelected
                            ? (differentiateWithoutColor ? SynaraColor.primaryText : Color.clear)
                            : SynaraColor.controlOutline,
                        lineWidth: isSelected ? 2 : 1
                    )
                    .allowsHitTesting(false)
            }
            .synaraDepth(isSelected ? .raised : .content, cornerRadius: 16)
            .frame(minHeight: SynaraHitTarget.minimum)
            .contentShape(Rectangle())
        }
        .buttonStyle(SynaraTactileButtonStyle())
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var accessibilityLabel: String {
        if let badgeCount, badgeCount > 0 {
            return String(localized: "\(title), \(badgeCount) unread")
        }
        return title
    }
}

struct SynaraActionIconButton: View {
    let systemImage: String
    let accessibilityLabel: String
    let tint: Color
    let action: () -> Void

    init(
        systemImage: String,
        accessibilityLabel: String,
        tint: Color = SynaraColor.accent,
        action: @escaping () -> Void
    ) {
        self.systemImage = systemImage
        self.accessibilityLabel = accessibilityLabel
        self.tint = tint
        self.action = action
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: SynaraRadius.control, style: .continuous)

        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 44, height: 44)
                .background(tint.opacity(0.12))
                .foregroundStyle(tint)
                .clipShape(shape)
                .synaraDepth(.raised, shape: shape)
        }
        .buttonStyle(SynaraTactileButtonStyle())
        .contentShape(Rectangle())
        .accessibilityLabel(Text(accessibilityLabel))
    }
}

struct SynaraProductHeader: View {
    let title: String
    let subtitle: String
    var assetName: String = "SynaraLogo"
    var markSize: CGFloat = SynaraBrandMark.heroSize

    var body: some View {
        VStack(spacing: SynaraSpacing.large) {
            SynaraBrandMark(assetName: assetName, size: markSize)
            VStack(spacing: SynaraSpacing.xSmall) {
                Text(title)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(SynaraColor.primaryText)
                Text(subtitle)
                    .font(SynaraTypography.supporting)
                    .foregroundStyle(SynaraColor.secondaryText)
                    .lineLimit(nil)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: 320)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, SynaraSpacing.large)
        .accessibilityElement(children: .combine)
    }
}

struct SynaraCardModifier: ViewModifier {
    var fill: Color = SynaraColor.secondarySurface
    var opaqueFill: Color = SynaraColor.secondarySurface
    var stroke: Color = SynaraColor.separator
    var depth: SynaraDepthLevel = .layered

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: SynaraRadius.card, style: .continuous)

        content
            .synaraAccessibleSurfaceFill(fill, opaqueFill: opaqueFill)
            .clipShape(shape)
            .synaraDepth(depth, shape: shape, boundaryColor: stroke)
    }
}

extension View {
    func synaraCard(
        fill: Color = SynaraColor.secondarySurface,
        opaqueFill: Color = SynaraColor.secondarySurface,
        stroke: Color = SynaraColor.separator,
        depth: SynaraDepthLevel = .layered
    ) -> some View {
        modifier(
            SynaraCardModifier(
                fill: fill,
                opaqueFill: opaqueFill,
                stroke: stroke,
                depth: depth
            )
        )
    }
}

struct SynaraEmptyState: View {
    let title: String
    let systemImage: String
    let message: String?
    /// Shows the Synara mark instead of the symbol, for the few empty panes
    /// that are a brand moment (no room selected).
    var showsBrandMark = false
    /// Off when the screen already paints its own plane (the room list).
    var paintsBackground = true

    init(
        title: String,
        systemImage: String,
        message: String? = nil,
        showsBrandMark: Bool = false,
        paintsBackground: Bool = true
    ) {
        self.title = title
        self.systemImage = systemImage
        self.message = message
        self.showsBrandMark = showsBrandMark
        self.paintsBackground = paintsBackground
    }

    var body: some View {
        VStack(spacing: SynaraSpacing.large) {
            if showsBrandMark {
                SynaraBrandMark(size: SynaraBrandMark.secondaryHeroSize)
            } else {
                Image(systemName: systemImage)
                    .font(.system(size: 42, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }

            VStack(spacing: SynaraSpacing.small) {
                Text(title)
                    .font(SynaraTypography.screenTitle)
                    .foregroundStyle(SynaraColor.primaryText)
                    .multilineTextAlignment(.center)
                    .lineLimit(nil)

                if let message {
                    Text(message)
                        .font(SynaraTypography.supporting)
                        .foregroundStyle(SynaraColor.secondaryText)
                        .multilineTextAlignment(.center)
                        .lineLimit(nil)
                }
            }
        }
        .padding(SynaraSpacing.xLarge)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(paintsBackground ? SynaraColor.surface : Color.clear)
    }
}

struct SynaraSkeletonBlock: View {
    var width: CGFloat? = nil
    var height: CGFloat
    var cornerRadius: CGFloat = SynaraRadius.small

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(SynaraColor.mutedControl.opacity(0.65))
            .frame(width: width, height: height)
            .accessibilityHidden(true)
    }
}

struct SynaraSkeletonRow: View {
    var showsAvatar = true
    var titleWidth: CGFloat = 148
    var subtitleWidth: CGFloat = 212

    var body: some View {
        HStack(spacing: SynaraSpacing.medium) {
            if showsAvatar {
                SynaraSkeletonBlock(width: 42, height: 42, cornerRadius: SynaraRadius.avatar(42))
            }

            VStack(alignment: .leading, spacing: SynaraSpacing.small) {
                SynaraSkeletonBlock(width: titleWidth, height: 14)
                SynaraSkeletonBlock(width: subtitleWidth, height: 12)
            }

            Spacer(minLength: SynaraSpacing.small)

            SynaraSkeletonBlock(width: 28, height: 20, cornerRadius: 999)
        }
        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
        .padding(.vertical, SynaraSpacing.xSmall)
        .accessibilityLabel("Loading")
        .accessibilityIdentifier("SynaraSkeletonRow")
    }
}

struct SynaraSkeletonList: View {
    let rowCount: Int
    var showsAvatar = true

    var body: some View {
        VStack(spacing: SynaraSpacing.small) {
            ForEach(0..<rowCount, id: \.self) { index in
                SynaraSkeletonRow(
                    showsAvatar: showsAvatar,
                    titleWidth: index.isMultiple(of: 2) ? 148 : 124,
                    subtitleWidth: index.isMultiple(of: 3) ? 196 : 228
                )
            }
        }
        .accessibilityIdentifier("SynaraSkeletonList")
    }
}

/// One loading row in the shape of a flat timeline row: a 38 pt avatar
/// block, the bold name and time bars, then body bars. A grouped follow-up
/// keeps only the gutter, as a second message from the same sender does.
struct SynaraTimelineSkeletonRow: View {
    var isGrouped = false
    var lineCount = 2

    static let avatarSize: CGFloat = 38

    var body: some View {
        HStack(alignment: .top, spacing: SynaraSpacing.medium) {
            if isGrouped {
                Color.clear
                    .frame(width: Self.avatarSize, height: 1)
            } else {
                SynaraSkeletonBlock(
                    width: Self.avatarSize,
                    height: Self.avatarSize,
                    cornerRadius: SynaraRadius.avatar(Self.avatarSize)
                )
            }

            VStack(alignment: .leading, spacing: SynaraSpacing.small) {
                if isGrouped == false {
                    HStack(spacing: SynaraSpacing.small) {
                        SynaraSkeletonBlock(width: 92, height: 14)
                        SynaraSkeletonBlock(width: 36, height: 10)
                    }
                }

                VStack(alignment: .leading, spacing: SynaraSpacing.xSmall) {
                    ForEach(0..<lineCount, id: \.self) { line in
                        SynaraSkeletonBlock(
                            width: line == lineCount - 1 ? 132 : 196,
                            height: 12
                        )
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, isGrouped ? 2 : SynaraSpacing.medium)
        .accessibilityLabel("Loading message")
        .accessibilityIdentifier("SynaraTimelineSkeletonRow")
    }
}

/// The loading timeline: a day-heading rule, then flat rows with every
/// third one a grouped follow-up.
struct SynaraTimelineSkeletonList: View {
    let rowCount: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: SynaraSpacing.small) {
                SynaraSkeletonBlock(width: 64, height: 14)
                Rectangle()
                    .fill(SynaraColor.separator.opacity(0.7))
                    .frame(height: 0.5)
            }
            .padding(.top, SynaraSpacing.small)
            ForEach(0..<rowCount, id: \.self) { index in
                SynaraTimelineSkeletonRow(
                    isGrouped: index % 3 == 2,
                    lineCount: index.isMultiple(of: 2) ? 1 : 2
                )
            }
        }
        .accessibilityIdentifier("SynaraTimelineSkeletonList")
    }
}

struct SynaraInlineMessage: View {
    enum Tone {
        case critical
        case warning
        case info
        case success

        var systemImage: String {
            switch self {
            case .critical, .warning: return "exclamationmark.triangle.fill"
            case .info: return "info.circle.fill"
            case .success: return "checkmark.circle.fill"
            }
        }

        var foreground: Color {
            switch self {
            case .critical: return SynaraColor.criticalText
            case .warning: return SynaraColor.warningText
            case .info: return SynaraColor.accentText
            case .success: return SynaraColor.successText
            }
        }

        var fill: Color {
            switch self {
            case .critical: return SynaraColor.critical.opacity(0.12)
            case .warning: return SynaraColor.warning.opacity(0.14)
            case .info: return SynaraColor.accent.opacity(0.12)
            case .success: return SynaraColor.success.opacity(0.12)
            }
        }
    }

    let tone: Tone
    let message: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: SynaraSpacing.small) {
            Image(systemName: tone.systemImage)
                .font(SynaraTypography.supporting)
                .foregroundStyle(tone.foreground)
                .accessibilityHidden(true)
            Text(message)
                .font(SynaraTypography.supporting)
                .foregroundStyle(tone.foreground)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, SynaraSpacing.medium)
        .padding(.vertical, SynaraSpacing.small)
        .background(tone.fill, in: RoundedRectangle(cornerRadius: SynaraRadius.control, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

struct SynaraErrorState: View {
    let title: String
    let message: String
    let retry: (() -> Void)?

    var body: some View {
        VStack(spacing: SynaraSpacing.large) {
            SynaraEmptyState(title: title, systemImage: "exclamationmark.triangle", message: message)
                .fixedSize(horizontal: false, vertical: true)

            if let retry {
                Button("Retry", action: retry)
                    .buttonStyle(.borderedProminent)
                    .frame(minHeight: SynaraHitTarget.minimum)
            }
        }
        .padding(SynaraSpacing.xLarge)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct SynaraToolbarIconButton: View {
    let systemImage: String
    let accessibilityLabel: String
    let action: () -> Void

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: SynaraRadius.control, style: .continuous)

        Button(action: action) {
            Image(systemName: systemImage)
                .frame(width: 28, height: 28)
                .background(SynaraColor.elevatedSurface)
                .clipShape(shape)
                .synaraDepth(.raised, shape: shape)
                .frame(minWidth: SynaraHitTarget.minimum, minHeight: SynaraHitTarget.minimum)
                .contentShape(Rectangle())
        }
        .buttonStyle(SynaraTactileButtonStyle())
        .accessibilityLabel(Text(accessibilityLabel))
    }
}

struct SynaraDesignTokenGallery: View {
    var body: some View {
        NavigationStack {
            List {
                Section("States") {
                    SynaraEmptyState(title: "No Rooms", systemImage: "bubble.left.and.bubble.right", message: "Joined rooms will appear here.")
                        .frame(minHeight: 220)
                    SynaraSkeletonList(rowCount: 3)
                        .padding(.vertical, SynaraSpacing.small)
                }

                Section("Controls") {
                    HStack(spacing: SynaraSpacing.medium) {
                        SynaraToolbarIconButton(systemImage: "magnifyingglass", accessibilityLabel: "Search") {}
                        SynaraToolbarIconButton(systemImage: "person.crop.circle", accessibilityLabel: "Account") {}
                        SynaraActionIconButton(systemImage: "paperplane.fill", accessibilityLabel: "Send") {}
                    }
                    SynaraStatusChip(title: "Agent", tint: SynaraColor.agent, systemImage: "terminal")
                    SynaraAvatar(title: "Project Room")
                    SynaraUnreadBadge(count: 12, highlighted: true)
                }
            }
            .navigationTitle("Design Tokens")
        }
    }
}

struct SynaraDesignTokenGallery_Previews: PreviewProvider {
    static var previews: some View {
        Group {
            SynaraDesignTokenGallery()
                .preferredColorScheme(.light)
                .previewDisplayName("Light")

            SynaraDesignTokenGallery()
                .preferredColorScheme(.dark)
                .previewDisplayName("Dark")
        }
    }
}

/// A short confirmation ("Saved to Later") that floats over the bottom of
/// its content and leaves on its own after two seconds. VoiceOver hears it
/// as an announcement. Errors stay in alerts; this is for quiet successes.
struct SynaraTransientNotice: ViewModifier {
    @Binding var message: String?
    var systemImage: String
    /// How long the notice stays. A sentence or two needs longer than a word.
    var seconds: Double = 2
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if let message {
                    Label(message, systemImage: systemImage)
                        .font(SynaraTypography.supporting.weight(.semibold))
                        .foregroundStyle(SynaraColor.primaryText)
                        .padding(.horizontal, SynaraSpacing.large)
                        .padding(.vertical, SynaraSpacing.small)
                        .background(SynaraColor.elevatedSurface, in: Capsule())
                        .synaraDepth(.floating, shape: Capsule())
                        .padding(.bottom, SynaraSpacing.medium)
                        .padding(.horizontal, SynaraSpacing.large)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                        .accessibilityIdentifier("SynaraTransientNotice")
                        .task(id: message) {
                            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                            guard Task.isCancelled == false else { return }
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                                self.message = nil
                            }
                        }
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: message)
            .onChange(of: message) { message in
                #if canImport(UIKit)
                if let message {
                    UIAccessibility.post(notification: .announcement, argument: message)
                }
                #endif
            }
    }
}

extension View {
    func synaraTransientNotice(
        _ message: Binding<String?>,
        systemImage: String,
        seconds: Double = 2
    ) -> some View {
        modifier(SynaraTransientNotice(message: message, systemImage: systemImage, seconds: seconds))
    }
}
