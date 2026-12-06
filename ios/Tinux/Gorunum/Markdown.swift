// Tinux iOS: okuma görünümü için küçük Markdown çözücüsü (bloklar) ve çizimi. Satır içi biçim
// (kalın, eğik, `kod`, bağlantı) Foundation'ın AttributedString(markdown:) çözücüsüne kalır;
// burada yalnız bloklar: başlık, paragraf, liste, kod bloğu, tablo, alıntı, çizgi.
import SwiftUI
import UIKit

enum MdBlok: Hashable {
    case paragraf(AttributedString)
    case baslik(Int, AttributedString)
    case liste([MdMadde])
    case kod(String, String)                 // dil, metin
    case tablo([AttributedString], [[AttributedString]])
    case alinti(AttributedString)
    case cizgi
}

struct MdMadde: Hashable {
    let isaret: String
    let girinti: Int
    let metin: AttributedString
}

enum Markdown {
    static func satirIci(_ s: String) -> AttributedString {
        let o = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace,
                                                        failurePolicy: .returnPartiallyParsedIfPossible)
        return (try? AttributedString(markdown: s, options: o)) ?? AttributedString(s)
    }

    private static let maddeRE = try! NSRegularExpression(pattern: #"^(\s*)([-*+]|\d{1,3}[.)])\s+(.*)$"#)
    private static let baslikRE = try! NSRegularExpression(pattern: #"^(#{1,6})\s+(.*)$"#)

    private static func eslesme(_ re: NSRegularExpression, _ s: String) -> [String]? {
        let ns = s as NSString
        guard let m = re.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return (1..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) }
    }

    private static func tabloSatiri(_ s: String) -> [String] {
        var t = s.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("|") { t.removeFirst() }
        if t.hasSuffix("|") { t.removeLast() }
        // `\|` hücre içinde kalır.
        var hucreler: [String] = []
        var cari = ""
        var kacis = false
        for ch in t {
            if kacis { cari.append(ch); kacis = false; continue }
            if ch == "\\" { kacis = true; cari.append(ch); continue }
            if ch == "|" { hucreler.append(cari.trimmingCharacters(in: .whitespaces)); cari = ""; continue }
            cari.append(ch)
        }
        hucreler.append(cari.trimmingCharacters(in: .whitespaces))
        return hucreler
    }

    private static func ayracMi(_ s: String) -> Bool {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard t.contains("-"), t.contains("|") || t.hasPrefix("-") || t.hasPrefix(":") else { return false }
        return t.allSatisfy { "|-: ".contains($0) }
    }

    static func coz(_ metin: String) -> [MdBlok] {
        let satirlar = metin.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var bloklar: [MdBlok] = []
        var paragraf: [String] = []
        var maddeler: [MdMadde] = []
        var i = 0

        func paragrafBitir() {
            guard !paragraf.isEmpty else { return }
            bloklar.append(.paragraf(satirIci(paragraf.joined(separator: "\n"))))
            paragraf = []
        }
        func listeBitir() {
            guard !maddeler.isEmpty else { return }
            bloklar.append(.liste(maddeler))
            maddeler = []
        }

        while i < satirlar.count {
            let s = satirlar[i]
            let t = s.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("```") || t.hasPrefix("~~~") {
                paragrafBitir(); listeBitir()
                let cit = String(t.prefix(3))
                let dil = String(t.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var kod: [String] = []
                i += 1
                while i < satirlar.count, !satirlar[i].trimmingCharacters(in: .whitespaces).hasPrefix(cit) {
                    kod.append(satirlar[i])
                    i += 1
                }
                bloklar.append(.kod(dil, kod.joined(separator: "\n")))
                i += 1
                continue
            }
            if t.isEmpty {
                paragrafBitir(); listeBitir()
                i += 1
                continue
            }
            if t.contains("|"), i + 1 < satirlar.count, ayracMi(satirlar[i + 1]) {
                paragrafBitir(); listeBitir()
                let bas = tabloSatiri(t).map(satirIci)
                var govde: [[AttributedString]] = []
                i += 2
                while i < satirlar.count {
                    let u = satirlar[i].trimmingCharacters(in: .whitespaces)
                    guard !u.isEmpty, u.contains("|") else { break }
                    var h = tabloSatiri(u).map(satirIci)
                    if h.count < bas.count { h += Array(repeating: AttributedString(""), count: bas.count - h.count) }
                    govde.append(Array(h.prefix(max(bas.count, 1))))
                    i += 1
                }
                bloklar.append(.tablo(bas, govde))
                continue
            }
            if let b = eslesme(baslikRE, t) {
                paragrafBitir(); listeBitir()
                bloklar.append(.baslik(b[0].count, satirIci(b[1])))
                i += 1
                continue
            }
            if t.count >= 3, Set(t.replacingOccurrences(of: " ", with: "")).count == 1, "-*_".contains(t.first!) {
                paragrafBitir(); listeBitir()
                bloklar.append(.cizgi)
                i += 1
                continue
            }
            if t.hasPrefix(">") {
                paragrafBitir(); listeBitir()
                var a: [String] = []
                while i < satirlar.count {
                    let u = satirlar[i].trimmingCharacters(in: .whitespaces)
                    guard u.hasPrefix(">") else { break }
                    a.append(String(u.dropFirst()).trimmingCharacters(in: .whitespaces))
                    i += 1
                }
                bloklar.append(.alinti(satirIci(a.joined(separator: "\n"))))
                continue
            }
            if let m = eslesme(maddeRE, s) {
                paragrafBitir()
                let isaret = m[1].first.map { "-*+".contains($0) } == true ? "•" : m[1]
                maddeler.append(MdMadde(isaret: isaret, girinti: min(m[0].count / 2, 4), metin: satirIci(m[2])))
                i += 1
                continue
            }
            // Madde devamı (girintili satır).
            if !maddeler.isEmpty, s.hasPrefix("  ") {
                let son = maddeler.removeLast()
                var yeni = son.metin
                yeni.append(AttributedString(" "))
                yeni.append(satirIci(t))
                maddeler.append(MdMadde(isaret: son.isaret, girinti: son.girinti, metin: yeni))
                i += 1
                continue
            }
            listeBitir()
            paragraf.append(s)
            i += 1
        }
        paragrafBitir(); listeBitir()
        return bloklar
    }
}

/// Blokların çizimi.
struct MdGorunum: View {
    let bloklar: [MdBlok]
    var renk: Color = Tema.metin

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(bloklar.enumerated()), id: \.offset) { _, b in
                blok(b)
            }
        }
    }

    @ViewBuilder
    private func blok(_ b: MdBlok) -> some View {
        switch b {
        case .paragraf(let a):
            Text(a).foregroundStyle(renk).fixedSize(horizontal: false, vertical: true)
        case .baslik(let d, let a):
            Text(a).font(d <= 1 ? .title3.bold() : d == 2 ? .headline : .subheadline.bold())
                .foregroundStyle(renk).padding(.top, 2)
        case .liste(let l):
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(l.enumerated()), id: \.offset) { _, m in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(m.isaret).foregroundStyle(Tema.soluk).monospacedDigit()
                        Text(m.metin).foregroundStyle(renk).fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.leading, CGFloat(m.girinti) * 14)
                }
            }
        case .kod(_, let k):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(k).font(.system(.footnote, design: .monospaced)).foregroundStyle(renk)
                    .padding(10).fixedSize()
            }
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(0.35)))
        case .tablo(let bas, let govde):
            ScrollView(.horizontal, showsIndicators: false) {
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                    GridRow {
                        ForEach(Array(bas.enumerated()), id: \.offset) { _, h in
                            Text(h).font(.subheadline.bold()).foregroundStyle(renk)
                        }
                    }
                    Divider().gridCellUnsizedAxes(.horizontal).overlay(Tema.soluk)
                    ForEach(Array(govde.enumerated()), id: \.offset) { _, s in
                        GridRow {
                            ForEach(Array(s.enumerated()), id: \.offset) { _, h in
                                Text(h).font(.subheadline).foregroundStyle(renk)
                                    .frame(maxWidth: 260, alignment: .leading)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                }
                .padding(10)
            }
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Tema.cizgi.opacity(3)))
        case .alinti(let a):
            Text(a).foregroundStyle(Tema.soluk).padding(.leading, 10)
                .overlay(alignment: .leading) { Rectangle().fill(Tema.soluk).frame(width: 3) }
        case .cizgi:
            Divider().overlay(Tema.soluk)
        }
    }
}

