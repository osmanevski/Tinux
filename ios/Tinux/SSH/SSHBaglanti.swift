// Tinux iOS: tek ssh bağlantısı (swift-nio-ssh, Apache-2.0). Liste için exec kanalları, terminal
// ve alt ajan izleyici için PTY kanalları aynı TCP bağlantısının üstünde açılır. Sunucu yok, port
// yok: makinenin kendi sshd'si.
//
// Kimlik: cihazda üretilen Ed25519 anahtarı (bkz. Anahtar.swift). Sunucu anahtarı eşleştirme QR'ındaki
// parmak izlerinden biriyse kabul edilir ve sabitlenir; sonra yalnız sabit anahtar ya da QR'daki
// parmak izleri geçer (Makine.anahtarKarari).
import CryptoKit
import Foundation
import NIOCore
import NIOPosix
import NIOSSH

enum SSHHata: LocalizedError {
    /// Sunucu, sunulan anahtarı açıkça geri çevirdi (anahtar teklifinden sonra yeni yöntem istedi).
    /// İz: istemcinin gerçekten imzalayıp sunduğu anahtarın parmak izi.
    case kimlikReddedildi(iz: String)
    /// Sunucu açık anahtarla girişe hiç izin vermiyor.
    case anahtarYontemiYok
    /// Bağlantı el sıkışma ya da kimlik doğrulama sırasında koptu (ret değil).
    case elSikismaKoptu(String)
    case sunucuAnahtariBilinmiyor(NIOSSHPublicKey)
    case sunucuAnahtariDegisti(NIOSSHPublicKey)
    case zamanAsimi
    case kanalAcilamadi
    case kapandi

    var errorDescription: String? {
        switch self {
        case .kimlikReddedildi(let iz):
            return String(localized: "The machine did not accept this phone's key (\(iz)). Send the key to your Mac to finish pairing.")
        case .anahtarYontemiYok:
            return String(localized: "The machine does not allow key login over ssh.")
        case .elSikismaKoptu(let m):
            return String(localized: "The connection dropped during the ssh handshake: \(m)")
        case .sunucuAnahtariBilinmiyor:
            return String(localized: "The machine's host key has not been confirmed yet.")
        case .sunucuAnahtariDegisti:
            return String(localized: "The machine's host key does not match the pairing; not connected. If the machine was reinstalled, remove it in Settings and pair again.")
        case .zamanAsimi: return String(localized: "Timed out")
        case .kanalAcilamadi: return String(localized: "Could not open a channel")
        case .kapandi: return String(localized: "Connection closed")
        }
    }
}

/// Bir exec'in sonucu.
struct Cikti {
    var kod: Int = -1
    var out = Data()
    var err = Data()
    var zamanAsimi = false
    var tamam: Bool { kod == 0 && !zamanAsimi }
    var hataMetni: String {
        let e = String(decoding: err, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if zamanAsimi { return String(localized: "timed out") }
        return e.isEmpty ? String(localized: "exit \(kod)") : String(e.split(separator: "\n").last ?? "")
    }
}

/// Tanı günlüğü için bağlantının kimliği ve kapanışı kimin başlattığı.
final class BaglantiEtiketi: @unchecked Sendable {
    let makine: String
    let yol: String
    private let kilit = NSLock()
    private var _kapatan: String?
    init(makine: String, yol: String) { self.makine = makine; self.yol = yol }
    /// İlk kapatma nedeni kalır.
    var kapatan: String? {
        get { kilit.withLock { _kapatan } }
        set { kilit.withLock { if _kapatan == nil { _kapatan = newValue } } }
    }
    func yaz(_ olay: String) { Tani.yaz(makine, yol, olay) }
    private var execler = 0
    /// Başarılı komutlar yalnız bağlantının ilk birkaçında yazılır (yoklama günlüğü doldurmasın).
    func basariYazilsinMi() -> Bool { kilit.withLock { execler += 1; return execler <= 4 } }
}

final class SSHBaglanti: @unchecked Sendable {
    let kanal: Channel
    /// İlk bağlantıda QR'daki parmak iziyle eşleşen sunucu anahtarı: makine kaydına sabitlenecek.
    let sabitlenecek: String?
    let etiket: BaglantiEtiketi
    private init(_ k: Channel, sabitlenecek: String?, etiket: BaglantiEtiketi) {
        kanal = k; self.sabitlenecek = sabitlenecek; self.etiket = etiket
    }

    var acik: Bool { kanal.isActive }

