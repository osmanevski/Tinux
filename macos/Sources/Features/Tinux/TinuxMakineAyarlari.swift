// Tinux: Settings → Machines. Add / edit / remove remote machines, "Test connection" (ssh, tmux,
// python3, helper scripts), install the `tinux` CLI on a machine (with confirmation).
import AppKit
import SwiftUI

/// The bundled `tinux` CLI, run here or on a machine (script over ssh stdin; nothing installed).
enum TinuxCLI {
    static var yol: String? {
        Bundle.main.resourceURL.map { $0.appendingPathComponent("bin/" + TarayiciAd.komut).path }
            .flatMap { FileManager.default.isReadableFile(atPath: $0) ? $0 : nil }
    }

    static var betik: Data { yol.flatMap { FileManager.default.contents(atPath: $0) } ?? Data() }

    static func yerel(_ args: [String], zaman: TimeInterval = 20) async -> Cikti {
        guard let y = yol else { return Cikti(kod: -1, out: Data(), err: String(localized: "The CLI is missing from the app")) }
        return await calistir("/usr/bin/python3", [y] + args, zaman: zaman)
    }

    /// Test hooks pass through to the other side (same Mac in tests): never the real files.
    private static var denemeOneki: String {
        let o = ProcessInfo.processInfo.environment
        return ["TINUX_AUTHORIZED_KEYS", "TINUX_SSHD_PUB_DIR"].compactMap { k in o[k].map { "\(k)=\(sq($0)) " } }.joined()
    }

    static func makinede(_ m: Makine, _ args: [String], zaman: TimeInterval = 25) async -> Cikti {
        if TinuxDemo.etkin {
            let j = args.prefix(2) == ["phone", "list"] && m.ad.rawValue == "studio"
                ? #"{"ok": true, "phones": [{"n": 1, "name": "Alex-iPhone", "date": "2026-11-30", "type": "ssh-ed25519", "fingerprint": "SHA256:ZGVtbyBwaG9uZSBrZXksIG5vdCByZWFsIGF0IGFsbA"}]}"#
                : #"{"ok": true, "phones": []}"#
            return Cikti(kod: 0, out: Data(j.utf8), err: "")
        }
        if m.yerel { return await yerel(args, zaman: zaman) }
        let satir = denemeOneki + Makine.uzakPython + " - " + args.map(sq).joined(separator: " ")
        return await m.kabuk(satir, girdi: betik, zaman: zaman)
    }

    /// JSON output of `--json` commands.
    static func json(_ c: Cikti) -> [String: Any]? {
        let s = String(decoding: c.out, as: UTF8.self).split(separator: "\n").last.map(String.init) ?? ""
        return (try? JSONSerialization.jsonObject(with: Data(s.utf8))) as? [String: Any]
    }
}

// MARK: - ssh error messages

extension Makine {
    /// A readable sentence for an ssh failure (stderr of ssh).
    static func sshHataAciklamasi(_ err: String, hedef: String) -> String {
        let e = err.lowercased()
        if e.contains("permission denied") {
            return String(localized: "The machine refused your ssh key. Add your public key to its ~/.ssh/authorized_keys (for example `ssh-copy-id \(hedef)` in Terminal), or set the key in “ssh options” (-i …).")
        }
        if e.contains("host key verification failed") || e.contains("remote host identification has changed") {
            return String(localized: "The machine's host key is unknown or has changed. Connect once in Terminal with `ssh \(hedef)` and check the fingerprint; Tinux never accepts host keys by itself.")
        }
        if e.contains("could not resolve hostname") || e.contains("nodename nor servname") {
            return String(localized: "Name not found: \(hedef). Check the address or your ~/.ssh/config.")
        }
        if e.contains("connection refused") {
            return String(localized: "Nothing answers ssh there. Is Remote Login (sshd) turned on, and is the port right?")
        }
        if e.contains("timed out") || e.contains("no route to host") || e.contains("network is unreachable") {
            return String(localized: "No answer. Is the machine awake and on the same network (or tailnet)?")
        }
        if e.contains("too many authentication failures") {
            return String(localized: "Too many keys were tried. Set the right key in “ssh options”: -i ~/.ssh/<key> -o IdentitiesOnly=yes")
        }
        return err.split(separator: "\n").last.map(String.init) ?? err
    }
}

// MARK: - connection test

