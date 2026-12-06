// Tinux tarayıcısı: iki Mac arasında sürekli, iki yönlü çerez eşitleme.
//
//   Bu Mac: Tinux penceresi (varsayılan veri deposu)  ⇄  yedek makine (`browser.syncWith`):
//   başsız yedek tarayıcının deposu
//
// - Yalnız çerezler (WKHTTPCookieStore). localStorage/IndexedDB kapsam dışı.
// - Yol: Tinux penceresinin açtığı ssh bağlantısı. Uzak komut `<Tinux.app>/Contents/MacOS/ghostty
//   --tinux-esitle` (TarayiciBassiz.swift, `TarayiciAktarici`): stdin/stdout'u yedeğin soketine
//   bağlar, yedek çalışmıyorsa başlatır. Açık port, bulut, üçüncü servis yok. Pencere tarafı çerezi
//   yalnız kendi başlattığı ssh sürecinin çıktısından kabul eder; yedek tarafı eşitleme komutunu
//   yalnız bu ikilinin kendisi olan bir akrandan (`akranAyniIkili`) kabul eder. `tinux browser`
//   komut yüzeyinde çerez okuyan/yazan komut yok.
// - Protokol: satır başına bir JSON.
//     {"t":"ayar","acik":B,"disi":[alan…],"zaman":Z,"makine":"<id>"}   iki taraf da önce bunu yollar;
//                                                                      zamanı yeni olan kazanır
//     {"t":"tam","c":[çerez…],"m":[mezar…]}    ayar uzlaşınca: tam durum (mutabakat)
//     {"t":"fark","c":[…],"m":[…]}             sonra yalnız değişenler
//   çerez: {"n","v","d","p","e"(son kullanma, yoksa oturum çerezi),"s","h","ss","z"}; mezar: {"k","z"}
// - Çakışma: çerez başına (ad, alan, yol) son gözlenen değişiklik (z) kazanır; eşitlikte pencere
//   tarafı. Silme de değişikliktir: mezar taşı tutulur (30 gün), yoksa silinen çerez geri dirilirdi.
// - Yankı yok: karşıdan gelen değişiklik uygulanmadan ÖNCE kayda (z, iz) işlenir; gözlemci sonra
//   tetiklenince fark bulmaz. Ayrıca karşıdan son gelen iz geri gönderilmez.
// - Süresi dolmuş çerez taşınmaz; süresi dolup kaybolan çerez için mezar yazılmaz.
// - Oturum çerezleri (süresiz) de eşitlenir. Yeniden başlatmada WebKit onları atar:
//     pencere tarafı (ana): kaybolan oturum çerezleri için başlangıç anıyla mezar yazılır: Tinux'u
//       yeniden açmak, tarayıcıyı yeniden açmak gibi oturumu bitirir; yedekteki kopyası da silinir
//       (yedekte daha sonra yeniden giriş yapılmadıysa).
//     yedek: kendiliğinden kapanıp açılır; kaybettiği oturum çerezleri için mezar YAZMAZ, sonraki
//       eşitlemede pencere tarafından geri alır (yoksa yedeğin boşta kapanması oradaki oturumları silerdi).
// - Eşitleme dışı alanlar (alt alan adları dahil) hiçbir yöne gitmez, gelirse uygulanmaz. Liste ve
//   aç/kapa ayarı ilk mutabakattan ÖNCE uzlaşılır.
// - Diske düz metin çerez yazılmaz: `~/.tinux/esitle-<rol>.json` yalnız anahtar (ad, alan, yol),
//   değişim zamanı, son kullanma ve değerin tuzlu özetinin ilk 16 baytını tutar. Günlüğe, tercihlere
//   ve hata iletilerine çerez değeri yazılmaz (yalnız alan adı ve sayı).
import AppKit
import CryptoKit
import WebKit

@MainActor
final class TarayiciEsitleme: NSObject, WKHTTPCookieStoreObserver {
    enum Rol: String { case ana, yedek }

    static var ortak: TarayiciEsitleme?
    static let durumDegisti = Notification.Name("TinuxTarayiciEsitlemeDurumu")

    /// The backup browser's machine (other end of the sync): settings `browser.syncWith`; nil = no sync.
    static var yedekMakinesi: MakineAdi? {
        guard let s = TinuxAyar.ortak.dosya.browser?.syncWith, !s.isEmpty else { return nil }
        return MakineAdi(s)
    }

    struct Girdi: Codable {
        var z: Double
        var iz: String
        var son: Double?     // son kullanma (epoch); nil = oturum çerezi
        var mezar: Bool
    }
    private struct Kayit: Codable {
        var tuz: String
        var girdiler: [String: Girdi]
    }

