// Tinux tarayıcısı: panellerin kaydı, aç/kapa (⌥⌘B, Görünüm menüsü), komutu çağıranın
// penceresini bulma, soket dinleyicileri, ssh köprüleri ve çerez eşitleme kanalı.
import AppKit
import WebKit

/// Komutların sürdüğü panellerin evi: Tinux penceresi (`TarayiciYonetici`) ya da başsız yedek
/// (`TarayiciBassizEv`). `TarayiciKomut` yalnız bunu görür; tarayıcı sürme kodu ikisinde ortaktır.
@MainActor
protocol TarayiciEv: AnyObject {
    /// Bütün sayfa sekmeleri (panel sırasıyla, panel içinde şerit sırasıyla).
    var tumu: [TarayiciSekme] { get }
    /// `tab <id>` seçimi: çağıran (köken|oturum) → sekme no. Yalnız çağıranın kendi panelinde
    /// olmayan bir sekme seçilince tutulur; kendi panelindekini etkin sekme izler.
    var secim: [String: Int] { get set }
    func sekme(ad: String) -> TarayiciSekme?
    /// Çağıranın oturumunun göründüğü penceredeki panel (başsız yedekte yok).
    func cagiranPaneli(_ c: [String: Any], _ kaynak: TarayiciKaynak) -> TarayiciPanel?
    func hedef(_ c: [String: Any], _ kaynak: TarayiciKaynak, tab: String?, olustur: Bool) -> (sekme: TarayiciSekme?, not: String?)
    func yeniSekme(_ c: [String: Any], _ kaynak: TarayiciKaynak) -> (sekme: TarayiciSekme?, not: String?)
    /// Sekmeyi etkin yap (panelinde görünen sayfa olur; panel gizliyse gösterilir).
    func sec(_ s: TarayiciSekme)
    /// `close`: sekmenin panelini gizle (sayfalar kalır).
    func gizle(_ s: TarayiciSekme)
    /// `tab close`: sekmeyi kapat.
    func yokEt(_ s: TarayiciSekme)
    /// `merhaba` yanıtının data/text'i (CLI'nin soket seçimi).
    func merhaba(_ c: [String: Any], _ kaynak: TarayiciKaynak) -> [String: Any]
    /// `tab list`teki pencere sütunu.
    func yerTanimi(_ s: TarayiciSekme) -> String
}

@MainActor
final class TarayiciYonetici: NSObject, NSMenuItemValidation, TarayiciEv {
    static let ortak = TarayiciYonetici()

    /// Konteyner → panel. Panel yalnız açılınca kurulur (açılmamış pencerede hiçbir şey yok).
    private var paneller: [ObjectIdentifier: TarayiciPanel] = [:]
    private var sayac = 0
    private var basladi = false
    private var menuOgesi: NSMenuItem?
    /// `tab <id>` seçimi: çağıran (köken|oturum) → sekme no (TarayiciEv).
    var secim: [String: Int] = [:]
    private(set) var yerelDinleyici: TarayiciDinleyici?
    private(set) var kopruler: [TarayiciKopru] = []
    private var kopruZamanlayici: Timer?

    /// TerminalViewContainer bir pencereye girince (tek satırlık yukarı akış kancası).
    func pencereyeGirdi(_ k: TerminalViewContainer) {
        basla()
    }

