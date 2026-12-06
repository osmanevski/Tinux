// Tinux iOS: okuma görünümünün modeli. Oturuma tmux istemcisi olarak bağlanmaz; makinede
// `okuma.py` çalışır (tek ssh kanalı, uçbirimsiz) ve Claude transkriptini ileti ileti ya da
// bölmenin metnini satır satır gönderir. Pencere boyu ve Mac'teki kaydırma değişmez.
import Foundation
import SwiftUI

/// Transkriptten bir ileti (okuma.py `ogeler`).
struct Oge: Identifiable, Equatable, Decodable {
    let id: String
    let t: String               // kullanici | metin | arac | ajan | sonuc | sinir
    var m: String?
    var n: String?
    var oz: String?
    var ay: String?
    var sn: String?
    var hata: Bool?
    var a: String?
    var tur: String?
    var g: Int?
    var o: Int?
    /// Biçimlenmiş metin (yalnız `metin` ve `kullanici`; bir kez çözülür).
    var bloklar: [MdBlok] = []

    enum CodingKeys: String, CodingKey { case id, t, m, n, oz, ay, sn, hata, a, tur, g, o }

    static func == (l: Oge, r: Oge) -> Bool {
        l.id == r.id && l.sn == r.sn && l.a == r.a && l.hata == r.hata && l.m == r.m
    }
}

private struct OkumaMesaji: Decodable {
    let k: String
    let o: [Oge]?
    let bas: Int?
    let son: Int?
    let yeni: Bool?
    let s: String?
    let kutu: String?
    let kes: Int?
    let ek: [String]?
    let yol: String?
    let neden: String?
}

@MainActor
final class OkumaOturumu: ObservableObject {
    enum Kaynak: Equatable {
        case oturum(String)      // tmux hedefi: Claude varsa transkript, yoksa ekran
        case ajan(String)        // alt ajan kimliği (salt-okunur)
    }
    enum Gorunen: Equatable { case belirsiz, sohbet, ekran }

    @Published private(set) var hal: TerminalOturumu.Hal = .baglaniyor
    @Published private(set) var gorunen: Gorunen = .belirsiz
    @Published private(set) var ogeler: [Oge] = []
    /// Daha eski ileti var mı (transkriptin başına gelinmedi).
    @Published private(set) var gecmisVar = false
    @Published private(set) var gecmisYukleniyor = false
    /// Son gelen yeni iletiler (görünüm "alta in" işaretini buna göre gösterir).
    @Published private(set) var yeniSayac = 0
    /// Claude durumu: busy | waiting | idle; bekliyorsa ekrandaki kutunun metni.
    @Published private(set) var durum: String?
    @Published private(set) var kutu: String?
    /// Ekran kipinde bölmenin satırları (ANSI renkli).
    @Published private(set) var satirlar: [String] = []
    @Published var gonderiliyor = false

    let makine: String
    let kaynak: Kaynak
    private var gorev: Task<Void, Never>?
    private var kanal: PTYKanali?
    private var yol: String?
    private var son: Int?
    private var bas = 0
    private var dizin: [String: Int] = [:]
    private var bekleyenSonuc: [String: Oge] = [:]
    private var ekranKipi = false
    private var hemen = false

    init(makine: String, kaynak: Kaynak) {
        self.makine = makine
        self.kaynak = kaynak
    }

    var hedef: String? { if case .oturum(let h) = kaynak { return h } else { return nil } }

    // MARK: yaşam döngüsü

    func basla() {
        guard gorev == nil else { return }
        gorev = Task { [weak self] in
            await self?.dongu()
            self?.gorev = nil
        }
    }

    func bitir() {
        gorev?.cancel()
        gorev = nil
        kanal?.kapat()
        kanal = nil
    }

    func yenidenBaslat() {
        bitir()
        basla()
    }

    private func komut(_ mb: MakineBaglantisi) -> String? {
        switch kaynak {
        case .ajan(let id):
            var a = ["ajan", "--ajan", id]
            if let y = yol, let s = son { a += ["--yol", y, "--son", String(s)] }
            return mb.okumaKomutu(a)
        case .oturum(let h):
            if ekranKipi { return mb.okumaKomutu(["ekran", "--hedef", "=" + h + ":"]) }
            var a = ["claude", "--hedef", "=" + h + ":"]
            if let y = yol, let s = son { a += ["--yol", y, "--son", String(s)] }
            return mb.okumaKomutu(a)
        }
    }

