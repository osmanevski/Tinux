// Tinux iOS: oturum listesi (Mac kenar çubuğunun telefondaki karşılığı); makine yoksa eşleştirme daveti.
import SwiftUI

enum Hedef: Hashable {
    /// arac: oturumun aracı (claude, shell…); kip seçimi türe göre hatırlanır.
    case oturum(makine: String, hedef: String, baslik: String, arac: String = "")
    case ajan(Ajan, makine: String, oturum: String)
    case makine(String)
}

struct ListeEkrani: View {
    @ObservedObject var durum: Durum
    @ObservedObject var baglanti: Baglanti
    @Binding var yol: [Hedef]
    @State private var yeniAciliyor = false

    var body: some View {
        icerik
            .background(Tema.kenar.ignoresSafeArea())
            .navigationTitle("Tinux")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { baglanti.ayarlariAc = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel(Text("Settings"))
                }
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 6) {
                        Text(verbatim: "Tinux").font(.headline).foregroundStyle(Tema.metin)
                        if durum.bekleyenSayisi > 0 {
                            Text(verbatim: "\(durum.bekleyenSayisi)")
                                .font(.caption.weight(.bold).monospacedDigit())
                                .foregroundStyle(Tema.zemin)
                                .padding(.horizontal, 6).padding(.vertical, 1)
                                .background(Capsule().fill(Tema.turuncu))
                                .accessibilityLabel(Text("\(durum.bekleyenSayisi) sessions waiting for you"))
                        }
                    }
                    .padding(.horizontal, 18)
                    .frame(minHeight: Balon.boy)
                    .glassEffect(Balon.cam, in: .capsule)
                }
                .sharedBackgroundVisibility(.hidden)
                if !baglanti.makineler.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) { yeniDugmesi }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if !baglanti.makineler.isEmpty { AltBilgi(durum: durum, baglanti: baglanti) }
            }
            .onAppear { durum.basla() }
            .onDisappear { durum.durdur() }
    }

    @ViewBuilder private var icerik: some View {
        if baglanti.makineler.isEmpty {
            BosDurum(baglanti: baglanti)
        } else {
            liste
        }
    }

    @ViewBuilder private var yeniDugmesi: some View {
        let l = baglanti.makineler
        if l.count == 1, let m = l.first {
            Button { yeni(m.id) } label: {
                if yeniAciliyor { ProgressView() } else { Image(systemName: "plus") }
            }
            .disabled(yeniAciliyor)
            .accessibilityLabel(Text("New session on \(m.ad)"))
        } else {
            Menu {
                Section("New session on") {
                    ForEach(l) { m in
                        Button(m.ad) { yeni(m.id) }
                    }
                }
            } label: {
                if yeniAciliyor { ProgressView() } else { Image(systemName: "plus") }
            }
            .disabled(yeniAciliyor)
            .accessibilityLabel(Text("New session"))
        }
    }

    @ViewBuilder private var liste: some View {
        List {
            if !baglanti.reddedenler.isEmpty {
                EslestirmeKarti(baglanti: baglanti, makineler: baglanti.reddedenler).listRowBackground(Color.clear)
            }
            ForEach(durum.gruplar) { g in
                Section {
                    ForEach(g.satirlar) { s in
                        satir(s)
                        if durum.agacAcik(s) {
                            ForEach(s.ajanAgaci) { d in
                                Button { yol.append(.ajan(d.ajan, makine: s.makine.id, oturum: s.baslik)) } label: {
                                    AjanSatiri(dugum: d)
                                }
                                .buttonStyle(.plain)
                                .listRowBackground(Color.clear)
                                .listRowInsets(EdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 10))
                                .listRowSeparator(.hidden)
                            }
                        }
                    }
                } header: {
                    Text(g.baslik)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(g.id == "waiting" ? Tema.turuncu : Tema.soluk)
                        .textCase(nil)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .refreshable { await durum.tazele() }
        // Parmak listedeyken ya da liste kayarken sıra donar; bırakınca yeni sıra uygulanır.
        .onScrollPhaseChange { _, p in durum.sirayiDondur(p != .idle) }
        .overlay {
            if durum.satirlar.isEmpty && baglanti.reddedenler.isEmpty {
                Group {
                    if durum.ilkYukleme { Text("Loading…") }
                    else if !durum.hataVar { Text("No open sessions") }
                }
                .font(.subheadline).foregroundStyle(Tema.soluk)
            }
        }
    }

    private func satir(_ s: Satir) -> some View {
        OturumSatiri(satir: s, durum: durum, agacAcik: durum.agacAcik(s)) {
            if s.baglanabilir {
                yol.append(.oturum(makine: s.makine.id, hedef: s.o.target, baslik: s.baslik, arac: s.o.tool))
            } else {
                durum.bildir(String(localized: "This is a Ghostty pane (not tmux); it only opens on \(s.makine.ad)'s screen."))
            }
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets(top: 3, leading: 10, bottom: 3, trailing: 10))
        .listRowSeparator(.hidden)
    }

    private func yeni(_ id: String) {
        let ad = baglanti.etiket(id).ad
        yeniAciliyor = true
        durum.bildir(String(localized: "\(ad): opening a new session…"))
        Task {
            defer { yeniAciliyor = false }
            do {
                let o = try await baglanti.makine(id).yeniOturum()
                durum.bildir(nil)
                yol.append(.oturum(makine: id, hedef: o, baslik: String(localized: "New session · \(o)"), arac: "shell"))
                await durum.tazele()
            } catch {
                durum.bildir(String(localized: "Could not open a new session: \(Baglanti.okunur(error))"))
            }
        }
    }
}

/// Hiç makine yok: kısa açıklama ve tarama.
struct BosDurum: View {
    @ObservedObject var baglanti: Baglanti

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "qrcode.viewfinder")
                .font(.system(size: 52, weight: .light))
                .foregroundStyle(Tema.soluk)
            Text("Pair with your Mac").font(.title3.weight(.semibold)).foregroundStyle(Tema.metin)
            Text("On your Mac: Tinux → Settings → Phones → Pair a phone. Then scan the code with this phone.")
                .font(.subheadline).foregroundStyle(Tema.soluk)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 32)
            Button {
                baglanti.eslestirmeHatasi = nil
                baglanti.sonEslestirme = nil
                baglanti.eslestirmeAcik = true
            } label: {
                Label("Scan", systemImage: "qrcode.viewfinder")
                    .foregroundStyle(Tema.metin)
                    .frame(minWidth: 160, minHeight: 44)
            }
            .buttonStyle(.borderedProminent).tint(Tema.secim)
            Spacer()
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}

