// Tinux: user settings file. One hand-editable JSON file, schema in tinux/docs/config.md and
// tinux/config.schema.json:
//
//   $TINUX_CONFIG_DIR/config.json, else $XDG_CONFIG_HOME/tinux/config.json, else ~/.config/tinux/config.json
//
// The app reads it at launch and whenever the file changes (polled, cheap stat), and writes it
// from the Settings window (atomic, 0600, folder 0700). Unknown keys are not preserved on save.
// Missing file = defaults: only this Mac, no remote machines.
import AppKit
import Combine

/// One remote machine.
struct MakineAyari: Codable, Identifiable, Hashable {
    /// Stable id: registry keys, remembered tree state, browser socket names. Defaults to `name`.
    var id: String
    /// Display name.
    var name: String
    /// ssh destinations tried in order (aliases from ~/.ssh/config, user@host, IPs). With more
    /// than one, each but the last is probed (TCP connect to the resolved host:port, ~1 s) and the
    /// first that answers is used; the last is the fallback.
    var ssh: [String]
    /// Extra ssh options, e.g. ["-i", "~/.ssh/id_ed25519", "-o", "IdentitiesOnly=yes"].
    var sshOptions: [String]?
    /// Optional local command used instead of `ssh -t` for interactive panes. `{cmd}` is replaced
    /// by the remote command (single-quoted), `{host}` by the chosen ssh destination.
    var connectCommand: String?
    /// `#RRGGBB`.
    var color: String?
    /// SF Symbol name.
    var icon: String?
    /// Optional row background for this machine's sessions in the sidebar (`#RRGGBB`).
    var rowTint: String?
    /// Folder for new sessions on that machine (default: home).
    var newSessionDir: String?
    /// Let agents on that machine drive this Mac's browser panel through an ssh reverse socket.
    var browserBridge: Bool?
    /// Sort order in the sidebar (lower first). Default: this Mac 0, remotes 1, 2, … in file order.
    var order: Int?
    var enabled: Bool?

    init(id: String, name: String, ssh: [String]) {
        self.id = id
        self.name = name
        self.ssh = ssh
    }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? name
        if let tek = try? c.decode(String.self, forKey: .ssh) { ssh = [tek] }
        else { ssh = try c.decodeIfPresent([String].self, forKey: .ssh) ?? [] }
        if name.isEmpty { name = id.isEmpty ? (ssh.first ?? "?") : id }
        if id.isEmpty { id = name }
        sshOptions = try c.decodeIfPresent([String].self, forKey: .sshOptions)
        connectCommand = try c.decodeIfPresent(String.self, forKey: .connectCommand)
        color = try c.decodeIfPresent(String.self, forKey: .color)
        icon = try c.decodeIfPresent(String.self, forKey: .icon)
        rowTint = try c.decodeIfPresent(String.self, forKey: .rowTint)
        newSessionDir = try c.decodeIfPresent(String.self, forKey: .newSessionDir)
        browserBridge = try c.decodeIfPresent(Bool.self, forKey: .browserBridge)
        order = try c.decodeIfPresent(Int.self, forKey: .order)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled)
    }

    var etkin: Bool { enabled ?? true }
    var kopru: Bool { browserBridge ?? false }
}

/// This Mac.
struct BuMacAyari: Codable, Hashable {
    var id: String?
    var name: String?
    var color: String?
    var icon: String?
    var rowTint: String?
    var newSessionDir: String?
    var order: Int?
}

struct TarayiciAyari: Codable, Hashable {
    /// Machine id that runs the headless backup browser; this Mac's browser panel keeps its
    /// cookies in sync with it (over ssh). nil = no sync.
    var syncWith: String?
    /// This machine is a backup machine: when no Tinux window answers, `tinux browser` starts
    /// the headless browser here.
    var backup: Bool?
    /// Path of Tinux.app on the sync machine (default /Applications, then ~/Applications).
    var remoteApp: String?
    /// Headless backup quits after this many minutes without requests (default 30).
    var backupIdleMinutes: Double?
}

struct HareketAyari: Codable, Hashable {
    var edge: Double?
    var closeEdge: Double?
    var decision: Double?
    var horizontality: Double?
    var fullTravel: Double?
    var fling: Double?
}

