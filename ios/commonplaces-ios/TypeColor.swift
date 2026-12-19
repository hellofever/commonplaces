import UIKit

// Mirrors lib/colorTokens.ts. tags.color stores one of these 14 hue keys (DB CHECK, 0015).
// Pins use the 500 shade; Type pills use 700 in light mode, 300 in dark.
enum TypeColor {
    struct Shades { let s300: UInt32; let s500: UInt32; let s700: UInt32 }

    static let palette: [String: Shades] = [
        "pink":   Shades(s300: 0xe898c0, s500: 0xe05299, s700: 0xb01763),
        "red":    Shades(s300: 0xfa7c8a, s500: 0xff2139, s700: 0xbb0014),
        "amber":  Shades(s300: 0xf9ba68, s500: 0xff9000, s700: 0xa65e00),
        "yellow": Shades(s300: 0xfad97f, s500: 0xffc527, s700: 0xbf8c00),
        "green":  Shades(s300: 0xb4d6a1, s500: 0x84c062, s700: 0x528b32),
        "teal":   Shades(s300: 0x72d8c3, s500: 0x00ad89, s700: 0x007059),
        "cyan":   Shades(s300: 0x6dcdca, s500: 0x2d928f, s700: 0x1a6260),
        "blue":   Shades(s300: 0x34b6f7, s500: 0x006fa6, s700: 0x00486c),
        "purple": Shades(s300: 0x988fc4, s500: 0x5b4d9a, s700: 0x3a3067),
        "lime":    Shades(s300: 0xc7e076, s500: 0xa8c93f, s700: 0x7a9426),
        "indigo":  Shades(s300: 0x9ea6e3, s500: 0x5560d1, s700: 0x373f98),
        "magenta": Shades(s300: 0xe98bdc, s500: 0xd62ec0, s700: 0x961986),
        "brown":   Shades(s300: 0xd9a876, s500: 0xb97340, s700: 0x7d4a24),
        "slate":   Shades(s300: 0xaab7c6, s500: 0x6c7f92, s700: 0x46535f),
    ]

    /// Order new Types are given colours in, same as the web's TYPE_HUES.
    static let hueOrder = ["pink", "red", "amber", "yellow", "green", "teal", "cyan", "blue", "purple",
                           "lime", "indigo", "magenta", "brown", "slate"]

    static let fallbackPin = UIColor(hex: 0x5c6355)
    static let logoRed = UIColor(hex: 0xff2139)

    // Type pill background: 700 in light mode, 300 in dark.
    static func pill(_ hue: String?) -> UIColor {
        guard let hue, let shades = palette[hue] else { return fallbackPin }
        return UIColor { traits in
            UIColor(hex: traits.userInterfaceStyle == .dark ? shades.s300 : shades.s700)
        }
    }

    // Pin-name label text: the Type colour, darkened (light mode) or lightened (dark
    // mode) until it reaches WCAG AA 4.5:1 against the map's base colour.
    static func label(_ hue: String?) -> UIColor {
        let base = pin(hue)
        let light = accessible(base, on: mapLight, toward: .black)
        let dark = accessible(base, on: mapDark, toward: .white)
        return UIColor { $0.userInterfaceStyle == .dark ? dark : light }
    }

    // Approximate MapKit land colours in light and dark.
    private static let mapLight = UIColor(hex: 0xf5f4f0)
    private static let mapDark = UIColor(hex: 0x252527)

    private static func accessible(_ color: UIColor, on bg: UIColor, toward target: UIColor) -> UIColor {
        var c = color
        var step: CGFloat = 0
        while contrast(c, bg) < 4.5 && step < 1 {
            step += 0.05
            c = mix(color, target, step)
        }
        return c
    }

    private static func mix(_ a: UIColor, _ b: UIColor, _ t: CGFloat) -> UIColor {
        var (r1, g1, b1, r2, g2, b2, x) = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0))
        a.getRed(&r1, green: &g1, blue: &b1, alpha: &x)
        b.getRed(&r2, green: &g2, blue: &b2, alpha: &x)
        return UIColor(red: r1 + (r2 - r1) * t, green: g1 + (g2 - g1) * t, blue: b1 + (b2 - b1) * t, alpha: 1)
    }

    private static func luminance(_ c: UIColor) -> CGFloat {
        var (r, g, b, a) = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0))
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        func lin(_ v: CGFloat) -> CGFloat { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
    }

    private static func contrast(_ a: UIColor, _ b: UIColor) -> CGFloat {
        let (l1, l2) = (luminance(a), luminance(b))
        return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)
    }

    static func pin(_ hue: String?) -> UIColor {
        guard let hue, let shades = palette[hue] else { return fallbackPin }
        return UIColor(hex: shades.s500)
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xff) / 255,
            green: CGFloat((hex >> 8) & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255,
            alpha: 1
        )
    }
}
