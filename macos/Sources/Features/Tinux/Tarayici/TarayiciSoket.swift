// Tinux tarayıcısı: yerel Unix soketi (ağda dinleyen hiçbir şey yok).
//
// Klasör 0700, soket 0600; bağlanan sürecin kullanıcı kimliği (getpeereid) bu kullanıcı değilse
// bağlantı kapanır. Protokol: bağlantı başına tek istek. İstemci tek satır JSON yazar, Tinux tek
// satır JSON yanıtlar ve kapatır. Ayrıntı: TINUX.md, "Tarayıcı".
import Darwin
import Foundation

enum TarayiciSoketHatasi: Error, CustomStringConvertible {
    case sistem(String, Int32)
    var description: String {
        switch self { case .sistem(let s, let e): return "\(s): \(String(cString: strerror(e)))" }
    }
}

/// Klasörü 0700 olarak hazırla (varsa da izni düzelt).
func tarayiciKlasorHazirla(_ yol: String) throws {
    try FileManager.default.createDirectory(atPath: yol, withIntermediateDirectories: true,
                                            attributes: [.posixPermissions: 0o700])
    chmod(yol, 0o700)
    // Üst klasör (~/.tinux) da yalnız kullanıcıya.
    chmod((yol as NSString).deletingLastPathComponent, 0o700)
}

/// sockaddr_un doldur; yol 103 baytı geçerse hata.
func tarayiciAdres(_ yol: String) throws -> sockaddr_un {
    var a = sockaddr_un()
    a.sun_family = sa_family_t(AF_UNIX)
    let b = Array(yol.utf8CString)
    guard b.count <= MemoryLayout.size(ofValue: a.sun_path) else { throw TarayiciSoketHatasi.sistem("socket path too long", ENAMETOOLONG) }
    withUnsafeMutableBytes(of: &a.sun_path) { p in
        b.withUnsafeBytes { p.copyMemory(from: $0) }
    }
    a.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
    return a
}

final class TarayiciDinleyici: @unchecked Sendable {
    let yol: String
    let kaynak: TarayiciKaynak
    let baslangic = Date()
    private var fd: Int32 = -1

    init(yol: String, kaynak: TarayiciKaynak) throws {
        self.yol = yol
        self.kaynak = kaynak
        try tarayiciKlasorHazirla((yol as NSString).deletingLastPathComponent)
        unlink(yol)
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        guard s >= 0 else { throw TarayiciSoketHatasi.sistem("socket", errno) }
        var a = try tarayiciAdres(yol)
        let r = withUnsafePointer(to: &a) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            bind(s, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
        guard r == 0 else { let e = errno; close(s); throw TarayiciSoketHatasi.sistem("bind \(yol)", e) }
        chmod(yol, 0o600)
        guard listen(s, 16) == 0 else { let e = errno; close(s); unlink(yol); throw TarayiciSoketHatasi.sistem("listen", e) }
        fd = s
        let t = Thread { [weak self] in self?.dongu(s) }
        t.name = "tinux-tarayici-soket"
        t.start()
    }

    func kapat() {
        let s = fd
        fd = -1
        if s >= 0 { shutdown(s, SHUT_RDWR); close(s) }
        unlink(yol)
    }

    private func dongu(_ s: Int32) {
        while true {
            let c = accept(s, nil, nil)
            if c < 0 {
                if errno == EINTR { continue }
                return
            }
            var uid: uid_t = 0, gid: gid_t = 0
            guard getpeereid(c, &uid, &gid) == 0, uid == getuid() else { close(c); continue }
            var bir: Int32 = 1
            setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &bir, socklen_t(MemoryLayout<Int32>.size))
            let k = kaynak
            DispatchQueue.global(qos: .userInitiated).async { Self.isle(c, k) }
        }
    }

    /// Çerez eşitleme bağlantısı (yalnız başsız yedekte kurulur): ilk satırı `{"cmd":"esitle"}` olan
    /// bağlantı kapanmaz, fd ve ilk satırdan sonra okunmuş baytlar buna devredilir.
    nonisolated(unsafe) static var esitleIsleyici: (@Sendable (Int32, Data) -> Void)?

