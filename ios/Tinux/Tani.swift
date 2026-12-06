// Tinux iOS: kalıcı tanı günlüğü (Ayarlar → makine → Tanı → "Günlüğü paylaş").
//
// Yol başına zaman çizelgesi: ad çözme/TCP, sunucu anahtarı kararı, kimlik, kanal açma, komutların
// çıkış kodu ve stderr'inin sonu, bağlantıyı kimin kapattığı, ön/arka plan, uygulama içi tailnet.
// Sır yazmaz: anahtar yalnız parmak iziyle, komut yalnız kısa etiketiyle geçer; stdout yazılmaz.
// Dosya Application Support'ta (yedeğe girmez), ~400 KB'ı geçince eski yarısı atılır.
import Foundation

enum Tani {
    private static let kilit = NSLock()
    private static let sinir = 400_000
    private static let bicim: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "MM-dd HH:mm:ss.SSS"
        return f
    }()

    static var dosya: URL {
        let d = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                              appropriateFor: nil, create: true)) ?? FileManager.default.temporaryDirectory
        return d.appendingPathComponent("tinux-tani.log")
    }

    /// Bir satır: `[makine] [yol] olay`.
    static func yaz(_ makine: String, _ yol: String? = nil, _ olay: String) {
        let satir = "\(bicim.string(from: Date())) [\(makine)]\(yol.map { " [\($0)]" } ?? "") \(olay)\n"
        #if DEBUG
        print("TANI " + satir, terminator: "")
        #endif
        kilit.lock(); defer { kilit.unlock() }
        let u = dosya
        let d = Data(satir.utf8)
        if let h = try? FileHandle(forWritingTo: u) {
            defer { try? h.close() }
            let boy = (try? h.seekToEnd()) ?? 0
            if boy + UInt64(d.count) > UInt64(sinir), let eski = try? Data(contentsOf: u) {
                let kalan = eski.suffix(sinir / 2)
                let bas = kalan.firstIndex(of: 0x0A).map { kalan.index(after: $0) } ?? kalan.startIndex
                try? h.truncate(atOffset: 0)
                try? h.write(contentsOf: Data("… (eski satırlar atıldı)\n".utf8) + kalan[bas...] + d)
            } else {
                try? h.write(contentsOf: d)
            }
        } else {
            try? d.write(to: u)
        }
    }

    /// Hata için ayrıntılı tür + metin (paylaşılan günlükte nedeni ayırt etmek için).
    static func hata(_ e: Error) -> String {
        let tur = String(reflecting: e)
        let metin = Baglanti.okunur(e)
        let t = tur.count > 200 ? String(tur.prefix(200)) + "…" : tur
        return t == metin ? t : "\(metin) ⟨\(t)⟩"
    }

    /// Uzak komutun günlükteki kısa etiketi: ilk 60 karakter, base64 yükü olmadan.
    static func etiket(_ komut: String) -> String {
        let tek = komut.replacingOccurrences(of: "\n", with: " ")
        let kelimeler = tek.split(separator: " ").map { $0.count > 40 ? Substring("<\($0.count) karakter>") : $0 }
        let s = kelimeler.joined(separator: " ")
        return s.count > 90 ? String(s.prefix(90)) + "…" : s
    }

    static func temizle() {
        kilit.lock(); defer { kilit.unlock() }
        try? FileManager.default.removeItem(at: dosya)
    }

    /// Paylaşılacak kopya: başta cihaz/sürüm/ayar özeti, sonra günlük.
    @MainActor static func paylasimDosyasi() -> URL {
        let b = Baglanti.ortak
        let surum = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let derleme = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        var bas = "Tinux iOS \(surum) (\(derleme))"
        #if DEBUG
        bas += " DEBUG"
        #endif
        bas += "\nön planda: \(b.onPlanda)\n"
        bas += "tailnet: derlemede=\(GomuluTailnet.derlemedeVar) açık=\(GomuluTailnet.acik) katıldı=\(GomuluTailnet.katildi()) "
        bas += "düğüm=\(GomuluTailnet.dugumAdi) hal=\(GomuluTailnet.ortak.metin)\n"
        for m in b.makineler {
            let mb = b.makine(m.id)
            bas += "makine \(m.id) (\(m.ad)) port=\(m.port) adresler=\(m.adresler.joined(separator: ", ")) "
            bas += "durum=\(mb.durum) yol=\(mb.yol ?? "-") sunulan=\(mb.sunulanIz ?? "-")\n"
        }
        bas += "\n"
        kilit.lock()
        let g = (try? Data(contentsOf: dosya)) ?? Data()
        kilit.unlock()
        let u = FileManager.default.temporaryDirectory.appendingPathComponent("tinux-tani.txt")
        try? (Data(bas.utf8) + g).write(to: u)
        return u
    }
}
