import UIKit

/// Immutable sRGB color stored as packed 0xAARRGGBB for compact persistence and pure color math.
struct RGBColor: Equatable, Hashable, Codable, Sendable {
    let argb: UInt32

    init(argb: UInt32) {
        self.argb = argb
    }

    init(red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8 = 255) {
        self.argb = (UInt32(alpha) << 24)
            | (UInt32(red) << 16)
            | (UInt32(green) << 8)
            | UInt32(blue)
    }

    init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        func byte(_ value: Double) -> UInt8 {
            UInt8((min(1, max(0, value)) * 255).rounded())
        }
        self.init(red: byte(red), green: byte(green), blue: byte(blue), alpha: byte(alpha))
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        argb = try container.decode(UInt32.self)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(argb)
    }

    static let white = RGBColor(argb: 0xFFFFFFFF)
    static let black = RGBColor(argb: 0xFF000000)

    var alphaByte: UInt8 { UInt8((argb >> 24) & 0xFF) }
    var redByte: UInt8 { UInt8((argb >> 16) & 0xFF) }
    var greenByte: UInt8 { UInt8((argb >> 8) & 0xFF) }
    var blueByte: UInt8 { UInt8(argb & 0xFF) }

    var alpha: Double { Double(alphaByte) / 255.0 }
    var red: Double { Double(redByte) / 255.0 }
    var green: Double { Double(greenByte) / 255.0 }
    var blue: Double { Double(blueByte) / 255.0 }

    var opaque: RGBColor {
        RGBColor(argb: argb | 0xFF000000)
    }

    func withAlpha(_ alpha: Double) -> RGBColor {
        let a = UInt8((min(1, max(0, alpha)) * 255).rounded())
        return RGBColor(red: redByte, green: greenByte, blue: blueByte, alpha: a)
    }

    var uiColor: UIColor {
        UIColor(red: red, green: green, blue: blue, alpha: alpha)
    }

    /// Relative luminance per WCAG 2.x (0 = black, 1 = white).
    var luminance: Double {
        func linearize(_ channel: Double) -> Double {
            channel <= 0.03928 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearize(red) + 0.7152 * linearize(green) + 0.0722 * linearize(blue)
    }

    /// Linearly interpolates RGB and alpha toward `other` by `amount` in `0...1`.
    func blended(toward other: RGBColor, amount: Double) -> RGBColor {
        let t = min(1, max(0, amount))
        return RGBColor(
            red: red + (other.red - red) * t,
            green: green + (other.green - green) * t,
            blue: blue + (other.blue - blue) * t,
            alpha: alpha + (other.alpha - alpha) * t
        )
    }

    /// Alpha-composites `self` over an opaque `background`.
    func composited(over background: RGBColor) -> RGBColor {
        let a = alpha
        if a >= 1 { return opaque }
        if a <= 0 { return background.opaque }
        return RGBColor(
            red: red * a + background.red * (1 - a),
            green: green * a + background.green * (1 - a),
            blue: blue * a + background.blue * (1 - a),
            alpha: 1
        )
    }

    /// WCAG 2.x contrast ratio between two opaque colors (1.0 to 21.0).
    func contrastRatio(with other: RGBColor) -> Double {
        let l1 = luminance
        let l2 = other.luminance
        let brightest = max(l1, l2)
        let darkest = min(l1, l2)
        return (brightest + 0.05) / (darkest + 0.05)
    }

    /// Moves `self` toward white or black just far enough to reach `minimumContrast` against `background`.
    func legible(on background: RGBColor, minimumContrast: Double = 4.5) -> RGBColor {
        let bg = background.opaque
        func passes(_ candidate: RGBColor) -> Bool {
            candidate.composited(over: bg).contrastRatio(with: bg) >= minimumContrast
        }
        if passes(self) { return self }
        let ink: RGBColor = RGBColor.white.contrastRatio(with: bg) >= RGBColor.black.contrastRatio(with: bg)
            ? .white
            : .black
        let base = composited(over: bg)
        for step in 1..<20 {
            let candidate = base.blended(toward: ink, amount: Double(step) / 20.0)
            if passes(candidate) {
                return candidate
            }
        }
        return ink
    }

    /// Picks either white or black, whichever yields stronger contrast against `self`.
    var readableOnColor: RGBColor {
        let bg = opaque
        return RGBColor.white.contrastRatio(with: bg) >= RGBColor.black.contrastRatio(with: bg)
            ? .white
            : .black
    }

    /// Saturation and lightness in HSL space (`0...1`).
    var hslSaturationAndLightness: (saturation: Double, lightness: Double) {
        let maxC = max(red, green, blue)
        let minC = min(red, green, blue)
        let lightness = (maxC + minC) / 2.0
        let delta = maxC - minC
        guard delta > 0.0001 else { return (0, lightness) }
        let denom = 1.0 - abs(2.0 * lightness - 1.0)
        let saturation = denom > 0.0001 ? min(1, max(0, delta / denom)) : 0
        return (saturation, lightness)
    }
}

/// Complete 20-color palette matching MonkeySSH and iTerm2 `.itermcolors` schemes.
struct ColorThemeData: Equatable, Hashable, Codable, Identifiable, Sendable {
    let id: String
    let name: String
    let isDark: Bool
    let isCustom: Bool

    let foreground: RGBColor
    let background: RGBColor
    let cursor: RGBColor
    let selection: RGBColor

    let black: RGBColor
    let red: RGBColor
    let green: RGBColor
    let yellow: RGBColor
    let blue: RGBColor
    let magenta: RGBColor
    let cyan: RGBColor
    let white: RGBColor

    let brightBlack: RGBColor
    let brightRed: RGBColor
    let brightGreen: RGBColor
    let brightYellow: RGBColor
    let brightBlue: RGBColor
    let brightMagenta: RGBColor
    let brightCyan: RGBColor
    let brightWhite: RGBColor

    init(
        id: String,
        name: String,
        isDark: Bool,
        isCustom: Bool = false,
        foreground: RGBColor,
        background: RGBColor,
        cursor: RGBColor,
        selection: RGBColor,
        black: RGBColor,
        red: RGBColor,
        green: RGBColor,
        yellow: RGBColor,
        blue: RGBColor,
        magenta: RGBColor,
        cyan: RGBColor,
        white: RGBColor,
        brightBlack: RGBColor,
        brightRed: RGBColor,
        brightGreen: RGBColor,
        brightYellow: RGBColor,
        brightBlue: RGBColor,
        brightMagenta: RGBColor,
        brightCyan: RGBColor,
        brightWhite: RGBColor
    ) {
        self.id = id
        self.name = name
        self.isDark = isDark
        self.isCustom = isCustom
        self.foreground = foreground
        self.background = background
        self.cursor = cursor
        self.selection = selection
        self.black = black
        self.red = red
        self.green = green
        self.yellow = yellow
        self.blue = blue
        self.magenta = magenta
        self.cyan = cyan
        self.white = white
        self.brightBlack = brightBlack
        self.brightRed = brightRed
        self.brightGreen = brightGreen
        self.brightYellow = brightYellow
        self.brightBlue = brightBlue
        self.brightMagenta = brightMagenta
        self.brightCyan = brightCyan
        self.brightWhite = brightWhite
    }

    /// Six representative swatch dots matching MonkeySSH's theme preview cards.
    var swatchColors: [RGBColor] {
        [red, green, yellow, blue, magenta, cyan]
    }