    private func basla() {
        guard !basladi else { return }
        basladi = true
        menuyeEkle()
        TarayiciKisayol.basla()
        TarayiciDinleyici.bayatlariTemizle()
        let yerel = TarayiciKaynak(makine: Makine.buMakine, yerel: true)
        let yol = TarayiciAd.soketKlasoru + "/yerel-\(TarayiciAd.dosyaAdi(Makine.buMakine.rawValue))-\(getpid()).sock"
        do {
            yerelDinleyici = try TarayiciDinleyici(yol: yol, kaynak: yerel)
        } catch {
            NSLog("\(TinuxAd.ad) tarayıcı: yerel soket açılamadı: \(error)")
        }
        makinelerDegisti()
        kopruZamanlayici = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in
            MainActor.assumeIsolated { TarayiciYonetici.ortak.kopruleriDenetle() }
        }
        kopruleriDenetle()
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil,
                                               queue: .main) { _ in
            MainActor.assumeIsolated { TarayiciYonetici.ortak.kapan() }
        }
    }

    private(set) var esitleKanali: TarayiciEsitleKanali?

    /// Machines changed (settings): one bridge per remote machine that allows it
    /// (`browserBridge`), and the cookie sync channel to `browser.syncWith`.
    func makinelerDegisti() {
        guard basladi, !TinuxDemo.etkin else { return }  // demo: no ssh bridges, no sync
        let uzaklar = Durum.ortak.makineler.filter { !$0.yerel }
        let istenen = uzaklar.filter { ($0.ayar?.kopru ?? false) || TarayiciKopru.denemeArgumanlari != nil }
        for k in kopruler where !istenen.contains(where: { $0 === k.makine }) { k.durdur() }
        kopruler = istenen.map { m in kopruler.first { $0.makine === m } ?? TarayiciKopru(makine: m) }
        // Cookie sync: this window's (default) store ⇄ the headless backup's store on the sync machine.
        let hedef = TarayiciEsitleme.yedekMakinesi
        let m = hedef.flatMap { h in uzaklar.first { $0.ad == h } }
        if esitleKanali.map({ $0.makine !== m }) ?? (m != nil) {
            esitleKanali?.durdur()
            esitleKanali = nil
            if let m {
                let e = TarayiciEsitleme.ortak ?? TarayiciEsitleme(rol: .ana, depo: WKWebsiteDataStore.default().httpCookieStore)
                TarayiciEsitleme.ortak = e
                esitleKanali = TarayiciEsitleKanali(makine: m, esitleme: e)
            }
        }
    }

    private func kopruleriDenetle() {
        for k in kopruler { k.denetle() }
        esitleKanali?.denetle()
    }

    private func kapan() {
        yerelDinleyici?.kapat()
        for k in kopruler { k.durdur() }
        esitleKanali?.durdur()
        TarayiciEsitleme.ortak?.kaydiYaz()
    }

    // MARK: TarayiciEv

    func merhaba(_ c: [String: Any], _ kaynak: TarayiciKaynak) -> [String: Any] {
        let y = cagiranYuzeyi(c, kaynak)
        let p = y?.window.flatMap { panel($0) }
        return ["data": ["app": Marka.ad, "host": Makine.buMakine.rawValue, "origin": kaynak.ad,
                         "protocol": TarayiciAd.protokol, "visible": y != nil, "browser": p?.aktif?.ad ?? NSNull(),
                         "browsers": tumu.count, "pid": Int(getpid()), "kind": "panel"] as [String: Any],
                "text": "\(Marka.ad) @ \(Makine.buMakine.rawValue) · " + (y != nil
                    ? String(localized: "origin \(kaynak.ad) · your session is visible in this window")
                    : String(localized: "origin \(kaynak.ad) · your session is not visible in this window"))]
    }

    func yerTanimi(_ s: TarayiciSekme) -> String {
        s.panel?.window.map { w in String(localized: "window \(w.windowNumber)") + (w.isKeyWindow ? String(localized: ", frontmost") : "") } ?? "-"
    }

    // MARK: menü

    private func menuyeEkle() {
        guard menuOgesi == nil, let ana = NSApp.mainMenu else { return }
        let gorunum = ana.items.first { $0.submenu?.title == "View" }?.submenu
            ?? ana.items.dropFirst(3).first?.submenu
        guard let menu = gorunum else { return }
        let o = NSMenuItem(title: String(localized: "Browser"), action: #selector(menudenDegistir(_:)), keyEquivalent: "b")
        o.keyEquivalentModifierMask = [.command, .option]
        o.target = self
        // Tinux kenar çubuğu öğesinin hemen altına (varsa).
        let i = menu.items.firstIndex { $0.keyEquivalent == "o" && $0.keyEquivalentModifierMask == [.command, .option] }
        menu.insertItem(o, at: i.map { $0 + 1 } ?? 0)
        menuOgesi = o
    }

    @objc func menudenDegistir(_ sender: Any?) {
        let w = NSApp.keyWindow ?? NSApp.mainWindow ?? TerminalController.preferredParent?.window
        guard let w else { NSSound.beep(); return }
        degistir(w)
    }

    /// Kullanıcının aç/kapası (⌥⌘B, menü, kenar çubuğu düğmesi): açılınca odak panelde.
    func degistir(_ w: NSWindow) {
        if let p = panel(w), p.acik { gizle(p) } else { _ = ac(w, odakla: true) }
    }

    func acikMi(_ w: NSWindow?) -> Bool { w.flatMap { panel($0) }?.acik ?? false }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(menudenDegistir(_:)) {
            let w = NSApp.keyWindow ?? NSApp.mainWindow
            menuItem.state = (w.flatMap { panel($0) }?.acik ?? false) ? .on : .off
            return w?.windowController is TerminalController || TerminalController.preferredParent != nil
        }
        return true
    }

    // MARK: paneller

    /// Penceresi açık paneller, açılış sırasıyla.
    var tumPaneller: [TarayiciPanel] {
        paneller = paneller.filter { $0.value.konteyner?.window != nil }
        return paneller.values.sorted { $0.no < $1.no }
    }

    var tumu: [TarayiciSekme] { tumPaneller.flatMap(\.sekmeler) }

    func panel(_ w: NSWindow) -> TarayiciPanel? {
        guard let k = w.contentView as? TerminalViewContainer else { return nil }
        return paneller[ObjectIdentifier(k)]
    }

    func sekme(ad: String) -> TarayiciSekme? { Self.sekmeBul(tumu, ad) }

    /// `t3`, `3` ya da etiket.
    static func sekmeBul(_ l: [TarayiciSekme], _ ad: String) -> TarayiciSekme? {
        let s = ad.lowercased()
        return l.first { $0.ad == s || "\($0.no)" == s } ?? l.first { $0.etiket?.lowercased() == s }
    }

    /// Penceredeki paneli göster (yoksa kur).
    func ac(_ w: NSWindow, odakla: Bool) -> TarayiciPanel? {
        guard w.windowController is TerminalController, let k = w.contentView as? TerminalViewContainer else { return nil }
        let p: TarayiciPanel
        if let v = paneller[ObjectIdentifier(k)] {
            p = v
        } else {
            sayac += 1
            p = TarayiciPanel(no: sayac, konteyner: k)
            p.yerles(k.terminalView)
            paneller[ObjectIdentifier(k)] = p
        }
        p.goster(odakla: odakla)
        return p
    }

    func gizle(_ p: TarayiciPanel) { p.gizle() }
    func gizle(_ s: TarayiciSekme) { s.panel?.gizle() }

    func sec(_ s: TarayiciSekme) {
        guard let p = s.panel else { return }
        if !p.acik { p.goster(odakla: false) }
        p.sec(s, odakla: false)
    }

    func yokEt(_ s: TarayiciSekme) {
        secim = secim.filter { $0.value != s.no }
        s.panel?.sekmeKapat(s, kullanici: false)
    }

    // MARK: çağıran

    /// Komutu çağıran bölme: yerelde tty ya da tmux istemcisi; uzakta Tinux'un kendi kaydındaki
    /// (makine, tmux oturumu) eşleşmesi. Bulunamazsa nil (oturum bu Tinux'ta görünmüyor).
    func cagiranYuzeyi(_ c: [String: Any], _ kaynak: TarayiciKaynak) -> Ghostty.SurfaceView? {
        let d = Durum.ortak
        let m = kaynak.makine
        if let s = c["tmux_session"] as? String, !s.isEmpty {
            var adlar: Set<String> = [s]
            if let g = c["tmux_group"] as? String, !g.isEmpty { adlar.insert(g) }
            for sat in d.satirlar where sat.makine == m
                && (sat.o.name == s || sat.o.target == s || sat.o.members.contains(s)) {
                adlar.formUnion([sat.o.target, sat.o.name] + sat.o.members)
            }
            if let y = d.kayit.yuzey(Set(adlar.map { TinuxKayit.anahtar(m, $0) })) { return y }
            if kaynak.yerel, let ttys = c["tmux_client_ttys"] as? [String] {
                for t in ttys { if let y = TinuxAcici.yuzey(tty: t) { return y } }
            }
        }
        if kaynak.yerel, let t = c["tty"] as? String, let y = TinuxAcici.yuzey(tty: t) { return y }
        return nil
    }

    static func cagiranAnahtari(_ c: [String: Any], _ kaynak: TarayiciKaynak) -> String {
        let s = (c["tmux_session"] as? String) ?? (c["tty"] as? String) ?? "?"
        return kaynak.ad + "|" + s
    }

    func cagiranPaneli(_ c: [String: Any], _ kaynak: TarayiciKaynak) -> TarayiciPanel? {
        cagiranYuzeyi(c, kaynak)?.window.flatMap { panel($0) }
    }

    /// Komutun hedef sekmesi. Sıra: `--tab`; bu çağıranın başka bir paneldeki `tab <id>` seçimi;
    /// çağıranın penceresindeki panelin etkin sekmesi; en son kullanılan sekme. `olustur`: hiç yoksa
    /// çağıranın (ya da öndeki) penceresinde paneli aç.
    func hedef(_ c: [String: Any], _ kaynak: TarayiciKaynak, tab: String?, olustur: Bool)
        -> (sekme: TarayiciSekme?, not: String?) {
        if let t = tab, !t.isEmpty {
            guard let s = sekme(ad: t) else {
                let varOlan = tumu.map(\.ad).joined(separator: ", ")
                return (nil, String(localized: "no such browser tab: \(t) (existing: \(varOlan))"))
            }
            return (s, nil)
        }
        let y = cagiranYuzeyi(c, kaynak)
        let w = y?.window
        let kendi = w.flatMap { panel($0) }
        let anahtar = Self.cagiranAnahtari(c, kaynak)
        if let n = secim[anahtar] {
            if let s = tumu.first(where: { $0.no == n }), s.panel !== kendi || kendi == nil { return (s, nil) }
            secim[anahtar] = nil
        }
        if let kendi, let s = kendi.aktif { return (s, nil) }
        if olustur, let w, let p = ac(w, odakla: false) {
            return (p.aktif, nil)
        }
        if let s = tumu.max(by: { $0.sonKullanim < $1.sonKullanim }) {
            let not = y == nil
                ? nil
                : String(localized: "no browser in this session's window; used \(s.ad)")
            return (s, not)
        }
        if olustur {
            let on = NSApp.keyWindow ?? NSApp.mainWindow ?? TerminalController.preferredParent?.window
            guard let on, let p = ac(on, odakla: false) else {
                return (nil, String(localized: "no \(Marka.ad) window; could not open the browser"))
            }
            return (p.aktif, y == nil ? String(localized: "the calling session is not visible in \(Marka.ad); opened in the frontmost window") : nil)
        }
        return (nil, String(localized: "no browser open: first run `\(TarayiciAd.komut) browser open <url>`"))
    }

    /// `tab new`: çağıranın penceresindeki panelde yeni sayfa sekmesi (panel yoksa orada açılır,
    /// ilk sekmesi döner). Çağıranın penceresi bulunamazsa öndeki pencere.
    func yeniSekme(_ c: [String: Any], _ kaynak: TarayiciKaynak) -> (sekme: TarayiciSekme?, not: String?) {
        let y = cagiranYuzeyi(c, kaynak)
        let w = y?.window ?? NSApp.keyWindow ?? NSApp.mainWindow ?? TerminalController.preferredParent?.window
        guard let w else { return (nil, String(localized: "no \(Marka.ad) window")) }
        let not = y == nil ? String(localized: "the calling session is not visible in \(Marka.ad); opened in the frontmost window") : nil
        if let p = panel(w), !p.sekmeler.isEmpty {
            if !p.acik { p.goster(odakla: false) }
            // Boş tek sekme (yeni açılmış panel) yeniden kullanılır.
            if p.sekmeler.count == 1, let s = p.aktif, s.web?.url == nil, s.etiket == nil { return (s, not) }
            return (p.sekmeEkle(arkada: false), not)
        }
        guard let p = ac(w, odakla: false) else { return (nil, String(localized: "no \(Marka.ad) window")) }
        return (p.aktif, not)
    }
}

/// Bir soketin kökeni: bu makine mi, ssh köprüsünün öbür ucu mu.
struct TarayiciKaynak: Sendable {
    let makine: MakineAdi
    let yerel: Bool
    var ad: String { yerel ? "yerel" : makine.rawValue }
}

// MARK: - TerminalViewContainer'a bağlantı

extension TerminalViewContainer {
    @MainActor func tinuxTarayiciPencereyeGirdi() {
        guard window?.windowController is TerminalController else { return }
        TarayiciYonetici.ortak.pencereyeGirdi(self)
    }
}
