// Tinux tarayıcısı: soketten gelen komutlar (adlar Vercel agent-browser ile uyumlu).
//
// İstek:  {"v":1, "cmd":"click", "args":["@e3"], "opts":{"snapshot-after":true}, "caller":{…}, "tab":"t2"}
// Yanıt:  {"ok":true, "text":"…", "data":…, "warning":"…"}   ya da   {"ok":false, "error":"…"}
// Ekran görüntüsü baytları yanıtta (base64) döner; dosyayı CLI çağıranın makinesine yazar.
// Arayüz tarayıcıdan öteye geçmez: dosya sistemi ya da kabuk komutu yok.
import AppKit
import WebKit

@MainActor
enum TarayiciKomut {
    static let dunya = WKContentWorld.world(name: "tinux")

    /// Panellerin evi: Tinux penceresi ya da başsız yedek (TarayiciBassiz.swift).
    static var ev: TarayiciEv = TarayiciYonetici.ortak
    /// Son isteğin zamanı (başsız yedek boşta kalınca kapanır).
    static var sonIstek = Date()

    /// Sayfayı değiştiren komutlar (`--snapshot-after` bunlarda geçerli).
    static let degistiren: Set<String> = ["open", "navigate", "goto", "back", "forward", "reload", "click", "dblclick",
                                          "hover", "focus", "fill", "type", "press", "key", "select", "check",
                                          "uncheck", "scroll", "find"]

    struct Hata: Error { let m: String; init(_ m: String) { self.m = m } }

    static func isle(_ istek: [String: Any], _ kaynak: TarayiciKaynak) async -> [String: Any] {
        sonIstek = Date()
        let cmd = (istek["cmd"] as? String ?? "").lowercased()
        let args = (istek["args"] as? [Any] ?? []).map { "\($0)" }
        let opts = istek["opts"] as? [String: Any] ?? [:]
        let caller = istek["caller"] as? [String: Any] ?? [:]
        let tab = istek["tab"] as? String
        var uyarilar: [String] = []
        if let v = istek["v"] as? Int, v != TarayiciAd.protokol {
            uyarilar.append(String(localized: "CLI protocol \(v), \(Marka.ad) protocol \(TarayiciAd.protokol): update the CLI"))
        }
        do {
            var r = try await calistir(cmd, args, opts, caller, kaynak, tab, &uyarilar)
            if let w = r["warning"] as? String { uyarilar.append(w) }
            if !uyarilar.isEmpty { r["warning"] = uyarilar.joined(separator: "\n") }
            r["ok"] = true
            return r
        } catch let h as Hata {
            var r: [String: Any] = ["ok": false, "error": h.m]
            if !uyarilar.isEmpty { r["warning"] = uyarilar.joined(separator: "\n") }
            return r
        } catch {
            return ["ok": false, "error": "\(error)"]
        }
    }

    // MARK: yardımcılar

    private static func ops(_ o: [String: Any], _ k: String) -> String? {
        if let s = o[k] as? String { return s }
        if let n = o[k] as? NSNumber, !(o[k] is Bool) { return n.stringValue }
        return nil
    }

    private static func bayrak(_ o: [String: Any], _ k: String) -> Bool {
        if let b = o[k] as? Bool { return b }
        if let s = o[k] as? String { return s != "false" && s != "0" }
        return false
    }

    private static func zamanAsimi(_ o: [String: Any], _ v: Double) -> Double {
        if let s = ops(o, "timeout-ms") ?? ops(o, "timeout"), let d = Double(s) { return d / 1000 }
        return v
    }

    /// Tinux dünyasındaki kütüphaneyi çağır.
    static func js(_ p: TarayiciSekme, _ ad: String, _ a: [String: Any]) async throws -> Any? {
        guard let w = p.web else { throw Hata(String(localized: "no page")) }
        let r: Any?
        do {
            r = try await w.callAsyncJavaScript(TarayiciJS.cagri(), arguments: ["ad": ad, "a": a],
                                                in: nil, contentWorld: dunya)
        } catch {
            let neden = "\((error as NSError).userInfo["WKJavaScriptExceptionMessage"] ?? error.localizedDescription)"
            throw Hata(String(localized: "could not run on the page: \(neden)"))
        }
        guard let d = r as? [String: Any] else { throw Hata(String(localized: "unexpected response from the page")) }
        if (d["ok"] as? Bool) == true { return d["sonuc"] is NSNull ? nil : d["sonuc"] }
        throw Hata(d["hata"] as? String ?? String(localized: "error on the page"))
    }

