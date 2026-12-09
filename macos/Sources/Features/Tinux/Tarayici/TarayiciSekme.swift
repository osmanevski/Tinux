// Tinux tarayıcısı: panelin bir sayfa sekmesi. Her sekmenin kendi WKWebView'ı, konsol/hata
// kaydı ve yükleme durumu var; veri deposu (girişler, çerez eşitleme) panelin hepsinde ortaktır.
//
// Kimlik (`t1`, `t2` …) süreç boyunca tektir ve pencereler arası çakışmaz: ajanlar `--tab t3` ile
// hangi panelde olursa olsun bir sayfayı seçer. Komutlar (TarayiciKomut) sekmeyi sürer; panel
// yalnız kabuktur (sekme şeridi, adres çubuğu, düğmeler).
import AppKit
import WebKit

@MainActor
final class TarayiciSekme: NSObject {
    /// Süreç genelinde sıradaki sekme numarası.
    private static var sayac = 0

    let no: Int
    var ad: String { "t\(no)" }
    /// İsteğe bağlı etiket (`tab new --label docs`).
    var etiket: String?
    weak var panel: TarayiciPanel?
    /// Bu sekmeyi açan sekme (açılır pencere, ⌘-tık): kapanınca ona dönülür, yenileri yanına dizilir.
    weak var acan: TarayiciSekme?

    private(set) var web: TarayiciWeb?
    private var gozlemler: [NSKeyValueObservation] = []

    var konsol: [TarayiciKayit] = []
    var hatalar: [TarayiciKayit] = []
    /// Sayfadaki süren fetch/XHR sayısı ve son değişim (networkidle için).
    var agSuren = 0
    var agSonDegisim = Date()
    /// Son gezinmenin bitişi ya da hatası (open/navigate beklemesi için).
    var yuklemeNo = 0
    var sonYuklemeHatasi: String?
    var sonKullanim = Date()

    /// `yapilandirma`: target=_blank / window.open'ın WebKit'in verdiği yapılandırması (açanla ilişki,
    /// aynı veri deposu ve içerik denetleyicisi); nil ise yeni bir yapılandırma kurulur.
    init(panel p: TarayiciPanel, yapilandirma: WKWebViewConfiguration? = nil) {
        Self.sayac += 1
        no = Self.sayac
        panel = p
        super.init()
        webKur(yapilandirma)
    }

    var bassiz: Bool { panel?.bassiz ?? false }
    var acik: Bool { panel?.acik ?? false }
    var etkin: Bool { panel?.aktif === self }
    var konteyner: TerminalViewContainer? { panel?.konteyner }

    // MARK: web görünümü

    /// Paylaşılan yapılandırma: varsayılan (kalıcı) veri deposu, girişler uygulama kapanınca kalır.
    private func webKur(_ hazir: WKWebViewConfiguration?) {
        let cfg: WKWebViewConfiguration
        if let hazir {
            cfg = hazir
        } else {
            cfg = WKWebViewConfiguration()
            cfg.websiteDataStore = bassiz ? TarayiciBassiz.veriDeposu : .default()
            if bassiz { TarayiciBassiz.ayarla(cfg.preferences) }
            cfg.preferences.javaScriptCanOpenWindowsAutomatically = true
            cfg.preferences.setValue(true, forKey: "developerExtrasEnabled")
            let ucc = cfg.userContentController
            ucc.addUserScript(WKUserScript(source: TarayiciJS.sayfaKancasi, injectionTime: .atDocumentStart,
                                           forMainFrameOnly: false, in: .page))
            // Açılır pencereden doğan sekme bu denetleyiciyi paylaşır: ileti hangi web görünümünden
            // geldiyse onun sekmesine gider (TarayiciMesajKopru).
            ucc.add(TarayiciMesajKopru(), contentWorld: .page, name: "tinuxKonsol")
        }
        let w = TarayiciWeb(frame: .zero, configuration: cfg)
        w.sekme = self
        w.translatesAutoresizingMaskIntoConstraints = false
        w.navigationDelegate = self
        w.uiDelegate = self
        w.allowsBackForwardNavigationGestures = true
        w.allowsMagnification = true
        if #available(macOS 13.3, *) { w.isInspectable = true }
        w.underPageBackgroundColor = NSColor(tinuxHex: 0x050719)
        web = w
        let g: (WKWebView) -> Void = { [weak self] _ in MainActor.assumeIsolated { self?.degisti() } }
        gozlemler = [
            w.observe(\.title) { v, _ in g(v) },
            w.observe(\.url) { v, _ in g(v) },
            w.observe(\.isLoading) { v, _ in g(v) },
            w.observe(\.estimatedProgress) { v, _ in g(v) },
            w.observe(\.canGoBack) { v, _ in g(v) },
            w.observe(\.canGoForward) { v, _ in g(v) },
        ]
    }

    private func degisti() { panel?.sekmeDegisti(self) }

    /// Şeritte ve `tab list`te görünen ad.
    var baslik: String {
        if let t = web?.title, !t.isEmpty { return t }
        if let h = web?.url?.host, !h.isEmpty { return h }
        if let u = web?.url, u.absoluteString != "about:blank" { return u.absoluteString }
        return String(localized: "New Tab")
    }

    func yukle(_ u: URL) {
        sonYuklemeHatasi = nil
        if u.isFileURL { web?.loadFileURL(u, allowingReadAccessTo: u.deletingLastPathComponent()) }
        else { web?.load(URLRequest(url: u)) }
        degisti()
    }

