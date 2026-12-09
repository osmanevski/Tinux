// Tinux tarayıcısı: pencerenin (Ghostty'de her sekme ayrı bir NSWindow) terminal alanının
// sağındaki yeniden boyutlanabilir panel. Üstte sayfa sekmeleri şeridi; her sekme gerçek bir
// WKWebView (TarayiciSekme.swift), hepsi aynı kalıcı veri deposunda.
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
    /// Panelin sırası (yalnız iç düzen; ajanlar sekmeleri `t1`, `t2` … ile seçer).
    let no: Int
    weak var konteyner: TerminalViewContainer?

    /// Sayfa sekmeleri, şeritteki sırayla. Panel gösterilince en az bir tane vardır.
    private(set) var sekmeler: [TarayiciSekme] = []
    private(set) var aktif: TarayiciSekme?
    /// Etkin sekmenin web görünümü.
    var web: TarayiciWeb? { aktif?.web }
    private let ust = NSView()
    private let serit = TarayiciSekmeSeridi()
    private let arti = TarayiciPanel.dugme("plus", String(localized: "New Tab"))
    private let adres = NSTextField()
    /// Yalnız doğrulama kancası (TinuxDeneme) için.
    var denemeAdres: NSTextField { adres }
    var denemeSerit: TarayiciSekmeSeridi { serit }
    var denemeArti: NSButton { arti }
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
    /// Boş sekmede (adres yok) web görünümünün önündeki zemin ve ipucu; web görünümleri hep altında.
    private let bosZemin = NSView()
    private var ilerlemeGenislik: NSLayoutConstraint!
    private var genislikKisiti: NSLayoutConstraint!

    /// Aç/kapa değişince (kenar çubuğundaki düğme dinler); nesne: pencere.
    static let durumDegisti = Notification.Name("TinuxTarayiciDurumDegisti")
    private(set) var acik = false {
        didSet { if acik != oldValue { NotificationCenter.default.post(name: Self.durumDegisti, object: window) } }
    }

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
        if sekmeler.isEmpty { sekmeEkle(arkada: false) }
        if bassiz { acik = true; return }
        cerceveyiIzle()
        let g = sinirla(Self.kayitliGenislik)
        acik = true
        isHidden = false
        genislikKisiti.constant = g
        konteyner?.layoutSubtreeIfNeeded()
        if odakla, let w = window {
            if web?.url == nil { w.makeFirstResponder(adres) } else { web?.odakVer() }
        }
        guncelle()
    }

    func gizle(odakPaneldeydi: Bool? = nil) {
        if bassiz { acik = false; return }
        let odakBizde = odakPaneldeydi ?? self.odakBizde
        acik = false
        genislikKisiti.constant = 0
        isHidden = true
        konteyner?.layoutSubtreeIfNeeded()
        if odakBizde, let c = window?.windowController as? BaseTerminalController, let y = c.focusedSurface {
            Ghostty.moveFocus(to: y)
        }
    }

    /// Paneli ve bütün sekmelerini tamamen kaldır (başsız yedekte `tab close`).
    func yokEt() {
        gizle()
        for s in sekmeler { s.kapat() }
        sekmeler.removeAll()
        aktif = nil
    }

    // MARK: sekmeler

    /// Yeni sayfa sekmesi. `arkada`: etkin sekme değişmez (⌘-tık); `yanina`: o sekmenin sağına
    /// (açılır pencere, ⌘-tık), yoksa sona. `yapilandirma`: WebKit'in açılır pencere yapılandırması.
    @discardableResult
    func sekmeEkle(yapilandirma: WKWebViewConfiguration? = nil, arkada: Bool, yanina: TarayiciSekme? = nil) -> TarayiciSekme {
        let s = TarayiciSekme(panel: self, yapilandirma: yapilandirma)
        if let y = yanina, let i = sekmeler.firstIndex(where: { $0 === y }) {
            // Aynı sekmeden art arda açılanlar sırayla dizilsin: açanın sağındaki "açtıkları"nın sonuna.
            var j = i + 1
            while j < sekmeler.count, sekmeler[j].acan === y { j += 1 }
            s.acan = y
            sekmeler.insert(s, at: j)
        } else {
            sekmeler.append(s)
        }
        if let w = s.web {
            w.isHidden = true
            addSubview(w, positioned: .below, relativeTo: bosZemin)
            NSLayoutConstraint.activate([
                w.topAnchor.constraint(equalTo: ust.bottomAnchor),
                w.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 1),
                w.trailingAnchor.constraint(equalTo: trailingAnchor),
                w.bottomAnchor.constraint(equalTo: bottomAnchor),
            ])
        }
        if bassiz { layoutSubtreeIfNeeded() }
        if arkada && aktif != nil { seritGuncelle() } else { sec(s, odakla: false) }
        return s
    }

    /// Klavye odağı bu panelin içinde mi.
    private var odakBizde: Bool {
        window.map { w in (w.firstResponder as? NSView).map { $0.isDescendant(of: self) } ?? false } ?? false
    }

    /// Etkin sekmeyi değiştir. `odakla`: kullanıcı tıkladı (klavye odağı sayfaya ya da boşsa adres
    /// çubuğuna). Ajan seçince odak yalnız zaten paneldeyse yeni sekmenin sayfasına taşınır,
    /// terminalden alınmaz. `odakPaneldeydi`: kapanan sekmenin görünümü kalkmadan önceki durum.
    func sec(_ s: TarayiciSekme, odakla: Bool, odakPaneldeydi: Bool? = nil) {
        guard sekmeler.contains(where: { $0 === s }) else { return }
        let odakBizde = odakPaneldeydi ?? self.odakBizde
        let eski = aktif
        aktif = s
        s.sonKullanim = Date()
        s.web?.isHidden = false
        if let e = eski, e !== s { e.web?.isHidden = true }
        // Kullanıcı sekmeye tıkladıysa yarım kalan adres düzenlemesi biter (yeni sekmenin adresi
        // görünsün); ajan değiştirdiyse kullanıcının yazdığına dokunulmaz.
        if odakla, adres.currentEditor() != nil { window?.makeFirstResponder(nil) }
        guncelle()
        guard acik, let w = window else { return }
        if odakla {
            if s.web?.url == nil { w.makeFirstResponder(adres) } else { s.web?.odakVer() }
        } else if odakBizde && eski !== s && adres.currentEditor() == nil {
            // Odak paneldeydi (sayfada): yeni etkin sayfaya geçer. Açılır pencereden doğan sekmenin
            // adresi henüz yok; yine de sayfaya (adres çubuğuna değil).
            s.web?.odakVer()
        }
    }

    /// Sekmeyi kapat. Son sekme kapanınca yerine boş bir sekme açılır; `kullanici` değilse (ajanın
    /// `tab close`'u) panel de gizlenir (eskiden panel kapanırdı).
    func sekmeKapat(_ s: TarayiciSekme, kullanici: Bool) {
        guard let i = sekmeler.firstIndex(where: { $0 === s }) else { return }
        let odakBizde = self.odakBizde
        let etkindi = aktif === s
        sekmeler.remove(at: i)
        for x in sekmeler where x.acan === s { x.acan = nil }
        s.kapat()
        if sekmeler.isEmpty {
            aktif = nil
            let yeni = sekmeEkle(arkada: false)
            if !kullanici { gizle(odakPaneldeydi: odakBizde) } else { sec(yeni, odakla: true) }
            return
        }
        if etkindi {
            // Safari gibi: açan sekmeye dön (hâlâ açıksa), yoksa sağdaki, o da yoksa soldaki.
            let sonraki = s.acan.flatMap { a in sekmeler.first { $0 === a } } ?? sekmeler[min(i, sekmeler.count - 1)]
            aktif = nil
            sec(sonraki, odakla: odakBizde && kullanici, odakPaneldeydi: odakBizde)
        } else {
            seritGuncelle()
        }
    }

    /// Bir sekmenin başlığı/adresi/yüklemesi değişti.
    func sekmeDegisti(_ s: TarayiciSekme) {
        if s === aktif { guncelle() } else { seritGuncelle() }
    }

    /// Etkin sekmede aç (sürüm notları vb.).
    func yukle(_ u: URL) {
        if sekmeler.isEmpty { sekmeEkle(arkada: false) }
        aktif?.yukle(u)
    }

    @objc private func artiBasildi() {
        let s = sekmeEkle(arkada: false)
        sec(s, odakla: true)
    }

    private func seritGuncelle() {
        serit.guncelle(sekmeler.map { s in
            TarayiciSekmeSeridi.Oge(no: s.no, ad: s.ad, etiket: s.etiket, baslik: s.baslik,
                                    ipucu: [s.ad + (s.etiket.map { " · \($0)" } ?? ""), s.web?.title, s.web?.url?.absoluteString]
                                        .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n"),
                                    etkin: s === aktif, yukleniyor: s.web?.isLoading ?? false)
        })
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

        serit.translatesAutoresizingMaskIntoConstraints = false
        serit.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        serit.setContentHuggingPriority(.defaultLow, for: .horizontal)
        serit.secildi = { [weak self] no in
            guard let self, let s = self.sekmeler.first(where: { $0.no == no }) else { return }
            self.sec(s, odakla: true)
        }
        serit.kapatildi = { [weak self] no in
            guard let self, let s = self.sekmeler.first(where: { $0.no == no }) else { return }
            self.sekmeKapat(s, kullanici: true)
        }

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
                       (denetci, #selector(denetciAc)), (kapat, #selector(kapatBasildi)), (arti, #selector(artiBasildi))] {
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
        let satir1 = NSStackView(views: [serit, arti, esitleEtiket, kapat])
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
        bosZemin.wantsLayer = true
        bosZemin.layer?.backgroundColor = NSColor(tinuxHex: 0x050719).cgColor
        bosZemin.translatesAutoresizingMaskIntoConstraints = false
        addSubview(bosZemin)
        bosZemin.addSubview(bos)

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
            bosZemin.topAnchor.constraint(equalTo: ust.bottomAnchor),
            bosZemin.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 1),
            bosZemin.trailingAnchor.constraint(equalTo: trailingAnchor),
            bosZemin.bottomAnchor.constraint(equalTo: bottomAnchor),
            bos.centerXAnchor.constraint(equalTo: bosZemin.centerXAnchor),
            bos.centerYAnchor.constraint(equalTo: bosZemin.centerYAnchor),
            ayirici.leadingAnchor.constraint(equalTo: leadingAnchor),
            ayirici.topAnchor.constraint(equalTo: topAnchor),
            ayirici.bottomAnchor.constraint(equalTo: bottomAnchor),
            ayirici.widthAnchor.constraint(equalToConstant: 5),
        ])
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

    /// Etkin sekmenin kabuğu (adres, düğmeler, yükleme çizgisi) ve şerit.
    func guncelle() {
        seritGuncelle()
        let w = web
        if adres.currentEditor() == nil { adres.stringValue = w?.url?.absoluteString ?? "" }
        geri.isEnabled = w?.canGoBack ?? false
        ileri.isEnabled = w?.canGoForward ?? false
        let yukleniyor = w?.isLoading ?? false
        yenile.image = NSImage(systemSymbolName: yukleniyor ? "xmark" : "arrow.clockwise", accessibilityDescription: nil)
        yenile.toolTip = yukleniyor ? String(localized: "Stop") : String(localized: "Reload")
        ilerleme.isHidden = !yukleniyor
        ilerlemeGenislik.constant = (ust.bounds.width) * CGFloat(max(0.05, w?.estimatedProgress ?? 0))
        oran.title = "\(Int(((w?.pageZoom ?? 1) * 100).rounded()))%"
        bosZemin.isHidden = w?.url != nil
    }

    // MARK: eylemler

    @objc private func adresGirildi() {
        let s = adres.stringValue.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty, let u = Self.adresCoz(s) else { return }
        yukle(u)
        web?.odakVer()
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
            adres.window?.makeFirstResponder(nil)
            adres.stringValue = String(localized: "Inspector: right-click the page → Inspect Element")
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
    /// Bu görünümün sekmesi (konsol iletileri ona gider).
    weak var sekme: TarayiciSekme?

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

/// Sayfanın konsol/hata/ağ iletileri. Hiçbir şeyi güçlü tutmaz; ileti hangi web görünümünden geldiyse
/// onun sekmesine gider (açılır pencereden doğan sekmeler açanın içerik denetleyicisini paylaşır).
final class TarayiciMesajKopru: NSObject, WKScriptMessageHandler {
    func userContentController(_ ucc: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let m = message.body as? [String: Any] else { return }
        MainActor.assumeIsolated { (message.webView as? TarayiciWeb)?.sekme?.kaydet(m) }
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