    private static func uyku(_ s: Double) async { try? await Task.sleep(nanoseconds: UInt64(max(0, s) * 1e9)) }

    /// Değiştiren bir komuttan sonra sayfanın oturmasını bekle: gezinme başladıysa bitmesini
    /// (en çok `tavan` sn), başlamadıysa kısa bir an.
    private static func otur(_ p: TarayiciSekme, tavan: Double = 10) async {
        await uyku(0.15)
        let son = Date().addingTimeInterval(tavan)
        while p.web?.isLoading == true && Date() < son { await uyku(0.1) }
    }

    /// Gezinmenin bitmesini bekle (didFinish ya da hata).
    private static func yuklemeyiBekle(_ p: TarayiciSekme, _ no0: Int, _ sure: Double) async throws {
        let son = Date().addingTimeInterval(sure)
        while p.yuklemeNo == no0 && Date() < son { await uyku(0.05) }
        if p.yuklemeNo == no0 { throw Hata(String(localized: "page did not load within \(Int(sure)) s (still loading; wait for it with `wait --load load`)")) }
        if let h = p.sonYuklemeHatasi { throw Hata(String(localized: "failed to load: \(h)")) }
    }

    private static func sayfaSatiri(_ p: TarayiciSekme) -> String {
        let t = p.web?.title ?? ""
        let u = p.web?.url?.absoluteString ?? "about:blank"
        return t.isEmpty ? u : "\(t)\n\(u)"
    }

    /// Uzak oturumdan gelen localhost adresi: tarayıcı bu makinede, sunucu çağıranın makinesinde.
    private static func localhostUyarisi(_ u: URL, _ kaynak: TarayiciKaynak) -> String? {
        guard !kaynak.yerel, let h = u.host?.lowercased() else { return nil }
        let yerelAd = h == "localhost" || h.hasSuffix(".localhost") || h == "127.0.0.1" || h.hasPrefix("127.")
            || h == "::1" || h == "[::1]" || h == "0.0.0.0"
        guard yerelAd else { return nil }
        let port = u.port.map { ":\($0)" } ?? ""
        let p = u.port ?? 80
        return String(localized: "\(h)\(port) goes to the browser's machine (\(Makine.buMakine.rawValue)), not to the calling machine (\(kaynak.makine.gorunenAd)). For a server on \(kaynak.makine.gorunenAd): use that machine's network name, or run `ssh -L \(p):localhost:\(p) <\(kaynak.makine.gorunenAd)>` on this Mac.")
    }

    // MARK: komutlar

