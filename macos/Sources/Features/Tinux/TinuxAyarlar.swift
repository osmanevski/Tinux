// Tinux: the Settings window (⌘,). Panes: General, Machines, Phones, Browser, Appearance,
// Updates. Everything it changes lands in the settings file (TinuxAyar) except the cookie-sync
// on/off and exclusion list, which both sync ends negotiate (kept in UserDefaults, see
// TarayiciEsitleme). Nothing is installed on another machine without a confirmation.
import AppKit
import SwiftUI

enum AyarSekmesi: String, Hashable {
    case genel, makineler, telefonlar, tarayici, gorunum, guncellemeler
}

@MainActor
final class TinuxAyarlarPenceresi: NSObject, NSWindowDelegate {
    static let ortak = TinuxAyarlarPenceresi()
    private var pencere: NSWindow?
    let durum = AyarlarDurumu()

    /// Ghostty's own config file is opened only when this is set (Settings → General button).
    static var ghosttyAyariGecis = false

    /// Hook in Ghostty.App.openConfig: ⌘, / "Settings…" shows Tinux Settings. Returns true when
    /// handled.
    static func ghosttyAyariniYakala() -> Bool {
        if ghosttyAyariGecis { ghosttyAyariGecis = false; return false }
        goster()
        return true
    }

    static func goster(_ sekme: AyarSekmesi? = nil, yeniMakine: Bool = false, makine: String? = nil) {
        if let makine { ortak.durum.makineSec = makine }
        ortak.ac(sekme, yeniMakine: yeniMakine)
    }

    private func ac(_ sekme: AyarSekmesi?, yeniMakine: Bool) {
        if let s = sekme { durum.sekme = s }
        if yeniMakine { durum.yeniMakineIste = true }
        if pencere == nil {
            let h = NSHostingController(rootView: AyarlarGorunumu(durum: durum))
            let w = NSWindow(contentViewController: h)
            w.title = String(localized: "\(TinuxAd.ad) Settings")
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            w.setContentSize(NSSize(width: 760, height: 560))
            w.contentMinSize = NSSize(width: 640, height: 440)
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            w.setFrameAutosaveName("TinuxAyarlar")
            pencere = w
        }
        pencere?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    var acikPencere: NSWindow? { pencere }
}

/// Shared state of the Settings window (selected pane, requests from outside).
@MainActor
final class AyarlarDurumu: ObservableObject {
    @Published var sekme: AyarSekmesi = .genel
    @Published var yeniMakineIste = false
    /// Select this machine in Settings → Machines (sidebar "Edit machine…", test hook).
    @Published var makineSec: String?
}

struct AyarlarGorunumu: View {
    @ObservedObject var durum: AyarlarDurumu
    @ObservedObject var ayar = TinuxAyar.ortak

    var body: some View {
        VStack(spacing: 0) {
            if let h = ayar.hata {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(h).font(.callout).textSelection(.enabled)
                    Spacer()
                }
                .padding(10)
                .background(Color.orange.opacity(0.12))
            }
            TabView(selection: $durum.sekme) {
                GenelAyarlar().tabItem { Label("General", systemImage: "gearshape") }.tag(AyarSekmesi.genel)
                MakineAyarlari(durum: durum).tabItem { Label("Machines", systemImage: "desktopcomputer") }
                    .tag(AyarSekmesi.makineler)
                TelefonAyarlari().tabItem { Label("Phones", systemImage: "iphone") }.tag(AyarSekmesi.telefonlar)
                TarayiciAyarlari().tabItem { Label("Browser", systemImage: "globe") }.tag(AyarSekmesi.tarayici)
                GorunumAyarlari().tabItem { Label("Appearance", systemImage: "paintbrush") }.tag(AyarSekmesi.gorunum)
                GuncellemeAyarlari().tabItem { Label("Updates", systemImage: "arrow.down.circle") }
                    .tag(AyarSekmesi.guncellemeler)
            }
            .padding(12)
        }
        .frame(minWidth: 640, minHeight: 440)
    }
}

// MARK: - helpers

/// Two-way binding between a `#RRGGBB` string and a ColorPicker.
func renkBagi(_ get: @escaping () -> String?, _ set: @escaping (String?) -> Void, varsayilan: NSColor) -> Binding<Color> {
    Binding(get: { Color(nsColor: NSColor(tinuxHexMetni: get()) ?? varsayilan) },
            set: { set(NSColor($0).tinuxHexMetni) })
}

