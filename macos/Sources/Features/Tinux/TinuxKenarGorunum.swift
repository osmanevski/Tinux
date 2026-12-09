// Tinux: the sidebar's SwiftUI content. One copy per window; data from `Durum.ortak`.
import AppKit
import SwiftUI

/// Kenar çubuğunun hangi pencerede durduğu: eylemler o pencereye gider.
final class TinuxPencereBaglami {
    weak var pencere: NSWindow?

    /// Arama alanından çıkınca klavye penceredeki terminale dönsün.
    @MainActor func klavyeyiBirak() {
        guard let c = pencere?.windowController as? BaseTerminalController,
              let y = c.focusedSurface ?? c.surfaceTree.root?.leftmostLeaf() else { return }
        Ghostty.moveFocus(to: y)
    }
}

/// Zemin: terminalin saydamlığıyla aynı.
final class TinuxGorunumAyari: ObservableObject {
    @Published var saydamlik: Double = 0.86
}

struct KenarCubugu: View {
    @ObservedObject var durum: Durum
    @ObservedObject var ayar: TinuxGorunumAyari
    let baglam: TinuxPencereBaglami
    @State private var tarayiciAcik = false
    @FocusState private var aramaOdakta: Bool

    var body: some View {
        VStack(spacing: 0) {
            ust
            aramaAlani
            ListeSecici(durum: durum)
            liste
            AltBilgi(durum: durum)
        }
        .foregroundStyle(Tema.metin)
        .background(
            Tema.kenar.opacity(ayar.saydamlik)
                .overlay(alignment: .trailing) { Rectangle().fill(Color.white.opacity(0.06)).frame(width: 1) }
                .ignoresSafeArea()
        )
        .preferredColorScheme(.dark)
        .tint(Tema.secim)
    }

    private var ust: some View {
        HStack(spacing: 6) {
            Text(Marka.ad).font(.system(size: 13, weight: .semibold))
            if durum.bekleyenSayisi > 0 {
                Text("\(durum.bekleyenSayisi)")
                    .font(.system(size: 10, weight: .bold).monospacedDigit())
                    .foregroundStyle(Tema.zemin)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Capsule().fill(Tema.turuncu))
                    .help(String(localized: "Sessions waiting for you"))
            }
            Spacer()
            Button {
                if let w = baglam.pencere { TarayiciYonetici.ortak.degistir(w) }
            } label: {
                Image(systemName: "globe").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(tarayiciAcik ? Tema.secim : Tema.metin.opacity(0.75))
                    .frame(width: 20, height: 20)
                    .background(RoundedRectangle(cornerRadius: 5).fill(tarayiciAcik ? Tema.secim.opacity(0.18) : .clear))
            }
            .buttonStyle(.plain)
            .help(tarayiciAcik ? String(localized: "Close the browser (⌥⌘B)") : String(localized: "Open the browser (⌥⌘B)"))
            .onReceive(NotificationCenter.default.publisher(for: TarayiciPanel.durumDegisti)) { _ in
                tarayiciAcik = TarayiciYonetici.ortak.acikMi(baglam.pencere)
            }
            .onAppear { tarayiciAcik = TarayiciYonetici.ortak.acikMi(baglam.pencere) }
            Menu {
                ForEach(durum.makineler, id: \.ad.rawValue) { m in
                    Button(String(localized: "New session on \(m.ad.gorunenAd)")) { durum.yeni(m.ad, pencere: baglam.pencere) }
                }
                Divider()
                Picker("Group by", selection: $durum.gruplama) {
                    Text("Status").tag(Gruplama.durum)
                    Text("Machine").tag(Gruplama.makine)
                }
                Divider()
                Button("Add a machine…") { TinuxAyarlarPenceresi.goster(.makineler, yeniMakine: true) }
                Button("Pair a phone…") { TinuxAyarlarPenceresi.goster(.telefonlar) }
                Button("Settings…") { TinuxAyarlarPenceresi.goster() }
            } label: {
                Image(systemName: "plus").font(.system(size: 12, weight: .semibold))
            } primaryAction: {
                durum.yeni(durum.yerel, pencere: baglam.pencere)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(String(localized: "New session on \(durum.yerel.gorunenAd) (menu: other machines, grouping, settings)"))
        }
        .padding(.leading, 14).padding(.trailing, 10)
        .frame(height: 34)
    }