    func withCustom(_ custom: Bool) -> ColorThemeData {
        ColorThemeData(
            id: id,
            name: name,
            isDark: isDark,
            isCustom: custom,
            foreground: foreground,
            background: background,
            cursor: cursor,
            selection: selection,
            black: black,
            red: red,
            green: green,
            yellow: yellow,
            blue: blue,
            magenta: magenta,
            cyan: cyan,
            white: white,
            brightBlack: brightBlack,
            brightRed: brightRed,
            brightGreen: brightGreen,
            brightYellow: brightYellow,
            brightBlue: brightBlue,
            brightMagenta: brightMagenta,
            brightCyan: brightCyan,
            brightWhite: brightWhite
        )
    }

    /// Resolves the primary accent color using MonkeySSH's cursor-first scoring heuristic.
    var resolvedAccent: RGBColor {
        let bg = background.opaque
        let cursorColor = cursor.opaque
        let cursorHSL = cursorColor.hslSaturationAndLightness
        if cursorHSL.saturation >= 0.45 && cursorColor.contrastRatio(with: bg) >= 2.5 {
            return cursorColor
        }

        let candidates = [
            blue, cyan, magenta, green,
            brightBlue, brightCyan, brightMagenta,
            cursor, yellow, red
        ].map(\.opaque)

        var best = candidates[0]
        var bestScore = -Double.infinity
        for candidate in candidates {
            let hsl = candidate.hslSaturationAndLightness
            let balance = 1.0 - abs(hsl.lightness - 0.5)
            let score = candidate.contrastRatio(with: bg) + (hsl.saturation * 2.0) + balance
            if score > bestScore {
                bestScore = score
                best = candidate
            }
        }
        return best
    }

    /// Derives all keyboard UI surface, ink, and accent roles with guaranteed contrast.
    var keyboardPalette: KeyboardPalette {
        KeyboardPalette(theme: self)
    }
}

/// High-contrast UI roles derived from a `ColorThemeData` for keyboard rendering.
struct KeyboardPalette: Equatable, Hashable, Sendable {
    /// Approximate opaque surfaces for iOS's light and dark system keyboard backdrops.
    static let lightSystemBackdropRGB = RGBColor(argb: 0xFFE0E2E6)
    static let darkSystemBackdropRGB = RGBColor(argb: 0xFF262629)

    let themeID: String
    let isDark: Bool

    let canvasRGB: RGBColor
    let adaptiveCanvasRGB: RGBColor
    let keyCapRGB: RGBColor
    let modifierCapRGB: RGBColor
    let keyCapPressedRGB: RGBColor
    let keyTextRGB: RGBColor
    let modifierTextRGB: RGBColor
    let pressedKeyTextRGB: RGBColor
    let hintTextRGB: RGBColor
    let pressedHintTextRGB: RGBColor

    let accentRGB: RGBColor
    let onAccentRGB: RGBColor
    let actionCapRGB: RGBColor
    let actionTextRGB: RGBColor
    let swipeTrailRGB: RGBColor
    let swipeTrailOutlineRGB: RGBColor?

    let toolbarIconRGB: RGBColor
    let toolbarHighlightRGB: RGBColor
    let suggestionTextRGB: RGBColor
    let suggestionSelectedRGB: RGBColor
    let suggestionDividerRGB: RGBColor

    let pressPopupFillRGB: RGBColor
    let pressPopupStrokeRGB: RGBColor
    let pressPopupTextRGB: RGBColor

    let pickerSurfaceRGB: RGBColor
    let pickerBorderRGB: RGBColor
    let pickerTextRGB: RGBColor

    let panelCardRGB: RGBColor
    let panelCardTextRGB: RGBColor
    let panelCardSecondaryTextRGB: RGBColor
    let panelCardAccentRGB: RGBColor
    let panelSecondaryTextRGB: RGBColor
    let panelPillFillRGB: RGBColor
    let panelPillTextRGB: RGBColor
    let panelPillSecondaryTextRGB: RGBColor
    let borderlessSpaceCapRGB: RGBColor
    let borderlessPressedKeyTextRGB: RGBColor
    let borderlessPressedHintTextRGB: RGBColor
    let pasteBackgroundRGB: RGBColor
    let errorDotRGB: RGBColor