    private static func calistir(_ cmd: String, _ args: [String], _ o: [String: Any], _ caller: [String: Any],
                                 _ kaynak: TarayiciKaynak, _ tab: String?, _ uyarilar: inout [String]) async throws -> [String: Any] {
        let y = ev

        // Paneli gerektirmeyenler.
        switch cmd {
        case "merhaba", "hello":
            return y.merhaba(caller, kaynak)
        case "sync":
            // Çerez eşitleme: durum ve ayar. Çerez DEĞERİ hiçbir yanıtta yok (yalnız alan adı ve sayı).
            guard let e = TarayiciEsitleme.ortak else {
                throw Hata(String(localized: "this \(Marka.ad) does not sync cookies (sync runs between a \(Marka.ad) window and the headless backup browser on the machine set in Settings → Browser)"))
            }
            return try await e.komut(args)
        case "tab", "tabs":
            return try await sekme(args, o, caller, kaynak, tab, &uyarilar)
        default: break
        }

        let acan = ["open", "navigate", "goto"].contains(cmd)
        let h = y.hedef(caller, kaynak, tab: tab, olustur: acan)
        if let n = h.not { uyarilar.append(n) }
        guard let p = h.sekme else { throw Hata(h.not ?? String(localized: "no browser")) }
        p.sonKullanim = Date()
        // Panel gizliyse gösterilir; sekme arka plandaysa öyle kalır (ajan başka sekmeyi sürerken
        // kullanıcının baktığı sayfa değişmez).
        if !["close", "quit", "exit", "console", "errors", "url", "title"].contains(cmd), !p.acik {
            p.panel?.goster(odakla: false)
        }

        var r: [String: Any]
        switch cmd {
        case "open", "navigate", "goto":
            guard let a = args.first else {
                // agent-browser: argümansız open tarayıcıyı açar.
                r = ["text": sayfaSatiri(p)]
                break
            }
            guard let u = TarayiciPanel.adresCoz(a) else { throw Hata(String(localized: "invalid address: \(a)")) }
            if let w = localhostUyarisi(u, kaynak) { uyarilar.append(w) }
            let no0 = p.yuklemeNo
            p.yukle(u)
            try await yuklemeyiBekle(p, no0, zamanAsimi(o, 30))
            r = ["text": sayfaSatiri(p), "data": ["url": p.web?.url?.absoluteString ?? "", "title": p.web?.title ?? ""]]

        case "back", "forward", "reload":
            guard let w = p.web else { throw Hata(String(localized: "no page")) }
            let no0 = p.yuklemeNo
            if cmd == "back" { guard w.canGoBack else { throw Hata(String(localized: "no previous page to go back to")) }; w.goBack() }
            if cmd == "forward" { guard w.canGoForward else { throw Hata(String(localized: "no next page to go forward to")) }; w.goForward() }
            if cmd == "reload" { w.reload() }
            // Geçmişten (bfcache) dönüşte didFinish gelmeyebilir: kısa bekle, yükleniyorsa sonuna kadar.
            await uyku(0.2)
            if w.isLoading { try? await yuklemeyiBekle(p, no0, zamanAsimi(o, 30)) }
            r = ["text": sayfaSatiri(p)]

        case "url":
            r = ["text": p.web?.url?.absoluteString ?? "about:blank"]
        case "title":
            r = ["text": p.web?.title ?? ""]

        case "snapshot":
            let s = try await snapshot(p, o)
            r = ["text": s.text, "data": s.data]

        case "click", "dblclick", "hover", "focus", "check", "uncheck":
            guard let sec = args.first ?? ops(o, "selector") else { throw Hata(String(localized: "\(cmd) <selector|@ref>")) }
            let t = try await js(p, cmd, ["secici": sec])
            r = ["text": "\(t ?? "")"]

        case "fill", "type":
            var a = args
            if a.count == 1, cmd == "type" { a.insert("", at: 0) }   // type <metin>: odaklı öğeye
            guard a.count >= 2 else { throw Hata(String(localized: "\(cmd) <selector|@ref> <text>")) }
            var d: [String: Any] = ["metin": a[1...].joined(separator: " ")]
            if !a[0].isEmpty { d["secici"] = a[0] }
            let t = try await js(p, cmd, d)
            r = ["text": "\(t ?? "")"]

        case "press", "key":
            guard let k = args.last else { throw Hata(String(localized: "press <key> (Enter, Tab, Control+a …)")) }
            var d: [String: Any] = ["tus": k]
            if args.count >= 2 { d["secici"] = args[0] } else if let s = ops(o, "selector") { d["secici"] = s }
            let t = try await js(p, "press", d)
            r = ["text": "\(t ?? "")"]

        case "select":
            guard args.count >= 2 else { throw Hata(String(localized: "select <selector|@ref> <value…> [--by value|label]")) }
            let t = try await js(p, "select", ["secici": args[0], "degerler": Array(args[1...]), "by": ops(o, "by") ?? "any"])
            r = ["text": "\(t ?? "")"]

        case "scroll":
            let yon = (args.first ?? "down").lowercased()
            var d: [String: Any] = ["yon": yon]
            if args.count > 1, let px = Double(args[1]) { d["px"] = px }
            if let s = ops(o, "selector") { d["secici"] = s }
            let t = try await js(p, "scroll", d) as? [String: Any] ?? [:]
            let dx = "\(t["dx"] ?? 0)", dy = "\(t["dy"] ?? 0)"
            r = ["text": String(localized: "scrolled: dx=\(dx) dy=\(dy)"), "data": t]

        case "wait":
            r = try await bekle(p, args, o)

        case "get":
            r = try await get(p, args)

        case "is":
            guard args.count >= 2 else { throw Hata(String(localized: "is <visible|hidden|enabled|disabled|checked|editable> <selector>")) }
            let t = try await js(p, "is", ["ne": args[0], "secici": args[1]])
            let b = (t as? Bool) ?? false
            r = ["text": b ? "true" : "false", "data": b]

        case "find":
            r = try await bul(p, args, o)

        case "eval":
            guard !args.isEmpty else { throw Hata("eval <js>") }
            r = try await degerlendir(p, args.joined(separator: " "))

        case "screenshot":
            r = try await ekranGoruntusu(p, o)

        case "console":
            if bayrak(o, "clear") { p.konsol.removeAll(); r = ["text": String(localized: "console cleared")]; break }
            let l = p.konsol.suffix(Int(ops(o, "limit") ?? "") ?? 200)
            r = ["text": l.isEmpty ? String(localized: "(console empty)") : l.map { "[\($0.duzey)] \($0.metin)" }.joined(separator: "\n"),
                 "data": l.map { ["level": $0.duzey, "text": $0.metin, "time": $0.zaman.timeIntervalSince1970] }]

        case "errors":
            if bayrak(o, "clear") { p.hatalar.removeAll(); r = ["text": String(localized: "error log cleared")]; break }
            let l = p.hatalar.suffix(200)
            r = ["text": l.isEmpty ? String(localized: "(no errors)") : l.map(\.metin).joined(separator: "\n"),
                 "data": l.map { ["text": $0.metin, "time": $0.zaman.timeIntervalSince1970] }]

        case "close", "quit", "exit":
            y.gizle(p)
            r = ["text": String(localized: "\(p.ad) closed (page and sign-ins are kept; `open` shows it again)")]

        case "zoom":
            guard let w = p.web else { throw Hata(String(localized: "no page")) }
            if let a = args.first, let v = Double(a.replacingOccurrences(of: "%", with: "")) {
                w.pageZoom = v > 5 ? v / 100 : v
                p.panel?.guncelle()
            }
            r = ["text": "\(Int((w.pageZoom * 100).rounded()))%"]

        default:
            throw Hata(String(localized: "unknown command: \(cmd) (`\(TarayiciAd.komut) browser help`)"))
        }

        if degistiren.contains(cmd), bayrak(o, "snapshot-after") {
            await otur(p)
            let s = try await snapshot(p, o.merging(["interactive": o["interactive"] ?? true]) { a, _ in a })
            r["text"] = ((r["text"] as? String).map { $0 + "\n\n" } ?? "") + s.text
            r["snapshot"] = s.text
        } else if degistiren.contains(cmd) && !["open", "navigate", "goto", "back", "forward", "reload"].contains(cmd) {
            await otur(p, tavan: 3)
        }
        r["browser"] = p.ad
        // CLI geçişte "önceki sayfa"yı söyleyebilsin diye (yalnız bildirilir, kendiliğinden açılmaz).
        r["page"] = p.web?.url?.absoluteString ?? NSNull()
        return r
    }