    let rol: Rol
    let depo: WKHTTPCookieStore
    let baslangic = Date()
    private var kayit: [String: Girdi] = [:]
    private var tuz = ""
    private var cerezler: [String: HTTPCookie] = [:]
    /// Karşıdan son gelen iz (ya da "mezar"): geri yollanmaz.
    private var karsidan: [String: String] = [:]
    private var zincir: Task<Void, Never>?
    private var taramaBekliyor = false
    private var yazmaBekliyor = false

    // bağlantı
    private var kanal: TarayiciSatirKanali?
    private(set) var bagli = false
    private var karsiAyar = false
    private var tamAlindi = false
    private(set) var karsiMakine: String?
    private(set) var sonEsitleme: Date?
    private(set) var sonBaglanti = Date.distantPast
    /// Pencere tarafı: bağlanılamıyorsa nedeni (ssh hatası, uygulama yok…). Çerez değeri içermez.
    var ulasilamiyor: String? { didSet { bildir() } }
    var baglaniyor = false { didSet { bildir() } }

    init(rol: Rol, depo: WKHTTPCookieStore) {
        self.rol = rol
        self.depo = depo
        super.init()
    }

    func basla() {
        depo.add(self)
        sirala { await self.ilkTarama() }
        Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in
            MainActor.assumeIsolated { TarayiciEsitleme.ortak?.ayarDenetle() }
        }
    }

    /// İşlemler sırayla: tarama ile karşıdan gelenin uygulanması iç içe geçmesin (yoksa eski değer
    /// "değişti" sanılıp geri yollanırdı).
    @discardableResult
    private func sirala(_ f: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let onceki = zincir
        let t = Task { @MainActor in
            await onceki?.value
            await f()
        }
        zincir = t
        return t
    }

    // MARK: ayar (aç/kapa, eşitleme dışı liste)

    struct Ayar: Equatable {
        var acik: Bool
        var disi: [String]
        var zaman: Double
    }

    private static func imza(_ acik: Bool, _ disi: [String]) -> String { "\(acik)|" + disi.joined(separator: ",") }

    /// defaults'tan oku. Kullanıcı `defaults write` ile elle değiştirdiyse (son görülenden farklı) zamanı
    /// şimdi say: uzlaşmada bu taraf kazanır.
    static func ayarOku() -> Ayar {
        let d = UserDefaults.standard
        let acik = d.object(forKey: TarayiciAd.anahtar("esitle")) as? Bool ?? true
        let disi = (d.stringArray(forKey: TarayiciAd.anahtar("esitleDisi")) ?? []).map(alanNormal).filter { !$0.isEmpty }
        var zaman = d.double(forKey: TarayiciAd.anahtar("esitleZaman"))
        if d.string(forKey: TarayiciAd.anahtar("esitleGorulen")) != imza(acik, disi) {
            zaman = Date().timeIntervalSince1970
            d.set(zaman, forKey: TarayiciAd.anahtar("esitleZaman"))
            d.set(imza(acik, disi), forKey: TarayiciAd.anahtar("esitleGorulen"))
        }
        return Ayar(acik: acik, disi: disi, zaman: zaman)
    }

    static func ayarYaz(_ a: Ayar) {
        let d = UserDefaults.standard
        d.set(a.acik, forKey: TarayiciAd.anahtar("esitle"))
        d.set(a.disi, forKey: TarayiciAd.anahtar("esitleDisi"))
        d.set(a.zaman, forKey: TarayiciAd.anahtar("esitleZaman"))
        d.set(imza(a.acik, a.disi), forKey: TarayiciAd.anahtar("esitleGorulen"))
    }

    private(set) var ayar = TarayiciEsitleme.ayarOku()

    /// Elle (defaults) yapılan değişikliği yakala; bağlıysa karşıya bildir.
    func ayarDenetle() {
        let y = Self.ayarOku()
        guard y != ayar else { return }
        ayarDegisti(y, yerel: true)
    }

    private func ayarDegisti(_ y: Ayar, yerel: Bool) {
        let eski = ayar
        ayar = y
        if yerel, bagli { gonder(["t": "ayar", "acik": y.acik, "disi": y.disi, "zaman": y.zaman,
                                  "makine": Makine.buMakine.rawValue]) }
        // Açıldıysa ya da liste daraldıysa (include) karşıyla yeniden tam mutabakat.
        if bagli, karsiAyar, y.acik, !eski.acik || Set(eski.disi) != Set(y.disi) { tamGonder() }
        bildir()
    }

    static func alanNormal(_ s: String) -> String {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let u = URL(string: t), let h = u.host, t.contains("://") { t = h }
        while t.hasPrefix("*.") || t.hasPrefix(".") { t = String(t.drop { $0 == "*" || $0 == "." }) }
        if let i = t.firstIndex(of: "/") { t = String(t[..<i]) }
        return t
    }

    /// Alan (alt alan adları dahil) eşitleme dışı mı.
    static func disarida(_ alan: String, _ liste: [String]) -> Bool {
        let a = alanNormal(alan)
        return liste.contains { a == $0 || a.hasSuffix("." + $0) }
    }

    // MARK: anahtar, iz

    static func anahtar(_ c: HTTPCookie) -> String { c.name + "\t" + c.domain + "\t" + c.path }

    private func iz(_ c: HTTPCookie) -> String {
        let alanlar = [c.name, c.value, c.domain, c.path,
                       c.expiresDate.map { String(Int($0.timeIntervalSince1970)) } ?? "-",
                       c.isSecure ? "1" : "0", c.isHTTPOnly ? "1" : "0", c.sameSitePolicy?.rawValue ?? ""]
        let h = SHA256.hash(data: Data((tuz + "\u{1}" + alanlar.joined(separator: "\u{1}")).utf8))
        return h.prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: gözlem ve tarama

    nonisolated func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
        DispatchQueue.main.async { MainActor.assumeIsolated { self.taramaIste() } }
    }

    /// Ardışık değişiklikleri birleştir (sayfa yüklenirken onlarca çerez yazılır).
    private func taramaIste() {
        guard !taramaBekliyor else { return }
        taramaBekliyor = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            MainActor.assumeIsolated {
                self.taramaBekliyor = false
                self.sirala { await self.tara() }
            }
        }
    }

    private func ilkTarama() async {
        let simdi = Date().timeIntervalSince1970
        if let d = FileManager.default.contents(atPath: TarayiciAd.esitleKaydi(rol.rawValue)),
           let k = try? JSONDecoder().decode(Kayit.self, from: d) {
            tuz = k.tuz
            kayit = k.girdiler.filter { !$0.value.mezar || simdi - $0.value.z < 30 * 86400 }
        }
        if tuz.isEmpty {
            tuz = (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
            kayit = [:]
        }
        let hepsi = await depo.allCookies()
        var var_: [String: HTTPCookie] = [:]
        for c in hepsi { var_[Self.anahtar(c)] = c }
        for (k, g) in kayit where !g.mezar && var_[k] == nil {
            if let s = g.son {
                // Süresi dolduysa sessizce düş; dolmadıysa uygulama kapalıyken silinmiş: mezar.
                kayit[k] = s <= simdi ? nil : Girdi(z: simdi, iz: "", son: nil, mezar: true)
            } else {
                // Oturum çerezi yeniden başlatmada gitti (yukarıdaki kural).
                kayit[k] = rol == .ana ? Girdi(z: baslangic.timeIntervalSince1970, iz: "", son: nil, mezar: true) : nil
            }
        }
        for (k, c) in var_ {
            let i = iz(c)
            if let g = kayit[k], !g.mezar, g.iz == i { continue }
            kayit[k] = Girdi(z: simdi, iz: i, son: c.expiresDate?.timeIntervalSince1970, mezar: false)
        }
        cerezler = var_
        kaydiYazErtele()
    }

    private func tara() async {
        let hepsi = await depo.allCookies()
        let simdi = Date().timeIntervalSince1970
        var var_: [String: HTTPCookie] = [:]
        for c in hepsi { var_[Self.anahtar(c)] = c }
        var degisen: [String] = [], silinen: [String] = []
        for (k, c) in var_ {
            let i = iz(c)
            if let g = kayit[k], !g.mezar, g.iz == i { continue }
            kayit[k] = Girdi(z: simdi, iz: i, son: c.expiresDate?.timeIntervalSince1970, mezar: false)
            degisen.append(k)
        }
        for (k, g) in kayit where !g.mezar && var_[k] == nil {
            if let s = g.son, s <= simdi + 1 { kayit[k] = nil; continue }   // süresi doldu
            kayit[k] = Girdi(z: simdi, iz: "", son: nil, mezar: true)
            silinen.append(k)
        }
        cerezler = var_
        guard !degisen.isEmpty || !silinen.isEmpty else { return }
        kaydiYazErtele()
        guard bagli, karsiAyar, ayar.acik else { return }
        let c = degisen.compactMap { k -> [String: Any]? in
            guard let cz = var_[k], let g = kayit[k], karsidan[k] != g.iz else { return nil }
            return paket(cz, g.z)
        }
        let m = silinen.compactMap { k -> [String: Any]? in
            guard karsidan[k] != "mezar", let g = kayit[k], !Self.disarida(alanOf(k), ayar.disi) else { return nil }
            return ["k": k, "z": g.z]
        }
        if !c.isEmpty || !m.isEmpty {
            gonder(["t": "fark", "c": c, "m": m])
            sonEsitleme = Date()
            bildir()
        }
    }

    private func alanOf(_ k: String) -> String { String(k.split(separator: "\t", omittingEmptySubsequences: false).dropFirst().first ?? "") }

    /// Gönderilecek çerez; eşitleme dışı ya da süresi dolmuşsa nil.
    private func paket(_ c: HTTPCookie, _ z: Double) -> [String: Any]? {
        if Self.disarida(c.domain, ayar.disi) { return nil }
        if let e = c.expiresDate, e.timeIntervalSinceNow <= 0 { return nil }
        var d: [String: Any] = ["n": c.name, "v": c.value, "d": c.domain, "p": c.path, "s": c.isSecure,
                                "h": c.isHTTPOnly, "z": z]
        if let e = c.expiresDate { d["e"] = e.timeIntervalSince1970 }
        if let s = c.sameSitePolicy { d["ss"] = s.rawValue }
        return d
    }

    private static func cerez(_ d: [String: Any]) -> HTTPCookie? {
        guard let n = d["n"] as? String, let v = d["v"] as? String, let a = d["d"] as? String,
              let p = d["p"] as? String else { return nil }
        var o: [HTTPCookiePropertyKey: Any] = [.name: n, .value: v, .domain: a, .path: p]
        if let e = d["e"] as? Double { o[.expires] = Date(timeIntervalSince1970: e) } else { o[.discard] = "TRUE" }
        if d["s"] as? Bool == true { o[.secure] = "TRUE" }
        if d["h"] as? Bool == true { o[HTTPCookiePropertyKey("HttpOnly")] = "TRUE" }
        if let s = d["ss"] as? String { o[.sameSitePolicy] = s }
        return HTTPCookie(properties: o)
    }

    // MARK: kayıt dosyası (değer yok)

    private func kaydiYazErtele() {
        guard !yazmaBekliyor else { return }
        yazmaBekliyor = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            MainActor.assumeIsolated {
                self.yazmaBekliyor = false
                self.kaydiYaz()
            }
        }
    }

    func kaydiYaz() {
        guard !tuz.isEmpty, let d = try? JSONEncoder().encode(Kayit(tuz: tuz, girdiler: kayit)) else { return }
        let yol = TarayiciAd.esitleKaydi(rol.rawValue)
        try? FileManager.default.createDirectory(atPath: (yol as NSString).deletingLastPathComponent,
                                                 withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let gecici = yol + ".\(getpid()).tmp"
        guard FileManager.default.createFile(atPath: gecici, contents: d, attributes: [.posixPermissions: 0o600]) else { return }
        if rename(gecici, yol) != 0 { unlink(gecici) }
    }

    // MARK: bağlantı

    /// Yedek tarafı: aktarıcının soket bağlantısı (yenisi eskisinin yerini alır).
    func soketBaglandi(_ fd: Int32, _ artan: Data) {
        let k = TarayiciSatirKanali(oku: fd, yaz: fd)
        baglandi(k)
        k.basla(artan: artan)
    }

    /// Kanal kuruldu: önce ayar, karşınınki gelince tam mutabakat.
    func baglandi(_ k: TarayiciSatirKanali) {
        kanal?.kapat()
        kanal = k
        k.satir = { [weak self] d in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.gelen(d, k) } }
        }
        k.bitti = { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.koptu(k) } }
        }
        bagli = true
        baglaniyor = false
        karsiAyar = false
        tamAlindi = false
        ulasilamiyor = nil
        sonBaglanti = Date()
        ayar = Self.ayarOku()
        gonder(["t": "ayar", "acik": ayar.acik, "disi": ayar.disi, "zaman": ayar.zaman, "makine": Makine.buMakine.rawValue])
        bildir()
    }

    private func koptu(_ k: TarayiciSatirKanali) {
        guard kanal === k else { return }
        kanal = nil
        bagli = false
        karsiAyar = false
        tamAlindi = false
        sonBaglanti = Date()
        kaydiYaz()
        bildir()
    }

    func kes() {
        kanal?.kapat()
    }

    private func gonder(_ o: [String: Any]) {
        guard let k = kanal, var d = try? JSONSerialization.data(withJSONObject: o) else { return }
        d.append(0x0a)
        k.gonder(d)
    }

    private func gelen(_ veri: Data, _ k: TarayiciSatirKanali) {
        guard kanal === k, let o = (try? JSONSerialization.jsonObject(with: veri)) as? [String: Any] else { return }
        switch o["t"] as? String {
        case "ayar":
            karsiMakine = o["makine"] as? String
            let karsi = Ayar(acik: o["acik"] as? Bool ?? true,
                             disi: (o["disi"] as? [String] ?? []).map(Self.alanNormal).filter { !$0.isEmpty },
                             zaman: o["zaman"] as? Double ?? 0)
            let ilk = !karsiAyar
            karsiAyar = true
            // Yeni olan kazanır; eşitlikte pencere tarafı (ana). İki taraf aynı sonuca varır.
            let karsiKazanir = karsi.zaman > ayar.zaman || (karsi.zaman == ayar.zaman && rol == .yedek && karsi != ayar)
            if karsiKazanir {
                Self.ayarYaz(karsi)
                ayarDegisti(karsi, yerel: false)
            }
            if ilk, ayar.acik { tamGonder() }
            bildir()
        case "tam", "fark":
            let tam = o["t"] as? String == "tam"
            let c = o["c"] as? [[String: Any]] ?? []
            let m = o["m"] as? [[String: Any]] ?? []
            sirala { await self.uygula(c, m) }
            if tam { tamAlindi = true }
            sonEsitleme = Date()
            bildir()
        default:
            break
        }
    }

    private func tamGonder() {
        sirala {
            await self.tara()
            let c = self.cerezler.compactMap { (k, cz) -> [String: Any]? in
                guard let g = self.kayit[k], !g.mezar else { return nil }
                return self.paket(cz, g.z)
            }
            let m = self.kayit.compactMap { (k, g) -> [String: Any]? in
                guard g.mezar, !Self.disarida(self.alanOf(k), self.ayar.disi) else { return nil }
                return ["k": k, "z": g.z]
            }
            self.gonder(["t": "tam", "c": c, "m": m])
            self.sonEsitleme = Date()
            self.bildir()
        }
    }

    /// Karşıdan gelenler: daha yeniyse uygula; önce kayda işle (yankı olmasın).
    private func uygula(_ c: [[String: Any]], _ m: [[String: Any]]) async {
        guard ayar.acik else { return }
        let simdi = Date().timeIntervalSince1970
        var degisti = false
        func yeniMi(_ k: String, _ z: Double, _ i: String) -> Bool {
            guard let g = kayit[k] else { return true }
            if z > g.z { return true }
            if z < g.z { return false }
            return rol == .yedek && g.iz != i   // eşitlikte ana kazanır
        }
        for d in c {
            guard let cz = Self.cerez(d), let z = d["z"] as? Double else { continue }
            if Self.disarida(cz.domain, ayar.disi) { continue }
            if let e = cz.expiresDate, e.timeIntervalSince1970 <= simdi { continue }
            let k = Self.anahtar(cz), i = iz(cz)
            guard yeniMi(k, z, i) else { continue }
            if kayit[k]?.mezar == false, kayit[k]?.iz == i { kayit[k]?.z = z; continue }
            kayit[k] = Girdi(z: z, iz: i, son: cz.expiresDate?.timeIntervalSince1970, mezar: false)
            karsidan[k] = i
            cerezler[k] = cz
            await depo.setCookie(cz)
            degisti = true
        }
        for d in m {
            guard let k = d["k"] as? String, let z = d["z"] as? Double else { continue }
            if Self.disarida(alanOf(k), ayar.disi) { continue }
            guard yeniMi(k, z, "") else { continue }
            if kayit[k]?.mezar == true { kayit[k]?.z = z; continue }
            kayit[k] = Girdi(z: z, iz: "", son: nil, mezar: true)
            karsidan[k] = "mezar"
            if let cz = cerezler.removeValue(forKey: k) { await depo.deleteCookie(cz) }
            degisti = true
        }
        if degisti { kaydiYazErtele() }
    }

    // MARK: durum

    enum Gosterge { case kapali, esitleniyor, esitlendi, ulasilamiyor, bekliyor }

    var gosterge: Gosterge {
        if !ayar.acik { return .kapali }
        if bagli { return (karsiAyar && tamAlindi) ? .esitlendi : .esitleniyor }
        if baglaniyor { return .esitleniyor }
        if rol == .ana { return ulasilamiyor != nil ? .ulasilamiyor : .esitleniyor }
        return .bekliyor
    }

    var durumMetni: String {
        let karsi = rol == .ana ? (Self.yedekMakinesi?.gorunenAd ?? "?") : (karsiMakine ?? String(localized: "window"))
        switch gosterge {
        case .kapali: return String(localized: "off")
        case .esitleniyor: return String(localized: "syncing")
        case .esitlendi: return String(localized: "synced (\(karsi))")
        case .ulasilamiyor: return String(localized: "can't reach \(karsi)") + (ulasilamiyor.map { ": \($0)" } ?? "")
        case .bekliyor: return String(localized: "no window connected (syncs when a Tinux window connects)")
        }
    }

    private func bildir() {
        NotificationCenter.default.post(name: Self.durumDegisti, object: nil)
    }

    // MARK: `tinux browser sync …`

    func komut(_ args: [String]) async throws -> [String: Any] {
        let alt = args.first?.lowercased() ?? "status"
        var a = Self.ayarOku()
        if a != ayar { ayarDegisti(a, yerel: true) }
        switch alt {
        case "status", "durum":
            await sirala { await self.tara() }.value
            return durum()
        case "exclude", "include":
            guard args.count >= 2 else { throw TarayiciKomut.Hata(String(localized: "sync \(alt) <domain>")) }
            let alan = Self.alanNormal(args[1])
            guard !alan.isEmpty, alan.contains(".") || alan == "localhost" else { throw TarayiciKomut.Hata(String(localized: "invalid domain: \(args[1])")) }
            if alt == "exclude" {
                if !a.disi.contains(alan) { a.disi.append(alan) }
            } else {
                guard a.disi.contains(alan) else { throw TarayiciKomut.Hata(String(localized: "\(alan) is not on the sync exclusion list")) }
                a.disi.removeAll { $0 == alan }
            }
            a.zaman = Date().timeIntervalSince1970
            Self.ayarYaz(a)
            ayarDegisti(a, yerel: true)
            let ek = alt == "exclude"
                ? String(localized: "\(alan) (and its subdomains) is no longer synced in either direction. Copies synced earlier stay on the other side.")
                : String(localized: "\(alan) is synced again.")
            return ["text": ek, "data": ["excluded": a.disi]]
        case "off", "on":
            a.acik = alt == "on"
            a.zaman = Date().timeIntervalSince1970
            Self.ayarYaz(a)
            ayarDegisti(a, yerel: true)
            if !a.acik, rol == .ana { kes() }
            return ["text": a.acik ? String(localized: "cookie sync on") : String(localized: "cookie sync off"), "data": ["enabled": a.acik]]
        default:
            throw TarayiciKomut.Hata(String(localized: "sync status | exclude <domain> | include <domain> | off | on"))
        }
    }

    private func durum() -> [String: Any] {
        var sayim: [String: Int] = [:]
        for c in cerezler.values {
            var a = c.domain.lowercased()
            while a.hasPrefix(".") { a.removeFirst() }
            sayim[a, default: 0] += 1
        }
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let son = sonEsitleme.map { t in let z = f.string(from: t), n = Int(-t.timeIntervalSinceNow); return String(localized: "\(z) (\(n) s ago)") } ?? String(localized: "not yet")
        let taraf = rol == .ana ? String(localized: "\(Marka.ad) window @ \(Makine.buMakine.rawValue)") : String(localized: "backup browser @ \(Makine.buMakine.rawValue)")
        var satirlar = [
            (ayar.acik ? String(localized: "cookie sync: on") : String(localized: "cookie sync: off")) + " · \(durumMetni)",
            String(localized: "this side: \(taraf) · last sync: \(son)"),
            String(localized: "excluded from sync: ") + (ayar.disi.isEmpty ? String(localized: "(none)") : ayar.disi.joined(separator: ", ")),
            String(localized: "cookies (this side, \(cerezler.count)):"),
        ]
        for (a, n) in sayim.sorted(by: { $0.key < $1.key }) {
            satirlar.append("  \(a)  \(n)" + (Self.disarida(a, ayar.disi) ? "  " + String(localized: "[excluded from sync]") : ""))
        }
        return ["text": satirlar.joined(separator: "\n"),
                "data": ["enabled": ayar.acik, "state": durumMetni, "side": rol.rawValue,
                         "last_sync": sonEsitleme?.timeIntervalSince1970 ?? NSNull(), "excluded": ayar.disi,
                         "domains": sayim] as [String: Any]]
    }
}

