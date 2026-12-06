// Tinux iOS: eşleştirilmiş makineler ve her birine tek ssh bağlantısı; bağlantının üstündeki uzak
// işler (liste, yeni oturum, dosya yükleme, bağlanma/izleme komutları).
//
// `Baglanti.ortak`: bu cihazın anahtarı, makine kayıtları, ayarlar. `MakineBaglantisi`: bir makineye
// canlı bağlantı. Yol: makinenin aday adresleri (QR'daki sıra, en yereli önce) yarışır; yerel
// adresler hemen (kısa aralıklarla), tailnet adresleri 1 sn sonra ya da yereller hata verince.
// Tailnet adresine cihazın Tailscale'i açıksa doğrudan, değilse ve ayarlarda açıksa uygulama içi
// düğümle (Tailnet.swift) gidilir. Önce kimliği doğrulanan kazanır; hangisi olduğu `yol`da. Sunucu
// anahtarı sabitlemesi adrese değil makineye bağlıdır. Uygulama arka plana geçince bağlantılar
// bilerek kapatılır (tmux oturumu yaşar); öne gelince ekranlar kendiliğinden yeniden bağlanır.
import Combine
import CryptoKit
import Foundation
import NIOSSH
import SwiftUI

enum BaglantiDurumu: Equatable {
    case yok
    case baglaniyor
    case bagli
    case hata(String)
    /// Eski (QR'sız) makinede ilk bağlantı: sunucu anahtarı kullanıcıya gösterilir.
    case onayBekliyor(anahtar: String, degisti: Bool)
}

@MainActor
final class Baglanti: ObservableObject {
    static let ortak = Baglanti()

    // MARK: ayarlar

    @AppStorage("tinux.yaziBoyu") var yaziBoyu = 11.0
    /// Telefonun adı (anahtar dosyası ve açık anahtarın açıklaması); boşsa cihaz adı.
    @AppStorage("tinux.telefonAdi") var telefonAdiAyari = ""

    /// Ekran görüntüsü kipi (`-demo`): uydurma makineler/oturumlar, ağ yok, hiçbir şey kaydedilmez.
    let demo = ProcessInfo.processInfo.arguments.contains("-demo")

    @Published private(set) var makineler: [Makine] = []
    /// Son taranan eşleştirme (anahtar dosyası ve "Bağlan" adımı).
    @Published var sonEslestirme: SonEslestirme?
    @Published var eslestirmeAcik = false
    @Published var eslestirmeHatasi: String?
    /// Ayarlar paneli açık mı (soldan gelir; liste çubuğundaki dişli ve reddedilen anahtar kartındaki
    /// "Ayarlar" düğmesi açar). Gezinme yığınında değil: yığın sağdan iter, düğme solda.
    @Published var ayarlariAc = false

    let anahtar: Curve25519.Signing.PrivateKey?
    let anahtarHatasi: String?

    private var baglantilar: [String: MakineBaglantisi] = [:]
    private var izleyiciler: [String: AnyCancellable] = [:]
    @Published private(set) var onPlanda = true

    private init() {
        do {
            anahtar = try Anahtar.yukleVeyaUret()
            anahtarHatasi = nil
        } catch {
            anahtar = nil
            anahtarHatasi = error.localizedDescription
        }
        if demo {
            makineler = Demo.makineler
        } else {
            MakineDeposu.eskiKurulumuTasi()
            makineler = MakineDeposu.oku()
        }
    }

    var telefonAdi: String {
        let a = telefonAdiAyari.trimmingCharacters(in: .whitespacesAndNewlines)
        return a.isEmpty ? UIDevice.current.name : a
    }

    /// "ssh-ed25519 AAAA… tinux-ios@<telefon adı>"
    var acikAnahtar: String {
        guard let k = anahtar else { return "" }
        return Anahtar.acikMetin(k, cihaz: telefonAdi)
    }

    var parmakIzi: String { acikAnahtar.isEmpty ? "?" : Anahtar.parmakIzi(acikAnahtar) }

    /// `tinux phone add` komutu (anahtar dosyası gönderilemezse, makinede elle).
    var eklemeKomutu: String { "tinux phone add " + sq(acikAnahtar) + " --name " + sq(telefonAdi) }

    // MARK: makineler

    func kayit(_ id: String) -> Makine? { makineler.first { $0.id == id } }