/// Alt bilgi: her makineye ulaşılıyor mu, geçici uyarılar.
struct AltBilgi: View {
    @ObservedObject var durum: Durum
    @ObservedObject var baglanti: Baglanti

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let u = durum.uyari {
                Text(u).font(.footnote).foregroundStyle(Tema.metin).lineLimit(3)
            }
            ForEach(baglanti.makineler) { m in
                makineSatiri(m)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(Balon.cam, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.horizontal, 12).padding(.bottom, 4)
    }

    private func makineSatiri(_ m: Makine) -> some View {
        let y = durum.yoklamalar[m.id]
        let mb = baglanti.makine(m.id)
        let ton = baglanti.ton(m.id)
        let tamam = y?.hata == nil && y?.sonBasari != nil
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Group {
                if tamam { Circle().fill(ton.ton) } else { Circle().strokeBorder(ton.ton, lineWidth: 1.2) }
            }
            .frame(width: 8, height: 8)
            Text(m.ad).font(.footnote.weight(.semibold)).foregroundStyle(ton.ton).lineLimit(1)
                .layoutPriority(1)
            if mb.reddedildi {
                Text("doesn't know this phone's key").font(.footnote).foregroundStyle(Tema.kirmizi).lineLimit(2)
                Spacer(minLength: 0)
            } else if let h = y?.hata {
                // Ulaşılamıyorsa: nedeni (yol başına) ve "yeniden dene".
                Text(y?.sonBasari.map { String(localized: "\(h) · last list \(yas(Int(Date().timeIntervalSince($0)))) ago") } ?? h)
                    .font(.footnote).foregroundStyle(Tema.kirmizi).lineLimit(3)
                Spacer(minLength: 4)
                Button("Retry") { Task { await durum.tazele() } }
                    .font(.footnote.weight(.semibold)).buttonStyle(.bordered).controlSize(.small)
            } else if tamam {
                Text(mb.yol ?? (baglanti.demo ? String(localized: "local network") : String(localized: "connected")))
                    .font(.footnote).foregroundStyle(Tema.soluk).lineLimit(1)
                Spacer(minLength: 0)
            } else {
                Text("connecting…").font(.footnote).foregroundStyle(Tema.soluk)
                Spacer(minLength: 0)
            }
        }
    }
}

struct OturumSatiri: View {
    let satir: Satir
    @ObservedObject var durum: Durum
    let agacAcik: Bool
    let ac: () -> Void

