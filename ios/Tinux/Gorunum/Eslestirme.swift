// Tinux iOS: eşleştirme (QR tarama / bağlantı yapıştırma, anahtar dosyası, bağlanma), reddedilen
// anahtar kartı, eski makinelerde sunucu anahtarı onayı, ayarlar ve makine ayarları.
// Sözleşme: tinux/docs/pairing.md (v1).
import SwiftUI
import UniformTypeIdentifiers
import VisionKit

extension UTType {
    /// Telefonun anahtar dosyası (`.tinuxkey`, JSON).
    static let tinuxAnahtar = UTType(exportedAs: "app.tinux.phone-key", conformingTo: .json)
}

/// Anahtar dosyasını paylaşım sayfasıyla gönder ("Send key to Mac"; AirDrop amaçlanan yol).
struct AnahtarGonderDugmesi: View {
    @ObservedObject var baglanti: Baglanti
    var belirgin = true

    var body: some View {
        if let u = baglanti.anahtarDosyasiYaz() {
            ShareLink(item: u, preview: SharePreview(Text(verbatim: u.lastPathComponent))) {
                Label("Send key to Mac", systemImage: "square.and.arrow.up")
                    .foregroundStyle(Tema.metin)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent).tint(Tema.secim)
        }
    }
}

/// "Copy key" / "Copy command": panoya yalnız kullanıcı basınca yazılır.
struct KopyalaDugmesi: View {
    let baslik: LocalizedStringKey
    let metin: () -> String
    @State private var kopyalandi = false

    var body: some View {
        Button {
            UIPasteboard.general.string = metin()
            kopyalandi = true
            Task { try? await Task.sleep(for: .seconds(2)); kopyalandi = false }
        } label: {
            Label(kopyalandi ? "Copied" : baslik, systemImage: kopyalandi ? "checkmark" : "doc.on.doc")
                .foregroundStyle(Tema.metin)
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered).tint(Tema.metin)
    }
}

/// Bu telefonun parmak izi kutusu.
struct ParmakIziKutusu: View {
    @ObservedObject var baglanti: Baglanti

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("This phone's key").font(.caption).foregroundStyle(Tema.soluk)
            // Tek satır: parmak izi karşılaştırılır; satır kırılırken araya tire girmesin.
            Text(verbatim: baglanti.parmakIzi)
                .font(.callout.monospaced()).foregroundStyle(Tema.metin)
                .textSelection(.enabled)
                .lineLimit(1).minimumScaleFactor(0.4)
            if let h = baglanti.anahtarHatasi {
                Text(verbatim: h).font(.footnote).foregroundStyle(Tema.kirmizi)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Tema.parca))
    }
}

/// Makine bu telefonun anahtarını reddetti: anahtarı gönder ya da komutu kopyala.
struct EslestirmeKarti: View {
    @ObservedObject var baglanti: Baglanti
    /// Anahtarı reddeden makineler (bir ya da daha çok; tek kart).
    let makineler: [Makine]

    var body: some View {
        let adlar = makineler.map(\.ad).formatted(.list(type: .and))
        VStack(alignment: .leading, spacing: 12) {
            Text("\(adlar) doesn't know this phone yet").font(.headline).foregroundStyle(Tema.metin)
            Text("Send this phone's key to your Mac and confirm it there. Or run this command on \(adlar):")
                .font(.subheadline).foregroundStyle(Tema.soluk)
                .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: baglanti.eklemeKomutu)
                .font(.caption.monospaced()).foregroundStyle(Tema.metin)
                .textSelection(.enabled)
                .lineLimit(4)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Tema.parca))
            ParmakIziKutusu(baglanti: baglanti)
            ViewThatFits {
                HStack(spacing: 10) { gonder; kopyala }
                VStack(spacing: 8) { gonder; kopyala }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(makineler.count == 1 ? baglanti.ton(makineler[0].id).zemin : Tema.parca.opacity(0.6)))
        .padding(.vertical, 6)
    }

    private var gonder: some View { AnahtarGonderDugmesi(baglanti: baglanti) }
    private var kopyala: some View { KopyalaDugmesi(baslik: "Copy command") { baglanti.eklemeKomutu } }
}

/// Eski (QR'sız) makinede ilk bağlantı: parmak izini göster, onaylanınca sabitle.
struct SunucuOnayi: View {
    @ObservedObject var baglanti: Baglanti
    let makine: String
    let anahtar: String
    let degisti: Bool