// MARK: - satır kanalı (soket ya da ssh boruları)

/// Satır başına bir JSON: okuma bir iş parçacığında, yazma seri kuyrukta.
final class TarayiciSatirKanali: @unchecked Sendable {
    private let oku: Int32
    private let yaz: Int32
    private let kuyruk = DispatchQueue(label: "tinux-esitle-yaz")
    private let kilit = NSLock()
    private var kapali = false
    var satir: (@Sendable (Data) -> Void)?
    var bitti: (@Sendable () -> Void)?

    init(oku: Int32, yaz: Int32) {
        self.oku = oku
        self.yaz = yaz
    }

    func basla(artan: Data = Data()) {
        let t = Thread { [self] in
            var tampon = artan
            var b = [UInt8](repeating: 0, count: 65536)
            while true {
                while let i = tampon.firstIndex(of: 0x0a) {
                    let s = tampon[tampon.startIndex..<i]
                    tampon = Data(tampon[(i + 1)...])
                    if !s.isEmpty { satir?(Data(s)) }
                }
                if tampon.count > 64 << 20 { break }
                let n = read(oku, &b, b.count)
                if n < 0 && errno == EINTR { continue }
                if n <= 0 { break }
                tampon.append(contentsOf: b[0..<n])
            }
            kapat()
            if oku != yaz { close(oku) }
            bitti?()
        }
        t.name = "tinux-esitle-oku"
        t.start()
    }

