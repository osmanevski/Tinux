// Tinux: alt ajan izleme bölmesi. Çubukta alt ajan satırına tık → o ajanın transkripti
// (görev, yazdıkları, araç çağrılarının tek satırlık özeti, son rapor) bir terminal bölmesinde
// canlı akar. Salt-okunur: izleyici (`tinux/ajan.py`) oturumun yaşadığı makinede çalışır,
// transkripti okur ve basar; ajana bir şey göndermez, içerik hiçbir yere yazılmaz.
import AppKit

enum AjanIzleme {
    /// Açık izleme bölmelerinin ajanları (kayıt anahtarı → makine, oturum, ajan). Ajan oturum
    /// listesinden düşse de (biten ajan 20 dk sonra) bölme açıkken çubukta kalsın diye.
    nonisolated(unsafe) static var acik: [String: (makine: MakineAdi, oturum: String, ajan: Ajan)] = [:]

    static func tutulan(_ m: MakineAdi, _ oturum: String) -> [Ajan] {
        acik.values.filter { $0.makine == m && $0.oturum == oturum }.map(\.ajan)
    }

    @MainActor static func anahtar(_ m: MakineAdi, _ a: Ajan) -> String { TinuxKayit.anahtar(m, "ajan:" + a.id) }

    /// İzleyici betiği uzakta kurulum gerektirmesin: komut satırında base64.
    static let betik: String? = {
        guard let u = Bundle.main.url(forResource: "ajan", withExtension: "py"),
              let d = try? Data(contentsOf: u) else { return nil }
        return d.base64EncodedString()
    }()

    static func komut(_ a: Ajan) -> String? {
        guard let b = betik else { return nil }
        let py = "import base64,sys;TINUX_ARGS=sys.argv[2:];exec(base64.b64decode(sys.argv[1]))"
        return "python3 -c \"\(py)\" \(b) \(sq(a.id))"
    }
}

extension Durum {
    /// Kapanmış izleme bölmelerinin ajanlarını bırak.
    func izlemeyiBuda() {
        AjanIzleme.acik = AjanIzleme.acik.filter { kayit.yuzey([$0.key]) != nil }
    }

    /// Alt ajanı izle. `yer` nil (yalın tık): açık bir izleme bölmesi varsa o bu ajana geçer,
    /// yoksa ebeveyn oturumun bölmesinin (yoksa odaklı bölmenin) sağına bölünür. ⌥ sağa,
    /// ⌥⇧ alta, ⌘ yeni sekme: her zaman yeni bölme. Ajan zaten izleniyorsa o bölme öne gelir.
    func ajanIzle(_ a: Ajan, _ s: Satir, _ yer: Yer?, pencere: NSWindow?) {
        izlemeyiBuda()
        let anahtar = AjanIzleme.anahtar(s.makine, a)
        if let y = kayit.yuzey([anahtar]) {
            TinuxAcici.odakla(y)
            bildir(nil)
            return
        }
        guard let k = AjanIzleme.komut(a) else {
            bildir(String(localized: "The agent viewer script is missing from the app"), bip: true)
            return
        }
        let m = makine(s.makine)
        let satir = m.calistirSatiri(k)
            + " || { echo; echo \(sq(String(localized: "The viewer did not run. Press a key to close."))); read -r _; }"
        var r: (yuzey: Ghostty.SurfaceView?, not: String?) = (nil, nil)
        let digerIzleme = AjanIzleme.acik.keys.compactMap { kayit.yuzey([$0]) }
            .first { pencere == nil || $0.window === pencere }
        if yer == nil, let eski = digerIzleme,
           let c = eski.window?.windowController as? BaseTerminalController {
            let eskiAnahtar = kayit.anahtar(eski)
            r.yuzey = TinuxAcici.yerineGec(c, eski, TinuxAcici.yapilandirma(satir, kabukKalsin: false))
            if let e = eskiAnahtar { AjanIzleme.acik[e] = nil }
        } else {
            let ebeveyn = kayit.yuzey(anahtarlar(s))
            r = TinuxAcici.ac(satir: satir, yer ?? .sag, pencere: ebeveyn?.window ?? pencere,
                              hedef: ebeveyn, kabukKalsin: false)
        }
        guard let y = r.yuzey else {
            bildir(r.not ?? String(localized: "Could not open the viewer pane"), bip: true)
            return
        }
        kayit.yaz(y, anahtar)
        AjanIzleme.acik[anahtar] = (s.makine, s.o.id, a)
        isaretleriGuncelle()
        bildir(r.not)
    }
}
