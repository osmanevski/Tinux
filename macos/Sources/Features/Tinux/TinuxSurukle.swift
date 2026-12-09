// Tinux: satır üstündeki AppKit katmanı (tık, sağ tık, sürükle-bırak) ve bırakma işareti
// (Oturumlar/mac v3.1 Surukle.swift'ten; hedef artık bu uygulamanın kendi bölmeleri).
import AppKit
import SwiftUI

extension NSPasteboard.PasteboardType {
    /// Yalnız bu uygulamanın tipi: terminal bunu kabul etmez, yani bırakınca metin yapıştırılmaz.
    static let tinuxOturum = NSPasteboard.PasteboardType("app.tinux.satir")
}

/// Satırın üstündeki şeffaf katman. Sürüklerken altta bir terminal bölmesi varsa açılacak
/// yarı işaretlenir; bırakılınca ekran noktası `birakildi`ya gider.
final class SatirKatmani: NSView, NSDraggingSource {
    var tikla: (NSEvent.ModifierFlags, NSWindow?) -> Void = { _, _ in }
    var birakildi: (NSPoint) -> Void = { _ in }
    var menuYap: (NSWindow?) -> NSMenu? = { _ in nil }
    var uzerinde: (Bool) -> Void = { _ in }
    var surukleEtiketi: String = ""
    var surukleRengi: NSColor = .systemGray
    var suruklenebilir = true

    private var basis: NSPoint?
    private var surukluyor = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                       owner: self))
    }
    override func mouseEntered(with event: NSEvent) { uzerinde(true) }
    override func mouseExited(with event: NSEvent) { uzerinde(false) }

    override func mouseDown(with event: NSEvent) {
        basis = event.locationInWindow
        surukluyor = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard suruklenebilir, !surukluyor, let b = basis else { return }
        let p = event.locationInWindow
        guard hypot(p.x - b.x, p.y - b.y) > 4 else { return }
        surukluyor = true
        let oge = NSPasteboardItem()
        oge.setString(surukleEtiketi, forType: .tinuxOturum)
        let d = NSDraggingItem(pasteboardWriter: oge)
        let resim = Self.etiketResmi(surukleEtiketi, renk: surukleRengi)
        let yer = convert(event.locationInWindow, from: nil)
        d.setDraggingFrame(NSRect(x: yer.x - 12, y: yer.y - resim.size.height / 2,
                                  width: resim.size.width, height: resim.size.height), contents: resim)
        Durum.ortak.surukleniyor = true
        let oturum = beginDraggingSession(with: [d], event: event, source: self)
        oturum.animatesToStartingPositionsOnCancelOrFail = false
    }

    override func mouseUp(with event: NSEvent) {
        if !surukluyor, basis != nil { tikla(event.modifierFlags, window) }
        basis = nil
    }

    override func rightMouseDown(with event: NSEvent) {
        if let m = menuYap(window) { NSMenu.popUpContextMenu(m, with: event, for: self) }
    }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        .copy
    }

    func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
        BirakmaIsareti.ortak.goster(screenPoint)
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint,
                         operation: NSDragOperation) {
        BirakmaIsareti.ortak.gizle()
        Durum.ortak.surukleniyor = false
        surukluyor = false
        basis = nil
        guard TinuxAcici.yuzeyAltinda(screenPoint) != nil else { return }
        birakildi(screenPoint)
    }

    static func etiketResmi(_ metin: String, renk: NSColor) -> NSImage {
        let yazi = NSAttributedString(string: metin, attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.white])
        let boy = NSSize(width: ceil(yazi.size().width) + 34, height: 24)
        return NSImage(size: boy, flipped: false) { r in
            NSColor(white: 0.12, alpha: 0.92).setFill()
            NSBezierPath(roundedRect: r, xRadius: 7, yRadius: 7).fill()
            renk.setFill()
            NSBezierPath(ovalIn: NSRect(x: 10, y: 8, width: 8, height: 8)).fill()
            yazi.draw(at: NSPoint(x: 24, y: (r.height - yazi.size().height) / 2))
            return true
        }
    }
}

struct SatirKatmaniGorunumu: NSViewRepresentable {
    let satir: Satir
    let durum: Durum
    @Binding var uzerinde: Bool

    func makeNSView(context: Context) -> SatirKatmani { guncelle(SatirKatmani()) }
    func updateNSView(_ v: SatirKatmani, context: Context) { _ = guncelle(v) }

    private func guncelle(_ v: SatirKatmani) -> SatirKatmani {
        let s = satir, d = durum
        v.tikla = { m, w in
            // Yalın tık: odaklı bölme bu oturuma geçer. ⌥ sağa böl, ⌥⇧ alta böl, ⌘ yeni sekme.
            // Oturum zaten açıksa her durumda o bölme öne gelir.
            if m.contains(.option) { d.ac(s, m.contains(.shift) ? .alt : .sag, pencere: w) }
            else if m.contains(.command) { d.ac(s, .sekme, pencere: w) }
            else { d.ac(s, .yerinde, pencere: w) }
        }
        v.birakildi = { p in d.birak(s, ekranNoktasi: p) }
        v.uzerinde = { u in uzerinde = u }
        v.suruklenebilir = s.baglanabilir || s.geriAlinabilir
        v.surukleEtiketi = "\(s.makine.rawValue) · \(s.aracAdi) · \(s.proje)"
        v.surukleRengi = s.makine.nsTon
        v.menuYap = { w in SagTikMenu.yap(s, d, w) }
        v.toolTip = s.geriAlinabilir
            ? String(localized: "Closed when the machine restarted. Click: resume the conversation in a new tmux session (claude --resume) · ⌥-click: split right · ⌘-click: new tab\nRight-click: dismiss")
            : s.baglanabilir
            ? String(localized: "Click: open in this pane (brings it forward if open) · ⌥-click: split right · ⌥⇧-click: split down · ⌘-click: new tab\nDrag onto a pane: splits toward the edge you drop on")
            : (s.odaklanabilir ? String(localized: "Click: bring forward") : nil)
        return v
    }
}

