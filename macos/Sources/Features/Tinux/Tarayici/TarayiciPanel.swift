// Tinux tarayıcısı: pencerenin (Ghostty'de her sekme ayrı bir NSWindow) terminal alanının
// sağındaki yeniden boyutlanabilir panel. Gerçek WKWebView, kalıcı veri deposu.
//
// Neden bölme değil panel: Ghostty'nin bölme ağacı (`SplitTree<Ghostty.SurfaceView>`) ve onu
// kullanan her yer (odak, kapatma, yeniden boyutlama, sürükle-bırak, durum geri yükleme)
// yaprakların terminal yüzeyi olduğunu varsayıyor. Tarayıcıyı yaprak yapmak yukarı akışın
// onlarca dosyasına dokunmak demekti. Panel terminal görünümünün sağ kısıtını değiştirir
// (kenar çubuğunun sol kısıtla yaptığının aynası); terminalin bölmeleri dokunulmadan kalır.
import AppKit
import WebKit

/// Konsol ve hata kaydı satırı.
struct TarayiciKayit {
    let zaman: Date
    let duzey: String
    let metin: String
}

@MainActor
final class TarayiciPanel: NSView {
    let no: Int
    var ad: String { "t\(no)" }
    /// İsteğe bağlı etiket (`tab new --label docs`).
    var etiket: String?
    weak var konteyner: TerminalViewContainer?

    private(set) var web: WKWebView?
    private let ust = NSView()
    private let baslik = NSTextField(labelWithString: "")
    private let kimlik = NSTextField(labelWithString: "")
    private let adres = NSTextField()
    /// Yalnız doğrulama kancası (TinuxDeneme) için.
    var denemeAdres: NSTextField { adres }
    private let adresKutu = NSView()
    private let geri = TarayiciPanel.dugme("chevron.left", String(localized: "Back"))
    private let ileri = TarayiciPanel.dugme("chevron.right", String(localized: "Forward"))
    private let yenile = TarayiciPanel.dugme("arrow.clockwise", String(localized: "Reload"))
    private let kucult = TarayiciPanel.dugme("minus.magnifyingglass", String(localized: "Zoom Out"))
    private let oran = NSButton(title: "100%", target: nil, action: nil)
    private let buyut = TarayiciPanel.dugme("plus.magnifyingglass", String(localized: "Zoom In"))
    private let denetci = TarayiciPanel.dugme("hammer", String(localized: "Web Inspector"))
    private let kapat = TarayiciPanel.dugme("xmark", String(localized: "Close Browser (⌥⌘B)"))
    /// Çerez eşitleme göstergesi (eşitlendi / eşitleniyor / kapalı / yedek makineye ulaşılamıyor).
    private let esitleEtiket = NSTextField(labelWithString: "")
    private var esitleGozlemi: NSObjectProtocol?
    private let ilerleme = NSView()
    private let ayirici = TarayiciAyirici()
    private let bos = NSTextField(labelWithString: "")
    private var ilerlemeGenislik: NSLayoutConstraint!
    private var genislikKisiti: NSLayoutConstraint!
    private var gozlemler: [NSKeyValueObservation] = []

    /// Aç/kapa değişince (kenar çubuğundaki düğme dinler); nesne: pencere.
    static let durumDegisti = Notification.Name("TinuxTarayiciDurumDegisti")
    private(set) var acik = false {
        didSet { if acik != oldValue { NotificationCenter.default.post(name: Self.durumDegisti, object: window) } }
    }
    var konsol: [TarayiciKayit] = []
    var hatalar: [TarayiciKayit] = []
    /// Sayfadaki süren fetch/XHR sayısı ve son değişim (networkidle için).
    var agSuren = 0
    var agSonDegisim = Date()
    /// Son gezinmenin bitişi ya da hatası (open/navigate beklemesi için).
    var yuklemeNo = 0
    var sonYuklemeHatasi: String?
    var sonKullanim = Date()

    static let minGenislik: CGFloat = 320

    /// Başsız yedek tarayıcının paneli (TarayiciBassiz.swift): pencere yok, kısıt yok; terminal yok.
    let bassiz: Bool

