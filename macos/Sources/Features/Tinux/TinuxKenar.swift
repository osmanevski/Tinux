// Tinux: kenar çubuğunun pencereye yerleşmesi, aç/kapa, menü öğesi ve başlık çubuğu düğmesi.
//
// Yukarı akışa dokunuş: TerminalViewContainer.viewDidMoveToWindow içinden `tinuxPencereyeGirdi()`
// çağrılır. Çubuk terminal görünümünün soluna konur; terminal görünümünün sol kısıtı çubuğun sağ
// kenarına taşınır. Açıkken terminal daralır (örtme yok), kapalıyken tam genişlik.
import AppKit
import Combine
import SwiftUI

@MainActor
final class TinuxKenar: NSObject, NSMenuItemValidation {
    static let ortak = TinuxKenar()
    static let genislik: CGFloat = 280
    static let degistiBildirimi = Notification.Name("tinux.kenarDegisti")
    /// Bir pencerenin çubuğu açık/kapalı konuma oturdu (nesne: TerminalViewContainer).
    static let yerlestiBildirimi = Notification.Name("tinux.kenarYerlesti")

    /// Çubuk açık mı: tüm pencereler için tek ayar, uygulama kapanınca da hatırlanır.
    static var acik: Bool {
        get { UserDefaults.standard.object(forKey: "tinux.kenarAcik") as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: "tinux.kenarAcik")
            NotificationCenter.default.post(name: degistiBildirimi, object: nil)
            if newValue { Durum.ortak.tazele() }
        }
    }

    static func degistir() { acik.toggle() }

    /// Uygulama açılışında bir kez (AppDelegate.applicationDidFinishLaunching).
    static func basla() {
        TinuxTasima.yap()
        TinuxBirak.basla()
        ortak.menuyeEkle()
        _ = Durum.ortak
        GhosttyTakip.ortak.basla()
        TinuxSurumTakip.ortak.basla()
    }

    private var menuOgesi: NSMenuItem?

    /// Görünüm (View) menüsüne "Tinux Kenar Çubuğu  ⌥⌘O".
    private func menuyeEkle() {
        guard menuOgesi == nil, let ana = NSApp.mainMenu else { return }
        let gorunum = ana.items.first { $0.submenu?.title == "View" }?.submenu
            ?? ana.items.dropFirst(3).first?.submenu
        guard let menu = gorunum else { return }
        let o = NSMenuItem(title: String(localized: "\(TinuxAd.ad) Sidebar"), action: #selector(menudenDegistir(_:)), keyEquivalent: "o")
        o.keyEquivalentModifierMask = [.command, .option]
        o.target = self
        menu.insertItem(.separator(), at: 0)
        menu.insertItem(o, at: 0)
        menuOgesi = o
        // Ghostty's "Preferences…" (⌘,) opens Tinux Settings (Ghostty.App.openConfig hook).
        for i in ana.items.first?.submenu?.items ?? [] where i.action == NSSelectorFromString("openConfig:") {
            i.title = String(localized: "Settings…")
        }
    }

    @objc func menudenDegistir(_ sender: Any?) { Self.degistir() }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(menudenDegistir(_:)) { menuItem.state = Self.acik ? .on : .off }
        return true
    }
}

/// Bir terminal penceresinin kenar çubuğu.
@MainActor
final class TinuxKenarDenetleyici: NSObject {
    weak var konteyner: TerminalViewContainer?
    let baglam = TinuxPencereBaglami()
    let ayar = TinuxGorunumAyari()
    /// Terminalin solundaki boşluk: genişliği 0 ya da çubuk genişliği. Terminal yalnız bu
    /// değiştiğinde yeniden boyutlanır (açılış sonunda, kapanış başında: hareket başına bir kez).
    private let kap = NSView()
    /// Çubuğun kendisi: kapın üstünde, terminalin önünde; sola kaydırılarak gizlenir.
    private let cubuk: NSHostingView<KenarCubugu>
    private var genislikKisiti: NSLayoutConstraint!
    private var kaymaKisiti: NSLayoutConstraint!
    private var gozlemciler: [NSObjectProtocol] = []
    private var dugme: NSTitlebarAccessoryViewController?
    private(set) var acikGorunen: Bool
    private var animasyonNo = 0

