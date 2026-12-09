// Tinux: a machine: fetching the session list, ssh, attach command lines.
import Foundation

/// A machine whose tmux sessions the sidebar shows: this Mac (the `oturum` helper runs
/// directly) or a remote machine from the settings file (the helper runs over ssh with the
/// script on stdin; nothing is installed there).
final class Makine: @unchecked Sendable {
    let ad: MakineAdi
    let yerel: Bool
    /// Settings for a remote machine (nil for this Mac).
    let ayar: MakineAyari?
    /// tmux as a shell word sequence (path + test socket), for command lines.
    private(set) var tmux = Makine.yerelTmux
    /// tmux executable path (from the helper's report) and extra args, for direct process calls.
    private(set) var tmuxYolu = Makine.yerelTmux
    /// Test hook TINUX_DENE_TMUX="<id>=<socket>,…": that machine's tmux is `tmux -L <socket>` (sessions
    /// of a throw-away tmux server instead of the user's).
    let tmuxSoketArg: [String]
    private var hedef: String?
    private var hedefZamani = Date.distantPast

    /// Test hook: with TINUX_SAHTE_UZAK=<socket> a remote machine is a separate tmux server on this
    /// Mac (`tmux -L <socket>`) and interactive panes go through a shell script
    /// (TINUX_SAHTE_BETIK) on its own pty, so the remote path is tested without a network.
    private let sahteSoket: String?

    init(ad: MakineAdi, yerel: Bool, ayar: MakineAyari? = nil) {
        self.ad = ad
        self.yerel = yerel
        self.ayar = ayar
        let ortam = ProcessInfo.processInfo.environment
        sahteSoket = yerel ? nil : ortam["TINUX_SAHTE_UZAK"]
        let deneme = (ortam["TINUX_DENE_TMUX"] ?? "").split(separator: ",").compactMap { p -> (String, String)? in
            let q = p.split(separator: "=", maxSplits: 1).map(String.init)
            return q.count == 2 ? (q[0], q[1]) : nil
        }
        if let k = sahteSoket ?? deneme.first(where: { $0.0 == ad.rawValue || (yerel && $0.0 == "yerel") })?.1 { tmuxSoketArg = ["-L", k] } else { tmuxSoketArg = [] }
        tmux = ([Makine.yerelTmux] + tmuxSoketArg).joined(separator: " ")
    }

    /// This Mac's tmux (first existing of the usual places; the app's PATH has no Homebrew).
    static let yerelTmux: String = {
        for y in ["/opt/homebrew/bin/tmux", "/usr/local/bin/tmux", "/opt/local/bin/tmux", "/usr/bin/tmux"]
        where FileManager.default.isExecutableFile(atPath: y) { return y }
        return "/opt/homebrew/bin/tmux"
    }()

    static var yerelTmuxVar: Bool { FileManager.default.isExecutableFile(atPath: yerelTmux) }

    /// This Mac's id. Test hook TINUX_MAKINE overrides it (two roles on one Mac).
    @MainActor static var buMakine: MakineAdi {
        if let z = ProcessInfo.processInfo.environment["TINUX_MAKINE"], !z.isEmpty { return MakineAdi(z) }
        return MakineAdi(TinuxAyar.ortak.buMacId)
    }

    static var betik: Data {
        guard let u = Bundle.main.url(forResource: "oturum", withExtension: nil),
              let d = try? Data(contentsOf: u) else { return Data() }
        return d
    }

    // MARK: ssh

    /// ssh destinations from the settings, in order.
    var adaylar: [String] { ayar?.ssh.filter { !$0.isEmpty } ?? [] }

    /// User options from the settings (`~` expanded).
    var kullaniciSecenekleri: [String] {
        (ayar?.sshOptions ?? []).map { $0.hasPrefix("~/") ? NSHomeDirectory() + $0.dropFirst() : $0 }
    }

    /// Options for non-interactive ssh (listing, file drop, browser bridge).
    var sshSecenekleri: [String] {
        ["-o", "BatchMode=yes", "-o", "ConnectTimeout=5", "-o", "ServerAliveInterval=5",
         "-o", "ServerAliveCountMax=2"] + kullaniciSecenekleri
    }