    private static func snapshot(_ p: TarayiciSekme, _ o: [String: Any]) async throws -> (text: String, data: [String: Any]) {
        var a: [String: Any] = ["etkilesimli": bayrak(o, "interactive"), "sikistir": bayrak(o, "compact")]
        if let d = ops(o, "depth"), let n = Int(d) { a["derinlik"] = n }
        if let s = ops(o, "selector") { a["secici"] = s }
        let t = try await js(p, "snapshot", a) as? [String: Any] ?? [:]
        var m = t["metin"] as? String ?? ""
        let tavan = 60_000
        if m.count > tavan {
            m = String(m.prefix(tavan)) + "\n… " + String(localized: "(truncated: narrow it with --interactive, --compact, --depth or --selector)")
        }
        let bas = "# \(p.web?.title ?? "") · \(p.web?.url?.absoluteString ?? "about:blank")"
        let govde = m.isEmpty ? String(localized: "(no visible elements on the page)") : m
        return (bas + "\n" + govde, ["title": p.web?.title ?? "", "url": p.web?.url?.absoluteString ?? "",
                                     "snapshot": m, "refs": t["refSayisi"] ?? 0])
    }

    private static func bekle(_ p: TarayiciSekme, _ args: [String], _ o: [String: Any]) async throws -> [String: Any] {
        let sure = zamanAsimi(o, 10)
        let bas = Date()
        let son = bas.addingTimeInterval(sure)
        func gecen() -> String { String(localized: "\(Date().timeIntervalSince(bas), format: .number.precision(.fractionLength(1))) s") }

        if let a = args.first, let ms = Double(a), ops(o, "selector") == nil {
            await uyku(ms / 1000)
            return ["text": String(localized: "waited \(Int(ms)) ms")]
        }
        // Koşul seçimi.
        let secici = ops(o, "selector") ?? args.first
        let metin = ops(o, "text")
        let urlDesen = ops(o, "url")
        let yukleme = ops(o, "load-state") ?? ops(o, "load")
        let fn = ops(o, "fn")
        guard secici != nil || metin != nil || urlDesen != nil || yukleme != nil || fn != nil else {
            throw Hata(String(localized: "wait <ms> | <selector> [--state visible|hidden|attached|detached] | --text <t> | --url <pattern> | --load-state load|domcontentloaded|networkidle | --fn <js>  [--timeout-ms N]"))
        }
        while true {
            var tamam = true
            if let s = secici {
                let v = try? await js(p, "kosul", ["tip": "secici", "secici": s, "durum": ops(o, "state") ?? "visible"])
                tamam = (v as? Bool) ?? false
            }
            if tamam, let t = metin {
                tamam = (try? await js(p, "kosul", ["tip": "metin", "metin": t])) as? Bool ?? false
            }
            if tamam, let d = urlDesen {
                tamam = globEslesir(d, p.web?.url?.absoluteString ?? "")
            }
            if tamam, let l = yukleme?.lowercased() {
                let hazir = (try? await js(p, "kosul", ["tip": "hazir"])) as? String ?? "loading"
                let yukleniyor = p.web?.isLoading ?? true
                switch l {
                case "domcontentloaded": tamam = hazir != "loading"
                case "load": tamam = hazir == "complete" && !yukleniyor
                case "networkidle": tamam = hazir == "complete" && !yukleniyor && p.agSuren == 0 && Date().timeIntervalSince(p.agSonDegisim) >= 0.5
                default: throw Hata("--load-state: load|domcontentloaded|networkidle")
                }
            }
            if tamam, let f = fn {
                tamam = try await sayfaKosulu(p, f)
            }
            if tamam { return ["text": String(localized: "done (\(gecen()))")] }
            if Date() >= son {
                var ne: [String] = []
                if let s = secici { let d = ops(o, "state") ?? "visible"; ne.append(String(localized: "selector \(s) (\(d))")) }
                if let t = metin { ne.append(String(localized: "text \"\(t)\"")) }
                if let d = urlDesen { let su = p.web?.url?.absoluteString ?? "-"; ne.append(String(localized: "url \(d) (now \(su))")) }
                if let l = yukleme { ne.append(String(localized: "load state \(l)")) }
                if fn != nil { ne.append(String(localized: "--fn condition")) }
                throw Hata(String(localized: "timed out (\(Int(sure * 1000)) ms): \(ne.joined(separator: ", "))"))
            }
            await uyku(0.1)
        }
    }