    func gonder(_ d: Data) {
        kuyruk.async { [self] in
            kilit.lock()
            let k = kapali
            kilit.unlock()
            if k { return }
            d.withUnsafeBytes { p in
                var off = 0
                while off < p.count {
                    let n = write(yaz, p.baseAddress! + off, p.count - off)
                    if n < 0 && errno == EINTR { continue }
                    if n <= 0 { break }
                    off += n
                }
            }
        }
    }

    func kapat() {
        kilit.lock()
        defer { kilit.unlock() }
        guard !kapali else { return }
        kapali = true
        if oku == yaz {
            shutdown(oku, SHUT_RDWR)
            kuyruk.async { close(self.oku) }
        } else {
            close(yaz)   // ssh'nin girdisi kapanır → uzak aktarıcı çıkar → okuyucu EOF görür, `oku`yu kapatır
        }
    }
}

// MARK: - pencere tarafı: ssh kanalı

/// Tinux penceresinden yedek makineye ayrı bir ssh bağlantısı; uzak komut eşitleme aktarıcısı.
/// Köprüyle aynı hedef ve seçenekler, aynı yeniden deneme. Uzak uygulama yolu: defaults
/// tinux.tarayici.uzakUygulama ya da /Applications/Tinux.app, ~/Applications/Tinux.app.
@MainActor
final class TarayiciEsitleKanali {
    let makine: Makine
    let esitleme: TarayiciEsitleme
    private var surec: Process?
    private var sonrakiDeneme = Date.distantPast
    private var bekleme: TimeInterval = 5
    private var hazirlaniyor = false