    var body: some View {
        let ad = baglanti.etiket(makine).ad
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("First connection: \(ad) identified itself with this key. Confirm only if it matches the machine's fingerprint (ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub). Pairing with a QR code checks this for you.")
                        .font(.subheadline).foregroundStyle(Tema.metin)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: anahtar.split(separator: " ").first.map(String.init) ?? "")
                            .font(.caption).foregroundStyle(Tema.soluk)
                        Text(verbatim: Anahtar.parmakIzi(anahtar))
                            .font(.callout.monospaced()).foregroundStyle(Tema.metin)
                            .textSelection(.enabled)
                            .lineLimit(1).minimumScaleFactor(0.4)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Tema.parca))
                    Button {
                        baglanti.makine(makine).sunucuAnahtariniKabulEt(anahtar)
                    } label: {
                        Text("Trust and connect").foregroundStyle(Tema.metin).frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent).tint(Tema.secim)
                    Button(role: .cancel) {
                        baglanti.makine(makine).sunucuAnahtariniReddet()
                    } label: {
                        Text("Don't connect").foregroundStyle(Tema.metin).frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                }
                .padding(20)
            }
            .background(Tema.kenar.ignoresSafeArea())
            .navigationTitle(Text("Host key"))
            .navigationBarTitleDisplayMode(.inline)
        }
        .interactiveDismissDisabled()
    }
}

// MARK: - eşleştirme sayfası

struct EslestirmeEkrani: View {
    @ObservedObject var baglanti: Baglanti
    @Environment(\.dismiss) private var kapat
    @State private var yapistirilan = ""
    @State private var tariyor = false
    /// Makine başına bağlanma sonucu.
    @State private var baglanma: [String: BaglanmaHali] = [:]

