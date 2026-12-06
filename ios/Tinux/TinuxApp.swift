// Tinux iOS: eşleştirilmiş makinelerdeki tmux oturumlarına telefondan bakmak ve bağlanmak.
// Sunucu yok: her makinenin kendi sshd'sine tek ssh bağlantısı (bkz. Baglanti.swift). Makineler
// Mac'teki Tinux'un gösterdiği QR ile eklenir (tinux/docs/pairing.md).
import SwiftUI

@main
struct TinuxApp: App {
    @Environment(\.scenePhase) private var faz
    @StateObject private var baglanti = Baglanti.ortak
    @StateObject private var durum = Durum.ortak
    @State private var yol: [Hedef] = []

    var body: some Scene {
        WindowGroup {
            ZStack {
                NavigationStack(path: $yol) {
                    ListeEkrani(durum: durum, baglanti: baglanti, yol: $yol)
                        .navigationDestination(for: Hedef.self) { h in
                            switch h {
                            case .oturum(let m, let hedef, let baslik, let arac):
                                OturumEkrani(makine: m, hedef: hedef, baslik: baslik, arac: arac).id(h)
                            case .ajan(let a, let m, let o): AjanEkrani(makine: m, ajan: a, oturum: o).id(h)
                            case .makine(let id): MakineAyarEkrani(baglanti: baglanti, id: id)
                            }
                        }
                }
                // Ayarlar soldan gelir (dişli solda), sola gider. Hep yerinde, kapalıyken ekranın solunda:
                // içinde UIKit gezinme yığını olan bir görünüm kaldırılırken geçiş oynamıyor.
                AyarlarPaneli(baglanti: baglanti)
            }
            .tint(Tema.metin)
            .preferredColorScheme(.dark)
            .sheet(item: onay) { o in
                SunucuOnayi(baglanti: baglanti, makine: o.makine, anahtar: o.anahtar, degisti: o.degisti)
            }
            .sheet(isPresented: $baglanti.eslestirmeAcik) {
                EslestirmeEkrani(baglanti: baglanti)
            }
            // Kamera uygulamasından ya da bir bağlantıdan: tinux://pair?d=…
            .onOpenURL { u in
                if u.scheme?.lowercased() == "tinux" { baglanti.eslestir(u.absoluteString) }
            }
            .onChange(of: faz) { _, yeni in
                switch yeni {
                case .background: baglanti.arkaPlanaGecti()
                case .active:
                    baglanti.onPlanaGeldi()
                    Task { await durum.tazele() }
                default: break
                }
            }
            .task { TinuxDeneme.basla(yol: $yol) }
            .task { demoAc() }
        }
    }

    /// Ekran görüntüsü kipi: `-demoAc <oturum>` o oturumu açar, `-demoYatay` yataya döndürür,
    /// `-demoAyarlar <sn>` ayarları açar ve <sn> sonra kapatır (giriş/çıkış yönü kaydı için).
    private func demoAc() {
        guard baglanti.demo else { return }
        if let sn = Demo.arguman("-demoAyarlar").flatMap(Double.init) {
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                baglanti.ayarlariAc = true
                try? await Task.sleep(for: .seconds(sn))
                baglanti.ayarlariAc = false
            }
        }
        if Demo.var_("-demoYatay"),
           let s = UIApplication.shared.connectedScenes.first as? UIWindowScene {
            s.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) { _ in }
        }
        if let h = Demo.arguman("-demoAc"), !h.isEmpty {
            let arac = Demo.raporlar().values.flatMap(\.sessions).first { $0.target == h }?.tool ?? "claude"
            yol.append(.oturum(makine: "studio", hedef: h, baslik: h, arac: arac))
        }
    }

    private struct Onay: Identifiable {
        let makine: String
        let anahtar: String
        let degisti: Bool
        var id: String { makine + anahtar }
    }

    private var onay: Binding<Onay?> {
        Binding(get: {
            baglanti.onayBekleyen.map { Onay(makine: $0.0, anahtar: $0.1, degisti: $0.2) }
        }, set: { _ in })
    }
}
