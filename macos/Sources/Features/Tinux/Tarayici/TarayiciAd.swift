// Tinux tarayıcısı: adlar ve yollar tek yerde.
//
// Komut adı (`tinux`), soket klasörü (`~/.tinux/...`) ve UserDefaults anahtarları bu addan
// türer. Ad, paketin Info.plist'indeki `TinuxKomutAdi` anahtarından okunur (tinux/build.sh'teki
// KOMUT_ADI yazar, varsayılanı build.sh'teki AD'nin küçük harfi); yoksa `TinuxAd.kisa`. Paketin
// içindeki CLI kopyası da aynı adla yazılır (bkz. tinux/bin/tinux, `AD =` satırı).
import Foundation

enum TarayiciAd {
    /// CLI'nin adı ve soket klasörünün adı (küçük harf).
    static let komut: String = {
        if let s = Bundle.main.object(forInfoDictionaryKey: "TinuxKomutAdi") as? String, !s.isEmpty { return s }
        return TinuxAd.kisa
    }()

    /// Bu makinede CLI'nin aradığı soketler: `~/.<komut>/tarayici/*.sock` (klasör 0700).
    static var soketKlasoru: String { NSHomeDirectory() + "/." + komut + "/tarayici" }

    /// ssh köprüsünün yerel uçları (CLI bu klasöre bakmaz; köken karışmasın).
    static var kopruKlasoru: String { NSHomeDirectory() + "/." + komut + "/kopru" }

    /// Uzak makinede soketlerin klasörü ($HOME'a göre).
    static var uzakGoreli: String { "." + komut + "/tarayici" }

    /// Protokol sürümü (CLI ile aynı olmalı; uyuşmazsa CLI uyarır).
    static let protokol = 1

    // MARK: yedek (başsız) tarayıcı ve çerez eşitleme (TarayiciBassiz.swift, TarayiciEsitleme.swift)

    /// Başsız yedek tarayıcının soketi (tek örnek). CLI bunu adından tanır: önce canlı bir Tinux
    /// penceresi aranır, yoksa bu.
    static var yedekSoketi: String { soketKlasoru + "/yedek.sock" }

    /// Tek örnek kilidi (flock; süreç ölünce çekirdek bırakır).
    static var yedekKilidi: String { soketKlasoru + "/yedek.kilit" }

    /// Eşitlemenin çerez DEĞERİ içermeyen kaydı (anahtar, değişim zamanı, tuzlu iz, mezar taşları).
    static func esitleKaydi(_ rol: String) -> String { NSHomeDirectory() + "/." + komut + "/esitle-\(rol).json" }

    /// Yedek tarayıcının kalıcı veri deposu (WKWebsiteDataStore(forIdentifier:)); Tinux penceresinin
    /// varsayılan deposundan ayrı: aynı Mac'te Tinux açıkken iki süreç aynı depoyu paylaşmasın.
    /// Yer: ~/Library/WebKit/<paket kimliği>/WebsiteDataStore/<bu kimlik>.
    static let yedekDepoKimligi = UUID(uuidString: "7A1C5E0B-3D2F-4B8A-9E61-54494E555859")!

    /// Başsız kip ve eşitleme aktarıcısı için ikilinin argümanları (main.swift erken yakalar).
    static let yedekArgumani = "--tinux-yedek"
    static let esitleArgumani = "--tinux-esitle"

    /// A machine id made safe for a socket file name (letters, digits, - _ .).
    static func dosyaAdi(_ s: String) -> String {
        let t = String(s.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) || "-_.".unicodeScalars.contains($0) ? Character($0) : "_" })
        return t.isEmpty ? "_" : String(t.prefix(40))
    }

    /// UserDefaults anahtarları.
    static func anahtar(_ s: String) -> String { TinuxAd.anahtar("tarayici." + s) }
}