    func ton(_ id: String) -> MakineTonu {
        let i = makineler.firstIndex { $0.id == id }
        return MakineTonu(i.map { makineler[$0].renk } ?? nil, sira: i ?? 0)
    }

    func etiket(_ id: String) -> MakineEtiketi {
        MakineEtiketi(id: id, ad: kayit(id)?.ad ?? id, ton: ton(id))
    }

    /// Makinenin bağlantısı (yoksa oluşturulur; bağlanmaz).
    func makine(_ id: String) -> MakineBaglantisi {
        if let b = baglantilar[id] { return b }
        let b = MakineBaglantisi(id: id)
        baglantilar[id] = b
        izleyiciler[id] = b.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        return b
    }

    private func kaydet() {
        if !demo { MakineDeposu.yaz(makineler) }
    }

    /// Taranan/yapıştırılan/açılan eşleştirme bağlantısı.
    @discardableResult
    func eslestir(_ metin: String) -> Bool {
        do {
            let y = try EslestirmeYuku.coz(metin)
            let (l, sonuc) = MakineDeposu.isle(y, makineler)
            for (id, s) in sonuc where s == .guncellendi { baglantilar[id]?.sifirla() }
            // Eski kayıt kimlik değiştirdiyse eski bağlantısı kapansın.
            for id in baglantilar.keys where !l.contains(where: { $0.id == id }) { makineyiKapat(id) }
            makineler = l
            kaydet()
            sonEslestirme = SonEslestirme(oturum: y.s, kimden: y.from, makineler: y.m.map(\.id), sonuclar: sonuc)
            eslestirmeHatasi = nil
            eslestirmeAcik = true
            return true
        } catch {
            eslestirmeHatasi = error.localizedDescription
            eslestirmeAcik = true
            return false
        }
    }

    /// Telefon → Mac anahtar dosyasının içeriği (sözleşme §2).
    func anahtarDosyasi() -> AnahtarDosyasi {
        AnahtarDosyasi(s: sonEslestirme?.oturum ?? "", name: telefonAdi, key: acikAnahtar,
                       machines: sonEslestirme?.makineler ?? makineler.map(\.id))
    }

    /// Paylaşım için geçici dosya: "<telefon adı>.tinuxkey".
    func anahtarDosyasiYaz() -> URL? {
        let d = FileManager.default.temporaryDirectory.appendingPathComponent("tinuxkey", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        let u = d.appendingPathComponent(AnahtarDosyasi.dosyaAdi(telefonAdi))
        do { try anahtarDosyasi().veri().write(to: u, options: .atomic) } catch { return nil }
        return u
    }

    func yenidenAdlandir(_ id: String, _ ad: String) {
        let a = ad.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !a.isEmpty, let i = makineler.firstIndex(where: { $0.id == id }) else { return }
        makineler[i].ad = a
        kaydet()
    }

    func kaldir(_ id: String) {
        makineyiKapat(id)
        makineler.removeAll { $0.id == id }
        kaydet()
        Durum.ortak.makineKaldirildi(id)
    }

    private func makineyiKapat(_ id: String) {
        baglantilar[id]?.sifirla()
        baglantilar[id] = nil
        izleyiciler[id] = nil
    }

    /// Bağlantı başarılı: QR'daki parmak iziyle eşleşen anahtarı sabitle.
    func sabitle(_ id: String, _ k: String) {
        guard let i = makineler.firstIndex(where: { $0.id == id }) else { return }
        makineler[i].sabitAnahtar = k
        kaydet()
    }

    /// Eski makinede sabitlenmiş anahtarı unut (yeniden sorulur).
    func sabitiUnut(_ id: String) {
        guard let i = makineler.firstIndex(where: { $0.id == id }) else { return }
        makineler[i].sabitAnahtar = nil
        kaydet()
        baglantilar[id]?.sifirla()
    }

    /// Onay bekleyen ilk makine (eski kurulum, TOFU).
    var onayBekleyen: (String, String, Bool)? {
        for m in makineler {
            if case .onayBekliyor(let a, let d) = baglantilar[m.id]?.durum { return (m.id, a, d) }
        }
        return nil
    }

    /// Anahtarı reddeden makineler (eşleştirme tamamlanmamış).
    var reddedenler: [Makine] { makineler.filter { baglantilar[$0.id]?.reddedildi == true } }

    // MARK: ön/arka plan

    func arkaPlanaGecti() {
        Tani.yaz("uygulama", nil, "arka plana geçti: bağlantılar kapatılıyor")
        onPlanda = false
        baglantilar.values.forEach { $0.arkaPlanaGecti() }
    }

    func onPlanaGeldi() {
        Tani.yaz("uygulama", nil, "ön plana geldi")
        onPlanda = true
    }

    /// Bir hatayı kullanıcıya göstermek için kısa metin.
    nonisolated static func okunur(_ e: Error) -> String {
        if let h = e as? LocalizedError, let d = h.errorDescription { return d }
        let s = String(describing: e)
        if s.contains("connectTimeout") || s.contains("timeout") { return String(localized: "timed out") }
        if s.contains("connectionRefused") || s.contains("Connection refused") {
            return String(localized: "connection refused (is sshd / Remote Login on?)")
        }
        if s.contains("tcpShutdown") || s.contains("connectionReset") || s.contains("ioOnClosedChannel") || s.contains("alreadyClosed") {
            return String(localized: "the connection was closed")
        }
        if s.contains("NIOConnectionError") || s.contains("unreachable") || s.contains("No route") {
            return String(localized: "unreachable")
        }
        return s.count > 160 ? String(s.prefix(160)) + "…" : s
    }

    #if DEBUG
    /// Deneme: tailnet yolu gömülü düğüm yerine bu adrese bir soket çifti köprüsüyle gider
    /// (`tailscale_dial`ın verdiği tanımlayıcının aynısı: AF_UNIX çiftin bir ucu).
    static var denemeKoprusu: (String, Int)?
    #endif
}

// MARK: - bir makineye bağlantı

@MainActor
final class MakineBaglantisi: ObservableObject {
    let id: String