@MainActor
func onayla(_ baslik: String, _ metin: String, dugme: String, tehlikeli: Bool = false) -> Bool {
    if TinuxDeneme.otomatikOnay { print("DENE onay: \(baslik) | \(metin)"); return true }
    let a = NSAlert()
    a.messageText = baslik
    a.informativeText = metin
    a.alertStyle = tehlikeli ? .warning : .informational
    a.addButton(withTitle: dugme)
    a.addButton(withTitle: String(localized: "Cancel"))
    if tehlikeli { a.buttons.first?.hasDestructiveAction = true }
    return a.runModal() == .alertFirstButtonReturn
}

@MainActor
func bilgiVer(_ baslik: String, _ metin: String) {
    if TinuxDeneme.otomatikOnay { print("DENE bilgi: \(baslik) | \(metin)"); return }
    let a = NSAlert()
    a.messageText = baslik
    a.informativeText = metin
    a.runModal()
}

/// Split "a b 'c d'" like a shell would (single/double quotes, no expansion).
func kabukBol(_ s: String) -> [String] {
    var out: [String] = [], cari = "", tirnak: Character?, var_ = false
    for ch in s {
        if let t = tirnak {
            if ch == t { tirnak = nil } else { cari.append(ch) }
        } else if ch == "'" || ch == "\"" {
            tirnak = ch; var_ = true
        } else if ch == " " || ch == "\t" || ch == "\n" {
            if var_ || !cari.isEmpty { out.append(cari); cari = ""; var_ = false }
        } else {
            cari.append(ch); var_ = true
        }
    }
    if var_ || !cari.isEmpty { out.append(cari) }
    return out
}

func kabukBirlestir(_ l: [String]) -> String {
    l.map { $0.isEmpty || $0.contains(where: { " \t'\"".contains($0) }) ? sq($0) : $0 }.joined(separator: " ")
}

// MARK: - General

struct GenelAyarlar: View {
    @ObservedObject var ayar = TinuxAyar.ortak
    @State private var cliDurumu = ""
    @State private var beceriDurumu = ""

    var body: some View {
        Form {
            Section {
                TextField("Name", text: Binding(
                    get: { ayar.dosya.thisMac?.name ?? "" },
                    set: { v in ayar.degistir { $0.thisMac = ($0.thisMac ?? BuMacAyari()); $0.thisMac?.name = v.isEmpty ? nil : v } }),
                    prompt: Text(TinuxAyar.bilgisayarAdi))
                ColorPicker("Colour", selection: renkBagi({ ayar.dosya.thisMac?.color }, { v in
                    ayar.degistir { $0.thisMac = ($0.thisMac ?? BuMacAyari()); $0.thisMac?.color = v }
                }, varsayilan: NSColor(tinuxHex: 0x455cc7)), supportsOpacity: false)
                TextField("New sessions start in", text: Binding(
                    get: { ayar.dosya.thisMac?.newSessionDir ?? "" },
                    set: { v in ayar.degistir { $0.thisMac = ($0.thisMac ?? BuMacAyari()); $0.thisMac?.newSessionDir = v.isEmpty ? nil : v } }),
                    prompt: Text("~"))
            } header: {
                Text("This Mac")
            } footer: {
                Text("Shown in the sidebar when sessions from several machines are listed.")
            }
            Section {
                Toggle("Show the sidebar (⌥⌘O)", isOn: Binding(get: { TinuxKenar.acik }, set: { TinuxKenar.acik = $0 }))
                LabeledContent("Settings file") {
                    HStack {
                        Text(TinuxAyar.yol.path).font(.callout.monospaced()).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
                        Button("Show in Finder") {
                            if !ayar.dosyaVar { ayar.degistir { $0.version = 1 }; try? TinuxAyar.yaz(ayar.dosya) }
                            NSWorkspace.shared.activateFileViewerSelecting([TinuxAyar.yol])
                        }
                    }
                }
                Button("Open Ghostty configuration (terminal settings)") {
                    TinuxAyarlarPenceresi.ghosttyAyariGecis = true
                    TinuxAcici.ghostty?.openConfig()
                }
            } header: {
                Text("Tinux")
            } footer: {
                Text("Fonts, colours, key bindings and everything else about the terminal itself are Ghostty settings (~/.config/ghostty/config).")
            }
            Section {
                LabeledContent("Command line tool") {
                    HStack {
                        Text(cliDurumu).foregroundStyle(.secondary)
                        Button("Install…") { cliKur() }
                    }
                }
                LabeledContent("Agent skill") {
                    HStack {
                        Text(beceriDurumu).foregroundStyle(.secondary)
                        Button("Install…") { beceriKur() }
                    }
                }
            } header: {
                Text("Agents")
            } footer: {
                Text("`tinux browser …` lets coding agents drive the browser panel. The skill teaches agents (Claude Code, Gemini CLI, Codex) to use it and to prefer it over other terminal browsers inside Tinux; agents without skills can read `tinux browser help`.")
            }
        }
        .formStyle(.grouped)
        .onAppear { yenile() }
    }