    /// `konteyner` nil: başsız panel (ekranda hiç gösterilmeyen bir pencerenin içeriği).
    init(no: Int, konteyner k: TerminalViewContainer?) {
        self.no = no
        konteyner = k
        bassiz = k == nil
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.backgroundColor = NSColor(tinuxHex: 0x050719).cgColor
        kur()
        // Kenar çubuğu açılıp kapanınca terminal alanı değişir: genişlik yeniden sınırlanır
        // (yoksa çubuk açılınca terminal 0 genişliğe ezilebiliyor).
        kenarGozlemi = NotificationCenter.default.addObserver(
            forName: TinuxKenar.yerlestiBildirimi, object: nil, queue: .main) { [weak self] n in
            MainActor.assumeIsolated {
                guard let self, (n.object as AnyObject?) === self.konteyner else { return }
                self.yenidenSinirla()
            }
        }
    }

    deinit {
        if let g = kenarGozlemi { NotificationCenter.default.removeObserver(g) }
        if let g = esitleGozlemi { NotificationCenter.default.removeObserver(g) }
        if let g = cerceveGozlemi { NotificationCenter.default.removeObserver(g) }
    }
    private var kenarGozlemi: NSObjectProtocol?
    private var cerceveGozlemi: NSObjectProtocol?
    private var sinirlamaBekliyor = false

