// Tinux: hangi yüzeyde hangi oturum açık — Tinux'un kendi kaydı. Yüzey açılırken yazılır,
// yüzey kapanınca ya da bağlantı bitip yüzeyde boş kabuk kalınca düşer. Ağ sorgusuna bağlı
// değildir (uzak oturumlar da tanınır); yerel tmux istemcileri ayrıca tty ile düzeltilir.
import AppKit

@MainActor
final class TinuxKayit {
    private struct Kayit {
        let ref: TinuxYuzeyRef
        var anahtar: String
        var zaman: Date
    }

    /// Yeni açılan yüzeyde kabuk komutu başlatırken (bağlantıdan önce) ön plan henüz kabuktur;
    /// bu süre içinde kayıt "boş kabuk" diye düşürülmez.
    static let ilkSure: TimeInterval = 8

    private var kayitlar: [ObjectIdentifier: Kayit] = [:]

    /// "<machine id>|<target>" (e.g. "studio|39").
    static func anahtar(_ m: MakineAdi, _ hedef: String) -> String { m.rawValue + "|" + hedef }

    func yaz(_ y: Ghostty.SurfaceView, _ anahtar: String) {
        // Aynı oturum başka bir yüzeyde kayıtlıysa o kayıt düşer (bir oturum, bir yüzey).
        kayitlar = kayitlar.filter { $0.value.anahtar != anahtar || $0.value.ref.yuzey === y }
        kayitlar[ObjectIdentifier(y)] = Kayit(ref: TinuxYuzeyRef(y), anahtar: anahtar, zaman: Date())
        TinuxBirak.hazirla(y)
    }

    private func gecerli(_ k: Kayit) -> Bool {
        guard let y = k.ref.yuzey, TinuxAcici.yasiyor(y) else { return false }
        if Date().timeIntervalSince(k.zaman) < Self.ilkSure { return true }
        return TinuxAcici.tur(y) != .bosKabuk
    }

    func temizle() {
        kayitlar = kayitlar.filter { gecerli($0.value) }
    }

    func anahtar(_ y: Ghostty.SurfaceView) -> String? {
        guard let k = kayitlar[ObjectIdentifier(y)], gecerli(k) else { return nil }
        return k.anahtar
    }

    /// Anahtarlardan birinin açık olduğu yüzey.
    func yuzey(_ anahtarlar: Set<String>) -> Ghostty.SurfaceView? {
        for k in kayitlar.values where anahtarlar.contains(k.anahtar) && gecerli(k) {
            return k.ref.yuzey
        }
        return nil
    }

    var acikAnahtarlar: Set<String> {
        Set(kayitlar.values.filter { gecerli($0) }.map(\.anahtar))
    }

    /// Yerel tmux istemcileri: tty → oturum adı. Kullanıcı tmux içinde oturum değiştirdiyse ya da
    /// oturumu Tinux dışında (elle `tmux a`) açtıysa kayıt buna göre düzelir.
    func yerelDuzelt(_ m: MakineAdi, istemciler: [String: String]) {
        for y in TinuxAcici.tumYuzeyler {
            guard let t = y.surfaceModel?.ttyName, let ad = istemciler[TinuxAcici.ttyKisa(t)] else { continue }
            let a = Self.anahtar(m, ad)
            if kayitlar[ObjectIdentifier(y)]?.anahtar != a { yaz(y, a) }
            else { kayitlar[ObjectIdentifier(y)]?.zaman = Date() }
        }
    }
}