struct SinamaAdimi: Identifiable {
    enum Sonuc { case bekliyor, tamam, uyari, hata }
    let id: String
    var baslik: String
    var sonuc: Sonuc = .bekliyor
    var ayrinti = ""
}

@MainActor
final class BaglantiSinamasi: ObservableObject {
    @Published var adimlar: [SinamaAdimi] = []
    @Published var calisiyor = false
    @Published var cliKurulabilir = false

    func baslat(_ a: MakineAyari) {
        guard !calisiyor else { return }
        calisiyor = true
        cliKurulabilir = false
        let m = Makine(ad: MakineAdi(a.id), yerel: false, ayar: a)
        adimlar = [
            SinamaAdimi(id: "hedef", baslik: String(localized: "Address")),
            SinamaAdimi(id: "ssh", baslik: String(localized: "ssh login")),
            SinamaAdimi(id: "tmux", baslik: "tmux"),
            SinamaAdimi(id: "python", baslik: "python3"),
            SinamaAdimi(id: "cli", baslik: String(localized: "`tinux` command on the machine")),
        ]
        Task {
            defer { calisiyor = false }
            await sina(m, a)
        }
    }

    private func yaz(_ id: String, _ s: SinamaAdimi.Sonuc, _ ayrinti: String) {
        if let i = adimlar.firstIndex(where: { $0.id == id }) { adimlar[i].sonuc = s; adimlar[i].ayrinti = ayrinti }
    }

    private func atla(_ ids: [String]) {
        for id in ids { yaz(id, .uyari, String(localized: "skipped")) }
    }

