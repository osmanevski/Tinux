// Tinux iOS: oturum modeli. Mac'teki macos/Sources/Features/Tinux/TinuxModel.swift'ten taşındı
// (oturum --json kaydı, satır modeli, alt ajan ağacı); AppKit'e bağlı parçalar çıkarıldı.
import Foundation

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
    var input: Int? = nil
    /// Claude oturumunun alt ajanları (yalnız üst veri).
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

/// Satırın makinesi: kimlik, görünen ad, renk.
struct MakineEtiketi: Hashable {
    let id: String
    let ad: String
    let ton: MakineTonu
}

struct Satir: Identifiable, Hashable {
    let makine: MakineEtiketi
    let o: Oturum
    /// Makineye son yoklamada ulaşılamadı: son bilinen hâl, soluk gösterilir.
    var bayat = false
    /// Sıralama zamanı (bu cihazın saatiyle): son mesaj/girdi.
    var sira = 0
    var id: String { makine.id + "|" + o.id }

    var ajanlar: [Ajan] { o.agents ?? [] }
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

    var bekliyor: Bool { o.state == "waiting" }
    /// Telefondan bağlanılabilir mi (tmux oturumu)? Ghostty bölmeleri yalnız Mac'te açılır.
    var baglanabilir: Bool { o.tmuxMu }

    var aracAdi: String { o.tool == "shell" ? String(localized: "shell") : o.tool }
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
    /// Satır başlığı: son istem, yoksa başlık, yoksa proje, yoksa oturum adı.
    var baslik: String {
        let z = ozet
        return z.isEmpty ? (proje.isEmpty ? o.name : proje) : z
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
    if s < 60 { return String(localized: "now") }
    let dk = s / 60
    if dk < 60 { return String(localized: "\(dk)m", comment: "minutes, short") }
    let sa = dk / 60
    if sa < 48 { return String(localized: "\(sa)h", comment: "hours, short") }
    return String(localized: "\(sa / 24)d", comment: "days, short")
}

/// Süre: "40s", "12m", "3h".
func sureMetni(_ saniye: Int) -> String {
    let s = max(0, saniye)
    if s < 60 { return String(localized: "\(s)s", comment: "seconds, short") }
    return yas(s)
}

/// POSIX tek tırnak: 'a'\''b'
func sq(_ s: String) -> String {
    "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
}