    init(theme: ColorThemeData, systemBackdropIsDark: Bool? = nil) {
        themeID = theme.id
        isDark = theme.isDark

        let bg = theme.background.opaque
        let fg = theme.foreground.opaque
        let rawAccent = theme.resolvedAccent

        // Pure-white light themes (such as GitHub Light) need a
        // slightly recessed canvas so crisp white keycaps stay clearly separated from the tray.
        let canvas: RGBColor
        let keyCap: RGBColor
        let modifierCap: RGBColor
        if theme.isDark {
            canvas = bg
            let candidateCap = bg.blended(toward: fg, amount: 0.14)
            keyCap = candidateCap.contrastRatio(with: canvas) >= 1.22
                ? candidateCap
                : bg.blended(toward: .white, amount: 0.18)
            modifierCap = bg.blended(toward: fg, amount: 0.075)
        } else {
            if bg.luminance > 0.90 {
                canvas = bg.blended(toward: fg, amount: 0.075)
                keyCap = RGBColor.white
            } else {
                canvas = bg
                keyCap = bg.blended(toward: .white, amount: 0.62)
            }
            modifierCap = canvas.blended(toward: fg, amount: 0.085)
        }

        let keyCapPressed = theme.isDark
            ? keyCap.blended(toward: fg, amount: 0.22)
            : keyCap.blended(toward: fg, amount: 0.14)

        let keyText = fg.legible(on: keyCap, minimumContrast: 4.5)
        let modifierText = fg.legible(on: modifierCap, minimumContrast: 4.5)
        let pressedKeyText = fg.legible(on: keyCapPressed, minimumContrast: 4.5)
        let hintBase = keyCap.blended(toward: fg, amount: theme.isDark ? 0.68 : 0.62)
        let hintText = hintBase.legible(on: keyCap, minimumContrast: 4.5)
        let pressedHintBase = keyCapPressed.blended(toward: fg, amount: theme.isDark ? 0.68 : 0.62)
        let pressedHintText = pressedHintBase.legible(on: keyCapPressed, minimumContrast: 4.5)

        let systemSurface = systemBackdropIsDark.map { $0 ? Self.darkSystemBackdropRGB : Self.lightSystemBackdropRGB }
        let backdropMatchesTheme = systemBackdropIsDark.map { $0 == theme.isDark } ?? true
        let themeAccent = rawAccent.legible(on: canvas, minimumContrast: 3.0)

        let accent: RGBColor
        let toolbarIcon: RGBColor
        let toolbarHighlight: RGBColor
        let suggestionText: RGBColor
        let suggestionSelected: RGBColor
        let suggestionDivider: RGBColor
        var swipeTrail: RGBColor
        let panelSecondaryText: RGBColor
        let panelPillFill: RGBColor
        let panelPillText: RGBColor
        let panelPillSecondaryText: RGBColor
        let borderlessSpaceCap: RGBColor

        if let systemSurface, !backdropMatchesTheme {
            let systemDark = systemBackdropIsDark == true
            let systemInk = fg.legible(on: systemSurface, minimumContrast: 4.5)
            toolbarIcon = systemSurface.blended(toward: systemInk, amount: 0.78)
                .legible(on: systemSurface, minimumContrast: 3.5)
            toolbarHighlight = systemInk.withAlpha(systemDark ? 0.16 : 0.12)
            suggestionText = systemInk
            suggestionSelected = rawAccent.legible(on: systemSurface, minimumContrast: 4.5)
            suggestionDivider = systemInk.withAlpha(0.24)
            swipeTrail = rawAccent.withAlpha(0.84).legible(on: systemSurface, minimumContrast: 3.0)
            panelSecondaryText = systemSurface.blended(toward: systemInk, amount: 0.72)
                .legible(on: systemSurface, minimumContrast: 4.5)
            panelPillFill = systemSurface.blended(toward: systemInk, amount: systemDark ? 0.14 : 0.09)
            panelPillText = systemInk.legible(on: panelPillFill, minimumContrast: 4.5)
            panelPillSecondaryText = panelPillFill.blended(toward: systemInk, amount: 0.72)
                .legible(on: panelPillFill, minimumContrast: 4.5)
            borderlessSpaceCap = systemInk.withAlpha(systemDark ? 0.14 : 0.09)
            accent = rawAccent
                .legible(on: systemSurface, minimumContrast: 4.5)
                .legible(on: panelPillFill, minimumContrast: 4.5)
        } else {
            let baseToolbarIcon = canvas.blended(toward: fg, amount: 0.74).legible(on: canvas, minimumContrast: 3.5)
            let baseSuggestionText = fg.legible(on: canvas, minimumContrast: 4.5)
            let baseSuggestionSelected = rawAccent.legible(on: canvas, minimumContrast: 4.5)
            let baseSwipeTrail = rawAccent.withAlpha(0.84).legible(on: canvas, minimumContrast: 3.0)
            let basePanelSecondary = canvas.blended(toward: fg, amount: 0.68).legible(on: canvas, minimumContrast: 4.5)

            if let systemSurface {
                let systemDark = systemBackdropIsDark == true
                let systemInk = fg.legible(on: systemSurface, minimumContrast: 4.5)
                toolbarIcon = baseToolbarIcon.legible(on: systemSurface, minimumContrast: 3.5)
                suggestionText = baseSuggestionText.legible(on: systemSurface, minimumContrast: 4.5)
                suggestionSelected = baseSuggestionSelected.legible(on: systemSurface, minimumContrast: 4.5)
                swipeTrail = baseSwipeTrail.legible(on: systemSurface, minimumContrast: 3.0)
                panelSecondaryText = basePanelSecondary.legible(on: systemSurface, minimumContrast: 4.5)
                panelPillFill = systemSurface.blended(toward: systemInk, amount: systemDark ? 0.14 : 0.09)
                panelPillText = systemInk.legible(on: panelPillFill, minimumContrast: 4.5)
                panelPillSecondaryText = panelPillFill.blended(toward: systemInk, amount: 0.72)
                    .legible(on: panelPillFill, minimumContrast: 4.5)
                borderlessSpaceCap = systemInk.withAlpha(systemDark ? 0.14 : 0.09)
                accent = themeAccent
                    .legible(on: systemSurface, minimumContrast: 4.5)
                    .legible(on: panelPillFill, minimumContrast: 4.5)
            } else {
                accent = themeAccent
                toolbarIcon = baseToolbarIcon
                suggestionText = baseSuggestionText
                suggestionSelected = baseSuggestionSelected
                swipeTrail = baseSwipeTrail
                panelSecondaryText = basePanelSecondary
                panelPillFill = canvas.blended(toward: fg, amount: theme.isDark ? 0.14 : 0.09)
                panelPillText = fg.legible(on: panelPillFill, minimumContrast: 4.5)
                panelPillSecondaryText = panelPillFill.blended(toward: fg, amount: 0.72)
                    .legible(on: panelPillFill, minimumContrast: 4.5)
                borderlessSpaceCap = fg.withAlpha(theme.isDark ? 0.14 : 0.09)
            }
            toolbarHighlight = fg.withAlpha(theme.isDark ? 0.16 : 0.12)
            suggestionDivider = fg.withAlpha(0.24)
        }

        let swipeTraySurface = systemSurface ?? canvas
        let borderlessPressedSurface = toolbarHighlight.composited(over: swipeTraySurface)
        let borderlessPressedKeyText = suggestionText.legible(on: borderlessPressedSurface, minimumContrast: 4.5)
        let borderlessPressedHintText = panelSecondaryText.legible(on: borderlessPressedSurface, minimumContrast: 4.5)
        if swipeTrail.composited(over: keyCap).contrastRatio(with: keyCap) < 3.0 {
            let keyCapAdjusted = swipeTrail.legible(on: keyCap, minimumContrast: 3.0)
            if keyCapAdjusted.composited(over: swipeTraySurface).contrastRatio(with: swipeTraySurface) >= 3.0 {
                swipeTrail = keyCapAdjusted
            }
        }

        let swipeTrailOutline: RGBColor?
        if swipeTrail.composited(over: keyCap).contrastRatio(with: keyCap) < 3.0 {
            func scoreOutline(_ baseOutline: RGBColor) -> (trail: RGBColor, outline: RGBColor, minContrast: Double) {
                let outline = baseOutline.legible(on: keyCap, minimumContrast: 3.0)
                let adjustedTrail = swipeTrail.legible(on: outline, minimumContrast: 3.0)
                let minContrast = min(
                    adjustedTrail.composited(over: swipeTraySurface).contrastRatio(with: swipeTraySurface),
                    adjustedTrail.composited(over: outline).contrastRatio(with: outline),
                    outline.contrastRatio(with: keyCap)
                )
                return (adjustedTrail, outline, minContrast)
            }
            let whiteOption = scoreOutline(.white)
            let blackOption = scoreOutline(.black)
            let best = whiteOption.minContrast >= blackOption.minContrast ? whiteOption : blackOption
            swipeTrail = best.trail
            swipeTrailOutline = best.outline
        } else {
            swipeTrailOutline = nil
        }

        let onAccent = accent.readableOnColor
        let actionCap = themeAccent
        let actionText = actionCap.readableOnColor

        let pressPopupFill = theme.isDark
            ? keyCap.blended(toward: fg, amount: 0.12)
            : keyCap
        let pressPopupStroke = fg.withAlpha(theme.isDark ? 0.22 : 0.14)
        let pressPopupText = fg.legible(on: pressPopupFill, minimumContrast: 4.5)

        let pickerSurface = theme.isDark
            ? bg.blended(toward: fg, amount: 0.16)
            : keyCap
        let pickerBorder = fg.withAlpha(0.24)
        let pickerText = fg.legible(on: pickerSurface, minimumContrast: 4.5)

        let panelCard = theme.isDark
            ? bg.blended(toward: fg, amount: 0.095)
            : keyCap
        let panelCardText = fg.legible(on: panelCard, minimumContrast: 4.5)
        let panelCardSecondaryBase = panelCard.blended(toward: fg, amount: 0.72)
        let panelCardSecondaryText = panelCardSecondaryBase.legible(on: panelCard, minimumContrast: 4.5)
        let manualChipSurface = panelCard.blended(toward: accent, amount: 0.18)
        let panelCardAccent = rawAccent
            .legible(on: panelCard, minimumContrast: 4.5)
            .legible(on: manualChipSurface, minimumContrast: 4.5)
        let errorDot = theme.red.opaque.legible(on: panelCard, minimumContrast: 3.0)

        self.canvasRGB = canvas
        self.adaptiveCanvasRGB = canvas.withAlpha(theme.isDark ? 0.78 : 0.82)
        self.keyCapRGB = keyCap
        self.modifierCapRGB = modifierCap
        self.keyCapPressedRGB = keyCapPressed
        self.keyTextRGB = keyText
        self.modifierTextRGB = modifierText
        self.pressedKeyTextRGB = pressedKeyText
        self.hintTextRGB = hintText
        self.pressedHintTextRGB = pressedHintText
        self.accentRGB = accent
        self.onAccentRGB = onAccent
        self.actionCapRGB = actionCap
        self.actionTextRGB = actionText
        self.swipeTrailRGB = swipeTrail
        self.swipeTrailOutlineRGB = swipeTrailOutline
        self.toolbarIconRGB = toolbarIcon
        self.toolbarHighlightRGB = toolbarHighlight
        self.suggestionTextRGB = suggestionText
        self.suggestionSelectedRGB = suggestionSelected
        self.suggestionDividerRGB = suggestionDivider
        self.pressPopupFillRGB = pressPopupFill
        self.pressPopupStrokeRGB = pressPopupStroke
        self.pressPopupTextRGB = pressPopupText
        self.pickerSurfaceRGB = pickerSurface
        self.pickerBorderRGB = pickerBorder
        self.pickerTextRGB = pickerText
        self.panelCardRGB = panelCard
        self.panelCardTextRGB = panelCardText
        self.panelCardSecondaryTextRGB = panelCardSecondaryText
        self.panelCardAccentRGB = panelCardAccent
        self.panelSecondaryTextRGB = panelSecondaryText
        self.panelPillFillRGB = panelPillFill
        self.panelPillTextRGB = panelPillText
        self.panelPillSecondaryTextRGB = panelPillSecondaryText
        self.borderlessSpaceCapRGB = borderlessSpaceCap
        self.borderlessPressedKeyTextRGB = borderlessPressedKeyText
        self.borderlessPressedHintTextRGB = borderlessPressedHintText
        self.pasteBackgroundRGB = keyCap
        self.errorDotRGB = errorDot
    }

