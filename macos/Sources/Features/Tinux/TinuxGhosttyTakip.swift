// Tinux: tabanı olan Ghostty'nin yeni kararlı sürümünü izle; yalnız HABER ver.
//
// Tinux kendini güncellemez (Sparkle kapalı); yeni Ghostty'yi çatala taşımak elle yapılır
// (TINUX.md, "Yeni Ghostty sürümünü almak"). Bu dosya yalnız sorar ve gösterir:
// - Kaynak: Ghostty'nin kendi kararlı güncelleme beslemesi (Ghostty.app'in Sparkle'ının okuduğu
//   https://release.files.ghostty.org/appcast.xml). "tip" ayrı beslemededir; burada yalnız
//   X.Y.Z sürümler sayılır. GitHub releases kullanılmadı: Ghostty kararlı sürümleri orada
//   yayımlamıyor (`releases/latest` 404).
// - İstek: kimlik doğrulamasız, çerezsiz (ephemeral), genel User-Agent "Tinux"; kişisel bilgi yok.
//   Ağ yoksa/yanıt bozuksa sessizce geçer.
// - Zaman: açılışta ve uygulama açıkken saatlik bakılıp son denetimden 24 saat geçtiyse.
//   LaunchAgent yok. Kapatmak: Ayarlar → Güncellemeler (settings `updates.ghostty: false`).
// - Taban sürüm tek yerden: build.sh Info.plist'e `TinuxTabanSurum` yazar (yukarı akış etiketi).
// - Gösterim: kenar çubuğunun alt satırında küçük işaret (TinuxKenarGorunum.swift, AltBilgi),
//   Hakkında penceresinde bir satır. Bildirim/uyarı penceresi yok.
import AppKit
import SwiftUI

@MainActor
final class GhosttyTakip: ObservableObject {
    static let ortak = GhosttyTakip()

    static let kaynak = URL(string: ProcessInfo.processInfo.environment["TINUX_GHOSTTY_KAYNAK"]
                            ?? "https://release.files.ghostty.org/appcast.xml")!

    /// Bu yapının Ghostty tabanı (ör. "1.4.0"). Doğrulama için TINUX_TABAN_SAHTE ile düşürülebilir.
    let taban: String? = ProcessInfo.processInfo.environment["TINUX_TABAN_SAHTE"]
        ?? (Bundle.main.object(forInfoDictionaryKey: "TinuxTabanSurum") as? String)

    @Published private(set) var enSon: String?
    @Published private(set) var enSonTarih: Date?
    @Published private(set) var sustur: String?

    private let d = UserDefaults.standard
    private var zamanlayici: Timer?
    private var basladi = false

    private init() {
        enSon = d.string(forKey: TinuxAd.anahtar("ghosttyEnSon"))
        let t = d.double(forKey: TinuxAd.anahtar("ghosttyEnSonTarih"))
        enSonTarih = t > 0 ? Date(timeIntervalSince1970: t) : nil
        sustur = d.string(forKey: TinuxAd.anahtar("ghosttySustur"))
    }

    var etkin: Bool {
        !TinuxDemo.etkin && TinuxAyar.ortak.dosya.updates?.ghostty ?? (d.object(forKey: TinuxAd.anahtar("ghosttyTakip")) as? Bool ?? true)
    }