    private static func isle(_ c: Int32, _ kaynak: TarayiciKaynak) {
        guard let (veri, artan) = satirOku(c),
              let istek = (try? JSONSerialization.jsonObject(with: veri)) as? [String: Any] else {
            yaz(c, ["ok": false, "error": String(localized: "invalid request")])
            close(c)
            return
        }
        if istek["cmd"] as? String == "esitle" {
            // Eşitleme protokolü komut yüzeyinde değildir: yalnız bu ikilinin kendi aktarıcısı
            // (`--tinux-esitle`, Tinux penceresinin ssh'si başlatır) konuşabilir.
            guard let h = esitleIsleyici, akranAyniIkili(c) else {
                yaz(c, ["ok": false, "error": String(localized: "unknown command: esitle")])
                close(c)
                return
            }
            var tv = timeval(tv_sec: 0, tv_usec: 0)
            setsockopt(c, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
            h(c, artan)
            return
        }
        let kutu = TarayiciIstekKutusu(istek)
        Task { @MainActor in
            let cevap = await TarayiciKomut.isle(kutu.istek, kaynak)
            let k2 = TarayiciIstekKutusu(cevap)
            DispatchQueue.global(qos: .userInitiated).async {
                yaz(c, k2.istek)
                close(c)
            }
        }
    }

    /// Yeni satıra kadar oku (en çok 8 MB; 30 sn). İkincisi: satırdan sonra gelmiş baytlar.
    private static func satirOku(_ c: Int32) -> (Data, Data)? {
        var tv = timeval(tv_sec: 30, tv_usec: 0)
        setsockopt(c, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        var d = Data()
        var b = [UInt8](repeating: 0, count: 65536)
        while d.count < 8 << 20 {
            let n = recv(c, &b, b.count, 0)
            if n <= 0 { break }
            if let i = b[0..<n].firstIndex(of: 0x0a) {
                d.append(contentsOf: b[0..<i])
                return (d, Data(b[(i + 1)..<n]))
            }
            d.append(contentsOf: b[0..<n])
        }
        return d.isEmpty ? nil : (d, Data())
    }

    /// Bağlanan süreç bu ikilinin kendisi mi (LOCAL_PEERPID + proc_pidpath).
    static func akranAyniIkili(_ c: Int32) -> Bool {
        var pid: pid_t = 0
        var n = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(c, SOL_LOCAL, LOCAL_PEERPID, &pid, &n) == 0, pid > 0 else { return false }
        var b = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &b, UInt32(b.count)) > 0 else { return false }
        let akran = URL(fileURLWithPath: String(cString: b)).resolvingSymlinksInPath().path
        guard let ben = Bundle.main.executableURL?.resolvingSymlinksInPath().path else { return false }
        return akran == ben
    }

    private static func yaz(_ c: Int32, _ o: [String: Any]) {
        guard var d = try? JSONSerialization.data(withJSONObject: o, options: []) else { return }
        d.append(0x0a)
        d.withUnsafeBytes { p in
            var off = 0
            while off < p.count {
                let n = send(c, p.baseAddress! + off, p.count - off, 0)
                if n <= 0 { break }
                off += n
            }
        }
    }

    /// Ölmüş Tinux süreçlerinden kalan yerel ve köprü soketleri (adında pid var).
    static func bayatlariTemizle() {
        for klasor in [TarayiciAd.soketKlasoru, TarayiciAd.kopruKlasoru] {
            for ad in (try? FileManager.default.contentsOfDirectory(atPath: klasor)) ?? [] where ad.hasSuffix(".sock") {
                // yerel-<makine>-<pid>.sock ve <makine>-<pid>.sock; uzak-… dosyaları sshd'nindir.
                if ad.hasPrefix("uzak-") { continue }
                let parca = ad.dropLast(5).split(separator: "-")
                guard let pid = parca.last.flatMap({ Int32($0) }) else { continue }
                if kill(pid, 0) != 0 && errno == ESRCH { unlink(klasor + "/" + ad) }
            }
        }
    }
}

/// JSON sözlüğünü iş parçacıkları arasında taşımak için (içerik yalnız JSON türleri).
final class TarayiciIstekKutusu: @unchecked Sendable {
    let istek: [String: Any]
    init(_ i: [String: Any]) { istek = i }
}
