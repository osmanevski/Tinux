// Tinux: session record from `oturum --json` and the sidebar row model.
import AppKit
import SwiftUI

/// `oturum --json --ghostty` çıktısındaki bir kayıt: tmux oturumu ya da tmux dışı Ghostty bölmesi.
struct Oturum: Decodable, Hashable {
    let kind: String            // "tmux" | "pane"
    let id: String
    let name: String
    let target: String
    let members: [String]
    let attachedMembers: [String]?
    let attached: Int
    let tool: String            // claude | codex | agy | shell | <komut>
    let state: String           // busy | waiting | idle | running
    let model: String?
    let ctx: Int?
    let project: String?
    let cwd: String?
    let title: String?
    let prompt: String?
    let activity: Int
    let created: Int
    let tty: String?
    let pid: Int?
    /// Claude'un son tur sınırı (mesaj gönderildi ya da yanıt bitti); bağlanmayla değişmez.
    /// Eski `oturum` sürümlerinde yok.
    var input: Int? = nil
    /// Claude oturumunun alt ajanları (yalnız üst veri). Eski `oturum` sürümlerinde yok.
    var agents: [Ajan]? = nil

    var tmuxMu: Bool { kind == "tmux" }
}

/// Bir alt ajan: `oturum --json` → agents[]. Transkript içeriği yok; ad, durum, zaman.
struct Ajan: Decodable, Hashable, Identifiable {
    let id: String
    let parent: String?
    let desc: String
    let type: String
    let state: String           // running | done
    let background: Bool?
    let started: Int
    let ended: Int?

    var calisiyor: Bool { state == "running" }
}

/// Ağaçta bir ajan satırı: derinlikle.
struct AjanDugumu: Identifiable, Hashable {
    let ajan: Ajan
    let derinlik: Int
    var id: String { ajan.id }
}

struct Rapor: Decodable {
    let host: String
    let now: Int
    let tmux: String
    let sessions: [Oturum]
}

/// A machine's stable id (settings `id`; this Mac: `thisMac.id`, else the host name). Display
/// name, colour and icon come from the settings file (TinuxAyar).
struct MakineAdi: Hashable, Sendable, RawRepresentable {
    let rawValue: String
    init(rawValue: String) { self.rawValue = rawValue }
    init(_ s: String) { rawValue = s }

    @MainActor private var ayar: MakineAyari? { TinuxAyar.ortak.makine(rawValue) }
    @MainActor var yerelMi: Bool { rawValue == TinuxAyar.ortak.buMacId }

    /// Display name.
    @MainActor var gorunenAd: String {
        if yerelMi { return TinuxAyar.ortak.buMacAdi }
        return ayar?.name ?? rawValue
    }

    @MainActor var renkMetni: String? { yerelMi ? TinuxAyar.ortak.dosya.thisMac?.color : ayar?.color }

    /// Dot / label colour.
    @MainActor var ton: Color {
        if let c = NSColor(tinuxHexMetni: renkMetni) { return Color(nsColor: c) }
        return yerelMi ? Color(red: 0.27, green: 0.36, blue: 0.78) : Self.varsayilanTon(rawValue)
    }
    @MainActor var nsTon: NSColor { NSColor(ton) }

    /// Optional row tint (settings `rowTint`); nil = no tint.
    @MainActor var satirZemini: NSColor? {
        NSColor(tinuxHexMetni: yerelMi ? TinuxAyar.ortak.dosya.thisMac?.rowTint : ayar?.rowTint)
    }

    @MainActor var simge: String {
        (yerelMi ? TinuxAyar.ortak.dosya.thisMac?.icon : ayar?.icon) ?? (yerelMi ? "laptopcomputer" : "desktopcomputer")
    }

    /// Stable colour from the id when none is set.
    static func varsayilanTon(_ id: String) -> Color {
        let renkler: [UInt32] = [0xa3545c, 0x4f9d74, 0xb08a3e, 0x8a63c2, 0x3f8fae, 0xb3607f]
        let h = id.unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) &+ $1.value }
        return Color(tinuxHex: renkler[Int(h % UInt32(renkler.count))])
    }
}

struct Satir: Identifiable, Hashable {
    let makine: MakineAdi
    let yerel: Bool
    let o: Oturum
    /// Makineye son yoklamada ulaşılamadı: son bilinen hâl, soluk gösterilir.
    var bayat = false

    /// Listeden düşmüş olsa da izleme bölmesi açık olan ajanlar yerinde kalır.
    var ajanlar: [Ajan] {
        let l = o.agents ?? []
        let ek = AjanIzleme.tutulan(makine, o.id).filter { a in !l.contains { $0.id == a.id } }
        return ek.isEmpty ? l : l + ek
    }
    var calisanAjan: Int { ajanlar.filter(\.calisiyor).count }