    var canvas: UIColor { canvasRGB.uiColor }
    var adaptiveCanvas: UIColor { adaptiveCanvasRGB.uiColor }
    var keyCap: UIColor { keyCapRGB.uiColor }
    var modifierCap: UIColor { modifierCapRGB.uiColor }
    var keyCapPressed: UIColor { keyCapPressedRGB.uiColor }
    var keyText: UIColor { keyTextRGB.uiColor }
    var modifierText: UIColor { modifierTextRGB.uiColor }
    var pressedKeyText: UIColor { pressedKeyTextRGB.uiColor }
    var hintText: UIColor { hintTextRGB.uiColor }
    var pressedHintText: UIColor { pressedHintTextRGB.uiColor }

    var accent: UIColor { accentRGB.uiColor }
    var onAccent: UIColor { onAccentRGB.uiColor }
    var actionCap: UIColor { actionCapRGB.uiColor }
    var actionText: UIColor { actionTextRGB.uiColor }
    var swipeTrail: UIColor { swipeTrailRGB.uiColor }
    var swipeTrailOutline: UIColor? { swipeTrailOutlineRGB?.uiColor }

    var toolbarIcon: UIColor { toolbarIconRGB.uiColor }
    var toolbarHighlight: UIColor { toolbarHighlightRGB.uiColor }
    var suggestionText: UIColor { suggestionTextRGB.uiColor }
    var suggestionSelected: UIColor { suggestionSelectedRGB.uiColor }
    var suggestionDivider: UIColor { suggestionDividerRGB.uiColor }

    var pressPopupFill: UIColor { pressPopupFillRGB.uiColor }
    var pressPopupStroke: UIColor { pressPopupStrokeRGB.uiColor }
    var pressPopupText: UIColor { pressPopupTextRGB.uiColor }

    var pickerSurface: UIColor { pickerSurfaceRGB.uiColor }
    var pickerBorder: UIColor { pickerBorderRGB.uiColor }
    var pickerText: UIColor { pickerTextRGB.uiColor }

    var panelCard: UIColor { panelCardRGB.uiColor }
    var panelCardText: UIColor { panelCardTextRGB.uiColor }
    var panelCardSecondaryText: UIColor { panelCardSecondaryTextRGB.uiColor }
    var panelCardAccent: UIColor { panelCardAccentRGB.uiColor }
    var panelSecondaryText: UIColor { panelSecondaryTextRGB.uiColor }
    var panelPillFill: UIColor { panelPillFillRGB.uiColor }
    var panelPillText: UIColor { panelPillTextRGB.uiColor }
    var panelPillSecondaryText: UIColor { panelPillSecondaryTextRGB.uiColor }
    var borderlessSpaceCap: UIColor { borderlessSpaceCapRGB.uiColor }
    var borderlessPressedKeyText: UIColor { borderlessPressedKeyTextRGB.uiColor }
    var borderlessPressedHintText: UIColor { borderlessPressedHintTextRGB.uiColor }
    var pasteBackground: UIColor { pasteBackgroundRGB.uiColor }
    var errorDot: UIColor { errorDotRGB.uiColor }

    var adaptiveCharacterTint: UIColor {
        keyCapRGB.withAlpha(isDark ? 0.56 : 0.72).uiColor
    }

    var adaptiveModifierTint: UIColor {
        modifierCapRGB.withAlpha(isDark ? 0.42 : 0.56).uiColor
    }

    var adaptiveActionTint: UIColor {
        actionCapRGB.withAlpha(0.84).uiColor
    }

    var adaptivePasteBackground: UIColor {
        keyCapRGB.withAlpha(0.86).uiColor
    }
}

/// Resolved visual style and optional color palette active on a keyboard surface.
struct KeyboardAppearance: Equatable, Hashable, Sendable {
    var style: KeyboardPreferences.Theme
    var colorTheme: ColorThemeData?
    var showsKeyBackgrounds: Bool
    let palette: KeyboardPalette?

    init(
        style: KeyboardPreferences.Theme = .adaptive,
        colorTheme: ColorThemeData? = nil,
        showsKeyBackgrounds: Bool = true,
        systemBackdropIsDark: Bool? = nil
    ) {
        self.style = style
        self.colorTheme = colorTheme
        self.showsKeyBackgrounds = showsKeyBackgrounds
        self.palette = colorTheme.map { KeyboardPalette(theme: $0, systemBackdropIsDark: systemBackdropIsDark) }
    }

    static let defaultAdaptive = KeyboardAppearance(style: .adaptive, colorTheme: nil)
    static let defaultClassic = KeyboardAppearance(style: .classic, colorTheme: nil)

    @MainActor
    var usesAdaptiveMaterial: Bool {
        style.usesAdaptiveMaterial
    }
}

/// Curated built-in theme pack based on MonkeySSH's, limited to palettes we can redistribute
/// (signature Monkey Dark/Light plus popular themes from iTerm2-Color-Schemes).
enum ColorThemes {
    static let systemThemeID = ""
    static let defaultDarkThemeID = "monkey-dark"
    static let defaultLightThemeID = "monkey-light"

    static let darkThemes: [ColorThemeData] = [
        monkeyDark,
        dracula,
        catppuccinMocha,
        tokyoNightNight,
        gruvboxDark,
        solarizedDark,
        nord,
        atomOneDark,
        ayu,
        nightOwl,
        githubDarkDefault
    ]

    static let lightThemes: [ColorThemeData] = [
        monkeyLight,
        githubLightDefault,
        catppuccinLatte,
        tokyoNightDay,
        gruvboxLight,
        solarizedLight,
        nordLight,
        atomOneLight,
        ayuLight
    ]

    static let all: [ColorThemeData] = darkThemes + lightThemes

    private static let byID: [String: ColorThemeData] = Dictionary(
        uniqueKeysWithValues: all.map { ($0.id, $0) }
    )