    /// Bağlantının gideceği yer: ad/adres + port (yerel ağ, sistem Tailscale'i) ya da hazır bağlı
    /// bir soket tanımlayıcısı (gömülü tailnet'in `tailscale_dial`ı; bkz. Tailnet.swift).
    enum Hedef {
        case tcp(String, Int, zaman: TimeInterval)
        case soket(Int32)
    }

    /// Bağlan ve kimliği doğrula. Sunucu anahtarı `makine.anahtarKarari` ile denetlenir.
    static func kur(_ hedef: Hedef, makine: Makine, anahtar: Curve25519.Signing.PrivateKey,
                    yol: String = "-") async throws -> SSHBaglanti {
        let et = BaglantiEtiketi(makine: makine.id, yol: yol)
        let kullanici = makine.kullanici
        let sunucu = SunucuDogrulayici(makine: makine, etiket: et)
        let kimlik = AnahtarDogrulayici(kullanici: kullanici, anahtar: NIOSSHPrivateKey(ed25519Key: anahtar), etiket: et)
        let basla = Date()
        var bootstrap = ClientBootstrap(group: MultiThreadedEventLoopGroup.singleton)
            .channelInitializer { ch in
                ch.eventLoop.makeCompletedFuture {
                    let ssh = NIOSSHHandler(
                        role: .client(.init(userAuthDelegate: kimlik, serverAuthDelegate: sunucu)),
                        allocator: ch.allocator, inboundChildChannelInitializer: nil)
                    try ch.pipeline.syncOperations.addHandlers([ssh, BaglantiIzleyici(ch.eventLoop, etiket: et)])
                }
            }
        let ch: Channel
        do {
            switch hedef {
            case .tcp(let adres, let port, let zaman):
                et.yaz("tcp: \(adres) port \(port) (süre \(zaman) sn)")
                bootstrap = bootstrap
                    .connectTimeout(.milliseconds(Int64(zaman * 1000)))
                    .channelOption(ChannelOptions.socketOption(.so_keepalive), value: 1)
                    .channelOption(ChannelOptions.socketOption(.tcp_nodelay), value: 1)
                ch = try await bootstrap.connect(host: adres, port: port).get()
            case .soket(let fd):
                et.yaz("soket çifti fd \(fd)")
                // Soket çifti ucu (AF_UNIX): TCP seçenekleri uygulanmaz; NIO tanımlayıcının sahibi olur.
                ch = try await bootstrap.withConnectedSocket(fd).get()
            }
        } catch {
            et.yaz("tcp hata (\(Self.ms(basla))): \(Tani.hata(error))")
            throw error
        }
        et.yaz("tcp bağlandı (\(Self.ms(basla))) uzak=\(ch.remoteAddress.map { "\($0)" } ?? "?") yerel=\(ch.localAddress.map { "\($0)" } ?? "?")")
        let izleyici = try await ch.pipeline.handler(type: BaglantiIzleyici.self).get()
        let zaman = ch.eventLoop.scheduleTask(in: .seconds(12)) {
            et.kapatan = "istemci: kimlik doğrulama 12 sn'de bitmedi"
            izleyici.dogrulandi.fail(SSHHata.zamanAsimi)
            ch.close(promise: nil)
        }
        do {
            try await izleyici.dogrulandi.futureResult.get()
            zaman.cancel()
            et.yaz("kimlik doğrulandı (\(Self.ms(basla)))")
        } catch {
            zaman.cancel()
            et.kapatan = "istemci: kurulum hatası"
            et.yaz("kurulum hatası (\(Self.ms(basla))): \(Tani.hata(error)) sunucuAnahtarı=\(sunucu.hata.map { "\($0)" } ?? "-") ret=\(kimlik.ret.map { "\($0)" } ?? "-")")
            ch.close(promise: nil)
            // Sunucu anahtarı hatası öncelikli: NIOSSH onu genel bir hataya sarabiliyor.
            if let h = sunucu.hata { throw h }
            // Ret yalnız sunucu anahtarı açıkça geri çevirdiyse; başka her hata (kopma, zaman aşımı,
            // protokol) "ret" sayılmaz: tek yoldaki kopma bütün yarışı "anahtar reddedildi" diye bitiriyordu.
            if let r = kimlik.ret { throw r }
            if error is SSHHata { throw error }
            throw SSHHata.elSikismaKoptu(Baglanti.okunur(error))
        }
        return SSHBaglanti(ch, sabitlenecek: sunucu.sabitlenecek, etiket: et)
    }

