// Tinux iOS: okuma görünümü. Claude oturumunda konuşma (transkriptten, yerel metin: sarılır,
// doğal kaydırılır, seçilir, Dinamik Yazı'ya uyar); öbür oturumlarda bölmenin metni. Altta yerel
// yazı alanı ve hızlı tuşlar; gönderilen metin tmux'a doğrudan gider (istemci bağlanmaz).
import PhotosUI
import SwiftUI
import UIKit

struct OkumaGorunumu: View {
    @ObservedObject var o: OkumaOturumu
    let makine: String
    let oturumAdi: String
    /// nil: salt-okunur (alt ajan).
    var gorselSec: Binding<PhotosPickerItem?>?
    @Binding var taslak: String
    let not: String?
    let geri: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            if o.durum == "waiting", o.hedef != nil { bekleyenKart }
            icerik
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color(uiColor: Baglanti.ortak.ton(makine).terminalZemin).ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if o.hedef != nil {
                GirdiBalonlari(o: o, taslak: $taslak, gorselSec: gorselSec, bekliyor: o.durum == "waiting")
            }
        }
        .overlay(alignment: .top) {
            if let m = durumMetni ?? not { DurumHapi(metin: m, donuyor: durumMetni != nil) }
        }
        .overlay {
            if case .bitti(let m) = o.hal { BittiKarti(metin: m, geri: geri) { o.yenidenBaslat() } }
            else if case .hata(let m) = o.hal { BittiKarti(metin: m, geri: geri) { o.yenidenBaslat() } }
        }
        .animation(.easeOut(duration: 0.2), value: o.hal)
        .animation(.easeOut(duration: 0.2), value: o.durum)
    }

    @ViewBuilder
    private var icerik: some View {
        switch o.gorunen {
        case .sohbet: SohbetListesi(o: o, makine: makine, oturumAdi: oturumAdi)
        case .ekran: EkranMetni(satirlar: o.satirlar, zemin: Baglanti.ortak.ton(makine).terminalZemin)
        case .belirsiz: Color.clear
        }
    }

    private var durumMetni: String? {
        switch o.hal {
        case .baglaniyor: return String(localized: "Connecting…")
        case .yenidenBaglaniyor(let m):
            return m.map { String(localized: "Reconnecting · \($0)") } ?? String(localized: "Reconnecting…")
        default: return nil
        }
    }

    /// Claude onay ya da cevap bekliyor: ekrandaki kutunun metni (turuncuya çekilmiş cam kart).
    private var bekleyenKart: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Waiting for you", systemImage: "hand.raised.fill")
                .font(.subheadline.bold()).foregroundStyle(Tema.turuncu)
            if let k = o.kutu, !k.isEmpty {
                // Kısa kutu kendi boyunda; uzunsa 220 pt'te kayar (sonu görünür).
                if k.split(separator: "\n", omittingEmptySubsequences: false).count <= 12 {
                    ScrollView(.horizontal, showsIndicators: false) { kutuMetni(k) }
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    ScrollView([.vertical, .horizontal], showsIndicators: false) { kutuMetni(k) }
                        .defaultScrollAnchor(.bottomLeading)
                        .frame(height: 220)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular.tint(Tema.turuncu.opacity(0.16)), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.horizontal, 12).padding(.top, 4).padding(.bottom, 6)
        .accessibilityElement(children: .combine)
    }

    private func kutuMetni(_ k: String) -> some View {
        Text(k).font(.system(.caption, design: .monospaced)).foregroundStyle(Tema.metin)
            .fixedSize().textSelection(.enabled)
    }
}

// MARK: konuşma