    func basla() {
        guard !basladi else { return }
        basladi = true
        denetle(zorla: true)
        zamanlayici = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in
            MainActor.assumeIsolated { GhosttyTakip.ortak.denetle(zorla: false) }
        }
    }

    /// Açılışta her zaman, sonra son denetimden 24 saat geçtiyse.
    func denetle(zorla: Bool) {
        guard etkin, taban != nil else { return }
        let son = d.double(forKey: TinuxAd.anahtar("ghosttySonDenetim"))
        guard zorla || Date().timeIntervalSince1970 - son >= 86400 else { return }
        Task { await getir() }
    }

    private func getir() async {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 15
        c.httpCookieAcceptPolicy = .never
        c.httpShouldSetCookies = false
        c.urlCache = nil
        var r = URLRequest(url: Self.kaynak)
        r.setValue("Tinux", forHTTPHeaderField: "User-Agent")
        let s = URLSession(configuration: c)
        defer { s.finishTasksAndInvalidate() }
        guard let (veri, yanit) = try? await s.data(for: r),
              (yanit as? HTTPURLResponse)?.statusCode == 200,
              let (surum, tarih) = Self.ayikla(String(decoding: veri, as: UTF8.self)) else { return }
        d.set(Date().timeIntervalSince1970, forKey: TinuxAd.anahtar("ghosttySonDenetim"))
        d.set(surum, forKey: TinuxAd.anahtar("ghosttyEnSon"))
        d.set(tarih?.timeIntervalSince1970 ?? 0, forKey: TinuxAd.anahtar("ghosttyEnSonTarih"))
        enSon = surum
        enSonTarih = tarih
    }

    /// Beslemedeki en büyük X.Y.Z sürüm ve yayın tarihi.
    static func ayikla(_ xml: String) -> (String, Date?)? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"
        var en: (String, Date?)?
        var aralik = xml.startIndex..<xml.endIndex
        while let a = xml.range(of: "<item>", range: aralik), let b = xml.range(of: "</item>", range: a.upperBound..<xml.endIndex) {
            let oge = String(xml[a.upperBound..<b.lowerBound])
            aralik = b.upperBound..<xml.endIndex
            guard let v = etiket(oge, "sparkle:shortVersionString"),
                  v.range(of: #"^\d+\.\d+\.\d+$"#, options: .regularExpression) != nil else { continue }
            if en == nil || kiyasla(v, en!.0) > 0 { en = (v, etiket(oge, "pubDate").flatMap { f.date(from: $0) }) }
        }
        return en
    }

    private static func etiket(_ s: String, _ ad: String) -> String? {
        guard let a = s.range(of: "<\(ad)>"), let b = s.range(of: "</\(ad)>", range: a.upperBound..<s.endIndex) else { return nil }
        return s[a.upperBound..<b.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func kiyasla(_ x: String, _ y: String) -> Int {
        let a = x.split(separator: ".").map { Int($0) ?? 0 }, b = y.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(a.count, b.count) {
            let p = i < a.count ? a[i] : 0, q = i < b.count ? b[i] : 0
            if p != q { return p < q ? -1 : 1 }
        }
        return 0
    }

    /// Tabandan yeni bir sürüm biliniyor mu (susturmadan bağımsız).
    var yeniVar: Bool {
        guard let t = taban, let e = enSon else { return false }
        return Self.kiyasla(e, t) > 0
    }

    /// Kenar çubuğunda işaret gösterilsin mi.
    var goster: Bool { etkin && yeniVar && sustur != enSon }

    func hatirlatma() {
        guard let e = enSon else { return }
        sustur = e
        d.set(e, forKey: TinuxAd.anahtar("ghosttySustur"))
    }

    var notlarURL: URL? {
        enSon.flatMap { URL(string: "https://ghostty.org/docs/install/release-notes/" + $0.replacingOccurrences(of: ".", with: "-")) }
    }

    /// Hakkında satırı.
    var hakkindaSatiri: String {
        let t = taban ?? "?"
        if yeniVar, let e = enSon { return String(localized: "Based on Ghostty \(t) · \(e) available") }
        return String(localized: "Based on Ghostty \(t)") + (enSon != nil ? " · " + String(localized: "up to date") : "")
    }

    /// Sürüm notlarını Tinux tarayıcı panelinde aç (öndeki pencerede).
    func notlariAc() {
        guard let u = notlarURL,
              let w = NSApp.keyWindow ?? NSApp.mainWindow ?? TerminalController.preferredParent?.window,
              let p = TarayiciYonetici.ortak.ac(w, odakla: true) else { return }
        p.yukle(u)
    }
}

/// Kenar çubuğunun alt satırındaki sakin işaret ve açılır kutusu.
struct GhosttyIsareti: View {
    @ObservedObject var takip = GhosttyTakip.ortak
    @State private var acik = false

    var body: some View {
        if takip.goster, let e = takip.enSon {
            Button { acik.toggle() } label: {
                Text("Ghostty \(e) is out").font(.system(size: 10.5)).foregroundStyle(Tema.soluk)
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .overlay(Capsule().strokeBorder(Tema.soluk.opacity(0.5), lineWidth: 0.8))
            }
            .buttonStyle(.plain)
            .help(String(localized: "Tinux is based on Ghostty \(takip.taban ?? "?"); a new stable release is out"))
            .popover(isPresented: $acik, arrowEdge: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Ghostty \(e) is out").font(.system(size: 12, weight: .semibold))
                    Text("Tinux base: Ghostty \(takip.taban ?? "?")").font(.system(size: 11))
                    if let t = takip.enSonTarih {
                        Text("Released: \(t.formatted(date: .long, time: .omitted))").font(.system(size: 11))
                    }
                    Text("Tinux moves to a new Ghostty with its own releases.")
                        .font(.system(size: 10.5)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Release notes") { acik = false; takip.notlariAc() }
                        Button("Don't remind me about this version") { acik = false; takip.hatirlatma() }
                    }
                    .controlSize(.small)
                }
                .padding(12)
                .frame(width: 290)
            }
        }
    }
}