    /// Resolve a destination with `ssh -G` (aliases, user config) and try a TCP connect (~1 s).
    private func ulasilir(_ aday: String) async -> Bool {
        let g = await calistir("/usr/bin/ssh", kullaniciSecenekleri + ["-G", aday], zaman: 3)
        var host = aday, port = "22"
        for satir in String(decoding: g.out, as: UTF8.self).split(separator: "\n") {
            let p = satir.split(separator: " ", maxSplits: 1).map(String.init)
            guard p.count == 2 else { continue }
            if p[0] == "hostname" { host = p[1] }
            if p[0] == "port" { port = p[1] }
        }
        return await calistir("/usr/bin/nc", ["-z", "-G", "1", host, port], zaman: 1.5).tamam
    }

    /// The ssh destination to use (cached 5 min; reset on failure). With several candidates the
    /// first reachable one wins, the last is used without probing.
    func sshHedefi() async -> String {
        if TinuxDemo.etkin { return adaylar.first ?? ad.rawValue }
        if let h = hedef, Date().timeIntervalSince(hedefZamani) < 300 { return h }
        let l = adaylar
        var secilen = l.last ?? ad.rawValue
        for aday in l.dropLast() where await ulasilir(aday) {
            secilen = aday
            break
        }
        hedef = secilen
        hedefZamani = Date()
        return secilen
    }

    func hedefiUnut() { hedef = nil }

    /// Uzak makinede bir kabuk satırı çalıştır (yerelde /bin/sh).
    func kabuk(_ satir: String, girdi: Data? = nil, zaman: TimeInterval = 12) async -> Cikti {
        guard let k = await kabukKomutu(satir) else { return Cikti(kod: 255, out: Data(), err: "demo mode") }
        let c = await calistir(k.yol, k.args, girdi: girdi, zaman: zaman)
        if c.kod == 255 && !yerel { hedefiUnut() }
        return c
    }

    /// The process that runs `satir` on this machine (non-interactive ssh if remote; nil in demo
    /// mode). For callers that stream into it instead of passing a buffer (file drop).
    /// `-T`: never a pty, even if the user's ssh config says `RequestTTY force` (a pty would mangle
    /// piped binary input). `akis`: long upload; a saturated link may delay keepalive replies, so
    /// ~30 s of silence is allowed instead of ~10 s (ssh takes the first value given).
    func kabukKomutu(_ satir: String, akis: Bool = false) async -> (yol: String, args: [String])? {
        if TinuxDemo.etkin && !yerel { return nil }
        if yerel || sahteSoket != nil { return ("/bin/sh", ["-c", satir]) }
        let uzun = akis ? ["-o", "ServerAliveCountMax=6"] : []
        return ("/usr/bin/ssh", ["-T"] + uzun + sshSecenekleri + [await sshHedefi(), satir])
    }

    // MARK: liste

    /// `gecmis`: sohbet geçmişi de istensin (`--history`; her yoklamada değil, bkz. Durum).
    func getir(gecmis: Bool = false) async -> Result<Rapor, Error> {
        if TinuxDemo.etkin, let r = TinuxDemo.rapor(ad.rawValue) { return .success(r) }
        if sahteSoket != nil { return await sahteGetir() }
        let betik = Makine.betik
        let c: Cikti
        let ek = gecmis ? ["--history"] : []
        if yerel {
            c = await calistir("/usr/bin/python3", ["-", "--json", "--ghostty"] + ek + tmuxSoketArg, girdi: betik)
        } else {
            c = await kabuk(([Makine.uzakPython, "-", "--json", "--ghostty"] + ek + tmuxSoketArg).joined(separator: " "),
                            girdi: betik)
        }
        guard c.tamam else {
            return .failure(NSError(domain: "oturum", code: Int(c.kod),
                                    userInfo: [NSLocalizedDescriptionKey: Makine.hataMetni(c, yerel: yerel, hedef: adaylar.first ?? "")]))
        }
        do {
            let r = try JSONDecoder().decode(Rapor.self, from: c.out)
            tmuxYolu = r.tmux
            tmux = ([sq(r.tmux)] + tmuxSoketArg).joined(separator: " ")
            return .success(r)
        } catch {
            return .failure(error)
        }
    }

    // MARK: komut satırları (yeni yüzeyin komutu olur; bkz. TinuxAcici.yapilandirma)

