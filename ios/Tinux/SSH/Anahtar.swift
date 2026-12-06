// Tinux iOS: bu cihazın ssh kimliği. İlk açılışta Ed25519 anahtarı üretilir ve Keychain'e
// `WhenUnlockedThisDeviceOnly` olarak yazılır (iCloud Anahtar Zinciri'ne ve yedeğe gitmez).
// Özel anahtar hiçbir yere yazılmaz, loglanmaz, dışa verilmez; yalnız açık anahtar gösterilir.
import CryptoKit
import Foundation
import NIOSSH
import Security
import UIKit

enum Anahtar {
    private static let servis = "app.tinux.ios.ssh"
    /// Eşleştirme öncesi sürümün Anahtar Zinciri servisi "<paket kimliği>.ssh": varsa anahtar buradan
    /// kopyalanır (aynı anahtar kalsın, Mac'lerdeki authorized_keys satırları geçerli kalsın). Eski öğe
    /// SİLİNMEZ: silindiğinde eski bir derleme yeniden kurulunca yeni bir anahtar üretip telefonun
    /// kimliğini değiştiriyordu (simülatörde v1 → yeni → v1: OkUBe9… yerine DLvNIJ…, 6 Ara 2026).
    private static var eskiServisler: [String] {
        guard let b = Bundle.main.bundleIdentifier else { return [] }
        return [b + ".ssh"].filter { $0 != servis }
    }
    private static let hesap = "ed25519"

    /// Keychain'deki anahtar; yoksa üretilip yazılır.
    static func yukleVeyaUret() throws -> Curve25519.Signing.PrivateKey {
        if let k = try oku(servis) { return k }
        for e in eskiServisler {
            if let k = try? oku(e) {
                try yaz(k)
                return k
            }
        }
        let yeni = Curve25519.Signing.PrivateKey()
        try yaz(yeni)
        return yeni
    }

    private static func oku(_ servis: String) throws -> Curve25519.Signing.PrivateKey? {
        let sorgu: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: servis,
            kSecAttrAccount as String: hesap,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var sonuc: AnyObject?
        let d = SecItemCopyMatching(sorgu as CFDictionary, &sonuc)
        if d == errSecItemNotFound { return nil }
        guard d == errSecSuccess, let veri = sonuc as? Data else { throw AnahtarHatasi.keychain(d) }
        return try Curve25519.Signing.PrivateKey(rawRepresentation: veri)
    }

    private static func yaz(_ k: Curve25519.Signing.PrivateKey) throws {
        let oge: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: servis,
            kSecAttrAccount as String: hesap,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecAttrSynchronizable as String: false,
            kSecValueData as String: k.rawRepresentation,
        ]
        let d = SecItemAdd(oge as CFDictionary, nil)
        guard d == errSecSuccess else { throw AnahtarHatasi.keychain(d) }
    }

    /// Açık anahtar satırı: "ssh-ed25519 AAAA… tinux-ios@<telefon adı>" (sözleşme §2).
    static func acikMetin(_ k: Curve25519.Signing.PrivateKey, cihaz: String) -> String {
        let a = String(openSSHPublicKey: NIOSSHPrivateKey(ed25519Key: k).publicKey)
        let c = cihaz.replacingOccurrences(of: "\n", with: " ")
        return a + " tinux-ios@" + (c.isEmpty ? "iPhone" : c)
    }

    /// OpenSSH biçimli açık anahtarın parmak izi: "SHA256:…" (ssh-keygen -l ile aynı).
    static func parmakIzi(_ openSSH: String) -> String {
        let p = openSSH.split(separator: " ")
        guard p.count >= 2, let blob = Data(base64Encoded: String(p[1])) else { return "?" }
        let b64 = Data(SHA256.hash(data: blob)).base64EncodedString()
        return "SHA256:" + b64.replacingOccurrences(of: "=", with: "")
    }
}

enum AnahtarHatasi: LocalizedError {
    case keychain(OSStatus)
    var errorDescription: String? {
        switch self {
        case .keychain(let d): return String(localized: "Keychain error (\(Int(d)))")
        }
    }
}

/// Sunucu anahtarı karşılaştırması (sabitleme makine kaydında, bkz. Makine.swift).
enum SunucuAnahtari {
    /// Tür + gövde karşılaştırması (açıklama alanı yok sayılır).
    static func ayni(_ a: String, _ b: String) -> Bool {
        a.split(separator: " ").prefix(2) == b.split(separator: " ").prefix(2)
    }
}