    private static let aliases: [String: String] = [
        "monkeyssh-dark": defaultDarkThemeID,
        "monkeyssh-light": defaultLightThemeID,
        "dracula": "iterm2-dracula",
        "github-light": "iterm2-github-light-default",
        "midnight-purple": defaultDarkThemeID,
        "slate": "iterm2-atom-one-dark",
        "arctic": "iterm2-nord",
        "city-lights": "iterm2-tokyonight-night",
        "velvet": "iterm2-catppuccin-mocha",
        "ember": "iterm2-gruvbox-dark",
        "golden-dark": "iterm2-ayu",
        "charcoal": "iterm2-atom-one-dark",
        "twilight": "iterm2-tokyonight-night",
        "ink-wash": "iterm2-ayu",
        "hacker": "iterm2-night-owl",
        "neon-punk": "iterm2-night-owl",
        "ocean-dark": "iterm2-iterm2-solarized-dark",
        "storm-cloud": "iterm2-tokyonight-night",
        "clean-white": defaultLightThemeID,
        "parchment": "iterm2-iterm2-solarized-light",
        "daylight": defaultLightThemeID,
        "rose-milk": "iterm2-catppuccin-latte",
        "wheat": "iterm2-gruvbox-light",
        "sunrise": "iterm2-ayu-light",
        "paper": "iterm2-atom-one-light"
    ]

    static func resolveThemeID(_ id: String) -> String {
        aliases[id] ?? id
    }

    static func theme(id: String, additionalThemes: [ColorThemeData] = []) -> ColorThemeData? {
        func lookup(_ candidate: String) -> ColorThemeData? {
            if let builtIn = byID[candidate] { return builtIn }
            return additionalThemes.first { $0.id == candidate }
        }
        if let direct = lookup(id) { return direct }
        let resolved = resolveThemeID(id)
        return resolved == id ? nil : lookup(resolved)
    }

    static let monkeyDark = ColorThemeData(
        id: "monkey-dark",
        name: "Monkey Dark",
        isDark: true,
        foreground: RGBColor(argb: 0xFFD7E7E3),
        background: RGBColor(argb: 0xFF0D1A20),
        cursor: RGBColor(argb: 0xFF14756C),
        selection: RGBColor(argb: 0x4014756C),
        black: RGBColor(argb: 0xFF152228),
        red: RGBColor(argb: 0xFFE27085),
        green: RGBColor(argb: 0xFF5FCB85),
        yellow: RGBColor(argb: 0xFFD6CC76),
        blue: RGBColor(argb: 0xFF5BA8D1),
        magenta: RGBColor(argb: 0xFFA99AD8),
        cyan: RGBColor(argb: 0xFF3FB8AC),
        white: RGBColor(argb: 0xFFC2CECC),
        brightBlack: RGBColor(argb: 0xFF4D6260),
        brightRed: RGBColor(argb: 0xFFF08F9F),
        brightGreen: RGBColor(argb: 0xFF7CFF8A),
        brightYellow: RGBColor(argb: 0xFFEAD881),
        brightBlue: RGBColor(argb: 0xFF8BCBE5),
        brightMagenta: RGBColor(argb: 0xFFC8B8E0),
        brightCyan: RGBColor(argb: 0xFF5FE0CC),
        brightWhite: RGBColor(argb: 0xFFF0F4F3)
    )

    static let monkeyLight = ColorThemeData(
        id: "monkey-light",
        name: "Monkey Light",
        isDark: false,
        foreground: RGBColor(argb: 0xFF0D2B28),
        background: RGBColor(argb: 0xFFEBF3F2),
        cursor: RGBColor(argb: 0xFF14756C),
        selection: RGBColor(argb: 0x4014756C),
        black: RGBColor(argb: 0xFF0D2B28),
        red: RGBColor(argb: 0xFFA82F45),
        green: RGBColor(argb: 0xFF1F7A48),
        yellow: RGBColor(argb: 0xFF7A6810),
        blue: RGBColor(argb: 0xFF1A6FB0),
        magenta: RGBColor(argb: 0xFF5B5C9C),
        cyan: RGBColor(argb: 0xFF14756C),
        white: RGBColor(argb: 0xFF5C736E),
        brightBlack: RGBColor(argb: 0xFF2D403D),
        brightRed: RGBColor(argb: 0xFFC44660),
        brightGreen: RGBColor(argb: 0xFF2A9D5F),
        brightYellow: RGBColor(argb: 0xFF967A1F),
        brightBlue: RGBColor(argb: 0xFF2D8BC8),
        brightMagenta: RGBColor(argb: 0xFF7373B5),
        brightCyan: RGBColor(argb: 0xFF1AA298),
        brightWhite: RGBColor(argb: 0xFFFCFEFD)
    )

    static let dracula = ColorThemeData(
        id: "iterm2-dracula",
        name: "Dracula",
        isDark: true,
        foreground: RGBColor(argb: 0xFFF8F8F2),
        background: RGBColor(argb: 0xFF282A36),
        cursor: RGBColor(argb: 0xFFF8F8F2),
        selection: RGBColor(argb: 0xFF44475A),
        black: RGBColor(argb: 0xFF21222C),
        red: RGBColor(argb: 0xFFFF5555),
        green: RGBColor(argb: 0xFF50FA7B),
        yellow: RGBColor(argb: 0xFFF1FA8C),
        blue: RGBColor(argb: 0xFFBD93F9),
        magenta: RGBColor(argb: 0xFFFF79C6),
        cyan: RGBColor(argb: 0xFF8BE9FD),
        white: RGBColor(argb: 0xFFF8F8F2),
        brightBlack: RGBColor(argb: 0xFF6272A4),
        brightRed: RGBColor(argb: 0xFFFF6E6E),
        brightGreen: RGBColor(argb: 0xFF69FF94),
        brightYellow: RGBColor(argb: 0xFFFFFFA5),
        brightBlue: RGBColor(argb: 0xFFD6ACFF),
        brightMagenta: RGBColor(argb: 0xFFFF92DF),
        brightCyan: RGBColor(argb: 0xFFA4FFFF),
        brightWhite: RGBColor(argb: 0xFFFFFFFF)
    )

    static let catppuccinMocha = ColorThemeData(
        id: "iterm2-catppuccin-mocha",
        name: "Catppuccin Mocha",
        isDark: true,
        foreground: RGBColor(argb: 0xFFCDD6F4),
        background: RGBColor(argb: 0xFF1E1E2E),
        cursor: RGBColor(argb: 0xFFF5E0DC),
        selection: RGBColor(argb: 0xFF585B70),
        black: RGBColor(argb: 0xFF45475A),
        red: RGBColor(argb: 0xFFF38BA8),
        green: RGBColor(argb: 0xFFA6E3A1),
        yellow: RGBColor(argb: 0xFFF9E2AF),
        blue: RGBColor(argb: 0xFF89B4FA),
        magenta: RGBColor(argb: 0xFFF5C2E7),
        cyan: RGBColor(argb: 0xFF94E2D5),
        white: RGBColor(argb: 0xFFA6ADC8),
        brightBlack: RGBColor(argb: 0xFF585B70),
        brightRed: RGBColor(argb: 0xFFF37799),
        brightGreen: RGBColor(argb: 0xFF89D88B),
        brightYellow: RGBColor(argb: 0xFFEBD391),
        brightBlue: RGBColor(argb: 0xFF74A8FC),
        brightMagenta: RGBColor(argb: 0xFFF2AEDE),
        brightCyan: RGBColor(argb: 0xFF6BD7CA),
        brightWhite: RGBColor(argb: 0xFFBAC2DE)
    )