    private func dongu() async {
        if Baglanti.ortak.demo {
            demoDoldur()
            return
        }
        var bekleme = 0.5
        var ilk = true
        let mb = Baglanti.ortak.makine(makine)
        while !Task.isCancelled {
            while !Baglanti.ortak.onPlanda {
                try? await Task.sleep(for: .milliseconds(250))
                if Task.isCancelled { return }
            }
            guard Baglanti.ortak.kayit(makine) != nil else {
                hal = .hata(String(localized: "This machine was removed."))
                return
            }
            guard let k = komut(mb) else {
                hal = .hata(String(localized: "Could not prepare the command"))
                return
            }
            do {
                hal = ilk ? .baglaniyor : .yenidenBaglaniyor(nil)
                let s = try await mb.baglanti()
                if Task.isCancelled { return }
                let tampon = SatirTamponu()
                let ch = try await s.akis(k) { [weak self] d, hataMi in
                    guard !hataMi else { return }
                    let satirlar = tampon.ekle(d)
                    guard !satirlar.isEmpty else { return }
                    DispatchQueue.main.async { self?.isle(satirlar) }
                }
                if Task.isCancelled { ch.kapat(); return }
                kanal = ch
                hal = .bagli
                bekleme = 0.5
                ilk = false
                try? await ch.kapanis.get()
                kanal = nil
                if Task.isCancelled { return }
                // `yok`: Claude bulunamadı → ekran kipine geçildi; hemen yeniden başla.
                // Kaynak türü değişti (Claude yok → ekran, ya da ekranda Claude başladı): hemen yeniden.
                if hemen { hemen = false; continue }
                switch hal {
                case .hata, .bitti: return
                default: hal = .yenidenBaglaniyor(nil)
                }
            } catch {
                if Task.isCancelled { return }
                let m = Baglanti.okunur(error)
                if let h = error as? SSHHata {
                    switch h {
                    case .kimlikReddedildi, .sunucuAnahtariBilinmiyor, .sunucuAnahtariDegisti:
                        hal = .hata(m)
                        return
                    default: break
                    }
                }
                hal = .yenidenBaglaniyor(m)
            }
            try? await Task.sleep(for: .seconds(bekleme))
            bekleme = min(bekleme * 2, 8)
        }
    }

    // MARK: gelen satırlar

    private func isle(_ gelen: [Data]) {
        let c = JSONDecoder()
        for d in gelen {
            guard let m = try? c.decode(OkumaMesaji.self, from: d) else { continue }
            switch m.k {
            case "kaynak":
                if m.yol != yol {
                    ogeler = []
                    dizin = [:]
                    bekleyenSonuc = [:]
                    gecmisVar = false
                }
                yol = m.yol
                gorunen = .sohbet
            case "ogeler":
                gorunen = .sohbet
                if m.yeni == true {
                    let once = ogeler.count
                    ekle(m.o ?? [], basa: false)
                    if ogeler.count > once { yeniSayac += ogeler.count - once }
                } else {
                    ekle(m.o ?? [], basa: false)
                    bas = m.bas ?? 0
                    gecmisVar = bas > 0
                }
                if let s = m.son { son = s }
            case "durum":
                durum = m.s
                kutu = m.kutu
            case "ekran":
                gorunen = .ekran
                let kes = min(m.kes ?? 0, self.satirlar.count)
                self.satirlar = Array(self.satirlar.prefix(kes)) + (m.ek ?? [])
            case "claude":
                ekranKipi = false
                hemen = true
                gorunen = .belirsiz
                self.satirlar = []
            case "yok":
                if m.neden == "claude", !ekranKipi {
                    ekranKipi = true
                    hemen = true
                    gorunen = .ekran
                    self.satirlar = []
                } else if m.neden == "agent" {
                    hal = .hata(String(localized: "Sub-agent transcript not found."))
                } else {
                    hal = .bitti(String(localized: "The session has closed."))
                }
            default: break
            }
        }
    }