    private static func globEslesir(_ d: String, _ s: String) -> Bool {
        if !d.contains("*") { return s.contains(d) }
        var re = "^"
        var i = d.startIndex
        while i < d.endIndex {
            let c = d[i]
            if c == "*" {
                let j = d.index(after: i)
                if j < d.endIndex && d[j] == "*" { re += ".*"; i = d.index(after: j); continue }
                re += "[^/]*"
            } else {
                re += NSRegularExpression.escapedPattern(for: String(c))
            }
            i = d.index(after: i)
        }
        re += "$"
        return s.range(of: re, options: .regularExpression) != nil || s.range(of: String(re.dropFirst().dropLast()), options: .regularExpression) != nil
    }

    private static func sayfaKosulu(_ p: TarayiciSekme, _ f: String) async throws -> Bool {
        guard let w = p.web else { return false }
        // eval() yok: CSP'si unsafe-eval'e izin vermeyen sitelerde çalışmıyordu. İfade gövdeye
        // doğrudan yazılır; callAsyncJavaScript tarayıcının kendisinden gelir, CSP'ye takılmaz.
        let r = try? await w.callAsyncJavaScript("try { return !!(await (\n\(f)\n)); } catch (e) { return false; }",
                                                 arguments: [:], in: nil, contentWorld: .page)
        return (r as? Bool) ?? false
    }