struct GorunumAyari: Codable, Hashable {
    /// Sidebar background, selection, "waiting" and "busy" colours (`#RRGGBB`).
    var sidebar: String?
    var selection: String?
    var waiting: String?
    var busy: String?
    var gesture: HareketAyari?
}

struct GuncellemeAyari: Codable, Hashable {
    /// Check GitHub Releases for a new Tinux version (default true).
    var tinux: Bool?
    /// Check Ghostty's stable feed for a new upstream version (default true).
    var ghostty: Bool?
}

struct TinuxAyarDosyasi: Codable, Hashable {
    var version: Int = 1
    var thisMac: BuMacAyari?
    var machines: [MakineAyari] = []
    var browser: TarayiciAyari?
    var appearance: GorunumAyari?
    var updates: GuncellemeAyari?

    init() {}

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        thisMac = try c.decodeIfPresent(BuMacAyari.self, forKey: .thisMac)
        machines = try c.decodeIfPresent([MakineAyari].self, forKey: .machines) ?? []
        browser = try c.decodeIfPresent(TarayiciAyari.self, forKey: .browser)
        appearance = try c.decodeIfPresent(GorunumAyari.self, forKey: .appearance)
        updates = try c.decodeIfPresent(GuncellemeAyari.self, forKey: .updates)
    }
}

@MainActor
final class TinuxAyar: ObservableObject {
    static let ortak = TinuxAyar()
    /// Posted after the file changed (from disk or from Settings).
    static let degistiBildirimi = Notification.Name("tinux.ayarDegisti")

    @Published private(set) var dosya = TinuxAyarDosyasi()
    /// Last read/parse error (shown in Settings).
    @Published private(set) var hata: String?
    private var sonDegisim: Date?
    private var izleyici: Timer?

    nonisolated static var klasor: URL {
        let env = ProcessInfo.processInfo.environment
        if let d = env["TINUX_CONFIG_DIR"], !d.isEmpty { return URL(fileURLWithPath: (d as NSString).expandingTildeInPath) }
        let taban = env["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? (NSHomeDirectory() + "/.config")
        return URL(fileURLWithPath: taban).appendingPathComponent(TinuxAd.kisa)
    }
    nonisolated static var yol: URL { klasor.appendingPathComponent("config.json") }

    /// Read the file without the shared object (headless modes; any thread).
    nonisolated static func diskten() -> TinuxAyarDosyasi {
        if TinuxDemo.etkin { return TinuxDemo.ayar }
        guard let d = try? Data(contentsOf: yol), let a = try? JSONDecoder().decode(TinuxAyarDosyasi.self, from: d)
        else { return TinuxAyarDosyasi() }
        return a
    }

    private init() {
        oku()
        izleyici = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
            MainActor.assumeIsolated { TinuxAyar.ortak.degistiyseOku() }
        }
    }

    var dosyaVar: Bool { FileManager.default.fileExists(atPath: Self.yol.path) }