    /// İletileri ekle; araç sonuçlarını kendi araç satırına bağla.
    private func ekle(_ yeni: [Oge], basa: Bool) {
        var eklenecek: [Oge] = []
        for var o in yeni {
            if o.t == "sonuc" {
                if let i = dizin[o.id] {
                    ogeler[i].sn = o.sn
                    ogeler[i].hata = o.hata
                    if let a = o.a { ogeler[i].a = a }
                } else if let i = eklenecek.firstIndex(where: { $0.id == o.id }) {
                    eklenecek[i].sn = o.sn
                    eklenecek[i].hata = o.hata
                    if let a = o.a { eklenecek[i].a = a }
                } else {
                    bekleyenSonuc[o.id] = o
                }
                continue
            }
            if dizin[o.id] != nil || eklenecek.contains(where: { $0.id == o.id }) { continue }
            if let s = bekleyenSonuc.removeValue(forKey: o.id) {
                o.sn = s.sn
                o.hata = s.hata
                if let a = s.a { o.a = a }
            }
            if o.t == "metin" || o.t == "kullanici" { o.bloklar = Markdown.coz(o.m ?? "") }
            eklenecek.append(o)
        }
        guard !eklenecek.isEmpty else { return }
        if basa { ogeler.insert(contentsOf: eklenecek, at: 0) } else { ogeler.append(contentsOf: eklenecek) }
        dizin = Dictionary(ogeler.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    /// Daha eski iletiler (yukarı kaydırınca).
    func gecmisYukle() async {
        guard gecmisVar, !gecmisYukleniyor, let y = yol, bas > 0 else { return }
        gecmisYukleniyor = true
        defer { gecmisYukleniyor = false }
        let mb = Baglanti.ortak.makine(makine)
        guard let k = mb.okumaKomutu(["gecmis", "--yol", y, "--bitis", String(bas)]),
              let c = try? await mb.calistir(k, zaman: 30), c.tamam else { return }
        for d in c.out.split(separator: 0x0a) {
            guard let m = try? JSONDecoder().decode(OkumaMesaji.self, from: Data(d)), m.k == "ogeler" else { continue }
            guard y == yol else { return }
            ekle(m.o ?? [], basa: true)
            bas = m.bas ?? 0
            gecmisVar = bas > 0
        }
    }

    // MARK: gönderme

    func gonder(_ metin: String) async -> String? {
        guard let h = hedef else { return nil }
        do {
            try await Baglanti.ortak.makine(makine).metinGonder(h, metin)
            return nil
        } catch {
            return Baglanti.okunur(error)
        }
    }

    func tus(_ ad: String, harfi: Bool = false) async -> String? {
        guard let h = hedef else { return nil }
        do {
            try await Baglanti.ortak.makine(makine).tusGonder(h, ad, harfi: harfi)
            return nil
        } catch {
            return Baglanti.okunur(error)
        }
    }

    func yeniGoruldu() { yeniSayac = 0 }

    // MARK: demo

    private func demoDoldur() {
        hal = .bagli
        gorunen = .sohbet
        ekle(Demo.sohbet, basa: false)
        if Demo.var_("-demoBekliyor") {
            durum = "waiting"
            kutu = Demo.izinKutusu
        }
    }
}

/// Akıştan gelen baytları satırlara böler (olay döngüsünde çağrılır).
private final class SatirTamponu: @unchecked Sendable {
    private var kalan = Data()
    func ekle(_ d: Data) -> [Data] {
        kalan.append(d)
        var sonuc: [Data] = []
        while let i = kalan.firstIndex(of: 0x0a) {
            let s = kalan[kalan.startIndex..<i]
            if !s.isEmpty { sonuc.append(Data(s)) }
            kalan.removeSubrange(kalan.startIndex...i)
        }
        return sonuc
    }
}

// MARK: kip seçimi

enum OturumKipi: String {
    case okuma, terminal

    /// Oturum türüne göre son seçilen kip (varsayılan: okuma).
    static func kayitli(_ tur: String) -> OturumKipi {
        OturumKipi(rawValue: UserDefaults.standard.string(forKey: "tinux.kip." + anahtar(tur)) ?? "") ?? .okuma
    }

    static func kaydet(_ k: OturumKipi, _ tur: String) {
        UserDefaults.standard.set(k.rawValue, forKey: "tinux.kip." + anahtar(tur))
    }

    private static func anahtar(_ tur: String) -> String {
        switch tur {
        case "claude", "codex", "agy", "shell", "ajan": return tur
        case "": return "bilinmeyen"
        default: return "diger"
        }
    }
}