    init(makine: Makine, esitleme: TarayiciEsitleme) {
        self.makine = makine
        self.esitleme = esitleme
        esitleme.basla()
    }

    private var denemeArgumanlari: [String]? {
        guard let s = ProcessInfo.processInfo.environment["TINUX_TARAYICI_SSH"], !s.isEmpty else { return nil }
        return s.split(separator: " ").map(String.init)
    }

    private var erisilebilir: Bool {
        if denemeArgumanlari != nil { return true }
        if ProcessInfo.processInfo.environment["TINUX_SAHTE_UZAK"] != nil { return false }
        let d = Durum.ortak
        return d.sonBasari[makine.ad] != nil && d.hatalar[makine.ad] == nil
    }

    func denetle() {
        guard esitleme.ayar.acik else {
            if surec != nil { durdur() }
            return
        }
        guard surec == nil, !hazirlaniyor, Date() >= sonrakiDeneme else { return }
        guard erisilebilir else {
            if esitleme.ulasilamiyor == nil { esitleme.ulasilamiyor = String(localized: "\(makine.ad.gorunenAd) unreachable") }
            return
        }
        hazirlaniyor = true
        esitleme.baglaniyor = true
        Task { await baslat() }
    }

    private static func sq(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    private func uzakKomut() -> String {
        let ad = TinuxAd.ad + ".app"
        var adaylar: [String] = []
        if let u = ProcessInfo.processInfo.environment["TINUX_TARAYICI_UZAK_UYGULAMA"] ?? TinuxAyar.ortak.dosya.browser?.remoteApp
            ?? UserDefaults.standard.string(forKey: TarayiciAd.anahtar("uzakUygulama")), !u.isEmpty {
            adaylar.append(Self.sq(u))
        }
        adaylar += [Self.sq("/Applications/" + ad), "\"$HOME/Applications/\(ad)\""]
        return "for a in \(adaylar.joined(separator: " ")); do if [ -x \"$a/Contents/MacOS/ghostty\" ]; then exec \"$a/Contents/MacOS/ghostty\" \(TarayiciAd.esitleArgumani); fi; done; echo \"\(ad) yok\" >&2; exit 3"
    }

    private func baslat() async {
        defer { hazirlaniyor = false }
        let hedefArg: [String]
        if let d = denemeArgumanlari { hedefArg = d }
        else { hedefArg = makine.sshSecenekleri + [await makine.sshHedefi()] }
        guard esitleme.ayar.acik else { esitleme.baglaniyor = false; return }

        var gir: [Int32] = [0, 0], cik: [Int32] = [0, 0]
        guard pipe(&gir) == 0 else { esitleme.baglaniyor = false; ertele(String(localized: "could not open a pipe")); return }
        guard pipe(&cik) == 0 else { close(gir[0]); close(gir[1]); esitleme.baglaniyor = false; ertele(String(localized: "could not open a pipe")); return }
        for fd in [gir[1], cik[0]] { _ = fcntl(fd, F_SETFD, FD_CLOEXEC) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        p.arguments = ["-T", "-o", "BatchMode=yes", "-o", "ConnectTimeout=8",
                       "-o", "ServerAliveInterval=15", "-o", "ServerAliveCountMax=3",
                       "-o", "ControlMaster=no", "-o", "ControlPath=none", "-o", "RemoteCommand=none",
                       "-o", "RequestTTY=no", "-o", "PermitLocalCommand=no"] + hedefArg + [uzakKomut()]
        let cocukGir = FileHandle(fileDescriptor: gir[0], closeOnDealloc: true)
        let cocukCik = FileHandle(fileDescriptor: cik[1], closeOnDealloc: true)
        let e = Pipe()
        p.standardInput = cocukGir
        p.standardOutput = cocukCik
        p.standardError = e
        let hataKutusu = TarayiciHataKutusu()
        e.fileHandleForReading.readabilityHandler = { f in
            let d = f.availableData
            if !d.isEmpty { hataKutusu.ekle(String(decoding: d, as: UTF8.self)) }
        }
        let k = TarayiciSatirKanali(oku: cik[0], yaz: gir[1])
        p.terminationHandler = { [weak self] q in
            let kod = q.terminationStatus
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    e.fileHandleForReading.readabilityHandler = nil
                    k.kapat()
                    self?.bitti(kod, hataKutusu.son)
                }
            }
        }
        do { try p.run() } catch {
            close(gir[1]); close(cik[0])
            esitleme.baglaniyor = false
            ertele(String(localized: "could not start ssh"))
            return
        }
        try? cocukGir.close()
        try? cocukCik.close()
        surec = p
        baglanmaZamani = Date()
        esitleme.baglandi(k)
        k.basla()
        NSLog("\(TinuxAd.ad) çerez eşitleme (\(makine.ad.rawValue)): bağlandı")
    }

