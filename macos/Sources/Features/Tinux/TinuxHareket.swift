// Tinux: trackpad kenar hareketi. Bildirim Merkezi'nin ayna görüntüsü: trackpad'in SOL
// kenarından iki parmakla içeri (sağa) kaydırınca çubuk parmağı izleyerek gelir; açıkken
// sola kaydırınca gider. Yarıda bırakılınca en yakın konuma (ya da fırlatma yönüne) oturur.
//
// macOS'ta bunun genel bir API'si yok. Uygulamanın kendi olay akışında trackpad dokunuşları
// (NSTouch, dolaylı) okunur. Bildirim Merkezi gibi: açılışta iki parmaktan yalnız en
// soldakinin kenar şeridinde başlaması yeter; kapanışta (çubuk açıkken) iki parmak her
// yerden sola kaydırabilir. Hareket yatay ve doğru yönde olmalı. Kenardan başlamayan kaydırmalara dokunulmaz; tanınan hareket
// sürerken (ve ardındaki ivme kaydırmasında) kaydırma olayları terminale iletilmez.
//
// Eşikler Ayarlar → Görünüm'den (ayar dosyası `appearance.gesture`); eski `tinux.hareket.*` defaults anahtarları da okunur.
import AppKit

/// Hareketin kararları; dokunuş kaynağından bağımsız (doğrulama kancası örnek besler).
struct TinuxHareketKurali {
    /// Açılış: en soldaki parmağın başlangıç x'i trackpad genişliğinin bu kesrinden küçük.
    var kenar: CGFloat = 0.08
    /// Kapanış: çubuk açıkken parmakların ortalama başlangıç x'i bu kesrin solundaysa
    /// (ya da imleç çubuktaysa). 1.0 = her yerden.
    var kapanisKenari: CGFloat = 1.0
    /// Yatay mı dikey mi kararı için gereken en az yol (trackpad genişliği kesri).
    var karar: CGFloat = 0.015
    /// Yatay hareket dikeyin en az bu katı olmalı.
    var yataylik: CGFloat = 1.1
    /// Çubuğun tamamen açılması için gereken yatay yol (trackpad genişliği kesri).
    var tamYol: CGFloat = 0.20
    /// Bırakınca: bu hızın (kesir/sn) üstünde fırlatma yönü kazanır, altında yarı çizgisi.
    var firlatma: CGFloat = 0.9

    static var ayarlardan: TinuxHareketKurali {
        var k = TinuxHareketKurali()
        let d = UserDefaults.standard
        func oku(_ a: String, _ v: inout CGFloat) { if d.object(forKey: a) != nil { v = CGFloat(d.double(forKey: a)) } }
        oku("tinux.hareket.kenar", &k.kenar)
        oku("tinux.hareket.kapanisKenari", &k.kapanisKenari)
        oku("tinux.hareket.karar", &k.karar)
        oku("tinux.hareket.yataylik", &k.yataylik)
        oku("tinux.hareket.tamYol", &k.tamYol)
        oku("tinux.hareket.firlatma", &k.firlatma)
        // Settings file (Settings → Appearance) wins over the legacy defaults keys.
        let g = TinuxAyar.diskten().appearance?.gesture
        func al(_ v: Double?, _ h: inout CGFloat) { if let v { h = CGFloat(v) } }
        al(g?.edge, &k.kenar)
        al(g?.closeEdge, &k.kapanisKenari)
        al(g?.decision, &k.karar)
        al(g?.horizontality, &k.yataylik)
        al(g?.fullTravel, &k.tamYol)
        al(g?.fling, &k.firlatma)
        return k
    }
}

/// Dokunuş örneklerinden açılış/kapanış ilerlemesi çıkaran durum makinesi.
struct TinuxHareketIzi {
    enum Yon { case acilis, kapanis }
    enum Asama { case bos, aday, etkin, reddedildi }

    let kural: TinuxHareketKurali
    private(set) var asama: Asama = .bos
    private(set) var yon: Yon = .acilis
    private var basX: CGFloat = 0, basY: CGFloat = 0
    private var sonX: CGFloat = 0, sonT: TimeInterval = 0
    private(set) var hiz: CGFloat = 0
    private(set) var ilerleme: CGFloat = 0

    init(kural: TinuxHareketKurali) { self.kural = kural }

