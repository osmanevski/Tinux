// Tinux iOS: uygulamanın içindeki tailnet düğümü (isteğe bağlı bağlantı yolu).
//
// Varsayılan KAPALI (Ayarlar → Tailnet). Açıkken, telefonda Tailscale uygulaması kapalıysa (ya da VPN
// yuvasını başka bir şey tutarken) Tinux kendi içinde, VPN kullanmadan (TailscaleKit/tsnet, userspace)
// tailnet'e ayrı bir düğüm olarak katılır (ad ayarlardan, varsayılan "tinux-ios"). Kapalıyken bu
// dosyadaki hiçbir şey çalışmaz. TailscaleKit derlemeye isteğe bağlı girer (`#if canImport`): çerçeve
// yoksa (taze klon) yalnız ayar görünür ve "bu derlemede yok" der.
//
// ssh'ye bağlanış: ssh ham TCP olduğundan SOCKS vekiline gitmez, `tailscale_dial` ile düğümün içinden
// doğrudan bağlanır. Dönen değer bir dosya tanımlayıcısıdır (Go tarafındaki bağlantıya bağlı bir soket çiftinin ucu); swift-nio-ssh onu
// `ClientBootstrap.withConnectedSocket` ile sıradan bir TCP soketi gibi kullanır (SSHBaglanti.kur).
//
// Katılma (bir kez): Ayarlar → Tailnet'e etiketli, tek kullanımlık bir auth key yapıştırılır ya da
// "Tarayıcıda giriş" ile Tailscale hesabına girilir. Düğüm katılınca anahtar Anahtar Zinciri'nden
// silinir; kimlik Application Support/tailnet'te kalır (yedeğe girmez). Sonraki açılışlarda giriş yok.
// Cihazın kendi Tailscale'i adres aralığından anlaşılmaz (hücresel arayüz de operatörün CGNAT'ı
// yüzünden 100.64.0.0/10 adres alır): sistem yolu ile gömülü düğüm yolu yarışır (Baglanti).
import Foundation
import Security

@MainActor
final class GomuluTailnet: ObservableObject {
    static let ortak = GomuluTailnet()

    enum Hal: Equatable {
        case kapali
        case baslatiliyor
        case giris(URL)        // bir kez giriş bekleniyor
        case bagli(String)     // düğümün tailnet IP'si
        case hata(String)
    }

    @Published private(set) var hal: Hal = .kapali {
        didSet { if hal != oldValue { Tani.yaz("tailnet", nil, "düğüm: \(metin)") } }
    }

    nonisolated static let acikAnahtari = "tinux.tailnetAcik"
    nonisolated static let dugumAnahtari = "tinux.tailnetDugum"
    nonisolated static let varsayilanDugum = "tinux-ios"
    private static let authKeyHesabi = "tinux.tailnet.authkey"

    /// Uygulama içi tailnet açık mı (varsayılan kapalı).
    nonisolated static var acik: Bool { UserDefaults.standard.bool(forKey: acikAnahtari) }

    /// Düğümün tailnet'teki adı.
    nonisolated static var dugumAdi: String {
        let a = UserDefaults.standard.string(forKey: dugumAnahtari)?.trimmingCharacters(in: .whitespaces) ?? ""
        return a.isEmpty ? varsayilanDugum : a
    }

    /// Bu derlemede TailscaleKit var mı.
    nonisolated static var derlemedeVar: Bool {
        #if canImport(TailscaleKit)
        return true
        #else
        return false
        #endif
    }

    /// Status line: only what is known about the built-in node (no guessing about the phone's VPN).
    var metin: String {
        switch hal {
        case .kapali:
            if !Self.acik { return String(localized: "Off") }
            return Self.katildi() ? String(localized: "Joined · connects when needed") : String(localized: "Not joined")
        case .baslatiliyor: return String(localized: "Connecting…")
        case .giris: return String(localized: "Not joined · sign-in needed once")
        case .bagli(let ip): return String(localized: "Joined · connected · \(ip)")
        case .hata(let m): return String(localized: "Could not connect: \(m)")
        }
    }