    private static func get(_ p: TarayiciSekme, _ args: [String]) async throws -> [String: Any] {
        guard let ne = args.first?.lowercased() else { throw Hata(String(localized: "get title|url|text|html|value|attr|count|box|styles [selector]")) }
        switch ne {
        case "title": return ["text": p.web?.title ?? "", "data": p.web?.title ?? ""]
        case "url": return ["text": p.web?.url?.absoluteString ?? "", "data": p.web?.url?.absoluteString ?? ""]
        default:
            var a: [String: Any] = ["ne": ne]
            if args.count > 1 { a["secici"] = args[1] }
            if args.count > 2 { a["ozellik"] = args[2] }
            if ["value", "attr", "count", "box", "styles"].contains(ne), a["secici"] == nil { throw Hata(String(localized: "get \(ne) <selector>")) }
            let t = try await js(p, "get", a)
            if let s = t as? String { return ["text": s, "data": s] }
            if let t, JSONSerialization.isValidJSONObject(t), let d = try? JSONSerialization.data(withJSONObject: t, options: [.sortedKeys]) {
                return ["text": String(decoding: d, as: UTF8.self), "data": t]
            }
            return ["text": t.map { "\($0)" } ?? "null", "data": t ?? NSNull()]
        }
    }

    private static func bul(_ p: TarayiciSekme, _ args: [String], _ o: [String: Any]) async throws -> [String: Any] {
        guard args.count >= 2 else { throw Hata(String(localized: "find role|text|label|placeholder|alt|title|testid|first|last <value> [action] [value]  ·  find nth <n> <selector> [action]")) }
        var a: [String: Any] = ["tur": args[0].lowercased(), "tam": bayrak(o, "exact")]
        var kalan: ArraySlice<String>
        if args[0].lowercased() == "nth" {
            guard args.count >= 3 else { throw Hata(String(localized: "find nth <n> <selector> [action]")) }
            a["n"] = args[1]; a["deger"] = args[2]; kalan = args[3...]
        } else {
            a["deger"] = args[1]; kalan = args[2...]
        }
        if let n = ops(o, "name") { a["ad"] = n }
        let t = try await js(p, "find", a) as? [String: Any] ?? [:]
        let ref = t["ref"] as? String ?? ""
        let tanim = t["tanim"] as? String ?? ""
        let adet = t["adet"] as? Int ?? 1
        guard let eylem = kalan.first?.lowercased() else {
            return ["text": "@\(ref) \(tanim)" + (adet > 1 ? " " + String(localized: "(first of \(adet) matches)") : ""), "data": t]
        }
        let deger = kalan.dropFirst().joined(separator: " ")
        let sonuc: Any?
        switch eylem {
        case "click", "dblclick", "hover", "focus", "check", "uncheck":
            sonuc = try await js(p, eylem, ["secici": "@" + ref])
        case "fill", "type":
            sonuc = try await js(p, eylem, ["secici": "@" + ref, "metin": deger])
        case "select":
            sonuc = try await js(p, "select", ["secici": "@" + ref, "degerler": [deger], "by": "any"])
        case "text":
            sonuc = try await js(p, "get", ["ne": "text", "secici": "@" + ref])
        default:
            throw Hata(String(localized: "find action: click|dblclick|hover|focus|check|uncheck|fill|type|select|text"))
        }
        return ["text": "\(sonuc ?? "") (@\(ref))", "data": ["ref": ref, "result": sonuc ?? NSNull()]]
    }

