// Tinux iOS: eşleştirilmiş makineler (0..n). Her makine bir eşleştirme QR'ından gelir
// (tinux/docs/pairing.md, v1): kimlik, ad, kullanıcı, port, aday adresler, renk, sunucu anahtarı
// parmak izleri. İlk başarılı bağlantıda tam anahtar sabitlenir. Kayıtlar UserDefaults'ta JSON
// (gizli değil: özel anahtar yalnız Anahtar Zinciri'nde).
import Foundation
import UIKit

struct Makine: Codable, Identifiable, Hashable {
    var id: String
    var ad: String
    var kullanici: String
    var port: Int
    /// Aday adresler, en yereli önce (QR'daki sırayla).
    var adresler: [String]
    /// "#RRGGBB" ya da nil (sıradan bir renk atanır).
    var renk: String?
    /// QR'daki sunucu anahtarı parmak izleri ("SHA256:…"). Eski kurulumdan taşınan makinede boş.
    var parmakIzleri: [String]
    /// İlk başarılı bağlantıdan sonra tam açık anahtar (OpenSSH biçimi).
    var sabitAnahtar: String?
    var eklenme: Date
    /// Eşleştirme öncesi tek-makine kurulumundan taşındı (parmak izi listesi yok).
    var eski: Bool

    /// Adresin tailnet adresi olup olmadığı: 100.64.0.0/10, *.ts.net ya da noktasız MagicDNS kısa adı.
    static func tailnetMi(_ a: String) -> Bool {
        let k = a.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        if k.hasSuffix(".ts.net") { return true }
        let p = k.split(separator: ".", omittingEmptySubsequences: false).map { UInt8($0) }
        if p.count == 4, p.allSatisfy({ $0 != nil }) {
            return p[0]! == 100 && (p[1]! & 0xC0) == 64
        }
        return !k.contains(".") && !k.contains(":") && !k.isEmpty
    }

    var yerelAdresler: [String] { adresler.filter { !Makine.tailnetMi($0) } }
    var tailnetAdresleri: [String] { adresler.filter { Makine.tailnetMi($0) } }

    enum AnahtarKarari: Equatable {
        case kabul
        /// Parmak izi QR'da var, henüz sabitlenmemiş (ya da sunucu başka bir anahtar türü sundu): sabitle.
        case sabitle(String)
        /// Eski kurulum, hiç sabitlenmemiş: kullanıcıya sorulur.
        case bilinmiyor
        case reddet
    }

    func anahtarKarari(_ gelen: String) -> AnahtarKarari {
        if let s = sabitAnahtar, SunucuAnahtari.ayni(s, gelen) { return .kabul }
        if parmakIzleri.contains(Anahtar.parmakIzi(gelen)) { return .sabitle(gelen) }
        if parmakIzleri.isEmpty && sabitAnahtar == nil { return .bilinmiyor }
        return .reddet
    }
}

// MARK: eşleştirme yükü (QR)

struct EslestirmeYuku: Decodable, Equatable {
    struct M: Decodable, Equatable {
        let id: String
        let n: String
        let u: String
        let p: Int
        let a: [String]
        let k: [String]
        let c: String?
    }
    let v: Int
    let s: String
    let from: String?
    let m: [M]

    /// `tinux://pair?d=<base64url(JSON)>` (boşluklar ve satır sonları yok sayılır).
    static func coz(_ metin: String) throws -> EslestirmeYuku {
        let t = metin.components(separatedBy: .whitespacesAndNewlines).joined()
        guard let u = URLComponents(string: t), u.scheme?.lowercased() == "tinux", u.host?.lowercased() == "pair",
              let d = u.queryItems?.first(where: { $0.name == "d" })?.value, !d.isEmpty
        else { throw EslestirmeHatasi.gecersizBaglanti }
        var b = d.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while b.count % 4 != 0 { b += "=" }
        guard let veri = Data(base64Encoded: b) else { throw EslestirmeHatasi.gecersizBaglanti }
        let y: EslestirmeYuku
        do { y = try JSONDecoder().decode(EslestirmeYuku.self, from: veri) } catch {
            throw EslestirmeHatasi.gecersizIcerik
        }
        guard y.v == 1 else { throw EslestirmeHatasi.surum(y.v) }
        guard !y.s.isEmpty, !y.m.isEmpty else { throw EslestirmeHatasi.gecersizIcerik }
        for m in y.m {
            guard !m.id.isEmpty, !m.u.isEmpty, (1...65535).contains(m.p), !m.a.isEmpty,
                  !m.k.isEmpty, m.k.allSatisfy({ $0.hasPrefix("SHA256:") })
            else { throw EslestirmeHatasi.gecersizIcerik }
        }
        return y
    }
}