    /// İki parmak yeni değdi. Döner: aday mı (kaydırma olayları tutulmaya başlar).
    /// `enSol`: en soldaki parmağın x'i (açılış ölçütü); `x`: ortalama (izlenen konum).
    mutating func basla(x: CGFloat, enSol: CGFloat, y: CGFloat, t: TimeInterval, acik: Bool, imlecCubukta: Bool) -> Bool {
        basX = x; basY = y; sonX = x; sonT = t; hiz = 0
        if !acik && enSol <= kural.kenar {
            yon = .acilis; asama = .aday; ilerleme = 0
        } else if acik && (x <= kural.kapanisKenari || imlecCubukta) {
            yon = .kapanis; asama = .aday; ilerleme = 1
        } else {
            asama = .reddedildi
        }
        return asama == .aday
    }

    /// Yeni örnek. Döner: etkinse ilerleme (0 kapalı … 1 açık).
    mutating func ilerle(x: CGFloat, y: CGFloat, t: TimeInterval) -> CGFloat? {
        let dt = t - sonT
        if dt > 0.004 { hiz = 0.6 * hiz + 0.4 * (x - sonX) / CGFloat(dt); sonX = x; sonT = t }
        let dx = x - basX, dy = y - basY
        if asama == .aday {
            guard max(abs(dx), abs(dy)) >= kural.karar else { return nil }
            let dogruYon = yon == .acilis ? dx > 0 : dx < 0
            asama = (abs(dx) >= kural.yataylik * abs(dy) && dogruYon) ? .etkin : .reddedildi
        }
        guard asama == .etkin else { return nil }
        let p = yon == .acilis ? dx / kural.tamYol : 1 + dx / kural.tamYol
        ilerleme = min(1, max(0, p))
        return ilerleme
    }

    /// Parmaklar kalktı. Döner: etkinse son karar (açık mı), değilse nil.
    mutating func bitir() -> Bool? {
        defer { asama = .bos }
        guard asama == .etkin else { return nil }
        if abs(hiz) >= kural.firlatma { return hiz > 0 }
        return ilerleme >= 0.5
    }

    mutating func sifirla() { asama = .bos }
    /// Bu dokunuş hareket sayılmaz (parmaklar kalkana kadar).
    mutating func reddet() { asama = .reddedildi }
}

@MainActor
final class TinuxHareket {
    static let ortak = TinuxHareket()

    private var izleyici: Any?
    private var iz = TinuxHareketIzi(kural: .ayarlardan)
    private weak var denetleyici: TinuxKenarDenetleyici?
    /// Tanınan hareketin ardından gelen ivme (momentum) kaydırmaları da yutulur.
    private var ivmeYut = false
    private var gunluk: Bool {
        ProcessInfo.processInfo.environment["TINUX_HAREKET_GUNLUK"] != nil
            || UserDefaults.standard.bool(forKey: "tinux.hareketGunluk")
    }

    func basla() {
        guard izleyici == nil else { return }
        izleyici = NSEvent.addLocalMonitorForEvents(matching: [.gesture, .scrollWheel, .endGesture]) { [weak self] e in
            guard let self else { return e }
            return MainActor.assumeIsolated { self.olay(e) }
        }
    }

    private func olay(_ e: NSEvent) -> NSEvent? {
        switch e.type {
        case .scrollWheel:
            // Kenardan açılış adayı ve etkin hareket kaydırmayı tutar. Kapanış adayı (her yerden
            // başlayabildiği için) karar verilene kadar kaydırmayı terminale bırakır.
            if iz.asama == .etkin || (iz.asama == .aday && iz.yon == .acilis) { return nil }
            if ivmeYut {
                if e.momentumPhase.isEmpty && e.phase.contains(.began) { ivmeYut = false; return e }
                if e.momentumPhase.contains(.ended) || e.momentumPhase.contains(.cancelled) { ivmeYut = false }
                return nil
            }
            return e
        case .gesture, .endGesture:
            dokunuslar(e)
            return e
        default:
            return e
        }
    }