    /// Düğümün kimliği bu cihazda kayıtlı mı (bir kez katılmış mı). tsnet durumu dizine yazar.
    nonisolated static func katildi() -> Bool {
        guard let d = try? dizinYolu(),
              let l = try? FileManager.default.contentsOfDirectory(atPath: d.path) else { return false }
        return l.contains { $0.hasSuffix(".state") || $0 == "tailscaled.state" }
    }

    struct Arayuz: Equatable { let ad: String; let ipv4: UInt32 }

    nonisolated static func arayuzler() -> [Arayuz] {
        var ifap: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifap) == 0, let ilk = ifap else { return [] }
        defer { freeifaddrs(ifap) }
        var l: [Arayuz] = []
        var p: UnsafeMutablePointer<ifaddrs>? = ilk
        while let i = p {
            defer { p = i.pointee.ifa_next }
            guard let sa = i.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            let a = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt32(bigEndian: $0.pointee.sin_addr.s_addr) }
            l.append(Arayuz(ad: String(cString: i.pointee.ifa_name), ipv4: a))
        }
        return l
    }

    /// Yalnız ipucu (karar değil): bir tünel arayüzünde (utun) 100.64.0.0/10 adresi var mı.
    /// Hücresel (pdp_ip*) arayüzün operatör CGNAT adresi sayılmaz. Bağlantı kararı yarışla verilir.
    nonisolated static func tailscaleTuneliGorunuyor(_ l: [Arayuz]) -> Bool {
        l.contains { $0.ad.hasPrefix("utun") && ($0.ipv4 & 0xFFC0_0000) == 0x6440_0000 }
    }

    /// Ayarlar'dan: auth key kaydet (düğüm katılınca silinir) ve düğümü yeniden kur.
    func authKeyKaydet(_ k: String) async {
        let t = k.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        Gizli.yaz(Self.authKeyHesabi, t)
        await kapat()
        _ = try? await hazir(zaman: 30)
    }

    #if canImport(TailscaleKit)
    private var cekirdek: TailnetCekirdek?
    private var kurulum: Task<TailnetCekirdek, Error>?
    private var nesil = 0

    /// Düğüm hazır olana kadar bekle (en çok `zaman` sn). Giriş gerekiyorsa hemen hata döner:
    /// kullanıcı Ayarlar'dan bir kez katılır.
    func hazir(zaman: TimeInterval) async throws -> TailnetCekirdek {
        guard Self.acik else { throw TailnetHata.kapali }
        if let c = cekirdek, case .bagli = hal { return c }
        if case .giris = hal, cekirdek != nil { throw TailnetHata.girisGerekli }
        let t: Task<TailnetCekirdek, Error>
        if let k = kurulum { t = k } else { t = kur(); kurulum = t }
        return try await withThrowingTaskGroup(of: TailnetCekirdek?.self) { g in
            g.addTask { try await t.value }
            g.addTask { [weak self] in
                // Giriş istenirse ya da süre dolarsa beklemeyi bırak (kurulum arka planda sürer).
                let son = Date().addingTimeInterval(zaman)
                while Date() < son {
                    try await Task.sleep(for: .milliseconds(200))
                    if case .giris = await self?.hal { throw TailnetHata.girisGerekli }
                }
                throw TailnetHata.zamanAsimi
            }
            defer { g.cancelAll() }
            guard let c = try await g.next() ?? nil else { throw TailnetHata.zamanAsimi }
            return c
        }
    }

    private func kur() -> Task<TailnetCekirdek, Error> {
        let n = nesil
        hal = .baslatiliyor
        return Task { [weak self] in
            guard let self else { throw TailnetHata.kapandi }
            do {
                var authKey = Gizli.oku(Self.authKeyHesabi)
                var ad = Self.dugumAdi, gecici = false
                #if DEBUG
                // Simülatör denemesi: düğüm ayrı adlı ve geçici; telefonun adını almaz.
                if authKey == nil { authKey = ProcessInfo.processInfo.environment["TINUX_TAILNET_AUTHKEY"] }
                #if targetEnvironment(simulator)
                ad = "tinux-sim"; gecici = true
                #endif
                #endif
                let c = try TailnetCekirdek(dizin: try Self.dizin(), ad: ad, authKey: authKey, gecici: gecici) { olay in
                    Task { @MainActor [weak self] in self?.isle(olay, nesil: n) }
                }
                self.cekirdek = c
                let ip = try await c.baslat()
                guard n == self.nesil else { await c.kapat(); throw TailnetHata.kapandi }
                self.hal = .bagli(ip)
                self.kurulum = nil
                if Gizli.oku(Self.authKeyHesabi) != nil { Gizli.yaz(Self.authKeyHesabi, nil) }
                return c
            } catch {
                if n == self.nesil {
                    self.kurulum = nil
                    if let c = self.cekirdek { self.cekirdek = nil; await c.kapat() }
                    if !(error is TailnetHata) { self.hal = .hata(Baglanti.okunur(error)) }
                }
                throw error
            }
        }
    }

    private func isle(_ olay: TailnetCekirdek.Olay, nesil n: Int) {
        guard n == nesil else { return }
        switch olay {
        case .giris(let u): if case .bagli = hal {} else { hal = .giris(u) }
        case .calisiyor: if case .giris = hal { hal = .baslatiliyor }
        }
    }

    func kapat() async {
        nesil &+= 1
        kurulum?.cancel()
        kurulum = nil
        if let c = cekirdek { cekirdek = nil; await c.kapat() }
        hal = .kapali
    }

    /// Düğümün kimliğini siler (tailnet'ten çıkış); sonraki bağlantı yeniden giriş ister.
    func cikis() async {
        await kapat()
        if let d = try? Self.dizin() { try? FileManager.default.removeItem(at: d) }
    }

    /// Bağlantı koptuysa (askıdan dönüş) düğümü yeniden kur; kimlik dizinde, giriş gerekmez.
    func yenile() async { await kapat() }

    nonisolated static func dizin() throws -> URL {
        var d = try dizinYolu()
        try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        var v = URLResourceValues()
        v.isExcludedFromBackup = true             // düğüm anahtarı başka cihaza geri yüklenmesin
        try? d.setResourceValues(v)
        return d
    }
    #else
    func hazir(zaman: TimeInterval) async throws -> Never { throw TailnetHata.yok }
    func kapat() async {}
    func cikis() async {}
    func yenile() async {}
    #endif

    /// Düğüm kimliğinin dizini (oluşturmaz).
    nonisolated static func dizinYolu() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                    appropriateFor: nil, create: false)
            .appendingPathComponent("tailnet", isDirectory: true)
    }
}

