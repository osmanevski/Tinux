// Tinux iOS: renkler Mac kenar çubuğuyla aynı aile (TinuxTema.swift: lacivert zemin). Her makinenin
// satırları ve terminal zemini makinenin renginden türetilir (QR'daki `c`, yoksa sıradan biri).
import SwiftUI
import UIKit

extension UIColor {
    convenience init(tinuxHex hex: UInt32, alfa: CGFloat = 1) {
        self.init(red: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
                  blue: CGFloat(hex & 0xff) / 255, alpha: alfa)
    }
}

extension Color {
    init(tinuxHex hex: UInt32) { self.init(uiColor: UIColor(tinuxHex: hex)) }
}

enum Tema {
    static let zemin = Color(tinuxHex: 0x050719)
    static let kenar = Color(tinuxHex: 0x080b21)
    static let parca = Color(tinuxHex: 0x0e142b)
    static let secim = Color(tinuxHex: 0x273d4c)
    static let metin = Color(tinuxHex: 0xe0e0e0)
    static let soluk = Color(tinuxHex: 0xe0e0e0).opacity(0.55)
    static let cizgi = Color.white.opacity(0.07)
    static let turuncu = Color(tinuxHex: 0xe8a04a)
    static let kirmizi = Color(tinuxHex: 0xdf6c5a)
    static let mavi = Color(tinuxHex: 0x67b5ed)

    static let terminalMetin = UIColor(tinuxHex: 0xe0e0e0)

    /// Rengi olmayan makinelere sırayla verilen renkler.
    static let makineRenkleri: [UInt32] = [0xA3545C, 0x4A5CC7, 0x3E9A7A, 0xB8863B, 0x8A5CC2, 0x3D8FB0]
}

/// Bir makinenin tonları: nokta/etiket, satır zemini, basılı satır, terminal zemini.
struct MakineTonu: Hashable {
    let hex: UInt32

    init(hex: UInt32) { self.hex = hex }

    /// "#RRGGBB" (yoksa ya da bozuksa `sira`ya göre paletten).
    init(_ metin: String?, sira: Int) {
        if let m = metin, m.hasPrefix("#"), m.count == 7, let v = UInt32(m.dropFirst(), radix: 16) {
            hex = v
        } else {
            hex = Tema.makineRenkleri[abs(sira) % Tema.makineRenkleri.count]
        }
    }

    /// Koyu bir tabana `oran` kadar makine rengi karıştır.
    private func karisim(_ taban: UInt32, _ oran: Double) -> UInt32 {
        func k(_ kaydir: UInt32) -> UInt32 {
            let a = Double((taban >> kaydir) & 0xff), b = Double((hex >> kaydir) & 0xff)
            return UInt32((a + (b - a) * oran).rounded()) & 0xff
        }
        return (k(16) << 16) | (k(8) << 8) | k(0)
    }

    var ton: Color { Color(tinuxHex: hex) }
    var zemin: Color { Color(tinuxHex: karisim(0x0a0c1c, 0.13)) }
    var uzerinde: Color { Color(tinuxHex: karisim(0x0a0c1c, 0.24)) }
    var secim: Color { Color(tinuxHex: karisim(0x0a0c1c, 0.32)) }
    var terminalZeminHex: UInt32 { karisim(0x111216, 0.07) }
    var terminalZemin: UIColor { UIColor(tinuxHex: terminalZeminHex) }
    var tusZemini: UIColor { UIColor(tinuxHex: karisim(0x1a1b22, 0.18)) }
}