    enum BaglanmaHali: Equatable { case deneniyor, tamam, reddedildi, hata(String) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let s = baglanti.sonEslestirme {
                        sonuc(s)
                    } else {
                        giris
                    }
                }
                .padding(20)
            }
            .background(Tema.kenar.ignoresSafeArea())
            .navigationTitle(Text("Pair"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { kapat() } label: { Text("Done").foregroundStyle(Tema.metin) }
                }
            }
            .sheet(isPresented: $tariyor) {
                QRTaramaSayfasi { metin in
                    tariyor = false
                    baglanti.eslestir(metin)
                }
            }
            .onChange(of: baglanti.sonEslestirme) { _, _ in baglanma = [:] }
        }
        .tint(Tema.metin)
    }

    // Adım 1: tara ya da yapıştır.
    @ViewBuilder private var giris: some View {
        Text("On your Mac: Tinux → Settings → Phones → Pair a phone. Scan the code it shows with this phone's camera, or scan it here.")
            .font(.subheadline).foregroundStyle(Tema.soluk)
            .fixedSize(horizontal: false, vertical: true)
        if let h = baglanti.eslestirmeHatasi {
            Label { Text(verbatim: h) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
                .font(.subheadline).foregroundStyle(Tema.kirmizi)
        }
        Button { tariyor = true } label: {
            Label("Scan QR code", systemImage: "qrcode.viewfinder")
                .foregroundStyle(Tema.metin)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.borderedProminent).tint(Tema.secim)
        VStack(alignment: .leading, spacing: 8) {
            Text("Or paste the pairing link").font(.footnote).foregroundStyle(Tema.soluk)
            TextField(text: $yapistirilan, prompt: Text(verbatim: "tinux://pair?d=…").foregroundStyle(Tema.soluk)) {
                Text("Pairing link")
            }
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .keyboardType(.URL)
            .font(.callout.monospaced())
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Tema.parca))
            Button {
                baglanti.eslestir(yapistirilan)
                yapistirilan = ""
            } label: {
                Text("Add").foregroundStyle(Tema.metin).frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .disabled(yapistirilan.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    // Adım 2: makineler, parmak izi, anahtarı gönder, bağlan.
    @ViewBuilder private func sonuc(_ s: SonEslestirme) -> some View {
        if let k = s.kimden, !k.isEmpty {
            Text("From \(k)").font(.footnote).foregroundStyle(Tema.soluk)
        }
        VStack(spacing: 8) {
            ForEach(s.makineler, id: \.self) { id in makineSatiri(id, s.sonuclar[id]) }
        }
        Text("Now send this phone's key to your Mac. Check that the Mac shows the same fingerprint, then confirm it there.")
            .font(.subheadline).foregroundStyle(Tema.metin)
            .fixedSize(horizontal: false, vertical: true)
        ParmakIziKutusu(baglanti: baglanti)
        AnahtarGonderDugmesi(baglanti: baglanti)
        KopyalaDugmesi(baslik: "Copy key") { baglanti.acikAnahtar }
        Button { Task { await baglan(s) } } label: {
            Label("Connect", systemImage: "bolt.horizontal")
                .foregroundStyle(Tema.metin)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.borderedProminent).tint(Tema.secim)
        .disabled(baglanma.values.contains(.deneniyor))
        Button {
            baglanti.sonEslestirme = nil
            baglanti.eslestirmeHatasi = nil
        } label: {
            Text("Scan another code").font(.footnote).foregroundStyle(Tema.soluk).frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
    }

    private func makineSatiri(_ id: String, _ r: EslestirmeSonucu?) -> some View {
        let m = baglanti.kayit(id)
        let ton = baglanti.ton(id)
        return HStack(alignment: .top, spacing: 10) {
            Circle().fill(ton.ton).frame(width: 10, height: 10).padding(.top, 5)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: m?.ad ?? id).font(.body.weight(.semibold)).foregroundStyle(Tema.metin)
                if let m {
                    Text(verbatim: "\(m.kullanici)@\(m.adresler.first ?? "?")" + (m.port == 22 ? "" : ":\(m.port)"))
                        .font(.caption.monospaced()).foregroundStyle(Tema.soluk).lineLimit(1)
                }
                Group {
                    switch r {
                    case .eklendi: Text("Added")
                    case .guncellendi: Text("Updated")
                    case .catisma: Text("Already paired with a different host key. Remove it in Settings, then scan again.").foregroundStyle(Tema.kirmizi)
                    case nil: EmptyView()
                    }
                }
                .font(.caption).foregroundStyle(Tema.soluk)
                switch baglanma[id] {
                case .deneniyor: HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("Connecting…") }.font(.caption).foregroundStyle(Tema.soluk)
                case .tamam: Label("Connected", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(ton.ton)
                case .reddedildi: Text("The Mac hasn't accepted this phone's key yet.").font(.caption).foregroundStyle(Tema.turuncu)
                case .hata(let h): Text(verbatim: h).font(.caption).foregroundStyle(Tema.kirmizi).lineLimit(4)
                case nil: EmptyView()
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(ton.zemin))
    }

    private func baglan(_ s: SonEslestirme) async {
        let idler = s.makineler.filter { s.sonuclar[$0] != .catisma && baglanti.kayit($0) != nil }
        await withTaskGroup(of: Void.self) { g in
            for id in idler {
                baglanma[id] = .deneniyor
                g.addTask { @MainActor in
                    let mb = baglanti.makine(id)
                    mb.sifirla()
                    do {
                        _ = try await mb.baglanti()
                        baglanma[id] = .tamam
                    } catch {
                        baglanma[id] = mb.reddedildi ? .reddedildi : .hata(Baglanti.okunur(error))
                    }
                }
            }
        }
        if baglanma.values.contains(.tamam) { Task { await Durum.ortak.tazele() } }
        #if DEBUG
        TinuxDeneme.baglanmaSonucu = baglanma.mapValues { "\($0)" }
        #endif
    }
}

/// Kamerayla QR tarama (VisionKit). Desteklenmeyen cihazda (simülatör) açıklama gösterir.
struct QRTaramaSayfasi: View {
    let bulundu: (String) -> Void
    @Environment(\.dismiss) private var kapat

    var body: some View {
        NavigationStack {
            Group {
                if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                    QRTarayici(bulundu: bulundu).ignoresSafeArea()
                } else {
                    Text("Camera scanning isn't available here. Use the Camera app, or paste the pairing link.")
                        .font(.subheadline).foregroundStyle(Tema.soluk)
                        .multilineTextAlignment(.center).padding(30)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Tema.kenar)
                }
            }
            .navigationTitle(Text("Scan"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { kapat() } label: { Text("Cancel").foregroundStyle(Tema.metin) }
                }
            }
        }
    }
}

struct QRTarayici: UIViewControllerRepresentable {
    let bulundu: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let v = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                          qualityLevel: .balanced, isHighlightingEnabled: true)
        v.delegate = context.coordinator
        try? v.startScanning()
        return v
    }

    func updateUIViewController(_ v: DataScannerViewController, context: Context) {}

    func makeCoordinator() -> Koordinator { Koordinator(bulundu: bulundu) }

    final class Koordinator: NSObject, DataScannerViewControllerDelegate {
        let bulundu: (String) -> Void
        private var bitti = false
        init(bulundu: @escaping (String) -> Void) { self.bulundu = bulundu }

        func dataScanner(_ s: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !bitti else { return }
            for i in items {
                if case .barcode(let b) = i, let p = b.payloadStringValue, p.lowercased().hasPrefix("tinux://pair") {
                    bitti = true
                    s.stopScanning()
                    bulundu(p)
                    return
                }
            }
        }
    }
}

