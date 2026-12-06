// Tinux: colours and name.
import AppKit
import SwiftUI

enum Marka {
    static var ad: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String) ?? TinuxAd.ad
    }
}

extension NSColor {
    convenience init(tinuxHex hex: UInt32, alfa: CGFloat = 1) {
        self.init(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
                  blue: CGFloat(hex & 0xff) / 255, alpha: alfa)
    }
}

extension SwiftUI.Color {
    init(tinuxHex hex: UInt32) { self.init(nsColor: NSColor(tinuxHex: hex)) }
}

/// Navy theme. Sidebar, selection, "waiting" and "busy" colours can be overridden in the
/// settings file (`appearance`).
@MainActor
enum Tema {
    private static var g: GorunumAyari? { TinuxAyar.ortak.dosya.appearance }
    private static func renk(_ s: String?, _ v: UInt32) -> SwiftUI.Color {
        SwiftUI.Color(nsColor: NSColor(tinuxHexMetni: s) ?? NSColor(tinuxHex: v))
    }

    static let zemin = SwiftUI.Color(tinuxHex: 0x050719)
    static let kenarHex: UInt32 = 0x080b21
    static var kenar: SwiftUI.Color { renk(g?.sidebar, kenarHex) }
    static let parca = SwiftUI.Color(tinuxHex: 0x0e142b)
    static var secim: SwiftUI.Color { renk(g?.selection, 0x273d4c) }
    static let metin = SwiftUI.Color(tinuxHex: 0xe0e0e0)
    static let soluk = SwiftUI.Color(tinuxHex: 0xe0e0e0).opacity(0.55)
    static let cizgi = SwiftUI.Color.white.opacity(0.07)
    static var turuncu: SwiftUI.Color { renk(g?.waiting, 0xe8a04a) }
    static let kirmizi = SwiftUI.Color(tinuxHex: 0xdf6c5a)
    static var mavi: SwiftUI.Color { renk(g?.busy, 0x67b5ed) }

    /// A lighter step of a (dark) row tint: mixed toward white.
    static func acik(_ c: NSColor, _ t: CGFloat) -> NSColor {
        c.usingColorSpace(.sRGB)?.blended(withFraction: t, of: .white) ?? c
    }
}
