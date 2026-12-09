// Tinux: uzak oturuma bırakılan / yapıştırılan dosya o makineye gider.
//
// Yol hemen yazılır, dosya arkada gider (ev klasörü listeleme raporundan bilinir; uzakta
// ".part" klasörüne açılıp tamamlanınca adına taşınır). Hata: görünür not; yazılan yol yoktur.
//
// Bölmedeki oturum başka bir makinedeyse (Tinux kaydından: yüzey → "<makine>|39"), terminale
// bırakılan dosyalar (Finder, ekran görüntüsünün yüzen küçük resmi, dosya sözü) ve ⌘V ile
// yapıştırılan dosya/görüntü, listelemede kullanılan aynı ssh yoluyla (Makine.kabuk) uzak
// makinede ~/.cache/<ad>/birakilan/<damga>/ altına çıkarılır; terminale UZAK yol yapıştırılır
// (Ghostty'nin yerel bırakmadaki kaçışıyla). Yerel oturumda Ghostty'nin davranışı değişmez
// (yerel yol, kopya yok). Çok büyük ya da uzak ev klasörü öğrenilemezse yerel yol yazılır.
import AppKit
import GhosttyKit
import os

@MainActor
enum TinuxBirak {
    /// Kalıcı, kısa günlük (dosya adı yok; yalnız sayı/tür/boyut). Okumak için:
    /// /usr/bin/log show --last 30m --predicate 'subsystem == "<paket kimliği>" AND category == "birak"'
    static let gunluk = Logger(subsystem: Bundle.main.bundleIdentifier ?? TinuxAd.kisa, category: "birak")