    /// Alt ajan ağacı, derinlik öncelikli (çocuklar ebeveynin hemen altında, başlama sırasıyla).
    var ajanAgaci: [AjanDugumu] {
        let l = ajanlar
        let kimlikler = Set(l.map(\.id))
        var cocuk: [String: [Ajan]] = [:]
        var kokler: [Ajan] = []
        for a in l {
            if let p = a.parent, kimlikler.contains(p) { cocuk[p, default: []].append(a) } else { kokler.append(a) }
        }
        var sonuc: [AjanDugumu] = []
        func gez(_ a: Ajan, _ d: Int) {
            sonuc.append(AjanDugumu(ajan: a, derinlik: d))
            for c in (cocuk[a.id] ?? []).sorted(by: { $0.started < $1.started }) where d < 6 { gez(c, d + 1) }
        }
        for k in kokler.sorted(by: { $0.started < $1.started }) { gez(k, 0) }
        return sonuc
    }
    /// Sıralama zamanı (bu Mac'in saatiyle): son mesaj/girdi; bağlanmak, odaklamak sırayı değiştirmez.
    var sira = 0
    var id: String { makine.rawValue + "|" + o.id }

    var bekliyor: Bool { o.state == "waiting" }

    /// Tıklanınca/sürüklenince bağlanabilir mi (tmux) ya da odaklanabilir mi (yerel bölme)?
    var baglanabilir: Bool { o.tmuxMu }
    var odaklanabilir: Bool { !o.tmuxMu && yerel }

    var aracAdi: String {
        switch o.tool {
        case "shell": return String(localized: "shell")
        default: return o.tool
        }
    }
    var aracSimgesi: String {
        switch o.tool {
        case "claude": return "sparkle"
        case "codex": return "chevron.left.forwardslash.chevron.right"
        case "agy": return "diamond"
        case "shell": return "terminal"
        default: return "gearshape"
        }
    }
    var durumAdi: String {
        switch o.state {
        case "busy", "running": return String(localized: "working")
        case "waiting": return String(localized: "waiting for you")
        default: return String(localized: "idle")
        }
    }
    var proje: String {
        let p = o.project ?? ""
        return p.isEmpty ? (o.cwd ?? "") : p
    }
    /// Kenar çubuğunda satır başlığı: son istem, yoksa başlık, yoksa proje.
    var baslik: String {
        let o = ozet
        return o.isEmpty ? (proje.isEmpty ? o_ad : proje) : o
    }
    private var o_ad: String { o.name }

    @MainActor func eslesir(_ q: String) -> Bool {
        if q.isEmpty { return true }
        let m = [makine.rawValue, makine.gorunenAd, o.tool, aracAdi, proje, o.cwd ?? "", o.prompt ?? "", o.title ?? "",
                 o.model ?? "", o.name, durumAdi].joined(separator: " ").lowercased()
        return q.lowercased().split(separator: " ").allSatisfy { m.contains($0) }
    }

    var ozet: String {
        if let p = o.prompt, !p.isEmpty { return yolKisalt(p) }
        if let t = o.title, !t.isEmpty { return yolKisalt(t) }
        return ""
    }
}

/// Metin yalnız dosya yollarından ibaretse (bırakılan dosya mesaj olarak gitmiş) dosya adları:
/// "📎 Ekran Resmi 2026-12-06 16.07.06.png". Değilse metnin kendisi.
func yolKisalt(_ s: String) -> String {
    let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
    guard t.hasPrefix("/") || t.hasPrefix("~/") else { return s }
    var parcalar: [String] = []
    var cari = ""
    var kacis = false
    for ch in t {
        if kacis { cari.append(ch); kacis = false; continue }
        if ch == "\\" { kacis = true; continue }
        if ch == " " {
            if !cari.isEmpty { parcalar.append(cari); cari = "" }
            continue
        }
        cari.append(ch)
    }
    if !cari.isEmpty { parcalar.append(cari) }
    guard !parcalar.isEmpty,
          parcalar.allSatisfy({ ($0.hasPrefix("/") || $0.hasPrefix("~/")) && $0.dropFirst().contains("/") })
    else { return s }
    return "📎 " + parcalar.map { ($0 as NSString).lastPathComponent }.joined(separator: ", ")
}

func yas(_ saniye: Int) -> String {
    let s = max(0, saniye)
    if s < 60 { return String(localized: "now", comment: "age: under a minute") }
    let dk = s / 60
    if dk < 60 { return String(localized: "\(dk)m", comment: "age in minutes") }
    let sa = dk / 60
    if sa < 48 { return String(localized: "\(sa)h", comment: "age in hours") }
    return String(localized: "\(sa / 24)d", comment: "age in days")
}

/// Süre: "40sn", "12dk", "3sa".
func sureMetni(_ saniye: Int) -> String {
    let s = max(0, saniye)
    if s < 60 { return String(localized: "\(s)s", comment: "duration in seconds") }
    return yas(s)
}

/// POSIX tek tırnak: 'a'\''b'
func sq(_ s: String) -> String {
    "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
}
