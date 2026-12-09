// "Telefonun Tailscale'i açık" algısı: hücresel arayüzün operatör CGNAT adresi (100.64.0.0/10)
// Tailscale sanılmamalı (gerçek telefonda gömülü düğümü kapatan hata, 6 Ara 2026).
import XCTest
@testable import Tinux

final class TailnetAlgisiTests: XCTestCase {
    private func ip(_ s: String) -> UInt32 {
        s.split(separator: ".").reduce(UInt32(0)) { $0 << 8 | UInt32($1)! }
    }
    private func a(_ ad: String, _ adres: String) -> GomuluTailnet.Arayuz { .init(ad: ad, ipv4: ip(adres)) }

    func testHucreselCGNATTailscaleSayilmaz() {
        let l = [a("lo0", "127.0.0.1"), a("en0", "192.168.1.20"), a("pdp_ip0", "100.88.12.40")]
        XCTAssertFalse(GomuluTailnet.tailscaleTuneliGorunuyor(l))
    }

    func testYalnizWiFiTailscaleYok() {
        XCTAssertFalse(GomuluTailnet.tailscaleTuneliGorunuyor([a("lo0", "127.0.0.1"), a("en0", "192.168.1.20")]))
    }

    func testBaskaVPNTuneliTailscaleSayilmaz() {
        // Geçit gibi bir paket tüneli 198.18.0.0/15 kullanır.
        XCTAssertFalse(GomuluTailnet.tailscaleTuneliGorunuyor([a("en0", "192.168.1.20"), a("utun4", "198.18.0.1")]))
    }

    func testTailscaleTuneliIpucu() {
        let l = [a("en0", "192.168.1.20"), a("pdp_ip0", "100.88.12.40"), a("utun5", "100.101.102.103")]
        XCTAssertTrue(GomuluTailnet.tailscaleTuneliGorunuyor(l))
    }

    /// Karar algıya dayanmaz: hücresel CGNAT'lı, Tailscale'siz telefonda da tailnet yolları yarışa girer;
    /// uygulama içi düğüm açıksa (ve bu derlemede varsa) onun yolu da aynı anda yarışır.
    @MainActor func testYarisTailnetYollariniAlgiyaBakmadanIcerir() {
        let m = Makine(id: "ornek", ad: "Ornek", kullanici: "dev", port: 22,
                       adresler: ["ornek.local", "100.101.102.103"], renk: nil, parmakIzleri: ["SHA256:x"],
                       sabitAnahtar: nil, eklenme: Date(), eski: false)
        let d = UserDefaults.standard
        let eski = d.object(forKey: GomuluTailnet.acikAnahtari)
        defer { d.set(eski, forKey: GomuluTailnet.acikAnahtari) }
        let yerel = String(localized: "local network")

        d.set(false, forKey: GomuluTailnet.acikAnahtari)
        XCTAssertEqual(MakineBaglantisi.yarisYolAdlari(m), ["\(yerel) (ornek.local)", "tailnet (100.101.102.103)"])

        d.set(true, forKey: GomuluTailnet.acikAnahtari)
        var beklenen = ["\(yerel) (ornek.local)", "tailnet (100.101.102.103)"]
        if GomuluTailnet.derlemedeVar { beklenen.append("built-in tailnet (100.101.102.103)") }
        XCTAssertEqual(MakineBaglantisi.yarisYolAdlari(m), beklenen)
    }
}
