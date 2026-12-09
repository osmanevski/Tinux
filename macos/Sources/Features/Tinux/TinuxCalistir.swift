// Tinux: Oturumlar/mac v3.1 Calistir.swift'ten taşındı.
import Foundation

struct Cikti {
    let kod: Int32
    let out: Data
    let err: String
    /// Süreç bir sinyalle öldü (kod o zaman sinyal numarasıdır).
    var sinyalle: Bool = false
    var tamam: Bool { kod == 0 && !sinyalle }
}

/// Bir komutu zaman aşımıyla çalıştır; stdout/stderr bellekte kalır, hiçbir yere yazılmaz.
func calistir(_ yol: String, _ args: [String], girdi: Data? = nil, zaman: TimeInterval = 15) async -> Cikti {
    await withCheckedContinuation { (cont: CheckedContinuation<Cikti, Never>) in
        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: yol)
            p.arguments = args
            let o = Pipe(), e = Pipe(), i = Pipe()
            p.standardOutput = o
            p.standardError = e
            p.standardInput = girdi == nil ? FileHandle.nullDevice : i
            do { try p.run() } catch {
                cont.resume(returning: Cikti(kod: -1, out: Data(), err: "\(error)"))
                return
            }
            if let g = girdi {
                DispatchQueue.global().async {
                    try? i.fileHandleForWriting.write(contentsOf: g)
                    try? i.fileHandleForWriting.close()
                }
            }
            let sure = DispatchWorkItem { if p.isRunning { p.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + zaman, execute: sure)
            var hata = Data()
            let g = DispatchGroup()
            g.enter()
            DispatchQueue.global().async { hata = e.fileHandleForReading.readDataToEndOfFile(); g.leave() }
            let cikti = o.fileHandleForReading.readDataToEndOfFile()
            g.wait()
            p.waitUntilExit()
            sure.cancel()
            cont.resume(returning: Cikti(kod: p.terminationStatus, out: cikti,
                                         err: String(decoding: hata, as: UTF8.self)))
        }
    }
}

/// Borunun aktarım durumu (aktarma iş parçacığı yazar, bekçi okur).
private final class BoruSayac: @unchecked Sendable {
    private let kilit = NSLock()
    private var _bayt: Int64 = 0
    private var _son = Date()
    func ekle(_ n: Int) { kilit.lock(); _bayt += Int64(n); _son = Date(); kilit.unlock() }
    var bayt: Int64 { kilit.lock(); defer { kilit.unlock() }; return _bayt }
    var son: Date { kilit.lock(); defer { kilit.unlock() }; return _son }
}