    /// Pencere boyu değişince (tam ekrandan çıkış, elle boyutlama) da genişlik yeniden sınırlanır.
    private func cerceveyiIzle() {
        guard cerceveGozlemi == nil, let k = konteyner else { return }
        k.postsFrameChangedNotifications = true
        cerceveGozlemi = NotificationCenter.default.addObserver(
            forName: NSView.frameDidChangeNotification, object: k, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.acik, !self.sinirlamaBekliyor else { return }
                self.sinirlamaBekliyor = true
                DispatchQueue.main.async {
                    self.sinirlamaBekliyor = false
                    self.yenidenSinirla()
                }
            }
        }
    }

    /// Açıksa genişliği kalan alana göre yeniden ayarla (tercih edilen genişliğe doğru).
    func yenidenSinirla() {
        guard acik, !bassiz else { return }
        konteyner?.layoutSubtreeIfNeeded()
        let g = sinirla(Self.kayitliGenislik)
        guard g != genislikKisiti.constant else { return }
        genislikKisiti.constant = g
        konteyner?.layoutSubtreeIfNeeded()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    // MARK: yerleşim

    /// Konteynerdeki terminal görünümünün sağ kısıtını panele bağlar (bir kez).
    func yerles(_ terminal: NSView) {
        guard let k = konteyner, superview == nil else { return }
        k.addSubview(self, positioned: .above, relativeTo: terminal)
        // Tinux: terminalin sağ kısıtı konteyner yerine panelin sol kenarına.
        for c in k.constraints where (c.firstItem as? NSView) === terminal && c.firstAttribute == .trailing {
            c.isActive = false
        }
        genislikKisiti = widthAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            terminal.trailingAnchor.constraint(equalTo: leadingAnchor),
            trailingAnchor.constraint(equalTo: k.trailingAnchor),
            topAnchor.constraint(equalTo: k.topAnchor),
            bottomAnchor.constraint(equalTo: k.bottomAnchor),
            genislikKisiti,
        ])
        isHidden = true
    }

    static var kayitliGenislik: CGFloat {
        get { CGFloat(UserDefaults.standard.object(forKey: TarayiciAd.anahtar("genislik")) as? Double ?? 560) }
        set { UserDefaults.standard.set(Double(newValue), forKey: TarayiciAd.anahtar("genislik")) }
    }

    /// Terminal + panel için kalan genişlikte terminale en az ~240 pt bırak (kenar çubuğu açıkken
    /// de); dar pencerede ikiye böl.
    private func sinirla(_ g: CGFloat) -> CGFloat {
        let toplam = (konteyner?.terminalView.frame.width ?? 1000) + (acik ? genislikKisiti.constant : 0)
        var tavan = toplam - 240
        if tavan < Self.minGenislik { tavan = (toplam * 0.5).rounded() }
        return max(min(Self.minGenislik, tavan), min(tavan, g))
    }

    /// Paneli göster. `odakla`: kullanıcı açtıysa adres çubuğu odak alır; ajan açtıysa odak
    /// terminalde kalır (kullanıcı yazarken klavye çalınmaz).
    func goster(odakla: Bool) {
        webHazirla()
        if bassiz { acik = true; return }
        cerceveyiIzle()
        let g = sinirla(Self.kayitliGenislik)
        acik = true
        isHidden = false
        genislikKisiti.constant = g
        konteyner?.layoutSubtreeIfNeeded()
        if odakla, let w = window {
            if web?.url == nil { w.makeFirstResponder(adres) } else { (web as? TarayiciWeb)?.odakVer() }
        }
        if web?.url == nil { bos.isHidden = false }
    }

    func gizle() {
        if bassiz { acik = false; return }
        let odakBizde = window.map { w in (w.firstResponder as? NSView).map { $0.isDescendant(of: self) } ?? false } ?? false
        acik = false
        genislikKisiti.constant = 0
        isHidden = true
        konteyner?.layoutSubtreeIfNeeded()
        if odakBizde, let c = window?.windowController as? BaseTerminalController, let y = c.focusedSurface {
            Ghostty.moveFocus(to: y)
        }
    }

    /// Paneli ve web görünümünü tamamen kaldır (`tab close`).
    func yokEt() {
        gizle()
        web?.stopLoading()
        gozlemler.removeAll()
        web?.configuration.userContentController.removeAllScriptMessageHandlers()
        web?.removeFromSuperview()
        web = nil
    }

    func ayiriciSuruklendi(_ dx: CGFloat, bitti: Bool) {
        let g = sinirla(genislikKisiti.constant - dx)
        genislikKisiti.constant = g
        if bitti { Self.kayitliGenislik = g }
    }

    // MARK: görünüm

    private static func dugme(_ simge: String, _ ipucu: String) -> NSButton {
        let b = NSButton(image: NSImage(systemSymbolName: simge, accessibilityDescription: ipucu) ?? NSImage(),
                         target: nil, action: nil)
        b.isBordered = false
        b.bezelStyle = .regularSquare
        b.contentTintColor = NSColor(tinuxHex: 0xe0e0e0, alfa: 0.75)
        b.toolTip = ipucu
        b.translatesAutoresizingMaskIntoConstraints = false
        b.widthAnchor.constraint(equalToConstant: 22).isActive = true
        b.heightAnchor.constraint(equalToConstant: 22).isActive = true
        return b
    }

    private func kur() {
        let metin = NSColor(tinuxHex: 0xe0e0e0)
        ust.wantsLayer = true
        ust.layer?.backgroundColor = NSColor(tinuxHex: 0x080b21).cgColor
        ust.translatesAutoresizingMaskIntoConstraints = false
        addSubview(ust)

        baslik.font = .systemFont(ofSize: 11, weight: .medium)
        baslik.textColor = metin.withAlphaComponent(0.7)
        baslik.lineBreakMode = .byTruncatingTail
        baslik.translatesAutoresizingMaskIntoConstraints = false
        baslik.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        kimlik.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
        kimlik.textColor = NSColor(tinuxHex: 0x67b5ed, alfa: 0.8)
        kimlik.stringValue = ad
        kimlik.toolTip = String(localized: "Agents select this browser with `\(TarayiciAd.komut) browser --tab \(ad)`")
        kimlik.translatesAutoresizingMaskIntoConstraints = false

        adres.placeholderString = String(localized: "Address or search")
        adres.font = .systemFont(ofSize: 12)
        adres.textColor = metin
        adres.drawsBackground = false
        adres.isBordered = false
        adres.focusRingType = .none
        adresKutu.wantsLayer = true
        adresKutu.layer?.backgroundColor = NSColor(tinuxHex: 0x0e142b).cgColor
        adresKutu.layer?.cornerRadius = 5
        adresKutu.translatesAutoresizingMaskIntoConstraints = false
        adresKutu.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        adresKutu.addSubview(adres)
        adres.cell?.usesSingleLineMode = true
        adres.cell?.lineBreakMode = .byTruncatingTail
        adres.target = self
        adres.action = #selector(adresGirildi)
        adres.translatesAutoresizingMaskIntoConstraints = false
        adres.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        oran.isBordered = false
        oran.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        oran.contentTintColor = metin.withAlphaComponent(0.6)
        oran.toolTip = String(localized: "Reset Zoom")
        oran.translatesAutoresizingMaskIntoConstraints = false
        oran.widthAnchor.constraint(equalToConstant: 36).isActive = true

        for (b, s) in [(geri, #selector(geriGit)), (ileri, #selector(ileriGit)), (yenile, #selector(yenileDur)),
                       (kucult, #selector(uzaklastir)), (buyut, #selector(yakinlastir)), (oran, #selector(sifirla)),
                       (denetci, #selector(denetciAc)), (kapat, #selector(kapatBasildi))] {
            b.target = self
            b.action = s
        }

        esitleEtiket.font = .systemFont(ofSize: 10)
        esitleEtiket.translatesAutoresizingMaskIntoConstraints = false
        esitleEtiket.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
        esitleGuncelle()
        esitleGozlemi = NotificationCenter.default.addObserver(
            forName: TarayiciEsitleme.durumDegisti, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.esitleGuncelle() }
        }
        let satir1 = NSStackView(views: [kimlik, baslik, NSView(), esitleEtiket, kapat])
        satir1.orientation = .horizontal
        satir1.spacing = 6
        satir1.translatesAutoresizingMaskIntoConstraints = false
        let satir2 = NSStackView(views: [geri, ileri, yenile, adresKutu, kucult, oran, buyut, denetci])
        satir2.orientation = .horizontal
        satir2.spacing = 4
        satir2.translatesAutoresizingMaskIntoConstraints = false
        ust.addSubview(satir1)
        ust.addSubview(satir2)

        ilerleme.wantsLayer = true
        ilerleme.layer?.backgroundColor = NSColor(tinuxHex: 0x67b5ed).cgColor
        ilerleme.translatesAutoresizingMaskIntoConstraints = false
        ilerleme.isHidden = true
        ust.addSubview(ilerleme)

        let cizgi = NSView()
        cizgi.wantsLayer = true
        cizgi.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.07).cgColor
        cizgi.translatesAutoresizingMaskIntoConstraints = false
        addSubview(cizgi)

        bos.stringValue = String(localized: "Type an address, or tell your agent:") + "\n\(TarayiciAd.komut) browser open <url>"
        bos.alignment = .center
        bos.font = .systemFont(ofSize: 12)
        bos.textColor = metin.withAlphaComponent(0.4)
        bos.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bos)

        ayirici.panel = self
        ayirici.translatesAutoresizingMaskIntoConstraints = false
        addSubview(ayirici)

        ilerlemeGenislik = ilerleme.widthAnchor.constraint(equalToConstant: 0)
        NSLayoutConstraint.activate([
            ust.topAnchor.constraint(equalTo: topAnchor),
            ust.leadingAnchor.constraint(equalTo: leadingAnchor),
            ust.trailingAnchor.constraint(equalTo: trailingAnchor),
            satir1.topAnchor.constraint(equalTo: ust.topAnchor, constant: 5),
            satir1.leadingAnchor.constraint(equalTo: ust.leadingAnchor, constant: 10),
            satir1.trailingAnchor.constraint(equalTo: ust.trailingAnchor, constant: -8),
            satir1.heightAnchor.constraint(equalToConstant: 20),
            satir2.topAnchor.constraint(equalTo: satir1.bottomAnchor, constant: 3),
            satir2.leadingAnchor.constraint(equalTo: ust.leadingAnchor, constant: 8),
            satir2.trailingAnchor.constraint(equalTo: ust.trailingAnchor, constant: -8),
            satir2.heightAnchor.constraint(equalToConstant: 24),
            adresKutu.heightAnchor.constraint(equalToConstant: 22),
            adres.leadingAnchor.constraint(equalTo: adresKutu.leadingAnchor, constant: 7),
            adres.trailingAnchor.constraint(equalTo: adresKutu.trailingAnchor, constant: -7),
            adres.centerYAnchor.constraint(equalTo: adresKutu.centerYAnchor),
            ust.bottomAnchor.constraint(equalTo: satir2.bottomAnchor, constant: 6),
            ilerleme.leadingAnchor.constraint(equalTo: ust.leadingAnchor),
            ilerleme.bottomAnchor.constraint(equalTo: ust.bottomAnchor),
            ilerleme.heightAnchor.constraint(equalToConstant: 2),
            ilerlemeGenislik,
            cizgi.leadingAnchor.constraint(equalTo: leadingAnchor),
            cizgi.topAnchor.constraint(equalTo: topAnchor),
            cizgi.bottomAnchor.constraint(equalTo: bottomAnchor),
            cizgi.widthAnchor.constraint(equalToConstant: 1),
            bos.centerXAnchor.constraint(equalTo: centerXAnchor),
            bos.centerYAnchor.constraint(equalTo: centerYAnchor),
            ayirici.leadingAnchor.constraint(equalTo: leadingAnchor),
            ayirici.topAnchor.constraint(equalTo: topAnchor),
            ayirici.bottomAnchor.constraint(equalTo: bottomAnchor),
            ayirici.widthAnchor.constraint(equalToConstant: 5),
        ])
        guncelle()
    }

    // MARK: web görünümü

    /// Paylaşılan yapılandırma: varsayılan (kalıcı) veri deposu, girişler uygulama kapanınca kalır.
    private func webHazirla() {
        guard web == nil else { return }
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = bassiz ? TarayiciBassiz.veriDeposu : .default()
        if bassiz { TarayiciBassiz.ayarla(cfg.preferences) }
        cfg.preferences.javaScriptCanOpenWindowsAutomatically = true
        cfg.preferences.setValue(true, forKey: "developerExtrasEnabled")
        let ucc = cfg.userContentController
        ucc.addUserScript(WKUserScript(source: TarayiciJS.sayfaKancasi, injectionTime: .atDocumentStart,
                                       forMainFrameOnly: false, in: .page))
        ucc.add(TarayiciMesajKopru(self), contentWorld: .page, name: "tinuxKonsol")
        let w = TarayiciWeb(frame: .zero, configuration: cfg)
        w.translatesAutoresizingMaskIntoConstraints = false
        w.navigationDelegate = self
        w.uiDelegate = self
        w.allowsBackForwardNavigationGestures = true
        w.allowsMagnification = true
        if #available(macOS 13.3, *) { w.isInspectable = true }
        w.underPageBackgroundColor = NSColor(tinuxHex: 0x050719)
        addSubview(w, positioned: .below, relativeTo: ayirici)
        NSLayoutConstraint.activate([
            w.topAnchor.constraint(equalTo: ust.bottomAnchor),
            w.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 1),
            w.trailingAnchor.constraint(equalTo: trailingAnchor),
            w.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        web = w
        if bassiz { layoutSubtreeIfNeeded() }
        let g: (WKWebView) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.guncelle() } }
        gozlemler = [
            w.observe(\.title) { v, _ in g(v) },
            w.observe(\.url) { v, _ in g(v) },
            w.observe(\.isLoading) { v, _ in g(v) },
            w.observe(\.estimatedProgress) { v, _ in g(v) },
            w.observe(\.canGoBack) { v, _ in g(v) },
            w.observe(\.canGoForward) { v, _ in g(v) },
        ]
        guncelle()
    }

    private func esitleGuncelle() {
        guard !bassiz, let e = TarayiciEsitleme.ortak else { esitleEtiket.isHidden = true; return }
        esitleEtiket.isHidden = false
        let (metin, renk): (String, NSColor)
        switch e.gosterge {
        case .esitlendi: (metin, renk) = ("⇅ " + String(localized: "synced"), NSColor(tinuxHex: 0x7fd18b, alfa: 0.85))
        case .esitleniyor, .bekliyor: (metin, renk) = ("⇅ " + String(localized: "syncing"), NSColor(tinuxHex: 0x67b5ed, alfa: 0.85))
        case .kapali: (metin, renk) = ("⇅ " + String(localized: "off"), NSColor(tinuxHex: 0xe0e0e0, alfa: 0.4))
        case .ulasilamiyor: (metin, renk) = ("⇅ " + String(localized: "can't reach \(TarayiciEsitleme.yedekMakinesi?.gorunenAd ?? "?")"), NSColor(tinuxHex: 0xf0a35e, alfa: 0.9))
        }
        esitleEtiket.stringValue = metin
        esitleEtiket.textColor = renk
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        esitleEtiket.toolTip = String(localized: "Cookie sync: \(e.durumMetni)\nLast sync: \(e.sonEsitleme.map { f.string(from: $0) } ?? String(localized: "not yet"))\n`\(TarayiciAd.komut) browser sync status`")
    }

    func guncelle() {
        let w = web
        baslik.stringValue = w?.title.flatMap { $0.isEmpty ? nil : $0 } ?? (w?.url?.host ?? String(localized: "Browser"))
        baslik.toolTip = w?.title
        kimlik.stringValue = etiket.map { "\(ad) · \($0)" } ?? ad
        if adres.currentEditor() == nil { adres.stringValue = w?.url?.absoluteString ?? "" }
        geri.isEnabled = w?.canGoBack ?? false
        ileri.isEnabled = w?.canGoForward ?? false
        let yukleniyor = w?.isLoading ?? false
        yenile.image = NSImage(systemSymbolName: yukleniyor ? "xmark" : "arrow.clockwise", accessibilityDescription: nil)
        yenile.toolTip = yukleniyor ? String(localized: "Stop") : String(localized: "Reload")
        ilerleme.isHidden = !yukleniyor
        ilerlemeGenislik.constant = (ust.bounds.width) * CGFloat(max(0.05, w?.estimatedProgress ?? 0))
        oran.title = "\(Int(((w?.pageZoom ?? 1) * 100).rounded()))%"
        bos.isHidden = w?.url != nil
    }

    // MARK: eylemler

    @objc private func adresGirildi() {
        let s = adres.stringValue.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty, let u = Self.adresCoz(s) else { return }
        yukle(u)
        (web as? TarayiciWeb)?.odakVer()
    }

    /// "example.com" → https, "localhost:3000" → http, boşluklu metin → arama.
    static func adresCoz(_ s: String) -> URL? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return nil }
        if t == "about:blank" { return URL(string: t) }
        if let u = URL(string: t), let sc = u.scheme?.lowercased(), ["http", "https", "file", "about", "data"].contains(sc) {
            return u
        }
        let yerel = t.hasPrefix("localhost") || t.hasPrefix("127.") || t.hasPrefix("[::1]") || t.hasPrefix("0.0.0.0")
        if !t.contains(" "), t.contains(".") || t.contains(":") || yerel {
            return URL(string: (yerel ? "http://" : "https://") + t)
        }
        var c = URLComponents(string: "https://duckduckgo.com/")!
        c.queryItems = [URLQueryItem(name: "q", value: t)]
        return c.url
    }

    func yukle(_ u: URL) {
        webHazirla()
        sonYuklemeHatasi = nil
        if u.isFileURL { web?.loadFileURL(u, allowingReadAccessTo: u.deletingLastPathComponent()) }
        else { web?.load(URLRequest(url: u)) }
        guncelle()
    }

    @objc private func geriGit() { web?.goBack() }
    @objc private func ileriGit() { web?.goForward() }
    /// ⌘L: adres çubuğu, metin seçili.
    func adresOdakla() {
        guard let w = window else { return }
        w.makeFirstResponder(adres)
        adres.currentEditor()?.selectAll(nil)
    }

    /// ⌘R
    func sayfayiYenile() {
        if TarayiciWeb.denemeGunlugu { print("DENE kısayol: yenile") }
        web?.reload()
    }

    @objc private func yenileDur() { if web?.isLoading == true { web?.stopLoading() } else { web?.reload() } }
    @objc private func uzaklastir() { yakinlik(-0.1) }
    @objc private func yakinlastir() { yakinlik(0.1) }
    @objc private func sifirla() { web?.pageZoom = 1; guncelle() }
    @objc private func kapatBasildi() { TarayiciYonetici.ortak.gizle(self) }

    func yakinlik(_ d: CGFloat) {
        guard let w = web else { return }
        w.pageZoom = min(3, max(0.3, ((w.pageZoom + d) * 10).rounded() / 10))
        guncelle()
    }

    /// Web Denetçisi. Kamuya açık bir "aç" API'si yok: WebKit'in `_inspector` nesnesi varsa onun
    /// `show`u; yoksa sağ tık → "Öğeyi Denetle" (isInspectable açık) yolu söylenir.
    @objc func denetciAc() {
        guard let w = web else { return }
        let sec = NSSelectorFromString("_inspector")
        if w.responds(to: sec), let i = w.perform(sec)?.takeUnretainedValue() as? NSObject,
           i.responds(to: NSSelectorFromString("show")) {
            i.perform(NSSelectorFromString("show"))
        } else {
            NSSound.beep()
            baslik.stringValue = String(localized: "Inspector: right-click the page → Inspect Element")
        }
    }

    // MARK: konsol

    func kaydet(_ m: [String: Any]) {
        let t = m["t"] as? String ?? ""
        let metin = m["m"] as? String ?? ""
        switch t {
        case "konsol":
            konsol.append(TarayiciKayit(zaman: Date(), duzey: m["l"] as? String ?? "log", metin: metin))
            if konsol.count > 500 { konsol.removeFirst(konsol.count - 500) }
        case "hata":
            hatalar.append(TarayiciKayit(zaman: Date(), duzey: "error", metin: metin))
            if hatalar.count > 200 { hatalar.removeFirst(hatalar.count - 200) }
        case "ag":
            agSuren = max(0, m["n"] as? Int ?? 0)
            agSonDegisim = Date()
        default: break
        }
    }
}

