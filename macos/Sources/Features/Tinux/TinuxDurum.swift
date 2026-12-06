// Tinux: the one shared session model. Every window's sidebar observes it; machines are polled
// once (not per window). The machine list follows the settings file (TinuxAyar).
import AppKit
import SwiftUI

enum Gruplama: String { case durum, makine }

struct Grup: Identifiable {
    let id: String
    let baslik: String
    let satirlar: [Satir]
}

@MainActor
final class Durum: ObservableObject {
    static let ortak = Durum()

    @Published private(set) var satirlar: [Satir] = []
    @Published var hatalar: [MakineAdi: String] = [:]
    @Published var sonBasari: [MakineAdi: Date] = [:]
    @Published var ilkYukleme = true
    @Published var uyari: String?
    @Published var acilan: Set<String> = []          // açılmakta olan satırlar
    @Published var arama = ""
    @Published var gruplama = Gruplama(rawValue: UserDefaults.standard.string(forKey: "tinux.gruplama") ?? "") ?? .durum {
        didSet { UserDefaults.standard.set(gruplama.rawValue, forKey: "tinux.gruplama") }
    }

    @Published private(set) var yerel: MakineAdi
    @Published private(set) var makineler: [Makine] = []
    private var surenler: [MakineAdi: Task<Void, Never>] = [:]
    private var raporlar: [MakineAdi: Rapor] = [:]
    private var sonrakiDeneme: [MakineAdi: Date] = [:]
    private var dongu: Task<Void, Never>?
    private var uyariGorevi: Task<Void, Never>?

    /// Hangi yüzeyde hangi oturum açık (Tinux'un kendi kaydı; bkz. TinuxKayit).
    let kayit = TinuxKayit()
    /// Çubuk işaretleri: ekranda açık oturumlar ve odaklı bölmedeki oturum.
    @Published private(set) var acikAnahtarlar: Set<String> = []
    @Published private(set) var odakAnahtari: String?
    private var odakIzleyici: Timer?

    var bekleyenSayisi: Int { satirlar.filter(\.bekliyor).count }

