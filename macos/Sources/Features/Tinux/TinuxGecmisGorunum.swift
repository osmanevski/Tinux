// Tinux: the sidebar's chat history (Claude Code conversations, independent of tmux) and the
// switch between it and the live sessions. History is grouped by time like a chat app (Today /
// Yesterday / This week / Older), newest first. Data from `Durum.sohbetler`.
import AppKit
import SwiftUI

/// Oturumlar / Geçmiş seçici (arama alanının altında).
struct ListeSecici: View {
    @ObservedObject var durum: Durum

    var body: some View {
        HStack(spacing: 2) {
            dugme(.oturumlar, String(localized: "Sessions"))
            dugme(.gecmis, String(localized: "History"))
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Tema.parca))
        .padding(.horizontal, 10).padding(.bottom, 4)
    }

    private func dugme(_ l: KenarListesi, _ baslik: String) -> some View {
        let secili = durum.liste == l
        return Button {
            withAnimation(.easeOut(duration: 0.15)) { durum.liste = l }
        } label: {
            HStack(spacing: 5) {
                Text(baslik).font(.system(size: 11.5, weight: secili ? .semibold : .regular))
                // Geçmişteyken bekleyen oturum sayısı oturumlar sekmesinde de görünsün.
                if l == .oturumlar && !secili && durum.bekleyenSayisi > 0 {
                    Circle().fill(Tema.turuncu).frame(width: 6, height: 6)
                }
            }
            .foregroundStyle(secili ? Tema.metin : Tema.soluk)
            .frame(maxWidth: .infinity).frame(height: 22)
            .background(RoundedRectangle(cornerRadius: 5.5, style: .continuous).fill(secili ? Tema.secim : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(l == .oturumlar
              ? String(localized: "Live tmux sessions on every machine")
              : String(localized: "Claude Code conversations on every machine, open or not; click one to go to it or resume it"))
    }
}

/// Geçmiş listesi: zaman grupları.
struct GecmisListesi: View {
    @ObservedObject var durum: Durum
    let baglam: TinuxPencereBaglami

    var body: some View {
        ForEach(durum.sohbetGruplari, id: \.grup) { g in
            Text(g.grup.baslik)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Tema.soluk)
                .padding(.leading, 10).padding(.top, 10).padding(.bottom, 2)
            ForEach(g.satirlar) { h in
                let acik = durum.acikSatir(h)
                SohbetSatirGorunumu(sohbet: h, durum: durum, baglam: baglam,
                                    acik: acik, geri: durum.geriSatiri(h) != nil,
                                    aciliyor: durum.acilan.contains(h.id),
                                    burada: acik.map { durum.buradaAcik($0) } ?? false,
                                    odakta: acik.map { durum.odakta($0) } ?? false)
                    .transition(.opacity)
            }
        }
    }
}

/// Geçmiş boşken.
struct GecmisBos: View {
    @ObservedObject var durum: Durum

    var body: some View {
        VStack(spacing: 8) {
            if durum.gecmisYukleniyor {
                Text("Loading…").font(.system(size: 12)).foregroundStyle(Tema.soluk)
            } else if !durum.arama.isEmpty {
                Text("No matching conversations").font(.system(size: 12)).foregroundStyle(Tema.soluk)
            } else {
                Image(systemName: "bubble.left.and.bubble.right").font(.system(size: 20)).foregroundStyle(Tema.soluk)
                Text("No conversations yet").font(.system(size: 12.5, weight: .semibold))
                Text("Claude Code conversations on your machines appear here, open or not.")
                    .font(.system(size: 11.5)).foregroundStyle(Tema.soluk).multilineTextAlignment(.center)
            }
        }
        .padding(.horizontal, 18)
        .foregroundStyle(Tema.metin)
    }
}

/// Bir geçmiş satırı. Açık konuşma oturumunun durum noktasını ve ekranda açık işaretini taşır;
/// kapalı olan soluk bir konuşma simgesiyle durur.
struct SohbetSatirGorunumu: View {
    let sohbet: SohbetSatiri
    @ObservedObject var durum: Durum
    let baglam: TinuxPencereBaglami
    let acik: Satir?
    let geri: Bool
    let aciliyor: Bool
    let burada: Bool
    let odakta: Bool
    @State private var uzerinde = false

    var body: some View {
        let h = sohbet
        HStack(alignment: .top, spacing: 9) {
            Group {
                if aciliyor { ProgressView().controlSize(.mini).frame(width: 8, height: 8) }
                else if let a = acik { DurumNoktasi(durum: a.o.state) }
                else if geri {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.system(size: 8.5, weight: .bold)).foregroundStyle(Tema.soluk)
                        .frame(width: 8, height: 8)
                } else {
                    Image(systemName: "bubble.left")
                        .font(.system(size: 8.5)).foregroundStyle(Tema.soluk.opacity(0.7))
                        .frame(width: 8, height: 8)
                }
            }
            .padding(.top, 5)
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(h.baslik)
                        .font(.system(size: 12.5))
                        .foregroundStyle(acik != nil ? Tema.metin : Tema.metin.opacity(0.82))
                        .lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 4)
                    Text(yas(Int(Date().timeIntervalSince1970) - h.sira))
                        .font(.system(size: 10.5).monospacedDigit()).foregroundStyle(Tema.soluk)
                }
                HStack(spacing: 5) {
                    Text(h.s.project.isEmpty ? h.s.cwd : h.s.project)
                        .font(.system(size: 10.5)).foregroundStyle(Tema.soluk).lineLimit(1)
                    if durum.makineler.count > 1 {
                        Text("· " + h.makine.gorunenAd).font(.system(size: 10.5))
                            .foregroundStyle(h.makine.satirZemini != nil ? h.makine.ton : Tema.soluk)
                            .lineLimit(1).fixedSize()
                    }
                    if acik != nil {
                        Text("· " + String(localized: "open")).font(.system(size: 10.5)).foregroundStyle(Tema.soluk)
                            .fixedSize()
                    } else if geri {
                        Text("· " + String(localized: "closed by restart")).font(.system(size: 10.5))
                            .foregroundStyle(Tema.soluk).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(.horizontal, 9).padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(aciliyor || odakta ? Tema.secim : (uzerinde ? Tema.parca : Color.clear))
        )
        .overlay(alignment: .leading) {
            if burada {
                Capsule().fill(odakta ? Tema.metin : Tema.metin.opacity(0.45))
                    .frame(width: 3, height: 22).offset(x: -4)
            }
        }
        .opacity(h.bayat ? 0.45 : 1)
        .contentShape(Rectangle())
        .overlay { SohbetKatmaniGorunumu(sohbet: h, durum: durum, acik: acik != nil, uzerinde: $uzerinde) }
        .animation(.easeOut(duration: 0.12), value: uzerinde)
        .animation(.easeOut(duration: 0.15), value: odakta)
    }
}

