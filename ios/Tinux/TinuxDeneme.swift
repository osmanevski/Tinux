// Tinux iOS: yalnız DEBUG derlemede ve TINUX_DENE ortam değişkeniyle çalışan doğrulama kancası
// (Mac'teki TinuxDeneme.swift'in karşılığı). Simülatörde uçtan uca sınamak için (eşleştirme dahil):
//
//   SIMCTL_CHILD_TINUX_DENE="eslestir:tinux://pair?d=…;anahtardosya:/tmp/telefon.tinuxkey;isaret:yetki;baglan;liste;ac:studio,deneme;bagli;cik" \
//   SIMCTL_CHILD_TINUX_TMUX_SOKET="studio=deneme-a,build=deneme-b" \
//     xcrun simctl launch booted app.tinux.ios
//
// Adımlar `;` ile ayrılır. Her adım Documents/deneme.log'a bir satır yazar.
//   eslestir:BAĞLANTI  eşleştirme bağlantısını taranmış gibi işle (tinux://pair?d=…; "demo": örnek QR); sonucu yaz
//   anahtardosya:YOL   .tinuxkey dosyasını paylaşım sayfası yerine bu yola yaz (sözleşme §2)
//   anahtar            açık anahtarı Documents/acik-anahtar.pub'a yaz (özel anahtar değil)
//   baglan             eşleştirme sayfasındaki "Bağlan" (son QR'daki makineler); makine başına sonuç
//   baglan:ID          tek makineye bağlan; sonucu yaz (ok / reddedildi / hata metni)
//   makineler          makine kayıtlarını yaz (kimlik, ad, adres sayısı, sabit anahtarın parmak izi)
//   sil:ID             makineyi kaldır
//   dil                uygulamanın dili ve örnek bir çevrilmiş metin
//   kopru:ADRES:PORT   tailnet adresleri gömülü düğüm yerine soket çifti köprüsüyle bu adrese gider
//   tailnet            gömülü düğümü başlat (ayarda açıksa); giriş bağlantısı gelene ya da bağlanana kadar bekle
//   yol[:ID]           makinenin son bağlantı yolunu yaz
//   kabul[:ID]         eski (QR'sız) makinede sunucu anahtarı sorulunca kabul et (en çok 20 sn)
//   liste              liste dolana kadar bekle; makine başına satır sayısını yaz
//   ac:[MAKİNE,]HEDEF  tmux oturumuna gir · ajan:[MAKİNE,]KİMLİK alt ajanı izle · ayarlar · makine:ID · geri
//   sayfa:eslestir     eşleştirme sayfasını aç · sayfa:kapat
//   bagli              açık terminal bağlanana kadar bekle (30 sn)
//   yaz:METİN          terminale yaz (\n → Enter)
//   klavye / klavyekapa, yatay / dikey
//   boyut              terminalin sütun×satırını yaz
//   kopar[:ID]         ssh bağlantısını kopar (ağ kopması gibi); ekran kendiliğinden yeniden bağlanır
//   gorsel:YOL         dosyayı açık oturuma görsel olarak gönder (seçicinin yolu)
//   yeni[:ID]          makinede yeni oturum aç ve gir
//   isaret:AD          "isaret AD" yaz, Documents/devam-AD oluşana kadar bekle (en çok 120 sn; dış adım için)
//   kip:okuma|terminal açık oturumun kipini seç
//   okundu             okuma görünümü dolana kadar bekle (30 sn); tür, ileti/satır sayısı, durum
//   ogeler             iletilerin dökümü (tür ve kısa metin; transkript içeriği değil, yalnız sayım + ilk/son kimlik)
//   gecmis             bir sayfa eski ileti yükle; yeni sayıyı yaz
//   gonder:METİN       okuma görünümünden gönder (METİN yüzde-kodlu: %0A satır sonu, %3B ;)
//   tus:AD             hızlı tuş (Escape, BTab, Up, Down, Enter; "1" gibi tek karakter düz metin)
//   bekle:SN, cik
//
// DEBUG ortam değişkenleri: TINUX_TMUX_SOKET=<ad> ya da "id=ad,id2=ad2,*=ad3" (tmux -L; `*` öbür
// makineler için; deneme oturumları gerçek tmux sunucusuna dokunmasın).
import SwiftUI

