// Tinux: doğrulama kancası. Yalnız TINUX_DENE ortam değişkeniyle çalışır; normal açılışta
// hiçbir şey yapmaz. Adımlar ";" ile:
//   pencere (yoksa yeni pencere)   bekle:<sn>   kenar   (⌥⌘O ile aynı: aç/kapa)
//   tus:<harf>:<cmd,shift,opt,ctrl>  anahtar penceresine tuş (ör. tus:d:cmd = ⌘D, tus:f:cmd,shift)
//   ac:<Makine>:<ad>:<sekme|sag|alt|pencere>
//   birak:<Makine>:<ad>:<sol|sag|ust|alt>   odaklı bölmenin o kenarına bırakılmış gibi
//   durum   pencere/sekme/bölme/çubuk durumu   foto:<yol.png>  öndeki pencerenin görüntüsü
//   yeni:<Makine>   hareket:<ac|kapa|yari|yariac|orta|dikey>   cik
// Ayarlar ve eşleştirme (TINUX_DENE_ONAY=1 iken onay pencereleri kendiliğinden kabul edilir ve
// bilgi pencereleri yalnız stdout'a yazılır):
//   ayarlar:<genel|makineler|telefonlar|tarayici|gorunum|guncellemeler>   ayarfoto:<yol.png>
//   sina:<makine id>:<çıktı dosyası>     bağlantı sınaması adımları (bitene dek bekler)
//   eslestir:<id,id>:<çıktı dosyası>     eşleştirme QR'ının URL'si (hazır olana dek bekler)
//   anahtar:<yol.tinuxkey>               telefonun anahtar dosyası açılmış gibi ("s":"OTURUM" = gösterilen kod)
//   telefonlar:<çıktı dosyası>           eşleşmiş telefonlar (tüm makineler, JSON satırları)
//   bekledosya:<yol>:<sn>   dosya gelene dek bekle
//   makineekle:<makine JSON>  makinesil:<id>   Ayarlar → Makineler'deki kaydet/sil yolu
//   satirlar:<çıktı dosyası>             kenar çubuğu satırları (makine|oturum|araç|durum)
//   tk:<komut>[:arg|--tab=t2|--label=x]  tarayıcı komutu (soket isteğiyle aynı)
//   tik:<adres|sayfa|sayfacmd|serit:<n>|kapatx:<n>|arti>   ortatik:<n>   sekmeler   tarayıcı paneli
//   unut:<Makine>:<ad>                   yeniden başlatmada kapanmış konuşmayı listeden kaldır
//                                        (ac:<Makine>:<ad> o satırı geri açar)
//   liste:<oturumlar|gecmis>             kenar çubuğunun listesi
//   sohbet:<Makine>:<kimlik başı>[:<yer>] geçmişteki konuşmayı aç (tık gibi)
//   sohbetler:<çıktı dosyası>            geçmiş satırları (makine|kimlik|grup|açık oturum|başlık)
import AppKit

@MainActor
enum TinuxDeneme {
    static var basladi = false
    /// TINUX_DENE_ONAY=1: confirmation alerts are accepted, info alerts only printed.
    static let otomatikOnay = ProcessInfo.processInfo.environment["TINUX_DENE_ONAY"] == "1"

