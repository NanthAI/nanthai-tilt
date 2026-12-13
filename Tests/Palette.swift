import SwiftUI

func paletteChecks() {
    for scheme in [ColorScheme.light, .dark] {
        var environment = EnvironmentValues()
        environment.colorScheme = scheme
        func rgb(_ color: Color) -> [Double] {
            let c = color.resolve(in: environment)
            return [c.red, c.green, c.blue].map(Double.init)
        }
        // AppKit's adaptive colour conversion can introduce sub-channel rounding.
        func bytes(_ color: Color) -> [Int] {
            rgb(color).map { Int(($0 * 255).rounded()) }
        }
        func luminance(_ color: Color) -> Double {
            let linear = rgb(color).map { v in
                v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
            }
            return linear[0] * 0.2126 + linear[1] * 0.7152 + linear[2] * 0.0722
        }
        func contrast(_ a: Color, _ b: Color) -> Double {
            let x = luminance(a)
            let y = luminance(b)
            return (max(x, y) + 0.05) / (min(x, y) + 0.05)
        }
        if scheme == .dark {
            for (color, expected) in [
                (TiltInk.canvas, [8, 11, 16]), (TiltInk.deck, [13, 17, 24]),
                (TiltInk.surface, [17, 22, 32]), (TiltInk.raised, [23, 30, 43]),
            ] {
                expect(
                    bytes(color) == expected, "Studio dark surface \(expected)")
            }
            expect(
                bytes(TiltInk.base) == bytes(TiltInk.canvas) && bytes(TiltInk.panel) == bytes(TiltInk.surface),
                "shared session and onboarding colours")
        }
        let target = scheme == .light ? [255, 107, 61] : [255, 122, 89]
        expect(bytes(TiltInk.action) == target, "primary fill in \(scheme)")
        expect(contrast(TiltInk.night, TiltInk.action) >= 4.5, "action label in \(scheme)")
        for background in scheme == .dark
            ? [TiltInk.canvas, TiltInk.surface, TiltInk.deck, TiltInk.raised]
            : [TiltInk.canvas, TiltInk.surface]
        {
            for foreground in [TiltInk.link, TiltInk.text, TiltInk.note, TiltInk.caution] {
                expect(contrast(foreground, background) >= 4.5, "small text \(foreground) in \(scheme)")
            }
        }
    }
    print("PASS · light and dark primary colours and text contrast")
}