enum EslestirmeHatasi: LocalizedError, Equatable {
    case gecersizBaglanti, gecersizIcerik, surum(Int)
    var errorDescription: String? {
        switch self {
        case .gecersizBaglanti: return String(localized: "This is not a Tinux pairing link (tinux://pair?d=…).")
        case .gecersizIcerik: return String(localized: "The pairing link is damaged or incomplete.")
        case .surum(let v): return String(localized: "This pairing link uses version \(v); update Tinux on this phone.")
        }
    }
}

/// Bir QR'daki makinenin telefona işlenme sonucu.
enum EslestirmeSonucu: Equatable {
    case eklendi, guncellendi
    /// Aynı kimlikli makine başka sunucu anahtarlarıyla eşli: önce kaldırılmalı.
    case catisma
}

/// Son taranan QR: anahtar dosyası ve "Bağlan" adımı bunu kullanır.
struct SonEslestirme: Equatable {
    let oturum: String
    let kimden: String?
    let makineler: [String]
    let sonuclar: [String: EslestirmeSonucu]
}

// MARK: depo

enum MakineDeposu {
    private static let anahtar = "tinux.makineler"

    static func oku() -> [Makine] {
        guard let d = UserDefaults.standard.data(forKey: anahtar),
              let l = try? JSONDecoder().decode([Makine].self, from: d) else { return [] }
        return l
    }

    static func yaz(_ l: [Makine]) {
        if let d = try? JSONEncoder().encode(l) { UserDefaults.standard.set(d, forKey: anahtar) }
    }

    /// QR'daki makineleri listeye işle (sözleşme §4). Döner: yeni liste ve makine başına sonuç.
    static func isle(_ y: EslestirmeYuku, _ liste: [Makine]) -> ([Makine], [String: EslestirmeSonucu]) {
        var l = liste
        var sonuc: [String: EslestirmeSonucu] = [:]
        for m in y.m {
            let yeniIz = Set(m.k)
            func uygula(_ e: inout Makine) {
                e.id = m.id
                e.ad = m.n
                e.kullanici = m.u
                e.port = m.p
                e.adresler = m.a
                e.renk = m.c ?? e.renk
                e.parmakIzleri = m.k
                if let s = e.sabitAnahtar, !yeniIz.contains(Anahtar.parmakIzi(s)) { e.sabitAnahtar = nil }
                e.eski = false
            }
            if let i = l.firstIndex(where: { $0.id == m.id }) {
                let e = l[i]
                let ortak = !yeniIz.isDisjoint(with: e.parmakIzleri)
                    || (e.sabitAnahtar.map { yeniIz.contains(Anahtar.parmakIzi($0)) } ?? false)
                if ortak || (e.eski && e.sabitAnahtar == nil) {
                    uygula(&l[i])
                    sonuc[m.id] = .guncellendi
                } else {
                    sonuc[m.id] = .catisma
                }
            } else if let i = l.firstIndex(where: { e in
                e.eski && (e.sabitAnahtar.map { yeniIz.contains(Anahtar.parmakIzi($0)) } ?? false)
            }) {
                // Eski tek-makine kaydı: sabitlenmiş anahtarı bu QR'daki makineninkiyse onu devral.
                uygula(&l[i])
                sonuc[m.id] = .guncellendi
            } else {
                var e = Makine(id: m.id, ad: m.n, kullanici: m.u, port: m.p, adresler: m.a, renk: m.c,
                               parmakIzleri: m.k, sabitAnahtar: nil, eklenme: Date(), eski: false)
                uygula(&e)
                l.append(e)
                sonuc[m.id] = .eklendi
            }
        }
        return (l, sonuc)
    }

    // MARK: eski kurulumdan geçiş

