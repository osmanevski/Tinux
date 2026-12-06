// Tinux iOS: ekran görüntüsü kipi (`-demo` başlatma argümanı, DEBUG ve Release). Uydurma makineler,
// oturumlar ve alt ajanlar; ağ yok, hiçbir şey kaydedilmez. Terminal ekranı hazır bir görüntü çizer.
import Foundation

enum Demo {
    /// Ekran görüntüsü kipinin ek argümanları (yalnız `-demo` ile): `-demoAc <oturum>`, `-demoKip okuma|terminal`,
    /// `-demoKlavye`, `-demoBekliyor`, `-demoYatay`, `-demoAyarlar <sn>`.
    static func arguman(_ ad: String) -> String? {
        let a = ProcessInfo.processInfo.arguments
        guard a.contains("-demo"), let i = a.firstIndex(of: ad) else { return nil }
        return i + 1 < a.count && !a[i + 1].hasPrefix("-") ? a[i + 1] : ""
    }
    static func var_(_ ad: String) -> Bool { arguman(ad) != nil }

    /// Okuma görünümündeki izin kutusu (Claude onay bekliyor).
    static let izinKutusu = """
    Bash command

      npm run test -- --watch=false
      Run the test suite

    Do you want to proceed?
    ❯ 1. Yes
      2. Yes, and don't ask again for npm run test commands
      3. No, and tell Claude what to do differently (esc)
    """

    static let makineler: [Makine] = [
        Makine(id: "studio", ad: "studio", kullanici: "alex", port: 22,
               adresler: ["studio.local", "100.101.102.103"], renk: "#4A5CC7",
               parmakIzleri: ["SHA256:demo"], sabitAnahtar: nil, eklenme: Date(), eski: false),
        Makine(id: "build-box", ad: "build-box", kullanici: "alex", port: 22,
               adresler: ["build-box.local", "100.88.12.40"], renk: "#3E9A7A",
               parmakIzleri: ["SHA256:demo2"], sabitAnahtar: nil, eklenme: Date(), eski: false),
    ]

    /// Örnek QR yükü (eşleştirme ekranının görüntüsü için).
    static let eslestirmeBaglantisi: String = {
        let j: [String: Any] = [
            "v": 1, "s": "K7Q2M9XD", "from": "studio",
            "m": [["id": "studio", "n": "studio", "u": "alex", "p": 22, "a": ["studio.local"], "k": ["SHA256:demo"], "c": "#4A5CC7"],
                  ["id": "build-box", "n": "build-box", "u": "alex", "p": 22, "a": ["build-box.local"], "k": ["SHA256:demo2"], "c": "#3E9A7A"]],
        ]
        let d = (try? JSONSerialization.data(withJSONObject: j)) ?? Data()
        let b = d.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        return "tinux://pair?d=" + b
    }()

    private static func oturum(_ ad: String, arac: String, durum: String, proje: String, istem: String?,
                               once: Int, ctx: Int? = nil, model: String? = nil, ekli: Int = 0,
                               ajanlar: [Ajan]? = nil) -> Oturum {
        let simdi = Int(Date().timeIntervalSince1970)
        return Oturum(kind: "tmux", id: "$" + ad, name: ad, target: ad, members: [ad], attachedMembers: nil,
                      attached: ekli, tool: arac, state: durum, model: model, ctx: ctx, project: proje,
                      cwd: "~/" + proje, title: nil, prompt: istem, activity: simdi - once, created: simdi - 7200,
                      tty: nil, pid: nil, input: simdi - once, agents: ajanlar)
    }