    /// Sekmeyi kapat: yüklemeyi durdur, görünümü kaldır. İçerik denetleyicisinin betik işleyicisine
    /// dokunulmaz: açılır pencereden doğan bir sekme onu paylaşıyor olabilir.
    func kapat() {
        web?.stopLoading()
        gozlemler.removeAll()
        web?.navigationDelegate = nil
        web?.uiDelegate = nil
        web?.removeFromSuperview()
        web = nil
    }

    /// Arka plandaki (gizli) sekmenin ekran görüntüsü için: görünüm kısa süre etkin sekmenin altında
    /// görünür yapılır (kullanıcı görmez), iş bitince yine gizlenir.
    func gorunurken<T>(_ f: () async throws -> T) async rethrows -> T {
        guard let w = web, w.isHidden else { return try await f() }
        w.isHidden = false
        panel?.layoutSubtreeIfNeeded()
        defer { if !etkin { w.isHidden = true } }
        return try await f()
    }

    // MARK: konsol

    func kaydet(_ m: [String: Any]) {
        let t = m["t"] as? String ?? ""
        let metin = m["m"] as? String ?? ""
        switch t {
        case "konsol":
            konsol.append(TarayiciKayit(zaman: Date(), duzey: m["l"] as? String ?? "log", metin: metin))
            if konsol.count > 500 { konsol.removeFirst(konsol.count - 500) }
        case "hata":
            hatalar.append(TarayiciKayit(zaman: Date(), duzey: "error", metin: metin))
            if hatalar.count > 200 { hatalar.removeFirst(hatalar.count - 200) }
        case "ag":
            agSuren = max(0, m["n"] as? Int ?? 0)
            agSonDegisim = Date()
        default: break
        }
    }
}

// MARK: - gezinme ve UI temsilcisi

extension TarayiciSekme: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        agSuren = 0
        agSonDegisim = Date()
        degisti()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        yuklemeNo += 1
        degisti()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        yuklemeBasarisiz(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        yuklemeBasarisiz(error)
    }

    private func yuklemeBasarisiz(_ e: Error) {
        let ns = e as NSError
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
        sonYuklemeHatasi = ns.localizedDescription
        hatalar.append(TarayiciKayit(zaman: Date(), duzey: "error", metin: String(localized: "Failed to load: \(ns.localizedDescription)")))
        yuklemeNo += 1
        degisti()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        hatalar.append(TarayiciKayit(zaman: Date(), duzey: "error", metin: String(localized: "The page process crashed; reloading")))
        webView.reload()
    }

    /// ⌘-tık ve orta tık bağlantıyı yeni sekmede açar (Safari gibi: arkada; ⌘⇧ önde).
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        let m = navigationAction.modifierFlags
        if TarayiciWeb.denemeGunlugu {
            print("DENE karar: \(ad) tür=\(navigationAction.navigationType.rawValue) tuş=\(m.rawValue) düğme=\(navigationAction.buttonNumber) \(navigationAction.request.url?.absoluteString ?? "-")")
        }
        if !bassiz, navigationAction.navigationType == .linkActivated,
           m.contains(.command) || navigationAction.buttonNumber == 2,
           let u = navigationAction.request.url, let p = panel {
            let s = p.sekmeEkle(arkada: !m.contains(.shift) || !etkin, yanina: self)
            s.yukle(u)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    /// target=_blank ve window.open: aynı paneldeki yeni sekmede (WebKit'in verdiği yapılandırmayla:
    /// `window.opener` çalışır). Başsız yedekte sekme şeridi yok: aynı sayfada açılır.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard !bassiz, let p = panel else {
            if let u = navigationAction.request.url { webView.load(URLRequest(url: u)) }
            return nil
        }
        let m = navigationAction.modifierFlags
        // Arkadaki sekmeden (ajan sürüyor) açılan sayfa kullanıcının baktığını değiştirmez.
        let arkada = (m.contains(.command) && !m.contains(.shift)) || !etkin
        return p.sekmeEkle(yapilandirma: configuration, arkada: arkada, yanina: self).web
    }

    /// window.close(): yalnız sekmenin kendi açtığı (açılır) sayfalarda WebKit çağırır.
    func webViewDidClose(_ webView: WKWebView) {
        panel?.sekmeKapat(self, kullanici: false)
    }

    // JS iletişim kutuları ajanı kilitlemesin: hemen yanıtlanır, konsola yazılır.
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        konsol.append(TarayiciKayit(zaman: Date(), duzey: "dialog", metin: "alert: \(message)"))
        completionHandler()
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        konsol.append(TarayiciKayit(zaman: Date(), duzey: "dialog", metin: String(localized: "confirm (accepted): \(message)")))
        completionHandler(true)
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        konsol.append(TarayiciKayit(zaman: Date(), duzey: "dialog", metin: String(localized: "prompt (default answer): \(prompt)")))
        completionHandler(defaultText)
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        if bassiz { completionHandler(nil); return }   // başsızda dosya seçici yok
        let p = NSOpenPanel()
        p.allowsMultipleSelection = parameters.allowsMultipleSelection
        p.canChooseDirectories = parameters.allowsDirectories
        if let w = panel?.window {
            p.beginSheetModal(for: w) { r in completionHandler(r == .OK ? p.urls : nil) }
        } else {
            completionHandler(nil)
        }
    }
}