// MARK: - gezinme ve UI temsilcisi

extension TarayiciPanel: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        agSuren = 0
        agSonDegisim = Date()
        guncelle()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        yuklemeNo += 1
        guncelle()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        yuklemeBasarisiz(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        yuklemeBasarisiz(error)
    }

    private func yuklemeBasarisiz(_ e: Error) {
        let ns = e as NSError
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
        sonYuklemeHatasi = ns.localizedDescription
        hatalar.append(TarayiciKayit(zaman: Date(), duzey: "error", metin: String(localized: "Failed to load: \(ns.localizedDescription)")))
        yuklemeNo += 1
        guncelle()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        hatalar.append(TarayiciKayit(zaman: Date(), duzey: "error", metin: String(localized: "The page process crashed; reloading")))
        webView.reload()
    }

    /// target=_blank ve window.open: aynı panelde açılır.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let u = navigationAction.request.url { webView.load(URLRequest(url: u)) }
        return nil
    }

    // JS iletişim kutuları ajanı kilitlemesin: hemen yanıtlanır, konsola yazılır.
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        konsol.append(TarayiciKayit(zaman: Date(), duzey: "dialog", metin: "alert: \(message)"))
        completionHandler()
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        konsol.append(TarayiciKayit(zaman: Date(), duzey: "dialog", metin: String(localized: "confirm (accepted): \(message)")))
        completionHandler(true)
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        konsol.append(TarayiciKayit(zaman: Date(), duzey: "dialog", metin: String(localized: "prompt (default answer): \(prompt)")))
        completionHandler(defaultText)
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        if bassiz { completionHandler(nil); return }   // başsızda dosya seçici yok
        let p = NSOpenPanel()
        p.allowsMultipleSelection = parameters.allowsMultipleSelection
        p.canChooseDirectories = parameters.allowsDirectories
        if let w = window {
            p.beginSheetModal(for: w) { r in completionHandler(r == .OK ? p.urls : nil) }
        } else {
            completionHandler(nil)
        }
    }
}

