// Tinux tarayıcısı: panelin üstündeki sayfa sekmeleri şeridi. Sakin ve küçük: kimlik (`t3`, ajanların
// `--tab` ile seçtiği ad), başlık, × (etkin sekmede ve fare üstündeyken). Tık seçer, orta tık ya da ×
// kapatır. Sekmeler sığmayınca daralır (en dar hâlinde yalnız kimlik).
import AppKit

@MainActor
final class TarayiciSekmeSeridi: NSView {
    struct Oge: Equatable {
        let no: Int
        let ad: String
        let etiket: String?
        let baslik: String
        let ipucu: String
        let etkin: Bool
        let yukleniyor: Bool
    }

    var secildi: ((Int) -> Void)?
    var kapatildi: ((Int) -> Void)?
    private var ogeler: [Oge] = []
    private var gorunumler: [TarayiciSekmeOgesi] = []

    static let enGenis: CGFloat = 170
    static let enDar: CGFloat = 30
    static let aralik: CGFloat = 2

    /// Doğrulama kancası için.
    func oge(_ i: Int) -> TarayiciSekmeOgesi? { gorunumler.indices.contains(i) ? gorunumler[i] : nil }

    override var isFlipped: Bool { true }
    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: 20) }

    func guncelle(_ yeni: [Oge]) {
        guard yeni != ogeler else { return }
        ogeler = yeni
        while gorunumler.count < yeni.count {
            let g = TarayiciSekmeOgesi()
            g.seridi = self
            addSubview(g)
            gorunumler.append(g)
        }
        while gorunumler.count > yeni.count { gorunumler.removeLast().removeFromSuperview() }
        for (g, o) in zip(gorunumler, yeni) { g.oge = o }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        let n = CGFloat(max(1, ogeler.count))
        let g = min(Self.enGenis, max(Self.enDar, ((bounds.width - Self.aralik * (n - 1)) / n).rounded(.down)))
        var x: CGFloat = 0
        for v in gorunumler {
            v.frame = NSRect(x: x, y: 0, width: g, height: bounds.height)
            v.isHidden = x + Self.enDar > bounds.width + 0.5   // sığmayan (çok sekme, dar panel)
            x += g + Self.aralik
        }
    }
}

@MainActor
final class TarayiciSekmeOgesi: NSView {
    weak var seridi: TarayiciSekmeSeridi?
    var oge: TarayiciSekmeSeridi.Oge? { didSet { yenile() } }

    private let kimlik = NSTextField(labelWithString: "")
    private let baslik = NSTextField(labelWithString: "")
    private let kapat = NSButton(image: NSImage(systemSymbolName: "xmark", accessibilityDescription: String(localized: "Close Tab")) ?? NSImage(),
                                 target: nil, action: nil)
    private var ustunde = false { didSet { if ustunde != oldValue { yenile() } } }
    private var izleme: NSTrackingArea?
    var denemeKapat: NSButton { kapat }

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 4
        kimlik.font = .monospacedSystemFont(ofSize: 10, weight: .regular)
        kimlik.lineBreakMode = .byClipping
        baslik.font = .systemFont(ofSize: 11, weight: .medium)
        baslik.lineBreakMode = .byTruncatingTail
        baslik.cell?.truncatesLastVisibleLine = true
        kapat.isBordered = false
        kapat.bezelStyle = .regularSquare
        kapat.imageScaling = .scaleProportionallyDown
        kapat.symbolConfiguration = .init(pointSize: 8, weight: .semibold)
        kapat.contentTintColor = NSColor(tinuxHex: 0xe0e0e0, alfa: 0.6)
        kapat.toolTip = String(localized: "Close Tab")
        kapat.target = self
        kapat.action = #selector(kapatBasildi)
        for v in [kimlik, baslik, kapat] as [NSView] { addSubview(v) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let h = bounds.height
        let kapatGorunur = !kapat.isHidden
        let kg: CGFloat = kapatGorunur ? 16 : 0
        kimlik.sizeToFit()
        let kw = min(kimlik.frame.width, bounds.width - 10 - kg)
        kimlik.frame = NSRect(x: 7, y: (h - kimlik.frame.height) / 2, width: max(0, kw), height: kimlik.frame.height)
        let bx = kimlik.frame.maxX + 5
        let bh = baslik.intrinsicContentSize.height
        baslik.frame = NSRect(x: bx, y: (h - bh) / 2, width: max(0, bounds.width - bx - 4 - kg), height: bh)
        baslik.isHidden = baslik.frame.width < 14
        kapat.frame = NSRect(x: bounds.width - 17, y: (h - 14) / 2, width: 14, height: 14)
    }

    private func yenile() {
        guard let o = oge else { return }
        let metin = NSColor(tinuxHex: 0xe0e0e0)
        kimlik.stringValue = o.etiket.map { "\(o.ad)·\($0)" } ?? o.ad
        kimlik.textColor = NSColor(tinuxHex: 0x67b5ed, alfa: o.etkin ? 0.85 : 0.45)
        baslik.stringValue = o.baslik
        baslik.textColor = metin.withAlphaComponent(o.etkin ? 0.85 : (ustunde ? 0.65 : 0.45))
        toolTip = o.ipucu
        layer?.backgroundColor = o.etkin ? NSColor(tinuxHex: 0x0e142b).cgColor
            : (ustunde ? NSColor.white.withAlphaComponent(0.04).cgColor : NSColor.clear.cgColor)
        // × etkin sekmede ve fare üstündeyken; çok dar sekmede yalnız etkinde.
        kapat.isHidden = !(o.etkin || (ustunde && bounds.width > 60))
        needsLayout = true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let i = izleme { removeTrackingArea(i) }
        let i = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
                               owner: self, userInfo: nil)
        addTrackingArea(i)
        izleme = i
    }

    override func mouseEntered(with event: NSEvent) { ustunde = true }
    override func mouseExited(with event: NSEvent) { ustunde = false }

    override func mouseDown(with event: NSEvent) {
        guard let o = oge else { return }
        seridi?.secildi?(o.no)
    }

    override func otherMouseUp(with event: NSEvent) {
        guard event.buttonNumber == 2, let o = oge else { return super.otherMouseUp(with: event) }
        seridi?.kapatildi?(o.no)
    }

    /// Sekmenin üstünde orta tık bırakılınca yukarıya (terminale) düşmesin.
    override func otherMouseDown(with event: NSEvent) {
        if event.buttonNumber != 2 { super.otherMouseDown(with: event) }
    }

    @objc private func kapatBasildi() {
        guard let o = oge else { return }
        seridi?.kapatildi?(o.no)
    }
}