    var body: some View {
        let s = satir
        let ajanVar = !s.ajanlar.isEmpty
        HStack(alignment: .center, spacing: 0) {
            Button(action: ac) {
                HStack(alignment: .top, spacing: 10) {
                    DurumNoktasi(durum: s.o.state).padding(.top, 6)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(s.baslik)
                                .font(.subheadline.weight(s.bekliyor ? .semibold : .regular))
                                .foregroundStyle(Tema.metin)
                                .lineLimit(1).truncationMode(.tail)
                            Spacer(minLength: 4)
                            Text(yas(Int(Date().timeIntervalSince1970) - durum.yerelZaman(s.makine.id, s.o.activity)))
                                .font(.caption.monospacedDigit()).foregroundStyle(Tema.soluk)
                        }
                        HStack(spacing: 5) {
                            Image(systemName: s.aracSimgesi).font(.caption2).foregroundStyle(Tema.soluk)
                            Text(s.aracAdi).font(.caption).foregroundStyle(Tema.soluk)
                            Text(verbatim: "· " + s.makine.ad).font(.caption).foregroundStyle(s.makine.ton.ton).lineLimit(1)
                            if !s.proje.isEmpty && s.proje != s.baslik {
                                Text("· " + s.proje).font(.caption).foregroundStyle(Tema.soluk).lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            if s.o.attached > 0 {
                                Image(systemName: "macwindow").font(.caption2).foregroundStyle(Tema.soluk)
                                    .accessibilityLabel(Text("Open in a window"))
                            }
                            if ajanVar && !agacAcik && s.calisanAjan > 0 {
                                Text("\(s.calisanAjan)")
                                    .font(.caption2.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(Tema.metin)
                                    .padding(.horizontal, 5).padding(.vertical, 1)
                                    .background(Capsule().fill(Tema.mavi.opacity(0.55)))
                                    .accessibilityLabel(Text("\(s.calisanAjan) sub-agents running"))
                            }
                            if let c = s.o.ctx { BaglamCubugu(yuzde: c).frame(width: 30) }
                        }
                    }
                }
                .padding(.leading, 12).padding(.trailing, ajanVar ? 4 : 12).padding(.vertical, 9)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(SatirDugmesi(secim: s.makine.ton.secim))
            .accessibilityElement(children: .combine)
            .accessibilityHint(s.baglanabilir ? Text("Attaches to the session") : Text("Only opens on the Mac"))
            if ajanVar {
                Button { durum.agaciDegistir(s) } label: {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(Tema.soluk)
                        .rotationEffect(.degrees(agacAcik ? 90 : 0))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(agacAcik ? Text("Hide sub-agents") : Text("Show sub-agents"))
            }
        }
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(s.makine.ton.zemin))
        .opacity(s.bayat ? 0.45 : (s.baglanabilir ? 1 : 0.6))
    }
}

/// Basılınca makinenin seçim tonu.
struct SatirDugmesi: ButtonStyle {
    let secim: Color
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(configuration.isPressed ? secim : Color.clear))
    }
}

/// Bir alt ajan: ebeveyn oturumun altında girintili.
struct AjanSatiri: View {
    let dugum: AjanDugumu

    var body: some View {
        let a = dugum.ajan
        let simdi = Int(Date().timeIntervalSince1970)
        let sure = (a.ended ?? simdi) - a.started
        HStack(spacing: 8) {
            Group {
                if a.calisiyor { DurumNoktasi(durum: "busy").scaleEffect(0.85) }
                else { Image(systemName: "checkmark").font(.caption2.weight(.bold)).foregroundStyle(Tema.soluk) }
            }
            .frame(width: 12)
            VStack(alignment: .leading, spacing: 1) {
                Text(a.desc.isEmpty ? a.type : a.desc)
                    .font(.footnote)
                    .foregroundStyle(a.calisiyor ? Tema.metin : Tema.metin.opacity(0.6))
                    .lineLimit(1).truncationMode(.tail)
                Text([a.type, a.calisiyor ? String(localized: "running") : String(localized: "done"), sureMetni(sure)]
                        .filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.caption2.monospacedDigit()).foregroundStyle(Tema.soluk)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: "eye").font(.caption2).foregroundStyle(Tema.soluk.opacity(0.7))
        }
        .padding(.leading, 26 + CGFloat(dugum.derinlik) * 14).padding(.trailing, 12).padding(.vertical, 6)
        .frame(minHeight: 44)
        .overlay(alignment: .leading) {
            Rectangle().fill(Tema.soluk.opacity(0.25)).frame(width: 1)
                .padding(.leading, 17 + CGFloat(dugum.derinlik) * 14).padding(.vertical, 1)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint(Text("Watch the sub-agent, read-only"))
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
            .onAppear { withAnimation(.easeOut(duration: 1.3).repeatForever(autoreverses: false)) { nabiz = true } }
            .accessibilityHidden(true)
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
        .accessibilityLabel(Text("context \(yuzde) percent"))
    }
}