// MARK: - ayarlar

/// Ayarlar paneli: listenin üstüne soldan kayar (dişli solda), kapanınca sola çekilir. Kendi gezinme
/// yığını var (makine ayrıntısı içeride iter). Kapatma: sol üstteki geri balonu ya da sağ kenardan
/// sola sürükleme (sistem geri hareketinin aynası). Sürükleme yalnız kök sayfada ve ince bir kenar
/// şeridinde başlar; satırlardaki sola kaydırıp silme bozulmasın.
struct AyarlarPaneli: View {
    @ObservedObject var baglanti: Baglanti
    @State private var yol: [Hedef] = []
    @State private var kayma: CGFloat = 0
    // Kapalıyken de yerinde (ekranın solunda): içinde UIKit gezinme yığını olan görünüm
    // kaldırılırken geçiş oynamıyor; kaydırarak gelip gitmek her iki yönde de çalışır.

    var body: some View {
        GeometryReader { g in
            NavigationStack(path: $yol) {
                AyarlarEkrani(baglanti: baglanti)
                    .navigationBarBackButtonHidden()
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button { kapat() } label: { Image(systemName: "chevron.backward") }
                                .accessibilityLabel(Text("Close settings"))
                        }
                    }
                    .navigationDestination(for: Hedef.self) { h in
                        if case .makine(let id) = h { MakineAyarEkrani(baglanti: baglanti, id: id) }
                    }
            }
            .overlay(alignment: .trailing) {
                if yol.isEmpty {
                    Color.clear
                        .frame(width: 18)
                        .contentShape(Rectangle())
                        .gesture(surukleme(genislik: g.size.width))
                        .ignoresSafeArea()
                }
            }
            .offset(x: acik ? kayma : -(g.size.width + 24))
            .shadow(color: .black.opacity(acik ? 0.35 : 0), radius: 12)
            .animation(.smooth(duration: 0.35), value: acik)
        }
        .allowsHitTesting(acik)
        .accessibilityHidden(!acik)
        .accessibilityAction(.escape) { kapat() }
        .onChange(of: acik) { _, a in
            if !a { kayma = 0; yol = [] }
        }
    }

    private var acik: Bool { baglanti.ayarlariAc }

    private func surukleme(genislik: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .onChanged { d in kayma = min(0, d.translation.width) }
            .onEnded { d in
                if d.translation.width < -genislik * 0.35 || d.predictedEndTranslation.width < -genislik * 0.6 {
                    kapat()
                } else {
                    withAnimation(.smooth(duration: 0.25)) { kayma = 0 }
                }
            }
    }

    private func kapat() {
        baglanti.ayarlariAc = false
    }
}

struct AyarlarEkrani: View {
    @ObservedObject var baglanti: Baglanti
    @ObservedObject var tailnet = GomuluTailnet.ortak
    @AppStorage(GomuluTailnet.acikAnahtari) private var tailnetAcik = false
    @AppStorage(GomuluTailnet.dugumAnahtari) private var dugumAdi = ""
    @State private var authKey = ""