/// Geçmiş satırının tık / sağ tık / sürükle katmanı (oturum satırlarınınkiyle aynı AppKit katmanı).
struct SohbetKatmaniGorunumu: NSViewRepresentable {
    let sohbet: SohbetSatiri
    let durum: Durum
    let acik: Bool
    @Binding var uzerinde: Bool

    func makeNSView(context: Context) -> SatirKatmani { guncelle(SatirKatmani()) }
    func updateNSView(_ v: SatirKatmani, context: Context) { _ = guncelle(v) }

    private func guncelle(_ v: SatirKatmani) -> SatirKatmani {
        let h = sohbet, d = durum
        v.tikla = { m, w in
            if m.contains(.option) { d.sohbetAc(h, m.contains(.shift) ? .alt : .sag, pencere: w) }
            else if m.contains(.command) { d.sohbetAc(h, .sekme, pencere: w) }
            else { d.sohbetAc(h, .yerinde, pencere: w) }
        }
        v.birakildi = { p in d.birak(h, ekranNoktasi: p) }
        v.uzerinde = { u in uzerinde = u }
        v.suruklenebilir = true
        v.surukleEtiketi = "\(h.makine.rawValue) · claude · \(h.s.project)"
        v.surukleRengi = h.makine.nsTon
        v.menuYap = { w in SagTikMenu.yap(h, d, w) }
        v.toolTip = acik
            ? String(localized: "Open in a tmux session. Click: go to its pane")
            : String(localized: "Click: resume in a new tmux session in its folder (claude --resume) · ⌥-click: split right · ⌥⇧-click: split down · ⌘-click: new tab\nDrag onto a pane: splits toward the edge you drop on")
        return v
    }
}

extension SagTikMenu {
    static func yap(_ h: SohbetSatiri, _ d: Durum, _ w: NSWindow?) -> NSMenu {
        tutulan.removeAll()
        let m = NSMenu()
        func ekle(_ baslik: String, _ f: @escaping () -> Void) {
            let x = Hedef(f)
            tutulan.append(x)
            let i = NSMenuItem(title: baslik, action: #selector(Hedef.calis), keyEquivalent: "")
            i.target = x
            m.addItem(i)
        }
        if let s = d.acikSatir(h), d.buradaAcik(s) {
            ekle(String(localized: "Bring forward")) { d.sohbetAc(h, .yerinde, pencere: w) }
        } else {
            let ilk = d.acikSatir(h) == nil ? String(localized: "Resume here") : Yer.yerinde.ad
            ekle(ilk + "  " + String(localized: "(click)")) { d.sohbetAc(h, .yerinde, pencere: w) }
            ekle(Yer.sag.ad + "  " + String(localized: "(⌥-click)")) { d.sohbetAc(h, .sag, pencere: w) }
            ekle(Yer.alt.ad + "  " + String(localized: "(⌥⇧-click)")) { d.sohbetAc(h, .alt, pencere: w) }
            ekle(Yer.sekme.ad + "  " + String(localized: "(⌘-click)")) { d.sohbetAc(h, .sekme, pencere: w) }
            ekle(Yer.pencere.ad) { d.sohbetAc(h, .pencere, pencere: w) }
        }
        return m
    }
}