    private var cliYolu: String { NSHomeDirectory() + "/.local/bin/" + TarayiciAd.komut }
    /// (tool, path, available, installed) from `tinux skill list --json`.
    @State private var beceriHedefleri: [(String, String, Bool, Bool)] = []

    private func yenile() {
        let fm = FileManager.default
        if let hedef = try? fm.destinationOfSymbolicLink(atPath: cliYolu), hedef == TinuxCLI.yol {
            cliDurumu = String(localized: "installed")
        } else if fm.fileExists(atPath: cliYolu) {
            cliDurumu = String(localized: "another copy at \(cliYolu)")
        } else {
            cliDurumu = String(localized: "not installed")
        }
        Task {
            let c = await TinuxCLI.yerel(["skill", "list", "--json"])
            let l = (TinuxCLI.json(c)?["tools"] as? [[String: Any]] ?? []).map {
                ($0["tool"] as? String ?? "", $0["path"] as? String ?? "", $0["available"] as? Bool ?? false,
                 $0["installed"] as? Bool ?? false)
            }
            beceriHedefleri = l
            let kurulu = l.filter(\.3).map(\.0)
            beceriDurumu = kurulu.isEmpty ? String(localized: "not installed") : String(localized: "installed for \(kurulu.joined(separator: ", "))")
        }
    }

