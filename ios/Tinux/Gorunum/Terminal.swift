// Tinux iOS: gerçek terminal (SwiftTerm, MIT) + ssh PTY kanalı. Oturum ekranı `tmux attach`,
// alt ajan ekranı salt-okunur `ajan.py` çalıştırır. Bağlantı koparsa (arka plan, ağ değişimi)
// ön plandayken kendiliğinden yeniden bağlanır; tmux oturumu makinede yaşadığı için kaybolmaz.
import SwiftTerm
import SwiftUI
import UIKit

/// Salt-okunur kipte klavye açılmaz (alt ajan izleyici).
final class TinuxTerminalGorunumu: TerminalView {
    var saltOkunur = false
    var zeminHex: UInt32 = 0x111216
    var zemin: UIColor { UIColor(tinuxHex: zeminHex) }
    override var canBecomeFirstResponder: Bool { saltOkunur ? false : super.canBecomeFirstResponder }

    /// Renkler görünüm pencereye girince (yeniden) uygulanır: kurulumda verilen zemin, ilk
    /// yerleşimde SwiftTerm'ün varsayılanıyla eziliyordu.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        nativeForegroundColor = Tema.terminalMetin
        nativeBackgroundColor = zemin
        // draw(_:) önce temizliyor; opak görünümde temizlenen alan siyah çıkıyordu.
        isOpaque = false
        layer.isOpaque = false
        renkleriKur()
        setNeedsDisplay()
    }

    /// Varsayılan ön/arka plan rengi, terminalin kendi diliyle (OSC 10/11): çizici bunu kullanıyor.
    func renkleriKur() {
        feed(text: "\u{1b}]10;#e0e0e0\u{1b}\\\u{1b}]11;#" + String(format: "%06x", zeminHex) + "\u{1b}\\")
    }
}

@MainActor
final class TerminalOturumu: NSObject, ObservableObject, TerminalViewDelegate {
    enum Hal: Equatable {
        case baglaniyor
        case bagli
        case yenidenBaglaniyor(String?)
        case bitti(String)
        case hata(String)
    }

    @Published private(set) var hal: Hal = .baglaniyor
    @Published var gonderiliyor = false

    let gorunum: TinuxTerminalGorunumu
    let saltOkunur: Bool
    let makine: String
    private let komutUret: (MakineBaglantisi) -> String?
    private var kanal: PTYKanali?
    private var gorev: Task<Void, Never>?
    /// Bağlantı kurulunca (ilk kez ya da yeniden) çağrılır; tmux oturumunda sıra kaydı için.
    var baglaninca: (() -> Void)?

    init(makine: String, saltOkunur: Bool, komut: @escaping (MakineBaglantisi) -> String?) {
        self.makine = makine
        self.saltOkunur = saltOkunur
        komutUret = komut
        gorunum = TinuxTerminalGorunumu(frame: CGRect(x: 0, y: 0, width: 390, height: 600))
        super.init()
        let ton = Baglanti.ortak.ton(makine)
        gorunum.zeminHex = ton.terminalZeminHex
        gorunum.saltOkunur = saltOkunur
        gorunum.terminalDelegate = self
        gorunum.nativeBackgroundColor = gorunum.zemin
        gorunum.nativeForegroundColor = Tema.terminalMetin
        gorunum.backgroundColor = gorunum.zemin
        gorunum.isOpaque = false
        gorunum.layer.isOpaque = false
        gorunum.contentInsetAdjustmentBehavior = .never
        gorunum.keyboardAppearance = .dark
        // Tek parmakla kaydırma tmux'a fare tekerleği olarak gitmesin: Mac'teki görüntüyü de
        // kaydırıyordu. Kaydırma yereldir; geçmiş için okuma görünümü.
        gorunum.allowMouseReporting = false
        yaziBoyunuUygula()
        if !saltOkunur {
            gorunum.inputAccessoryView = TusSeridi(terminal: gorunum, zemin: ton.tusZemini)
        }
    }

    func yaziBoyunuUygula() {
        let b = CGFloat(Baglanti.ortak.yaziBoyu)
        gorunum.font = UIFont.monospacedSystemFont(ofSize: b, weight: .regular)
    }