    private var aramaAlani: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Tema.soluk)
            TextField("Search", text: $durum.arama)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($aramaOdakta)
                .onSubmit {
                    if durum.liste == .gecmis {
                        if let h = durum.sohbetGruplari.first?.satirlar.first { durum.sohbetAc(h, pencere: baglam.pencere) }
                    } else if let s = durum.duzListe.first { durum.ac(s, pencere: baglam.pencere) }
                    durum.arama = ""
                    baglam.klavyeyiBirak()
                }
                .onExitCommand {
                    durum.arama = ""
                    baglam.klavyeyiBirak()
                }
            if !durum.arama.isEmpty {
                Button { durum.arama = "" } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless).foregroundStyle(Tema.soluk)
            }
        }
        .padding(.horizontal, 8).frame(height: 26)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Tema.parca))
        .padding(.horizontal, 10).padding(.bottom, 6)
    }

    private var liste: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                if durum.liste == .gecmis {
                    GecmisListesi(durum: durum, baglam: baglam)
                } else {
                    oturumListesi
                }
            }
            .padding(.horizontal, 6).padding(.bottom, 8)
        }
        .scrollIndicators(.never)
        .onHover { durum.fareUstte = $0 }
        .overlay {
            if durum.liste == .gecmis {
                if durum.sohbetGruplari.isEmpty { GecmisBos(durum: durum) }
            } else if durum.satirlar.isEmpty {
                BosDurum(durum: durum, baglam: baglam)
            }
        }
    }

    @ViewBuilder private var oturumListesi: some View {
        ForEach(durum.gruplar) { g in
            Text(g.baslik)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(g.id == "waiting" ? Tema.turuncu : Tema.soluk)
                .padding(.leading, 10).padding(.top, 10).padding(.bottom, 2)
            ForEach(g.satirlar) { s in
                KenarSatiri(satir: s, durum: durum, baglam: baglam,
                            aciliyor: durum.acilan.contains(s.id),
                            burada: durum.buradaAcik(s), odakta: durum.odakta(s),
                            agacAcik: durum.agacAcik(s))
                    .transition(.opacity)
                if durum.agacAcik(s) {
                    ForEach(s.ajanAgaci) { d in
                        AjanSatiri(dugum: d, satir: s, durum: durum, baglam: baglam)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
            }
        }
        if !durum.satirlar.isEmpty { IlkCagri() }
    }
}

struct AltBilgi: View {
    @ObservedObject var durum: Durum
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let u = durum.uyari {
                Text(u).font(.system(size: 11)).foregroundStyle(Tema.soluk).lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            AkisDuzeni(aralik: 12, satirAraligi: 4) {
                ForEach(durum.makineler, id: \.ad.rawValue) { m in
                    let hata = durum.hatalar[m.ad]
                    HStack(spacing: 5) {
                        Group {
                            if hata == nil { Circle().fill(m.ad.ton) }
                            else { Circle().strokeBorder(Tema.soluk, lineWidth: 1.2) }
                        }
                        .frame(width: 7, height: 7)
                        Text(etiket(m.ad, hata)).font(.system(size: 11)).foregroundStyle(Tema.soluk)
                            .lineLimit(1).fixedSize()
                    }
                    .help(hata ?? "")
                }
                TinuxSurumIsareti()
                GhosttyIsareti()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .overlay(alignment: .top) { Rectangle().fill(Tema.cizgi).frame(height: 1) }
    }

    private func etiket(_ m: MakineAdi, _ hata: String?) -> String {
        guard hata != nil else { return m.gorunenAd }
        if hata == String(localized: "tmux is not installed") { return String(localized: "\(m.gorunenAd) · no tmux") }
        if let t = durum.sonBasari[m] {
            return String(localized: "\(m.gorunenAd) · \(yas(Int(Date().timeIntervalSince(t)))) ago")
        }
        return String(localized: "\(m.gorunenAd) unreachable")
    }
}

struct KenarSatiri: View {
    let satir: Satir
    @ObservedObject var durum: Durum
    let baglam: TinuxPencereBaglami
    let aciliyor: Bool
    let burada: Bool
    let odakta: Bool
    let agacAcik: Bool
    @State private var uzerinde = false

    var body: some View {
        let s = satir
        let renkli = s.makine.satirZemini
        let ajanVar = !s.ajanlar.isEmpty
        HStack(alignment: .top, spacing: 9) {
            Group {
                if aciliyor { ProgressView().controlSize(.mini).frame(width: 8, height: 8) }
                else if s.geriAlinabilir {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 8.5, weight: .bold)).foregroundStyle(Tema.soluk)
                        .frame(width: 8, height: 8)
                        .help(String(localized: "Closed when the machine restarted; click to resume"))
                }
                else { DurumNoktasi(durum: s.o.state) }
            }
            .padding(.top, 5)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(s.baslik)
                        .font(.system(size: 12.5, weight: s.bekliyor ? .semibold : .regular))
                        .foregroundStyle(Tema.metin)
                        .lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 4)
                    Text(yas(Int(Date().timeIntervalSince1970) - s.o.activity))
                        .font(.system(size: 10.5).monospacedDigit()).foregroundStyle(Tema.soluk)
                }
                HStack(spacing: 5) {
                    Image(systemName: s.aracSimgesi).font(.system(size: 9)).foregroundStyle(Tema.soluk)
                    Text(s.aracAdi).font(.system(size: 10.5)).foregroundStyle(Tema.soluk)
                    if durum.makineler.count > 1 {
                        Text("· " + s.makine.gorunenAd).font(.system(size: 10.5))
                            .foregroundStyle(renkli != nil ? s.makine.ton : Tema.soluk)
                    }
                    if !s.proje.isEmpty && s.proje != s.baslik {
                        Text("· " + s.proje).font(.system(size: 10.5)).foregroundStyle(Tema.soluk).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if s.o.attached > 0 && !burada {
                        Image(systemName: "macwindow").font(.system(size: 9)).foregroundStyle(Tema.soluk)
                            .help(String(localized: "Open in a window"))
                    }
                    if ajanVar && !agacAcik && s.calisanAjan > 0 {
                        // Kapalı ağaçta çalışan alt ajan sayısı.
                        Text("\(s.calisanAjan)")
                            .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(Tema.metin)
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Capsule().fill(Tema.mavi.opacity(0.55)))
                            .help(String(localized: "\(s.calisanAjan) sub-agents running"))
                    }
                    if let c = s.o.ctx { BaglamCubugu(yuzde: c).frame(width: 30) }
                    if s.geriAlinabilir {
                        Text("closed by restart").font(.system(size: 10.5)).foregroundStyle(Tema.soluk).lineLimit(1)
                    }
                }
            }
        }
        .padding(.leading, 9).padding(.trailing, ajanVar || s.geriAlinabilir ? 22 : 9).padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(zemin(renkli))
        )
        // Ekranda açık: solda ince şerit; odaklı bölmedeki: seçim zemini + kenar çizgisi.
        .overlay(alignment: .leading) {
            if burada {
                Capsule().fill(odakta ? Tema.metin : Tema.metin.opacity(0.45))
                    .frame(width: 3, height: 22).offset(x: -4)
                    .help(odakta ? String(localized: "In the focused pane") : String(localized: "Open on screen: click brings it forward"))
            }
        }
        .overlay {
            if odakta {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color(tinuxHex: 0x6d96b4).opacity(0.55), lineWidth: 1)
            }
        }
        .animation(.easeOut(duration: 0.15), value: odakta)
        .opacity(s.bayat ? 0.45 : (s.baglanabilir || s.odaklanabilir ? 1 : (s.geriAlinabilir ? 0.72 : 0.6)))
        .contentShape(Rectangle())
        .overlay { SatirKatmaniGorunumu(satir: s, durum: durum, uzerinde: $uzerinde) }
        // Geri alınabilir satırda: üstüne gelince "listeden kaldır" düğmesi (katmanın üstünde).
        .overlay(alignment: .trailing) {
            if s.geriAlinabilir && uzerinde && !aciliyor {
                Button { durum.unut(s) } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Tema.soluk)
                        .frame(width: 18, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.trailing, 3)
                .help(String(localized: "Dismiss (the conversation stays in Claude's history)"))
            }
        }
        // Ağaç oku satır katmanının üstünde: tık satırı açmaz, ağacı açıp kapar.
        .overlay(alignment: .trailing) {
            if ajanVar {
                Button { durum.agaciDegistir(s) } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Tema.soluk)
                        .rotationEffect(.degrees(agacAcik ? 90 : 0))
                        .frame(width: 18, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.trailing, 3)
                .help(agacAcik ? String(localized: "Hide sub-agents") : String(localized: "Show sub-agents"))
            }
        }
        .animation(.easeOut(duration: 0.12), value: uzerinde)
    }

    /// Machines with a `rowTint` get tinted rows; hover/selection are lighter steps of it.
    private func zemin(_ renk: NSColor?) -> Color {
        guard let r = renk else {
            if aciliyor || odakta { return Tema.secim }
            return uzerinde ? Tema.parca : Color.clear
        }
        if aciliyor || odakta { return Color(nsColor: Tema.acik(r, 0.16)) }
        if uzerinde { return Color(nsColor: Tema.acik(r, 0.08)) }
        return Color(nsColor: r).opacity(0.9)
    }
}