    static let tokyoNightNight = ColorThemeData(
        id: "iterm2-tokyonight-night",
        name: "TokyoNight Night",
        isDark: true,
        foreground: RGBColor(argb: 0xFFC0CAF5),
        background: RGBColor(argb: 0xFF1A1B26),
        cursor: RGBColor(argb: 0xFFC0CAF5),
        selection: RGBColor(argb: 0xFF283457),
        black: RGBColor(argb: 0xFF15161E),
        red: RGBColor(argb: 0xFFF7768E),
        green: RGBColor(argb: 0xFF9ECE6A),
        yellow: RGBColor(argb: 0xFFE0AF68),
        blue: RGBColor(argb: 0xFF7AA2F7),
        magenta: RGBColor(argb: 0xFFBB9AF7),
        cyan: RGBColor(argb: 0xFF7DCFFF),
        white: RGBColor(argb: 0xFFA9B1D6),
        brightBlack: RGBColor(argb: 0xFF414868),
        brightRed: RGBColor(argb: 0xFFF7768E),
        brightGreen: RGBColor(argb: 0xFF9ECE6A),
        brightYellow: RGBColor(argb: 0xFFE0AF68),
        brightBlue: RGBColor(argb: 0xFF7AA2F7),
        brightMagenta: RGBColor(argb: 0xFFBB9AF7),
        brightCyan: RGBColor(argb: 0xFF7DCFFF),
        brightWhite: RGBColor(argb: 0xFFC0CAF5)
    )

    static let gruvboxDark = ColorThemeData(
        id: "iterm2-gruvbox-dark",
        name: "Gruvbox Dark",
        isDark: true,
        foreground: RGBColor(argb: 0xFFEBDBB2),
        background: RGBColor(argb: 0xFF282828),
        cursor: RGBColor(argb: 0xFFEBDBB2),
        selection: RGBColor(argb: 0xFF665C54),
        black: RGBColor(argb: 0xFF282828),
        red: RGBColor(argb: 0xFFCC241D),
        green: RGBColor(argb: 0xFF98971A),
        yellow: RGBColor(argb: 0xFFD79921),
        blue: RGBColor(argb: 0xFF458588),
        magenta: RGBColor(argb: 0xFFB16286),
        cyan: RGBColor(argb: 0xFF689D6A),
        white: RGBColor(argb: 0xFFA89984),
        brightBlack: RGBColor(argb: 0xFF928374),
        brightRed: RGBColor(argb: 0xFFFB4934),
        brightGreen: RGBColor(argb: 0xFFB8BB26),
        brightYellow: RGBColor(argb: 0xFFFABD2F),
        brightBlue: RGBColor(argb: 0xFF83A598),
        brightMagenta: RGBColor(argb: 0xFFD3869B),
        brightCyan: RGBColor(argb: 0xFF8EC07C),
        brightWhite: RGBColor(argb: 0xFFEBDBB2)
    )

    static let solarizedDark = ColorThemeData(
        id: "iterm2-iterm2-solarized-dark",
        name: "iTerm2 Solarized Dark",
        isDark: true,
        foreground: RGBColor(argb: 0xFF839496),
        background: RGBColor(argb: 0xFF002B36),
        cursor: RGBColor(argb: 0xFF839496),
        selection: RGBColor(argb: 0xFF073642),
        black: RGBColor(argb: 0xFF073642),
        red: RGBColor(argb: 0xFFDC322F),
        green: RGBColor(argb: 0xFF859900),
        yellow: RGBColor(argb: 0xFFB58900),
        blue: RGBColor(argb: 0xFF268BD2),
        magenta: RGBColor(argb: 0xFFD33682),
        cyan: RGBColor(argb: 0xFF2AA198),
        white: RGBColor(argb: 0xFFEEE8D5),
        brightBlack: RGBColor(argb: 0xFF002B36),
        brightRed: RGBColor(argb: 0xFFCB4B16),
        brightGreen: RGBColor(argb: 0xFF586E75),
        brightYellow: RGBColor(argb: 0xFF657B83),
        brightBlue: RGBColor(argb: 0xFF839496),
        brightMagenta: RGBColor(argb: 0xFF6C71C4),
        brightCyan: RGBColor(argb: 0xFF93A1A1),
        brightWhite: RGBColor(argb: 0xFFFDF6E3)
    )

    static let nord = ColorThemeData(
        id: "iterm2-nord",
        name: "Nord",
        isDark: true,
        foreground: RGBColor(argb: 0xFFD8DEE9),
        background: RGBColor(argb: 0xFF2E3440),
        cursor: RGBColor(argb: 0xFFECEFF4),
        selection: RGBColor(argb: 0xFFECEFF4),
        black: RGBColor(argb: 0xFF3B4252),
        red: RGBColor(argb: 0xFFBF616A),
        green: RGBColor(argb: 0xFFA3BE8C),
        yellow: RGBColor(argb: 0xFFEBCB8B),
        blue: RGBColor(argb: 0xFF81A1C1),
        magenta: RGBColor(argb: 0xFFB48EAD),
        cyan: RGBColor(argb: 0xFF88C0D0),
        white: RGBColor(argb: 0xFFE5E9F0),
        brightBlack: RGBColor(argb: 0xFF4C566A),
        brightRed: RGBColor(argb: 0xFFBF616A),
        brightGreen: RGBColor(argb: 0xFFA3BE8C),
        brightYellow: RGBColor(argb: 0xFFEBCB8B),
        brightBlue: RGBColor(argb: 0xFF81A1C1),
        brightMagenta: RGBColor(argb: 0xFFB48EAD),
        brightCyan: RGBColor(argb: 0xFF8FBCBB),
        brightWhite: RGBColor(argb: 0xFFECEFF4)
    )

    static let atomOneDark = ColorThemeData(
        id: "iterm2-atom-one-dark",
        name: "Atom One Dark",
        isDark: true,
        foreground: RGBColor(argb: 0xFFABB2BF),
        background: RGBColor(argb: 0xFF21252B),
        cursor: RGBColor(argb: 0xFFABB2BF),
        selection: RGBColor(argb: 0xFF323844),
        black: RGBColor(argb: 0xFF21252B),
        red: RGBColor(argb: 0xFFE06C75),
        green: RGBColor(argb: 0xFF98C379),
        yellow: RGBColor(argb: 0xFFE5C07B),
        blue: RGBColor(argb: 0xFF61AFEF),
        magenta: RGBColor(argb: 0xFFC678DD),
        cyan: RGBColor(argb: 0xFF56B6C2),
        white: RGBColor(argb: 0xFFABB2BF),
        brightBlack: RGBColor(argb: 0xFF767676),
        brightRed: RGBColor(argb: 0xFFE06C75),
        brightGreen: RGBColor(argb: 0xFF98C379),
        brightYellow: RGBColor(argb: 0xFFE5C07B),
        brightBlue: RGBColor(argb: 0xFF61AFEF),
        brightMagenta: RGBColor(argb: 0xFFC678DD),
        brightCyan: RGBColor(argb: 0xFF56B6C2),
        brightWhite: RGBColor(argb: 0xFFABB2BF)
    )