    var boyut: (Int, Int) {
        let d = gorunum.terminalStateSnapshot().dimensions
        return (d.cols, d.rows)
    }

    // MARK: yaşam döngüsü

    func basla() {
        guard gorev == nil else { return }
        gorev = Task { [weak self] in
            await self?.dongu()
            self?.gorev = nil
        }
    }

    func bitir() {
        gorev?.cancel()
        gorev = nil
        kanal?.kapat()
        kanal = nil
    }

    /// Bitmiş/hatalı oturumda "yeniden bağlan".
    func yenidenBaslat() {
        bitir()
        basla()
    }

    /// Deneme: bağlantıyı (tüm ssh'yi değil, yalnız bu kanalı) koparmak için.
    func kanaliKopar() { kanal?.kapat() }

    private func dongu() async {
        if Baglanti.ortak.demo {
            gorunum.renkleriKur()
            gorunum.feed(text: Demo.terminal)
            hal = .bagli
            return
        }
        var bekleme = 0.5
        var ilk = true
        let mb = Baglanti.ortak.makine(makine)
        while !Task.isCancelled {
            while !Baglanti.ortak.onPlanda {
                try? await Task.sleep(for: .milliseconds(250))
                if Task.isCancelled { return }
            }
            guard Baglanti.ortak.kayit(makine) != nil else {
                hal = .hata(String(localized: "This machine was removed."))
                return
            }
            guard let komut = komutUret(mb) else {
                hal = .hata(String(localized: "Could not prepare the command"))
                return
            }
            do {
                hal = ilk ? .baglaniyor : .yenidenBaglaniyor(nil)
                let s = try await mb.baglanti()
                if Task.isCancelled { return }
                // Yeniden bağlanmada ekran sıfırlanır; tmux bağlanınca tamamını yeniden çizer.
                if !ilk {
                    gorunum.feed(text: "\u{1b}c")
                    gorunum.renkleriKur()
                }
                let (c, r) = boyut
                let k = try await s.pty(komut, sutun: c, satir: r) { [weak self] d in
                    let bayt = [UInt8](d)
                    DispatchQueue.main.async { self?.gorunum.feed(byteArray: bayt[...]) }
                }
                if Task.isCancelled { k.kapat(); return }
                kanal = k
                hal = .bagli
                bekleme = 0.5
                ilk = false
                baglaninca?()
                // Kanal açılırken görünüm boyu değişmiş olabilir.
                let (c2, r2) = boyut
                if (c2, r2) != (c, r) { k.boyut(sutun: c2, satir: r2) }
                try? await k.kapanis.get()
                kanal = nil
                if Task.isCancelled { return }
                if let kod = k.cikisKodu, Baglanti.ortak.onPlanda {
                    hal = .bitti(kod == 0 ? String(localized: "You left the session.")
                                 : String(localized: "Connection ended (exit \(kod)). The session may have closed."))
                    return
                }
                hal = .yenidenBaglaniyor(nil)
            } catch {
                if Task.isCancelled { return }
                let m = Baglanti.okunur(error)
                if let h = error as? SSHHata {
                    switch h {
                    case .kimlikReddedildi, .sunucuAnahtariBilinmiyor, .sunucuAnahtariDegisti:
                        hal = .hata(m)
                        return
                    default: break
                    }
                }
                hal = .yenidenBaglaniyor(m)
            }
            try? await Task.sleep(for: .seconds(bekleme))
            bekleme = min(bekleme * 2, 8)
        }
    }

    /// Terminale metin yapıştır (uygulama istiyorsa köşeli yapıştırma ile).
    func yapistir(_ metin: String) {
        gorunum.pasteText(metin)
    }

    // MARK: TerminalViewDelegate

    nonisolated func send(source: TerminalView, data: ArraySlice<UInt8>) {
        let d = Data(data)
        MainActor.assumeIsolated {
            guard !saltOkunur else { return }
            kanal?.yaz(d)
        }
    }

