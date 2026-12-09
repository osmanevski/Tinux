// Tinux: bölmenin hangi makineye bağlı olduğunu süreçlerinden bulur (kayıt yoksa ya da kayıt
// yerel bir oturumsa). Dosya bırakma/yapıştırma bunu kullanır.
//
// Bakılan süreçler: bölmenin ön plan süreç grubunun bütün üyeleri (bağlanma betiği `ssh`'yi
// çocuk olarak çalıştırsa da grup aynıdır: `mini` gibi bir betik), ön plan bir tmux istemcisiyse
// o istemcinin gösterdiği tmux bölmesinin ön plan grubu (yerel tmux içinde açılmış ssh).
// Eşleşme: makinenin bağlanma komutunun ilk sözcüğü; ssh hedefi bir adayla aynı; `ssh -G` ile
// çözülen adlar (takma ad → HostName) kesişiyor; ssh sürecinin TCP karşı adresi adayların
// çözülmüş adreslerinden biri (adres önbelleği arkada doldurulur, ağ beklenmez).
import AppKit
import Darwin

@MainActor
enum TinuxUzakTani {
    struct Sonuc {
        /// Eşleşen uzak makine.
        let makine: MakineAdi?
        /// Bölmede bir ssh süreci var (makine eşleşmese de bölme uzak görünüyor).
        let uzakGibi: Bool
        /// Günlük için kısa neden (dosya adı yok).
        let neden: String
    }

    /// Tanımanın ihtiyaç duyduğu her şey, ana iş parçacığında bir kerede alınır (ucuz).
    struct Girdi: Sendable {
        struct MakineOzu: Sendable { let ad: MakineAdi; let adaylar: [String]; let baglanma: String? }
        let onPlan: Int32
        let tty: String?
        let uzaklar: [MakineOzu]
        let adresler: [MakineAdi: Set<String>]
        let sahteBetik: String?
    }

    private static func girdi(_ y: Ghostty.SurfaceView) -> Girdi? {
        guard let on = y.surfaceModel?.foregroundPID, on > 0 else { return nil }
        let uzaklar = Durum.ortak.makineler.filter { !$0.yerel }
        adresleriTazele(uzaklar)
        return Girdi(onPlan: Int32(on), tty: y.surfaceModel?.ttyName,
                     uzaklar: uzaklar.map { .init(ad: $0.ad, adaylar: $0.adaylar, baglanma: $0.ayar?.connectCommand) },
                     adresler: adresler, sahteBetik: ProcessInfo.processInfo.environment["TINUX_SAHTE_BETIK"])
    }

    /// Eş zamanlı (sürükle-bırak: AppKit cevabı hemen ister). tmux/ssh -G çağrıları kısa süreli.
    static func bul(_ y: Ghostty.SurfaceView) -> Sonuc {
        guard let g = girdi(y) else { return Sonuc(makine: nil, uzakGibi: false, neden: "ön plan süreci yok") }
        return cekirdek(g)
    }

    /// Ana iş parçacığını bekletmeden (⌘V / Yapıştır): süreç ve ssh -G/tmux sorguları arkada.
    static func bulArkada(_ y: Ghostty.SurfaceView) async -> Sonuc {
        guard let g = girdi(y) else { return Sonuc(makine: nil, uzakGibi: false, neden: "ön plan süreci yok") }
        return await Task.detached(priority: .userInitiated) { cekirdek(g) }.value
    }

    nonisolated static func cekirdek(_ g: Girdi) -> Sonuc {
        let on = g.onPlan
        var pidler = grup(on)
        var yollar = ["grup=\(pidler.count)"]
        if TinuxAcici.surec(on)?.ad == "tmux", let tty = g.tty {
            if let ic = tmuxOnPlani(istemci: on, tty: tty) {
                let ek = grup(ic)
                pidler += ek
                yollar.append("tmux=\(ek.count)")
            } else {
                yollar.append("tmux=?")
            }
        }
        var sshHedefleri: [String] = []
        for pid in pidler.prefix(64) {
            let a = TinuxAcici.argumanlar(pid)
            guard !a.isEmpty else { continue }
            let adlar = a.prefix(3).map { ($0 as NSString).lastPathComponent }
            if let b = g.sahteBetik, adlar.contains((b as NSString).lastPathComponent), let m = g.uzaklar.first {
                return Sonuc(makine: m.ad, uzakGibi: true, neden: "sahte betik")
            }
            for m in g.uzaklar {
                if let k = m.baglanma?.split(separator: " ").first.map(String.init),
                   !k.contains("{"), adlar.contains((k as NSString).lastPathComponent) {
                    return Sonuc(makine: m.ad, uzakGibi: true, neden: "bağlanma komutu")
                }
            }
            guard adlar.first == "ssh", let h = sshHedefi(a) else { continue }
            sshHedefleri.append(h)
            if let (m, nasil) = eslestir(h, pid: pid, g) {
                return Sonuc(makine: m, uzakGibi: true, neden: "ssh \(nasil) " + yollar.joined(separator: " "))
            }
        }
        if let h = sshHedefleri.first {
            return Sonuc(makine: nil, uzakGibi: true,
                         neden: "ssh hedefi (\(h)) ayarlardaki makinelerle eşleşmedi " + yollar.joined(separator: " "))
        }
        let ad = TinuxAcici.surec(on)?.ad ?? "?"
        return Sonuc(makine: nil, uzakGibi: false, neden: "ön plan \(ad), ssh yok " + yollar.joined(separator: " "))
    }