    /// Eşleştirme öncesi sürüm tek bir Mac'e bağlanıyordu: ayarları `tinux.yerelAd`, `tinux.tailnetAd`,
    /// `tinux.port`, `tinux.kullanici`, sabit anahtar `tinux.sunucuAnahtari.mini` (ya da v1'de adres
    /// başına `tinux.sunucuAnahtari.<adres>`). Bunlar varsa tek bir makine kaydına çevrilir ve
    /// silinir. Ayarlanmamış alanlar o sürümün varsayılanlarıydı; ürün kodunda kişisel değer
    /// olmasın diye bunlar Info.plist'teki `TinuxGecisVarsayilan`dan gelir (yerel.xcconfig'te
    /// `TINUX_GECIS_VARSAYILAN = <kullanıcı> <yerel ad> <tailnet adı> <port>`; boşsa yalnız
    /// kaydedilmiş değerler kullanılır).
    static func eskiKurulumuTasi() {
        let d = UserDefaults.standard
        guard d.data(forKey: anahtar) == nil else { return }
        let eslesti = d.bool(forKey: "tinux.eslesti")
        let anahtarlar = ["tinux.yerelAd", "tinux.tailnetAd", "tinux.port", "tinux.kullanici"]
        let sabit = eskiSabitAnahtar()
        guard eslesti || sabit != nil || anahtarlar.contains(where: { d.object(forKey: $0) != nil }) else { return }
        let v = (Bundle.main.object(forInfoDictionaryKey: "TinuxGecisVarsayilan") as? String ?? "")
            .split(separator: " ").map(String.init)
        func deger(_ k: String, _ i: Int) -> String? {
            if let s = d.string(forKey: k) { return s }
            return v.count > i && !v[i].hasPrefix("$(") ? v[i] : nil
        }
        let kullanici = deger("tinux.kullanici", 0) ?? ""
        let yerel = deger("tinux.yerelAd", 1) ?? ""
        let tailnet = deger("tinux.tailnetAd", 2) ?? ""
        let port = d.object(forKey: "tinux.port") as? Int ?? (v.count > 3 ? Int(v[3]) : nil) ?? 22
        let adresler = [yerel, tailnet].filter { !$0.isEmpty }
        if !adresler.isEmpty && !kullanici.isEmpty {
            let ad = (yerel.isEmpty ? tailnet : yerel)
                .replacingOccurrences(of: ".local", with: "")
                .replacingOccurrences(of: "-", with: " ")
            let m = Makine(id: "eski-" + (yerel.isEmpty ? tailnet : yerel).lowercased(), ad: ad,
                           kullanici: kullanici, port: port, adresler: adresler, renk: nil,
                           parmakIzleri: [], sabitAnahtar: sabit, eklenme: Date(), eski: true)
            yaz([m])
            // Eski sürüm uygulama içi tailnet'i hep açık kullanıyordu: o kurulum aynı düğümle sürsün.
            if !tailnet.isEmpty, let dz = try? GomuluTailnet.dizinYolu(),
               FileManager.default.fileExists(atPath: dz.path),
               d.object(forKey: GomuluTailnet.acikAnahtari) == nil {
                d.set(true, forKey: GomuluTailnet.acikAnahtari)
                d.set("tinux-iphone", forKey: GomuluTailnet.dugumAnahtari)   // o sürümün sabit düğüm adı
            }
        } else {
            yaz([])
        }
        (anahtarlar + ["tinux.eslesti"]).forEach { d.removeObject(forKey: $0) }
        d.dictionaryRepresentation().keys.filter { $0.hasPrefix("tinux.sunucuAnahtari.") }
            .forEach { d.removeObject(forKey: $0) }
    }

    private static func eskiSabitAnahtar() -> String? {
        let d = UserDefaults.standard
        if let k = d.string(forKey: "tinux.sunucuAnahtari.mini") { return k }
        let eski = d.dictionaryRepresentation().filter { $0.key.hasPrefix("tinux.sunucuAnahtari.") }
        let degerler = Set(eski.values.compactMap { $0 as? String })
        return degerler.count == 1 ? degerler.first : nil
    }
}

// MARK: anahtar dosyası (telefon → Mac, sözleşme §2)

struct AnahtarDosyasi: Encodable {
    let v = 1
    let type = "tinux-phone-key"
    let s: String
    let name: String
    let key: String
    let machines: [String]

    func veri() -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
        return (try? e.encode(self)) ?? Data()
    }

    /// Dosya adı: "<cihaz adı>.tinuxkey" (yol ayırıcıları çıkarılmış).
    static func dosyaAdi(_ cihaz: String) -> String {
        let t = cihaz.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (t.isEmpty ? "iPhone" : t) + ".tinuxkey"
    }
}