    nonisolated func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        MainActor.assumeIsolated { kanal?.boyut(sutun: newCols, satir: newRows) }
    }

    nonisolated func setTerminalTitle(source: TerminalView, title: String) {}
    nonisolated func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    nonisolated func scrolled(source: TerminalView, position: Double) {}
    nonisolated func requestOpenLink(source: TerminalView, link: String, params: [String: String]) {
        guard let u = URL(string: link), ["http", "https"].contains(u.scheme ?? "") else { return }
        DispatchQueue.main.async { UIApplication.shared.open(u) }
    }
    nonisolated func bell(source: TerminalView) {
        DispatchQueue.main.async { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    }
    nonisolated func clipboardCopy(source: TerminalView, content: Data) {
        if let s = String(data: content, encoding: .utf8) {
            DispatchQueue.main.async { UIPasteboard.general.string = s }
        }
    }
    nonisolated func clipboardRead(source: TerminalView) -> Data? { nil }
    nonisolated func iTermContent(source: TerminalView, content: ArraySlice<UInt8>) {}
    nonisolated func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
    nonisolated func progressReport(source: TerminalView, report: Terminal.ProgressReport) {}
    nonisolated func notification(source: TerminalView, title: String, body: String) {}
}

/// SwiftUI kabı: görünüm oturumun malıdır (yeniden çizimde yeniden yaratılmaz).
struct TerminalKabi: UIViewRepresentable {
    let oturum: TerminalOturumu

    func makeUIView(context: Context) -> TinuxTerminalGorunumu { oturum.gorunum }
    func updateUIView(_ v: TinuxTerminalGorunumu, context: Context) {}
}

// MARK: klavye üstü tuş şeridi

/// esc, tab, ⇧tab, ctrl, oklar, /, yapıştır (+ klavyeyi kapat). Dokunma hedefleri 44 pt.
final class TusSeridi: UIInputView, UIInputViewAudioFeedback {
    var enableInputClicksWhenVisible: Bool { true }
    private weak var terminal: TerminalView?
    private var ctrlDugmesi: UIButton?
    private var tekrar: Timer?
    private var tekrarBasla: DispatchWorkItem?

    private let zemin: UIColor