    /// Betik yolundan (evaluateJavaScript) dönen değer: metin, JSON ya da düz gösterim.
    private static func yerelDeger(_ v: Any?) -> [String: Any] {
        guard let v, !(v is NSNull) else { return ["text": "undefined", "data": NSNull()] }
        if let s = v as? String { return ["text": s, "data": s] }
        if JSONSerialization.isValidJSONObject(v), let j = try? JSONSerialization.data(withJSONObject: v),
           let s = String(data: j, encoding: .utf8) { return ["text": s, "data": v] }
        if let n = v as? NSNumber { return ["text": n.stringValue, "data": n] }
        return ["text": "\(v)", "data": "\(v)"]
    }

    /// `eval`: sayfanın kendi dünyasında, sayfanın yetkisiyle (bilinen ve istenen yetki).
    private static func degerlendir(_ p: TarayiciSekme, _ kod: String) async throws -> [String: Any] {
        guard let w = p.web else { throw Hata(String(localized: "no page")) }
        // eval() kullanılmaz (sitenin CSP'si unsafe-eval'i yasaklıyorsa çalışmıyordu). Kod önce
        // ifade olarak gövdeye yazılır; sözdizimi uymazsa (deyimler) betik olarak değerlendirilir
        // ve son deyimin değeri döner. İkisi de tarayıcıdan enjekte edilir, CSP'ye takılmaz.
        let sona = """
        if (r === undefined) return {tur: 'undefined'};
        if (typeof r === 'string') return {tur: 'string', v: r};
        try { const s = JSON.stringify(r); if (s !== undefined) return {tur: 'json', v: s}; } catch (e) {}
        return {tur: 'string', v: String(r)};
        """
        func mesaj(_ e: Error) -> String {
            let n = e as NSError
            return (n.userInfo["WKJavaScriptExceptionMessage"] as? String) ?? n.localizedDescription
        }
        let r: Any?
        do {
            let ifade = "let r;\ntry { r = await (\n\(kod)\n); } catch (e) { return {hata: String(e && e.message || e)}; }\n" + sona
            r = try await w.callAsyncJavaScript(ifade, arguments: [:], in: nil, contentWorld: .page)
        } catch {
            // İfade değil (ör. `const a = 1; a + 1`): betik olarak, son değeriyle.
            do {
                let deger = try await w.evaluateJavaScript(kod, in: nil, contentWorld: .page)
                return yerelDeger(deger)
            } catch let e as NSError where e.domain == WKError.errorDomain
                        && e.code == WKError.javaScriptResultTypeIsUnsupported.rawValue {
                return ["text": "undefined", "data": NSNull()]
            } catch {
                throw Hata("eval: \(mesaj(error))")
            }
        }
        let d = r as? [String: Any] ?? [:]
        if let h = d["hata"] as? String { throw Hata("eval: \(h)") }
        switch d["tur"] as? String {
        case "undefined": return ["text": "undefined", "data": NSNull()]
        case "json":
            let s = d["v"] as? String ?? "null"
            let v = (try? JSONSerialization.jsonObject(with: Data(s.utf8), options: [.fragmentsAllowed])) ?? s
            return ["text": s, "data": v]
        default:
            let s = d["v"] as? String ?? ""
            return ["text": s, "data": s]
        }
    }

    private static func ekranGoruntusu(_ p: TarayiciSekme, _ o: [String: Any]) async throws -> [String: Any] {
        guard let w = p.web else { throw Hata(String(localized: "no page")) }
        p.konteyner?.layoutSubtreeIfNeeded()
        if p.bassiz { p.panel?.layoutSubtreeIfNeeded() }
        guard w.bounds.width > 1, w.bounds.height > 1 else { throw Hata(String(localized: "browser is not visible (width 0)")) }
        let c = WKSnapshotConfiguration()
        c.afterScreenUpdates = true
        let img: NSImage
        do { img = try await p.gorunurken { try await w.takeSnapshot(configuration: c) } } catch {
            throw Hata(String(localized: "could not take a screenshot: \(error.localizedDescription)"))
        }
        guard let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else {
            throw Hata(String(localized: "could not encode PNG"))
        }
        var r: [String: Any] = ["png": png.base64EncodedString(), "data": ["width": cg.width, "height": cg.height],
                                "text": "\(cg.width)×\(cg.height) PNG"]
        if bayrak(o, "full") { r["warning"] = String(localized: "--full is not supported: visible area only") }
        return r
    }