    static let ayu = ColorThemeData(
        id: "iterm2-ayu",
        name: "Ayu",
        isDark: true,
        foreground: RGBColor(argb: 0xFFBFBDB6),
        background: RGBColor(argb: 0xFF0B0E14),
        cursor: RGBColor(argb: 0xFFE6B450),
        selection: RGBColor(argb: 0xFF409FFF),
        black: RGBColor(argb: 0xFF11151C),
        red: RGBColor(argb: 0xFFEA6C73),
        green: RGBColor(argb: 0xFF7FD962),
        yellow: RGBColor(argb: 0xFFF9AF4F),
        blue: RGBColor(argb: 0xFF53BDFA),
        magenta: RGBColor(argb: 0xFFCDA1FA),
        cyan: RGBColor(argb: 0xFF90E1C6),
        white: RGBColor(argb: 0xFFC7C7C7),
        brightBlack: RGBColor(argb: 0xFF686868),
        brightRed: RGBColor(argb: 0xFFF07178),
        brightGreen: RGBColor(argb: 0xFFAAD94C),
        brightYellow: RGBColor(argb: 0xFFFFB454),
        brightBlue: RGBColor(argb: 0xFF59C2FF),
        brightMagenta: RGBColor(argb: 0xFFD2A6FF),
        brightCyan: RGBColor(argb: 0xFF95E6CB),
        brightWhite: RGBColor(argb: 0xFFFFFFFF)
    )

    static let nightOwl = ColorThemeData(
        id: "iterm2-night-owl",
        name: "Night Owl",
        isDark: true,
        foreground: RGBColor(argb: 0xFFD6DEEB),
        background: RGBColor(argb: 0xFF011627),
        cursor: RGBColor(argb: 0xFF7E57C2),
        selection: RGBColor(argb: 0xFF5F7E97),
        black: RGBColor(argb: 0xFF011627),
        red: RGBColor(argb: 0xFFEF5350),
        green: RGBColor(argb: 0xFF22DA6E),
        yellow: RGBColor(argb: 0xFFADDB67),
        blue: RGBColor(argb: 0xFF82AAFF),
        magenta: RGBColor(argb: 0xFFC792EA),
        cyan: RGBColor(argb: 0xFF21C7A8),
        white: RGBColor(argb: 0xFFFFFFFF),
        brightBlack: RGBColor(argb: 0xFF575656),
        brightRed: RGBColor(argb: 0xFFEF5350),
        brightGreen: RGBColor(argb: 0xFF22DA6E),
        brightYellow: RGBColor(argb: 0xFFFFEB95),
        brightBlue: RGBColor(argb: 0xFF82AAFF),
        brightMagenta: RGBColor(argb: 0xFFC792EA),
        brightCyan: RGBColor(argb: 0xFF7FDBCA),
        brightWhite: RGBColor(argb: 0xFFFFFFFF)
    )

    static let githubDarkDefault = ColorThemeData(
        id: "iterm2-github-dark-default",
        name: "GitHub Dark Default",
        isDark: true,
        foreground: RGBColor(argb: 0xFFE6EDF3),
        background: RGBColor(argb: 0xFF0D1117),
        cursor: RGBColor(argb: 0xFF2F81F7),
        selection: RGBColor(argb: 0xFFE6EDF3),
        black: RGBColor(argb: 0xFF484F58),
        red: RGBColor(argb: 0xFFFF7B72),
        green: RGBColor(argb: 0xFF3FB950),
        yellow: RGBColor(argb: 0xFFD29922),
        blue: RGBColor(argb: 0xFF58A6FF),
        magenta: RGBColor(argb: 0xFFBC8CFF),
        cyan: RGBColor(argb: 0xFF39C5CF),
        white: RGBColor(argb: 0xFFB1BAC4),
        brightBlack: RGBColor(argb: 0xFF6E7681),
        brightRed: RGBColor(argb: 0xFFFFA198),
        brightGreen: RGBColor(argb: 0xFF56D364),
        brightYellow: RGBColor(argb: 0xFFE3B341),
        brightBlue: RGBColor(argb: 0xFF79C0FF),
        brightMagenta: RGBColor(argb: 0xFFD2A8FF),
        brightCyan: RGBColor(argb: 0xFF56D4DD),
        brightWhite: RGBColor(argb: 0xFFFFFFFF)
    )

    static let githubLightDefault = ColorThemeData(
        id: "iterm2-github-light-default",
        name: "GitHub Light Default",
        isDark: false,
        foreground: RGBColor(argb: 0xFF1F2328),
        background: RGBColor(argb: 0xFFFFFFFF),
        cursor: RGBColor(argb: 0xFF0969DA),
        selection: RGBColor(argb: 0xFF1F2328),
        black: RGBColor(argb: 0xFF24292F),
        red: RGBColor(argb: 0xFFCF222E),
        green: RGBColor(argb: 0xFF116329),
        yellow: RGBColor(argb: 0xFF4D2D00),
        blue: RGBColor(argb: 0xFF0969DA),
        magenta: RGBColor(argb: 0xFF8250DF),
        cyan: RGBColor(argb: 0xFF1B7C83),
        white: RGBColor(argb: 0xFF6E7781),
        brightBlack: RGBColor(argb: 0xFF57606A),
        brightRed: RGBColor(argb: 0xFFA40E26),
        brightGreen: RGBColor(argb: 0xFF1A7F37),
        brightYellow: RGBColor(argb: 0xFF633C01),
        brightBlue: RGBColor(argb: 0xFF218BFF),
        brightMagenta: RGBColor(argb: 0xFFA475F9),
        brightCyan: RGBColor(argb: 0xFF3192AA),
        brightWhite: RGBColor(argb: 0xFF8C959F)
    )

    static let catppuccinLatte = ColorThemeData(
        id: "iterm2-catppuccin-latte",
        name: "Catppuccin Latte",
        isDark: false,
        foreground: RGBColor(argb: 0xFF4C4F69),
        background: RGBColor(argb: 0xFFEFF1F5),
        cursor: RGBColor(argb: 0xFFDC8A78),
        selection: RGBColor(argb: 0xFFACB0BE),
        black: RGBColor(argb: 0xFF5C5F77),
        red: RGBColor(argb: 0xFFD20F39),
        green: RGBColor(argb: 0xFF40A02B),
        yellow: RGBColor(argb: 0xFFDF8E1D),
        blue: RGBColor(argb: 0xFF1E66F5),
        magenta: RGBColor(argb: 0xFFEA76CB),
        cyan: RGBColor(argb: 0xFF179299),
        white: RGBColor(argb: 0xFFACB0BE),
        brightBlack: RGBColor(argb: 0xFF6C6F85),
        brightRed: RGBColor(argb: 0xFFDE293E),
        brightGreen: RGBColor(argb: 0xFF49AF3D),
        brightYellow: RGBColor(argb: 0xFFEEA02D),
        brightBlue: RGBColor(argb: 0xFF456EFF),
        brightMagenta: RGBColor(argb: 0xFFFE85D8),
        brightCyan: RGBColor(argb: 0xFF2D9FA8),
        brightWhite: RGBColor(argb: 0xFFBCC0CC)
    )

    static let tokyoNightDay = ColorThemeData(
        id: "iterm2-tokyonight-day",
        name: "TokyoNight Day",
        isDark: false,
        foreground: RGBColor(argb: 0xFF3760BF),
        background: RGBColor(argb: 0xFFE1E2E7),
        cursor: RGBColor(argb: 0xFF3760BF),
        selection: RGBColor(argb: 0xFF99A7DF),
        black: RGBColor(argb: 0xFFE9E9ED),
        red: RGBColor(argb: 0xFFF52A65),
        green: RGBColor(argb: 0xFF587539),
        yellow: RGBColor(argb: 0xFF8C6C3E),
        blue: RGBColor(argb: 0xFF2E7DE9),
        magenta: RGBColor(argb: 0xFF9854F1),
        cyan: RGBColor(argb: 0xFF007197),
        white: RGBColor(argb: 0xFF6172B0),
        brightBlack: RGBColor(argb: 0xFFA1A6C5),
        brightRed: RGBColor(argb: 0xFFF52A65),
        brightGreen: RGBColor(argb: 0xFF587539),
        brightYellow: RGBColor(argb: 0xFF8C6C3E),
        brightBlue: RGBColor(argb: 0xFF2E7DE9),
        brightMagenta: RGBColor(argb: 0xFF9854F1),
        brightCyan: RGBColor(argb: 0xFF007197),
        brightWhite: RGBColor(argb: 0xFF3760BF)
    )

