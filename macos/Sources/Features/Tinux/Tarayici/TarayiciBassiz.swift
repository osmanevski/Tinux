// Tinux tarayıcısı: başsız yedek tarayıcı ve çerez eşitleme aktarıcısı.
//
// Aynı Tinux ikilisinin iki ek kipi (main.swift ilk satırda yakalar; Ghostty hiç başlatılmaz):
//
//   ghostty --tinux-yedek    Başsız yedek tarayıcı sunucusu. Bağlı bir Tinux penceresi yokken
//                            `tinux browser …` komutları buraya gelir (CLI ihtiyaç anında başlatır).
//                            Pencere göstermez, Dock simgesi yok (etkinleştirme ilkesi .prohibited),
//                            ekranı uyandırmaz. Tek örnek (flock), soket ~/.tinux/tarayici/yedek.sock.
//                            Boşta kalınca (varsayılan 30 dk; eşitleme bağlantısı açıkken değil)
//                            kendiliğinden kapanır. Çökerse sonraki komut yeniden başlatır.
//   ghostty --tinux-esitle   Çerez eşitleme aktarıcısı: öbür Mac'teki Tinux penceresi ssh ile çalıştırır;
//                            stdin/stdout'u yedek sunucunun soketine bağlar (sunucu yoksa başlatır).
//
// Tarayıcı sürme kodu (TarayiciKomut, TarayiciPanel, TarayiciSekme, TarayiciJS) pencereyle ortaktır; burada yalnız
// panellerin evi (`TarayiciBassizEv`) ve yaşam döngüsü var.
import AppKit
import WebKit

enum TarayiciBassiz {
    /// main.swift'in ilk satırı: kip argümanı yoksa hiçbir şey yapmaz.
    static func belkiCalistir() {
        let a = CommandLine.arguments
        if a.contains(TarayiciAd.esitleArgumani) { TarayiciAktarici.calistir() }
        if a.contains(TarayiciAd.yedekArgumani) { MainActor.assumeIsolated { sunucu() } }
    }

    /// Yedeğin kalıcı veri deposu: pencerenin varsayılan deposundan ayrı (TarayiciAd.yedekDepoKimligi).
    @MainActor static let veriDeposu: WKWebsiteDataStore = {
        if #available(macOS 14.0, *) { return WKWebsiteDataStore(forIdentifier: TarayiciAd.yedekDepoKimligi) }
        return .default()
    }()

    /// Görünmeyen sayfada zamanlayıcılar kısılmasın (yoksa setTimeout ~1/sn'ye düşüyor). WebKit'in
    /// özel tercihleri; yoksa (ileride kalkarsa) dokunulmaz.
    @MainActor static func ayarla(_ p: WKPreferences) {
        for k in ["hiddenPageDOMTimerThrottlingEnabled", "hiddenPageDOMTimerThrottlingAutoIncreases",
                  "pageVisibilityBasedProcessSuppressionEnabled"] {
            let sec = NSSelectorFromString("_set" + k.prefix(1).uppercased() + k.dropFirst() + ":")
            if p.responds(to: sec) { p.setValue(false, forKey: k) }
        }
    }

    /// Boşta kalma süresi (sn): ortam TINUX_YEDEK_BOSTA ya da defaults tinux.tarayici.yedekBosta; 1800.
    static var bostaSuresi: TimeInterval {
        if let s = ProcessInfo.processInfo.environment["TINUX_YEDEK_BOSTA"], let d = Double(s), d > 0 { return d }
        if let dk = TinuxAyar.diskten().browser?.backupIdleMinutes, dk > 0 { return dk * 60 }
        let d = UserDefaults.standard.double(forKey: TarayiciAd.anahtar("yedekBosta"))
        return d > 0 ? d : 1800
    }

    @MainActor private static var dinleyici: TarayiciDinleyici?
    @MainActor private static var sinyaller: [DispatchSourceSignal] = []

