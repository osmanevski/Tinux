// Tinux: uzak oturuma bırakılan / yapıştırılan dosya o makineye gider.
//
// Bölmedeki oturum başka bir makinedeyse (Tinux kaydından: yüzey → "<makine>|39"), terminale
// bırakılan dosyalar (Finder, ekran görüntüsünün yüzen küçük resmi, dosya sözü) ve ⌘V ile
// yapıştırılan dosya/görüntü, listelemede kullanılan aynı ssh yoluyla (Makine.kabuk) uzak
// makinede ~/.cache/<ad>/birakilan/<damga>/ altına çıkarılır; terminale UZAK yol yapıştırılır
// (Ghostty'nin yerel bırakmadaki kaçışıyla). Yerel oturumda Ghostty'nin davranışı değişmez.
// Başarısızlıkta görünür not ve yerel yola geri düşüş.
import AppKit
import os

@MainActor
enum TinuxBirak {
    /// Kalıcı, kısa günlük (dosya adı yok; yalnız sayı/tür/boyut). Okumak için:
    /// /usr/bin/log show --last 30m --predicate 'subsystem == "<paket kimliği>" AND category == "birak"'
    static let gunluk = Logger(subsystem: Bundle.main.bundleIdentifier ?? TinuxAd.kisa, category: "birak")