    /// Bu makinedeki tmux oturumuna bağlanan, BU Mac'in kabuğunda çalışacak satır
    /// (v2/v3 ile aynı satır).
    func baglanSatiri(_ o: Oturum) -> String { baglanSatiri(hedef: o.target) }

    func baglanSatiri(hedef t: String) -> String {
        calistirSatiri("\(tmux) -u attach -t \(sq("=" + t))")
    }

    /// Local shell line that runs `uzakKomut` on this machine (over ssh with a tty if remote).
    func calistirSatiri(_ uzakKomut: String) -> String {
        if TinuxDemo.etkin { return TinuxDemo.ekranSatiri(ad.rawValue) }
        if yerel { return uzakKomut }
        if sahteSoket != nil, let b = ProcessInfo.processInfo.environment["TINUX_SAHTE_BETIK"] {
            return "\(b) -t \(sq(uzakKomut))"
        }
        let h = hedef ?? adaylar.first ?? ad.rawValue
        if let sablon = ayar?.connectCommand?.trimmingCharacters(in: .whitespaces), !sablon.isEmpty {
            var satir = sablon.replacingOccurrences(of: "{host}", with: sq(h))
            if satir.contains("{cmd}") { satir = satir.replacingOccurrences(of: "{cmd}", with: sq(uzakKomut)) }
            else { satir += " " + sq(uzakKomut) }
            return satir
        }
        // Interactive: no BatchMode (a passphrase prompt may appear in the pane).
        let secenek = ["-o", "ConnectTimeout=8", "-o", "ServerAliveInterval=15", "-o", "ServerAliveCountMax=3"]
            + kullaniciSecenekleri
        return (["ssh", "-t"] + secenek.map { sq($0) } + [sq(h), sq(uzakKomut)]).joined(separator: " ")
    }

    /// python3 on the remote side (ssh's non-login PATH; macOS and most Linux have /usr/bin/python3).
    static let uzakPython = "\"$(command -v python3 || echo /usr/bin/python3)\""

    /// Readable error for a failed listing.
    static func hataMetni(_ c: Cikti, yerel: Bool, hedef: String = "") -> String {
        let son = c.err.split(separator: "\n").last.map(String.init) ?? ""
        switch c.kod {
        case 3 where son.contains("tmux not found"):
            return String(localized: "tmux is not installed")
        case 255:
            return son.isEmpty ? String(localized: "ssh connection failed") : sshHataAciklamasi(c.err, hedef: hedef)
        case 127:
            return String(localized: "python3 not found")
        case -1:
            return son
        default:
            return son.isEmpty ? String(localized: "exit code \(c.kod)") : son
        }
    }

    /// Sahte uzak makinenin listesi (yalnız doğrulama).
    private func sahteGetir() async -> Result<Rapor, Error> {
        let c = await kabuk("\(tmux) list-sessions -F '#{session_id}|#{session_name}|#{session_attached}|#{session_activity}|#{session_created}'")
        let simdi = Int(Date().timeIntervalSince1970)
        let o = String(decoding: c.out, as: UTF8.self).split(separator: "\n").compactMap { l -> Oturum? in
            let p = l.split(separator: "|").map(String.init)
            guard p.count == 5 else { return nil }
            return Oturum(kind: "tmux", id: p[0], name: p[1], target: p[1], members: [p[1]], attachedMembers: nil,
                          attached: Int(p[2]) ?? 0, tool: "shell", state: "idle", model: nil, ctx: nil,
                          project: "sahte", cwd: nil, title: nil, prompt: "sahte " + p[1], activity: Int(p[3]) ?? 0,
                          created: Int(p[4]) ?? 0, tty: nil, pid: nil, input: nil)
        }
        return .success(Rapor(host: "sahte", now: simdi, tmux: tmux, sessions: o))
    }

    /// Yerel tmux oturumuna bağlı istemcilerin tty'leri (zaten açık pencereyi bulmak için).
    func istemciTtyleri(_ o: Oturum) async -> [String] {
        guard yerel else { return [] }
        let adlar = (o.attachedMembers ?? []).isEmpty ? [o.name] : (o.attachedMembers ?? [])
        var ttyler: [String] = []
        for ad in adlar {
            let c = await calistir(tmuxYolu, tmuxSoketArg + ["list-clients", "-t", "=" + ad, "-F", "#{client_tty}"], zaman: 3)
            ttyler += String(decoding: c.out, as: UTF8.self).split(separator: "\n").map(String.init)
        }
        return ttyler
    }