    @Published private(set) var durum: BaglantiDurumu = .yok
    /// Her yeni bağlantıda artar.
    @Published private(set) var kusak = 0
    /// Son bağlantının yolu ("local network", "tailnet", …) ve adresi.
    @Published private(set) var yol: String?
    /// Tanı: son denemede sunulan (imzalayan) anahtarın parmak izi ve son hatanın türü/metni.
    @Published private(set) var sunulanIz: String?
    @Published private(set) var sonHata: String?
    /// Makine bu telefonun anahtarını reddetti: eşleştirme kartı yalnız o zaman görünür.
    @Published private(set) var reddedildi = false

    /// Makinedeki tmux (rapordan; ilk rapordan önce PATH'teki ya da Homebrew'unki).
    var tmux = "\"$(command -v tmux || echo /opt/homebrew/bin/tmux)\""

    private var ssh: SSHBaglanti?
    private var kuruluyor: Task<SSHBaglanti, Error>?
    private var nabiz: Task<Void, Never>?

    init(id: String) { self.id = id }

    var kayit: Makine? { Baglanti.ortak.kayit(id) }

    /// tmux soket seçeneği (yalnız DEBUG denemesinde: `TINUX_TMUX_SOKET=<ad>` ya da `id=ad,id2=ad2,*=ad3`).
    var soketSecenegi: String {
        #if DEBUG
        if let s = ProcessInfo.processInfo.environment["TINUX_TMUX_SOKET"], !s.isEmpty {
            if !s.contains("=") { return " -L " + sq(s) }
            var varsayilan: String?
            for p in s.split(separator: ",") {
                let kv = p.split(separator: "=", maxSplits: 1).map(String.init)
                if kv.count == 2, kv[0] == id { return " -L " + sq(kv[1]) }
                if kv.count == 2, kv[0] == "*" { varsayilan = kv[1] }
            }
            if let v = varsayilan { return " -L " + sq(v) }
        }
        #endif
        return ""
    }

    private var tmuxKomutu: String { tmux + soketSecenegi }

    // MARK: bağlantı

