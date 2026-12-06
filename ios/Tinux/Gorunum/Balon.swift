// Tinux iOS: yüzen balon dili. Düz çubuk ve şerit yok: üstte ve altta içeriğin üstünde yüzen üçer
// cam balon (iOS 26 Liquid Glass: glassEffect, .glass düğme biçimi). Üst üçlü sistem gezinme
// çubuğunun kendisi (geri · başlık balonu · kip); alt üçlü `UcBalon` (sol · yazı/orta · sağ).
// İçerik balonların arkasından kayar. Dokunma hedefleri 44 pt.
import SwiftUI

enum Balon {
    static let boy: CGFloat = 44
    /// Tinux lacivertine hafifçe çekilmiş cam (renkler koyu zeminde kaybolmasın).
    static var cam: Glass { .regular.tint(Tema.kenar.opacity(0.35)) }
}

/// Alt üçlü: sol ve sağ yuvarlak, orta esner. Klavye açılınca `safeAreaInset` ile klavyenin üstüne oturur.
struct UcBalon<Sol: View, Orta: View, Sag: View>: View {
    @ViewBuilder var sol: Sol
    @ViewBuilder var orta: Orta
    @ViewBuilder var sag: Sag

    var body: some View {
        GlassEffectContainer(spacing: 10) {
            HStack(alignment: .bottom, spacing: 10) {
                sol
                orta.frame(maxWidth: .infinity)
                sag
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, 6)
    }
}

/// Yuvarlak cam düğme (balonun sol/sağ ucu).
struct YuvarlakBalon: View {
    let simge: String
    let erisim: LocalizedStringKey
    var vurgulu = false
    var renk: Color = Tema.mavi
    let eylem: () -> Void

    var body: some View {
        Group {
            if vurgulu {
                Button(action: eylem) { etiket }.buttonStyle(.glassProminent).tint(renk)
            } else {
                Button(action: eylem) { etiket }.buttonStyle(.glass)
            }
        }
        .buttonBorderShape(.circle)
        .accessibilityLabel(Text(erisim))
    }

    private var etiket: some View {
        Image(systemName: simge)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(Tema.metin)
            .frame(width: Balon.boy - 12, height: Balon.boy - 12)
    }
}

/// Üst ortadaki balon: başlık ve küçük alt satır (makine, durum).
struct BaslikBalonu: View {
    let baslik: String
    let alt: String?
    var altRenk: Color = Tema.soluk

    var body: some View {
        VStack(spacing: 0) {
            Text(baslik).font(.subheadline.weight(.semibold)).foregroundStyle(Tema.metin).lineLimit(1)
            if let alt, !alt.isEmpty {
                Text(alt).font(.caption2).foregroundStyle(altRenk).lineLimit(1)
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: Balon.boy)
        .frame(maxWidth: 260)
        .glassEffect(Balon.cam, in: .capsule)
        .accessibilityElement(children: .combine)
    }
}

/// Geçici durum ("Bağlanıyor…", "Gönderiliyor…"): üstte yüzen küçük cam hap.
struct DurumHapi: View {
    let metin: String
    var donuyor = false

    var body: some View {
        HStack(spacing: 8) {
            if donuyor { ProgressView().controlSize(.small) }
            Text(metin).font(.footnote).foregroundStyle(Tema.metin).lineLimit(3)
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .glassEffect(Balon.cam, in: .capsule)
        .padding(.top, 6).padding(.horizontal, 16)
        .transition(.opacity)
    }
}

/// Bağlantı bitti/hata kartı (cam).
struct BittiKarti: View {
    let metin: String
    let geri: () -> Void
    let yeniden: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            Text(metin).font(.subheadline).foregroundStyle(Tema.metin).multilineTextAlignment(.center)
            HStack(spacing: 12) {
                Button(action: geri) { Text("Back to list").foregroundStyle(Tema.metin).frame(minHeight: 32) }
                    .buttonStyle(.glass)
                Button(action: yeniden) { Text("Reconnect").foregroundStyle(Tema.metin).frame(minHeight: 32) }
                    .buttonStyle(.glassProminent).tint(Tema.secim)
            }
        }
        .padding(20)
        .glassEffect(Balon.cam, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .padding(30)
    }
}
