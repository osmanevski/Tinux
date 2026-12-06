// Tinux: Settings → Phones. Pair the iPhone app with machines through a QR code, list and remove
// paired phones. Protocol: tinux/docs/pairing.md.
//
// Security: the QR holds addresses, ssh user/port and host key fingerprints, nothing secret. The
// phone's private key never leaves the phone; its public key comes back as a small `.tinuxkey`
// file (AirDrop) or pasted text, and is added to authorized_keys only after the user confirms here,
// as a `restrict,pty` line. No service or port is opened anywhere.
import AppKit
import CoreImage.CIFilterBuiltins
import CryptoKit
import SwiftUI

/// One machine in a pairing QR.
struct EslestirmeMakinesi: Codable, Hashable {
    var id: String
    var n: String
    var u: String
    var p: Int
    var a: [String]
    var k: [String]
    var c: String?
}

struct EslestirmeQR: Codable {
    var v = 1
    var s: String
    var from: String
    var m: [EslestirmeMakinesi]

    var url: String {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let d = (try? e.encode(self)) ?? Data()
        let b = d.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        return "tinux://pair?d=" + b
    }
}

/// The phone's answer (`.tinuxkey`).
struct TelefonAnahtarDosyasi: Codable {
    var v: Int?
    var type: String?
    var s: String?
    var name: String?
    var key: String
    var machines: [String]?
}

@MainActor
final class TelefonEslestirme: ObservableObject {
    static let ortak = TelefonEslestirme()
    static let degistiBildirimi = Notification.Name("tinux.telefonlarDegisti")

    /// Open pairing sheet: session id and chosen machines.
    @Published var oturum: String?
    @Published var secilenler: [String] = []
    @Published var qr: EslestirmeQR?
    @Published var hazirlaniyor = false
    @Published var hatalar: [String] = []

    /// Crockford base32, 8 characters.
    static func yeniOturum() -> String {
        let abc = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
        var b = [UInt8](repeating: 0, count: 8)
        _ = SecRandomCopyBytes(kSecRandomDefault, b.count, &b)
        return String(b.map { abc[Int($0) % 32] })
    }

    func makine(_ id: String) -> Makine? { Durum.ortak.makineler.first { $0.ad.rawValue == id } }

    /// Build the QR for the chosen machines: `tinux phone info` on each (local or over ssh).
    func qrHazirla(_ ids: [String]) {
        secilenler = ids
        hazirlaniyor = true
        hatalar = []
        qr = nil
        let s = Self.yeniOturum()
        oturum = s
        if TinuxDemo.etkin {
            hazirlaniyor = false
            qr = EslestirmeQR(s: s, from: TinuxAyar.ortak.buMacAdi, m: ids.compactMap { id in
                makine(id).map { TinuxDemo.eslestirmeMakinesi(id, $0.ad.gorunenAd, $0.ad.renkMetni) }
            })
            return
        }
        Task {
            var liste: [EslestirmeMakinesi] = []
            for id in ids {
                guard let m = makine(id) else { continue }
                let c = await TinuxCLI.makinede(m, ["phone", "info", "--json"])
                guard c.tamam, let j = TinuxCLI.json(c) else {
                    hatalar.append("\(m.ad.gorunenAd): " + (m.yerel ? c.err : Makine.sshHataAciklamasi(c.err, hedef: m.adaylar.first ?? id)))
                    continue
                }
                var adresler = j["addresses"] as? [String] ?? []
                var port = 22
                var kullanici = j["user"] as? String ?? NSUserName()
                if !m.yerel {
                    // Where this Mac reaches it (ssh config HostName/Port) is a good candidate too.
                    let h = await m.sshHedefi()
                    let g = await calistir("/usr/bin/ssh", m.kullaniciSecenekleri + ["-G", h], zaman: 4)
                    for satir in String(decoding: g.out, as: UTF8.self).split(separator: "\n") {
                        let p = satir.split(separator: " ", maxSplits: 1).map(String.init)
                        guard p.count == 2 else { continue }
                        if p[0] == "hostname", !adresler.contains(p[1]) { adresler.insert(p[1], at: 0) }
                        if p[0] == "port", let n = Int(p[1]) { port = n }
                        if p[0] == "user", kullanici.isEmpty { kullanici = p[1] }
                    }
                }
                let izler = (j["hostKeys"] as? [[String: Any]] ?? []).compactMap { $0["fingerprint"] as? String }
                if izler.isEmpty {
                    hatalar.append(String(localized: "\(m.ad.gorunenAd): no readable ssh host key (is Remote Login on?)"))
                    continue
                }
                liste.append(EslestirmeMakinesi(id: id, n: m.ad.gorunenAd, u: kullanici, p: port, a: adresler, k: izler,
                                                c: m.ad.renkMetni))
            }
            hazirlaniyor = false
            guard oturum == s else { return }
            if !liste.isEmpty { qr = EslestirmeQR(s: s, from: TinuxAyar.ortak.buMacAdi, m: liste) }
        }
    }