    private func sina(_ m: Makine, _ a: MakineAyari) async {
        if TinuxDemo.etkin {
            yaz("hedef", .tamam, "dev@\(m.adaylar.first ?? a.id):22")
            yaz("ssh", .tamam, "Darwin 25.1.0")
            yaz("tmux", .tamam, "tmux 3.5a · /opt/homebrew/bin/tmux")
            yaz("python", .tamam, "3.9.6")
            yaz("cli", .tamam, "\(TarayiciAd.komut) 0.1.0 (protocol \(TarayiciAd.protokol))")
            return
        }
        guard !m.adaylar.isEmpty else {
            yaz("hedef", .hata, String(localized: "No ssh destination. Enter one, e.g. `studio`, `alice@studio.local` or an IP address."))
            return atla(["ssh", "tmux", "python", "cli"])
        }
        let h = await m.sshHedefi()
        let g = await calistir("/usr/bin/ssh", m.kullaniciSecenekleri + ["-G", h], zaman: 4)
        var host = h, port = "22", user = ""
        for satir in String(decoding: g.out, as: UTF8.self).split(separator: "\n") {
            let p = satir.split(separator: " ", maxSplits: 1).map(String.init)
            guard p.count == 2 else { continue }
            switch p[0] { case "hostname": host = p[1]; case "port": port = p[1]; case "user": user = p[1]; default: break }
        }
        let secim = m.adaylar.count > 1 ? " · " + String(localized: "using \(h)") : ""
        yaz("hedef", .tamam, "\(user)@\(host):\(port)\(secim)")

        let c = await calistir("/usr/bin/ssh", m.sshSecenekleri + [h, "echo tinux-ok; uname -sr"], zaman: 12)
        guard c.tamam, String(decoding: c.out, as: UTF8.self).contains("tinux-ok") else {
            yaz("ssh", .hata, c.kod == 15 ? String(localized: "No answer (timed out).") : Makine.sshHataAciklamasi(c.err, hedef: h))
            return atla(["tmux", "python", "cli"])
        }
        let sistem = String(decoding: c.out, as: UTF8.self).split(separator: "\n").dropFirst().first.map(String.init) ?? ""
        yaz("ssh", .tamam, sistem)

        let k = await m.kabuk(Makine.uzakPython + " - --check", girdi: Makine.betik, zaman: 15)
        guard k.tamam, let j = TinuxCLI.json(k) else {
            if k.kod == 127 || k.err.contains("not found") {
                yaz("python", .hata, String(localized: "python3 is missing. macOS: install the Command Line Tools (`xcode-select --install`). Linux: install python3."))
                yaz("tmux", .uyari, String(localized: "not checked (needs python3)"))
            } else {
                yaz("python", .hata, k.err.isEmpty ? String(localized: "exit code \(k.kod)") : k.err)
                yaz("tmux", .uyari, String(localized: "not checked"))
            }
            return atla(["cli"])
        }
        yaz("python", .tamam, j["python"] as? String ?? "")
        if let v = j["tmuxVersion"] as? String {
            yaz("tmux", .tamam, v + " · " + (j["tmux"] as? String ?? ""))
        } else {
            let linux = (j["os"] as? String ?? "") == "Linux"
            yaz("tmux", .hata, linux
                ? String(localized: "tmux is not installed. Install it on the machine, e.g. `sudo apt install tmux`.")
                : String(localized: "tmux is not installed. Install it on the machine, e.g. `brew install tmux`."))
        }

        let komut = TarayiciAd.komut
        let v = await m.kabuk("f=$(command -v \(komut) 2>/dev/null || ls \"$HOME/.local/bin/\(komut)\" 2>/dev/null); [ -n \"$f\" ] && \"$f\" version 2>/dev/null | head -1", zaman: 10)
        let ilk = String(decoding: v.out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if ilk.isEmpty {
            cliKurulabilir = true
            yaz("cli", .uyari, String(localized: "not installed. Only needed if agents on that machine should use the browser."))
        } else {
            cliKurulabilir = !ilk.contains("protocol \(TarayiciAd.protokol)") && !ilk.contains("protokol \(TarayiciAd.protokol)")
            yaz("cli", cliKurulabilir ? .uyari : .tamam, ilk + (cliKurulabilir ? " · " + String(localized: "different protocol, update it") : ""))
        }
    }

    /// Copy the CLI to ~/.local/bin on the machine (after confirmation).
    func cliKur(_ a: MakineAyari) {
        let komut = TarayiciAd.komut
        guard onayla(String(localized: "Install `\(komut)` on \(a.name)?"),
                     String(localized: "Copies one file to ~/.local/bin/\(komut) on \(a.name) (Python script, no other changes). Agents there can then drive this Mac's browser panel through the ssh bridge."),
                     dugme: String(localized: "Install")) else { return }
        let m = Makine(ad: MakineAdi(a.id), yerel: false, ayar: a)
        Task {
            let satir = "umask 022; mkdir -p \"$HOME/.local/bin\" && cat > \"$HOME/.local/bin/.\(komut).tmp\" && chmod 755 \"$HOME/.local/bin/.\(komut).tmp\" && mv \"$HOME/.local/bin/.\(komut).tmp\" \"$HOME/.local/bin/\(komut)\""
            let c = await m.kabuk(satir, girdi: TinuxCLI.betik, zaman: 20)
            if c.tamam {
                bilgiVer(String(localized: "Installed"), String(localized: "~/.local/bin/\(komut) on \(a.name). Make sure ~/.local/bin is on PATH there."))
                baslat(a)
            } else {
                bilgiVer(String(localized: "Could not install"), Makine.sshHataAciklamasi(c.err, hedef: a.ssh.first ?? a.name))
            }
        }
    }
}

// MARK: - pane

struct MakineAyarlari: View {
    @ObservedObject var durum: AyarlarDurumu
    @ObservedObject var ayar = TinuxAyar.ortak
    @ObservedObject var oturumlar = Durum.ortak
    @State private var secili: String?
    @State private var taslak: MakineAyari?
    @State private var yeniMi = false

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                List(selection: $secili) {
                    ForEach(ayar.dosya.machines) { m in
                        HStack(spacing: 8) {
                            Image(systemName: m.icon ?? "desktopcomputer")
                                .foregroundStyle(Color(nsColor: NSColor(tinuxHexMetni: m.color) ?? .secondaryLabelColor))
                                .frame(width: 18)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(m.name)
                                Text(m.ssh.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            durumNoktasi(m)
                        }
                        .opacity(m.etkin ? 1 : 0.5)
                        .tag(m.id)
                    }
                }
                HStack(spacing: 0) {
                    Button { yeni() } label: { Image(systemName: "plus").frame(width: 22, height: 18) }
                        .help(String(localized: "Add a machine"))
                    Button { sil() } label: { Image(systemName: "minus").frame(width: 22, height: 18) }
                        .disabled(secili == nil)
                        .help(String(localized: "Remove the machine"))
                    Spacer()
                }
                .buttonStyle(.borderless)
                .padding(6)
            }
            .frame(minWidth: 200, idealWidth: 220, maxWidth: 280)

