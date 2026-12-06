// Tinux: demo mode for screenshots (`-demo` launch argument or TINUX_DEMO=1). Made-up machines and
// sessions; no ssh, no tmux, no network, nothing written to the settings file.
//
//   open -n /Applications/Tinux.app --args -demo
import AppKit

enum TinuxDemo {
    static let etkin: Bool = {
        let p = ProcessInfo.processInfo
        return p.arguments.contains("-demo") || p.environment["TINUX_DEMO"] == "1"
    }()

    static var ayar: TinuxAyarDosyasi {
        var d = TinuxAyarDosyasi()
        var bu = BuMacAyari()
        bu.id = "laptop"
        bu.name = "Laptop"
        bu.color = "#5B8DEF"
        bu.icon = "laptopcomputer"
        d.thisMac = bu
        var s = MakineAyari(id: "studio", name: "Studio", ssh: ["studio.local", "studio"])
        s.color = "#3FB27F"
        s.icon = "desktopcomputer"
        s.rowTint = "#101914"
        s.order = -1
        s.browserBridge = true
        var b = MakineAyari(id: "build-box", name: "Build box", ssh: ["dev@build-box"])
        b.color = "#E0A040"
        b.icon = "server.rack"
        b.sshOptions = ["-p", "2222"]
        d.machines = [s, b]
        var t = TarayiciAyari()
        t.syncWith = "studio"
        d.browser = t
        return d
    }

    /// One machine's made-up session list (oturum --json shape).
    static func rapor(_ id: String) -> Rapor? {
        let simdi = Int(Date().timeIntervalSince1970)
        func o(_ ad: String, _ arac: String, _ durum: String, _ proje: String, _ istem: String?, yas: Int,
               ctx: Int? = nil, ajanlar: [[String: Any]]? = nil) -> [String: Any] {
            var x: [String: Any] = [
                "kind": "tmux", "id": "$" + ad, "name": ad, "target": ad, "members": [ad], "attached": 0,
                "tool": arac, "state": durum, "project": proje, "cwd": "/home/demo/" + proje,
                "activity": simdi - yas, "created": simdi - yas - 3600,
            ]
            if let istem { x["prompt"] = istem; x["title"] = istem }
            if let ctx { x["ctx"] = ctx; x["model"] = "opus" }
            if let ajanlar { x["agents"] = ajanlar }
            return x
        }
        let oturumlar: [[String: Any]]
        switch id {
        case "studio":
            oturumlar = [
                o("api", "claude", "busy", "api", "Add rate limiting to the upload endpoint", yas: 40, ctx: 38, ajanlar: [
                    ["id": "a1", "desc": "Find every caller of upload()", "type": "Explore", "state": "running", "started": simdi - 90],
                    ["id": "a2", "desc": "Write tests for the limiter", "type": "general-purpose", "state": "done",
                     "started": simdi - 600, "ended": simdi - 300],
                ]),
                o("website", "claude", "waiting", "website", "Redesign the pricing page", yas: 300, ctx: 61),
                o("db", "shell", "idle", "infra", nil, yas: 7200),
            ]
        case "build-box":
            oturumlar = [
                o("ci", "codex", "busy", "pipeline", "Speed up the release build", yas: 20, ctx: 22),
                o("logs", "tail", "running", "pipeline", nil, yas: 5),
            ]
        default:
            oturumlar = [
                o("notes", "shell", "idle", "notes", nil, yas: 900),
                o("app", "claude", "idle", "mobile-app", "Fix the dark mode colours", yas: 5400, ctx: 12),
            ]
        }
        let j: [String: Any] = ["host": id, "now": simdi, "tmux": "/usr/bin/tmux", "sessions": oturumlar]
        guard let v = try? JSONSerialization.data(withJSONObject: j) else { return nil }
        return try? JSONDecoder().decode(Rapor.self, from: v)
    }

    /// Command line for a demo pane: prints a made-up screen and waits.
    static func ekranSatiri(_ hedef: String) -> String {
        let yol = (NSTemporaryDirectory() as NSString).appendingPathComponent("tinux-demo-\(hedef).txt")
        let metin = """
        \u{1B}[2m~/projects/\(hedef)\u{1B}[0m
        \u{1B}[1m> Add rate limiting to the upload endpoint\u{1B}[0m

        \u{1B}[36m●\u{1B}[0m I'll add a token bucket per API key in middleware/limit.ts and
          wire it into the upload route.

        \u{1B}[32m✓\u{1B}[0m Read src/routes/upload.ts
        \u{1B}[32m✓\u{1B}[0m Edit src/middleware/limit.ts (+48 −0)
        \u{1B}[33m…\u{1B}[0m Running tests (2 agents working)

        """
        try? metin.write(toFile: yol, atomically: true, encoding: .utf8)
        return "/bin/cat \(sq(yol)); exec /bin/sleep 86400"
    }

    /// Pairing QR data without asking any machine.
    static func eslestirmeMakinesi(_ id: String, _ ad: String, _ renk: String?) -> EslestirmeMakinesi {
        EslestirmeMakinesi(id: id, n: ad, u: "demo", p: 22, a: ["\(id).local", "192.168.1.20", "100.101.102.103"],
                           k: ["SHA256:Zm9yIGRlbW8gb25seSwgbm90IGEgcmVhbCBob3N0IGtleQ"], c: renk)
    }
}