    @MainActor private static func sunucu() -> Never {
        signal(SIGPIPE, SIG_IGN)
        do { try tarayiciKlasorHazirla(TarayiciAd.soketKlasoru) } catch {
            FileHandle.standardError.write(Data("yedek: klasör hazırlanamadı: \(error)\n".utf8))
            exit(1)
        }
        // Tek örnek: kilit tutulamıyorsa başka bir yedek çalışıyor; sessizce çık.
        let kilit = open(TarayiciAd.yedekKilidi, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard kilit >= 0, flock(kilit, LOCK_EX | LOCK_NB) == 0 else { exit(0) }

        let app = NSApplication.shared
        // Dock simgesi, menü çubuğu, pencere yok; etkinleşemez.
        app.setActivationPolicy(.prohibited)

        TarayiciKomut.ev = TarayiciBassizEv.ortak
        let e = TarayiciEsitleme(rol: .yedek, depo: veriDeposu.httpCookieStore)
        TarayiciEsitleme.ortak = e
        e.basla()
        TarayiciDinleyici.esitleIsleyici = { fd, artan in
            DispatchQueue.main.async { MainActor.assumeIsolated { TarayiciEsitleme.ortak?.soketBaglandi(fd, artan) } }
        }
        do {
            dinleyici = try TarayiciDinleyici(yol: TarayiciAd.yedekSoketi,
                                             kaynak: TarayiciKaynak(makine: Makine.buMakine, yerel: true))
        } catch {
            FileHandle.standardError.write(Data("yedek: soket açılamadı: \(error)\n".utf8))
            exit(1)
        }
        for s in [SIGTERM, SIGINT, SIGHUP] {
            signal(s, SIG_IGN)
            let k = DispatchSource.makeSignalSource(signal: s, queue: .main)
            k.setEventHandler { MainActor.assumeIsolated { kapan("sinyal \(s)") } }
            k.resume()
            sinyaller.append(k)
        }
        let bosta = bostaSuresi
        Timer.scheduledTimer(withTimeInterval: min(30, max(1, bosta / 4)), repeats: true) { _ in
            MainActor.assumeIsolated {
                guard let e = TarayiciEsitleme.ortak, !e.bagli else { return }   // eşitleme açıkken kapanma
                let son = max(TarayiciKomut.sonIstek, e.sonBaglanti)
                if Date().timeIntervalSince(son) >= bosta { kapan("boşta \(Int(bosta)) sn") }
            }
        }
        NSLog("\(TinuxAd.ad) yedek tarayıcı: \(TarayiciAd.yedekSoketi) (boşta \(Int(bosta)) sn sonra kapanır)")
        app.run()
        exit(0)
    }

    @MainActor private static func kapan(_ neden: String) {
        NSLog("\(TinuxAd.ad) yedek tarayıcı kapanıyor: \(neden)")
        TarayiciEsitleme.ortak?.kaydiYaz()
        dinleyici?.kapat()
        exit(0)
    }
}

// MARK: - başsız panellerin evi

/// Yedeğin sekmeleri: her biri ekranda hiç gösterilmeyen bir pencerenin içeriği olan, tek sayfa
/// sekmeli bir `TarayiciPanel` (WKWebView'ın düzen ve ekran görüntüsü için bir boyutu olsun diye).
/// Sekme şeridi yok; `tab new` yeni bir başsız panel açar, `tab close` onu kaldırır.
@MainActor
final class TarayiciBassizEv: TarayiciEv {
    static let ortak = TarayiciBassizEv()
    private var paneller: [TarayiciPanel] = []
    private var pencereler: [Int: NSWindow] = [:]
    private var sayac = 0
    var secim: [String: Int] = [:]
    static let boyut = NSSize(width: 1280, height: 860)

    var tumu: [TarayiciSekme] { paneller.flatMap(\.sekmeler) }

    func sekme(ad: String) -> TarayiciSekme? { TarayiciYonetici.sekmeBul(tumu, ad) }

    func cagiranPaneli(_ c: [String: Any], _ kaynak: TarayiciKaynak) -> TarayiciPanel? { nil }

    private func yeni() -> TarayiciSekme? {
        sayac += 1
        let p = TarayiciPanel(no: sayac, konteyner: nil)
        p.translatesAutoresizingMaskIntoConstraints = true
        // Hiç sıraya alınmaz (orderFront yok): ekranda görünmez, ekranı uyandırmaz.
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: Self.boyut), styleMask: [.borderless],
                         backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = p
        p.frame = NSRect(origin: .zero, size: Self.boyut)
        pencereler[p.no] = w
        paneller.append(p)
        p.goster(odakla: false)
        p.layoutSubtreeIfNeeded()
        return p.aktif
    }

    func hedef(_ c: [String: Any], _ kaynak: TarayiciKaynak, tab: String?, olustur: Bool) -> (sekme: TarayiciSekme?, not: String?) {
        if let t = tab, !t.isEmpty {
            guard let s = sekme(ad: t) else {
                let varOlan = tumu.map(\.ad).joined(separator: ", ")
                return (nil, String(localized: "no such browser tab: \(t) (existing: \(varOlan))"))
            }
            return (s, nil)
        }
        let anahtar = TarayiciYonetici.cagiranAnahtari(c, kaynak)
        if let n = secim[anahtar], let s = tumu.first(where: { $0.no == n }) { return (s, nil) }
        if let s = tumu.max(by: { $0.sonKullanim < $1.sonKullanim }) { return (s, nil) }
        if olustur { return (yeni(), nil) }
        return (nil, String(localized: "no open page in the backup browser: first run `\(TarayiciAd.komut) browser open <url>`"))
    }

    func yeniSekme(_ c: [String: Any], _ kaynak: TarayiciKaynak) -> (sekme: TarayiciSekme?, not: String?) {
        (yeni(), nil)
    }

    func sec(_ s: TarayiciSekme) {}

    func gizle(_ s: TarayiciSekme) { s.panel?.gizle() }

    func yokEt(_ s: TarayiciSekme) {
        guard let p = s.panel else { return }
        p.yokEt()
        pencereler.removeValue(forKey: p.no)?.contentView = nil
        paneller.removeAll { $0 === p }
        secim = secim.filter { $0.value != s.no }
    }

