// Hata sınıflaması (6 Ara 2026): v1'den beri kimlik teklifinden sonraki HER hata (kopma, zaman aşımı)
// "anahtar reddedildi" sayılıyor ve yarışı tek yolda bitiriyordu; sunucu anahtarı kabul ettiği hâlde.
import NIOSSH
import XCTest
@testable import Tinux

final class HataSiniflamaTests: XCTestCase {
    private struct Kopma: Error {}
    private func yol(_ ad: String, _ e: Error, _ gecikme: TimeInterval = 0, bekle: UInt64 = 0) -> MakineBaglantisi.Yol {
        .init(ad: ad, gecikme: gecikme, kur: { if bekle > 0 { try await Task.sleep(nanoseconds: bekle) }; throw e })
    }
    private func sonuc(_ y: [MakineBaglantisi.Yol]) async -> Error? {
        do { _ = try await MakineBaglantisi.yaris(y, makine: "m"); return nil } catch { return error }
    }

    func testRetBirYoldaYarisiBitirmez() async {
        // Ret hızlı gelir, öbür yol sonra biter: yarış ikinciyi beklemeli (sonra yine ret döner).
        let basla = Date()
        let e = await sonuc([yol("a", SSHHata.kimlikReddedildi(iz: "SHA256:x")),
                             yol("b", Kopma(), bekle: 300_000_000)])
        XCTAssertGreaterThan(Date().timeIntervalSince(basla), 0.25)
        guard case .kimlikReddedildi(let iz)? = e as? SSHHata else { return XCTFail("\(String(describing: e))") }
        XCTAssertEqual(iz, "SHA256:x")
    }

    func testKopmaRetSayilmaz() async {
        let e = await sonuc([yol("a", SSHHata.elSikismaKoptu("bağlantı kapandı")), yol("b", Kopma())])
        XCTAssertTrue(e is UlasilamadiHata, "\(String(describing: e))")
    }

    func testSunucuAnahtariUyusmazligiHemenBiter() async {
        let basla = Date()
        let e = await sonuc([yol("a", SSHHata.sunucuAnahtariDegisti(NIOSSHPrivateKey(ed25519Key: .init()).publicKey)),
                             yol("b", Kopma(), bekle: 2_000_000_000)])
        XCTAssertLessThan(Date().timeIntervalSince(basla), 1.5)
        guard case .sunucuAnahtariDegisti? = e as? SSHHata else { return XCTFail("\(String(describing: e))") }
    }

    func testIletilerAyri() {
        let ret = SSHHata.kimlikReddedildi(iz: "SHA256:x").localizedDescription
        let kop = SSHHata.elSikismaKoptu("z").localizedDescription
        let yok = SSHHata.anahtarYontemiYok.localizedDescription
        XCTAssertEqual(Set([ret, kop, yok]).count, 3)
        XCTAssertTrue(ret.contains("SHA256:x"))
    }
}