/// WKUserContentController betik işleyicisini güçlü tutar; panel döngüye girmesin diye zayıf aracı.
/// Ajanın sürdüğü web görünümü pencerenin klavye odağını kendiliğinden ALMAZ: sayfadaki
/// `el.focus()` (ajanın click/type/fill/focus komutları ya da sayfanın kendi betikleri)
/// WebKit'te web görünümünü ilk yanıtlayıcı yapıyor ve kullanıcının terminale yazdığı tuşlar
/// sayfaya gidiyordu. İlk yanıtlayıcı olmak yalnız kullanıcının bu görünüme fareyle
/// tıklamasıyla ya da açık bir kullanıcı eylemiyle (adres çubuğunda Enter, `odakVer`) olur.
final class TarayiciWeb: WKWebView {
    static let denemeGunlugu = ProcessInfo.processInfo.environment["TINUX_DENE"] != nil
    private var izin = false

    /// Kullanıcı eylemiyle odak ver (adres çubuğu, menü).
    func odakVer() {
        izin = true
        window?.makeFirstResponder(self)
        izin = false
    }

    /// Pencere düzeyinde kapı (TerminalWindow.makeFirstResponder): istek web görünümüne ise ve
    /// kullanıcıdan gelmiyorsa geri çevrilir. Burada çevrilmeli: becomeFirstResponder'da
    /// reddetmek geç, o anda terminal odağı çoktan bırakmış olur (pencere kendisi kalır).
    static func reddet(_ r: NSResponder?) -> Bool {
        guard let v = r as? NSView else { return false }
        var x: NSView? = v
        while let s = x, !(s is TarayiciWeb) { x = s.superview }
        guard let web = x as? TarayiciWeb else { return false }
        let red = !(web.izin || web.kullaniciTikladi())
        if denemeGunlugu { print("DENE reddet: \(type(of: v)) olay=\(NSApp.currentEvent.map { "\($0.type.rawValue)" } ?? "-") → \(red ? "reddedildi" : "izin")") }
        return red
    }

