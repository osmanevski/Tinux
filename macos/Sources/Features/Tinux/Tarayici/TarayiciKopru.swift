// Tinux tarayıcısı: öbür Mac'teki ajanların bu penceredeki tarayıcıya ulaşması için ssh ters
// Unix soketi yönlendirmesi.
//
//   Tinux on this Mac ──ssh -R ~/.tinux/tarayici/uzak-<this Mac>-<pid>-<time>.sock:<local bridge socket>──▶ remote machine
//
// - Bağlantıyı Tinux açar ve sahibidir: yeni açık port yok, kalıcı servis yok. Uzaktaki komut
//   `cat >/dev/null; rm -f <soket>`: Tinux kapanır ya da çökerse ssh'nin girdisi kapanır, uzak
//   taraf soketi siler ve bağlantı biter (öksüz ssh kalmaz).
// - Uzak soketi sshd oluşturur; izni sshd'nin StreamLocalBindMask'ı belirler (varsayılan 0177 →
//   0600). Klasör (~/.tinux/tarayici) önceden 0700 yapılır.
// - Öbür makine erişilebilir olduğu sürece (kenar çubuğunun yoklaması başarılıysa) açık tutulur;
//   koparsa artan aralıkla yeniden denenir.
// - Only for machines whose settings allow it (`browserBridge`); it is a separate ssh connection,
//   independent of the panes' own connections.
//
// Deneme: TINUX_TARAYICI_SSH="<ssh argümanları … hedef>" verilirse makine seçimi yerine bu
// argümanlar kullanılır (ör. aynı Mac'te geçici bir sshd'ye). Normal açılışta etkisiz.
import AppKit

@MainActor
final class TarayiciKopru {
    let makine: Makine
    private var dinleyici: TarayiciDinleyici?
    private var surec: Process?
    private var girdi: Pipe?
    private var sonrakiDeneme = Date.distantPast
    private var bekleme: TimeInterval = 5
    private var hazirlaniyor = false
    private(set) var durum = String(localized: "off")
    private(set) var uzakSoket: String?

    init(makine: Makine) { self.makine = makine }

    static var denemeArgumanlari: [String]? {
        guard let s = ProcessInfo.processInfo.environment["TINUX_TARAYICI_SSH"], !s.isEmpty else { return nil }
        return s.split(separator: " ").map(String.init)
    }

    private var etkin: Bool {
        if UserDefaults.standard.object(forKey: TarayiciAd.anahtar("kopru")) as? Bool == false { return false }
        if Self.denemeArgumanlari != nil { return true }
        // Sahte uzak makine (TINUX_SAHTE_UZAK) ağda değildir: köprü yalnız açık deneme argümanıyla.
        if ProcessInfo.processInfo.environment["TINUX_SAHTE_UZAK"] != nil { return false }
        let d = Durum.ortak
        return d.sonBasari[makine.ad] != nil && d.hatalar[makine.ad] == nil
    }

    func denetle() {
        guard surec == nil, !hazirlaniyor, Date() >= sonrakiDeneme, etkin else { return }
        hazirlaniyor = true
        Task { await baslat() }
    }