    private func dokunuslar(_ e: NSEvent) {
        let hepsi = e.touches(matching: .any, in: nil)
        let degen = hepsi.filter { $0.phase != .ended && $0.phase != .cancelled }
        if gunluk {
            NSLog(TinuxAd.ad + " hareket: %d dokunuş %@ aşama=%@", degen.count,
                  degen.map { String(format: "%.3f,%.3f", $0.normalizedPosition.x, $0.normalizedPosition.y) }
                      .joined(separator: " "), "\(iz.asama)")
        }
        let t = e.timestamp
        if degen.count == 2 {
            let x = degen.map(\.normalizedPosition.x).reduce(0, +) / 2
            let y = degen.map(\.normalizedPosition.y).reduce(0, +) / 2
            if iz.asama == .bos {
                guard let w = e.window, let d = (w.contentView as? TerminalViewContainer)?.tinux else {
                    iz.sifirla(); return
                }
                // Her yeni harekette eşikler yeniden okunur (defaults ile ayar anında geçerli).
                iz = TinuxHareketIzi(kural: .ayarlardan)
                denetleyici = d
                // İmleç tarayıcı panelinin üstündeyse iki parmak kaydırma panelindir (sayfa
                // kaydırma, geri/ileri hareketi): çubuk hareketi hiç başlamaz.
                if imlecTarayicida(w) { iz.reddet(); return }
                // Açılış için en soldaki parmağın kenar şeridinde olması yeter.
                let enSol = degen.map(\.normalizedPosition.x).min() ?? x
                _ = iz.basla(x: x, enSol: enSol, y: y, t: t, acik: d.acikGorunen, imlecCubukta: d.imlecCubukta(w))
            } else if let p = iz.ilerle(x: x, y: y, t: t) {
                denetleyici?.ilerleme(p)
            }
        } else if iz.asama != .bos {
            // İki parmaktan başka bir şey: hareket bitti (parmak kalktı ya da üçüncü parmak).
            hareketBitti()
        }
    }

    private func imlecTarayicida(_ w: NSWindow) -> Bool {
        guard let k = w.contentView else { return false }
        var v = k.hitTest(k.convert(w.mouseLocationOutsideOfEventStream, from: nil))
        while let x = v {
            if x is TarayiciPanel { return true }
            v = x.superview
        }
        return false
    }

    private func hareketBitti() {
        let etkindi = iz.asama == .etkin
        let hiz = iz.hiz
        guard let karar = iz.bitir() else { return }
        if etkindi { ivmeYut = true }
        uygula(karar, hiz: hiz)
    }

    /// Kararı uygula: tüm pencereler o konuma geçer; hareketin penceresi bulunduğu yerden oturur.
    func uygula(_ acik: Bool, hiz: CGFloat = 0) {
        if acik != TinuxKenar.acik {
            TinuxKenar.acik = acik            // bildirim → her pencere yerles(…)
        } else {
            denetleyici?.yerles(acik, animasyon: true, hiz: hiz)
        }
    }

    // MARK: doğrulama kancası için

    /// Dokunuş örneklerini elle besle: (x, y) kesirleri, `aralik` sn arayla; sonra parmak kalkar.
    /// `aralikParmak`: ikinci parmağın birinciye uzaklığı (x); ortalama izlenir, en sol ölçülür.
    func benzet(_ d: TinuxKenarDenetleyici, imlecCubukta: Bool = false, ornekler: [(CGFloat, CGFloat)],
                aralik: TimeInterval = 0.016, aralikParmak: CGFloat = 0) async -> String {
        iz = TinuxHareketIzi(kural: .ayarlardan)
        denetleyici = d
        var t = ProcessInfo.processInfo.systemUptime
        guard let ilk = ornekler.first else { return "örnek yok" }
        let aday = iz.basla(x: ilk.0 + aralikParmak / 2, enSol: ilk.0, y: ilk.1, t: t,
                            acik: d.acikGorunen, imlecCubukta: imlecCubukta)
        var son: CGFloat = -1
        for o in ornekler.dropFirst() {
            t += aralik
            try? await Task.sleep(nanoseconds: UInt64(aralik * 1e9))
            if let p = iz.ilerle(x: o.0 + aralikParmak / 2, y: o.1, t: t) { d.ilerleme(p); son = p }
        }
        let asama = "\(iz.asama)"
        let karar = iz.bitir()
        if let karar { uygula(karar, hiz: iz.hiz) }
        return "aday=\(aday) aşama=\(asama) son ilerleme=\(String(format: "%.2f", son)) karar=\(karar.map { "\($0)" } ?? "yok")"
    }
}