    private func degisimZamani() -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: Self.yol.path))?[.modificationDate] as? Date
    }

    private func degistiyseOku() {
        if degisimZamani() != sonDegisim { oku() }
    }

    func oku() {
        if TinuxDemo.etkin {
            if dosya != TinuxDemo.ayar { yayinla(TinuxDemo.ayar) }
            return
        }
        sonDegisim = degisimZamani()
        guard let d = try? Data(contentsOf: Self.yol) else {
            hata = nil
            if dosya != TinuxAyarDosyasi() { yayinla(TinuxAyarDosyasi()) }
            return
        }
        do {
            let yeni = try JSONDecoder().decode(TinuxAyarDosyasi.self, from: d)
            hata = nil
            if yeni != dosya { yayinla(yeni) }
        } catch {
            // Keep the last good settings; Settings shows the error.
            hata = String(format: String(localized: "Could not read %@: %@"), Self.yol.path, Self.okunur(error))
            NSLog("\(TinuxAd.ad): \(hata ?? "")")
        }
    }

    private func yayinla(_ d: TinuxAyarDosyasi) {
        dosya = d
        NotificationCenter.default.post(name: Self.degistiBildirimi, object: nil)
    }

    /// Change and save.
    func degistir(_ f: (inout TinuxAyarDosyasi) -> Void) {
        var d = dosya
        f(&d)
        guard d != dosya else { return }
        if TinuxDemo.etkin { return yayinla(d) }  // demo: changes live in memory only
        do {
            try Self.yaz(d)
            sonDegisim = degisimZamani()
            hata = nil
            yayinla(d)
        } catch {
            hata = String(format: String(localized: "Could not save %@: %@"), Self.yol.path, error.localizedDescription)
        }
    }

    nonisolated static func yaz(_ d: TinuxAyarDosyasi) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: klasor, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        var veri = try e.encode(d)
        veri.append(0x0a)
        let gecici = klasor.appendingPathComponent(".config.json.\(getpid())")
        try veri.write(to: gecici, options: .atomic)
        chmod(gecici.path, 0o600)
        _ = try fm.replaceItemAt(yol, withItemAt: gecici)
    }

    nonisolated static func okunur(_ e: Error) -> String {
        if case DecodingError.dataCorrupted(let c) = e { return c.debugDescription }
        if case DecodingError.typeMismatch(_, let c) = e {
            return c.codingPath.map(\.stringValue).joined(separator: ".") + ": " + c.debugDescription
        }
        return e.localizedDescription
    }

    // MARK: derived

    /// This Mac's id/name: settings, else the computer's short host name.
    var buMacId: String { dosya.thisMac?.id ?? dosya.thisMac?.name ?? Self.bilgisayarAdi }
    var buMacAdi: String { dosya.thisMac?.name ?? dosya.thisMac?.id ?? Self.bilgisayarAdi }

    nonisolated static var bilgisayarAdi: String {
        // gethostname: Host.current() could block for seconds on name resolution.
        var b = [CChar](repeating: 0, count: 256)
        gethostname(&b, b.count)
        var s = String(cString: b)
        if let n = s.firstIndex(of: ".") { s = String(s[..<n]) }
        return s.isEmpty ? "Mac" : s
    }

    var etkinMakineler: [MakineAyari] { dosya.machines.filter(\.etkin).filter { $0.id != buMacId } }

    func makine(_ id: String) -> MakineAyari? { dosya.machines.first { $0.id == id } }

    /// Save a machine (Settings → Machines). A new one gets an id derived from its name: stable,
    /// readable, unique, never this Mac's id.
    @discardableResult
    func makineKaydet(_ m: MakineAyari, yeni: Bool) -> MakineAyari {
        var m = m
        m.name = m.name.trimmingCharacters(in: .whitespaces)
        m.ssh = m.ssh.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if m.name.isEmpty { m.name = m.ssh.first ?? m.id }
        if yeni {
            var taban = m.name.lowercased().map { $0.isLetter || $0.isNumber || $0 == "-" ? String($0) : "-" }.joined()
            if taban.isEmpty { taban = "machine" }
            var id = taban, n = 2
            while makine(id) != nil || id == buMacId { id = "\(taban)-\(n)"; n += 1 }
            m.id = id
        }
        degistir { d in
            if let i = d.machines.firstIndex(where: { $0.id == m.id }) { d.machines[i] = m } else { d.machines.append(m) }
        }
        return m
    }

    func makineSil(_ id: String) {
        degistir { $0.machines.removeAll { $0.id == id } }
    }
}

extension NSColor {
    /// "#RRGGBB" or "RRGGBB".
    convenience init?(tinuxHexMetni s: String?) {
        guard var t = s?.trimmingCharacters(in: .whitespaces), !t.isEmpty else { return nil }
        if t.hasPrefix("#") { t.removeFirst() }
        guard t.count == 6, let v = UInt32(t, radix: 16) else { return nil }
        self.init(tinuxHex: v)
    }

    var tinuxHexMetni: String {
        let c = usingColorSpace(.sRGB) ?? self
        return String(format: "#%02X%02X%02X", Int(round(c.redComponent * 255)),
                      Int(round(c.greenComponent * 255)), Int(round(c.blueComponent * 255)))
    }
}
