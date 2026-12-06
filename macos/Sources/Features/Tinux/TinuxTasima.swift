// Tinux: bir önceki paket kimliğinin (yeniden adlandırılmış eski yapılar) tercihlerini ve tarayıcı
// verisini yeni alana bir kez taşır. Eski kimlik Info.plist'te `TinuxEskiKimlik` (build.sh'e
// TINUX_ESKI_KIMLIK ile verilir); yoksa hiçbir şey yapılmaz. Eski alan silinmez; taşındı işareti
// yeni alanda durur.
import AppKit

enum TinuxTasima {
    /// Eski paket kimliği ve anahtar öneki (eski kimliğin son parçası + ".").
    static let eskiKimlik: String? = (Bundle.main.object(forInfoDictionaryKey: "TinuxEskiKimlik") as? String)
        .flatMap { $0.isEmpty ? nil : $0 }
    static var eskiOnek: String { (eskiKimlik?.split(separator: ".").last.map(String.init) ?? "") + "." }

    private static var isaret: String { TinuxAd.anahtar("eskiAdTasindi") }

    static func yap() {
        let yeni = UserDefaults.standard
        guard let eskiKimlik, !yeni.bool(forKey: isaret), let bid = Bundle.main.bundleIdentifier, bid != eskiKimlik else { return }
        defer { yeni.set(true, forKey: isaret) }

        // 1) Tercihler: eski alandaki her anahtar, yeni alanda yoksa kopyalanır; eski önek
        //    "tinux." olur (çubuk durumu, kenar hareketi eşikleri, alt ajan seçimleri, tarayıcı).
        if let eski = UserDefaults.standard.persistentDomain(forName: eskiKimlik) {
            var n = 0
            for (a, v) in eski {
                let hedef = a.hasPrefix(eskiOnek) ? TinuxAd.anahtar(String(a.dropFirst(eskiOnek.count))) : a
                if yeni.object(forKey: hedef) == nil { yeni.set(v, forKey: hedef); n += 1 }
            }
            NSLog("\(TinuxAd.ad): eski tercihlerden \(n) anahtar taşındı")
        }

        // 2) Tarayıcı verisi (WKWebsiteDataStore.default: çerezler, yerel depo). Henüz hiçbir
        //    web görünümü açılmadan kopyalanır; hedef varsa dokunulmaz.
        let fm = FileManager.default
        let lib = fm.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        for alt in ["WebKit", "HTTPStorages"] {
            for ek in ["", ".binarycookies"] {
                let kaynak = lib.appendingPathComponent(alt).appendingPathComponent(eskiKimlik + ek)
                let hedef = lib.appendingPathComponent(alt).appendingPathComponent(bid + ek)
                guard fm.fileExists(atPath: kaynak.path), !fm.fileExists(atPath: hedef.path) else { continue }
                do {
                    try fm.copyItem(at: kaynak, to: hedef)
                    NSLog("\(TinuxAd.ad): \(alt)/\(eskiKimlik + ek) taşındı")
                } catch {
                    NSLog("\(TinuxAd.ad): \(alt)/\(eskiKimlik + ek) taşınamadı: \(error)")
                }
            }
        }
    }
}