    private init() {
        yerel = Makine.buMakine
        makineleriKur()
        NotificationCenter.default.addObserver(forName: TinuxAyar.degistiBildirimi, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                Durum.ortak.makineleriKur()
                Durum.ortak.objectWillChange.send()
            }
        }
        // Odak ve açık oturum işaretleri: yalnız bellek ve yerel süreç bilgisi, ağ yok.
        odakIzleyici = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { _ in
            MainActor.assumeIsolated { Durum.ortak.isaretleriGuncelle() }
        }
        dongu = Task { [weak self] in
            while !Task.isCancelled {
                self?.tazele()
                try? await Task.sleep(nanoseconds: UInt64((self?.aralik ?? 20) * 1_000_000_000))
            }
        }
    }

    /// Yenileme aralığı: çubuk açık ve uygulama öndeyse sık, değilse seyrek.
    private var aralik: Double {
        guard TinuxKenar.acik, !TinuxAcici.denetleyiciler.isEmpty else { return 30 }
        return NSApp.isActive ? 3 : 10
    }

    func makine(_ ad: MakineAdi) -> Makine { makineler.first { $0.ad == ad } ?? makineler[0] }

    /// Build the machine list from the settings: this Mac + enabled remote machines. Unchanged
    /// machines keep their object (cached ssh destination, running fetch); removed ones drop
    /// their rows.
    func makineleriKur() {
        let ayar = TinuxAyar.ortak
        let yeniYerel = Makine.buMakine
        var liste: [(Int, Makine)] = []
        let yerelM = makineler.first { $0.yerel && $0.ad == yeniYerel } ?? Makine(ad: yeniYerel, yerel: true)
        liste.append((ayar.dosya.thisMac?.order ?? 0, yerelM))
        // Test hook: TINUX_YALNIZ_YEREL=1 never reaches other machines.
        if ProcessInfo.processInfo.environment["TINUX_YALNIZ_YEREL"] == nil {
            for (i, a) in ayar.etkinMakineler.enumerated() where a.id != yeniYerel.rawValue {
                let eski = makineler.first { !$0.yerel && $0.ad.rawValue == a.id && $0.ayar == a }
                liste.append((a.order ?? (i + 1), eski ?? Makine(ad: MakineAdi(a.id), yerel: false, ayar: a)))
            }
        }
        let yeni = liste.enumerated().sorted { ($0.element.0, $0.offset) < ($1.element.0, $1.offset) }.map(\.element.1)
        guard yeni.map(ObjectIdentifier.init) != makineler.map(ObjectIdentifier.init) else { return }
        let kalan = Set(yeni.map(\.ad))
        for ad in Set(raporlar.keys).subtracting(kalan) {
            raporlar[ad] = nil; hatalar[ad] = nil; sonBasari[ad] = nil; sonrakiDeneme[ad] = nil
        }
        // A replaced machine (changed settings) starts fresh.
        for m in yeni where !makineler.contains(where: { $0 === m }) {
            raporlar[m.ad] = nil; hatalar[m.ad] = nil; sonrakiDeneme[m.ad] = nil
        }
        let ilk = makineler.isEmpty
        yerel = yeniYerel
        makineler = yeni
        if !ilk { birlestir() }
        TarayiciYonetici.ortak.makinelerDegisti()
        tazele()
    }

    // MARK: veri (arka planda; ana iş parçacığı yalnız birleştirir)

    func tazele() {
        yerelIstemcileriOku()
        let simdi = Date()
        for m in makineler where surenler[m.ad] == nil {
            if let s = sonrakiDeneme[m.ad], s > simdi { continue }
            surenler[m.ad] = Task { [weak self] in
                let r = await m.getir()
                guard let self else { return }
                guard self.makineler.contains(where: { $0 === m }) else {   // removed meanwhile
                    self.surenler[m.ad] = nil
                    return
                }
                switch r {
                case .success(let rapor):
                    self.raporlar[m.ad] = rapor
                    // Saat farkı (alındığı anda): sıralama zamanı yenilemeler arasında kaymasın.
                    self.saatFarki[m.ad] = Int(Date().timeIntervalSince1970) - rapor.now
                    self.hatalar[m.ad] = nil
                    self.sonBasari[m.ad] = Date()
                    self.sonrakiDeneme[m.ad] = nil
                case .failure(let e):
                    // Son bilinen hâl kalır (soluk); uyuyan Mac'i her turda beklememek için ara ver.
                    self.hatalar[m.ad] = e.localizedDescription
                    self.sonrakiDeneme[m.ad] = Date().addingTimeInterval(m.yerel ? 5 : 15)
                }
                self.surenler[m.ad] = nil
                self.birlestir()
            }
        }
    }

    private func birlestir() {
        var hepsi: [Satir] = []
        let simdi = Int(Date().timeIntervalSince1970)
        for m in makineler {
            guard let r = raporlar[m.ad] else { continue }
            let kayma = simdi - r.now
            let bayat = hatalar[m.ad] != nil
            for o in r.sessions {
                let d = Oturum(kind: o.kind, id: o.id, name: o.name, target: o.target, members: o.members,
                               attachedMembers: o.attachedMembers, attached: o.attached, tool: o.tool,
                               state: o.state, model: o.model, ctx: o.ctx, project: o.project, cwd: o.cwd,
                               title: o.title, prompt: o.prompt, activity: o.activity + kayma,
                               created: o.created, tty: o.tty, pid: o.pid, input: o.input, agents: o.agents)
                hepsi.append(Satir(makine: m.ad, yerel: m.yerel, o: d, bayat: bayat,
                                   sira: siraZamani(m.ad, o, kayma: saatFarki[m.ad] ?? kayma)))
            }
        }
        hepsi.sort { a, b in
            oncelik(a) != oncelik(b) ? oncelik(a) < oncelik(b) : (a.sira, a.id) > (b.sira, b.id)
        }
        if let ds = donukSira {
            // Donukken eski sıra korunur; yeni satırlar en üste.
            hepsi.sort { (ds[$0.id] ?? -1, -$0.sira) < (ds[$1.id] ?? -1, -$1.sira) }
        }
        if hepsi != satirlar {
            izlemeyiBuda()
            withAnimation(.easeOut(duration: 0.22)) { satirlar = hepsi }
        }
        ilkYukleme = false
        isaretleriGuncelle()
        TinuxDeneme.belkiBasla(self)
    }

    private func oncelik(_ s: Satir) -> Int {
        switch s.o.state { case "waiting": return 0; case "busy", "running": return 1; default: return 2 }
    }

    /// Bu Mac'in tmux istemcileri (tty → oturum): elle açılmış ya da tmux içinde değiştirilmiş
    /// oturumları kayda işler. Yerel ve ucuz; uzak Mac'e gidilmez.
    private var istemciGorevi: Task<Void, Never>?

    // MARK: alt ajan ağacı

    /// Satır → ağaç açık mı (kullanıcının seçimi; hatırlanır). Seçim yoksa: çalışan ajan varsa açık.
    @Published private(set) var agacSecimi: [String: Bool] =
        (UserDefaults.standard.dictionary(forKey: TinuxAd.anahtar("agaclar")) as? [String: Bool]) ?? [:]

    func agacAcik(_ s: Satir) -> Bool { agacSecimi[s.id] ?? (s.calisanAjan > 0) }

    func agaciDegistir(_ s: Satir) {
        var d = agacSecimi
        d[s.id] = !agacAcik(s)
        // Artık listede olmayan satırların seçimleri düşer.
        let var_ = Set(satirlar.map(\.id))
        d = d.filter { var_.contains($0.key) }
        withAnimation(.easeOut(duration: 0.18)) { agacSecimi = d }
        UserDefaults.standard.set(d, forKey: TinuxAd.anahtar("agaclar"))
    }

    // MARK: sıra

    /// Satırın son kabul edilen etkinlik zamanı (uzak makinenin saatiyle).
    private var siraKaydi: [String: Int] = [:]
    private var saatFarki: [MakineAdi: Int] = [:]
    /// Tinux'un bir oturuma bağlandığı ya da geçtiği an (bu Mac'in saatiyle).
    private var baglantilar: [String: Int] = [:]
    /// Fare çubuktayken ya da sürüklerken sıra ve gruplar donar; çıkınca canlandırılarak yerleşir.
    private var donukSira: [String: Int]?
    private var donukGrup: [String: Int]?
    var fareUstte = false { didSet { if fareUstte != oldValue { donmaGuncelle() } } }
    var surukleniyor = false { didSet { if surukleniyor != oldValue { donmaGuncelle() } } }

    private func donmaGuncelle() {
        let don = fareUstte || surukleniyor
        if don, donukSira == nil {
            donukSira = Dictionary(satirlar.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { a, _ in a })
            donukGrup = Dictionary(satirlar.map { ($0.id, oncelik($0)) }, uniquingKeysWith: { a, _ in a })
        } else if !don, donukSira != nil {
            donukSira = nil
            donukGrup = nil
            birlestir()
        }
    }

    private func baglandi(_ m: MakineAdi, _ t: String) {
        baglantilar[TinuxKayit.anahtar(m, t)] = Int(Date().timeIntervalSince1970)
    }

    /// Sıralama zamanı. Claude oturumlarında `oturum`un verdiği son tur zamanı. Diğerlerinde
    /// tmux `session_activity` (tuş girdisiyle ilerler) ama Tinux'un kendi bağlanması ya da
    /// geçişi onu ilerletirse (bağlanma anının −3/+20 sn çevresi) önceki değer korunur.
    private func siraZamani(_ m: MakineAdi, _ o: Oturum, kayma: Int) -> Int {
        if let g = o.input, g > 0 { return g + kayma }
        let id = m.rawValue + "|" + o.id
        let ham = o.activity
        var kabul = ham
        if let onceki = siraKaydi[id], ham > onceki {
            let b = ([o.target, o.name] + o.members).compactMap { baglantilar[TinuxKayit.anahtar(m, $0)] }.max()
            if let b, ham >= b - kayma - 3, ham <= b - kayma + 20 { kabul = onceki }
        }
        siraKaydi[id] = kabul
        return kabul + kayma
    }
    private func yerelIstemcileriOku() {
        guard istemciGorevi == nil, let m = makineler.first(where: \.yerel) else { return }
        istemciGorevi = Task { [weak self] in
            let c = await calistir(m.tmuxYolu, m.tmuxSoketArg + ["list-clients", "-F", "#{client_tty}\t#{session_name}"], zaman: 3)
            var harita: [String: String] = [:]
            for satir in String(decoding: c.out, as: UTF8.self).split(separator: "\n") {
                let p = satir.split(separator: "\t", maxSplits: 1).map(String.init)
                if p.count == 2 { harita[TinuxAcici.ttyKisa(p[0])] = p[1] }
            }
            guard let self else { return }
            self.kayit.yerelDuzelt(m.ad, istemciler: harita)
            self.istemciGorevi = nil
            self.isaretleriGuncelle()
        }
    }

    func isaretleriGuncelle() {
        kayit.temizle()
        let a = kayit.acikAnahtarlar
        if a != acikAnahtarlar { acikAnahtarlar = a }
        let w = NSApp.keyWindow ?? NSApp.mainWindow ?? TerminalController.preferredParent?.window
        let c = w?.windowController as? BaseTerminalController
        let o = c?.focusedSurface.flatMap { kayit.anahtar($0) }
        if o != odakAnahtari { odakAnahtari = o }
    }

    /// Satırın kayıt anahtarları (grup üyeleri dahil).
    func anahtarlar(_ s: Satir) -> Set<String> {
        Set(([s.o.target, s.o.name] + s.o.members).map { TinuxKayit.anahtar(s.makine, $0) })
    }

    // MARK: liste

    var gruplar: [Grup] {
        let q = arama.trimmingCharacters(in: .whitespaces)
        let s = satirlar.filter { $0.eslesir(q) }
        switch gruplama {
        case .durum:
            return [(0, "waiting", String(localized: "Waiting for you")), (1, "busy", String(localized: "Working")),
                    (2, "idle", String(localized: "Idle"))].compactMap { o, k, b in
                let l = s.filter { (donukGrup?[$0.id] ?? oncelik($0)) == o }
                return l.isEmpty ? nil : Grup(id: k, baslik: b, satirlar: l)
            }
        case .makine:
            return makineler.compactMap { m in
                let l = s.filter { $0.makine == m.ad }
                    .enumerated().sorted { ($0.element.proje, $0.offset) < ($1.element.proje, $1.offset) }.map(\.element)
                return l.isEmpty ? nil : Grup(id: m.ad.rawValue, baslik: m.ad.gorunenAd, satirlar: l)
            }
        }
    }

    var duzListe: [Satir] { gruplar.flatMap(\.satirlar) }

    /// Bu satırın oturumu bu uygulamada açık mı (çubukta işaret için)?
    func buradaAcik(_ s: Satir) -> Bool {
        if !s.o.tmuxMu { return s.yerel && s.o.tty.map { TinuxAcici.yuzey(tty: $0) != nil } == true }
        return !acikAnahtarlar.isDisjoint(with: anahtarlar(s))
    }

    /// Odaklı bölmede bu satırın oturumu mu var?
    func odakta(_ s: Satir) -> Bool {
        odakAnahtari.map { anahtarlar(s).contains($0) } ?? false
    }

    // MARK: eylemler

    func bildir(_ m: String?, bip: Bool = false) {
        uyari = m
        if bip { NSSound.beep() }
        uyariGorevi?.cancel()
        guard m != nil else { return }
        uyariGorevi = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if !Task.isCancelled { self?.uyari = nil }
        }
    }

    /// Aç. Bir oturum bu uygulamada yalnız bir kez açık olur: zaten bir yüzeydeyse hangi kip
    /// istenirse istensin o yüzey öne gelir. Yalın tık (`.yerinde`): odaklı bölmenin içeriği bu
    /// oturuma geçer (bkz. `yerindeAc`). `pencere`: tıklanan çubuğun penceresi; `hedef`:
    /// bölünecek yüzey (sürükle-bırak).
    func ac(_ s: Satir, _ yer: Yer = .yerinde, pencere: NSWindow?, hedef: Ghostty.SurfaceView? = nil) {
        guard !acilan.contains(s.id) else { return }
        if !s.o.tmuxMu {
            guard s.odaklanabilir else {
                bildir(String(localized: "This pane is on \(s.makine.gorunenAd); it can only be brought forward there."), bip: true)
                return
            }
            if let t = s.o.tty, let y = TinuxAcici.yuzey(tty: t) {
                TinuxAcici.odakla(y)
                bildir(nil)
            } else {
                bildir(String(localized: "This pane is open in another app (e.g. Ghostty); it can't be brought forward from here."), bip: true)
            }
            return
        }
        if let y = kayit.yuzey(anahtarlar(s)) {
            TinuxAcici.odakla(y)
            bildir(nil)
            return
        }
        acilan.insert(s.id)
        Task { [weak pencere, weak hedef] in
            defer { acilan.remove(s.id) }
            // Kayıtta yok ama bu Mac'te elle açılmış olabilir: tmux istemcisinin tty'si.
            if s.yerel, s.o.attached > 0 {
                for tty in await makine(s.makine).istemciTtyleri(s.o) {
                    if let y = TinuxAcici.yuzey(tty: tty) {
                        kayit.yaz(y, TinuxKayit.anahtar(s.makine, s.o.target))
                        TinuxAcici.odakla(y)
                        isaretleriGuncelle()
                        bildir(nil)
                        return
                    }
                }
            }
            await baglan(s.makine, hedef: s.o.target, yer, pencere: pencere, bolunecek: hedef)
        }
    }

    /// Oturuma bağlan ve yüzeyi kayda yaz.
    private func baglan(_ ad: MakineAdi, hedef t: String, _ yer: Yer, pencere: NSWindow?,
                        bolunecek: Ghostty.SurfaceView?) async {
        let m = makine(ad)
        let anahtar = TinuxKayit.anahtar(ad, t)
        var r: (yuzey: Ghostty.SurfaceView?, not: String?)
        baglandi(ad, t)
        if yer == .yerinde {
            r = await yerindeAc(m, hedef: t, pencere: pencere)
        } else {
            r = TinuxAcici.ac(satir: m.baglanSatiri(hedef: t), yer, pencere: pencere, hedef: bolunecek)
        }
        if let y = r.yuzey {
            kayit.yaz(y, anahtar)
            isaretleriGuncelle()
            bildir(r.not)
            try? await Task.sleep(nanoseconds: 900_000_000)
            tazele()
        } else {
            bildir(r.not ?? String(localized: "Could not open"), bip: true)
        }
    }

    /// Yalın tık: odaklı bölmenin içeriği bu oturuma geçer.
    /// - Bölme bu Mac'in tmux istemcisi ve oturum da bu Mac'teyse: `tmux switch-client` (aynı
    ///   istemci, yeni süreç yok).
    /// - Bölme Tinux'un açtığı bir oturumsa ya da istemde bekleyen boş bir kabuksa: yüzey yerinde
    ///   yenisiyle değişir (eski tmux istemcisi kapanır, oturum ölmez).
    /// - Bölmede başka bir iş çalışıyorsa: öldürülmez; yeni sekmede (olmazsa sağa bölerek) açılır.
    private func yerindeAc(_ m: Makine, hedef t: String, pencere: NSWindow?) async
        -> (yuzey: Ghostty.SurfaceView?, not: String?) {
        let c = (pencere?.windowController as? TerminalController) ?? TerminalController.preferredParent
        guard let c, let odak = c.focusedSurface ?? c.surfaceTree.root?.leftmostLeaf() else {
            return TinuxAcici.ac(satir: m.baglanSatiri(hedef: t), .pencere, pencere: nil)
        }
        let tur = TinuxAcici.tur(odak)
        if case .yerelTmux(let tty) = tur, m.yerel {
            let r = await calistir(m.tmuxYolu, m.tmuxSoketArg + ["switch-client", "-c", tty, "-t", "=" + t], zaman: 4)
            if r.tamam {
                TinuxAcici.odakla(odak)
                return (odak, nil)
            }
        }
        if kayit.anahtar(odak) != nil || tur != .is_ {
            let y = TinuxAcici.yerineGec(c, odak, TinuxAcici.yapilandirma(m.baglanSatiri(hedef: t)))
            return (y, y == nil ? String(localized: "Could not replace the pane") : nil)
        }
        let r = TinuxAcici.ac(satir: m.baglanSatiri(hedef: t), .sekme, pencere: c.window)
        let not = TinuxAcici.sekmeOlur(c)
            ? String(localized: "The focused pane is busy; the session opened in a new tab.")
            : String(localized: "The focused pane is busy; the session opened in a split to the right.")
        return (r.yuzey, r.yuzey == nil ? r.not : not)
    }

    /// Sürükle-bırak: bırakılan yüzey, bırakılan yarıya göre bölünür.
    func birak(_ s: Satir, ekranNoktasi p: NSPoint, pencere: NSWindow? = nil) {
        guard s.baglanabilir else { NSSound.beep(); return }
        guard let (y, r) = TinuxAcici.yuzeyAltinda(p, pencere: pencere) else {
            bildir(String(localized: "Drop onto a terminal pane."), bip: true)
            return
        }
        ac(s, Yer(bolge: TinuxAcici.bolge(p, r)), pencere: y.window, hedef: y)
    }

    /// Start a new tmux session (in the machine's `newSessionDir`) and attach like a plain click.
    func yeni(_ ad: MakineAdi, _ yer: Yer = .yerinde, pencere: NSWindow?) {
        bildir(String(localized: "\(ad.gorunenAd): starting a new session…"))
        Task { [weak pencere] in
            switch await makine(ad).yeniOturum() {
            case .success(let isim):
                await baglan(ad, hedef: isim, yer, pencere: pencere, bolunecek: nil)
            case .failure(let e):
                bildir(e.localizedDescription, bip: true)
            }
        }
    }

    func kapat(_ s: Satir, pencere: NSWindow?) {
        let a = NSAlert()
        a.alertStyle = .warning
        if s.o.tmuxMu {
            a.messageText = String(localized: "Close this session on \(s.makine.gorunenAd)?")
            a.informativeText = "\(s.o.members.joined(separator: ", ")) · \(s.aracAdi) · \(s.proje) · \(s.durumAdi)"
                + (s.o.attached > 0 ? "\n\n" + String(localized: "Windows attached to this session will be detached.") : "")
        } else {
            a.messageText = String(localized: "Close this terminal pane?")
            a.informativeText = "\(s.aracAdi) · \(s.proje) · \(s.o.tty ?? "")"
        }
        a.addButton(withTitle: String(localized: "Close"))
        a.addButton(withTitle: String(localized: "Cancel"))
        if #available(macOS 11.0, *) { a.buttons.first?.hasDestructiveAction = true }
        let bitti: (NSApplication.ModalResponse) -> Void = { [weak self] cevap in
            guard let self, cevap == .alertFirstButtonReturn else { return }
            Task { @MainActor in
                if s.o.tmuxMu {
                    let c = await self.makine(s.makine).kapat(s.o)
                    if !c.tamam { self.bildir(c.err.isEmpty ? String(localized: "Could not close") : c.err, bip: true) }
                } else if s.yerel, let t = s.o.tty {
                    if let y = TinuxAcici.yuzey(tty: t) { _ = TinuxAcici.kapat(y) }
                    else { self.bildir(String(localized: "The pane isn't in this app; could not close it."), bip: true) }
                }
                self.tazele()
            }
        }
        if let w = pencere { a.beginSheetModal(for: w, completionHandler: bitti) } else { bitti(a.runModal()) }
    }
}