/// `uretici`'nin çıktısı bu süreç üzerinden `tuketici`'nin girdisine aktarılır (bellekte
/// biriktirilmez; büyük dosya yüklemesi için). Aktarılan bayt sayılır: `ilerleme` en çok yarım
/// saniyede bir çağrılır; `durgunluk` saniye boyunca hiç bayt ilerlemezse ikisi de sonlandırılır
/// (`durdu`). Toplam süre sınırı yoktur. Üreticinin `out`'u hep boştur.
func boruCalistir(_ uretici: (yol: String, args: [String]), _ tuketici: (yol: String, args: [String]),
                  durgunluk: TimeInterval, ilerleme: (@Sendable (Int64) -> Void)? = nil) async
    -> (uretici: Cikti, tuketici: Cikti, durdu: Bool, bayt: Int64) {
    await withCheckedContinuation { (cont: CheckedContinuation<(uretici: Cikti, tuketici: Cikti, durdu: Bool, bayt: Int64), Never>) in
        DispatchQueue.global(qos: .utility).async {
            let a = Process(), b = Process()
            a.executableURL = URL(fileURLWithPath: uretici.yol)
            a.arguments = uretici.args
            b.executableURL = URL(fileURLWithPath: tuketici.yol)
            b.arguments = tuketici.args
            let aCikis = Pipe(), bGiris = Pipe(), ae = Pipe(), bo = Pipe(), be = Pipe()
            a.standardInput = FileHandle.nullDevice
            a.standardOutput = aCikis
            a.standardError = ae
            b.standardInput = bGiris
            b.standardOutput = bo
            b.standardError = be
            do { try b.run() } catch {
                cont.resume(returning: (Cikti(kod: -1, out: Data(), err: ""), Cikti(kod: -1, out: Data(), err: "\(error)"), false, 0))
                return
            }
            do { try a.run() } catch {
                try? bGiris.fileHandleForWriting.close()
                b.waitUntilExit()
                cont.resume(returning: (Cikti(kod: -1, out: Data(), err: "\(error)"), Cikti(kod: b.terminationStatus, out: Data(), err: ""), false, 0))
                return
            }
            // Çocuklara verilen uçların ebeveyndeki kopyaları kapanır (yoksa EOF gelmez).
            try? aCikis.fileHandleForWriting.close()
            try? bGiris.fileHandleForReading.close()
            let sayac = BoruSayac()
            let okuFd = aCikis.fileHandleForReading.fileDescriptor
            let yazFd = bGiris.fileHandleForWriting.fileDescriptor
            _ = fcntl(yazFd, F_SETNOSIGPIPE, 1)
            let aktarim = DispatchGroup()
            aktarim.enter()
            DispatchQueue.global(qos: .utility).async {
                let boy = 256 * 1024
                let tampon = UnsafeMutableRawPointer.allocate(byteCount: boy, alignment: 16)
                defer { tampon.deallocate(); aktarim.leave() }
                var sonBildirim = Date.distantPast
                okuma: while true {
                    let n = read(okuFd, tampon, boy)
                    if n < 0 && errno == EINTR { continue }
                    if n <= 0 { break }
                    var yazilan = 0
                    while yazilan < n {
                        let w = write(yazFd, tampon + yazilan, n - yazilan)
                        if w < 0 && errno == EINTR { continue }
                        if w <= 0 { break okuma }   // tüketici kapandı
                        yazilan += w
                        sayac.ekle(w)
                    }
                    if let ilerleme, Date().timeIntervalSince(sonBildirim) > 0.5 {
                        sonBildirim = Date()
                        ilerleme(sayac.bayt)
                    }
                }
                // Okuma ucu kapanınca üretici (yazamayıp) çıkar; yazma ucu kapanınca tüketici EOF görür.
                try? aCikis.fileHandleForReading.close()
                try? bGiris.fileHandleForWriting.close()
            }
            var durdu = false
            let kilit = NSLock()
            let bekci = DispatchSource.makeTimerSource(queue: .global())
            bekci.schedule(deadline: .now() + 2, repeating: 2)
            bekci.setEventHandler {
                guard Date().timeIntervalSince(sayac.son) > durgunluk else { return }
                kilit.lock(); durdu = true; kilit.unlock()
                if a.isRunning { a.terminate() }
                if b.isRunning { b.terminate() }
            }
            bekci.resume()
            var aHata = Data(), bHata = Data()
            let g = DispatchGroup()
            g.enter()
            DispatchQueue.global().async { aHata = ae.fileHandleForReading.readDataToEndOfFile(); g.leave() }
            g.enter()
            DispatchQueue.global().async { bHata = be.fileHandleForReading.readDataToEndOfFile(); g.leave() }
            let cikti = bo.fileHandleForReading.readDataToEndOfFile()
            g.wait()
            a.waitUntilExit()
            b.waitUntilExit()
            aktarim.wait()
            bekci.cancel()
            kilit.lock(); let d = durdu; kilit.unlock()
            cont.resume(returning: (Cikti(kod: a.terminationStatus, out: Data(), err: String(decoding: aHata, as: UTF8.self),
                                          sinyalle: a.terminationReason == .uncaughtSignal),
                                    Cikti(kod: b.terminationStatus, out: cikti, err: String(decoding: bHata, as: UTF8.self),
                                          sinyalle: b.terminationReason == .uncaughtSignal),
                                    d, sayac.bayt))
        }
    }
}