    func kapat() {
        oturum = nil
        qr = nil
    }

    // MARK: receiving the phone's key

    /// AppDelegate hook: a `.tinuxkey` file was opened (AirDrop, Finder). true = handled.
    static func dosyaAc(_ yol: String) -> Bool {
        guard (yol as NSString).pathExtension.lowercased() == "tinuxkey" else { return false }
        guard let d = FileManager.default.contents(atPath: yol), d.count < 64 * 1024 else {
            bilgiVer(String(localized: "Could not read the key file"), yol)
            return true
        }
        ortak.anahtarGeldi(d)
        return true
    }

    /// Key file JSON or a bare `ssh-ed25519 …` line (paste field).
    func anahtarGeldi(_ d: Data) {
        let metin = String(decoding: d, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        var dosya: TelefonAnahtarDosyasi
        if let j = try? JSONDecoder().decode(TelefonAnahtarDosyasi.self, from: Data(metin.utf8)) {
            guard j.type == nil || j.type == "tinux-phone-key" else {
                return bilgiVer(String(localized: "Not a Tinux phone key"), "")
            }
            dosya = j
        } else if metin.hasPrefix("ssh-") || metin.hasPrefix("ecdsa-") || metin.hasPrefix("sk-") {
            dosya = TelefonAnahtarDosyasi(key: metin)
        } else {
            return bilgiVer(String(localized: "Not a Tinux phone key"),
                            String(localized: "Expected the key file from the Tinux iPhone app or a line starting with ssh-ed25519."))
        }
        guard let iz = Self.parmakIzi(dosya.key) else {
            return bilgiVer(String(localized: "The key is damaged"), String(localized: "Copy or send it from the phone again."))
        }
        let bilinen = Set(Durum.ortak.makineler.map(\.ad.rawValue))
        let eslesti = dosya.s != nil && dosya.s == oturum
        // Machines: the open sheet's choice when the session matches; else the file's list, limited
        // to known machines, after a stronger warning.
        var ids = eslesti ? secilenler : (dosya.machines ?? []).filter { bilinen.contains($0) }
        if ids.isEmpty { ids = secilenler.isEmpty ? [Durum.ortak.yerel.rawValue] : secilenler }
        let adlar = ids.compactMap { makine($0)?.ad.gorunenAd }
        let telefon = dosya.name ?? String(localized: "phone")
        let a = NSAlert()
        a.alertStyle = eslesti ? .informational : .warning
        a.messageText = String(localized: "Pair “\(telefon)”?")
        var bilgi = String(localized: "Key fingerprint (compare with the phone):\n\(iz)\n\nAdds one line (restrict,pty: terminal only, no forwarding) to ~/.ssh/authorized_keys on: \(adlar.joined(separator: ", ")).")
        if !eslesti {
            bilgi += "\n\n" + String(localized: "This key does not come from the pairing code shown in Settings right now. Only continue if you just sent it from your own phone.")
        }
        a.informativeText = bilgi
        a.addButton(withTitle: String(localized: "Pair"))
        a.addButton(withTitle: String(localized: "Cancel"))
        if TinuxDeneme.otomatikOnay {
            print("DENE eşleştirme onayı: \(a.messageText) | \(a.informativeText)")
        } else {
            NSApp.activate(ignoringOtherApps: true)
            guard a.runModal() == .alertFirstButtonReturn else { return }
        }
        Task { await ekle(dosya.key, ad: telefon, ids) }
    }

    func ekle(_ anahtar: String, ad: String, _ ids: [String]) async {
        var sonuc: [String] = []
        var basarili = 0
        for id in ids {
            guard let m = makine(id) else { continue }
            let c = await TinuxCLI.makinede(m, ["phone", "add", anahtar, "--name", ad, "--json"])
            let j = TinuxCLI.json(c)
            if c.tamam, j?["ok"] as? Bool == true {
                basarili += 1
                sonuc.append("✓ \(m.ad.gorunenAd)" + ((j?["already"] as? Bool == true) ? " " + String(localized: "(already paired)") : ""))
            } else {
                let h = (j?["error"] as? String) ?? (m.yerel ? c.err : Makine.sshHataAciklamasi(c.err, hedef: m.adaylar.first ?? id))
                sonuc.append("✗ \(m.ad.gorunenAd): \(h)")
            }
        }
        NotificationCenter.default.post(name: Self.degistiBildirimi, object: nil)
        if basarili > 0 { kapat() }
        bilgiVer(basarili > 0 ? String(localized: "Phone paired") : String(localized: "Pairing failed"),
                 sonuc.joined(separator: "\n") + (basarili > 0 ? "\n\n" + String(localized: "On the phone, tap Connect.") : ""))
    }

    /// OpenSSH SHA256 fingerprint of a public key line.
    static func parmakIzi(_ satir: String) -> String? {
        let p = satir.split(separator: " ")
        guard p.count >= 2, let ham = Data(base64Encoded: String(p[1])), ham.count > 8 else { return nil }
        return "SHA256:" + Data(SHA256.hash(data: ham)).base64EncodedString().replacingOccurrences(of: "=", with: "")
    }
}

/// QR image (CoreImage).
func qrGorseli(_ metin: String, boyut: CGFloat = 260) -> NSImage? {
    let f = CIFilter.qrCodeGenerator()
    f.message = Data(metin.utf8)
    f.correctionLevel = "M"
    guard let ci = f.outputImage else { return nil }
    let o = boyut / ci.extent.width
    let r = NSCIImageRep(ciImage: ci.transformed(by: CGAffineTransform(scaleX: o, y: o)))
    let im = NSImage(size: r.size)
    im.addRepresentation(r)
    return im
}

// MARK: - pane

struct PhoneSatiri: Identifiable, Hashable {
    let makine: String
    let makineAdi: String
    let n: Int
    let ad: String
    let tarih: String
    let iz: String
    var id: String { makine + "|" + iz }
}

struct TelefonAyarlari: View {
    @ObservedObject var e = TelefonEslestirme.ortak
    @ObservedObject var durum = Durum.ortak
    @State private var secim: Set<String> = []
    @State private var telefonlar: [PhoneSatiri] = []
    @State private var listeHatalari: [String] = []
    @State private var yukleniyor = false
    @State private var yapistir = ""