// MARK: ANSI (capture-pane -e) → NSAttributedString

enum Ansi {
    static let palet: [UInt32] = [
        0x1d1f21, 0xcc6666, 0xb5bd68, 0xf0c674, 0x81a2be, 0xb294bb, 0x8abeb7, 0xc5c8c6,
        0x666666, 0xd54e53, 0xb9ca4a, 0xe7c547, 0x7aa6da, 0xc397d8, 0x70c0b1, 0xeaeaea,
    ]

    static func renk256(_ n: Int) -> UIColor {
        if n < 16 { return UIColor(tinuxHex: palet[n]) }
        if n < 232 {
            let i = n - 16
            let d: [CGFloat] = [0, 95, 135, 175, 215, 255]
            return UIColor(red: d[i / 36] / 255, green: d[(i / 6) % 6] / 255, blue: d[i % 6] / 255, alpha: 1)
        }
        let g = CGFloat(8 + (n - 232) * 10) / 255
        return UIColor(white: g, alpha: 1)
    }

    /// Bir satırı çöz (SGR dışındaki kaçışlar atlanır).
    static func satir(_ s: String, font: UIFont, kalin: UIFont, on: UIColor) -> NSAttributedString {
        let out = NSMutableAttributedString()
        var fg: UIColor? = nil
        var bg: UIColor? = nil
        var bold = false, dim = false, ters = false, alt = false
        var parca = ""

        func bosalt() {
            guard !parca.isEmpty else { return }
            var f = fg ?? on
            var b = bg
            if ters { let x = b ?? UIColor.clear; b = fg ?? on; f = x == .clear ? UIColor(tinuxHex: 0x111216) : x }
            if dim { f = f.withAlphaComponent(0.6) }
            var a: [NSAttributedString.Key: Any] = [.font: bold ? kalin : font, .foregroundColor: f]
            if let b { a[.backgroundColor] = b }
            if alt { a[.underlineStyle] = NSUnderlineStyle.single.rawValue }
            out.append(NSAttributedString(string: parca, attributes: a))
            parca = ""
        }

        let u = Array(s.unicodeScalars)
        var i = 0
        while i < u.count {
            let c = u[i]
            if c == "\u{1b}", i + 1 < u.count {
                if u[i + 1] == "[" {
                    var j = i + 2
                    var p = ""
                    while j < u.count, !(0x40...0x7e).contains(u[j].value) { p.unicodeScalars.append(u[j]); j += 1 }
                    if j < u.count, u[j] == "m" {
                        bosalt()
                        let kodlar = p.split(separator: ";", omittingEmptySubsequences: false).map { Int($0) ?? 0 }
                        var k = 0
                        let liste = kodlar.isEmpty ? [0] : kodlar
                        while k < liste.count {
                            let n = liste[k]
                            switch n {
                            case 0: fg = nil; bg = nil; bold = false; dim = false; ters = false; alt = false
                            case 1: bold = true
                            case 2: dim = true
                            case 4: alt = true
                            case 7: ters = true
                            case 22: bold = false; dim = false
                            case 24: alt = false
                            case 27: ters = false
                            case 30...37: fg = UIColor(tinuxHex: palet[n - 30])
                            case 39: fg = nil
                            case 40...47: bg = UIColor(tinuxHex: palet[n - 40])
                            case 49: bg = nil
                            case 90...97: fg = UIColor(tinuxHex: palet[n - 90 + 8])
                            case 100...107: bg = UIColor(tinuxHex: palet[n - 100 + 8])
                            case 38, 48:
                                var c: UIColor?
                                if k + 2 < liste.count, liste[k + 1] == 5 {
                                    c = renk256(min(max(liste[k + 2], 0), 255)); k += 2
                                } else if k + 4 < liste.count, liste[k + 1] == 2 {
                                    c = UIColor(red: CGFloat(liste[k + 2]) / 255, green: CGFloat(liste[k + 3]) / 255,
                                                blue: CGFloat(liste[k + 4]) / 255, alpha: 1); k += 4
                                }
                                if n == 38 { fg = c } else { bg = c }
                            default: break
                            }
                            k += 1
                        }
                    }
                    i = j + 1
                    continue
                }
                // OSC ve diğer kaçışlar: BEL ya da ST'ye kadar atla.
                if u[i + 1] == "]" {
                    var j = i + 2
                    while j < u.count, u[j] != "\u{07}", !(u[j] == "\u{1b}" && j + 1 < u.count && u[j + 1] == "\\") { j += 1 }
                    i = j + (j < u.count && u[j] == "\u{1b}" ? 2 : 1)
                    continue
                }
                i += 2
                continue
            }
            parca.unicodeScalars.append(c)
            i += 1
        }
        bosalt()
        return out
    }
}