    static func raporlar() -> [String: Rapor] {
        let simdi = Int(Date().timeIntervalSince1970)
        let ajanlar = [
            Ajan(id: "a1", parent: nil, desc: "Check API error handling", type: "Explore", state: "running",
                 background: true, started: simdi - 140, ended: nil),
            Ajan(id: "a2", parent: nil, desc: "Write migration tests", type: "general-purpose", state: "done",
                 background: true, started: simdi - 900, ended: simdi - 420),
        ]
        let studio = [
            oturum("website", arac: "claude", durum: "waiting", proje: "website",
                   istem: "Make the pricing page responsive", once: 50, ctx: 42, model: "Opus", ekli: 1),
            oturum("api", arac: "claude", durum: "busy", proje: "api",
                   istem: "Add rate limiting to the upload endpoint", once: 20, ctx: 71, model: "Opus", ajanlar: ajanlar),
            oturum("notes", arac: "shell", durum: "idle", proje: "notes", istem: nil, once: 3600 * 5),
        ]
        let build = [
            oturum("ci", arac: "codex", durum: "busy", proje: "api", istem: "Fix the flaky integration test", once: 300),
            oturum("logs", arac: "shell", durum: "idle", proje: "infra", istem: nil, once: 3600 * 26),
        ]
        return [
            "studio": Rapor(host: "studio", now: simdi, tmux: "tmux", sessions: studio),
            "build-box": Rapor(host: "build-box", now: simdi, tmux: "tmux", sessions: build),
        ]
    }

    /// Terminal ekranının örnek içeriği (ANSI).
    static let terminal: String = {
        let e = "\u{1b}["
        var s = e + "2J" + e + "H"
        s += e + "38;5;174m✻ " + e + "0m" + e + "1mWelcome back!" + e + "0m\r\n\r\n"
        s += e + "38;5;245m> " + e + "0mMake the pricing page responsive\r\n\r\n"
        s += e + "38;5;174m●" + e + "0m I'll update the grid so the plans stack on small screens.\r\n\r\n"
        s += e + "38;5;114m● " + e + "0mUpdate(" + e + "1msrc/pages/pricing.css" + e + "0m)\r\n"
        s += e + "38;5;245m  ⎿  Updated with 6 additions and 2 removals" + e + "0m\r\n"
        s += e + "38;5;114m    12 + " + e + "0m.plans { display: grid;\r\n"
        s += e + "38;5;114m    13 + " + e + "0m  grid-template-columns: repeat(auto-fit,\r\n"
        s += e + "38;5;114m    14 + " + e + "0m    minmax(16rem, 1fr)); }\r\n\r\n"
        s += e + "38;5;114m● " + e + "0mBash(" + e + "1mnpm test -- pricing" + e + "0m)\r\n"
        s += e + "38;5;245m  ⎿  ✓ 14 passed (1.2s)" + e + "0m\r\n\r\n"
        s += e + "38;5;174m●" + e + "0m Done. The three plans now stack below 640 px and\r\n"
        s += "  the comparison table scrolls horizontally.\r\n\r\n"
        s += e + "38;5;245m╭────────────────────────────────────╮" + e + "0m\r\n"
        s += e + "38;5;245m│" + e + "0m > " + e + "7m " + e + "0m                                " + e + "38;5;245m│" + e + "0m\r\n"
        s += e + "38;5;245m╰────────────────────────────────────╯" + e + "0m\r\n"
        s += e + "38;5;245m  Opus · 42% context" + e + "0m"
        return s
    }()

    /// Okuma görünümünün örnek konuşması.
    static let sohbet: [Oge] = {
        func o(_ t: String, _ id: String, m: String? = nil, n: String? = nil, oz: String? = nil, sn: String? = nil,
               tur: String? = nil) -> Oge {
            Oge(id: id, t: t, m: m, n: n, oz: oz, ay: nil, sn: sn, hata: false, a: nil, tur: tur, g: nil, o: nil)
        }
        return [
            o("kullanici", "1", m: "Make the pricing page responsive"),
            o("metin", "2", m: "I'll update the grid so the plans **stack on small screens**."),
            o("arac", "3", n: "Read", oz: "src/pages/pricing.css", sn: "48 lines"),
            o("arac", "4", n: "Edit", oz: "src/pages/pricing.css", sn: "Updated with 6 additions and 2 removals"),
            o("ajan", "5", oz: "Check the other pages for the same grid", tur: "Explore"),
            o("arac", "6", n: "Bash", oz: "npm test -- pricing", sn: "✓ 14 passed (1.2s)"),
            o("metin", "7", m: """
            Done. The three plans now stack below 640 px:

            ```css
            .plans { display: grid;
              grid-template-columns: repeat(auto-fit, minmax(16rem, 1fr)); }
            ```

            | Width | Columns |
            |---|---|
            | < 640 px | 1 |
            | 640–1024 px | 2 |
            | > 1024 px | 3 |

            - The comparison table scrolls horizontally.
            - No other page uses this grid.
            """),
        ]
    }()
}