    // MARK: tab

    /// Çağıranın seçimini kaydet: kendi panelindeki sekme etkin yapılır (etkin sekmeyi izler), başka
    /// paneldeki sekme ayrıca hatırlanır.
    private static func secimiKaydet(_ y: TarayiciEv, _ s: TarayiciSekme, _ caller: [String: Any], _ kaynak: TarayiciKaynak) {
        let anahtar = TarayiciYonetici.cagiranAnahtari(caller, kaynak)
        let kendi = y.cagiranPaneli(caller, kaynak)
        if let kendi, s.panel === kendi { y.secim[anahtar] = nil } else { y.secim[anahtar] = s.no }
        s.sonKullanim = Date()
    }

    private static func sekme(_ args: [String], _ o: [String: Any], _ caller: [String: Any], _ kaynak: TarayiciKaynak,
                              _ tab: String?, _ uyarilar: inout [String]) async throws -> [String: Any] {
        let y = ev
        let alt = args.first?.lowercased() ?? "list"
        switch alt {
        case "list", "ls":
            let secili = y.hedef(caller, kaynak, tab: tab, olustur: false).sekme
            let l = y.tumu
            if l.isEmpty { return ["text": String(localized: "(no browser tabs)"), "data": [] as [Any]] }
            func durum(_ s: TarayiciSekme) -> String {
                !s.acik ? String(localized: "hidden") : (s.etkin ? String(localized: "shown") : String(localized: "background"))
            }
            let satir = l.map { s -> String in
                let et = s.etiket.map { " [\($0)]" } ?? ""
                return "\(s === secili ? "*" : " ") \(s.ad)\(et)  \(durum(s))  \(s.web?.title ?? "")  \(s.web?.url?.absoluteString ?? "about:blank")  (\(y.yerTanimi(s)))"
            }
            let data: [[String: Any]] = l.map { ["id": $0.ad, "label": $0.etiket ?? NSNull(), "open": $0.acik,
                                                 "active": $0.etkin, "title": $0.web?.title ?? "",
                                                 "url": $0.web?.url?.absoluteString ?? "", "current": $0 === secili,
                                                 "window": y.yerTanimi($0)] }
            return ["text": satir.joined(separator: "\n"), "data": data]
        case "new":
            let r = y.yeniSekme(caller, kaynak)
            if let n = r.not { uyarilar.append(n) }
            guard let p = r.sekme else { throw Hata(r.not ?? String(localized: "could not open")) }
            if let e = ops(o, "label") { p.etiket = e; p.panel?.guncelle() }
            secimiKaydet(y, p, caller, kaynak)
            if args.count > 1, let u = TarayiciPanel.adresCoz(args[1]) {
                if let w = localhostUyarisi(u, kaynak) { uyarilar.append(w) }
                let no0 = p.yuklemeNo
                p.yukle(u)
                try await yuklemeyiBekle(p, no0, zamanAsimi(o, 30))
            }
            return ["text": "\(p.ad)\n\(sayfaSatiri(p))", "browser": p.ad]
        case "close":
            let p = args.count > 1 ? y.sekme(ad: args[1]) : y.hedef(caller, kaynak, tab: tab, olustur: false).sekme
            guard let p else {
                if args.count > 1 {
                    let varOlan = y.tumu.map(\.ad).joined(separator: ", ")
                    throw Hata(String(localized: "no such browser tab: \(args[1]) (existing: \(varOlan))"))
                }
                throw Hata(String(localized: "no browser tab to close"))
            }
            let ad = p.ad
            y.yokEt(p)
            return ["text": String(localized: "\(ad) closed")]
        default:
            guard let p = y.sekme(ad: args[0]) else {
                let varOlan = y.tumu.map(\.ad).joined(separator: ", ")
                throw Hata(String(localized: "no such browser tab: \(args[0]) (existing: \(varOlan))"))
            }
            y.sec(p)
            secimiKaydet(y, p, caller, kaynak)
            return ["text": String(localized: "\(p.ad) selected") + "\n" + sayfaSatiri(p), "browser": p.ad]
        }
    }
}