    var body: some View {
        Form {
            Section {
                ForEach(baglanti.makineler) { m in
                    NavigationLink(value: Hedef.makine(m.id)) {
                        HStack(spacing: 10) {
                            Circle().fill(baglanti.ton(m.id).ton).frame(width: 10, height: 10)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: m.ad)
                                Text(verbatim: "\(m.kullanici)@\(m.adresler.first ?? "?")")
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                    }
                }
                .onDelete { i in i.map { baglanti.makineler[$0].id }.forEach(baglanti.kaldir) }
                Button {
                    baglanti.sonEslestirme = nil
                    baglanti.eslestirmeHatasi = nil
                    baglanti.eslestirmeAcik = true
                } label: {
                    Label("Pair a machine", systemImage: "qrcode.viewfinder")
                }
            } header: {
                Text("Machines")
            } footer: {
                Text("On your Mac: Tinux → Settings → Phones → Pair a phone. Scanning a machine again updates its addresses.")
            }
            Section {
                LabeledContent {
                    TextField(text: $baglanti.telefonAdiAyari, prompt: Text(verbatim: UIDevice.current.name)) { Text("Name") }
                        .multilineTextAlignment(.trailing)
                        .autocorrectionDisabled()
                } label: { Text("Name") }
                LabeledContent {
                    Text(verbatim: baglanti.parmakIzi).font(.caption.monospaced()).textSelection(.enabled)
                        .lineLimit(1).minimumScaleFactor(0.4)
                } label: { Text("Fingerprint") }
                AnahtarGonderDugmesi(baglanti: baglanti)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                KopyalaDugmesi(baslik: "Copy key") { baglanti.acikAnahtar }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
            } header: {
                Text("This phone")
            } footer: {
                Text("The private key stays in this device's Keychain (this device only; not in backups or iCloud). The name is shown on your Mac.")
            }
            Section("Terminal") {
                Stepper(value: $baglanti.yaziBoyu, in: 8...20, step: 0.5) {
                    Text("Font size: \(baglanti.yaziBoyu, specifier: "%.1f") pt")
                }
            }
            tailnetBolumu
        }
        .scrollContentBackground(.hidden)
        .background(Tema.kenar.ignoresSafeArea())
        .navigationTitle(Text("Settings"))
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: tailnetAcik) { _, acik in
            if !acik { Task { await tailnet.kapat() } }
        }
    }

    @ViewBuilder private var tailnetBolumu: some View {
        Section {
            Toggle(isOn: $tailnetAcik) { Text("Built-in tailnet") }
                .disabled(!GomuluTailnet.derlemedeVar)
            if tailnetAcik && GomuluTailnet.derlemedeVar {
                LabeledContent {
                    TextField(text: $dugumAdi, prompt: Text(verbatim: GomuluTailnet.varsayilanDugum)) { Text("Node name") }
                        .multilineTextAlignment(.trailing)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                } label: { Text("Node name") }
                LabeledContent {
                    Text(verbatim: tailnet.metin)
                        .foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                } label: { Text("Built-in node") }
                if case .giris(let u) = tailnet.hal {
                    Link(destination: u) { Text("Sign in to Tailscale in the browser") }
                }
                SecureField(text: $authKey, prompt: Text(verbatim: "tskey-auth-…")) { Text("Auth key") }
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                Button { let k = authKey; authKey = ""; Task { await tailnet.authKeyKaydet(k) } } label: { Text("Join with key") }
                    .disabled(authKey.trimmingCharacters(in: .whitespaces).isEmpty)
                if !bagliYaDaBasliyor {
                    Button { Task { _ = try? await tailnet.hazir(zaman: 20) } } label: { Text("Get a browser sign-in link") }
                }
                Button(role: .destructive) { Task { await tailnet.cikis() } } label: { Text("Leave the tailnet") }
            }
        } header: {
            Text("Tailnet")
        } footer: {
            if GomuluTailnet.derlemedeVar {
                Text("Optional. With this switch Tinux joins your tailnet as its own node; no VPN is used. If the Tailscale app is on, that path is tried at the same time and whichever connects first wins. Join once: the key is deleted after joining, the identity stays on this device.")
            } else {
                Text("This build does not include the built-in tailnet. Tailscale addresses still work when the Tailscale app is on.")
            }
        }
    }

    private var bagliYaDaBasliyor: Bool {
        switch tailnet.hal { case .bagli, .baslatiliyor: return true; default: return false }
    }
}