/// Sağ tık menüsü.
@MainActor
enum SagTikMenu {
    final class Hedef: NSObject {
        let is_: () -> Void
        init(_ f: @escaping () -> Void) { is_ = f }
        @objc func calis() { is_() }
    }
    static var tutulan: [Hedef] = []

    static func yap(_ s: Satir, _ d: Durum, _ w: NSWindow?) -> NSMenu {
        tutulan.removeAll()
        let m = NSMenu()
        func ekle(_ baslik: String, _ f: @escaping () -> Void) {
            let h = Hedef(f)
            tutulan.append(h)
            let i = NSMenuItem(title: baslik, action: #selector(Hedef.calis), keyEquivalent: "")
            i.target = h
            m.addItem(i)
        }
        if s.baglanabilir {
            if d.buradaAcik(s) {
                ekle(String(localized: "Bring forward")) { d.ac(s, .yerinde, pencere: w) }
            } else {
                ekle(Yer.yerinde.ad + "  " + String(localized: "(click)")) { d.ac(s, .yerinde, pencere: w) }
                ekle(Yer.sag.ad + "  " + String(localized: "(⌥-click)")) { d.ac(s, .sag, pencere: w) }
                ekle(Yer.alt.ad + "  " + String(localized: "(⌥⇧-click)")) { d.ac(s, .alt, pencere: w) }
                ekle(Yer.sekme.ad + "  " + String(localized: "(⌘-click)")) { d.ac(s, .sekme, pencere: w) }
                ekle(Yer.pencere.ad) { d.ac(s, .pencere, pencere: w) }
            }
        }
        if s.geriAlinabilir {
            ekle(String(localized: "Resume here") + "  " + String(localized: "(click)")) { d.ac(s, .yerinde, pencere: w) }
            ekle(Yer.sag.ad + "  " + String(localized: "(⌥-click)")) { d.ac(s, .sag, pencere: w) }
            ekle(Yer.alt.ad + "  " + String(localized: "(⌥⇧-click)")) { d.ac(s, .alt, pencere: w) }
            ekle(Yer.sekme.ad + "  " + String(localized: "(⌘-click)")) { d.ac(s, .sekme, pencere: w) }
            ekle(Yer.pencere.ad) { d.ac(s, .pencere, pencere: w) }
            m.addItem(.separator())
            ekle(String(localized: "Dismiss")) { d.unut(s) }
            if d.satirlar.filter({ $0.geriAlinabilir && $0.makine == s.makine }).count > 1 {
                ekle(String(localized: "Dismiss all closed by restart on \(s.makine.gorunenAd)")) { d.unut(s, hepsi: true) }
            }
        }
        if s.odaklanabilir { ekle(String(localized: "Bring forward")) { d.ac(s, pencere: w) } }
        if s.o.tmuxMu || s.odaklanabilir {
            if !m.items.isEmpty { m.addItem(.separator()) }
            ekle(String(localized: "Close…")) { d.kapat(s, pencere: w) }
        }
        return m
    }
}

// MARK: - Bırakma işareti

/// Satır bir terminal bölmesinin üstünde sürüklenirken, bırakınca açılacak yarıyı gösterir.
@MainActor
final class BirakmaIsareti {
    static let ortak = BirakmaIsareti()
    private let panel: NSPanel
    private let kutu = NSView()
    private let yazi = NSTextField(labelWithString: "")

    private init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: true)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.animationBehavior = .none
        kutu.wantsLayer = true
        kutu.layer?.cornerRadius = 8
        kutu.layer?.backgroundColor = NSColor(tinuxHex: 0x273d4c, alfa: 0.45).cgColor
        kutu.layer?.borderColor = NSColor(tinuxHex: 0x6d96b4, alfa: 0.9).cgColor
        kutu.layer?.borderWidth = 1.5
        yazi.font = .systemFont(ofSize: 13, weight: .semibold)
        yazi.textColor = NSColor(tinuxHex: 0xe0e0e0)
        yazi.alignment = .center
        kutu.addSubview(yazi)
        panel.contentView = kutu
    }

    /// Ekran noktasına göre işareti güncelle; altta bölme yoksa gizle.
    func goster(_ p: NSPoint) {
        guard let (_, r) = TinuxAcici.yuzeyAltinda(p) else { gizle(); return }
        let yer = Yer(bolge: TinuxAcici.bolge(p, r))
        let yarim: NSRect
        switch yer {
        case .sag: yarim = NSRect(x: r.midX, y: r.minY, width: r.width / 2, height: r.height)
        case .sol: yarim = NSRect(x: r.minX, y: r.minY, width: r.width / 2, height: r.height)
        case .ust: yarim = NSRect(x: r.minX, y: r.midY, width: r.width, height: r.height / 2)
        default: yarim = NSRect(x: r.minX, y: r.minY, width: r.width, height: r.height / 2)
        }
        let f = yarim.insetBy(dx: 4, dy: 4)
        if panel.frame != f { panel.setFrame(f, display: true) }
        yazi.stringValue = yer.ad
        yazi.sizeToFit()
        yazi.frame.origin = NSPoint(x: (f.width - yazi.frame.width) / 2, y: (f.height - yazi.frame.height) / 2)
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    func gizle() { if panel.isVisible { panel.orderOut(nil) } }
}