    /// Canlı bağlantı; yoksa kurulur (aynı anda tek kurulum).
    func baglanti() async throws -> SSHBaglanti {
        let b = Baglanti.ortak
        guard !b.demo else { throw UzakHata(String(localized: "Demo mode: no network.")) }
        guard b.onPlanda else {
            Tani.yaz(id, nil, "bağlantı istenmedi: uygulama ön planda değil")
            throw SSHHata.kapandi
        }
        if let s = ssh, s.acik { return s }
        if let t = kuruluyor { return try await t.value }
        guard let k = b.anahtar else {
            throw UzakHata(String(localized: "This device has no ssh key: \(b.anahtarHatasi ?? "?")"))
        }
        guard let m = kayit else { throw UzakHata(String(localized: "This machine was removed.")) }
        if case .onayBekliyor = durum { throw SSHHata.sunucuAnahtariBilinmiyor(NIOSSHPrivateKey(ed25519Key: k).publicKey) }
        let yollar = MakineBaglantisi.yarisYollari(m, anahtar: k)
        sunulanIz = Anahtar.parmakIzi(String(openSSHPublicKey: NIOSSHPrivateKey(ed25519Key: k).publicKey))
        durum = .baglaniyor
        Tani.yaz(id, nil, "yarış başlıyor: \(yollar.map { "\($0.ad) +\($0.gecikme)s" }.joined(separator: ", ")) · tailnet \(GomuluTailnet.acik ? "açık" : "kapalı")/\(GomuluTailnet.katildi() ? "katılmış" : "katılmamış")")
        let mid0 = id
        let t = Task { try await MakineBaglantisi.yaris(yollar, makine: m.ad, id: mid0) }
        kuruluyor = Task { try await t.value.0 }
        defer { kuruluyor = nil }
        do {
            let (s, y) = try await t.value
            guard b.onPlanda else {
                Tani.yaz(id, nil, "yarış kazanıldı ama uygulama ön planda değil: kapatılıyor")
                s.kapat("istemci: uygulama ön planda değil"); throw SSHHata.kapandi
            }
            if let p = s.sabitlenecek { b.sabitle(id, p) }
            ssh = s
            yol = y
            durum = .bagli
            reddedildi = false
            sonHata = nil
            kusak += 1
            let mid = id
            Tani.yaz(id, nil, "bağlandı: \(y)")
            s.kanal.closeFuture.whenComplete { _ in
                Task { @MainActor in Baglanti.ortak.makine(mid).koptu(s) }
            }
            nabziBaslat()
            return s
        } catch let h as SSHHata {
            Tani.yaz(id, nil, "bağlanamadı: \(Tani.hata(h))")
            sonHata = h.localizedDescription
            switch h {
            case .sunucuAnahtariBilinmiyor(let k):
                durum = .onayBekliyor(anahtar: String(openSSHPublicKey: k), degisti: false)
            case .kimlikReddedildi:
                reddedildi = true
                durum = .hata(h.localizedDescription)
            default:
                durum = .hata(h.localizedDescription)
            }
            throw h
        } catch {
            Tani.yaz(id, nil, "bağlanamadı: \(Tani.hata(error))")
            sonHata = Baglanti.okunur(error)
            durum = .hata(Baglanti.okunur(error))
            throw error
        }
    }

    // MARK: yol yarışı

    struct Yol: Sendable {
        let ad: String
        /// Bu yol, önceki yollar bu kadar süre sonuç vermezse başlar (öncekilerin hepsi hata verirse hemen).
        let gecikme: TimeInterval
        let kur: @Sendable () async throws -> (SSHBaglanti, String)
    }