/// Bir makinenin ayrıntısı: ad, adresler, sunucu anahtarı, kaldır.
struct MakineAyarEkrani: View {
    @ObservedObject var baglanti: Baglanti
    let id: String
    @State private var ad = ""
    @State private var silSor = false
    @Environment(\.dismiss) private var kapat

    var body: some View {
        Form {
            if let m = baglanti.kayit(id) {
                Section {
                    LabeledContent {
                        TextField(text: $ad, prompt: Text(verbatim: m.ad)) { Text("Name") }
                            .multilineTextAlignment(.trailing)
                            .onSubmit { baglanti.yenidenAdlandir(id, ad) }
                    } label: { Text("Name") }
                    LabeledContent { Text(verbatim: m.kullanici) } label: { Text("User") }
                    LabeledContent { Text(verbatim: "\(m.port)") } label: { Text("Port") }
                    LabeledContent {
                        Circle().fill(baglanti.ton(id).ton).frame(width: 14, height: 14)
                    } label: { Text("Colour") }
                }
                Section {
                    ForEach(m.adresler, id: \.self) { a in
                        HStack {
                            Text(verbatim: a).font(.callout.monospaced())
                            Spacer()
                            (Makine.tailnetMi(a) ? Text("tailnet") : Text("local network")).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                } header: { Text("Addresses") } footer: {
                    if let y = baglanti.makine(id).yol { Text("Last connection: \(y)") }
                }
                Section {
                    if let s = m.sabitAnahtar {
                        LabeledContent {
                            Text(verbatim: Anahtar.parmakIzi(s)).font(.caption.monospaced()).textSelection(.enabled)
                                .lineLimit(1).minimumScaleFactor(0.4)
                        } label: { Text("Pinned") }
                    }
                    ForEach(m.parmakIzleri, id: \.self) { k in
                        Text(verbatim: k).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                            .lineLimit(1).minimumScaleFactor(0.4)
                    }
                    if m.eski, m.sabitAnahtar != nil {
                        Button(role: .destructive) { baglanti.sabitiUnut(id) } label: { Text("Forget pinned key") }
                    }
                } header: { Text("Host key") } footer: {
                    if m.eski {
                        Text("Added before QR pairing. Pair it again from your Mac to check the host key with a QR code.")
                    } else {
                        Text("Only these host keys are accepted. If the machine was reinstalled, remove it and pair again.")
                    }
                }
                TaniBolumu(mb: baglanti.makine(id), telefonIzi: baglanti.parmakIzi)
                Section {
                    Button(role: .destructive) { silSor = true } label: { Text("Remove machine") }
                } footer: {
                    Text("Removes it from this phone only. To revoke this phone's access, remove the phone on the Mac (Settings → Phones).")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Tema.kenar.ignoresSafeArea())
        .navigationTitle(Text(verbatim: baglanti.kayit(id)?.ad ?? ""))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { ad = baglanti.kayit(id)?.ad ?? "" }
        .onDisappear { if !ad.isEmpty { baglanti.yenidenAdlandir(id, ad) } }
        .confirmationDialog(Text("Remove \(baglanti.kayit(id)?.ad ?? id)?"), isPresented: $silSor, titleVisibility: .visible) {
            Button(role: .destructive) { baglanti.kaldir(id); kapat() } label: { Text("Remove") }
        }
    }
}

/// Tanı: bu makineye son denemede sunulan anahtarın (gerçekten imzalayanın) parmak izi ve son hata.
/// Mac'teki `tinux phone list` iziyle karşılaştırmak için.
private struct TaniBolumu: View {
    @ObservedObject var mb: MakineBaglantisi
    let telefonIzi: String

    var body: some View {
        Section {
            LabeledContent {
                Text(verbatim: mb.sunulanIz ?? telefonIzi).font(.caption.monospaced()).textSelection(.enabled)
            } label: { Text("Key offered") }
            if let h = mb.sonHata {
                Text(verbatim: h).font(.caption).foregroundStyle(Tema.turuncu).textSelection(.enabled)
            }
            ShareLink(item: Tani.paylasimDosyasi()) { Text("Share log") }
            Button(role: .destructive) { Tani.temizle() } label: { Text("Clear log") }
        } header: { Text("Diagnostics") } footer: {
            Text("The fingerprint of the key this phone signs with when it connects. It should match the phone's line in tinux phone list on the machine. The log is a per-path timeline of connection attempts; it contains no keys or command output.")
        }
    }
}