enum TailnetHata: LocalizedError {
    case girisGerekli, zamanAsimi, kapandi, yok, kapali, esBulunamadi(String), baglanamadi(String)
    var errorDescription: String? {
        switch self {
        case .girisGerekli: return String(localized: "not signed in to the tailnet yet (Settings → Tailnet)")
        case .zamanAsimi: return String(localized: "tailnet timed out")
        case .kapandi: return String(localized: "tailnet closed")
        case .yok: return String(localized: "this build has no built-in tailnet")
        case .kapali: return String(localized: "built-in tailnet is off")
        case .esBulunamadi(let a): return String(localized: "\(a) not found on the tailnet")
        case .baglanamadi(let m): return String(localized: "tailnet: \(m)")
        }
    }
}

#if canImport(TailscaleKit)
import TailscaleKit

/// TailscaleKit düğümü ve IPN veri yolu dinleyicisi.
actor TailnetCekirdek {
    enum Olay: Sendable { case giris(URL), calisiyor }

    private let node: TailscaleNode
    private let api: LocalAPIClient
    private var dinleyici: MessageProcessor?
    private let tuketici: Tuketici

    init(dizin: URL, ad: String, authKey: String?, gecici: Bool,
         olay: @escaping @Sendable (Olay) -> Void) throws {
        let cfg = Configuration(hostName: ad, path: dizin.path,
                                authKey: (authKey?.isEmpty == false) ? authKey : nil,
                                controlURL: kDefaultControlURL, ephemeral: gecici)
        node = try TailscaleNode(config: cfg, logger: Gunluk())
        api = LocalAPIClient(localNode: node, logger: Gunluk())
        tuketici = Tuketici(olay: olay)
    }

    /// Düğümü ayağa kaldırır; giriş gerekiyorsa `olay(.giris)` gelir ve girilene kadar bekler.
    func baslat() async throws -> String {
        dinleyici = try await api.watchIPNBus(mask: [.initialState, .prefs], consumer: tuketici)
        try await node.up()
        return ((try? await node.addrs().ip4) ?? nil) ?? "?"
    }

    /// `ad` (MagicDNS kısa adı ya da 100.x adresi) eşinin tailnet IPv4'ü.
    func esAdresi(_ ad: String) async throws -> String {
        if ad.split(separator: ".").count == 4, ad.allSatisfy({ $0.isNumber || $0 == "." }) { return ad }
        let kisa = (ad.split(separator: ".").first.map(String.init) ?? ad).lowercased()
        guard let d = try? await node.statusJSON(),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let esler = j["Peer"] as? [String: [String: Any]],
              let e = esler.values.first(where: {
                  ($0["HostName"] as? String)?.lowercased() == kisa
                      || ($0["DNSName"] as? String)?.lowercased().hasPrefix(kisa + ".") == true }),
              let ipler = e["TailscaleIPs"] as? [String],
              let ip = ipler.first(where: { $0.contains(".") })
        else { throw TailnetHata.esBulunamadi(ad) }
        return ip
    }

    /// Düğümün içinden TCP bağlantısı; dönen tanımlayıcının sahibi çağırandır (NIO kapatır).
    func bagla(_ ad: String, port: Int) async throws -> Int32 {
        let ip = try await esAdresi(ad)
        guard let h = await node.tailscale else { throw TailnetHata.kapandi }
        let hedef = "\(ip):\(port)"
        return try await Task.detached {
            var fd: Int32 = 0
            let r = tailscale_dial(h, "tcp", hedef, &fd)
            guard r == 0 else {
                var buf = [CChar](repeating: 0, count: 256)
                _ = tailscale_errmsg(h, &buf, buf.count)
                throw TailnetHata.baglanamadi(String(cString: buf))
            }
            return fd
        }.value
    }

    func kapat() async {
        await dinleyici?.cancel()
        try? await node.close()
    }

    actor Tuketici: MessageConsumer {
        let olay: @Sendable (Olay) -> Void
        init(olay: @escaping @Sendable (Olay) -> Void) { self.olay = olay }
        func notify(_ n: Ipn.Notify) async {
            if let s = n.BrowseToURL, let u = URL(string: s) { olay(.giris(u)) }
            if n.State == .Running || n.LoginFinished != nil { olay(.calisiyor) }
        }
        func error(_ error: any Error) {}
    }

    /// Go tarafının günlüğü: yalnız hata ayıklama derlemesinde konsola; anahtar yazmaz.
    struct Gunluk: LogSink {
        #if DEBUG
        var logFileHandle: Int32? = STDERR_FILENO
        #else
        var logFileHandle: Int32? = nil
        #endif
        func log(_ message: String) {}
    }
}
#endif

/// Küçük Anahtar Zinciri yardımcısı (yalnız bu cihaz, kilit açıkken).
enum Gizli {
    static func oku(_ hesap: String) -> String? {
        var r: CFTypeRef?
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "tinux",
                                kSecAttrAccount as String: hesap, kSecReturnData as String: true]
        guard SecItemCopyMatching(q as CFDictionary, &r) == errSecSuccess, let d = r as? Data else { return nil }
        return String(decoding: d, as: UTF8.self)
    }

    static func yaz(_ hesap: String, _ deger: String?) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "tinux",
                                kSecAttrAccount as String: hesap]
        SecItemDelete(q as CFDictionary)
        guard let deger else { return }
        var e = q
        e[kSecValueData as String] = Data(deger.utf8)
        e[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(e as CFDictionary, nil)
    }
}