    static func yarisYollari(_ m: Makine, anahtar k: Curve25519.Signing.PrivateKey) -> [Yol] {
        var yollar: [Yol] = []
        let p = m.port
        let yerelAd = String(localized: "local network")
        for (i, a) in m.yerelAdresler.enumerated() {
            yollar.append(Yol(ad: "\(yerelAd) (\(a))", gecikme: Double(i) * 0.25) {
                (try await SSHBaglanti.kur(.tcp(a, p, zaman: 2.5), makine: m, anahtar: k, yol: "yerel \(a)"), yerelAd)
            })
        }
        let ilkTailnet = m.yerelAdresler.isEmpty ? 0.0 : 1.0
        #if DEBUG
        if let (h, hp) = Baglanti.denemeKoprusu {
            yollar.append(Yol(ad: "tailnet", gecikme: ilkTailnet) {
                let fd = try TinuxDeneme.kopru(h, hp)
                return (try await SSHBaglanti.kur(.soket(fd), makine: m, anahtar: k, yol: "deneme köprüsü"),
                        String(localized: "tailnet · built-in") + " (test bridge)")
            })
            return yollar
        }
        #endif
        // The phone's own Tailscale and the built-in node race each other: which one exists is not
        // guessed from address ranges (the cellular interface gets a 100.64.0.0/10 CGNAT address too).
        for (i, a) in m.tailnetAdresleri.enumerated() {
            yollar.append(Yol(ad: "tailnet (\(a))", gecikme: ilkTailnet + Double(i) * 0.25) {
                (try await SSHBaglanti.kur(.tcp(a, p, zaman: 4), makine: m, anahtar: k, yol: "tailnet \(a)"), "tailnet")
            })
            #if canImport(TailscaleKit)
            guard GomuluTailnet.acik else { continue }
            yollar.append(Yol(ad: "built-in tailnet (\(a))", gecikme: ilkTailnet + Double(i) * 0.25) {
                let yad = "gömülü tailnet \(a)"
                Tani.yaz(m.id, yad, "düğüm bekleniyor (\(await GomuluTailnet.ortak.metin))")
                let c: TailnetCekirdek
                do { c = try await GomuluTailnet.ortak.hazir(zaman: 20) } catch {
                    Tani.yaz(m.id, yad, "düğüm hazır değil: \(Tani.hata(error))")
                    throw error
                }
                let fd: Int32
                do { fd = try await c.bagla(a, port: p) } catch {
                    Tani.yaz(m.id, yad, "tailscale_dial hata: \(Tani.hata(error)); düğüm yenileniyor")
                    await GomuluTailnet.ortak.yenile()       // askıdan dönüşte bayat düğüm: sonraki deneme yeniden kurar
                    throw error
                }
                return (try await SSHBaglanti.kur(.soket(fd), makine: m, anahtar: k, yol: yad),
                        String(localized: "tailnet · built-in"))
            })
            #endif
        }
        return yollar
    }

    /// For tests: names of the paths that would race for this machine (no connection is made).
    static func yarisYolAdlari(_ m: Makine) -> [String] {
        #if DEBUG
        let eski = Baglanti.denemeKoprusu
        Baglanti.denemeKoprusu = nil
        defer { Baglanti.denemeKoprusu = eski }
        #endif
        return yarisYollari(m, anahtar: Curve25519.Signing.PrivateKey()).map(\.ad)
    }

    /// Yolları yarıştır: önce kimliği doğrulanan kazanır, kaybedenin geç gelen bağlantısı kapatılır.
    /// Makineye ulaşıldığını gösteren hatalar (sunucu anahtarı, kimlik reddi) yarışı hemen bitirir.
    nonisolated static func yaris(_ yollar: [Yol], makine: String, id: String = "-") async throws -> (SSHBaglanti, String) {
        guard !yollar.isEmpty else { throw UzakHata(String(localized: "\(makine) has no addresses.")) }
        let h = Hakem(sayi: yollar.count, makine: makine)
        return try await withCheckedThrowingContinuation { devam in
            h.devam = devam
            for (i, y) in yollar.enumerated() {
                Task.detached {
                    let son = Date().addingTimeInterval(y.gecikme)
                    while Date() < son, !h.bittiMi, !h.oncekiHataVar(i) {
                        try? await Task.sleep(for: .milliseconds(100))
                    }
                    if h.bittiMi { h.hata(i, y.ad, SSHHata.kapandi); return }
                    let basla = Date()
                    do {
                        let (s, ad) = try await y.kur()
                        if h.kazan(s, ad) {
                            Tani.yaz(id, y.ad, "yarışı kazandı (\(SSHBaglanti.ms(basla)))")
                        } else {
                            Tani.yaz(id, y.ad, "geç geldi, kapatılıyor (\(SSHBaglanti.ms(basla)))")
                            s.kapat("istemci: yarışı kaybeden yol")
                        }
                    } catch {
                        Tani.yaz(id, y.ad, "yol başarısız (\(SSHBaglanti.ms(basla))): \(Tani.hata(error))")
                        h.hata(i, y.ad, error)
                    }
                }
            }
        }
    }

    private final class Hakem: @unchecked Sendable {
        private let kilit = NSLock()
        var devam: CheckedContinuation<(SSHBaglanti, String), Error>?
        private var kalan: Int
        private let makine: String
        private var hatalar: [Int: (String, Error)] = [:]
        init(sayi: Int, makine: String) { kalan = sayi; self.makine = makine }

