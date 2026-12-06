// Tinux iOS: oturum ekranı ve alt ajan ekranı. Varsayılan okuma görünümü (OkumaGorunumu: yerel metin,
// tmux'a istemci bağlanmaz); sağ üstteki düğmeyle terminal (tmux attach, SwiftTerm). Seçim oturum
// türüne göre hatırlanır.
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct OturumEkrani: View {
    let makine: String
    let hedef: String
    let baslik: String
    let arac: String
    @StateObject private var okuma: OkumaOturumu
    /// Terminal kipinde dolu (tmux attach); okuma kipinde oturuma hiçbir istemci bağlanmaz.
    @State private var t: TerminalOturumu?
    @State private var kip: OturumKipi
    @State private var secim: PhotosPickerItem?
    @State private var not: String?
    @State private var taslak = ""
    @Environment(\.dismiss) private var kapat

    init(makine: String, hedef: String, baslik: String, arac: String = "") {
        self.makine = makine
        self.hedef = hedef
        self.baslik = baslik
        self.arac = arac
        _okuma = StateObject(wrappedValue: OkumaOturumu(makine: makine, kaynak: .oturum(hedef)))
        let demoKip = Demo.arguman("-demoKip").flatMap(OturumKipi.init(rawValue:))
        _kip = State(initialValue: demoKip ?? OturumKipi.kayitli(arac))
    }

    var body: some View {
        Group {
            if kip == .terminal, let t {
                TerminalCercevesi(t: t, not: not, gorselSec: $secim) { kapat() }
            } else {
                OkumaGorunumu(o: okuma, makine: makine, oturumAdi: hedef, gorselSec: $secim,
                              taslak: $taslak, not: not) { kapat() }
            }
        }
        .navigationTitle(baslik)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                BaslikBalonu(baslik: baslik, alt: altSatir, altRenk: okuma.durum == "waiting" ? Tema.turuncu : Tema.soluk)
            }
            .sharedBackgroundVisibility(.hidden)
            ToolbarItem(placement: .topBarTrailing) {
                Button { kipSec(kip == .okuma ? .terminal : .okuma) } label: {
                    Image(systemName: kip == .okuma ? "terminal" : "text.bubble")
                }
                .accessibilityLabel(Text(kip == .okuma ? "Switch to terminal" : "Switch to reading view"))
            }
        }
        .onChange(of: secim) { _, yeni in
            guard let yeni else { return }
            secim = nil
            Task { await gorselGonder(yeni) }
        }
        .onAppear {
            TinuxDeneme.okuma = okuma
            baslat()
        }
        .onDisappear {
            okuma.bitir()
            t?.bitir()
        }
        .onReceive(NotificationCenter.default.publisher(for: .tinuxGorselGonder)) { n in
            if let d = n.object as? (Data, String) { Task { await gonder(d.0, ad: d.1) } }
        }
        .onReceive(NotificationCenter.default.publisher(for: .tinuxKipSec)) { n in
            if let k = n.object as? String, let y = OturumKipi(rawValue: k) { kipSec(y) }
        }
    }

    /// Başlık balonunun alt satırı: makine · araç (Claude beklerken "seni bekliyor").
    private var altSatir: String {
        let ad = Baglanti.ortak.etiket(makine).ad
        if okuma.durum == "waiting" { return ad + " · " + String(localized: "waiting for you") }
        return arac.isEmpty ? ad : ad + " · " + arac
    }

    private func baslat() {
        switch kip {
        case .okuma:
            t?.bitir()
            t = nil
            okuma.basla()
        case .terminal:
            okuma.bitir()
            if t == nil {
                let h = hedef
                let yeni = TerminalOturumu(makine: makine, saltOkunur: false) { $0.baglanKomutu(h) }
                let m = makine
                yeni.baglaninca = { Durum.ortak.baglandi(m, h) }
                t = yeni
            }
            t?.basla()
            TinuxDeneme.ekran = t
        }
    }

    private func kipSec(_ k: OturumKipi) {
        guard k != kip else { return }
        kip = k
        OturumKipi.kaydet(k, arac)
        baslat()
    }

    private func gorselGonder(_ oge: PhotosPickerItem) async {
        guard let veri = try? await oge.loadTransferable(type: Data.self) else {
            goster(String(localized: "Could not read the image"))
            return
        }
        let tur = oge.supportedContentTypes.first
        await gonder(veri, tur: tur)
    }

    /// Claude Code'un okuyabildiği biçim: PNG/JPEG/GIF/WebP olduğu gibi, diğerleri (HEIC) JPEG'e.
    private func gonder(_ veri: Data, tur: UTType?) async {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        let kok = "telefon-" + f.string(from: Date())
        if let tur, let uzanti = tur.preferredFilenameExtension,
           [UTType.png, .jpeg, .gif, .webP].contains(where: { tur.conforms(to: $0) }) {
            await gonder(veri, ad: kok + "." + uzanti)
        } else if let g = UIImage(data: veri), let j = g.jpegData(compressionQuality: 0.9) {
            await gonder(j, ad: kok + ".jpg")
        } else {
            goster(String(localized: "This image format can't be sent"))
        }
    }

    /// Terminal kipinde yol terminale yapıştırılır; okuma kipinde yazı alanına eklenir (gönderilmez).
    private func gonder(_ veri: Data, ad: String) async {
        t?.gonderiliyor = true
        okuma.gonderiliyor = true
        defer { t?.gonderiliyor = false; okuma.gonderiliyor = false }
        goster(String(localized: "Sending to \(Baglanti.ortak.etiket(makine).ad)…"), sure: 60)
        do {
            let yol = try await Baglanti.ortak.makine(makine).yukle(veri, ad: ad)
            let kacisli = yol.replacingOccurrences(of: " ", with: "\\ ")
            if kip == .terminal, let t {
                t.yapistir(kacisli)
            } else {
                taslak += (taslak.isEmpty || taslak.hasSuffix(" ") ? "" : " ") + kacisli + " "
            }
            goster(nil)
        } catch {
            goster(String(localized: "Could not send: \(Baglanti.okunur(error))"))
        }
    }

    private func goster(_ m: String?, sure: Double = 5) {
        not = m
        guard m != nil else { return }
        let o = m
        Task {
            try? await Task.sleep(for: .seconds(sure))
            if not == o { not = nil }
        }
    }
}