    static let sozTurleri: [NSPasteboard.PasteboardType] =
        NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) }

    /// Bu boyutun üstü yüklenmez (yerel yol yapıştırılır).
    static let enBuyuk: Int64 = 512 * 1024 * 1024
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
        uzakMakine(y, anahtar: Durum.ortak.kayit.anahtar(y)).makine
    }

    /// Önce Tinux kaydı; kayıt yoksa bölmenin ön plandaki süreci (bağlanma komutu, `ssh <makine> …`):
    /// elle açılmış ya da kaydı düşmüş uzak bölmeler de tanınır. `kaynak` günlük içindir.
    private static func uzakMakine(_ y: Ghostty.SurfaceView, anahtar: String?) -> (makine: Makine?, kaynak: String) {
        if let a = anahtar, let adMetni = a.split(separator: "|").first {
            let ad = MakineAdi(String(adMetni))
            let m = Durum.ortak.makine(ad)
            return (m.ad == ad && !m.yerel ? m : nil, "kayıt")
        }
        guard let ad = TinuxAcici.surecMakinesi(y) else { return (nil, "yok") }
        let m = Durum.ortak.makine(ad)
        return (m.ad == ad && !m.yerel ? m : nil, "süreç")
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
        let (m, kaynak) = uzakMakine(y, anahtar: anahtar)
        let turler = (pb.types ?? []).map(\.rawValue).joined(separator: ",")
        gunluk.notice("bırakma geldi: öğe=\(pb.pasteboardItems?.count ?? 0, privacy: .public) türler=[\(turler, privacy: .public)] kayıt=\(anahtar ?? "yok", privacy: .public) bölme=\(String(describing: TinuxAcici.tur(y)), privacy: .public) uzak=\(m?.ad.rawValue ?? "hayır", privacy: .public) (\(kaynak, privacy: .public))")
        guard let m else { return false }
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
                if gelen.isEmpty { Durum.ortak.bildir(String(localized: "Could not read the dropped file"), bip: true) }
                else { gonder(gelen, m, y) }
            }
        }
        return true
    }

    // MARK: ⌘V

    private static var izleyici: Any?

    /// ⌘V: uzak yüzeyde panoda dosya ya da (metinsiz) görüntü varsa yüklenip uzak yol yapıştırılır.
    static func basla() {
        guard izleyici == nil else { return }
        izleyici = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            MainActor.assumeIsolated { yapistir(e) ? nil : e }
        }
    }

    private static func yapistir(_ e: NSEvent) -> Bool {
        guard e.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
              e.charactersIgnoringModifiers?.lowercased() == "v",
              let y = e.window?.firstResponder as? Ghostty.SurfaceView,
              let m = uzakMakine(y) else { return false }
        let pb = NSPasteboard.general
        let urls = dosyalar(pb).urls
        gunluk.notice("⌘V uzak bölmede: dosya=\(urls.count, privacy: .public)")
        if !urls.isEmpty {
            gonder(urls, m, y)
            return true
        }
        // Metin varsa Ghostty yapıştırır (görüntülü zengin metin dahil).
        if pb.string(forType: .string) != nil { return false }
        guard let resim = NSImage(pasteboard: pb),
              let tiff = resim.tiffRepresentation,
              let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]),
              let k = try? hazirlikKlasoru() else { return false }
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let url = k.appendingPathComponent(String(localized: "Clipboard \(f.string(from: Date()))") + ".png")
        guard (try? png.write(to: url)) != nil else { return false }
        gonder([url], m, y)
        return true
    }

    // MARK: yükleme

    private static func hazirlikKlasoru() throws -> URL {
        let u = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(TinuxAd.kisa)-birakilan", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    private static func boyut(_ u: URL) -> Int64 {
        let fm = FileManager.default
        var d: ObjCBool = false
        guard fm.fileExists(atPath: u.path, isDirectory: &d) else { return 0 }
        if !d.boolValue { return Int64((try? u.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        var t: Int64 = 0
        if let e = fm.enumerator(at: u, includingPropertiesForKeys: [.fileSizeKey]) {
            for case let f as URL in e { t += Int64((try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
        }
        return t
    }

    /// Dosyaları uzak makineye gönder, uzak yolları yapıştır. Bırakma anında çağrılır: küçük
    /// dosyalar burada (uygulamanın erişimiyle) hazırlık klasörüne kopyalanır.
    static func gonder(_ urls: [URL], _ m: Makine, _ y: Ghostty.SurfaceView) {
        let yerelYollar = urls.map { Ghostty.Shell.escape($0.path) }.joined(separator: " ")
        let toplam = urls.reduce(Int64(0)) { $0 + boyut($1) }
        guard toplam <= enBuyuk else {
            Durum.ortak.bildir(String(localized: "Too large to send to \(m.ad.gorunenAd); pasted the local path."), bip: true)
            y.surfaceModel?.pasteText(yerelYollar)
            return
        }
        // Hazırlık: korumalı geçici klasörlerden okunabilsin diye küçük dosyalar şimdi kopyalanır.
        var kaynaklar: [URL] = []
        var hazirlik: URL?
        for u in urls {
            var d: ObjCBool = false
            FileManager.default.fileExists(atPath: u.path, isDirectory: &d)
            if !d.boolValue, boyut(u) <= icKopyaSiniri {
                if hazirlik == nil { hazirlik = try? hazirlikKlasoru() }
                if let h = hazirlik {
                    let hedef = h.appendingPathComponent(u.lastPathComponent)
                    if hedef.path != u.path {
                        try? FileManager.default.removeItem(at: hedef)
                        if (try? FileManager.default.copyItem(at: u, to: hedef)) != nil { kaynaklar.append(hedef); continue }
                    } else { kaynaklar.append(u); continue }
                }
            }
            kaynaklar.append(u)
        }
        // Aynı adlı iki dosya aynı klasöre düşmesin.
        let adlar = kaynaklar.map(\.lastPathComponent)
        if Set(adlar).count != adlar.count {
            Durum.ortak.bildir(String(localized: "Files with the same name can't be sent together; pasted the local path."), bip: true)
            y.surfaceModel?.pasteText(yerelYollar)
            return
        }

        let gosterge = Gosterge.goster(y, String(localized: "Sending to \(m.ad.gorunenAd)…"))
        weak var zayif = y
        let icKopya = hazirlik.map { h in kaynaklar.filter { $0.path.hasPrefix(h.path) }.count } ?? 0
        gunluk.notice("yükleme başladı: \(m.ad.rawValue, privacy: .public) dosya=\(urls.count, privacy: .public) iç kopya=\(icKopya, privacy: .public) bayt=\(toplam, privacy: .public)")
        let basla = Date()
        Task { @MainActor in
            let sonuc = await yukle(kaynaklar, m, boyut: toplam)
            let sure = String(format: "%.1f", Date().timeIntervalSince(basla))
            switch sonuc {
            case .success: gunluk.notice("yükleme bitti: \(sure, privacy: .public) sn")
            case .failure(let h): gunluk.error("yükleme hatası (\(sure, privacy: .public) sn): \(h.localizedDescription, privacy: .public)")
            }
            gosterge.kaldir()
            if let h = hazirlik { try? FileManager.default.removeItem(at: h) }
            guard let y = zayif else { return }
            switch sonuc {
            case .success(let dizin):
                let yollar = adlar.map { Ghostty.Shell.escape(dizin + "/" + $0) }.joined(separator: " ")
                y.surfaceModel?.pasteText(yollar)
            case .failure(let h):
                Durum.ortak.bildir(String(localized: "Could not send the file to \(m.ad.gorunenAd) (\(h.localizedDescription)); pasted the local path."), bip: true)
                y.surfaceModel?.pasteText(yerelYollar)
            }
        }
    }

    struct Hata: LocalizedError {
        let errorDescription: String?
        init(_ s: String) { errorDescription = s }
    }

    /// tar ile paketle, ssh'nin girdisinden uzak klasöre aç. Döner: uzak klasörün tam yolu.
    private static func yukle(_ kaynaklar: [URL], _ m: Makine, boyut: Int64) async -> Result<String, Hata> {
        var args = ["COPYFILE_DISABLE=1", "/usr/bin/tar", "--no-mac-metadata", "--no-xattrs", "-c", "-f", "-"]
        for u in kaynaklar {
            args += ["-C", u.deletingLastPathComponent().path, u.lastPathComponent]
        }
        let paket = await calistir("/usr/bin/env", args, zaman: 60)
        guard paket.tamam, !paket.out.isEmpty else {
            return .failure(Hata(String(localized: "could not pack the files: ") + paket.err.prefix(120)))
        }
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        let damga = f.string(from: Date()) + "-" + String(UUID().uuidString.prefix(4)).lowercased()
        let klasor = TinuxAd.uzakBirakmaKlasoru
        // 7 günden eski bırakmalar her yüklemede temizlenir.
        let betik = """
        d="$HOME/\(klasor)"; mkdir -p "$d" || exit 3
        find "$d" -mindepth 1 -maxdepth 1 -mtime +7 -exec rm -rf {} + 2>/dev/null
        h="$d/\(damga)"; mkdir -p "$h" && tar -x -f - -C "$h" && printf '%s' "$h"
        """
        let sure = 20 + Double(boyut) / 1_000_000 * 0.5
        let c = await m.kabuk("/bin/sh -c \(sq(betik))", girdi: paket.out, zaman: sure)
        let yol = String(decoding: c.out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard c.tamam, yol.hasPrefix("/") else {
            let e = c.err.trimmingCharacters(in: .whitespacesAndNewlines)
            return .failure(Hata(e.isEmpty ? (c.kod == 15 || c.kod == -1 ? String(localized: "timed out") : String(localized: "exit code \(c.kod)")) : String(e.prefix(120))))
        }
        return .success(yol)
    }

    // MARK: gösterge

    /// Bölmenin sağ üstünde küçük "gönderiliyor" etiketi.
    final class Gosterge {
        private let gorunum: NSView
        private init(_ v: NSView) { gorunum = v }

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
            return Gosterge(kap)
        }

        func kaldir() { gorunum.removeFromSuperview() }
    }
}