    private func cliKur() {
        guard let kaynak = TinuxCLI.yol else { return bilgiVer(String(localized: "The CLI is missing from the app"), "") }
        guard onayla(String(localized: "Install the `\(TarayiciAd.komut)` command?"),
                     String(localized: "Creates a link \(cliYolu) → \(kaynak). Make sure ~/.local/bin is on your PATH. An existing file there is replaced."),
                     dugme: String(localized: "Install")) else { return }
        let fm = FileManager.default
        try? fm.createDirectory(atPath: (cliYolu as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? fm.removeItem(atPath: cliYolu)
        do { try fm.createSymbolicLink(atPath: cliYolu, withDestinationPath: kaynak) }
        catch { bilgiVer(String(localized: "Could not install"), error.localizedDescription) }
        yenile()
    }

    private func beceriKur() {
        let hedefler = beceriHedefleri.filter(\.2)
        guard !hedefler.isEmpty else {
            return bilgiVer(String(localized: "No agent tool found"),
                            String(localized: "Looked for ~/.claude, ~/.gemini/skills, ~/.agents/skills and ~/.codex/skills."))
        }
        guard onayla(String(localized: "Install the browser skill?"),
                     String(localized: "Writes SKILL.md for each agent tool found (an existing copy is replaced):\n\(hedefler.map { "\($0.1) (\($0.0))" }.joined(separator: "\n"))"),
                     dugme: String(localized: "Install")) else { return }
        Task {
            let c = await TinuxCLI.yerel(["skill", "install", "--yes"])
            if !c.tamam { bilgiVer(String(localized: "Could not install"), c.err) }
            yenile()
        }
    }
}

// MARK: - Browser

struct TarayiciAyarlari: View {
    @ObservedObject var ayar = TinuxAyar.ortak
    @State private var esitleme = TarayiciEsitleme.ayarOku()
    @State private var yeniAlan = ""

    var body: some View {
        Form {
            Section {
                Picker("Sync cookies with", selection: Binding(
                    get: { ayar.dosya.browser?.syncWith ?? "" },
                    set: { v in ayar.degistir { $0.browser = ($0.browser ?? TarayiciAyari()); $0.browser?.syncWith = v.isEmpty ? nil : v } })) {
                    Text("Nobody (off)").tag("")
                    ForEach(ayar.etkinMakineler) { m in Text(m.name).tag(m.id) }
                }
                Toggle("Sync is on", isOn: Binding(get: { esitleme.acik }, set: { yeni in esitlemeDegistir(yeni ? ["on"] : ["off"]) }))
                    .disabled(ayar.dosya.browser?.syncWith == nil)
            } header: {
                Text("Cookie sync")
            } footer: {
                Text("Keeps the sign-ins of this Mac's browser panel and the headless backup browser on the chosen machine in sync, over the same ssh connection. That machine needs Tinux installed and \"This machine is a backup machine\" turned on there. Values never appear in logs or command output.")
            }
            Section {
                ForEach(esitleme.disi, id: \.self) { a in
                    HStack {
                        Text(a)
                        Spacer()
                        Button { esitlemeDegistir(["include", a]) } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                    }
                }
                HStack {
                    TextField("bank.example", text: $yeniAlan).onSubmit(ekle)
                    Button("Exclude", action: ekle).disabled(yeniAlan.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } header: {
                Text("Never sync these domains")
            } footer: {
                Text("Subdomains are included. Copies synced before you excluded a domain stay on the other side.")
            }
            Section {
                Toggle("This machine is a backup machine", isOn: Binding(
                    get: { ayar.dosya.browser?.backup ?? false },
                    set: { v in ayar.degistir { $0.browser = ($0.browser ?? TarayiciAyari()); $0.browser?.backup = v ? true : nil } }))
                Stepper(value: Binding(
                    get: { ayar.dosya.browser?.backupIdleMinutes ?? 30 },
                    set: { v in ayar.degistir { $0.browser = ($0.browser ?? TarayiciAyari()); $0.browser?.backupIdleMinutes = v == 30 ? nil : v } }),
                        in: 5...720, step: 5) {
                    Text("Quit the backup after \(Int(ayar.dosya.browser?.backupIdleMinutes ?? 30)) idle minutes")
                }
            } header: {
                Text("Headless backup browser")
            } footer: {
                Text("When no Tinux window answers, `tinux browser` on this machine starts an invisible browser here (no window, no Dock icon) and stops it when idle. Agents on this machine can then use the synced sign-ins.")
            }
        }
        .formStyle(.grouped)
        .onReceive(NotificationCenter.default.publisher(for: TarayiciEsitleme.durumDegisti)) { _ in
            esitleme = TarayiciEsitleme.ayarOku()
        }
    }

    private func ekle() {
        let a = TarayiciEsitleme.alanNormal(yeniAlan)
        guard !a.isEmpty else { return }
        esitlemeDegistir(["exclude", a])
        yeniAlan = ""
    }

    /// Same path as `tinux browser sync …`: negotiated with the other end when connected.
    private func esitlemeDegistir(_ args: [String]) {
        if let e = TarayiciEsitleme.ortak {
            Task {
                _ = try? await e.komut(args)
                esitleme = TarayiciEsitleme.ayarOku()
            }
            return
        }
        var a = TarayiciEsitleme.ayarOku()
        switch args[0] {
        case "on": a.acik = true
        case "off": a.acik = false
        case "exclude": if !a.disi.contains(args[1]) { a.disi.append(args[1]) }
        default: a.disi.removeAll { $0 == args[1] }
        }
        a.zaman = Date().timeIntervalSince1970
        TarayiciEsitleme.ayarYaz(a)
        esitleme = a
    }
}

// MARK: - Appearance

struct GorunumAyarlari: View {
    @ObservedObject var ayar = TinuxAyar.ortak

    private func renk(_ yol: WritableKeyPath<GorunumAyari, String?>, _ v: UInt32) -> Binding<Color> {
        renkBagi({ ayar.dosya.appearance?[keyPath: yol] }, { yeni in
            ayar.degistir { $0.appearance = ($0.appearance ?? GorunumAyari()); $0.appearance?[keyPath: yol] = yeni }
            Durum.ortak.objectWillChange.send()
        }, varsayilan: NSColor(tinuxHex: v))
    }

    private func esik(_ yol: WritableKeyPath<HareketAyari, Double?>, _ v: Double) -> Binding<Double> {
        Binding(get: { ayar.dosya.appearance?.gesture?[keyPath: yol] ?? v },
                set: { yeni in ayar.degistir { d in
                    var g = d.appearance ?? GorunumAyari()
                    var h = g.gesture ?? HareketAyari()
                    h[keyPath: yol] = yeni
                    g.gesture = h
                    d.appearance = g
                } })
    }

    var body: some View {
        let k = TinuxHareketKurali()
        Form {
            Section {
                ColorPicker("Sidebar", selection: renk(\.sidebar, Tema.kenarHex), supportsOpacity: false)
                ColorPicker("Selection", selection: renk(\.selection, 0x273d4c), supportsOpacity: false)
                ColorPicker("Waiting for you", selection: renk(\.waiting, 0xe8a04a), supportsOpacity: false)
                ColorPicker("Working", selection: renk(\.busy, 0x67b5ed), supportsOpacity: false)
                Button("Reset colours") {
                    ayar.degistir { $0.appearance?.sidebar = nil; $0.appearance?.selection = nil; $0.appearance?.waiting = nil; $0.appearance?.busy = nil }
                    Durum.ortak.objectWillChange.send()
                }
            } header: {
                Text("Sidebar colours")
            } footer: {
                Text("Machine colours are set per machine (Machines). The sidebar's transparency follows Ghostty's background-opacity.")
            }
            Section {
                Slider(value: esik(\.edge, Double(k.kenar)), in: 0.02...0.25) { Text("Opening edge") }
                Slider(value: esik(\.fullTravel, Double(k.tamYol)), in: 0.08...0.5) { Text("Swipe distance") }
                Slider(value: esik(\.fling, Double(k.firlatma)), in: 0.3...3) { Text("Flick speed") }
                Slider(value: esik(\.horizontality, Double(k.yataylik)), in: 1...3) { Text("Horizontal strictness") }
                Button("Reset gesture") { ayar.degistir { $0.appearance?.gesture = nil } }
            } header: {
                Text("Trackpad gesture")
            } footer: {
                Text("Two fingers from the trackpad's left edge to the right open the sidebar; two fingers to the left close it. Opening edge: how close to the edge the leftmost finger must start. Swipe distance: travel needed to fully open.")
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Updates

struct GuncellemeAyarlari: View {
    @ObservedObject var ayar = TinuxAyar.ortak
    @ObservedObject var tinux = TinuxSurumTakip.ortak
    @ObservedObject var ghostty = GhosttyTakip.ortak

    var body: some View {
        Form {
            Section {
                LabeledContent("Installed", value: tinux.surum)
                LabeledContent("Latest release") {
                    if tinux.denetleniyor { ProgressView().controlSize(.small) }
                    else { Text(tinux.enSon ?? String(localized: "unknown")) }
                }
                if let t = tinux.sonDenetim {
                    LabeledContent("Last checked", value: t.formatted(date: .abbreviated, time: .shortened))
                }
                Toggle("Tell me about new Tinux releases", isOn: Binding(
                    get: { ayar.dosya.updates?.tinux ?? true },
                    set: { v in ayar.degistir { $0.updates = ($0.updates ?? GuncellemeAyari()); $0.updates?.tinux = v ? nil : false } }))
                HStack {
                    Button("Check now") { Task { await tinux.getir() } }
                    if tinux.yeniVar { Button("Open Release Page") { tinux.sayfayiAc() } }
                }
            } header: {
                Text("Tinux")
            } footer: {
                Text("Asks GitHub (github.com/\(TinuxAd.depo)) once a day, without cookies or any information about you. Tinux never downloads or installs anything by itself.")
            }
            Section {
                LabeledContent("Based on", value: "Ghostty " + (ghostty.taban ?? "?"))
                LabeledContent("Latest Ghostty", value: ghostty.enSon ?? String(localized: "unknown"))
                Toggle("Tell me about new Ghostty releases", isOn: Binding(
                    get: { ayar.dosya.updates?.ghostty ?? true },
                    set: { v in ayar.degistir { $0.updates = ($0.updates ?? GuncellemeAyari()); $0.updates?.ghostty = v ? nil : false } }))
            } header: {
                Text("Ghostty")
            } footer: {
                Text("Tinux is a fork of Ghostty. A new Ghostty release reaches you with a new Tinux release.")
            }
        }
        .formStyle(.grouped)
    }
}