    private var W: CGFloat { TinuxKenar.genislik }

    init(konteyner k: TerminalViewContainer, terminal: NSView) {
        konteyner = k
        acikGorunen = TinuxKenar.acik
        cubuk = NSHostingView(rootView: KenarCubugu(durum: .ortak, ayar: ayar, baglam: baglam))
        super.init()

        kap.translatesAutoresizingMaskIntoConstraints = false
        cubuk.translatesAutoresizingMaskIntoConstraints = false
        k.addSubview(kap, positioned: .below, relativeTo: terminal)
        k.addSubview(cubuk, positioned: .above, relativeTo: terminal)
        // Kenar hareketi için dolaylı (trackpad) dokunuşlar bu pencerede izlensin.
        k.allowedTouchTypes = [.indirect]

        // Terminalin eski sol kısıtı yerine boşluğun sağ kenarı.
        for c in k.constraints where (c.firstItem as? NSView) === terminal && c.firstAttribute == .leading {
            c.isActive = false
        }
        genislikKisiti = kap.widthAnchor.constraint(equalToConstant: acikGorunen ? W : 0)
        kaymaKisiti = cubuk.leadingAnchor.constraint(equalTo: k.leadingAnchor, constant: acikGorunen ? 0 : -W)
        NSLayoutConstraint.activate([
            kap.leadingAnchor.constraint(equalTo: k.leadingAnchor),
            kap.topAnchor.constraint(equalTo: k.topAnchor),
            kap.bottomAnchor.constraint(equalTo: k.bottomAnchor),
            genislikKisiti,
            terminal.leadingAnchor.constraint(equalTo: kap.trailingAnchor),
            kaymaKisiti,
            cubuk.topAnchor.constraint(equalTo: k.topAnchor),
            cubuk.bottomAnchor.constraint(equalTo: k.bottomAnchor),
            cubuk.widthAnchor.constraint(equalToConstant: W),
        ])
        cubuk.isHidden = !acikGorunen

        gozlemciler.append(NotificationCenter.default.addObserver(
            forName: TinuxKenar.degistiBildirimi, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.yerles(TinuxKenar.acik, animasyon: true) }
        })
        gozlemciler.append(NotificationCenter.default.addObserver(
            forName: .ghosttyConfigDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.ayarlariOku() }
        })
    }

    deinit {
        gozlemciler.forEach { NotificationCenter.default.removeObserver($0) }
    }

    /// Konteyner bir pencereye girince.
    func pencereyeGirdi(_ w: NSWindow) {
        baglam.pencere = w
        ayarlariOku()
        dugmeEkle(w)
        TinuxHareket.ortak.basla()
    }

    private func ayarlariOku() {
        guard let g = TinuxAcici.ghostty else { return }
        ayar.saydamlik = g.config.backgroundOpacity
    }

    /// İmleç çubuğun üstünde mi (kapanış hareketi için)?
    func imlecCubukta(_ w: NSWindow) -> Bool {
        guard acikGorunen, !cubuk.isHidden else { return false }
        let p = cubuk.convert(w.mouseLocationOutsideOfEventStream, from: nil)
        return cubuk.bounds.contains(p)
    }

    // MARK: aç / kapa

    /// Hareket sırasında: 0 kapalı … 1 açık. Yalnız çubuk kayar (terminalin önünden);
    /// terminal parmak kalkana kadar boyut değiştirmez.
    func ilerleme(_ p: CGFloat) {
        animasyonNo += 1
        cubuk.isHidden = false
        kaymaKisiti.constant = -W * (1 - min(1, max(0, p)))
    }

    var ilerlemeDegeri: CGFloat { cubuk.isHidden ? 0 : 1 + kaymaKisiti.constant / W }

    /// Açık ya da kapalı konuma otur. Açılış: çubuk kayarak gelir, oturunca terminal bir kez
    /// daralır. Kapanış: terminal bir kez genişler, çubuk önünden kayarak çekilir. Terminal
    /// her karede yeniden boyutlanmaz (titreme ve SIGWINCH yağmuru olmasın).
    func yerles(_ acik: Bool, animasyon: Bool, hiz: CGFloat = 0) {
        acikGorunen = acik
        animasyonNo += 1
        let no = animasyonNo
        let hedef: CGFloat = acik ? 0 : -W
        let kalan = abs(kaymaKisiti.constant - hedef) / W
        if !acik {
            genislikKisiti.constant = 0
            konteyner?.layoutSubtreeIfNeeded()
            baglam.klavyeyiBirak()
        } else {
            cubuk.isHidden = false
        }
        let bitir = { [weak self] in
            guard let self, self.animasyonNo == no else { return }
            self.kaymaKisiti.constant = hedef
            if acik {
                self.genislikKisiti.constant = self.W
            } else {
                self.cubuk.isHidden = true
            }
            self.konteyner?.layoutSubtreeIfNeeded()
            NotificationCenter.default.post(name: TinuxKenar.yerlestiBildirimi, object: self.konteyner)
        }
        guard animasyon, kalan > 0.01, let k = konteyner else { bitir(); return }
        // Parmak hızlı bırakıldıysa kalan yol daha kısa sürede alınır.
        let sure = max(0.08, min(0.26, 0.24 * Double(kalan) / max(1, Double(abs(hiz)) / 2)))
        NSAnimationContext.runAnimationGroup({ c in
            c.duration = sure
            c.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
            c.allowsImplicitAnimation = true
            kaymaKisiti.animator().constant = hedef
            k.layoutSubtreeIfNeeded()
        }, completionHandler: { MainActor.assumeIsolated { bitir() } })
    }

    var gorunenGenislik: CGFloat { genislikKisiti.constant }

    // MARK: başlık çubuğu düğmesi

    private func dugmeEkle(_ w: NSWindow) {
        guard dugme == nil, w.styleMask.contains(.titled) else { return }
        let d = NSButton(image: NSImage(systemSymbolName: "sidebar.left", accessibilityDescription: TinuxAd.ad)
                         ?? NSImage(), target: self, action: #selector(dugmeyeBasildi))
        d.isBordered = false
        d.bezelStyle = .regularSquare
        d.contentTintColor = .secondaryLabelColor
        d.toolTip = String(localized: "\(TinuxAd.ad) sidebar (⌥⌘O)")
        d.setButtonType(.momentaryChange)
        let kutu = NSView(frame: NSRect(x: 0, y: 0, width: 30, height: 22))
        d.frame = NSRect(x: 6, y: 2, width: 20, height: 18)
        d.autoresizingMask = [.minYMargin, .maxYMargin]
        kutu.addSubview(d)
        let a = NSTitlebarAccessoryViewController()
        a.layoutAttribute = .left
        a.view = kutu
        w.addTitlebarAccessoryViewController(a)
        dugme = a
    }

    @objc private func dugmeyeBasildi() { TinuxKenar.degistir() }
}

// MARK: - TerminalViewContainer'a bağlantı

extension TerminalViewContainer {
    /// Yalnız normal terminal pencerelerine (hızlı terminale değil) bir kez kurulur.
    @MainActor func tinuxPencereyeGirdi() {
        guard let w = window, w.windowController is TerminalController else { return }
        if tinux == nil { tinux = TinuxKenarDenetleyici(konteyner: self, terminal: terminalView) }
        tinux?.pencereyeGirdi(w)
    }
}

// MARK: - Güncelleme kapalı

extension UpdateController {
    /// Tinux, Ghostty'nin Sparkle akışından güncellenmez: Ghostty sürümü Tinux'un üstüne yazılırdı.
    static let tinuxGuncellemeKapali = true

    /// "Check for Updates…": asks GitHub Releases for a newer Tinux and says so; never installs.
    static func tinuxGuncellemeUyarisi() {
        MainActor.assumeIsolated { TinuxSurumTakip.ortak.menudenDenetle() }
    }
}
