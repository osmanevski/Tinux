// Tinux: oturumu bu uygulamanın içinde açar, yerinde değiştirir, öne getirir, bölmeyi kapatır.
// v3'teki AppleScript yolunun yerine Ghostty'nin kendi denetleyicileri doğrudan çağrılır.
import AppKit
import Darwin

/// Oturum nerede açılsın.
enum Yer: String {
    case yerinde, sekme, sag, alt, sol, ust, pencere

    var ad: String {
        switch self {
        case .yerinde: return String(localized: "Open in this pane")
        case .sekme: return String(localized: "Open in new tab")
        case .sag: return String(localized: "Split right")
        case .alt: return String(localized: "Split down")
        case .sol: return String(localized: "Split left")
        case .ust: return String(localized: "Split up")
        case .pencere: return String(localized: "Open in new window")
        }
    }

    var yon: SplitTree<Ghostty.SurfaceView>.NewDirection? {
        switch self {
        case .sag: return .right
        case .alt: return .down
        case .sol: return .left
        case .ust: return .up
        default: return nil
        }
    }

    init(bolge: TerminalSplitDropZone) {
        switch bolge {
        case .left: self = .sol
        case .right: self = .sag
        case .top: self = .ust
        case .bottom: self = .alt
        }
    }
}

/// Zayıf yüzey başvurusu: yüzey kapanınca kendiliğinden düşer.
final class TinuxYuzeyRef {
    weak var yuzey: Ghostty.SurfaceView?
    init(_ y: Ghostty.SurfaceView) { yuzey = y }
}

/// Odaklı bölmede ne var: yerinde değiştirme kararı buna göre.
enum BolmeTuru: Equatable {
    case bosKabuk                 // kabuk istemde bekliyor
    case yerelTmux(tty: String)   // bu Mac'in tmux istemcisi
    case is_                      // başka bir iş çalışıyor (ssh, bağlanma betiği, editör, …)
}

@MainActor
enum TinuxAcici {
    static var ghostty: Ghostty.App? { (NSApp.delegate as? AppDelegate)?.ghostty }

    static var denetleyiciler: [TerminalController] {
        NSApp.windows.compactMap { $0.windowController as? TerminalController }
    }

    static var tumYuzeyler: [Ghostty.SurfaceView] {
        denetleyiciler.flatMap { $0.surfaceTree.root?.leaves() ?? [] }
    }

    static func ttyKisa(_ t: String) -> String {
        t.hasPrefix("/dev/") ? String(t.dropFirst(5)) : t
    }

    /// Bu uygulamada tty'si verilen yüzey (tmux istemcisi ya da düz bölme).
    static func yuzey(tty: String) -> Ghostty.SurfaceView? {
        let aranan = ttyKisa(tty)
        guard !aranan.isEmpty else { return nil }
        return tumYuzeyler.first { s in
            guard let n = s.surfaceModel?.ttyName else { return false }
            return ttyKisa(n) == aranan
        }
    }

    /// Yüzey hâlâ bir pencerede mi?
    static func yasiyor(_ y: Ghostty.SurfaceView) -> Bool {
        BaseTerminalController.controller(owning: y) != nil
    }

    // MARK: süreçler

    private static let kabuklar: Set<String> = ["zsh", "bash", "sh", "fish", "dash", "ksh", "tcsh"]