    /// Şu an işlenen olay bu görünümün içine bir fare basışı mı?
    fileprivate func kullaniciTikladi() -> Bool {
        guard let e = NSApp.currentEvent, e.window === window else { return false }
        switch e.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            let p = convert(e.locationInWindow, from: nil)
            return bounds.contains(p)
        case .keyDown:
            // Klavyeyle panelin içinden (adres çubuğundan Tab) geçiş.
            guard let r = window?.firstResponder as? NSView, let panel = superview else { return false }
            return r.isDescendant(of: panel)
        default:
            return false
        }
    }
}

/// Panel odaktayken düzenleme kısayolları.
///
/// Ghostty ⌘C/⌘V/⌘Z'yi "performable" bağ olarak tanımlar; performable bağlar ters haritaya
/// girmez (Binding.zig, `reverse`), bu yüzden Düzen menüsündeki Kes/Kopyala/Yapıştır/Geri Al/
/// Yinele öğelerinin tuş karşılığı boştur. Terminal bu tuşları kendi keyDown'unda işler; menüye
/// güvenen adres çubuğu (alan düzenleyicisi) ve WKWebView ise hiçbir yere gönderemez. Burada,
/// yalnız ilk yanıtlayıcı bir tarayıcı panelinin içindeyken, tuş menünün yapacağı standart
/// eyleme çevrilir. Terminal odaktayken hiçbir şeye dokunulmaz.
@MainActor
enum TarayiciKisayol {
    private static var izleyici: Any?