    func merhaba(_ c: [String: Any], _ kaynak: TarayiciKaynak) -> [String: Any] {
        let son = tumu.max(by: { $0.sonKullanim < $1.sonKullanim })
        let e = TarayiciEsitleme.ortak
        return ["data": ["app": Marka.ad, "host": Makine.buMakine.rawValue, "origin": kaynak.ad,
                         "protocol": TarayiciAd.protokol, "visible": false, "kind": "yedek",
                         "browser": son?.ad ?? NSNull(), "browsers": tumu.count, "pid": Int(getpid()),
                         "sync": e?.durumMetni ?? "yok"] as [String: Any],
                "text": String(localized: "backup (headless) browser @ \(Makine.buMakine.rawValue) · \(tumu.count) tabs · sync: \(e?.durumMetni ?? String(localized: "none"))")]
    }

    func yerTanimi(_ s: TarayiciSekme) -> String { String(localized: "headless") }
}

// MARK: - eşitleme aktarıcısı (ssh'nin uzak komutu)

/// `ghostty --tinux-esitle`: stdin → yedek soketi, yedek soketi → stdout. Yedek çalışmıyorsa başlatır.
/// AppKit yok; yalnız soket ve iki iş parçacığı. ssh'nin girdisi kapanınca (Tinux penceresi kapandı,
/// öbür Mac uyudu, bağlantı koptu) çıkar.
enum TarayiciAktarici {
    static func calistir() -> Never {
        signal(SIGPIPE, SIG_IGN)
        var s = baglan()
        if s == nil {
            guard yedekBaslat() else { hataVer(String(localized: "could not start the backup browser")) }
            let son = Date().addingTimeInterval(20)
            while s == nil && Date() < son {
                usleep(200_000)
                s = baglan()
            }
        }
        guard let fd = s else { hataVer(String(localized: "could not connect to the backup browser: \(TarayiciAd.yedekSoketi)")) }
        guard yazHepsi(fd, Data("{\"v\":\(TarayiciAd.protokol),\"cmd\":\"esitle\"}\n".utf8)) else { hataVer(String(localized: "the backup browser did not respond")) }
        let t = Thread {
            var b = [UInt8](repeating: 0, count: 65536)
            while true {
                let n = read(0, &b, b.count)
                if n < 0 && errno == EINTR { continue }
                if n <= 0 { break }
                if !yazHepsi(fd, Data(b[0..<n])) { break }
            }
            shutdown(fd, SHUT_WR)
            exit(0)
        }
        t.start()
        var b = [UInt8](repeating: 0, count: 65536)
        while true {
            let n = recv(fd, &b, b.count, 0)
            if n < 0 && errno == EINTR { continue }
            if n <= 0 { break }
            var off = 0
            while off < n {
                let w = b[off..<n].withUnsafeBytes { write(1, $0.baseAddress!, n - off) }
                if w <= 0 { exit(0) }
                off += w
            }
        }
        exit(0)
    }

    private static func hataVer(_ m: String) -> Never {
        FileHandle.standardError.write(Data("\(TinuxAd.kisa) esitle: \(m)\n".utf8))
        exit(2)
    }

    static func baglan() -> Int32? {
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        guard s >= 0, var a = try? tarayiciAdres(TarayiciAd.yedekSoketi) else { return nil }
        var bir: Int32 = 1
        setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &bir, socklen_t(MemoryLayout<Int32>.size))
        let r = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            connect(s, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        if r != 0 { close(s); return nil }
        return s
    }

    private static func yazHepsi(_ fd: Int32, _ d: Data) -> Bool {
        d.withUnsafeBytes { p in
            var off = 0
            while off < p.count {
                let n = send(fd, p.baseAddress! + off, p.count - off, 0)
                if n < 0 && errno == EINTR { continue }
                if n <= 0 { return false }
                off += n
            }
            return true
        }
    }

    /// Bu ikiliyi `--tinux-yedek` ile ayrık (yeni oturum, girdi/çıktı /dev/null) başlat.
    static func yedekBaslat() -> Bool {
        guard let yol = Bundle.main.executablePath else { return false }
        var fa: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&fa)
        defer { posix_spawn_file_actions_destroy(&fa) }
        for fd: Int32 in [0, 1, 2] {
            posix_spawn_file_actions_addopen(&fa, fd, "/dev/null", fd == 0 ? O_RDONLY : O_WRONLY, 0)
        }
        var at: posix_spawnattr_t?
        posix_spawnattr_init(&at)
        defer { posix_spawnattr_destroy(&at) }
        posix_spawnattr_setflags(&at, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))
        var pid: pid_t = 0
        let argv: [UnsafeMutablePointer<CChar>?] = [strdup(yol), strdup(TarayiciAd.yedekArgumani), nil]
        defer { for p in argv { free(p) } }
        return posix_spawn(&pid, yol, &fa, &at, argv, environ) == 0
    }
}