struct SohbetListesi: View {
    @ObservedObject var o: OkumaOturumu
    let makine: String
    let oturumAdi: String
    @State private var konum = ScrollPosition(edge: .bottom)
    @State private var altta = true
    @State private var acik: Set<String> = []

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if o.gecmisVar {
                    HStack {
                        Spacer()
                        ProgressView().controlSize(.small)
                        Text("Loading earlier messages…").font(.footnote).foregroundStyle(Tema.soluk)
                        Spacer()
                    }
                    .padding(.vertical, 8)
                    .onAppear { Task { await eskiYukle() } }
                }
                ForEach(o.ogeler) { g in
                    OgeSatiri(g: g, makine: makine, oturumAdi: oturumAdi, acik: acik.contains(g.id)) {
                        if acik.contains(g.id) { acik.remove(g.id) } else { acik.insert(g.id) }
                    }
                    // Yatay boşluk satırın kendisinde: satırlar tam genişlikte kalır, eski iletiler
                    // eklenince scrollTo(id:) içeriği yana kaydırmaz.
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .id(g.id)
                }
                if o.ogeler.isEmpty, o.hal == .bagli {
                    Text("No messages yet.").font(.subheadline).foregroundStyle(Tema.soluk)
                        .frame(maxWidth: .infinity).padding(.top, 40)
                }
            }
            .padding(.vertical, 12)
            .scrollTargetLayout()
        }
        .scrollPosition($konum)
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .scrollDismissesKeyboard(.interactively)
        .onScrollGeometryChange(for: Bool.self) { g in
            #if DEBUG
            TinuxDeneme.geometri = "off=\(Int(g.contentOffset.y)) cont=\(Int(g.containerSize.height)) vis=\(Int(g.visibleRect.minY))-\(Int(g.visibleRect.maxY)) size=\(Int(g.contentSize.height)) ins=\(Int(g.contentInsets.top))/\(Int(g.contentInsets.bottom))"
            #endif
            return g.visibleRect.maxY >= g.contentSize.height - 60
        } action: { _, yeni in
            altta = yeni
            if yeni { o.yeniGoruldu() }
        }
        // Klavye açılınca alttaysa altta kal. Kenar konumu (.bottom) klavye boşluğunu iki kez sayıp
        // içeriği boşluğa kaydırıyordu (ölçüm: içerik 580, kaydırma 478); son iletiye göre kaydır.
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
            guard altta, let son = o.ogeler.last?.id else { return }
            withAnimation(.easeOut(duration: 0.2)) { konum.scrollTo(id: son, anchor: .bottom) }
        }
        .onChange(of: o.yeniSayac) { _, n in
            guard n > 0, altta else { return }
            o.yeniGoruldu()
            withAnimation(.easeOut(duration: 0.2)) { konum.scrollTo(edge: .bottom) }
        }
        .overlay(alignment: .bottomTrailing) {
            if !altta {
                Button {
                    o.yeniGoruldu()
                    withAnimation(.easeOut(duration: 0.25)) { konum.scrollTo(edge: .bottom) }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.down")
                        if o.yeniSayac > 0 { Text("New messages") }
                    }
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 4).frame(minHeight: 32)
                    .foregroundStyle(Tema.metin)
                }
                .buttonStyle(.glass)
                .tint(o.yeniSayac > 0 ? Tema.mavi : nil)
                .padding(14)
                .accessibilityLabel(Text(o.yeniSayac > 0 ? "New messages" : "Scroll to bottom"))
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: altta)
    }

    /// Eski iletiler eklenince görünen ileti yerinde kalsın.
    private func eskiYukle() async {
        let ilk = o.ogeler.first?.id
        await o.gecmisYukle()
        if let ilk { konum.scrollTo(id: ilk, anchor: .topLeading) }
    }
}

struct OgeSatiri: View {
    let g: Oge
    let makine: String
    let oturumAdi: String
    let acik: Bool
    let degistir: () -> Void

    var body: some View {
        switch g.t {
        case "kullanici":
            VStack(alignment: .trailing, spacing: 4) {
                MdGorunum(bloklar: g.bloklar)
                if let n = g.g, n > 0 {
                    Label(String(localized: "\(n) image(s)"), systemImage: "photo").font(.caption).foregroundStyle(Tema.soluk)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Tema.secim))
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.leading, 36)
            .textSelection(.enabled)
        case "metin":
            MdGorunum(bloklar: g.bloklar)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        case "ajan":
            ajanSatiri
        case "sinir":
            HStack {
                Rectangle().fill(Tema.cizgi).frame(height: 1)
                Text("context compacted").font(.caption).foregroundStyle(Tema.soluk)
                Rectangle().fill(Tema.cizgi).frame(height: 1)
            }
        default:
            aracSatiri
        }
    }

    private var aracSatiri: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: degistir) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: acik ? "chevron.down" : "chevron.right")
                        .font(.caption2.weight(.bold)).foregroundStyle(Tema.soluk).frame(width: 12)
                    Text(g.n ?? "?").font(.footnote.weight(.semibold)).foregroundStyle(g.hata == true ? Tema.kirmizi : Tema.turuncu)
                    Text(g.oz ?? "").font(.footnote).foregroundStyle(Tema.soluk).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 0)
                    if g.sn == nil { ProgressView().controlSize(.mini) }
                }
                .frame(minHeight: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(Text(acik ? "Collapse" : "Expand"))
            if acik {
                VStack(alignment: .leading, spacing: 6) {
                    if let a = g.ay, !a.isEmpty { kutu(a) }
                    if let s = g.sn, !s.isEmpty { kutu(s, hata: g.hata == true) }
                }
                .padding(.leading, 18)
                .textSelection(.enabled)
            }
        }
    }

    private func kutu(_ s: String, hata: Bool = false) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            Text(s).font(.system(.caption, design: .monospaced))
                .foregroundStyle(hata ? Tema.kirmizi : Tema.metin.opacity(0.85))
                .padding(8).fixedSize()
        }
        .frame(maxHeight: 260)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.black.opacity(0.3)))
    }

    @ViewBuilder
    private var ajanSatiri: some View {
        let icerik = HStack(spacing: 8) {
            Image(systemName: "person.2.fill").font(.footnote).foregroundStyle(Tema.mavi)
            VStack(alignment: .leading, spacing: 2) {
                Text(g.oz ?? "").font(.footnote.weight(.semibold)).foregroundStyle(Tema.metin).lineLimit(2)
                Text(g.tur?.isEmpty == false ? g.tur! : String(localized: "sub-agent")).font(.caption).foregroundStyle(Tema.soluk)
            }
            Spacer(minLength: 0)
            if g.a != nil { Image(systemName: "chevron.right").font(.caption).foregroundStyle(Tema.soluk) }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .frame(minHeight: 44)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Tema.mavi.opacity(0.4)))
        if let a = g.a {
            NavigationLink(value: Hedef.ajan(Ajan(id: a, parent: nil, desc: g.oz ?? "", type: g.tur ?? "",
                                                   state: "running", background: nil, started: 0, ended: nil),
                                              makine: makine, oturum: oturumAdi)) { icerik }
                .buttonStyle(.plain)
        } else {
            icerik
        }
    }
}