/// Bir alt ajan: ebeveyn oturumun altında girintili. Tık: ajanın akışı izleme bölmesinde
/// (TinuxAjanIzle).
struct AjanSatiri: View {
    let dugum: AjanDugumu
    let satir: Satir
    @ObservedObject var durum: Durum
    let baglam: TinuxPencereBaglami
    @State private var uzerinde = false

    var body: some View {
        let a = dugum.ajan
        let simdi = Int(Date().timeIntervalSince1970)
        let sure = (a.ended ?? simdi) - a.started
        HStack(spacing: 7) {
            Group {
                if a.calisiyor { DurumNoktasi(durum: "busy").scaleEffect(0.8) }
                else { Image(systemName: "checkmark").font(.system(size: 8, weight: .bold)).foregroundStyle(Tema.soluk) }
            }
            .frame(width: 10)
            VStack(alignment: .leading, spacing: 1) {
                Text(a.desc.isEmpty ? a.type : a.desc)
                    .font(.system(size: 11.5))
                    .foregroundStyle(a.calisiyor ? Tema.metin : Tema.metin.opacity(0.6))
                    .lineLimit(1).truncationMode(.tail)
                Text([a.type, a.calisiyor ? String(localized: "running") : String(localized: "done"), sureMetni(sure)]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 10).monospacedDigit()).foregroundStyle(Tema.soluk)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 22 + CGFloat(dugum.derinlik) * 14).padding(.trailing, 9).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(uzerinde ? Tema.parca : Color.clear))
        .overlay(alignment: .leading) {
            // Ağaç çizgisi
            Rectangle().fill(Tema.soluk.opacity(0.25)).frame(width: 1)
                .padding(.leading, 14 + CGFloat(dugum.derinlik) * 14).padding(.vertical, 1)
        }
        .contentShape(Rectangle())
        .onHover { uzerinde = $0 }
        .onTapGesture {
            let m = NSEvent.modifierFlags
            let yer: Yer? = m.contains(.option) ? (m.contains(.shift) ? .alt : .sag) : (m.contains(.command) ? .sekme : nil)
            durum.ajanIzle(a, satir, yer, pencere: baglam.pencere)
        }
        .help(a.background == true
              ? String(localized: "Sub-agent (background). Click: follow its transcript in a viewer pane (read-only) · ⌥ right · ⌥⇧ down · ⌘ new tab")
              : String(localized: "Sub-agent (foreground). Click: follow its transcript in a viewer pane (read-only) · ⌥ right · ⌥⇧ down · ⌘ new tab"))
    }
}