    /// Start a detached tmux session (in `newSessionDir`, else home); returns its name.
    @MainActor func yeniOturum() async -> Result<String, Error> {
        let dizin = (yerel ? TinuxAyar.ortak.dosya.thisMac?.newSessionDir : ayar?.newSessionDir) ?? ""
        let cd: String
        if dizin.isEmpty { cd = "cd" }
        else if dizin.hasPrefix("~/") { cd = "cd \"$HOME\"/\(sq(String(dizin.dropFirst(2)))) 2>/dev/null || cd" }
        else { cd = "cd \(sq(dizin)) 2>/dev/null || cd" }
        let c = await kabuk("\(cd); \(tmux) new-session -d -P -F '#{session_name}'")
        let ad = String(decoding: c.out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard c.tamam, !ad.isEmpty else {
            return .failure(NSError(domain: "oturum", code: Int(c.kod), userInfo: [NSLocalizedDescriptionKey:
                c.err.isEmpty ? String(localized: "Could not start a session") : c.err]))
        }
        return .success(ad)
    }

    /// `oturum` betiğini bu makinede başka bir kiple çalıştır (--restore, --dismiss).
    private func betikCalistir(_ args: [String]) async -> Cikti {
        if TinuxDemo.etkin { return Cikti(kod: 255, out: Data(), err: "demo mode") }
        if yerel {
            return await calistir("/usr/bin/python3", ["-"] + args + tmuxSoketArg, girdi: Makine.betik)
        }
        return await kabuk(([Makine.uzakPython, "-"] + (args + tmuxSoketArg).map { sq($0) }).joined(separator: " "),
                           girdi: Makine.betik)
    }

    /// Yeniden başlatmada kapanmış konuşmayı geri aç (özgün dizinde yeni tmux oturumu,
    /// `claude --resume <id>`); oturumun adını döndürür.
    func geriAc(_ kimlik: String) async -> Result<String, Error> {
        let c = await betikCalistir(["--restore", kimlik])
        let ad = String(decoding: c.out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard c.tamam, !ad.isEmpty else {
            let son = c.err.split(separator: "\n").last.map(String.init) ?? ""
            return .failure(NSError(domain: "oturum", code: Int(c.kod), userInfo: [NSLocalizedDescriptionKey:
                son.isEmpty ? String(localized: "Could not resume the conversation") : son]))
        }
        return .success(ad)
    }

    /// Geçmişteki konuşmayı aç (`oturum --open-chat`): bu makinede açıksa onun tmux oturumu,
    /// değilse kaydın dizininde yeni tmux oturumunda `claude --resume <id>`; oturumun adını döndürür.
    func sohbetAc(_ kimlik: String) async -> Result<String, Error> {
        let c = await betikCalistir(["--open-chat", kimlik])
        let ad = String(decoding: c.out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard c.tamam, !ad.isEmpty else {
            let son = c.err.split(separator: "\n").last.map(String.init) ?? ""
            return .failure(NSError(domain: "oturum", code: Int(c.kod), userInfo: [NSLocalizedDescriptionKey:
                son.isEmpty ? String(localized: "Could not resume the conversation") : son]))
        }
        return .success(ad)
    }

    /// Geri alınabilir kaydı sil ("*": bu makinedeki hepsi). Konuşmanın kendisine dokunulmaz.
    func geriUnut(_ kimlik: String) async -> Cikti {
        await betikCalistir(["--dismiss", kimlik])
    }

    /// Oturumu kapat: grubun bağlı üyesi varsa yalnız bağlı olmayan üyeler (oturum aracıyla aynı kural).
    func kapat(_ o: Oturum) async -> Cikti {
        let bagli = Set(o.attachedMembers ?? [])
        let adlar = (o.members.count > 1 && !bagli.isEmpty) ? o.members.filter { !bagli.contains($0) } : o.members
        let satir = adlar.map { "\(tmux) kill-session -t \(sq("=" + $0))" }.joined(separator: "; ")
        return await kabuk(satir)
    }
}