    private func baslat() async {
        defer { hazirlaniyor = false }
        // Yerel uç: köprü klasöründe, makine ve pid adlı.
        if dinleyici == nil {
            let yol = TarayiciAd.kopruKlasoru + "/\(TarayiciAd.dosyaAdi(makine.ad.rawValue))-\(getpid()).sock"
            do {
                dinleyici = try TarayiciDinleyici(yol: yol, kaynak: TarayiciKaynak(makine: makine.ad, yerel: false))
            } catch {
                durum = String(localized: "could not open the local end: \("\(error)")")
                ertele()
                return
            }
        }
        let hedefArg: [String]
        if let d = Self.denemeArgumanlari { hedefArg = d }
        else { hedefArg = makine.sshSecenekleri + [await makine.sshHedefi()] }

        // 1) Uzak klasör (0700) ve mutlak yolu.
        let goreli = TarayiciAd.uzakGoreli
        let hazirlik = "umask 077; mkdir -p \"$HOME/\(goreli)\" && chmod 700 \"$HOME/\(goreli)\" \"$HOME/\(goreli)/..\" && cd \"$HOME/\(goreli)\" && pwd -P"
        let h = await calistir("/usr/bin/ssh", ["-o", "BatchMode=yes", "-o", "ConnectTimeout=8", "-o", "RemoteCommand=none",
                                                "-o", "RequestTTY=no", "-o", "ControlPath=none"] + hedefArg + [hazirlik], zaman: 15)
        let klasor = String(decoding: h.out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard h.tamam, klasor.hasPrefix("/") else {
            durum = String(localized: "could not prepare the remote folder: ") + (h.err.split(separator: "\n").last.map(String.init) ?? String(localized: "exit code \(h.kod)"))
            if Self.denemeArgumanlari == nil { makine.hedefiUnut() }
            ertele()
            return
        }
        let ad = "uzak-\(TarayiciAd.dosyaAdi(Makine.buMakine.rawValue))-\(getpid())-\(Int(Date().timeIntervalSince1970)).sock"
        let uzak = klasor + "/" + ad
        guard let yerel = dinleyici?.yol else { return }

        // 2) Ters yönlendirme; ssh'nin girdisi Tinux'ta açık kalır.
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        p.arguments = ["-T", "-o", "BatchMode=yes", "-o", "ExitOnForwardFailure=yes", "-o", "ConnectTimeout=8",
                       "-o", "ServerAliveInterval=15", "-o", "ServerAliveCountMax=3",
                       "-o", "ControlMaster=no", "-o", "ControlPath=none", "-o", "RemoteCommand=none",
                       "-o", "RequestTTY=no", "-o", "PermitLocalCommand=no",
                       "-R", "\(uzak):\(yerel)"] + hedefArg + ["cat >/dev/null; rm -f '\(uzak)'"]
        let g = Pipe(), e = Pipe()
        p.standardInput = g
        p.standardOutput = FileHandle.nullDevice
        p.standardError = e
        let hataKutusu = TarayiciHataKutusu()
        e.fileHandleForReading.readabilityHandler = { f in
            let d = f.availableData
            if !d.isEmpty { hataKutusu.ekle(String(decoding: d, as: UTF8.self)) }
        }
        p.terminationHandler = { [weak self] q in
            let kod = q.terminationStatus
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    e.fileHandleForReading.readabilityHandler = nil
                    self?.bitti(kod, hataKutusu.son)
                }
            }
        }
        do { try p.run() } catch {
            durum = String(localized: "could not start ssh: \("\(error)")")
            ertele()
            return
        }
        surec = p
        girdi = g
        uzakSoket = uzak
        durum = String(localized: "open: \(uzak)")
        bekleme = 5
        NSLog("\(TinuxAd.ad) tarayıcı köprüsü (\(makine.ad.rawValue)): \(uzak)")
    }

    private func bitti(_ kod: Int32, _ hata: String) {
        surec = nil
        girdi = nil
        uzakSoket = nil
        durum = String(localized: "closed (\(kod)) \(hata)")
        NSLog("\(TinuxAd.ad) tarayıcı köprüsü (\(makine.ad.rawValue)) kapandı: \(kod) \(hata)")
        if Self.denemeArgumanlari == nil { makine.hedefiUnut() }
        ertele()
    }

    private func ertele() {
        sonrakiDeneme = Date().addingTimeInterval(bekleme)
        bekleme = min(120, bekleme * 2)
    }

    func durdur() {
        try? girdi?.fileHandleForWriting.close()
        surec?.terminate()
        surec = nil
        dinleyici?.kapat()
        dinleyici = nil
    }
}

final class TarayiciHataKutusu: @unchecked Sendable {
    private let kilit = NSLock()
    private var metin = ""
    func ekle(_ s: String) { kilit.lock(); metin = String((metin + s).suffix(400)); kilit.unlock() }
    var son: String {
        kilit.lock(); defer { kilit.unlock() }
        return metin.split(separator: "\n").last.map(String.init) ?? ""
    }
}