    static func belkiBasla(_ d: Durum) {
        guard !basladi, let t = ProcessInfo.processInfo.environment["TINUX_DENE"] else { return }
        basladi = true
        let adimlar = t.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
        Task { @MainActor in
            for a in adimlar {
                let p = a.split(separator: ":", maxSplits: 5, omittingEmptySubsequences: false).map(String.init)
                @MainActor func bul() -> Satir? { d.satirlar.first { $0.makine.rawValue == p[1] && $0.o.name == p[2] } }
                // Ekran kilitliyken anahtar pencere yok: öndeki pencerenin seçili sekmesi.
                let on0 = NSApp.keyWindow ?? TerminalController.preferredParent?.window
                let on = on0?.tabGroup?.selectedWindow ?? on0
                switch p[0] {
                case "bekle":
                    try? await Task.sleep(nanoseconds: UInt64((Double(p[1]) ?? 1) * 1e9))
                case "pencere":
                    // Ekran kilitliyken uygulama öne gelmez; Ghostty ilk pencereyi öne gelince açar.
                    NSApp.activate(ignoringOtherApps: true)
                    if let g = TinuxAcici.ghostty, TerminalController.all.isEmpty { _ = TerminalController.newWindow(g) }
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                case "tam":
                    // tam:native | tam:nonNativePaddedNotch … (yeşil düğme yerel tam ekrandır)
                    if let c = on?.windowController as? TerminalController, let m = FullscreenMode(rawValue: p[1]) {
                        c.toggleFullscreen(mode: m)
                    }
                case "yeni":
                    d.yeni(p[1].isEmpty ? d.yerel : MakineAdi(p[1]), pencere: on)
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                case "hareket":
                    // Trackpad dokunuş örnekleri benzetilir (gerçek trackpad yok / ekran kilitli).
                    guard let k = (on?.contentView as? TerminalViewContainer)?.tinux else { break }
                    func dogru(_ x0: CGFloat, _ x1: CGFloat, _ y0: CGFloat, _ y1: CGFloat, _ n: Int) -> [(CGFloat, CGFloat)] {
                        (0...n).map { i in let f = CGFloat(i) / CGFloat(n); return (x0 + (x1 - x0) * f, y0 + (y1 - y0) * f) }
                    }
                    let r: String
                    switch p[1] {
                    case "ac": r = await TinuxHareket.ortak.benzet(k, ornekler: dogru(0.04, 0.36, 0.5, 0.52, 20))
                    case "kapa": r = await TinuxHareket.ortak.benzet(k, ornekler: dogru(0.22, 0.02, 0.5, 0.5, 12))
                    case "yari": r = await TinuxHareket.ortak.benzet(k, ornekler: dogru(0.04, 0.10, 0.5, 0.5, 10), aralik: 0.05)
                    case "yariac": r = await TinuxHareket.ortak.benzet(k, ornekler: dogru(0.04, 0.24, 0.5, 0.5, 10), aralik: 0.05)
                    case "ac2": r = await TinuxHareket.ortak.benzet(k, ornekler: dogru(0.05, 0.27, 0.5, 0.53, 14), aralikParmak: 0.22)
                    case "kapaorta": r = await TinuxHareket.ortak.benzet(k, ornekler: dogru(0.70, 0.50, 0.4, 0.42, 12))
                    case "kapadikey": r = await TinuxHareket.ortak.benzet(k, ornekler: dogru(0.60, 0.61, 0.3, 0.7, 12))
                    case "kenardisi": r = await TinuxHareket.ortak.benzet(k, ornekler: dogru(0.12, 0.40, 0.5, 0.5, 12), aralikParmak: 0.2)
                    case "orta": r = await TinuxHareket.ortak.benzet(k, ornekler: dogru(0.50, 0.80, 0.5, 0.5, 10))
                    case "dikey": r = await TinuxHareket.ortak.benzet(k, ornekler: dogru(0.04, 0.06, 0.2, 0.7, 10))
                    default: r = "?"
                    }
                    print("DENE hareket \(p[1]): \(r)")
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    print("DENE hareket sonrası: kenarAcik=\(TinuxKenar.acik) ilerleme=\(k.ilerlemeDegeri) genislik=\(k.gorunenGenislik)")
                case "is":
                    // Odaklı bölmenin sağına Tinux dışı bir iş (uzun süren komut) açar.
                    if let c = on?.windowController as? TerminalController,
                       let y = c.focusedSurface ?? c.surfaceTree.root?.leftmostLeaf() {
                        var cfg = Ghostty.SurfaceConfiguration()
                        cfg.command = "/bin/sleep 300"
                        _ = c.newSplit(at: y, direction: .right, baseConfig: cfg)
                    }
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                case "sira":
                    // Çubuktaki sıra (yalnız tinux-* deneme oturumları ve ilk 6 satır).
                    let l = d.duzListe
                    let sec = l.filter { $0.o.name.hasPrefix("tinux-") || $0.o.name.hasPrefix("uzak") }
                    print("DENE sira:", sec.map { "\($0.o.name)@\($0.o.state)/\($0.sira % 100000)" }.joined(separator: " "))
                case "tk":
                    // tk:<komut>[:arg|arg…]: tarayıcı komutu (CLI'nin soketten verdiğiyle aynı giriş).
                    // `--tab=t2` argümanı isteğin `tab`ı, `--<ad>=<değer>` seçenek olur.
                    var args = p.count > 2 ? p[2...].joined(separator: ":").split(separator: "|").map(String.init) : []
                    var istek: [String: Any] = ["cmd": p[1]]
                    var secenek: [String: Any] = [:]
                    args.removeAll { x in
                        guard x.hasPrefix("--"), let e = x.firstIndex(of: "=") else { return false }
                        let ad = String(x[x.index(x.startIndex, offsetBy: 2)..<e]), deger = String(x[x.index(after: e)...])
                        if ad == "tab" { istek["tab"] = deger } else { secenek[ad] = deger }
                        return true
                    }
                    istek["args"] = args
                    istek["opts"] = secenek
                    let r = await TarayiciKomut.isle(istek, TarayiciKaynak(makine: Makine.buMakine, yerel: true))
                    let ozet = ((r["text"] as? String) ?? (r["error"] as? String) ?? "").prefix(160)
                    print("DENE tk \(p[1]): ok=\(r["ok"] ?? "-") \(ozet.replacingOccurrences(of: "\n", with: " ⏎ "))")
                case "odak":
                    let f = on?.firstResponder
                    let terminal = (on?.windowController as? BaseTerminalController)?.focusedSurface
                    print("DENE odak: \(f.map { "\(type(of: $0))" } ?? "-") terminalde=\(f === terminal) anahtar=\(on?.isKeyWindow ?? false)")
                case "ajanizle":
                    // ajanizle:<ajan-id>:<Makine>[:sag|alt|sekme]: ajan o makinenin bir satırında
                    // yoksa ilk satırına iliştirilmiş sayılır (sahte uzak makine için).
                    let mk = p.count > 2 && !p[2].isEmpty ? MakineAdi(p[2]) : d.yerel
                    let bulunan = d.satirlar.lazy.filter { $0.makine == mk }.compactMap { s in s.ajanlar.first { $0.id == p[1] }.map { (s, $0) } }.first
                    let cift = bulunan ?? d.satirlar.first { $0.makine == mk }.map {
                        ($0, Ajan(id: p[1], parent: nil, desc: "deneme", type: "general-purpose", state: "running",
                                  background: false, started: Int(Date().timeIntervalSince1970), ended: nil))
                    }
                    if let (s, aj) = cift {
                        d.ajanIzle(aj, s, p.count > 3 ? Yer(rawValue: p[3]) : nil, pencere: on)
                        print("DENE ajanizle: \(s.makine.rawValue) \(s.o.name) listede=\(bulunan != nil)")
                    } else { print("DENE: satır yok \(a)") }
                case "dosyabirak":
                    // dosyabirak:<url|ozellik|metin|soz>:<yol>[,<yol>…]: odaklı bölmeye gerçek giriş
                    // noktalarından (draggingEntered + performDragOperation) bırakılır.
                    if let c = on?.windowController as? BaseTerminalController, let y = c.focusedSurface {
                        let yollar = p[2...].joined(separator: ":").split(separator: ",").map(String.init)
                        let pb = SahteSurukleme.kur(p[1], yollar)
                        let s = SahteSurukleme(pb, on)
                        let op = y.draggingEntered(s)
                        // Söz: gerçek alma bir sürükleme oturumu ister; burada yalnız tanıma sınanır.
                        let r = p[1] == "soz" ? TinuxBirak.kabulEder(s, y) : y.performDragOperation(s)
                        print("DENE dosyabirak \(p[1]): süreç=\(TinuxAcici.surecMakinesi(y)?.rawValue ?? "-") türler=\((pb.types ?? []).map(\.rawValue)) giriş=\(op.rawValue) sonuç=\(r) dosya=\(TinuxBirak.dosyalar(pb).kaynak)")
                        pb.releaseGlobally()
                    }
                case "gonder":
                    // gonder:<yerel dosya>[,<dosya>…]: odaklı bölmeye bırakılmış gibi.
                    if let c = on?.windowController as? BaseTerminalController, let y = c.focusedSurface {
                        let urls = p[1...].joined(separator: ":").split(separator: ",").map { URL(fileURLWithPath: String($0)) }
                        if let m = TinuxBirak.uzakMakine(y) {
                            print("DENE gonder → \(m.ad.rawValue): \(urls.map(\.lastPathComponent))")
                            TinuxBirak.gonder(urls, m, y)
                        } else {
                            print("DENE gonder: yerel bölme, Ghostty davranışı")
                            y.surfaceModel?.pasteText(urls.map { Ghostty.Shell.escape($0.path) }.joined(separator: " "))
                        }
                    }
                case "ekran":
                    // Odaklı bölmenin ekran metninin son satırları (yapıştırılanı görmek için).
                    if let c = on?.windowController as? BaseTerminalController, let y = c.focusedSurface,
                       let t = y.cachedScreenContents.get() as String? {
                        let l = t.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                        print("DENE ekran:", l.suffix(3).joined(separator: " ⏎ "))
                    }
                case "agac":
                    for s in d.satirlar where !s.ajanlar.isEmpty {
                        print("DENE agac \(s.o.name) acik=\(d.agacAcik(s)) calisan=\(s.calisanAjan):",
                              s.ajanAgaci.map { String(repeating: "  ", count: $0.derinlik) + "[\($0.ajan.state)] \($0.ajan.desc)" }.joined(separator: " | "))
                    }
                case "terminal":
                    // Klavye odağı odaklı terminal bölmesine (adres çubuğundan geri).
                    if let c = on?.windowController as? BaseTerminalController, let y = c.focusedSurface {
                        on?.makeFirstResponder(y)
                    }
                case "fare":
                    d.fareUstte = p[1] == "1"
                case "tik", "nsapp", "podak", "kiyas", "sayfaodak", "menudok", "sagtik", "zincir", "ortatik", "sekmeler":
                    // Tarayıcı paneli: gerçek olay yolu (NSApp.sendEvent: yerel izleyiciler, pencere,
                    // menü) ile tık ve tuş; odak ve yapıştırılanın panodakiyle eşitliği (içerik basılmaz).
                    if let w = on { await tarayiciAdim(p, w) }
                case "kenar":
                    TinuxKenar.degistir()
                case "tus":
                    tus(p[1], p.count > 2 ? p[2] : "", on)
                case "ac":
                    if let s = bul() { d.ac(s, Yer(rawValue: p.count > 3 ? p[3] : "yerinde") ?? .yerinde, pencere: on) }
                    else { print("DENE: yok \(a)") }
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    while !d.acilan.isEmpty { try? await Task.sleep(nanoseconds: 100_000_000) }
                case "unut":
                    // unut:<Makine>:<ad>: yeniden başlatmada kapanmış konuşmayı listeden kaldır.
                    if let s = d.satirlar.first(where: { $0.makine.rawValue == p[1] && $0.o.name == p[2] && $0.geriAlinabilir }) {
                        d.unut(s)
                    } else { print("DENE: yok \(a)") }
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                case "birak":
                    guard let s = bul(), let c = on?.windowController as? TerminalController,
                          let y = c.focusedSurface ?? c.surfaceTree.root?.leftmostLeaf(), let yw = y.window else {
                        print("DENE: yok \(a)"); break
                    }
                    let r = yw.convertToScreen(y.convert(y.bounds, to: nil))
                    let n: NSPoint
                    switch p.count > 3 ? p[3] : "sag" {
                    case "sol": n = NSPoint(x: r.minX + 8, y: r.midY)
                    case "ust": n = NSPoint(x: r.midX, y: r.maxY - 8)
                    case "alt": n = NSPoint(x: r.midX, y: r.minY + 8)
                    default: n = NSPoint(x: r.maxX - 8, y: r.midY)
                    }
                    let alt = TinuxAcici.yuzeyAltinda(n, pencere: yw)
                    print("DENE birak: nokta=\(n) yuzey=\(alt.map { "\($0.cerceve)" } ?? "-")",
                          "bolge=\(alt.map { TinuxAcici.bolge(n, $0.cerceve).rawValue } ?? "-")")
                    d.birak(s, ekranNoktasi: n, pencere: yw)
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    while !d.acilan.isEmpty { try? await Task.sleep(nanoseconds: 100_000_000) }
                case "liste":
                    d.liste = KenarListesi(rawValue: p[1]) ?? .oturumlar
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    while d.liste == .gecmis && d.gecmisYukleniyor { try? await Task.sleep(nanoseconds: 200_000_000) }
                case "sohbet":
                    if let h = d.sohbetler.first(where: { $0.makine.rawValue == p[1] && $0.s.id.hasPrefix(p[2]) }) {
                        d.sohbetAc(h, Yer(rawValue: p.count > 3 ? p[3] : "yerinde") ?? .yerinde, pencere: on)
                    } else { print("DENE: yok \(a)") }
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    while !d.acilan.isEmpty { try? await Task.sleep(nanoseconds: 100_000_000) }
                case "sohbetler":
                    let metin = d.sohbetler.map { h in
                        "\(h.makine.rawValue)|\(h.s.id)|\(ZamanGrubu.grup(h.sira))|\(d.acikSatir(h)?.o.name ?? "-")|\(h.baslik)"
                    }
                    try? (metin.joined(separator: "\n") + "\n").write(toFile: String(a.dropFirst(10)), atomically: true, encoding: .utf8)
                case "durum":
                    durum(d)
                case "ayarlar":
                    TinuxAyarlarPenceresi.goster(AyarSekmesi(rawValue: p.count > 1 ? p[1] : "") ?? .genel,
                                                 makine: p.count > 2 && !p[2].isEmpty ? p[2] : nil)
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                case "ayarfoto":
                    if let v = TinuxAyarlarPenceresi.ortak.acikPencere?.contentView?.superview,
                       let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                        v.cacheDisplay(in: v.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: String(a.dropFirst(9))))
                    }
                case "sina":
                    guard p.count > 2, let m = TinuxAyar.ortak.makine(p[1]) else { print("DENE sina: makine yok"); break }
                    let s = BaglantiSinamasi()
                    s.baslat(m)
                    while s.calisiyor { try? await Task.sleep(nanoseconds: 200_000_000) }
                    let metin = s.adimlar.map { "\($0.id)\t\($0.sonuc)\t\($0.ayrinti)" }.joined(separator: "\n")
                    try? (metin + "\n").write(toFile: p[2], atomically: true, encoding: .utf8)
                    print("DENE sina \(p[1]):\n" + metin)
                case "eslestir":
                    guard p.count > 2 else { break }
                    let e = TelefonEslestirme.ortak
                    e.qrHazirla(p[1].split(separator: ",").map(String.init))
                    for _ in 0..<300 where e.hazirlaniyor || (e.qr == nil && e.hatalar.isEmpty) {
                        try? await Task.sleep(nanoseconds: 100_000_000)
                    }
                    try? ((e.qr?.url ?? "") + "\n").write(toFile: p[2], atomically: true, encoding: .utf8)
                    print("DENE eslestir: \(e.qr?.url ?? "-") hatalar=\(e.hatalar)")
                case "bekledosya":
                    // bekledosya:<yol>:<sn>  dosya oluşana dek bekle (dış adım: simülatördeki telefon)
                    let yol = p[1], sn = Double(p.count > 2 ? p[2] : "60") ?? 60
                    let son = Date().addingTimeInterval(sn)
                    while !FileManager.default.fileExists(atPath: yol) && Date() < son {
                        try? await Task.sleep(nanoseconds: 300_000_000)
                    }
                    print("DENE bekledosya: \(FileManager.default.fileExists(atPath: yol) ? "geldi" : "zaman aşımı")")
                case "makineekle":
                    // makineekle:<json of one machine>  (as Settings → Machines → + → Save)
                    if let m = try? JSONDecoder().decode(MakineAyari.self, from: Data(String(a.dropFirst(11)).utf8)) {
                        let k = TinuxAyar.ortak.makineKaydet(m, yeni: true)
                        print("DENE makine eklendi: \(k.id)")
                    }
                    try? await Task.sleep(nanoseconds: 6_000_000_000)
                case "makinesil":
                    TinuxAyar.ortak.makineSil(p[1])
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                case "anahtar":
                    // "s":"OTURUM" in the file stands for the pairing code currently shown.
                    let yol = String(a.dropFirst(8))
                    if let m = try? String(contentsOfFile: yol, encoding: .utf8), m.contains("\"OTURUM\"") {
                        TelefonEslestirme.ortak.anahtarGeldi(Data(m.replacingOccurrences(of: "\"OTURUM\"", with: "\"\(TelefonEslestirme.ortak.oturum ?? "")\"").utf8))
                    } else {
                        _ = TelefonEslestirme.dosyaAc(yol)
                    }
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                case "telefonlar":
                    var satirlar: [String] = []
                    for m in d.makineler {
                        let c = await TinuxCLI.makinede(m, ["phone", "list", "--json"], zaman: 15)
                        satirlar.append("\(m.ad.rawValue)\t" + String(decoding: c.out, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) + "\t" + c.err)
                    }
                    try? (satirlar.joined(separator: "\n") + "\n").write(toFile: String(a.dropFirst(11)), atomically: true, encoding: .utf8)
                case "satirlar":
                    let metin = d.satirlar.map { "\($0.makine.rawValue)|\($0.o.name)|\($0.o.tool)|\($0.o.state)|\($0.bayat)|\($0.baslik)" }
                        + d.makineler.map { "makine \($0.ad.rawValue) yerel=\($0.yerel) hata=\(d.hatalar[$0.ad] ?? "-")" }
                    try? (metin.joined(separator: "\n") + "\n").write(toFile: String(a.dropFirst(9)), atomically: true, encoding: .utf8)
                case "foto":
                    if let w = on { foto(w, String(a.dropFirst(5))) }
                case "ic":
                    // Pencerenin kendi çizimi (Sahne Yöneticisi küçültmesinden bağımsız; Metal
                    // katmanı, yani terminal içeriği, bu yolda çizilmez).
                    if let v = on?.contentView?.superview ?? on?.contentView,
                       let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                        v.cacheDisplay(in: v.bounds, to: rep)
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: String(a.dropFirst(3))))
                    }
                case "cik":
                    exit(0)   // çıkış onayı penceresi beklemesin
                default: break
                }
                print("DENE:", a, "· uyarı:", d.uyari ?? "-")
                fflush(stdout)
            }
        }
    }

    static func tarayiciAdim(_ p: [String], _ w: NSWindow) async {
        let panel = TarayiciYonetici.ortak.panel(w)
        func olay(_ t: NSEvent.EventType, _ nokta: NSPoint, _ m: NSEvent.ModifierFlags = []) -> NSEvent? {
            NSEvent.mouseEvent(with: t, location: nokta, modifierFlags: m, timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
        }
        switch p[0] {
        case "tik":
            let hedef: NSView?
            // tik:serit:<sıra> sekmeye, tik:kapatx:<sıra> sekmenin ×'ine, tik:arti + düğmesine,
            // tik:sayfacmd sayfaya ⌘ ile.
            let sira = p.count > 2 ? Int(p[2]) ?? 0 : 0
            switch p[1] {
            case "adres": hedef = panel?.denemeAdres
            case "sayfa", "sayfacmd": hedef = panel?.web
            case "serit": hedef = panel?.denemeSerit.oge(sira)
            case "kapatx": hedef = panel?.denemeSerit.oge(sira)?.denemeKapat
            case "arti": hedef = panel?.denemeArti
            default: hedef = (w.contentView as? TerminalViewContainer)?.terminalView
            }
            guard let v = hedef else { print("DENE tik: hedef yok"); return }
            var yerel = NSPoint(x: v.bounds.midX, y: v.bounds.midY)
            if p[1].hasPrefix("sayfa") { yerel = NSPoint(x: 80, y: v.isFlipped ? 40 : v.bounds.height - 40) }
            let n = v.convert(yerel, to: nil)
            let m: NSEvent.ModifierFlags = p[1] == "sayfacmd" ? .command : []
            if let a = olay(.leftMouseDown, n, m) { NSApp.sendEvent(a) }
            try? await Task.sleep(nanoseconds: 80_000_000)
            if let b = olay(.leftMouseUp, n, m) { NSApp.sendEvent(b) }
            try? await Task.sleep(nanoseconds: 300_000_000)
            print("DENE tik \(p[1]) → ilk yanıtlayıcı: \(w.firstResponder.map { "\(type(of: $0))" } ?? "-")")
        case "ortatik":
            // ortatik:<sıra>: sekmeye orta tık (olay doğrudan sekme görünümüne; AppKit orta tuşu
            // NSEvent.mouseEvent ile üretemiyor).
            if let v = panel?.denemeSerit.oge(Int(p[1]) ?? 0),
               let cg = CGEvent(mouseEventSource: nil, mouseType: .otherMouseUp, mouseCursorPosition: .zero, mouseButton: .center),
               let e = NSEvent(cgEvent: cg) {
                v.otherMouseUp(with: e)
            }
            try? await Task.sleep(nanoseconds: 300_000_000)
            print("DENE ortatik → sekmeler: \(panel?.sekmeler.map { ($0.etkin ? "*" : "") + $0.ad }.joined(separator: " ") ?? "-")")
        case "sekmeler":
            print("DENE sekmeler: \(panel?.sekmeler.map { ($0.etkin ? "*" : "") + $0.ad + "=" + ($0.web?.url?.absoluteString ?? "-") }.joined(separator: " ") ?? "-") ilk=\(w.firstResponder.map { "\(type(of: $0))" } ?? "-")")
        case "nsapp":
            let kodlar: [String: UInt16] = ["a": 0, "c": 8, "v": 9, "x": 7, "z": 6, "l": 37, "r": 15, "h": 4]
            var m: NSEvent.ModifierFlags = []
            for x in (p.count > 2 ? p[2] : "").split(separator: ",") {
                if x == "cmd" { m.insert(.command) }
                if x == "shift" { m.insert(.shift) }
            }
            let h = p[1]
            for t in [NSEvent.EventType.keyDown, .keyUp] {
                guard let e = NSEvent.keyEvent(with: t, location: .zero, modifierFlags: m,
                                               timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber,
                                               context: nil, characters: h, charactersIgnoringModifiers: h,
                                               isARepeat: false, keyCode: kodlar[h] ?? 0) else { continue }
                NSApp.sendEvent(e)
            }
            try? await Task.sleep(nanoseconds: 300_000_000)
            print("DENE nsapp \(p.dropFirst().joined(separator: ":")) → ilk yanıtlayıcı: \(w.firstResponder.map { "\(type(of: $0))" } ?? "-")")
        case "sagtik":
            // Adres çubuğunun sağ tık menüsü (açılmadan): Yapıştır öğesi bulunup çalıştırılır.
            guard let ed = panel?.denemeAdres.currentEditor() as? NSTextView,
                  let e = olay(.rightMouseDown, ed.convert(NSPoint(x: 5, y: 5), to: nil)),
                  let menu = ed.menu(for: e) else { print("DENE sagtik: menü yok"); return }
            let o = menu.items.first { $0.action == #selector(NSText.paste(_:)) }
            print("DENE sagtik: menüde Yapıştır=\(o != nil) etkin=\(o.map { ed.validateUserInterfaceItem($0) } ?? false)")
            if let o { _ = ed.tryToPerform(o.action!, with: o) }
        case "zincir":
            // Kopyala/Kes gönderilmeden (genel panoya yazmasın): yanıtlayıcı zincirinde kim yapardı.
            for ad in ["copy:", "cut:"] {
                let sel = Selector(ad)
                var r: NSResponder? = w.firstResponder
                while let x = r, !x.responds(to: sel) { r = x.nextResponder }
                print("DENE zincir \(ad) → \(r.map { "\(type(of: $0))" } ?? "yok")")
            }
        case "menudok":
            for m in NSApp.mainMenu?.items ?? [] where ["Edit", "Düzen"].contains(m.title) {
                m.submenu?.update()
                for o in m.submenu?.items ?? [] where !o.isSeparatorItem {
                    print("DENE menu \(o.title): tuş='\(o.keyEquivalent)' mask=\(o.keyEquivalentModifierMask.rawValue) etkin=\(o.isEnabled) eylem=\(o.action.map { NSStringFromSelector($0) } ?? "-")")
                }
            }
        case "sayfaodak":
            // Kullanıcı tıklamış gibi (ekran kilitliyken pencere anahtar olamıyor, tık odak vermiyor).
            if let p = panel?.web {
                p.odakVer()
                _ = try? await p.evaluateJavaScript("document.querySelector('#in').focus()")
            }
            print("DENE sayfaodak → ilk yanıtlayıcı: \(w.firstResponder.map { "\(type(of: $0))" } ?? "-")")
        case "podak":
            let r = w.firstResponder as? NSView
            let panelde = panel.map { p in r?.isDescendant(of: p) ?? false } ?? false
            let y = (w.windowController as? BaseTerminalController)?.focusedSurface
            print("DENE odak: ilk=\(w.firstResponder.map { "\(type(of: $0))" } ?? "-") panelde=\(panelde) terminalOdakli=\(y?.focused ?? false) anahtar=\(w.isKeyWindow)")
        case "kiyas":
            let pb = NSPasteboard.general.string(forType: .string) ?? ""
            let adres = (panel?.denemeAdres.currentEditor() as? NSTextView)?.string ?? panel?.denemeAdres.stringValue ?? ""
            var sayfa = "-"
            if let web = panel?.web,
               let v = try? await web.evaluateJavaScript("(document.querySelector('#in')||{}).value || ''") as? String {
                sayfa = "uzunluk \(v.count), panoyla aynı=\(v == pb && !pb.isEmpty), panoyu içeriyor=\(!pb.isEmpty && v.contains(pb))"
            }
            print("DENE kiyas: pano uzunluk=\(pb.count) · adres panoyu içeriyor=\(!pb.isEmpty && adres.contains(pb)) · sayfa \(sayfa)")
        default: break
        }
    }

    static func tus(_ harf: String, _ deg: String, _ w: NSWindow?) {
        let kodlar: [String: UInt16] = ["a": 0, "s": 1, "d": 2, "f": 3, "t": 17, "o": 31, "w": 13, "r": 15, "b": 11, "x": 7, "q": 12,
                                       "v": 9, "c": 8, "z": 6, "l": 37]
        var m: NSEvent.ModifierFlags = []
        for x in deg.split(separator: ",") {
            switch x {
            case "cmd": m.insert(.command)
            case "shift": m.insert(.shift)
            case "opt": m.insert(.option)
            case "ctrl": m.insert(.control)
            default: break
            }
        }
        let c = m.contains(.shift) ? harf.uppercased() : harf
        guard let w, let ev = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: m,
                                               timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: w.windowNumber, context: nil, characters: c,
                                               charactersIgnoringModifiers: harf, isARepeat: false,
                                               keyCode: kodlar[harf] ?? 0) else { print("DENE: tuş yok"); return }
        // Ekran kilitliyken uygulama etkin değil, anahtar pencere yok: NSApp.sendEvent'in yolu
        // (pencere → ana menü → ilk yanıtlayıcı) burada elle yürütülür. Menü öğesi bulunursa
        // eylemi, gerçek tuşta olduğu gibi pencerenin ilk yanıtlayıcısından zincire verilir.
        var yol = "yok"
        let ilk = w.firstResponder
        if w.performKeyEquivalent(with: ev) {
            yol = "pencere"
        } else if let o = menuOgesi(NSApp.mainMenu, harf, m), let e = o.action {
            if let t = o.target { yol = NSApp.sendAction(e, to: t, from: o) ? "menü→\(o.title)" : "menü✗" }
            else { yol = (ilk?.tryToPerform(e, with: o) ?? false) ? "menü→\(o.title)" : "menü✗(\(o.title))" }
        } else {
            w.sendEvent(ev)
            yol = "keyDown"
        }
        yol += " · ilk yanıtlayıcı: \(ilk.map { "\(type(of: $0))" } ?? "-")"
        print("DENE tus: \(deg)+\(harf) → \(yol)")
    }

    static func menuOgesi(_ menu: NSMenu?, _ harf: String, _ m: NSEvent.ModifierFlags) -> NSMenuItem? {
        for o in menu?.items ?? [] {
            if let alt = menuOgesi(o.submenu, harf, m) { return alt }
            guard !o.keyEquivalent.isEmpty, o.isEnabled || o.target != nil else { continue }
            var om = o.keyEquivalentModifierMask.intersection([.command, .shift, .option, .control])
            if o.keyEquivalent != o.keyEquivalent.lowercased() { om.insert(.shift) }
            if o.keyEquivalent.lowercased() == harf, om == m.intersection([.command, .shift, .option, .control]) { return o }
        }
        return nil
    }

    static func durum(_ d: Durum) {
        let g = TinuxAcici.ghostty
        print("DENE ayar: opacity=\(g?.config.backgroundOpacity ?? -1)",
              "bg=\(g.map { NSColor($0.config.backgroundColor).usingColorSpace(.sRGB).map { String(format: "#%02x%02x%02x", Int($0.redComponent * 255), Int($0.greenComponent * 255), Int($0.blueComponent * 255)) } ?? "?" } ?? "-")",
              "kenarAcik=\(TinuxKenar.acik) satir=\(d.satirlar.count) acik=\(d.acikAnahtarlar.sorted()) odak=\(d.odakAnahtari ?? "-") key=\(NSApp.keyWindow?.windowNumber ?? -1) aktif=\(NSApp.isActive)")
        for c in TinuxAcici.denetleyiciler {
            guard let w = c.window else { continue }
            let k = w.contentView as? TerminalViewContainer
            let fs = c.fullscreenStyle
            let ys = c.surfaceTree.root?.leaves() ?? []
            print("DENE pencere #\(w.windowNumber): cerceve=\(w.frame) ekran=\(w.screen?.frame ?? .zero)",
                  "gorunur=\(w.isVisible) yerelTam=\(w.styleMask.contains(.fullScreen))",
                  "ghosttyTam=\(fs?.isFullscreen ?? false)(\(fs.map { "\(type(of: $0))" } ?? "-"))",
                  "sekme=\(w.tabbedWindows?.count ?? 1) cubuk=\(k?.tinux?.gorunenGenislik ?? -1)",
                  "terminal=\(k?.terminalView.frame ?? .zero)")
            for y in ys {
                print("DENE   yuzey \(y.id.uuidString.prefix(8)) boyut=\(y.frame.size) tty=\(y.surfaceModel?.ttyName ?? "-")",
                      "odak=\(y === c.focusedSurface) tur=\(TinuxAcici.tur(y)) kayit=\(d.kayit.anahtar(y) ?? "-")",
                      "onplan=\(y.surfaceModel?.foregroundPID.flatMap { TinuxAcici.surec(Int32($0))?.ad } ?? "-")")
            }
        }
    }

    /// Pencerenin pencere sunucusundaki birleşik görüntüsü (kendi penceremiz: Ekran Kaydı izni
    /// gerekmez). CGWindowListCreateImage SDK'da kapalı; dlsym ile.
    static func foto(_ w: NSWindow, _ yol: String) {
        typealias F = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let h = dlopen(nil, RTLD_NOW), let sym = dlsym(h, "CGWindowListCreateImage") else { return }
        let f = unsafeBitCast(sym, to: F.self)
        guard let img = f(.null, 1 << 3, UInt32(w.windowNumber), 1 << 0)?.takeRetainedValue() else {
            print("DENE: görüntü alınamadı"); return
        }
        print("DENE foto:", w.frame, img.width, img.height)
        let rep = NSBitmapImageRep(cgImage: img)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: yol))
    }
}