struct DurumNoktasi: View {
    let durum: String
    @State private var nabiz = false
    var renk: Color {
        switch durum {
        case "waiting": return Tema.turuncu
        case "busy", "running": return Tema.mavi
        default: return Color.white.opacity(0.28)
        }
    }
    var body: some View {
        let mesgul = durum == "busy" || durum == "running"
        Circle().fill(renk).frame(width: 8, height: 8)
            .overlay {
                if mesgul {
                    Circle().stroke(renk.opacity(0.6), lineWidth: 1.5)
                        .scaleEffect(nabiz ? 2.1 : 1).opacity(nabiz ? 0 : 0.9)
                }
            }
            .animation(.easeInOut(duration: 0.3), value: durum)
            .onAppear { withAnimation(.easeOut(duration: 1.3).repeatForever(autoreverses: false)) { nabiz = true } }
    }
}

struct BaglamCubugu: View {
    let yuzde: Int
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.1))
                Capsule().fill(yuzde >= 85 ? Tema.turuncu : Color(tinuxHex: 0x6d96b4))
                    .frame(width: g.size.width * CGFloat(min(100, max(0, yuzde))) / 100)
            }
        }
        .frame(height: 3)
        .help(String(localized: "context \(yuzde)%"))
    }
}

/// Empty list: loading, no tmux, no sessions; plus the first-run calls to action.
struct BosDurum: View {
    @ObservedObject var durum: Durum
    let baglam: TinuxPencereBaglami
    @ObservedObject private var ayar = TinuxAyar.ortak