    var body: some View {
        Form {
            Section {
                if e.qr == nil && !e.hazirlaniyor {
                    ForEach(durum.makineler, id: \.ad.rawValue) { m in
                        Toggle(isOn: Binding(get: { secim.contains(m.ad.rawValue) },
                                             set: { v in if v { secim.insert(m.ad.rawValue) } else { secim.remove(m.ad.rawValue) } })) {
                            Text(m.ad.gorunenAd + (m.yerel ? " " + String(localized: "(this Mac)") : ""))
                        }
                    }
                    Button("Show pairing code") { e.qrHazirla(durum.makineler.map(\.ad.rawValue).filter { secim.contains($0) }) }
                        .disabled(secim.isEmpty)
                } else if e.hazirlaniyor {
                    HStack { ProgressView().controlSize(.small); Text("Asking the machines for their addresses and host keys…") }
                } else if let q = e.qr {
                    HStack(alignment: .top, spacing: 16) {
                        if let im = qrGorseli(q.url) {
                            Image(nsImage: im).interpolation(.none).resizable().frame(width: 220, height: 220)
                                .background(Color.white).cornerRadius(6)
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            Text("1. On the iPhone, open Tinux and tap Scan (or point the Camera at the code).")
                            Text("2. On the phone, tap “Send key to Mac” and choose this Mac in AirDrop.")
                            Text("3. Confirm here. Then tap Connect on the phone.")
                            Text("Code \(q.s) · \(q.m.map(\.n).joined(separator: ", "))").font(.caption).foregroundStyle(.secondary)
                            Button("Done") { e.kapat() }
                        }
                    }
                    HStack {
                        TextField("…or paste the phone's key (ssh-ed25519 …)", text: $yapistir)
                        Button("Add") {
                            e.anahtarGeldi(Data(yapistir.utf8))
                            yapistir = ""
                        }
                        .disabled(yapistir.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                ForEach(e.hatalar, id: \.self) { h in Text(h).foregroundStyle(.red).font(.callout) }
            } header: {
                Text("Pair a phone")
            } footer: {
                Text("The code contains this machine's addresses, ssh user and host key fingerprints, nothing secret. The phone keeps its private key; only its public key comes back, and it is added to ~/.ssh/authorized_keys on the chosen machines after you confirm. The phone needs a network path to the machines (same Wi-Fi, or Tailscale).")
            }
            Section {
                if yukleniyor { HStack { ProgressView().controlSize(.small); Text("Loading…") } }
                if telefonlar.isEmpty && !yukleniyor {
                    Text("No paired phones").foregroundStyle(.secondary)
                }
                ForEach(telefonlar) { t in
                    HStack {
                        Image(systemName: "iphone")
                        VStack(alignment: .leading) {
                            Text("\(t.ad) · \(t.makineAdi)")
                            Text("\(t.tarih)  \(t.iz)").font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                        Spacer()
                        Button("Remove…") { sil(t) }
                    }
                }
                ForEach(listeHatalari, id: \.self) { h in Text(h).foregroundStyle(.secondary).font(.callout) }
                Button("Refresh") { yukle() }
            } header: {
                Text("Paired phones")
            } footer: {
                Text("From each machine's ~/.ssh/authorized_keys (lines marked tinux-telefon). Same as `tinux phone list` on that machine.")
            }
        }
        .formStyle(.grouped)
        .onAppear {
            if secim.isEmpty { secim = Set(durum.makineler.map(\.ad.rawValue)) }
            yukle()
        }
        .onReceive(NotificationCenter.default.publisher(for: TelefonEslestirme.degistiBildirimi)) { _ in yukle() }
    }

    private func yukle() {
        yukleniyor = true
        Task {
            var l: [PhoneSatiri] = [], h: [String] = []
            for m in durum.makineler {
                let c = await TinuxCLI.makinede(m, ["phone", "list", "--json"], zaman: 15)
                guard c.tamam, let j = TinuxCLI.json(c), let p = j["phones"] as? [[String: Any]] else {
                    h.append(String(localized: "\(m.ad.gorunenAd): could not list (\(m.yerel ? c.err : Makine.sshHataAciklamasi(c.err, hedef: m.adaylar.first ?? "")))"))
                    continue
                }
                for x in p {
                    l.append(PhoneSatiri(makine: m.ad.rawValue, makineAdi: m.ad.gorunenAd, n: x["n"] as? Int ?? 0,
                                         ad: x["name"] as? String ?? "?", tarih: x["date"] as? String ?? "",
                                         iz: x["fingerprint"] as? String ?? ""))
                }
            }
            telefonlar = l
            listeHatalari = h
            yukleniyor = false
        }
    }

    private func sil(_ t: PhoneSatiri) {
        guard onayla(String(localized: "Remove “\(t.ad)” from \(t.makineAdi)?"),
                     String(localized: "Deletes its line from ~/.ssh/authorized_keys on \(t.makineAdi). The phone can no longer connect there."),
                     dugme: String(localized: "Remove"), tehlikeli: true),
              let m = TelefonEslestirme.ortak.makine(t.makine) else { return }
        Task {
            let c = await TinuxCLI.makinede(m, ["phone", "remove", t.iz, "--json"])
            if !(c.tamam && TinuxCLI.json(c)?["ok"] as? Bool == true) {
                bilgiVer(String(localized: "Could not remove"), (TinuxCLI.json(c)?["error"] as? String) ?? c.err)
            }
            yukle()
        }
    }
}