/// Doğrulama: gerçek bir sürükle-bırak gibi NSDraggingInfo; pano gerçek (adlı) bir NSPasteboard.
final class SahteSurukleme: NSObject, NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    weak var hedef: NSWindow?
    init(_ pb: NSPasteboard, _ w: NSWindow?) { draggingPasteboard = pb; hedef = w }
    var draggingDestinationWindow: NSWindow? { hedef }
    var draggingSourceOperationMask: NSDragOperation { .copy }
    var draggingLocation: NSPoint { .zero }
    var draggedImageLocation: NSPoint { .zero }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination: Bool = false
    var numberOfValidItemsForDrop: Int = 1
    func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?,
                                classes classArray: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
                                using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}

    /// tür: url (NSURL nesnesi) · ozellik (yalnız public.file-url verisi, ekran görüntüsü küçük
    /// resmi gibi) · metin (yalnız kaçışlı yol metni) · soz (dosya sözü).
    static func kur(_ tur: String, _ yollar: [String]) -> NSPasteboard {
        let pb = NSPasteboard(name: .init("tinux-deneme-" + UUID().uuidString))
        pb.clearContents()
        let urls = yollar.map { URL(fileURLWithPath: $0) }
        switch tur {
        case "url":
            pb.writeObjects(urls as [NSURL])
        case "ozellik":
            pb.writeObjects(urls.map { u -> NSPasteboardItem in
                let i = NSPasteboardItem()
                i.setData(u.dataRepresentation, forType: .fileURL)
                return i
            })
        case "metin":
            pb.setString(yollar.map { $0.replacingOccurrences(of: " ", with: "\\ ") }.joined(separator: "\n"), forType: .string)
        case "soz":
            pb.writeObjects(urls.map { u in NSFilePromiseProvider(fileType: "public.png", delegate: SozTemsilcisi.ortak) })
        default: break
        }
        return pb
    }
}

final class SozTemsilcisi: NSObject, NSFilePromiseProviderDelegate {
    static let ortak = SozTemsilcisi()
    func filePromiseProvider(_ p: NSFilePromiseProvider, fileNameForType fileType: String) -> String { "soz.png" }
    func filePromiseProvider(_ p: NSFilePromiseProvider, writePromiseTo url: URL, completionHandler: @escaping (Error?) -> Void) {
        completionHandler(nil)
    }
}