    /// Sürecin adı ve ebeveyni (libproc; ağ yok).
    static func surec(_ pid: Int32) -> (ad: String, ebeveyn: Int32)? {
        var b = [CChar](repeating: 0, count: 256)
        guard proc_name(pid, &b, UInt32(b.count)) > 0 else { return nil }
        var bilgi = proc_bsdinfo()
        let boy = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &bilgi, boy) == boy else { return nil }
        return (String(cString: b).trimmingCharacters(in: CharacterSet(charactersIn: "-")), Int32(bilgi.pbi_ppid))
    }

    /// Odaklı bölmenin türü. Ön plan süreç grubunun lideri bir kabuksa ve o kabuğun ebeveyni
    /// login/ghostty ise (yüzeyin kendi kabuğu) istemde bekliyordur. bağlanma betikleri gibi kabuk
    /// betikleri de "zsh" adını taşır ama ebeveynleri kabuktur: iş sayılır.
    static func tur(_ y: Ghostty.SurfaceView) -> BolmeTuru {
        guard let pid = y.surfaceModel?.foregroundPID, let s = surec(Int32(pid)) else { return .is_ }
        if s.ad == "tmux", let t = y.surfaceModel?.ttyName { return .yerelTmux(tty: t) }
        guard kabuklar.contains(s.ad) else { return .is_ }
        // Ebeveyn /usr/bin/login (root) okunamaz: okunamıyorsa da yüzeyin kendi kabuğudur.
        guard let e = surec(s.ebeveyn) else { return .bosKabuk }
        return ["login", "ghostty"].contains(e.ad) ? .bosKabuk : .is_
    }

    /// Sürecin argümanları (KERN_PROCARGS2; ağ yok).
    static func argumanlar(_ pid: Int32) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var boy = 0
        guard sysctl(&mib, 3, nil, &boy, nil, 0) == 0, boy > 4 else { return [] }
        var b = [UInt8](repeating: 0, count: boy)
        guard sysctl(&mib, 3, &b, &boy, nil, 0) == 0, boy > 4 else { return [] }
        let argc = Int(b.withUnsafeBytes { $0.load(as: Int32.self) })
        var i = 4
        while i < boy && b[i] != 0 { i += 1 }          // yürütülebilir yol
        while i < boy && b[i] == 0 { i += 1 }          // dolgu
        var sonuc: [String] = []
        while i < boy && sonuc.count < argc {
            let bas = i
            while i < boy && b[i] != 0 { i += 1 }
            sonuc.append(String(decoding: b[bas..<i], as: UTF8.self))
            i += 1
        }
        return sonuc
    }

    /// Which machine a pane is connected to, from its foreground process: the first word of a
    /// machine's `connectCommand`, or `ssh … <one of its ssh destinations> …`. nil if unknown.
    static func surecMakinesi(_ y: Ghostty.SurfaceView) -> MakineAdi? {
        guard let pid = y.surfaceModel?.foregroundPID else { return nil }
        let a = argumanlar(Int32(pid))
        guard !a.isEmpty else { return nil }
        let adlar = a.prefix(3).map { ($0 as NSString).lastPathComponent }
        let uzaklar = Durum.ortak.makineler.filter { !$0.yerel }
        if let b = ProcessInfo.processInfo.environment["TINUX_SAHTE_BETIK"],
           adlar.contains((b as NSString).lastPathComponent) { return uzaklar.first?.ad }
        for m in uzaklar {
            if let k = m.ayar?.connectCommand?.split(separator: " ").first.map(String.init),
               !k.contains("{"), adlar.contains((k as NSString).lastPathComponent) { return m.ad }
        }
        if adlar.first == "ssh" {
            // The destination is ssh's first operand: skip options and the values of options that take one.
            let degerli = Set("BbcDEeFIiJLlmOoPpQRSWw")
            var hostlar: [String] = []
            var i = a.index(after: a.startIndex)
            while i < a.endIndex {
                let x = a[i]
                if x == "--" { if a.index(after: i) < a.endIndex { hostlar = [a[a.index(after: i)].lowercased()] }; break }
                if x.hasPrefix("-") && x.count > 1 {
                    // "-p22" carries its value; "-p 22" takes the next word. Flags may be bundled (-tt).
                    if let son = x.last, degerli.contains(son), x.count == 2 { i = a.index(after: i) }
                    i = a.index(after: i)
                    continue
                }
                hostlar = [x.lowercased()]
                break
            }
            for m in uzaklar {
                let hedefler = Set(m.adaylar.map { $0.lowercased() })
                if hostlar.contains(where: { hedefler.contains($0) || hedefler.contains($0.split(separator: "@").last.map(String.init) ?? $0) }) {
                    return m.ad
                }
            }
        }
        return nil
    }

    @discardableResult
    static func odakla(_ y: Ghostty.SurfaceView) -> Bool {
        guard let c = BaseTerminalController.controller(owning: y) else { return false }
        c.focusSurface(y)
        return true
    }

    // MARK: açma

    /// Bağlanma satırını yüzeyin komutu yapar: kullanıcının kabuğu (etkileşimli + login, yani
    /// kullanıcının kabuk işlevleri ve PATH hazır) satırı çalıştırır; bağlantı bitince (detach, ssh
    /// hatası) yerinde bir kabuk kalır, hata görünür, yüzey kapanmaz.
    /// `kabukKalsin: false`: satır bitince yüzey kapanır (izleyici gibi tek işlik yüzeyler).
    static func yapilandirma(_ satir: String, kabukKalsin: Bool = true) -> Ghostty.SurfaceConfiguration {
        let kabuk = ProcessInfo.processInfo.environment["SHELL"].flatMap { $0.isEmpty ? nil : $0 } ?? "/bin/zsh"
        var cfg = Ghostty.SurfaceConfiguration()
        cfg.command = "\(kabuk) -l -i -c \(sq(kabukKalsin ? satir + "; exec " + kabuk + " -l" : satir))"
        return cfg
    }

    /// Bu pencerede sekme açılabilir mi? (Yerel olmayan tam ekran ve gizli başlık çubuğu
    /// biçiminde Ghostty sekme yerine yeni pencere açar ya da uyarı verir.)
    static func sekmeOlur(_ c: TerminalController?) -> Bool {
        guard let c else { return true }
        if let fs = c.fullscreenStyle, fs.isFullscreen, !fs.supportsTabs { return false }
        if c.window?.tabbingMode == .disallowed { return false }
        return true
    }

    /// `satir`ı yeni bir yüzeyde çalıştır. `pencere`: tıklanan kenar çubuğunun penceresi.
    /// `hedef`: bölünecek ya da yerine geçilecek yüzey (nil = penceredeki odaklı yüzey).
    /// Döner: yeni yüzey ya da hata, ve varsa bilgi notu.
    static func ac(satir: String, _ yer: Yer, pencere: NSWindow?,
                   hedef: Ghostty.SurfaceView? = nil, kabukKalsin: Bool = true) -> (yuzey: Ghostty.SurfaceView?, not: String?) {
        guard let g = ghostty else { return (nil, String(localized: "The terminal isn't ready")) }
        let cfg = yapilandirma(satir, kabukKalsin: kabukKalsin)
        let c = (pencere?.windowController as? TerminalController) ?? TerminalController.preferredParent
        let odak = hedef ?? c?.focusedSurface ?? c?.surfaceTree.root?.leftmostLeaf()

        switch yer {
        case .pencere:
            let yeni = TerminalController.newWindow(g, withBaseConfig: cfg, withParent: c?.window)
            return (yeni.surfaceTree.root?.leftmostLeaf(), nil)

        case .yerinde:
            guard let c, let odak else { return ac(satir: satir, .pencere, pencere: nil, kabukKalsin: kabukKalsin) }
            return (yerineGec(c, odak, cfg), nil)

        case .sekme:
            // Sekme açılamayan kipte yeni pencere de açılmaz: sağa bölünür, tam ekran bozulmaz.
            if !sekmeOlur(c) {
                let r = ac(satir: satir, .sag, pencere: c?.window, hedef: hedef, kabukKalsin: kabukKalsin)
                return (r.yuzey, r.yuzey == nil ? r.not : String(localized: "Tabs aren't available in this mode; split right instead."))
            }
            guard let yeni = TerminalController.newTab(g, from: c?.window, withBaseConfig: cfg) else {
                return (nil, String(localized: "Could not open a tab"))
            }
            return (yeni.surfaceTree.root?.leftmostLeaf(), nil)

        case .sag, .alt, .sol, .ust:
            guard let c, let odak else { return ac(satir: satir, .pencere, pencere: nil, kabukKalsin: kabukKalsin) }
            guard let yeni = c.newSplit(at: odak, direction: yer.yon!, baseConfig: cfg) else {
                return (nil, String(localized: "Could not open a split"))
            }
            return (yeni, nil)
        }
    }

    /// Yüzeyi bölme ağacında aynı yerde yenisiyle değiştir. Eski yüzey serbest kalır, süreci
    /// kapanır (tmux istemcisiyse oturum ölmez, yalnız ayrılır). Geri al kaydı tutulmaz: eski
    /// istemci görünmeden 5 sn bağlı kalmasın.
    static func yerineGec(_ c: BaseTerminalController, _ eski: Ghostty.SurfaceView,
                          _ cfg: Ghostty.SurfaceConfiguration) -> Ghostty.SurfaceView? {
        guard let app = c.ghostty.app else { return nil }
        let yeni = Ghostty.SurfaceView(app, baseConfig: cfg)
        guard let agac = try? c.surfaceTree.replacing(node: .leaf(view: eski), with: .leaf(view: yeni)) else {
            return nil
        }
        c.surfaceTree = agac
        if c.focusedSurface === eski { c.focusedSurface = yeni }
        DispatchQueue.main.async { Ghostty.moveFocus(to: yeni) }
        return yeni
    }

    static func kapat(_ y: Ghostty.SurfaceView) -> Bool {
        guard let c = BaseTerminalController.controller(owning: y) else { return false }
        c.closeSurface(y, withConfirmation: false)
        return true
    }

    // MARK: sürükle-bırak

    /// Ekran noktasının altındaki bu uygulamanın terminal yüzeyi ve ekran çerçevesi.
    /// `pencere` verilirse ekrandaki pencere sırasına bakılmaz (doğrulama kancası için).
    static func yuzeyAltinda(_ p: NSPoint, pencere: NSWindow? = nil) -> (yuzey: Ghostty.SurfaceView, cerceve: NSRect)? {
        let w0 = pencere ?? NSApp.window(withWindowNumber: NSWindow.windowNumber(at: p, belowWindowWithWindowNumber: 0))
        guard let w = w0, let c = w.windowController as? TerminalController else { return nil }
        for y in c.surfaceTree.root?.leaves() ?? [] {
            guard let yw = y.window, yw == w, !y.isHiddenOrHasHiddenAncestor else { continue }
            let r = yw.convertToScreen(y.convert(y.bounds, to: nil))
            if r.contains(p) { return (y, r) }
        }
        return nil
    }

    /// Bırakılan noktaya göre bölme yeri (Ghostty'nin kendi bölme sürükleme kuralı: en yakın kenar).
    static func bolge(_ p: NSPoint, _ r: NSRect) -> TerminalSplitDropZone {
        TerminalSplitDropZone.calculate(at: CGPoint(x: p.x - r.minX, y: r.maxY - p.y), in: r.size)
    }
}