            Group {
                if let t = taslak {
                    MakineDuzenleyici(taslak: Binding(get: { t }, set: { taslak = $0 }), yeniMi: yeniMi,
                                      kaydet: kaydet, vazgec: vazgec)
                        .id(t.id + (yeniMi ? "-yeni" : ""))
                } else if ayar.dosya.machines.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "desktopcomputer").font(.system(size: 30)).foregroundStyle(.secondary)
                        Text("No other machines yet").font(.headline)
                        Text("Add a Mac or Linux box you reach with ssh. Its tmux sessions appear in the sidebar next to this Mac's.")
                            .multilineTextAlignment(.center).foregroundStyle(.secondary).frame(maxWidth: 360)
                        Button("Add a machine") { yeni() }.controlSize(.large)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Text("Select a machine").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: secili) { id in
            guard let id, let m = ayar.makine(id) else { return }
            yeniMi = false
            taslak = m
        }
        .onAppear {
            if durum.yeniMakineIste { durum.yeniMakineIste = false; yeni() }
            if let id = durum.makineSec { durum.makineSec = nil; secili = id }
        }
        .onChange(of: durum.makineSec) { id in if let id { durum.makineSec = nil; secili = id } }
        .onChange(of: durum.yeniMakineIste) { v in if v { durum.yeniMakineIste = false; yeni() } }
    }

    @ViewBuilder private func durumNoktasi(_ m: MakineAyari) -> some View {
        let ad = MakineAdi(m.id)
        if !m.etkin {
            EmptyView()
        } else if let h = oturumlar.hatalar[ad] {
            Circle().strokeBorder(Color.secondary, lineWidth: 1.2).frame(width: 7, height: 7).help(h)
        } else if oturumlar.sonBasari[ad] != nil {
            Circle().fill(Color.green.opacity(0.8)).frame(width: 7, height: 7).help(String(localized: "reachable"))
        }
    }

    private func yeni() {
        var n = 1
        var id = "machine"
        while ayar.makine(id) != nil { n += 1; id = "machine-\(n)" }
        var m = MakineAyari(id: id, name: "", ssh: [])
        m.color = NSColor(MakineAdi.varsayilanTon(id + "\(Date().timeIntervalSince1970)")).tinuxHexMetni
        secili = nil
        yeniMi = true
        taslak = m
    }

    private func kaydet(_ m: MakineAyari) {
        let m = ayar.makineKaydet(m, yeni: yeniMi)
        yeniMi = false
        taslak = m
        secili = m.id
    }

    private func vazgec() {
        if yeniMi { taslak = nil; yeniMi = false }
        else if let id = secili { taslak = ayar.makine(id) }
    }

    private func sil() {
        guard let id = secili, let m = ayar.makine(id) else { return }
        guard onayla(String(localized: "Remove \(m.name)?"),
                     String(localized: "Its sessions leave the sidebar. Nothing changes on the machine itself (paired phones stay authorized there; remove them under Phones first if you want)."),
                     dugme: String(localized: "Remove"), tehlikeli: true) else { return }
        ayar.makineSil(id)
        secili = nil
        taslak = nil
    }
}

struct MakineDuzenleyici: View {
    @Binding var taslak: MakineAyari
    let yeniMi: Bool
    let kaydet: (MakineAyari) -> Void
    let vazgec: () -> Void
    @StateObject private var sinama = BaglantiSinamasi()
    @ObservedObject private var ayar = TinuxAyar.ortak

    private static let simgeler = ["desktopcomputer", "laptopcomputer", "macmini", "macstudio", "server.rack",
                                   "pc", "cloud", "cpu", "terminal"]