// MARK: bölme metni (shell, codex, agy…)

struct EkranMetni: UIViewRepresentable {
    let satirlar: [String]
    let zemin: UIColor

    func makeUIView(context: Context) -> UITextView {
        let v = UITextView()
        v.isEditable = false
        v.isSelectable = true
        v.backgroundColor = zemin
        v.textContainerInset = UIEdgeInsets(top: 10, left: 8, bottom: 10, right: 8)
        v.alwaysBounceVertical = true
        v.keyboardDismissMode = .interactive
        v.adjustsFontForContentSizeCategory = true
        v.dataDetectorTypes = []
        v.textContainer.lineBreakMode = .byCharWrapping
        return v
    }

    func updateUIView(_ v: UITextView, context: Context) {
        context.coordinator.guncelle(v, satirlar)
    }

    func makeCoordinator() -> Koordinator { Koordinator() }

    @MainActor
    final class Koordinator {
        private var gosterilen: [String] = []
        private var uzunluklar: [Int] = []
        private var boy: CGFloat = 0

        func guncelle(_ v: UITextView, _ yeni: [String]) {
            let olcu = UIFontMetrics(forTextStyle: .footnote).scaledValue(for: 13)
            let font = UIFont.monospacedSystemFont(ofSize: olcu, weight: .regular)
            let kalin = UIFont.monospacedSystemFont(ofSize: olcu, weight: .bold)
            if olcu != boy { gosterilen = []; uzunluklar = []; v.textStorage.setAttributedString(NSAttributedString()); boy = olcu }
            guard yeni != gosterilen else { return }
            let alttaydi = v.contentOffset.y + v.bounds.height >= v.contentSize.height - 40 || gosterilen.isEmpty
            var n = 0
            let m = min(yeni.count, gosterilen.count)
            while n < m, yeni[n] == gosterilen[n] { n += 1 }
            let bas = uzunluklar.prefix(n).reduce(0, +)
            let ek = NSMutableAttributedString()
            var yeniUzunluklar = Array(uzunluklar.prefix(n))
            // Her satır kendi "\n"iyle: belgenin sonunda bir boş satır kalır, hesap basit kalır.
            for s in yeni[n...] {
                let a = NSMutableAttributedString(attributedString: Ansi.satir(s, font: font, kalin: kalin, on: Tema.terminalMetin))
                a.append(NSAttributedString(string: "\n", attributes: [.font: font]))
                yeniUzunluklar.append(a.length)
                ek.append(a)
            }
            let ts = v.textStorage
            ts.beginEditing()
            ts.replaceCharacters(in: NSRange(location: bas, length: ts.length - bas), with: ek)
            ts.endEditing()
            gosterilen = yeni
            uzunluklar = yeniUzunluklar
            if alttaydi {
                v.layoutIfNeeded()
                let y = max(0, v.contentSize.height - v.bounds.height + v.adjustedContentInset.bottom)
                v.setContentOffset(CGPoint(x: 0, y: y), animated: false)
            }
        }
    }
}