    static let gruvboxLight = ColorThemeData(
        id: "iterm2-gruvbox-light",
        name: "Gruvbox Light",
        isDark: false,
        foreground: RGBColor(argb: 0xFF3C3836),
        background: RGBColor(argb: 0xFFFBF1C7),
        cursor: RGBColor(argb: 0xFF3C3836),
        selection: RGBColor(argb: 0xFF3C3836),
        black: RGBColor(argb: 0xFFFBF1C7),
        red: RGBColor(argb: 0xFFCC241D),
        green: RGBColor(argb: 0xFF98971A),
        yellow: RGBColor(argb: 0xFFD79921),
        blue: RGBColor(argb: 0xFF458588),
        magenta: RGBColor(argb: 0xFFB16286),
        cyan: RGBColor(argb: 0xFF689D6A),
        white: RGBColor(argb: 0xFF7C6F64),
        brightBlack: RGBColor(argb: 0xFF928374),
        brightRed: RGBColor(argb: 0xFF9D0006),
        brightGreen: RGBColor(argb: 0xFF79740E),
        brightYellow: RGBColor(argb: 0xFFB57614),
        brightBlue: RGBColor(argb: 0xFF076678),
        brightMagenta: RGBColor(argb: 0xFF8F3F71),
        brightCyan: RGBColor(argb: 0xFF427B58),
        brightWhite: RGBColor(argb: 0xFF3C3836)
    )

    static let solarizedLight = ColorThemeData(
        id: "iterm2-iterm2-solarized-light",
        name: "iTerm2 Solarized Light",
        isDark: false,
        foreground: RGBColor(argb: 0xFF657B83),
        background: RGBColor(argb: 0xFFFDF6E3),
        cursor: RGBColor(argb: 0xFF657B83),
        selection: RGBColor(argb: 0xFFEEE8D5),
        black: RGBColor(argb: 0xFF073642),
        red: RGBColor(argb: 0xFFDC322F),
        green: RGBColor(argb: 0xFF859900),
        yellow: RGBColor(argb: 0xFFB58900),
        blue: RGBColor(argb: 0xFF268BD2),
        magenta: RGBColor(argb: 0xFFD33682),
        cyan: RGBColor(argb: 0xFF2AA198),
        white: RGBColor(argb: 0xFFEEE8D5),
        brightBlack: RGBColor(argb: 0xFF002B36),
        brightRed: RGBColor(argb: 0xFFCB4B16),
        brightGreen: RGBColor(argb: 0xFF586E75),
        brightYellow: RGBColor(argb: 0xFF657B83),
        brightBlue: RGBColor(argb: 0xFF839496),
        brightMagenta: RGBColor(argb: 0xFF6C71C4),
        brightCyan: RGBColor(argb: 0xFF93A1A1),
        brightWhite: RGBColor(argb: 0xFFFDF6E3)
    )

    static let nordLight = ColorThemeData(
        id: "iterm2-nord-light",
        name: "Nord Light",
        isDark: false,
        foreground: RGBColor(argb: 0xFF414858),
        background: RGBColor(argb: 0xFFE5E9F0),
        cursor: RGBColor(argb: 0xFF88C0D0),
        selection: RGBColor(argb: 0xFFD8DEE9),
        black: RGBColor(argb: 0xFF3B4252),
        red: RGBColor(argb: 0xFFBF616A),
        green: RGBColor(argb: 0xFFA3BE8C),
        yellow: RGBColor(argb: 0xFFEBCB8B),
        blue: RGBColor(argb: 0xFF81A1C1),
        magenta: RGBColor(argb: 0xFFB48EAD),
        cyan: RGBColor(argb: 0xFF88C0D0),
        white: RGBColor(argb: 0xFFD8DEE9),
        brightBlack: RGBColor(argb: 0xFF4C566A),
        brightRed: RGBColor(argb: 0xFFBF616A),
        brightGreen: RGBColor(argb: 0xFFA3BE8C),
        brightYellow: RGBColor(argb: 0xFFEBCB8B),
        brightBlue: RGBColor(argb: 0xFF81A1C1),
        brightMagenta: RGBColor(argb: 0xFFB48EAD),
        brightCyan: RGBColor(argb: 0xFF8FBCBB),
        brightWhite: RGBColor(argb: 0xFFECEFF4)
    )

    static let atomOneLight = ColorThemeData(
        id: "iterm2-atom-one-light",
        name: "Atom One Light",
        isDark: false,
        foreground: RGBColor(argb: 0xFF2A2C33),
        background: RGBColor(argb: 0xFFF9F9F9),
        cursor: RGBColor(argb: 0xFFBBBBBB),
        selection: RGBColor(argb: 0xFFEDEDED),
        black: RGBColor(argb: 0xFF000000),
        red: RGBColor(argb: 0xFFDE3E35),
        green: RGBColor(argb: 0xFF3F953A),
        yellow: RGBColor(argb: 0xFFD2B67C),
        blue: RGBColor(argb: 0xFF2F5AF3),
        magenta: RGBColor(argb: 0xFF950095),
        cyan: RGBColor(argb: 0xFF3F953A),
        white: RGBColor(argb: 0xFFBBBBBB),
        brightBlack: RGBColor(argb: 0xFF000000),
        brightRed: RGBColor(argb: 0xFFDE3E35),
        brightGreen: RGBColor(argb: 0xFF3F953A),
        brightYellow: RGBColor(argb: 0xFFD2B67C),
        brightBlue: RGBColor(argb: 0xFF2F5AF3),
        brightMagenta: RGBColor(argb: 0xFFA00095),
        brightCyan: RGBColor(argb: 0xFF3F953A),
        brightWhite: RGBColor(argb: 0xFFFFFFFF)
    )

    static let ayuLight = ColorThemeData(
        id: "iterm2-ayu-light",
        name: "Ayu Light",
        isDark: false,
        foreground: RGBColor(argb: 0xFF5C6166),
        background: RGBColor(argb: 0xFFF8F9FA),
        cursor: RGBColor(argb: 0xFFFFAA33),
        selection: RGBColor(argb: 0xFF035BD6),
        black: RGBColor(argb: 0xFF000000),
        red: RGBColor(argb: 0xFFEA6C6D),
        green: RGBColor(argb: 0xFF6CBF43),
        yellow: RGBColor(argb: 0xFFECA944),
        blue: RGBColor(argb: 0xFF3199E1),
        magenta: RGBColor(argb: 0xFF9E75C7),
        cyan: RGBColor(argb: 0xFF46BA94),
        white: RGBColor(argb: 0xFFBABABA),
        brightBlack: RGBColor(argb: 0xFF686868),
        brightRed: RGBColor(argb: 0xFFF07171),
        brightGreen: RGBColor(argb: 0xFF86B300),
        brightYellow: RGBColor(argb: 0xFFF2AE49),
        brightBlue: RGBColor(argb: 0xFF399EE6),
        brightMagenta: RGBColor(argb: 0xFFA37ACC),
        brightCyan: RGBColor(argb: 0xFF4CBF99),
        brightWhite: RGBColor(argb: 0xFFD1D1D1)
    )
}
