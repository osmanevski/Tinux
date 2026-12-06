// Tinux: Oturumlar/mac v3.1 Calistir.swift'ten taşındı.
import Foundation

struct Cikti {
    let kod: Int32
    let out: Data
    let err: String
    var tamam: Bool { kod == 0 }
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