    var body: some View {
        VStack(spacing: 10) {
            if durum.ilkYukleme {
                Text("Loading…").font(.system(size: 12)).foregroundStyle(Tema.soluk)
            } else if !Makine.yerelTmuxVar && durum.makineler.count == 1 {
                Image(systemName: "terminal").font(.system(size: 22)).foregroundStyle(Tema.soluk)
                Text("tmux is not installed").font(.system(size: 12.5, weight: .semibold))
                Text("The sidebar lists tmux sessions. Install tmux, for example with Homebrew:")
                    .font(.system(size: 11.5)).foregroundStyle(Tema.soluk).multilineTextAlignment(.center)
                Text("brew install tmux").font(.system(size: 11.5).monospaced()).textSelection(.enabled)
                if FileManager.default.isExecutableFile(atPath: "/opt/homebrew/bin/brew")
                    || FileManager.default.isExecutableFile(atPath: "/usr/local/bin/brew") {
                    Button("Install in a new tab") {
                        _ = TinuxAcici.ac(satir: "brew install tmux", .sekme, pencere: baglam.pencere)
                    }
                }
            } else {
                Text("No tmux sessions").font(.system(size: 12)).foregroundStyle(Tema.soluk)
                Button("New session") { durum.yeni(durum.yerel, pencere: baglam.pencere) }
            }
            if !durum.ilkYukleme && ayar.etkinMakineler.isEmpty {
                VStack(spacing: 6) {
                    Button { TinuxAyarlarPenceresi.goster(.makineler, yeniMakine: true) } label: {
                        Label("Add a machine", systemImage: "plus.circle")
                    }
                    Button { TinuxAyarlarPenceresi.goster(.telefonlar) } label: {
                        Label("Pair a phone", systemImage: "iphone")
                    }
                }
                .buttonStyle(.link)
                .font(.system(size: 11.5))
                .padding(.top, 8)
            }
        }
        .padding(.horizontal, 18)
        .foregroundStyle(Tema.metin)
    }
}

/// Below the list while no remote machine is set up: "Add a machine" / "Pair a phone" (hideable).
struct IlkCagri: View {
    @ObservedObject private var ayar = TinuxAyar.ortak
    @AppStorage(TinuxAd.anahtar("ilkCagriGizli")) private var gizli = false

    var body: some View {
        if !gizli && ayar.etkinMakineler.isEmpty {
            HStack(spacing: 10) {
                Button { TinuxAyarlarPenceresi.goster(.makineler, yeniMakine: true) } label: {
                    Label("Add a machine", systemImage: "plus.circle")
                }
                Button { TinuxAyarlarPenceresi.goster(.telefonlar) } label: {
                    Label("Pair a phone", systemImage: "iphone")
                }
                Spacer()
                Button { gizli = true } label: { Image(systemName: "xmark") }
                    .help(String(localized: "Hide (Settings still has these)"))
            }
            .buttonStyle(.plain)
            .font(.system(size: 11))
            .foregroundStyle(Tema.soluk)
            .padding(.horizontal, 10).padding(.top, 14)
        }
    }
}

/// Left-to-right flow that wraps to the next line (footer with many machines).
struct AkisDuzeni: Layout {
    var aralik: CGFloat = 8
    var satirAraligi: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let r = yerlesim(proposal.width ?? .infinity, subviews)
        return CGSize(width: proposal.width ?? r.genislik, height: r.yukseklik)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let r = yerlesim(bounds.width, subviews)
        for (i, n) in r.noktalar.enumerated() {
            subviews[i].place(at: CGPoint(x: bounds.minX + n.x, y: bounds.minY + n.y), proposal: .unspecified)
        }
    }

    private func yerlesim(_ en: CGFloat, _ subviews: Subviews) -> (noktalar: [CGPoint], genislik: CGFloat, yukseklik: CGFloat) {
        var x: CGFloat = 0, y: CGFloat = 0, satirY: CGFloat = 0, enGenis: CGFloat = 0
        var noktalar: [CGPoint] = []
        for v in subviews {
            let b = v.sizeThatFits(.unspecified)
            if b.width == 0 && b.height == 0 { noktalar.append(.zero); continue }
            if x > 0 && x + b.width > en { x = 0; y += satirY + satirAraligi; satirY = 0 }
            noktalar.append(CGPoint(x: x, y: y + 0))
            x += b.width + aralik
            satirY = max(satirY, b.height)
            enGenis = max(enGenis, x - aralik)
        }
        return (noktalar, enGenis, y + satirY)
    }
}