/// Alt ajan: okuma görünümü (transkript, salt-okunur) ya da eski terminal izleyici (ajan.py).
struct AjanEkrani: View {
    let makine: String
    let ajan: Ajan
    let oturum: String
    @StateObject private var okuma: OkumaOturumu
    @State private var t: TerminalOturumu?
    @State private var kip = OturumKipi.kayitli("ajan")
    @State private var taslak = ""
    @Environment(\.dismiss) private var kapat

    init(makine: String, ajan: Ajan, oturum: String) {
        self.makine = makine
        self.ajan = ajan
        self.oturum = oturum
        _okuma = StateObject(wrappedValue: OkumaOturumu(makine: makine, kaynak: .ajan(ajan.id)))
    }

    var body: some View {
        Group {
            if kip == .terminal, let t {
                TerminalCercevesi(t: t, not: nil, gorselSec: nil) { kapat() }
            } else {
                OkumaGorunumu(o: okuma, makine: makine, oturumAdi: oturum, gorselSec: nil,
                              taslak: $taslak, not: nil) { kapat() }
            }
        }
        .navigationTitle(ajan.desc.isEmpty ? ajan.type : ajan.desc)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                BaslikBalonu(baslik: ajan.desc.isEmpty ? ajan.type : ajan.desc,
                             alt: [ajan.type, String(localized: "read-only")].filter { !$0.isEmpty }.joined(separator: " · "))
            }
            .sharedBackgroundVisibility(.hidden)
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    kip = kip == .okuma ? .terminal : .okuma
                    OturumKipi.kaydet(kip, "ajan")
                    baslat()
                } label: {
                    Image(systemName: kip == .okuma ? "terminal" : "text.bubble")
                }
                .accessibilityLabel(Text(kip == .okuma ? "Switch to terminal" : "Switch to reading view"))
            }
        }
        .onAppear { TinuxDeneme.okuma = okuma; baslat() }
        .onDisappear { okuma.bitir(); t?.bitir() }
    }

    private func baslat() {
        if kip == .okuma {
            t?.bitir()
            t = nil
            okuma.basla()
        } else {
            okuma.bitir()
            if t == nil {
                let a = ajan
                t = TerminalOturumu(makine: makine, saltOkunur: true) { $0.ajanKomutu(a) }
            }
            t?.basla()
            TinuxDeneme.ekran = t
        }
    }
}