    // MARK: süreçler

    /// Süreç grubunun üyeleri (lider önce).
    nonisolated static func grup(_ pgid: Int32) -> [Int32] {
        var sonuc = [pgid]
        let boy = proc_listpids(UInt32(PROC_PGRP_ONLY), UInt32(pgid), nil, 0)
        guard boy > 0 else { return sonuc }
        var b = [Int32](repeating: 0, count: Int(boy) / MemoryLayout<Int32>.stride + 16)
        let n = proc_listpids(UInt32(PROC_PGRP_ONLY), UInt32(pgid), &b, Int32(b.count * MemoryLayout<Int32>.stride))
        guard n > 0 else { return sonuc }
        for p in b.prefix(Int(n) / MemoryLayout<Int32>.stride) where p > 0 && p != pgid { sonuc.append(p) }
        return sonuc
    }

    /// Bu tmux istemcisinin gösterdiği bölmenin ön plan süreç grubu. İstemcinin -L/-S'i korunur.
    nonisolated private static func tmuxOnPlani(istemci: Int32, tty: String) -> Int32? {
        let a = TinuxAcici.argumanlar(istemci)
        var soket: [String] = []
        var i = a.index(after: a.startIndex)
        while i < a.endIndex {
            if (a[i] == "-L" || a[i] == "-S"), a.index(after: i) < a.endIndex {
                soket = [a[i], a[a.index(after: i)]]
                break
            }
            i = a.index(after: i)
        }
        let tmux = a.first.flatMap { $0.hasPrefix("/") && FileManager.default.isExecutableFile(atPath: $0) ? $0 : nil }
            ?? Makine.yerelTmux
        let t = tty.hasPrefix("/dev/") ? tty : "/dev/" + tty
        guard let c = esZamanli(tmux, soket + ["display-message", "-p", "-c", t, "#{pane_pid}"], zaman: 1),
              let pid = Int32(c.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 0 else { return nil }
        var k = kinfo_proc()
        var boy = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, 4, &k, &boy, nil, 0) == 0, boy > 0 else { return nil }
        let tp = k.kp_eproc.e_tpgid
        return tp > 0 ? tp : pid
    }

    /// ssh'nin hedefi: ilk işlenen; değer alan seçeneklerin değeri atlanır.
    nonisolated static func sshHedefi(_ a: [String]) -> String? {
        let degerli = Set("BbcDEeFIiJLlmOoPpQRSWw")
        var i = a.index(after: a.startIndex)
        while i < a.endIndex {
            let x = a[i]
            if x == "--" { return a.index(after: i) < a.endIndex ? a[a.index(after: i)] : nil }
            if x.hasPrefix("-") && x.count > 1 {
                if let son = x.last, degerli.contains(son), x.count == 2 { i = a.index(after: i) }
                i = a.index(after: i)
                continue
            }
            return x
        }
        return nil
    }

    // MARK: eşleşme

    nonisolated private static func yalinAd(_ s: String) -> String {
        var h = s.lowercased()
        if let at = h.lastIndex(of: "@") { h = String(h[h.index(after: at)...]) }
        if h.hasPrefix("["), h.hasSuffix("]") { h = String(h.dropFirst().dropLast()) }
        return h
    }

    nonisolated private static func eslestir(_ hedef: String, pid: Int32, _ g: Girdi) -> (MakineAdi, String)? {
        let uzaklar = g.uzaklar
        let h = yalinAd(hedef)
        // 1) Hedef doğrudan bir aday.
        for m in uzaklar where m.adaylar.map(yalinAd).contains(h) { return (m.ad, "aday") }
        // 2) ssh -G ile çözülen adlar (takma ad → HostName) kesişiyor.
        let hAdlar = Set([h, sshG(h)].compactMap { $0 }.map(yalinAd))
        for m in uzaklar {
            let mAdlar = Set(m.adaylar.flatMap { [$0, sshG(yalinAd($0))].compactMap { $0 } }.map(yalinAd))
            if !hAdlar.isDisjoint(with: mAdlar) { return (m.ad, "ssh -G") }
        }
        // 3) ssh sürecinin TCP karşı adresi bir adayın çözülmüş adresi.
        let es = karsiAdresler(pid)
        if !es.isEmpty {
            for m in uzaklar where !(g.adresler[m.ad] ?? []).isDisjoint(with: es) { return (m.ad, "adres") }
        }
        return nil
    }

    /// `ssh -G <ad>` → hostname (yerel, ağsız; önbellekli, her iş parçacığından).
    nonisolated(unsafe) private static var gOnbellek: [String: (deger: String?, zaman: Date)] = [:]
    nonisolated private static let gKilit = NSLock()