    private var degisti: Bool { yeniMi || ayar.makine(taslak.id) != taslak }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Name", text: $taslak.name, prompt: Text("studio"))
                    TextField("ssh destinations", text: Binding(
                        get: { taslak.ssh.joined(separator: ", ") },
                        set: { taslak.ssh = $0.split(whereSeparator: { $0 == "," || $0 == " " }).map(String.init).filter { !$0.isEmpty } }),
                              prompt: Text("studio.local, studio-tailnet"))
                    TextField("ssh options", text: Binding(
                        get: { kabukBirlestir(taslak.sshOptions ?? []) },
                        set: { let l = kabukBol($0); taslak.sshOptions = l.isEmpty ? nil : l }),
                              prompt: Text("-i ~/.ssh/id_ed25519 -o IdentitiesOnly=yes"))
                } header: {
                    Text(yeniMi ? "New machine" : "Machine")
                } footer: {
                    Text("Destinations are what you would type after `ssh`: a host name, user@host, an IP, or an alias from ~/.ssh/config (your ssh config applies). With several, the first one that answers is used (e.g. home network first, then Tailscale).")
                }
                Section {
                    ColorPicker("Colour", selection: renkBagi({ taslak.color }, { taslak.color = $0 },
                                                              varsayilan: NSColor(MakineAdi.varsayilanTon(taslak.id))),
                                supportsOpacity: false)
                    Picker("Icon", selection: Binding(get: { taslak.icon ?? "desktopcomputer" }, set: { taslak.icon = $0 })) {
                        ForEach(Self.simgeler, id: \.self) { s in Label(s, systemImage: s).labelStyle(.iconOnly).tag(s) }
                    }
                    Toggle("Tint its rows in the sidebar", isOn: Binding(
                        get: { taslak.rowTint != nil },
                        set: { v in taslak.rowTint = v ? Tema.koyu(NSColor(tinuxHexMetni: taslak.color) ?? .gray).tinuxHexMetni : nil }))
                    if taslak.rowTint != nil {
                        ColorPicker("Row tint", selection: renkBagi({ taslak.rowTint }, { taslak.rowTint = $0 },
                                                                   varsayilan: NSColor(tinuxHex: 0x171012)), supportsOpacity: false)
                    }
                    TextField("New sessions start in", text: Binding(
                        get: { taslak.newSessionDir ?? "" }, set: { taslak.newSessionDir = $0.isEmpty ? nil : $0 }), prompt: Text("~"))
                    Toggle("Show this machine", isOn: Binding(get: { taslak.etkin }, set: { taslak.enabled = $0 ? nil : false }))
                } header: {
                    Text("Sidebar")
                }
                Section {
                    Toggle("Let agents on this machine use the browser panel", isOn: Binding(
                        get: { taslak.kopru }, set: { taslak.browserBridge = $0 ? true : nil }))
                    TextField("Connect command (optional)", text: Binding(
                        get: { taslak.connectCommand ?? "" }, set: { taslak.connectCommand = $0.isEmpty ? nil : $0 }),
                              prompt: Text("ssh -t {host} {cmd}"))
                } header: {
                    Text("Advanced")
                } footer: {
                    Text("Browser: while Tinux runs it keeps an ssh connection with a reverse Unix socket in ~/.tinux/tarayici on that machine (folder 0700, socket 0600; removed when the connection ends), so `tinux browser` there reaches this Mac's panel. Connect command: used instead of `ssh -t` for terminal panes; {cmd} is the remote command, {host} the destination.")
                }
                Section {
                    ForEach(sinama.adimlar) { a in
                        HStack(alignment: .top, spacing: 8) {
                            Group {
                                switch a.sonuc {
                                case .bekliyor: ProgressView().controlSize(.small)
                                case .tamam: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                                case .uyari: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                                case .hata: Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
                                }
                            }
                            .frame(width: 16)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(a.baslik)
                                if !a.ayrinti.isEmpty {
                                    Text(a.ayrinti).font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                    HStack {
                        Button(sinama.calisiyor ? String(localized: "Testing…") : String(localized: "Test connection")) { sinama.baslat(taslak) }
                            .disabled(sinama.calisiyor || taslak.ssh.isEmpty)
                        if sinama.cliKurulabilir && !sinama.calisiyor {
                            Button(String(localized: "Install `\(TarayiciAd.komut)` there…")) { sinama.cliKur(taslak) }
                        }
                    }
                } header: {
                    Text("Connection")
                } footer: {
                    Text("Uses non-interactive ssh (keys or an agent; no passwords). Nothing is installed on the machine unless you confirm it.")
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Spacer()
                Button("Cancel", action: vazgec).disabled(!degisti)
                Button(yeniMi ? String(localized: "Add") : String(localized: "Save")) { kaydet(taslak) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!degisti || taslak.ssh.isEmpty)
            }
            .padding(10)
        }
    }
}

extension Tema {
    /// A dark version of a machine colour for row tints.
    static func koyu(_ c: NSColor) -> NSColor {
        c.usingColorSpace(.sRGB)?.blended(withFraction: 0.86, of: NSColor(tinuxHex: 0x050719)) ?? c
    }
}