    static let sozTurleri: [NSPasteboard.PasteboardType] =
        NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }

    /// Bu boyutun üstü yüklenmez (yerel yol yapıştırılır). Yükleme akışla gider, belleğe dolmaz.
    static let enBuyuk: Int64 = 2 * 1024 * 1024 * 1024
    /// Uygulama içinde (bırakma anında) kopyalanacak en büyük tek dosya: korumalı geçici
    /// klasörlerdeki dosyalar başka süreçlere kapalı olabilir.
    static let icKopyaSiniri: Int64 = 64 * 1024 * 1024

    // MARK: kayıt / tanıma

    /// Yüzey Tinux kaydına bir uzak oturumla girince: dosya sözü türleri de kabul edilsin.
    static func hazirla(_ y: Ghostty.SurfaceView) {
        y.registerForDraggedTypes(Array(Ghostty.SurfaceView.dropTypes) + sozTurleri)
    }

    /// Yüzeydeki oturumun makinesi, bu Mac değilse.
    static func uzakMakine(_ y: Ghostty.SurfaceView) -> Makine? {
        tani(y, anahtar: Durum.ortak.kayit.anahtar(y)).makine
    }

    /// Önce Tinux kaydı; kayıt yoksa ya da kayıt bu Mac'in bir oturumuysa (yerel tmux içinde
    /// `ssh`/`mini` açılmış olabilir) bölmenin süreçleri (TinuxUzakTani). `uzakGibi`: makine
    /// eşleşmese de bölmede bir ssh var; o zaman panodaki dosyanın yerel yolu sessizce yazılmaz.
    /// `kaynak` günlük içindir (dosya adı yok).
    private static func tani(_ y: Ghostty.SurfaceView, anahtar: String?) -> (makine: Makine?, kaynak: String, uzakGibi: Bool) {
        var onEk = ""
        var kayitUzak = false
        if let a = anahtar, let adMetni = a.split(separator: "|").first {
            let ad = MakineAdi(String(adMetni))
            let m = Durum.ortak.makine(ad)
            if m.ad == ad && !m.yerel { return (m, "kayıt", true) }
            if m.ad != ad { kayitUzak = true; onEk = "kayıttaki makine (\(ad.rawValue)) ayarlarda yok; " }
            else { onEk = "kayıt yerel; " }
        }
        let s = TinuxUzakTani.bul(y)
        if let ad = s.makine {
            let m = Durum.ortak.makine(ad)
            if m.ad == ad && !m.yerel { return (m, onEk + "süreç: " + s.neden, true) }
        }
        return (nil, onEk + s.neden, s.uzakGibi || kayitUzak)
    }

    /// `tani`'nın ana iş parçacığını bekletmeyen biçimi (⌘V / Yapıştır): süreç sorguları arkada.
    private static func taniArkada(_ y: Ghostty.SurfaceView, anahtar: String?) async -> (makine: Makine?, kaynak: String, uzakGibi: Bool) {
        var onEk = ""
        var kayitUzak = false
        if let a = anahtar, let adMetni = a.split(separator: "|").first {
            let ad = MakineAdi(String(adMetni))
            let m = Durum.ortak.makine(ad)
            if m.ad == ad && !m.yerel { return (m, "kayıt", true) }
            if m.ad != ad { kayitUzak = true; onEk = "kayıttaki makine (\(ad.rawValue)) ayarlarda yok; " }
            else { onEk = "kayıt yerel; " }
        }
        let s = await TinuxUzakTani.bulArkada(y)
        if let ad = s.makine {
            let m = Durum.ortak.makine(ad)
            if m.ad == ad && !m.yerel { return (m, onEk + "süreç: " + s.neden, true) }
        }
        return (nil, onEk + s.neden, s.uzakGibi || kayitUzak)
    }

    /// Panodaki dosyalar. Üç yol birleşir, çünkü kaynaklar farklı yazıyor:
    /// 1) öğe başına `public.file-url` özellik listesi (Ghostty'nin kendi yolu), 2) NSURL nesne
    /// okuma, 3) yalnız metin olarak gelen, var olan mutlak dosya yolları.
    static func dosyalar(_ pb: NSPasteboard) -> (urls: [URL], kaynak: String) {
        var sonuc: [URL] = []
        var kaynak: [String] = []
        func ekle(_ u: URL) {
            let s = u.standardizedFileURL
            if !sonuc.contains(where: { $0.path == s.path }) { sonuc.append(s) }
        }
        var n = 0
        for item in pb.pasteboardItems ?? [] {
            if let plist = item.propertyList(forType: .fileURL),
               let u = NSURL(pasteboardPropertyList: plist, ofType: .fileURL) as URL?, u.isFileURL {
                ekle(u); n += 1
            }
        }
        if n > 0 { kaynak.append("ozellik=\(n)") }
        let nesne = (pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        nesne.forEach(ekle)
        if !nesne.isEmpty { kaynak.append("nesne=\(nesne.count)") }
        if sonuc.isEmpty, let metin = pb.string(forType: .string) {
            let yollar = metinYollari(metin)
            yollar.forEach(ekle)
            if !yollar.isEmpty { kaynak.append("metin=\(yollar.count)") }
        }
        return (sonuc, kaynak.isEmpty ? "-" : kaynak.joined(separator: ","))
    }

    /// Metin yalnız var olan mutlak dosya yollarından oluşuyorsa onlar (kaçışlı boşluklar dahil;
    /// satır başına bir yol ya da file:// URL'si).
    static func metinYollari(_ metin: String) -> [URL] {
        let t = metin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.hasPrefix("/") || t.hasPrefix("file://") else { return [] }
        var sonuc: [URL] = []
        for sat in t.split(separator: "\n").map(String.init) {
            let s = sat.trimmingCharacters(in: .whitespaces)
            let yol: String
            if s.hasPrefix("file://"), let u = URL(string: s), u.isFileURL { yol = u.path }
            else { yol = s.replacingOccurrences(of: "\\ ", with: " ") }
            guard yol.hasPrefix("/"), FileManager.default.fileExists(atPath: yol) else { return [] }
            sonuc.append(URL(fileURLWithPath: yol))
        }
        return sonuc
    }

    private static func sozler(_ pb: NSPasteboard) -> [NSFilePromiseReceiver] {
        (pb.readObjects(forClasses: [NSFilePromiseReceiver.self], options: nil) as? [NSFilePromiseReceiver]) ?? []
    }

    // MARK: Ghostty kancaları (SurfaceView_AppKit.swift'te birer satır)

    /// draggingEntered: uzak yüzeye dosya sözü (yalnız söz, URL yok) de kabul edilir.
    static func kabulEder(_ sender: any NSDraggingInfo, _ y: Ghostty.SurfaceView) -> Bool {
        guard uzakMakine(y) != nil, let t = sender.draggingPasteboard.types else { return false }
        return t.contains(.fileURL) || t.contains(.string) || !Set(t).isDisjoint(with: sozTurleri)
    }

    /// performDragOperation: uzak yüzeye dosya bırakıldıysa devralır.
    static func devral(_ sender: any NSDraggingInfo, _ y: Ghostty.SurfaceView) -> Bool {
        let pb = sender.draggingPasteboard
        let anahtar = Durum.ortak.kayit.anahtar(y)
        let (m, kaynak, uzakGibi) = tani(y, anahtar: anahtar)
        let turler = (pb.types ?? []).map(\.rawValue).joined(separator: ",")
        gunluk.notice("bırakma geldi: öğe=\(pb.pasteboardItems?.count ?? 0, privacy: .public) türler=[\(turler, privacy: .public)] kayıt=\(anahtar ?? "yok", privacy: .public) bölme=\(String(describing: TinuxAcici.tur(y)), privacy: .public) uzak=\(m?.ad.rawValue ?? "hayır", privacy: .public) (\(kaynak, privacy: .public))")
        guard let m else {
            // Bölme uzak görünüyor ama makine tanınmadı: yerel yol uzak terminale sessizce gitmesin.
            let d = dosyalar(pb)
            if uzakGibi, !d.urls.isEmpty, !d.kaynak.hasPrefix("metin") {
                gunluk.error("bırakma: uzak bölme tanınmadı, yerel yol yazılmadı")
                taninmadiNotu()
                return true
            }
            return false
        }
        let d = dosyalar(pb)
        if !d.urls.isEmpty {
            gunluk.notice("bırakma: \(d.urls.count, privacy: .public) dosya (\(d.kaynak, privacy: .public))")
            gonder(d.urls, m, y)
            return true
        }
        let s = sozler(pb)
        gunluk.notice("bırakma: dosya yok, söz=\(s.count, privacy: .public)")
        guard !s.isEmpty, let hazirlik = try? hazirlikKlasoru() else { return false }
        let gosterge = Gosterge.goster(y, String(localized: "Receiving file…"))
        let grup = DispatchGroup()
        var gelen: [URL] = []
        let kilit = NSLock()
        let kuyruk = OperationQueue()
        for r in s {
            grup.enter()
            r.receivePromisedFiles(atDestination: hazirlik, options: [:], operationQueue: kuyruk) { url, hata in
                if hata == nil { kilit.lock(); gelen.append(url); kilit.unlock() }
                grup.leave()
            }
        }
        grup.notify(queue: .main) {
            MainActor.assumeIsolated {
                gosterge.kaldir()
                if gelen.isEmpty {
                    try? FileManager.default.removeItem(at: hazirlik)
                    Durum.ortak.bildir(String(localized: "Could not read the dropped file"), bip: true)
                } else { gonder(gelen, m, y, geciciler: [hazirlik]) }
            }
        }
        return true
    }

    // MARK: ⌘V ve Yapıştır

    private static var izleyici: Any?

    /// ⌘V: uzak yüzeyde panoda dosya ya da (metinsiz) görüntü varsa yüklenip uzak yol yapıştırılır.
    /// Menüden / sağ tıkla Yapıştır aynı yoldan geçer (`yapistirIstegi`, SurfaceView `paste:`).
    static func basla() {
        guard izleyici == nil else { return }
        TinuxUzakTani.adresleriTazele()
        izleyici = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            MainActor.assumeIsolated { tusV(e) ? nil : e }
        }
    }

    /// Panoda dosya ya da metinsiz görüntü var mı (ucuz; içerik okunmaz).
    private struct Pano {
        let urls: [URL]
        let kaynak: String
        let yalnizGoruntu: Bool
    }

    private static func panoDosyali(_ pb: NSPasteboard) -> Pano? {
        let d = dosyalar(pb)
        let metinVar = pb.string(forType: .string) != nil
        let yalnizGoruntu = d.urls.isEmpty && !metinVar && NSImage.canInit(with: pb)
        if d.urls.isEmpty && !yalnizGoruntu { return nil }
        return Pano(urls: d.urls, kaynak: d.kaynak, yalnizGoruntu: yalnizGoruntu)
    }

    private static func tusV(_ e: NSEvent) -> Bool {
        guard e.charactersIgnoringModifiers?.lowercased() == "v" else { return false }
        // Caps Lock, sayısal tuş takımı, fn gibi bayraklar karşılaştırmaya girmez.
        let d = e.modifierFlags.intersection([.command, .shift, .option, .control])
        guard d.contains(.command) else { return false }
        let pb = NSPasteboard.general
        guard d == .command else {
            if panoDosyali(pb) != nil {
                gunluk.notice("⌘V devralınmadı: değiştirici=\(d.rawValue, privacy: .public) (yalnız ⌘V); Ghostty'ye bırakıldı")
            }
            return false
        }
        guard let y = e.window?.firstResponder as? Ghostty.SurfaceView else {
            if panoDosyali(pb) != nil {
                let r = e.window?.firstResponder.map { String(describing: type(of: $0)) } ?? "yok"
                gunluk.notice("⌘V devralınmadı: odak terminal bölmesinde değil (\(r, privacy: .public))")
            }
            return false
        }
        return yapistirIstegi(y, nereden: "⌘V")
    }

    /// Tek ortak yapıştırma yolu (⌘V, menü, sağ tık). true: Tinux devraldı (Ghostty yapıştırmaz).
    /// Panoda dosya/görüntü varsa olay hemen devralınır, bölme arkada tanınır (arayüz donmaz):
    /// uzaksa yükleme; ssh var ama tanınmadıysa not; yerelse Ghostty'nin kendi yapıştırması aynen
    /// çalıştırılır.
    static func yapistirIstegi(_ y: Ghostty.SurfaceView, nereden: String) -> Bool {
        let pb = NSPasteboard.general
        guard let p = panoDosyali(pb) else { return false }
        let urls = p.urls
        let anahtar = Durum.ortak.kayit.anahtar(y)
        // Küçük tek dosyalar (ekran görüntüsü küçük resmi gibi geçici kaynaklar) tanıma beklenmeden
        // kopyalanır; kaynak arada silinse de kopya gider.
        let kopya = erkenKopya(urls)
        weak var zayif = y
        Task { @MainActor in
            guard let y = zayif else { kopya.gecici.map { try? FileManager.default.removeItem(at: $0) }; return }
            let (bulunan, kaynak, uzakGibi) = await taniArkada(y, anahtar: anahtar)
            guard let m = bulunan else {
                kopya.gecici.map { try? FileManager.default.removeItem(at: $0) }
                let metinden = p.kaynak.hasPrefix("metin")
                let sonuc = uzakGibi && !metinden ? "yazılmadı" : "yerel (Ghostty)"
                gunluk.notice("\(nereden, privacy: .public) uzak tanınmadı: dosya=\(urls.count, privacy: .public) görüntü=\(p.yalnizGoruntu, privacy: .public) kayıt=\(anahtar ?? "yok", privacy: .public) neden=\(kaynak, privacy: .public) → \(sonuc, privacy: .public)")
                if uzakGibi && !metinden { taninmadiNotu() } else { ghosttyYapistir(y) }
                return
            }
            // Tür adları (içerik değil): Evrensel Pano'dan gelen dosyanın kaynağı bir gün buradan
            // çıkarılabilsin diye.
            let turler = urls.isEmpty ? "" : " türler=[" + (pb.types ?? []).map(\.rawValue).joined(separator: ",") + "]"
            gunluk.notice("\(nereden, privacy: .public) uzak bölmede: \(m.ad.rawValue, privacy: .public) (\(kaynak, privacy: .public)) dosya=\(urls.count, privacy: .public) erken kopya=\(kopya.sayi, privacy: .public)\(turler, privacy: .public)")
            if !urls.isEmpty {
                gonder(kopya.urls, m, y, geciciler: kopya.gecici.map { [$0] } ?? [], asillar: urls)
                return
            }
            // Yalnız görüntü (metin yok).
            guard let resim = NSImage(pasteboard: pb),
                  let tiff = resim.tiffRepresentation,
                  let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]),
                  let k = try? hazirlikKlasoru() else {
                gunluk.error("\(nereden, privacy: .public): panodaki görüntü okunamadı")
                Durum.ortak.bildir(String(localized: "Could not read the dropped file"), bip: true)
                return
            }
            let f = DateFormatter()
            f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
            let url = k.appendingPathComponent(String(localized: "Clipboard \(f.string(from: Date()))") + ".png")
            guard (try? png.write(to: url)) != nil else {
                try? FileManager.default.removeItem(at: k)
                gunluk.error("\(nereden, privacy: .public): görüntü geçici dosyaya yazılamadı")
                Durum.ortak.bildir(String(localized: "Could not read the dropped file"), bip: true)
                return
            }
            gonder([url], m, y, geciciler: [k])
        }
        return true
    }

    /// Ghostty'nin kendi yapıştırması (yerel bölmede bugünkü davranış: yol / metin).
    private static func ghosttyYapistir(_ y: Ghostty.SurfaceView) {
        guard let s = y.surface else { return }
        let eylem = "paste_from_clipboard"
        _ = ghostty_surface_binding_action(s, eylem, UInt(eylem.lengthOfBytes(using: .utf8)))
    }

    /// İç kopya sınırının altındaki tek dosyaları hemen bir geçici klasöre kopyalar (APFS'de klon).
    /// Kopyalanamayan ya da büyük olanlar asıl yoluyla kalır.
    private static func erkenKopya(_ urls: [URL]) -> (urls: [URL], gecici: URL?, sayi: Int) {
        let fm = FileManager.default
        var k: URL?
        var sayi = 0
        let sonuc = urls.map { u -> URL in
            let g = u.resolvingSymlinksInPath()
            var d: ObjCBool = false
            guard fm.fileExists(atPath: g.path, isDirectory: &d), !d.boolValue, boyut(g) <= icKopyaSiniri else { return u }
            guard let klasor = k ?? (try? hazirlikKlasoru()) else { return u }
            k = klasor
            // Aynı ada iki dosya düşmesin: her kopya kendi alt klasöründe, adı korunur.
            let alt = klasor.appendingPathComponent(String(sayi), isDirectory: true)
            let hedef = alt.appendingPathComponent(u.lastPathComponent)
            guard (try? fm.createDirectory(at: alt, withIntermediateDirectories: true)) != nil,
                  (try? fm.copyItem(at: g, to: hedef)) != nil else { return u }
            sayi += 1
            return hedef
        }
        return (sonuc, k, sayi)
    }

    /// Uzak görünen ama tanınmayan bölme: görünür not (yerel yol yazılmadı).
    private static func taninmadiNotu() {
        Durum.ortak.bildir(String(localized: "File not sent: this pane looks remote but its machine is not in Tinux settings"), bip: true)
    }

    // MARK: yükleme

    nonisolated private static func boyut(_ u: URL) -> Int64 {
        let fm = FileManager.default
        let u = u.resolvingSymlinksInPath()
        var d: ObjCBool = false
        guard fm.fileExists(atPath: u.path, isDirectory: &d) else { return 0 }
        if !d.boolValue { return Int64((try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        var t: Int64 = 0
        if let e = fm.enumerator(at: u, includingPropertiesForKeys: [.fileSizeKey]) {
            for case let f as URL in e { t += Int64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        }
        return t
    }

    /// Uzakta dosyanın adı: denetim karakterleri (satır sonu, sekme, ESC…) "_" olur; terminale
    /// yazılan yol hiçbir zaman ham denetim karakteri taşımaz. Diğer baytlar (NFD Türkçe dahil)
    /// olduğu gibi kalır: uzakta açılan ad, yazılan adla aynıdır.
    nonisolated static func uzakAd(_ ad: String) -> String {
        var s = String(String.UnicodeScalarView(ad.unicodeScalars.map {
            $0.properties.generalCategory == .control ? "_" : $0
        }))
        if s.isEmpty || s == "." || s == ".." { s = "dosya" }
        if s == isaretAdi { s = "_" + s }
        return s
    }

    /// Yükleme sürerken uzak klasörde duran işaret dosyası (ajan "yok" yerine "geliyor" görür).
    nonisolated static let isaretAdi = ".tinux-geliyor"

    /// Uzak makinenin ev klasörü: oturum listesinin raporundan (ek bağlantı yok); rapor yoksa ya da
    /// eski yardımcıdan geldiyse bir kez sorulur ve saklanır (yükleme farklı klasör bildirirse unutulur).
    private static var evler: [MakineAdi: String] = [:]

    private static func ev(_ m: Makine) async -> String? {
        if let e = Durum.ortak.evKlasoru(m.ad), e.hasPrefix("/") { return e }
        if let e = evler[m.ad] { return e }
        let c = await m.kabuk("printf '%s' \"$HOME\"", zaman: 6)
        let e = String(decoding: c.out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard c.tamam, e.hasPrefix("/") else { return nil }
        evler[m.ad] = e
        return e
    }

    /// Yerel yola geri düşüş: denetim karakterli yol terminale yazılmaz.
    private static func yerelYapistir(_ urls: [URL], _ y: Ghostty.SurfaceView?) {
        guard !urls.contains(where: { Ghostty.Shell.containsControlCharacters($0.path) }) else { return }
        y?.surfaceModel?.pasteText(urls.map { Ghostty.Shell.escape($0.path) }.joined(separator: " "))
    }

    /// Uzak yolu (ev + bırakma klasörü + damga) baştan belirler, terminale hemen yazar; yükleme
    /// arkada sürer. Uzakta klasör hemen bir işaret dosyasıyla açılır; dosyalar gizli ".part"
    /// klasörüne iner ve ancak iki uç da (yerel tar + uzak açma) başarılıysa ikinci adımda
    /// klasöre taşınır: yazılan yolda yarım ya da eksik dosya hiç görünmez. `geciciler`: iş
    /// bitince silinecek yerel geçici klasörler (panodaki görüntü, dosya sözü).
    /// `asillar`: kullanıcının yapıştırdığı asıl yollar (`urls` erken kopyaysa); yerele geri
    /// düşüşte yazılan yol odur. Asıl yolu geçici klasörde olan (silinecek) dosyanın yolu yazılmaz.
    static func gonder(_ urls: [URL], _ m: Makine, _ y: Ghostty.SurfaceView, geciciler: [URL] = [], asillar: [URL]? = nil) {
        let temizle = { for g in geciciler { try? FileManager.default.removeItem(at: g) } }
        let geciciYollar = geciciler.map { $0.standardizedFileURL.path + "/" }
        let yazilabilir = (asillar ?? urls).filter { u in !geciciYollar.contains { u.standardizedFileURL.path.hasPrefix($0) } }
        let yerelYapistir: ([URL], Ghostty.SurfaceView?) -> Void = { _, y in
            if yazilabilir.isEmpty { gunluk.notice("yerel yol yazılmadı: dosya geçiciydi") }
            else { TinuxBirak.yerelYapistir(yazilabilir, y) }
        }
        // Tek dosyaların boyutu (stat, ucuz); klasörler arkada ölçülür.
        var tekler: Int64 = 0
        for u in urls {
            var d: ObjCBool = false
            if FileManager.default.fileExists(atPath: u.resolvingSymlinksInPath().path, isDirectory: &d), !d.boolValue {
                tekler += boyut(u)
            }
        }
        guard tekler <= enBuyuk else {
            temizle()
            Durum.ortak.bildir(String(localized: "Too large to send to \(m.ad.gorunenAd); pasted the local path."), bip: true)
            yerelYapistir(urls, y)
            return
        }
        // Aynı adlı iki dosya aynı klasöre düşmesin (uzak Mac büyük/küçük harf ayırmayabilir).
        let adlar = urls.map { uzakAd($0.lastPathComponent) }
        if Set(adlar.map { $0.lowercased() }).count != adlar.count {
            temizle()
            Durum.ortak.bildir(String(localized: "Files with the same name can't be sent together; pasted the local path."), bip: true)
            yerelYapistir(urls, y)
            return
        }
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        let damga = f.string(from: Date()) + "-" + String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(12)).lowercased()
        weak var zayif = y
        // Ev klasörü bilinmiyorsa (ilk kez, rapordan önce) sorulana kadar gösterge görünür.
        let baslik = String(localized: "Sending to \(m.ad.gorunenAd)…")
        let bekleme = (Durum.ortak.evKlasoru(m.ad) ?? evler[m.ad]) == nil ? Gosterge.goster(y, baslik) : nil
        Task { @MainActor in
            defer { temizle() }
            guard let ev = await ev(m) else {
                bekleme?.kaldir()
                gunluk.error("ev klasörü alınamadı: \(m.ad.rawValue, privacy: .public)")
                Durum.ortak.bildir(String(localized: "Could not send the file to \(m.ad.gorunenAd) (\(String(localized: "ssh connection failed"))); pasted the local path."), bip: true)
                yerelYapistir(urls, zayif)
                return
            }
            let dizin = ev + "/" + TinuxAd.uzakBirakmaKlasoru + "/" + damga
            zayif?.surfaceModel?.pasteText(adlar.map { Ghostty.Shell.escape(dizin + "/" + $0) }.joined(separator: " "))
            let gosterge = bekleme ?? zayif.map { Gosterge.goster($0, baslik) }
            gunluk.notice("yükleme başladı (yol yazıldı): \(m.ad.rawValue, privacy: .public) dosya=\(urls.count, privacy: .public)")
            let basla = Date()
            let sonuc = await yukle(urls, adlar, m, damga: damga) { oran in
                gosterge?.yaz(baslik + " \(Int(oran * 100))%")
            }
            let sure = String(format: "%.1f", Date().timeIntervalSince(basla))
            gosterge?.kaldir()
            switch sonuc {
            case .success(let s) where s.yol == dizin:
                gunluk.notice("yükleme bitti: \(sure, privacy: .public) sn bayt=\(s.bayt, privacy: .public)")
            case .success(let s):
                // Uzak $HOME bilinenden farklı çıktı: dosya orada, yazılan yol yanlış.
                evler[m.ad] = nil
                gunluk.error("yükleme bitti ama klasör farklı (\(sure, privacy: .public) sn)")
                Durum.ortak.bildir(String(localized: "Sent to \(m.ad.gorunenAd), but to \(s.yol); the pasted path is wrong."), bip: true)
            case .failure(let h):
                gunluk.error("yükleme hatası (\(sure, privacy: .public) sn): \(h.kod.rawValue, privacy: .public)")
                Durum.ortak.bildir(String(localized: "Could not send the file to \(m.ad.gorunenAd) (\(h.metin)); the pasted path may not exist."), bip: true)
            }
        }
    }

    /// Yükleme hatası: günlüğe yalnız sabit kod gider (dosya adı, yol, stderr gitmez).
    struct Hata: Error {
        enum Kod: String { case hazirlik, cokBuyuk, paket, baglanti, durgun, carpisma, uzak, tamamlama, demo }
        let kod: Kod
        var metin: String {
            switch kod {
            case .hazirlik: String(localized: "could not read the files")
            case .cokBuyuk: String(localized: "too large")
            case .paket: String(localized: "could not read the files")
            case .baglanti, .demo: String(localized: "ssh connection failed")
            case .durgun: String(localized: "timed out")
            case .carpisma, .uzak, .tamamlama: String(localized: "could not write on the other machine")
            }
        }
        init(_ k: Kod) { kod = k }
    }

    /// Yerel hazırlık klasörü: her kaynak uzaktaki adıyla durur (küçük dosya: APFS klonu, korumalı
    /// geçici klasörlerden okunabilsin diye; büyük dosya ve klasör: kaynağa sembolik bağ). tar `-H`
    /// ile komut satırındaki bağları izler: yapıştırılan bağın HEDEFİ gider; klasörün İÇİNDEKİ
    /// bağlar bağ olarak kalır (Finder/cp gibi; döngü ve dışarıya taşma olmaz). Ana iş parçacığında
    /// çalışmaz.
    nonisolated private static func hazirla(_ urls: [URL], _ adlar: [String]) -> (klasor: URL, bayt: Int64)? {
        let fm = FileManager.default
        guard let k = try? hazirlikKlasoru() else { return nil }
        var toplam: Int64 = 0
        for (u, ad) in zip(urls, adlar) {
            let gercek = u.resolvingSymlinksInPath()
            var d: ObjCBool = false
            guard fm.fileExists(atPath: gercek.path, isDirectory: &d) else { try? fm.removeItem(at: k); return nil }
            let b = boyut(gercek)
            toplam += b
            let hedef = k.appendingPathComponent(ad)
            if !d.boolValue, b <= icKopyaSiniri, (try? fm.copyItem(at: gercek, to: hedef)) != nil { continue }
            guard (try? fm.createSymbolicLink(at: hedef, withDestinationURL: gercek)) != nil else {
                try? fm.removeItem(at: k); return nil
            }
        }
        return (k, toplam)
    }

    nonisolated private static func hazirlikKlasoru() throws -> URL {
        let u = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(TinuxAd.kisa)-birakilan", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    /// İki adım. 1) tar akışı ssh'ye (bayt sayılarak) borulanır; uzakta "<damga>" klasörü işaret
    /// dosyasıyla açılır, arşiv ".<damga>.part"a iner. 2) Yalnız yerel tar da uzak açma da
    /// başarılıysa ikinci bir ssh öğeleri klasöre taşır ve işareti siler. Hata: .part, işaret ve
    /// (boş kalan) klasör silinir. Var olan bir klasöre hiç dokunulmaz (damga çakışırsa hata).
    private static func yukle(_ urls: [URL], _ adlar: [String], _ m: Makine, damga: String,
                              ilerleme: @escaping @MainActor (Double) -> Void) async -> Result<(yol: String, bayt: Int64), Hata> {
        guard let h = await Task.detached(priority: .userInitiated, operation: { hazirla(urls, adlar) }).value else {
            return .failure(Hata(.hazirlik))
        }
        defer { try? FileManager.default.removeItem(at: h.klasor) }
        guard h.bayt <= enBuyuk else { return .failure(Hata(.cokBuyuk)) }
        let tar = ["COPYFILE_DISABLE=1", "/usr/bin/tar", "--no-mac-metadata", "--no-xattrs", "-H", "-c", "-f", "-",
                   "-C", h.klasor.path] + adlar.map { "./" + $0 }
        let ortak = "d=\"$HOME/\(TinuxAd.uzakBirakmaKlasoru)\"; g=\"$d/.\(damga).part\"; h=\"$d/\(damga)\"; i=\"$h/\(isaretAdi)\""
        // 7 günden eski bırakmalar (yarım kalan .part'lar dahil) her yüklemede temizlenir.
        let ac = """
        \(ortak)
        mkdir -p "$d" || exit 3
        find "$d" -mindepth 1 -maxdepth 1 -mtime +7 -exec rm -rf {} + 2>/dev/null
        mkdir "$h" || exit 5
        printf 'Tinux: still being sent; the files appear here when complete.\\n' > "$i"
        mkdir "$g" || exit 5
        tar -x -f - -C "$g" || exit 4
        printf ok
        """
        let tamamla = """
        \(ortak)
        [ -d "$g" ] && [ -d "$h" ] || exit 6
        for x in "$g"/* "$g"/.[!.]* "$g"/..?*; do
          if [ -e "$x" ] || [ -L "$x" ]; then mv "$x" "$h"/ || exit 7; fi
        done
        rm -f "$i"; rmdir "$g"; printf '%s' "$h"
        """
        // "$h" bu yüklemenin kendi klasörü (mkdir ile açıldı; çakışmada iptal çağrılmaz): tamamlama
        // yarıda kalsa da (bir kısmı taşınmış) tümüyle silinir, yarım ve işaretsiz klasör kalmaz.
        let iptal = "\(ortak)\nrm -rf \"$g\" \"$h\"; exit 0"
        guard let ssh = await m.kabukKomutu("/bin/sh -c \(sq(ac))", akis: true) else { return .failure(Hata(.demo)) }
        let toplam = Double(max(h.bayt, 1))
        let r = await boruCalistir(("/usr/bin/env", tar), ssh, durgunluk: durgunlukSiniri) { bayt in
            Task { @MainActor in ilerleme(min(0.99, Double(bayt) / toplam)) }
        }
        let t = r.tuketici
        let baglantiKoptu = !m.yerel && (t.kod == 255 || t.sinyalle)
        if t.kod == 255, !m.yerel { m.hedefiUnut() }
        let uzakTamam = t.tamam && String(decoding: t.out, as: UTF8.self) == "ok"
        guard !r.durdu, r.uretici.tamam, uzakTamam else {
            // Gerçek sebep: durgunluk; uzak taraf sağlamsa yerel tar (okunamayan dosya); bağlantı;
            // damga çakışması; yerel tar yarıda öldüyse o; yoksa uzak taraf.
            let kod: Hata.Kod = r.durdu ? .durgun
                : uzakTamam ? .paket
                : baglantiKoptu ? .baglanti
                : t.kod == 5 && !t.sinyalle ? .carpisma
                : !r.uretici.tamam ? .paket : .uzak
            if kod != .carpisma { _ = await m.kabuk("/bin/sh -c \(sq(iptal))", zaman: 15) }
            return .failure(Hata(kod))
        }
        let c = await m.kabuk("/bin/sh -c \(sq(tamamla))", zaman: 30)
        let yol = String(decoding: c.out, as: UTF8.self)
        guard c.tamam, yol.hasPrefix("/") else {
            _ = await m.kabuk("/bin/sh -c \(sq(iptal))", zaman: 15)
            return .failure(Hata(c.kod == 255 ? .baglanti : .tamamlama))
        }
        return .success((yol, r.bayt))
    }

    /// Bu kadar saniye hiç bayt ilerlemezse yükleme kesilir (toplam süre sınırı yok: yavaş hat
    /// da büyük dosyayı bitirir).
    static let durgunlukSiniri: TimeInterval = 60

    // MARK: gösterge

    /// Bölmenin sağ üstünde küçük "gönderiliyor" etiketi.
    final class Gosterge {
        private let gorunum: NSView
        private let etiket: NSTextField
        private init(_ v: NSView, _ e: NSTextField) { gorunum = v; etiket = e }

        static func goster(_ y: NSView, _ metin: String) -> Gosterge {
            let etiket = NSTextField(labelWithString: metin)
            etiket.font = .systemFont(ofSize: 11, weight: .medium)
            etiket.textColor = NSColor(tinuxHex: 0xe0e0e0)
            let kap = NSView()
            kap.wantsLayer = true
            kap.layer?.backgroundColor = NSColor(tinuxHex: 0x273d4c).withAlphaComponent(0.92).cgColor
            kap.layer?.cornerRadius = 9
            let donen = NSProgressIndicator()
            donen.style = .spinning
            donen.controlSize = .small
            donen.startAnimation(nil)
            for v in [etiket, donen] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; kap.addSubview(v) }
            kap.translatesAutoresizingMaskIntoConstraints = false
            y.addSubview(kap)
            NSLayoutConstraint.activate([
                donen.leadingAnchor.constraint(equalTo: kap.leadingAnchor, constant: 8),
                donen.centerYAnchor.constraint(equalTo: kap.centerYAnchor),
                donen.widthAnchor.constraint(equalToConstant: 12), donen.heightAnchor.constraint(equalToConstant: 12),
                etiket.leadingAnchor.constraint(equalTo: donen.trailingAnchor, constant: 6),
                etiket.trailingAnchor.constraint(equalTo: kap.trailingAnchor, constant: -10),
                etiket.centerYAnchor.constraint(equalTo: kap.centerYAnchor),
                kap.heightAnchor.constraint(equalToConstant: 22),
                kap.topAnchor.constraint(equalTo: y.topAnchor, constant: 8),
                kap.trailingAnchor.constraint(equalTo: y.trailingAnchor, constant: -10),
            ])
            return Gosterge(kap, etiket)
        }

        func yaz(_ metin: String) { etiket.stringValue = metin }
        func kaldir() { gorunum.removeFromSuperview() }
    }
}