/// Terminal + bağlantı durumu katmanı. Klavye kapalıyken altta üç balon (görsel · yazmak için
/// dokun · ⏎); klavye açıkken balonlar çekilir, tuşlar klavyenin üstündeki cam sırada (TusSeridi).
struct TerminalCercevesi: View {
    @ObservedObject var t: TerminalOturumu
    let not: String?
    /// nil: salt-okunur (alt ajan): alt balon yok.
    var gorselSec: Binding<PhotosPickerItem?>?
    let geri: () -> Void
    @Environment(\.verticalSizeClass) private var dikeySinif
    @State private var klavyeAcik = false

    /// Yatayda klavye açıkken gezinme çubuğu gizlenir: terminale birkaç satır daha kalır.
    private var cubukGizli: Bool { klavyeAcik && dikeySinif == .compact }

    var body: some View {
        TerminalKabi(oturum: t)
            .toolbar(cubukGizli ? .hidden : .visible, for: .navigationBar)
            .animation(.easeOut(duration: 0.2), value: cubukGizli)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in klavyeAcik = true }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in klavyeAcik = false }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if let gorselSec, !klavyeAcik { altBalonlar(gorselSec) }
            }
            .background(Color(uiColor: t.gorunum.zemin).ignoresSafeArea())
            .overlay(alignment: .top) {
                if let m = durumMetni ?? not {
                    let donuyor: Bool = { if case .bitti = t.hal { return false }; if case .hata = t.hal { return false }; return true }()
                    DurumHapi(metin: m, donuyor: donuyor && durumMetni != nil)
                }
            }
            .overlay {
                if case .bitti(let m) = t.hal { BittiKarti(metin: m, geri: geri) { t.yenidenBaslat() } }
                else if case .hata(let m) = t.hal { BittiKarti(metin: m, geri: geri) { t.yenidenBaslat() } }
            }
            .animation(.easeOut(duration: 0.2), value: t.hal)
            .onAppear { if Demo.var_("-demoKlavye") { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { _ = t.gorunum.becomeFirstResponder() } } }
    }

    private func altBalonlar(_ secim: Binding<PhotosPickerItem?>) -> some View {
        UcBalon {
            PhotosPicker(selection: secim, matching: .images, photoLibrary: .shared()) {
                Group {
                    if t.gonderiliyor { ProgressView() } else { Image(systemName: "photo") }
                }
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Tema.metin)
                .frame(width: Balon.boy - 12, height: Balon.boy - 12)
            }
            .buttonStyle(.glass).buttonBorderShape(.circle)
            .disabled(t.gonderiliyor || t.hal != .bagli)
            .accessibilityLabel(Text("Send a photo or screenshot"))
        } orta: {
            Button { _ = t.gorunum.becomeFirstResponder() } label: {
                Label("Tap to type", systemImage: "keyboard")
                    .font(.subheadline).foregroundStyle(Tema.soluk)
                    .frame(maxWidth: .infinity, minHeight: Balon.boy - 12)
            }
            .buttonStyle(.glass)
        } sag: {
            YuvarlakBalon(simge: "return", erisim: "Enter") { t.gorunum.send([0x0d]) }
        }
    }

    private var durumMetni: String? {
        switch t.hal {
        case .baglaniyor: return String(localized: "Connecting…")
        case .yenidenBaglaniyor(let m):
            return m.map { String(localized: "Reconnecting · \($0)") } ?? String(localized: "Reconnecting…")
        default: return nil
        }
    }
}

extension Notification.Name {
    /// Deneme: (Data, ad) çiftini açık oturuma gönder (seçicinin yaptığının aynısı).
    static let tinuxGorselGonder = Notification.Name("tinux.gorselGonder")
    /// Deneme: açık oturumun kipini seç ("okuma" | "terminal").
    static let tinuxKipSec = Notification.Name("tinux.kipSec")
}