    init(terminal: TerminalView, zemin: UIColor) {
        self.terminal = terminal
        self.zemin = zemin
        super.init(frame: CGRect(x: 0, y: 0, width: 390, height: 52), inputViewStyle: .default)
        allowsSelfSizing = true
        backgroundColor = .clear
        kur()
        NotificationCenter.default.addObserver(self, selector: #selector(ctrlSifirlandi),
                                               name: .terminalViewControlModifierReset, object: terminal)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: 52) }

    private func kur() {
        let kaydirma = UIScrollView()
        kaydirma.showsHorizontalScrollIndicator = false
        kaydirma.translatesAutoresizingMaskIntoConstraints = false
        addSubview(kaydirma)
        let yigin = UIStackView()
        yigin.axis = .horizontal
        yigin.spacing = 6
        yigin.translatesAutoresizingMaskIntoConstraints = false
        kaydirma.addSubview(yigin)
        NSLayoutConstraint.activate([
            kaydirma.leadingAnchor.constraint(equalTo: safeAreaLayoutGuide.leadingAnchor),
            kaydirma.trailingAnchor.constraint(equalTo: safeAreaLayoutGuide.trailingAnchor),
            kaydirma.topAnchor.constraint(equalTo: topAnchor),
            kaydirma.bottomAnchor.constraint(equalTo: bottomAnchor),
            yigin.leadingAnchor.constraint(equalTo: kaydirma.contentLayoutGuide.leadingAnchor, constant: 8),
            yigin.trailingAnchor.constraint(equalTo: kaydirma.contentLayoutGuide.trailingAnchor, constant: -8),
            yigin.topAnchor.constraint(equalTo: kaydirma.contentLayoutGuide.topAnchor, constant: 2),
            yigin.bottomAnchor.constraint(equalTo: kaydirma.contentLayoutGuide.bottomAnchor, constant: -2),
            yigin.heightAnchor.constraint(equalTo: kaydirma.frameLayoutGuide.heightAnchor, constant: -4),
        ])
        yigin.addArrangedSubview(dugme("esc", erisim: String(localized: "Escape")) { [weak self] in self?.gonder([0x1b]) })
        yigin.addArrangedSubview(dugme("tab", erisim: String(localized: "Tab")) { [weak self] in self?.gonder([0x09]) })
        yigin.addArrangedSubview(dugme("⇧tab", erisim: String(localized: "Back tab")) { [weak self] in self?.gonder([0x1b, 0x5b, 0x5a]) })
        let ctrl = dugme("ctrl", erisim: String(localized: "Control")) { [weak self] in self?.ctrlDegistir() }
        ctrlDugmesi = ctrl
        yigin.addArrangedSubview(ctrl)
        yigin.addArrangedSubview(okDugmesi("arrow.left", String(localized: "Left")) { $0.sendKeyLeft() })
        yigin.addArrangedSubview(okDugmesi("arrow.up", String(localized: "Up")) { $0.sendKeyUp() })
        yigin.addArrangedSubview(okDugmesi("arrow.down", String(localized: "Down")) { $0.sendKeyDown() })
        yigin.addArrangedSubview(okDugmesi("arrow.right", String(localized: "Right")) { $0.sendKeyRight() })
        yigin.addArrangedSubview(dugme("/", erisim: String(localized: "Slash")) { [weak self] in self?.gonder([0x2f]) })
        yigin.addArrangedSubview(dugme(nil, simge: "doc.on.clipboard", erisim: String(localized: "Paste")) { [weak self] in
            self?.terminal?.paste(nil)
        })
        yigin.addArrangedSubview(dugme(nil, simge: "keyboard.chevron.compact.down", erisim: String(localized: "Hide keyboard")) {
            [weak self] in _ = self?.terminal?.resignFirstResponder()
        })
    }

    private func dugme(_ baslik: String?, simge: String? = nil, erisim: String,
                       _ eylem: @escaping () -> Void) -> UIButton {
        // Balon dili: cam kapsül (seçili ctrl: belirgin cam).
        func yapi(_ secili: Bool) -> UIButton.Configuration {
            var y = secili ? UIButton.Configuration.prominentGlass() : UIButton.Configuration.glass()
            y.baseForegroundColor = UIColor(tinuxHex: 0xe0e0e0)
            if secili { y.baseBackgroundColor = UIColor(tinuxHex: 0x6d96b4) }
            y.cornerStyle = .capsule
            y.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 12, bottom: 0, trailing: 12)
            if let baslik {
                var a = AttributedString(baslik)
                a.font = UIFont.monospacedSystemFont(ofSize: 15, weight: .medium)
                y.attributedTitle = a
            }
            if let simge { y.image = UIImage(systemName: simge) }
            return y
        }
        let b = UIButton(configuration: yapi(false), primaryAction: UIAction { _ in
            UIDevice.current.playInputClick()
            eylem()
        })
        b.accessibilityLabel = erisim
        b.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        b.configurationUpdateHandler = { b in b.configuration = yapi(b.isSelected) }
        return b
    }

    /// Basılı tutunca tekrarlayan ok tuşu.
    private func okDugmesi(_ simge: String, _ erisim: String, _ tus: @escaping (TerminalView) -> Void) -> UIButton {
        let b = dugme(nil, simge: simge, erisim: erisim) {}
        b.removeTarget(nil, action: nil, for: .allEvents)
        b.addAction(UIAction { [weak self] _ in
            guard let self, let t = self.terminal else { return }
            UIDevice.current.playInputClick()
            tus(t)
            let is_ = DispatchWorkItem { [weak self] in
                self?.tekrar = Timer.scheduledTimer(withTimeInterval: 0.09, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated {
                        if let t = self?.terminal { tus(t) }
                    }
                }
            }
            self.tekrarBasla = is_
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: is_)
        }, for: .touchDown)
        b.addAction(UIAction { [weak self] _ in self?.tekrariDurdur() },
                    for: [.touchUpInside, .touchUpOutside, .touchCancel])
        return b
    }

    private func tekrariDurdur() {
        tekrarBasla?.cancel()
        tekrar?.invalidate()
        tekrar = nil
    }

    private func gonder(_ b: [UInt8]) { terminal?.send(b) }

    private func ctrlDegistir() {
        guard let t = terminal else { return }
        t.controlModifier.toggle()
        ctrlDugmesi?.isSelected = t.controlModifier
    }

    @objc private func ctrlSifirlandi() { ctrlDugmesi?.isSelected = false }
}