        var bittiMi: Bool { kilit.withLock { devam == nil } }
        func oncekiHataVar(_ i: Int) -> Bool { kilit.withLock { i > 0 && (0..<i).allSatisfy { hatalar[$0] != nil } } }

        func kazan(_ s: SSHBaglanti, _ ad: String) -> Bool {
            let d: CheckedContinuation<(SSHBaglanti, String), Error>? = kilit.withLock {
                kalan -= 1
                let d = devam; devam = nil; return d
            }
            d?.resume(returning: (s, ad))
            return d != nil
        }

        func hata(_ i: Int, _ ad: String, _ e: Error) {
            // Sunucu anahtarı sorunu kesin (güvenlik): yarış hemen biter. Anahtar reddi kesin değil:
            // bir yolun reddi öbür yolların başarısını engellemesin; hepsi biterse en belirgin hata ret.
            let kesin: Bool
            if let h = e as? SSHHata {
                switch h {
                case .sunucuAnahtariBilinmiyor, .sunucuAnahtariDegisti: kesin = true
                default: kesin = false
                }
            } else { kesin = false }
            let (d, tumu): (CheckedContinuation<(SSHBaglanti, String), Error>?, [(String, Error)]) = kilit.withLock {
                kalan -= 1
                hatalar[i] = (ad, e)
                guard devam != nil, kesin || kalan == 0 else { return (nil, []) }
                let d = devam; devam = nil
                return (d, hatalar.sorted { $0.key < $1.key }.map(\.value))
            }
            guard let d else { return }
            if kesin { d.resume(throwing: e); return }
            let ret = tumu.first { h in
                guard let s = h.1 as? SSHHata else { return false }
                switch s {
                case .kimlikReddedildi, .anahtarYontemiYok: return true
                default: return false
                }
            }
            d.resume(throwing: ret?.1 ?? UlasilamadiHata(makine: makine, yollar: tumu))
        }
    }

    fileprivate func koptu(_ s: SSHBaglanti) {
        guard ssh === s else { return }
        Tani.yaz(id, nil, "bağlantı koptu · kapatan: \(s.etiket.kapatan ?? "uzak taraf ya da ağ")")
        ssh = nil
        if case .bagli = durum { durum = .yok }
    }