    static func ms(_ d: Date) -> String { "\(Int(Date().timeIntervalSince(d) * 1000)) ms" }

    /// Bağlantıyı kapat; neden tanı günlüğüne yazılır (kapanışı kimin başlattığı).
    func kapat(_ neden: String = "istemci") {
        etiket.kapatan = neden
        kanal.close(promise: nil)
    }

    // MARK: kanallar

    private func kanalAc(_ isleyici: KanalIsleyici) async throws -> Channel {
        let p = kanal.eventLoop.makePromise(of: Channel.self)
        let ana = kanal
        ana.eventLoop.execute {
            ana.pipeline.handler(type: NIOSSHHandler.self).whenComplete { r in
                switch r {
                case .success(let h):
                    h.createChannel(p, channelType: .session) { cocuk, tur in
                        guard tur == .session else { return cocuk.eventLoop.makeFailedFuture(SSHHata.kanalAcilamadi) }
                        return cocuk.eventLoop.makeCompletedFuture {
                            try cocuk.pipeline.syncOperations.addHandler(isleyici)
                        }
                    }
                case .failure(let e): p.fail(e)
                }
            }
        }
        let zaman = ana.eventLoop.scheduleTask(in: .seconds(10)) { p.fail(SSHHata.zamanAsimi) }
        defer { zaman.cancel() }
        return try await p.futureResult.get()
    }

    /// Komutu çalıştır (uçbirimsiz). `girdi` verilirse stdin'e yazılır ve kapatılır.
    func calistir(_ komut: String, girdi: Data? = nil, zaman: TimeInterval = 15) async throws -> Cikti {
        let kutu = CiktiKutusu()
        let isleyici = KanalIsleyici(komut: komut, pty: nil, girdi: girdi,
                                     veri: { d, hata in hata ? kutu.c.err.append(d) : kutu.c.out.append(d) },
                                     cikis: { kutu.c.kod = $0 })
        let basla = Date()
        let et = Tani.etiket(komut)
        let ch: Channel
        do { ch = try await kanalAc(isleyici) } catch {
            etiket.yaz("kanal açılamadı (\(Self.ms(basla))): \(Tani.hata(error)) · \(et)")
            throw error
        }
        let sure = ch.eventLoop.scheduleTask(in: .milliseconds(Int64(zaman * 1000))) {
            kutu.c.zamanAsimi = true
            ch.close(promise: nil)
        }
        try? await ch.closeFuture.get()
        sure.cancel()
        let c = try await ch.eventLoop.submit { kutu.c }.get()
        if !c.tamam || etiket.basariYazilsinMi() {
            let e = String(decoding: c.err.suffix(300), as: UTF8.self).replacingOccurrences(of: "\n", with: " ⏎ ")
            etiket.yaz("exec çıkış=\(c.kod)\(c.zamanAsimi ? " ZAMAN AŞIMI" : "") (\(Self.ms(basla))) out=\(c.out.count) B\(e.isEmpty ? "" : " stderr: \(e)") · \(et)")
        }
        return c
    }

    /// Uçbirimsiz, açık uçlu kanal: çıktı geldikçe `veri` ile (olay döngüsünde; ikinci değer
    /// stderr mi). Girdi açık kalır; kanal kapanınca uzaktaki süreç stdin'de EOF görür.
    func akis(_ komut: String, veri: @escaping (Data, Bool) -> Void) async throws -> PTYKanali {
        let k = PTYKanali()
        let isleyici = KanalIsleyici(komut: komut, pty: nil, girdi: nil, veri: veri, cikis: { k.cikisKodu = $0 })
        k.kanal = try await kanalAc(isleyici)
        return k
    }

    /// Uçbirimli kanal: komut bir PTY'de çalışır. Çıktı `veri` ile (olay döngüsünde) gelir.
    func pty(_ komut: String, sutun: Int, satir: Int,
             veri: @escaping (Data) -> Void) async throws -> PTYKanali {
        let k = PTYKanali()
        let isleyici = KanalIsleyici(komut: komut, pty: (max(sutun, 10), max(satir, 4)), girdi: nil,
                                     veri: { d, _ in veri(d) }, cikis: { k.cikisKodu = $0 })
        k.kanal = try await kanalAc(isleyici)
        return k
    }
}

/// Uçbirimli kanal: yaz, yeniden boyutlandır, kapat.
final class PTYKanali: @unchecked Sendable {
    fileprivate(set) var kanal: Channel!
    /// Uzak süreç çıkış koduyla bittiyse (bağlantı kopmasından ayırt etmek için).
    fileprivate(set) var cikisKodu: Int?