    nonisolated private static func sshG(_ ad: String) -> String? {
        gKilit.lock()
        let o = gOnbellek[ad]
        gKilit.unlock()
        if let o, Date().timeIntervalSince(o.zaman) < 300 { return o.deger }
        let d = sshGCoz(ad)
        gKilit.lock(); gOnbellek[ad] = (d, Date()); gKilit.unlock()
        return d
    }

    nonisolated private static func sshGCoz(_ ad: String) -> String? {
        guard !ad.isEmpty, !ad.hasPrefix("-"),
              let c = esZamanli("/usr/bin/ssh", ["-G", "--", ad], zaman: 1.5) else { return nil }
        for satir in c.split(separator: "\n") where satir.hasPrefix("hostname ") {
            return String(satir.dropFirst("hostname ".count)).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    // MARK: adresler

    /// Makinelerin adaylarının çözülmüş adresleri (kapsam kimliği yok). Arkada, 5 dakikada bir.
    private static var adresler: [MakineAdi: Set<String>] = [:]
    private static var adresZamani = Date.distantPast
    private static var cozuluyor = false

    static func adresleriTazele(_ uzaklar: [Makine]? = nil) {
        guard !cozuluyor, Date().timeIntervalSince(adresZamani) > 300 else { return }
        let liste = (uzaklar ?? Durum.ortak.makineler.filter { !$0.yerel }).map { ($0.ad, $0.adaylar) }
        guard !liste.isEmpty else { return }
        cozuluyor = true
        DispatchQueue.global(qos: .utility).async {
            var sonuc: [MakineAdi: Set<String>] = [:]
            for (ad, adaylar) in liste {
                var s = Set<String>()
                for aday in adaylar {
                    let y = yalinAdArka(aday)
                    for isim in Set([y, sshGCoz(y).map(yalinAdArka)].compactMap { $0 }) { s.formUnion(coz(isim)) }
                }
                sonuc[ad] = s
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    adresler = sonuc
                    adresZamani = Date()
                    cozuluyor = false
                }
            }
        }
    }

    nonisolated private static func yalinAdArka(_ s: String) -> String {
        var h = s.lowercased()
        if let at = h.lastIndex(of: "@") { h = String(h[h.index(after: at)...]) }
        return h
    }

    /// Adın adresleri (sayısal, kapsam kimliği atılmış).
    nonisolated private static func coz(_ ad: String) -> Set<String> {
        var ipucu = addrinfo()
        ipucu.ai_socktype = SOCK_STREAM
        var bas: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(ad, nil, &ipucu, &bas) == 0 else { return [] }
        defer { freeaddrinfo(bas) }
        var s = Set<String>()
        var p = bas
        while let a = p {
            var b = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(a.pointee.ai_addr, a.pointee.ai_addrlen, &b, socklen_t(b.count), nil, 0, NI_NUMERICHOST) == 0 {
                s.insert(kapsamsiz(String(cString: b)))
            }
            p = a.pointee.ai_next
        }
        return s
    }

    nonisolated private static func kapsamsiz(_ s: String) -> String {
        String(s.split(separator: "%", maxSplits: 1).first ?? Substring(s)).lowercased()
    }

    /// Sürecin TCP soketlerinin karşı adresleri (libproc; ağ yok).
    nonisolated static func karsiAdresler(_ pid: Int32) -> Set<String> {
        let boy = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard boy > 0 else { return [] }
        let adim = MemoryLayout<proc_fdinfo>.stride
        var fdler = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(boy) / adim + 8)
        let n = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fdler, Int32(fdler.count * adim))
        guard n > 0 else { return [] }
        var s = Set<String>()
        for fd in fdler.prefix(Int(n) / adim) where fd.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            var si = socket_fdinfo()
            let sb = Int32(MemoryLayout<socket_fdinfo>.size)
            guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDSOCKETINFO, &si, sb) == sb,
                  si.psi.soi_kind == Int32(SOCKINFO_TCP) else { continue }
            let ini = si.psi.soi_proto.pri_tcp.tcpsi_ini
            var b = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN))
            if ini.insi_vflag & UInt8(INI_IPV4) != 0 {
                var a = ini.insi_faddr.ina_46.i46a_addr4
                if inet_ntop(AF_INET, &a, &b, socklen_t(b.count)) != nil { s.insert(String(cString: b)) }
            } else if ini.insi_vflag & UInt8(INI_IPV6) != 0 {
                var a = ini.insi_faddr.ina_6
                if inet_ntop(AF_INET6, &a, &b, socklen_t(b.count)) != nil { s.insert(kapsamsiz(String(cString: b))) }
            }
        }
        return s
    }

    // MARK: yardımcı

    /// Kısa, eş zamanlı süreç çalıştırma (stdout metni; süre aşılırsa ya da hata olursa nil).
    nonisolated static func esZamanli(_ yol: String, _ args: [String], zaman: TimeInterval) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: yol)
        p.arguments = args
        let o = Pipe()
        p.standardOutput = o
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let sure = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + zaman, execute: sure)
        let d = o.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        sure.cancel()
        guard p.terminationReason == .exit, p.terminationStatus == 0 else { return nil }
        return String(decoding: d, as: UTF8.self)
    }
}