    /// Ön planda bağlantının canlı olduğunu yokla: sessizce ölmüş bir bağlantı (ağ değişti, NAT)
    /// TCP'de uzun süre fark edilmez. Cevapsızsa kapatılır; ekranlar yeniden bağlanır.
    private func nabziBaslat() {
        nabiz?.cancel()
        nabiz = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                guard let self, Baglanti.ortak.onPlanda, let s = self.ssh, s.acik else { return }
                let c = try? await s.calistir(":", zaman: 8)
                if c == nil || c?.zamanAsimi == true {
                    Tani.yaz(self.id, nil, "nabız cevapsız: bağlantı kapatılıyor")
                    s.kapat("istemci: nabız cevapsız")
                }
            }
        }
    }

    func arkaPlanaGecti() {
        nabiz?.cancel()
        ssh?.kapat("istemci: arka plan")
        ssh = nil
        if case .bagli = durum { durum = .yok }
    }

    /// Ayarlar değişince ya da deneme kopması: bağlantıyı kapat (sonraki istek yeniden kurar).
    func sifirla() {
        nabiz?.cancel()
        if ssh != nil { Tani.yaz(id, nil, "sıfırlandı: bağlantı kapatılıyor") }
        ssh?.kapat("istemci: sıfırlama (ayar değişti)")
        ssh = nil
        durum = .yok
    }

    /// Eski (QR'sız) makine: kullanıcı sunucu anahtarını onayladı.
    func sunucuAnahtariniKabulEt(_ k: String) {
        Baglanti.ortak.sabitle(id, k)
        durum = .yok
    }

    func sunucuAnahtariniReddet() {
        durum = .hata(String(localized: "Host key not confirmed; not connected."))
    }

    // MARK: uzak işler

    func calistir(_ komut: String, girdi: Data? = nil, zaman: TimeInterval = 15) async throws -> Cikti {
        let s = try await baglanti()
        return try await s.calistir(komut, girdi: girdi, zaman: zaman)
    }

    /// Mac uygulamasıyla aynı yardımcı (`tinux/oturum`) uygulamanın içinde gelir; makinede bir kez
    /// önbelleğe yazılır (~/.cache/tinux/ios/oturum-<özet>) ki her yoklamada gönderilmesin.
    private static let oturumBetigi: Data = {
        guard let u = Bundle.main.url(forResource: "oturum", withExtension: nil),
              let d = try? Data(contentsOf: u) else { return Data() }
        return d
    }()
    private static let betikOzeti: String = {
        SHA256.hash(data: oturumBetigi).prefix(6).map { String(format: "%02x", $0) }.joined()
    }()

    /// Makinedeki python3 (PATH'te yoksa /usr/bin/python3).
    private static let python = "\"$(command -v python3 || echo /usr/bin/python3)\""

    func raporGetir() async throws -> Rapor {
        let ozet = MakineBaglantisi.betikOzeti
        let yol = "\"$HOME/.cache/tinux/ios/oturum-\(ozet)\""
        let calistirSatiri = "f=\(yol); [ -f \"$f\" ] || exit 97; exec \(MakineBaglantisi.python) \"$f\"\(soketSecenegi) --json --ghostty"
        var c = try await calistir(calistirSatiri)
        if c.kod == 97 {
            let b = MakineBaglantisi.oturumBetigi
            let kur = """
            d="$HOME/.cache/tinux/ios"; mkdir -p "$d" || exit 3
            t="$d/.oturum-\(ozet).$$"; head -c \(b.count) > "$t" && mv "$t" "$d/oturum-\(ozet)" || exit 4
            find "$d" -name 'oturum-*' ! -name 'oturum-\(ozet)' -delete 2>/dev/null; exit 0
            """
            let k = try await calistir("/bin/sh -c \(sq(kur))", girdi: b, zaman: 30)
            guard k.tamam else { throw UzakHata(String(localized: "Could not write the session helper: \(k.hataMetni)")) }
            c = try await calistir(calistirSatiri)
        }
        guard c.tamam else { throw UzakHata("oturum: \(c.hataMetni)") }
        let r: Rapor
        do { r = try JSONDecoder().decode(Rapor.self, from: c.out) } catch {
            Tani.yaz(id, nil, "liste JSON çözülemedi (\(c.out.count) B): \(Tani.hata(error))")
            throw error
        }
        tmux = r.tmux
        return r
    }

    /// Ev dizininde ayrık tmux oturumu; adını döndürür.
    func yeniOturum() async throws -> String {
        let c = try await calistir("cd; \(tmuxKomutu) new-session -d -P -F '#{session_name}'")
        let ad = String(decoding: c.out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard c.tamam, !ad.isEmpty else { throw UzakHata(c.hataMetni) }
        return ad
    }

    /// Oturuma bağlanan uzak komut (PTY'de çalışır).
    func baglanKomutu(_ hedef: String) -> String {
        // Oturuma başka (Mac) istemci bağlıysa telefon `-f ignore-size` ile girer: pencere Mac'in
        // boyutunda kalır, telefon imlecin çevresini görür (tmux kaydırır). Kimse bağlı değilse düz
        // girer: tmux 3.8'de yalnız ignore-size istemcisi olan pencere telefona göre boyutlanmıyor.
        let t = sq("=" + hedef)
        let tm = tmuxKomutu
        return "if \(tm) list-clients -t \(t) -F '#{client_flags}' 2>/dev/null | grep -qv ignore-size; " +
            "then exec \(tm) -u attach -f ignore-size -t \(t); else exec \(tm) -u attach -t \(t); fi"
    }

    /// Alt ajan izleyici (Mac'teki TinuxAjanIzle ile aynı): betik komut satırında base64.
    static let ajanBetigi: String? = {
        guard let u = Bundle.main.url(forResource: "ajan", withExtension: "py"),
              let d = try? Data(contentsOf: u) else { return nil }
        return d.base64EncodedString()
    }()

    func ajanKomutu(_ a: Ajan) -> String? {
        guard let b = MakineBaglantisi.ajanBetigi else { return nil }
        let py = "import base64,sys;TINUX_ARGS=sys.argv[2:];exec(base64.b64decode(sys.argv[1]))"
        return "exec \(MakineBaglantisi.python) -c \"\(py)\" \(b) \(sq(a.id))"
    }

    /// Okuma görünümünün yardımcısı (`tinux/okuma.py`): ajan.py gibi komut satırında base64.
    static let okumaBetigi: String? = {
        guard let u = Bundle.main.url(forResource: "okuma", withExtension: "py"),
              let d = try? Data(contentsOf: u) else { return nil }
        return d.base64EncodedString()
    }()

    /// okuma.py komutu; tmux yolu ve (denemede) soketi eklenir.
    func okumaKomutu(_ argumanlar: [String]) -> String? {
        guard let b = MakineBaglantisi.okumaBetigi else { return nil }
        let py = "import base64,sys;TINUX_ARGS=sys.argv[2:];exec(base64.b64decode(sys.argv[1]))"
        return "exec \(MakineBaglantisi.python) -c \"\(py)\" \(b) " + argumanlar.map(sq).joined(separator: " ") +
            " --tmux \(tmux)" + soketSecenegi
    }

    /// Oturuma metin gönder (istemci olarak bağlanmadan): tmux tamponuna stdin'den bayt bayt
    /// yüklenir, köşeli yapıştırma ile bırakılır (uygulama istiyorsa), sonra Enter.
    func metinGonder(_ hedef: String, _ metin: String, enter: Bool = true) async throws {
        // Bölme hedefi: "=ad:" (oturumun etkin penceresinin etkin bölmesi); "=ad" yalnız oturumdur.
        let t = sq("=" + hedef + ":")
        let tm = tmuxKomutu
        var betik = ""
        if !metin.isEmpty {
            betik += "b=tinux-tel-$$; \(tm) load-buffer -b \"$b\" - && \(tm) paste-buffer -d -p -r -b \"$b\" -t \(t) || exit 5; "
            if enter { betik += "sleep 0.2; " }
        }
        if enter { betik += "\(tm) send-keys -t \(t) Enter" }
        guard !betik.isEmpty else { return }
        let c = try await calistir("/bin/sh -c \(sq(betik))", girdi: Data(metin.utf8), zaman: 20)
        guard c.tamam else { throw UzakHata(String(localized: "Could not send: \(c.hataMetni)")) }
    }

    /// tmux tuş adları (Escape, BTab, Up, Enter…) ya da `harfi` ise düz metin.
    func tusGonder(_ hedef: String, _ tus: String, harfi: Bool = false) async throws {
        let c = try await calistir("\(tmuxKomutu) send-keys -t \(sq("=" + hedef + ":"))\(harfi ? " -l" : "") -- \(sq(tus))")
        guard c.tamam else { throw UzakHata(c.hataMetni) }
    }

    /// Dosyayı makinede ~/.cache/tinux/birakilan/<damga>/<ad> olarak yaz (Mac'teki TinuxBirak ile
    /// aynı yer ve 7 günlük temizlik). Döner: uzak dosyanın tam yolu.
    func yukle(_ veri: Data, ad: String) async throws -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        let damga = f.string(from: Date()) + "-" + String(UUID().uuidString.prefix(4)).lowercased()
        let guvenliAd = ad.replacingOccurrences(of: "/", with: "-")
        let betik = """
        d="$HOME/.cache/tinux/birakilan"; mkdir -p "$d" || exit 3
        find "$d" -mindepth 1 -maxdepth 1 -mtime +7 -exec rm -rf {} + 2>/dev/null
        h="$d/\(damga)"; mkdir -p "$h" && head -c \(veri.count) > "$h/"\(sq(guvenliAd)) && printf '%s' "$h/"\(sq(guvenliAd))
        """
        let sure = 30 + Double(veri.count) / 1_000_000 * 2
        let c = try await calistir("/bin/sh -c \(sq(betik))", girdi: veri, zaman: sure)
        let yol = String(decoding: c.out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard c.tamam, yol.hasPrefix("/") else { throw UzakHata(String(localized: "Upload failed: \(c.hataMetni)")) }
        return yol
    }
}

/// Hiçbir yoldan ulaşılamadı: her yolun kısa nedeni tek satırda.
struct UlasilamadiHata: LocalizedError {
    let makine: String
    let yollar: [(String, Error)]
    var errorDescription: String? {
        let n = yollar.map { "\($0.0): \(Baglanti.okunur($0.1))" }.joined(separator: " · ")
        return String(localized: "Could not reach \(makine) — \(n)")
    }
}

struct UzakHata: LocalizedError {
    let errorDescription: String?
    init(_ s: String) { errorDescription = s }
}