    static func basla() {
        guard izleyici == nil else { return }
        izleyici = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            MainActor.assumeIsolated { isle(e) ? nil : e }
        }
    }

    /// Olayın penceresinde ilk yanıtlayıcı bir panelin içindeyse o panel.
    static func odaktakiPanel(_ w: NSWindow?) -> TarayiciPanel? {
        var v = w?.firstResponder as? NSView
        while let x = v, !(x is TarayiciPanel) { v = x.superview }
        return v as? TarayiciPanel
    }

    @discardableResult
    static func isle(_ e: NSEvent) -> Bool {
        let m = e.modifierFlags.intersection([.command, .shift, .option, .control])
        guard m == .command || m == [.command, .shift],
              let w = e.window, let panel = odaktakiPanel(w),
              let r = w.firstResponder,
              let h = e.charactersIgnoringModifiers?.lowercased() else { return false }
        let eylem: Selector?
        switch (h, m == .command) {
        case ("x", true): eylem = #selector(NSText.cut(_:))
        case ("c", true): eylem = #selector(NSText.copy(_:))
        case ("v", true): eylem = #selector(NSText.paste(_:))
        case ("a", true): eylem = #selector(NSText.selectAll(_:))
        case ("z", true): eylem = Selector(("undo:"))
        case ("z", false): eylem = Selector(("redo:"))
        case ("l", true): panel.adresOdakla(); return true
        case ("r", true): panel.sayfayiYenile(); return true
        default: eylem = nil
        }
        guard let eylem else { return false }
        if ProcessInfo.processInfo.environment["TINUX_DENE_KURU"] != nil, h == "c" || h == "x" {
            print("DENE kısayol (kuru): \(NSStringFromSelector(eylem)) → \(type(of: r))"); return true
        }
        // Zincirde yanıtlayan yoksa (ör. geri alınacak bir şey yok) tuş yine yutulur: terminale
        // ya da başka bir bağa düşmesin.
        // Anahtar pencerede menünün yolu (ilk yanıtlayıcı → pencere → temsilciler); değilse
        // (doğrulama kancası, kilitli ekran) yalnız yanıtlayıcı zinciri.
        let oldu = w.isKeyWindow ? NSApp.sendAction(eylem, to: nil, from: nil) : r.tryToPerform(eylem, with: nil)
        if TarayiciWeb.denemeGunlugu { print("DENE kısayol: \(NSStringFromSelector(eylem)) → \(type(of: r)) \(oldu ? "yapıldı" : "yanıtlayan yok")") }
        return true
    }
}

final class TarayiciMesajKopru: NSObject, WKScriptMessageHandler {
    weak var panel: TarayiciPanel?
    init(_ p: TarayiciPanel) { panel = p }

    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let m = message.body as? [String: Any] else { return }
        MainActor.assumeIsolated { panel?.kaydet(m) }
    }
}

/// Panelin sol kenarı: sürükleyerek genişlik.
final class TarayiciAyirici: NSView {
    weak var panel: TarayiciPanel?
    private var son: CGFloat = 0

    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
    override func mouseDown(with e: NSEvent) { son = e.locationInWindow.x }
    override func mouseDragged(with e: NSEvent) {
        let x = e.locationInWindow.x
        MainActor.assumeIsolated { panel?.ayiriciSuruklendi(x - son, bitti: false) }
        son = x
    }
    override func mouseUp(with e: NSEvent) {
        MainActor.assumeIsolated { panel?.ayiriciSuruklendi(0, bitti: true) }
    }
}