    private var baglanmaZamani = Date.distantPast

    private func bitti(_ kod: Int32, _ hata: String) {
        surec = nil
        // Uzun süre açık kalmış bir bağlantı koptuysa (öbür Mac uyudu, ağ değişti) beklemeyi sıfırla.
        if Date().timeIntervalSince(baglanmaZamani) > 60 { bekleme = 5 }
        let neden: String
        switch kod {
        case 3: neden = String(localized: "\(TinuxAd.ad).app is not installed on \(makine.ad.gorunenAd)")
        case 255: neden = hata.isEmpty ? String(localized: "ssh connection failed") : hata
        default: neden = hata.isEmpty ? String(localized: "connection closed (\(kod))") : hata
        }
        NSLog("\(TinuxAd.ad) çerez eşitleme (\(makine.ad.rawValue)) kapandı: \(kod)")
        if denemeArgumanlari == nil, kod == 255 { makine.hedefiUnut() }
        esitleme.baglaniyor = false
        if esitleme.ayar.acik { ertele(neden) }
    }

    private func ertele(_ neden: String) {
        esitleme.ulasilamiyor = neden
        sonrakiDeneme = Date().addingTimeInterval(bekleme)
        bekleme = min(120, bekleme * 2)
    }

    func durdur() {
        esitleme.kes()
        surec?.terminate()
        surec = nil
    }
}
