// Okuma görünümünün Markdown blok çözücüsü ve ANSI satır çözücüsü.
import UIKit
import XCTest
@testable import Tinux

final class MarkdownTests: XCTestCase {
    func testBloklar() {
        let m = """
        # Başlık

        Paragraf **kalın** ğüşıöç.

        - bir
        - iki
          devam

        ```python
        print('ı | ş')
        ```

        | a | b |
        |---|:-:|
        | 1 | ç\\|ğ |
        """
        let b = Markdown.coz(m)
        XCTAssertEqual(b.count, 5)
        guard case .baslik(1, _) = b[0] else { return XCTFail("başlık") }
        guard case .paragraf = b[1] else { return XCTFail("paragraf") }
        guard case .liste(let l) = b[2] else { return XCTFail("liste") }
        XCTAssertEqual(l.count, 2)
        XCTAssertEqual(String(l[1].metin.characters), "iki devam")
        guard case .kod(let dil, let k) = b[3] else { return XCTFail("kod") }
        XCTAssertEqual(dil, "python")
        XCTAssertEqual(k, "print('ı | ş')")
        guard case .tablo(let bas, let govde) = b[4] else { return XCTFail("tablo") }
        XCTAssertEqual(bas.count, 2)
        XCTAssertEqual(govde.count, 1)
    }

    func testAnsi() {
        let f = UIFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        let a = Ansi.satir("\u{1b}[31mkırmızı\u{1b}[0m düz\u{1b}]0;başlık\u{07}", font: f, kalin: f, on: .white)
        XCTAssertEqual(a.string, "kırmızı düz")
    }
}