    var kapanis: EventLoopFuture<Void> { kanal.closeFuture }

    func yaz(_ d: Data) {
        guard !d.isEmpty else { return }
        kanal.writeAndFlush(ByteBuffer(bytes: d), promise: nil)
    }

    func boyut(sutun: Int, satir: Int) {
        let istek = SSHChannelRequestEvent.WindowChangeRequest(
            terminalCharacterWidth: max(sutun, 10), terminalRowHeight: max(satir, 4),
            terminalPixelWidth: 0, terminalPixelHeight: 0)
        kanal.triggerUserOutboundEvent(istek, promise: nil)
    }

    func kapat() { kanal?.close(promise: nil) }
}

private final class CiktiKutusu: @unchecked Sendable { var c = Cikti() }

// MARK: NIO işleyicileri

/// Bağlantı düzeyi: kimlik doğrulama bitince haber verir; hata olursa bağlantıyı kapatır.
private final class BaglantiIzleyici: ChannelInboundHandler, @unchecked Sendable {
    typealias InboundIn = Any
    let dogrulandi: EventLoopPromise<Void>
    let etiket: BaglantiEtiketi
    private let acildi = Date()
    init(_ dongu: EventLoop, etiket: BaglantiEtiketi) { dogrulandi = dongu.makePromise(); self.etiket = etiket }

    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        if event is UserAuthSuccessEvent { dogrulandi.succeed(()) }
        context.fireUserInboundEventTriggered(event)
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        etiket.yaz("bağlantı hatası: \(Tani.hata(error))")
        etiket.kapatan = "istemci: bağlantı hatası (\(Baglanti.okunur(error)))"
        dogrulandi.fail(error)
        context.close(promise: nil)
    }

    func channelInactive(context: ChannelHandlerContext) {
        etiket.yaz("TCP kapandı (\(Int(Date().timeIntervalSince(acildi))) sn açık kaldı) · kapatan: \(etiket.kapatan ?? "uzak taraf ya da ağ")")
        dogrulandi.fail(SSHHata.kapandi)
        context.fireChannelInactive()
    }

    /// Hiç etkinleşmeden kapanan kanal (ör. "localhost"un ::1 denemesi kaybedince): söz
    /// tamamlanmadan bırakılmasın (NIO hata ayıklama derlemesinde bunu çöküşle yakalar).
    func handlerRemoved(context: ChannelHandlerContext) {
        dogrulandi.fail(SSHHata.kapandi)
    }
}

private final class AnahtarDogrulayici: NIOSSHClientUserAuthenticationDelegate, @unchecked Sendable {
    let kullanici: String
    let anahtar: NIOSSHPrivateKey
    let etiket: BaglantiEtiketi
    private(set) var denendi = false
    /// Sunucunun açık reddi (varsa).
    private(set) var ret: SSHHata?
    init(kullanici: String, anahtar: NIOSSHPrivateKey, etiket: BaglantiEtiketi) {
        self.kullanici = kullanici
        self.anahtar = anahtar
        self.etiket = etiket
    }

    func nextAuthenticationType(availableMethods: NIOSSHAvailableUserAuthenticationMethods,
                                nextChallengePromise: EventLoopPromise<NIOSSHUserAuthenticationOffer?>) {
        // Teklif sonrası yeniden sorulmak: sunucu anahtarı geri çevirdi (SSH_MSG_USERAUTH_FAILURE).
        if denendi {
            etiket.yaz("kimlik: sunucu anahtarı geri çevirdi (yöntemler: \(availableMethods))")
            ret = .kimlikReddedildi(iz: Anahtar.parmakIzi(String(openSSHPublicKey: anahtar.publicKey)))
            nextChallengePromise.fail(ret!)
            return
        }
        guard availableMethods.contains(.publicKey) else {
            etiket.yaz("kimlik: sunucu açık anahtar yöntemi sunmuyor (\(availableMethods))")
            ret = .anahtarYontemiYok
            nextChallengePromise.fail(ret!)
            return
        }
        denendi = true
        etiket.yaz("kimlik: \(kullanici) olarak \(Anahtar.parmakIzi(String(openSSHPublicKey: anahtar.publicKey))) sunuldu")
        nextChallengePromise.succeed(.init(username: kullanici, serviceName: "",
                                           offer: .privateKey(.init(privateKey: anahtar))))
    }
}

