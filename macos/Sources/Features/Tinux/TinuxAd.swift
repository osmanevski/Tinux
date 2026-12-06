// Tinux: uygulamanın adı tek yerde. Ad değişince yalnız burası (ve build.sh'teki ad) değişir.
import Foundation

enum TinuxAd {
    /// Görünen ad.
    static let ad = "Tinux"
    /// Dosya/klasör/anahtar adlarında kullanılan küçük harfli ad.
    static let kisa = "tinux"

    /// UserDefaults anahtarı: "tinux.<ad>".
    static func anahtar(_ s: String) -> String { kisa + "." + s }

    /// GitHub repository (owner/name) checked for new Tinux releases. The only place it is written.
    static let depo = "osmanevski/Tinux"

    /// Uzak makinede bırakılan dosyaların klasörü ($HOME'a göre).
    static var uzakBirakmaKlasoru: String { ".cache/\(kisa)/birakilan" }
}