@MainActor
enum TinuxDeneme {
    static weak var ekran: TerminalOturumu?
    static weak var okuma: OkumaOturumu?
    static var geometri = ""

    static func basla(yol: Binding<[Hedef]>) {
        #if DEBUG
        guard let adimlar = ProcessInfo.processInfo.environment["TINUX_DENE"], !adimlar.isEmpty else { return }
        Task { await calistir(adimlar.components(separatedBy: ";"), yol: yol) }
        #endif
    }

    #if DEBUG
    /// AF_UNIX soket çifti; bir ucu TCP ile `host:port`a köprülenir, diğeri döner (tailscale_dial gibi).
    nonisolated static func kopru(_ host: String, _ port: Int) throws -> Int32 {
        var cift: [Int32] = [0, 0]
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &cift) == 0 else { throw UzakHata("socketpair") }
        let tcp = socket(AF_INET, SOCK_STREAM, 0)
        var a = sockaddr_in()
        a.sin_family = sa_family_t(AF_INET)
        a.sin_port = in_port_t(UInt16(port).bigEndian)
        inet_pton(AF_INET, host, &a.sin_addr)
        let r = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            connect(tcp, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) } }
        guard r == 0 else { close(tcp); close(cift[0]); close(cift[1]); throw UzakHata("köprü bağlanamadı") }
        let ic = cift[1]
        for (k, h) in [(ic, tcp), (tcp, ic)] {
            Thread.detachNewThread {
                var buf = [UInt8](repeating: 0, count: 65536)
                while true {
                    let n = read(k, &buf, buf.count)
                    if n <= 0 || write(h, buf, n) != n { break }
                }
                shutdown(h, SHUT_WR)
            }
        }
        return cift[0]
    }

    private static var belgeler: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    private static func gunluk(_ s: String) {
        let u = belgeler.appendingPathComponent("deneme.log")
        let satir = Data((s + "\n").utf8)
        if let h = try? FileHandle(forWritingTo: u) {
            h.seekToEndOfFile()
            h.write(satir)
            try? h.close()
        } else {
            try? satir.write(to: u)
        }
    }

    private static func bekle(_ sn: Double, _ kosul: () -> Bool) async -> Bool {
        let son = Date().addingTimeInterval(sn)
        while Date() < son {
            if kosul() { return true }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return kosul()
    }

    /// "baglan" adımının sonucu (eşleştirme sayfası doldurur).
    static var baglanmaSonucu: [String: String] = [:]

    private static func makineVeArg(_ arg: String) -> (String, String) {
        let q = arg.split(separator: ",", maxSplits: 1).map(String.init)
        if q.count == 2 { return (q[0], q[1]) }
        return (Baglanti.ortak.makineler.first?.id ?? "", arg)
    }

    private static func calistir(_ adimlar: [String], yol: Binding<[Hedef]>) async {
        try? FileManager.default.removeItem(at: belgeler.appendingPathComponent("deneme.log"))
        let b = Baglanti.ortak
        for adim in adimlar {
            let p = adim.split(separator: ":", maxSplits: 1).map(String.init)
            let ad = p.first ?? ""
            let arg = p.count > 1 ? p[1] : ""
            let ilkMakine = arg.isEmpty ? (b.makineler.first?.id ?? "") : arg
            switch ad {
            case "eslestir":
                let ok = b.eslestir(arg == "demo" ? Demo.eslestirmeBaglantisi : arg)
                if ok, let s = b.sonEslestirme {
                    gunluk("eslestir s=\(s.oturum) " + s.makineler.map { "\($0)=\(s.sonuclar[$0].map { "\($0)" } ?? "?")" }.joined(separator: " "))
                } else {
                    gunluk("eslestir HATA \(b.eslestirmeHatasi ?? "?")")
                }
            case "anahtardosya":
                do {
                    try b.anahtarDosyasi().veri().write(to: URL(fileURLWithPath: arg), options: .atomic)
                    gunluk("anahtardosya \(arg) parmakizi=\(b.parmakIzi)")
                } catch {
                    gunluk("anahtardosya HATA \(error)")
                }
            case "anahtar":
                try? Data((b.acikAnahtar + "\n").utf8).write(to: belgeler.appendingPathComponent("acik-anahtar.pub"))
                gunluk("anahtar yazıldı")
            case "baglan":
                if arg.isEmpty {
                    let idler = b.sonEslestirme?.makineler ?? b.makineler.map(\.id)
                    var sonuc: [String] = []
                    for id in idler { sonuc.append("\(id)=\(await baglan(id))") }
                    gunluk("baglan " + sonuc.joined(separator: " "))
                } else {
                    gunluk("baglan \(arg)=\(await baglan(arg))")
                }
            case "makineler":
                let l = b.makineler.map { m in
                    "\(m.id)(ad=\(m.ad) adres=\(m.adresler.count) sabit=\(m.sabitAnahtar.map { Anahtar.parmakIzi($0) } ?? "-") eski=\(m.eski))"
                }
                gunluk("makineler \(b.makineler.count) " + l.joined(separator: " "))
            case "sil":
                b.kaldir(arg)
                gunluk("sil \(arg)")
            case "dil":
                gunluk("dil \(Bundle.main.preferredLocalizations.first ?? "?") ornek=\(String(localized: "Waiting for you"))")
            case "kopru":
                let q = arg.split(separator: ":")
                if q.count == 2, let port = Int(q[1]) {
                    Baglanti.denemeKoprusu = (String(q[0]), port)
                    b.makineler.forEach { b.makine($0.id).sifirla() }
                }
                gunluk("kopru \(arg)")
            case "yol":
                let m = b.makine(ilkMakine)
                gunluk("yol \(ilkMakine) \(m.yol ?? "-") durum=\(m.durum)")
            case "tailnet":
                let t = GomuluTailnet.ortak
                Task { _ = try? await t.hazir(zaman: 40) }
                _ = await bekle(40) { if case .giris = t.hal { return true }; if case .bagli = t.hal { return true }; if case .hata = t.hal { return true }; return false }
                switch t.hal {
                case .giris(let u): gunluk("tailnet giris-bekliyor host=\(u.host ?? "?")")   // bağlantının kendisi yazılmaz
                default: gunluk("tailnet \(t.metin)")
                }
            case "kabul":
                let m = b.makine(ilkMakine)
                let ok = await bekle(20) { if case .onayBekliyor = m.durum { return true }; return false }
                if ok, case .onayBekliyor(let k, _) = m.durum {
                    try? await Task.sleep(for: .seconds(1.5))
                    m.sunucuAnahtariniKabulEt(k)
                    gunluk("kabul \(Anahtar.parmakIzi(k))")
                } else {
                    gunluk("kabul: soru gelmedi (\(m.durum))")
                }
            case "liste":
                let ok = await bekle(30) { !Durum.ortak.satirlar.isEmpty }
                let d = Durum.ortak
                let sayim = b.makineler.map { m in
                    "\(m.id)=\(d.satirlar.filter { $0.makine.id == m.id }.count)" + (d.yoklamalar[m.id]?.hata.map { "(hata: \($0))" } ?? "")
                }
                gunluk("liste \(ok ? "dolu" : "BOŞ") \(d.satirlar.count) satır; " + sayim.joined(separator: " "))
            case "ac":
                let (m, h) = makineVeArg(arg)
                yol.wrappedValue.append(.oturum(makine: m, hedef: h, baslik: h))
                gunluk("ac \(m) \(h)")
            case "ajan":
                let (m, k) = makineVeArg(arg)
                let a = Ajan(id: k, parent: nil, desc: "deneme izleme", type: "general-purpose",
                             state: "running", background: true, started: Int(Date().timeIntervalSince1970), ended: nil)
                yol.wrappedValue.append(.ajan(a, makine: m, oturum: "deneme"))
                gunluk("ajan \(m) \(k)")
            case "ayarlar":
                b.ayarlariAc = true
                gunluk("ayarlar")
            case "makine":
                yol.wrappedValue.append(.makine(arg))
                gunluk("makine \(arg)")
            case "sayfa":
                b.eslestirmeAcik = arg == "eslestir"
                gunluk("sayfa \(arg)")
            case "geri":
                if b.ayarlariAc { b.ayarlariAc = false }
                else if !yol.wrappedValue.isEmpty { yol.wrappedValue.removeLast() }
                gunluk("geri")
            case "bagli":
                let ok = await bekle(30) { ekran?.hal == .bagli }
                gunluk("bagli \(ok) \(String(describing: ekran?.hal))")
            case "yaz":
                let m = arg.replacingOccurrences(of: "\\n", with: "\r")
                ekran?.gorunum.send(txt: m)
                gunluk("yaz \(arg)")
            case "klavye":
                _ = ekran?.gorunum.becomeFirstResponder()
                gunluk("klavye")
            case "klavyekapa":
                _ = ekran?.gorunum.resignFirstResponder()
                gunluk("klavyekapa")
            case "yatay", "dikey":
                let s = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
                s?.requestGeometryUpdate(.iOS(interfaceOrientations: ad == "yatay" ? .landscapeRight : .portrait))
                gunluk(ad)
            case "boyut":
                if let e = ekran { gunluk("boyut \(e.boyut.0)x\(e.boyut.1)") }
            case "kopar":
                b.makine(ilkMakine).sifirla()
                gunluk("kopar \(ilkMakine)")
            case "gorsel":
                if let d = try? Data(contentsOf: URL(fileURLWithPath: arg)) {
                    NotificationCenter.default.post(name: .tinuxGorselGonder,
                                                    object: (d, (arg as NSString).lastPathComponent))
                    gunluk("gorsel \(d.count) bayt")
                } else {
                    gunluk("gorsel okunamadı")
                }
            case "yeni":
                do {
                    let o = try await b.makine(ilkMakine).yeniOturum()
                    yol.wrappedValue.append(.oturum(makine: ilkMakine, hedef: o, baslik: "Yeni oturum · \(o)"))
                    gunluk("yeni \(ilkMakine) \(o)")
                } catch {
                    gunluk("yeni HATA \(error)")
                }
            case "isaret":
                gunluk("isaret \(arg)")
                let u = belgeler.appendingPathComponent("devam-\(arg)")
                _ = await bekle(120) { FileManager.default.fileExists(atPath: u.path) }
                try? FileManager.default.removeItem(at: u)
            case "kip":
                NotificationCenter.default.post(name: .tinuxKipSec, object: arg)
                gunluk("kip \(arg)")
            case "okundu":
                let ok = await bekle(30) {
                    guard let o = okuma, o.hal == .bagli else { return false }
                    return !o.ogeler.isEmpty || !o.satirlar.isEmpty
                }
                if let o = okuma {
                    gunluk("okundu \(ok) geo[\(geometri)] gorunen=\(o.gorunen) ileti=\(o.ogeler.count) satir=\(o.satirlar.count) gecmisVar=\(o.gecmisVar) durum=\(o.durum ?? "-")")
                } else {
                    gunluk("okundu yok")
                }
            case "ogeler":
                if let o = okuma {
                    var say: [String: Int] = [:]
                    for g in o.ogeler { say[g.t, default: 0] += 1 }
                    let sonuclu = o.ogeler.filter { $0.sn != nil }.count
                    let ajanli = o.ogeler.filter { $0.a != nil }.count
                    gunluk("ogeler \(o.ogeler.count) " + say.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
                           + " sonuclu=\(sonuclu) ajanli=\(ajanli) ilk=\(o.ogeler.first?.id ?? "-") son=\(o.ogeler.last?.id ?? "-")")
                }
            case "gecmis":
                if let o = okuma {
                    let once = o.ogeler.count
                    await o.gecmisYukle()
                    gunluk("gecmis \(once)->\(o.ogeler.count) gecmisVar=\(o.gecmisVar)")
                }
            case "gonder":
                let m = arg.removingPercentEncoding ?? arg
                let h = await okuma?.gonder(m)
                gunluk("gonder \(m.utf8.count) bayt " + (h ?? "ok"))
            case "tus":
                let h = await okuma?.tus(arg, harfi: arg.count == 1)
                gunluk("tus \(arg) " + (h ?? "ok"))
            case "bekle":
                try? await Task.sleep(for: .seconds(Double(arg) ?? 1))
            case "cik":
                gunluk("cik")
                exit(0)
            default:
                gunluk("bilinmeyen adım \(adim)")
            }
        }
        gunluk("bitti")
    }

    private static func baglan(_ id: String) async -> String {
        guard Baglanti.ortak.kayit(id) != nil else { return "makine-yok" }
        let m = Baglanti.ortak.makine(id)
        m.sifirla()
        do {
            _ = try await m.baglanti()
            return "ok(\(m.yol ?? "-"))"
        } catch {
            return m.reddedildi ? "reddedildi" : "hata(\(Baglanti.okunur(error)))"
        }
    }
    #endif
}