private final class SunucuDogrulayici: NIOSSHClientServerAuthenticationDelegate, @unchecked Sendable {
    let makine: Makine
    let etiket: BaglantiEtiketi
    private(set) var hata: SSHHata?
    private(set) var sabitlenecek: String?
    init(makine: Makine, etiket: BaglantiEtiketi) { self.makine = makine; self.etiket = etiket }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        let gelen = String(openSSHPublicKey: hostKey)
        let karar = makine.anahtarKarari(gelen)
        etiket.yaz("sunucu anahtarı \(Anahtar.parmakIzi(gelen)): \(karar)")
        switch karar {
        case .kabul:
            validationCompletePromise.succeed(())
        case .sabitle(let k):
            sabitlenecek = k
            validationCompletePromise.succeed(())
        case .bilinmiyor:
            hata = .sunucuAnahtariBilinmiyor(hostKey)
            validationCompletePromise.fail(hata!)
        case .reddet:
            hata = .sunucuAnahtariDegisti(hostKey)
            validationCompletePromise.fail(hata!)
        }
    }
}

/// Bir oturum kanalı: (istenirse PTY) + exec, stdout/stderr, çıkış kodu.
private final class KanalIsleyici: ChannelDuplexHandler, @unchecked Sendable {
    typealias InboundIn = SSHChannelData
    typealias InboundOut = ByteBuffer
    typealias OutboundIn = ByteBuffer
    typealias OutboundOut = SSHChannelData

    let komut: String
    let pty: (Int, Int)?
    let girdi: Data?
    let veri: (Data, Bool) -> Void
    let cikis: (Int) -> Void

    init(komut: String, pty: (Int, Int)?, girdi: Data?, veri: @escaping (Data, Bool) -> Void,
         cikis: @escaping (Int) -> Void) {
        self.komut = komut
        self.pty = pty
        self.girdi = girdi
        self.veri = veri
        self.cikis = cikis
    }

    func handlerAdded(context: ChannelHandlerContext) {
        let ch = context.channel
        ch.setOption(ChannelOptions.allowRemoteHalfClosure, value: true).whenFailure { _ in
            ch.close(promise: nil)
        }
    }

    func channelActive(context: ChannelHandlerContext) {
        if let (s, r) = pty {
            let istek = SSHChannelRequestEvent.PseudoTerminalRequest(
                wantReply: false, term: "xterm-256color", terminalCharacterWidth: s, terminalRowHeight: r,
                terminalPixelWidth: 0, terminalPixelHeight: 0, terminalModes: SSHTerminalModes([:]))
            context.triggerUserOutboundEvent(istek, promise: nil)
        }
        context.triggerUserOutboundEvent(SSHChannelRequestEvent.ExecRequest(command: komut, wantReply: true),
                                         promise: nil)
        if let g = girdi {
            if !g.isEmpty {
                let b = context.channel.allocator.buffer(bytes: g)
                context.writeAndFlush(wrapOutboundOut(SSHChannelData(type: .channel, data: .byteBuffer(b))),
                                      promise: nil)
            }
            context.close(mode: .output, promise: nil)
        }
        context.fireChannelActive()
    }

    func channelRead(context: ChannelHandlerContext, data: NIOAny) {
        let d = unwrapInboundIn(data)
        guard case .byteBuffer(let b) = d.data else { return }
        veri(Data(b.readableBytesView), d.type == .stdErr)
    }

    func userInboundEventTriggered(context: ChannelHandlerContext, event: Any) {
        if let s = event as? SSHChannelRequestEvent.ExitStatus {
            cikis(s.exitStatus)
        } else if event is SSHChannelRequestEvent.ExitSignal {
            cikis(255)
        } else if event is ChannelFailureEvent {
            context.close(promise: nil)
        } else if let e = event as? ChannelEvent, e == .inputClosed {
            // Uzak taraf çıktıyı bitirdi; çıkış durumu gelince sunucu kanalı kapatır.
        }
        context.fireUserInboundEventTriggered(event)
    }

    func write(context: ChannelHandlerContext, data: NIOAny, promise: EventLoopPromise<Void>?) {
        let b = unwrapOutboundIn(data)
        context.write(wrapOutboundOut(SSHChannelData(type: .channel, data: .byteBuffer(b))), promise: promise)
    }

    func errorCaught(context: ChannelHandlerContext, error: Error) {
        context.close(promise: nil)
    }
}