// MARK: yazı alanı

/// Alt üç balon: sol hızlı tuşlar, orta yazı alanı, sağ gönder. Hızlı tuşlar (esc, ⇧tab, oklar, ⏎,
/// 1/2/3, görsel) sol balonla açılan cam bir sıra; Claude onay beklerken kendiliğinden açık.
struct GirdiBalonlari: View {
    @ObservedObject var o: OkumaOturumu
    @Binding var taslak: String
    var gorselSec: Binding<PhotosPickerItem?>?
    let bekliyor: Bool
    @FocusState private var odak: Bool
    @State private var tuslarAcik = false
    @State private var hata: String?

    private var siraGorunur: Bool { tuslarAcik || bekliyor }

    var body: some View {
        VStack(spacing: 8) {
            if let hata {
                Text(hata).font(.caption).foregroundStyle(Tema.kirmizi)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .glassEffect(Balon.cam, in: .capsule)
            }
            if siraGorunur { tusSirasi.transition(.move(edge: .bottom).combined(with: .opacity)) }
            UcBalon {
                YuvarlakBalon(simge: siraGorunur ? "chevron.down" : "command",
                              erisim: siraGorunur ? "Hide quick keys" : "Quick keys",
                              vurgulu: tuslarAcik, renk: Tema.secim) {
                    withAnimation(.snappy(duration: 0.25)) { tuslarAcik.toggle() }
                }
                .disabled(bekliyor && !tuslarAcik)
            } orta: {
                TextField("Message", text: $taslak, axis: .vertical)
                    .lineLimit(1...6)
                    .focused($odak)
                    .foregroundStyle(Tema.metin)
                    .padding(.horizontal, 16).padding(.vertical, 11)
                    .frame(minHeight: Balon.boy)
                    .glassEffect(Balon.cam.interactive(), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .accessibilityLabel(Text("Message"))
            } sag: {
                YuvarlakBalon(simge: "arrow.up", erisim: "Send", vurgulu: !taslak.isEmpty) { gonder() }
                    .disabled(taslak.isEmpty || o.gonderiliyor)
            }
        }
        .task {
            if Demo.var_("-demoKlavye") { try? await Task.sleep(for: .seconds(1)); odak = true }
        }
    }

    private var tusSirasi: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            GlassEffectContainer(spacing: 6) {
                HStack(spacing: 6) {
                    tus("esc", "Escape", erisim: "Escape")
                    tus("⇧tab", "BTab", erisim: "Back tab")
                    tus(nil, "Up", simge: "arrow.up", erisim: "Up")
                    tus(nil, "Down", simge: "arrow.down", erisim: "Down")
                    tus(nil, "Enter", simge: "return", erisim: "Enter")
                    tus("1", "1", harfi: true, erisim: "1")
                    tus("2", "2", harfi: true, erisim: "2")
                    tus("3", "3", harfi: true, erisim: "3")
                    if let gorselSec {
                        PhotosPicker(selection: gorselSec, matching: .images, photoLibrary: .shared()) {
                            Group {
                                if o.gonderiliyor { ProgressView() } else { Image(systemName: "photo") }
                            }
                            .frame(minWidth: 24, minHeight: 32)
                        }
                        .buttonStyle(.glass)
                        .disabled(o.gonderiliyor)
                        .accessibilityLabel(Text("Send a photo or screenshot"))
                    }
                    if odak {
                        Button { odak = false } label: {
                            Image(systemName: "keyboard.chevron.compact.down").frame(minWidth: 24, minHeight: 32)
                        }
                        .buttonStyle(.glass)
                        .accessibilityLabel(Text("Hide keyboard"))
                    }
                }
                .padding(.horizontal, 12)
                .foregroundStyle(Tema.metin)
            }
        }
        .scrollClipDisabled()
    }

    private func tus(_ baslik: String?, _ ad: String, simge: String? = nil, harfi: Bool = false,
                     erisim: LocalizedStringKey) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            Task { hata = await o.tus(ad, harfi: harfi) }
        } label: {
            Group {
                if let baslik { Text(baslik).font(.system(.subheadline, design: .monospaced).weight(.medium)) }
                else if let simge { Image(systemName: simge) }
            }
            .frame(minWidth: 24, minHeight: 32)
        }
        .buttonStyle(.glass)
        .accessibilityLabel(Text(erisim))
    }

    private func gonder() {
        let m = taslak
        guard !m.isEmpty else { return }
        o.gonderiliyor = true
        Task {
            let h = await o.gonder(m)
            o.gonderiliyor = false
            hata = h
            if h == nil, taslak == m { taslak = "" }
        }
    }
}
