// Tinux iOS: oturum listesi. Mac'teki TinuxDurum.swift'in liste/sıra/grup mantığı: durum grupları
// (seni bekliyor → çalışıyor → boşta), grup içinde son mesaj/girdi zamanına göre sıra, alt ajan
// ağacı (seçim hatırlanır; seçim yoksa çalışan ajan varsa açık). Bütün eşleşmiş makineler aynı anda
// yoklanır; her satır makinesinin adını ve rengini taşır. Yoklama liste görünür ve uygulama
// öndeyken birkaç saniyede bir; aşağı çekince hemen.
import Foundation
import SwiftUI

struct Grup: Identifiable {
    let id: String
    let baslik: String
    let satirlar: [Satir]
}

/// Bir makinenin son yoklaması.
struct MakineYoklamasi: Equatable {
    var hata: String?
    var sonBasari: Date?
    var saatFarki = 0
}

@MainActor
final class Durum: ObservableObject {
    static let ortak = Durum()

    @Published private(set) var satirlar: [Satir] = []
    @Published private(set) var yoklamalar: [String: MakineYoklamasi] = [:]
    @Published private(set) var ilkYukleme = true
    @Published var uyari: String?

    private var raporlar: [String: Rapor] = [:]
    private var suren: Task<Void, Never>?
    private var dongu: Task<Void, Never>?
    private var uyariGorevi: Task<Void, Never>?

    var bekleyenSayisi: Int { satirlar.filter(\.bekliyor).count }

    /// Herhangi bir makineye ulaşılamıyor mu.
    var hataVar: Bool { yoklamalar.values.contains { $0.hata != nil } }

    // MARK: yoklama

    /// Liste görünürken çağrılır; görünmez olunca `durdur`.
    func basla() {
        guard dongu == nil else { return }
        dongu = Task { [weak self] in
            while !Task.isCancelled {
                if Baglanti.ortak.onPlanda { await self?.tazele() }
                try? await Task.sleep(for: .seconds(4))
            }
        }
    }

    func durdur() {
        dongu?.cancel()
        dongu = nil
    }

    func tazele() async {
        if let s = suren { await s.value; return }
        let t = Task { [weak self] in
            guard let self else { return }
            let b = Baglanti.ortak
            if b.demo {
                self.raporlar = Demo.raporlar()
                for id in self.raporlar.keys { self.yoklamalar[id] = MakineYoklamasi(sonBasari: Date()) }
                self.birlestir()
                return
            }
            let idler = b.makineler.map(\.id)
            // Her makinenin sonucu kendi alt görevinde işlenir. Önceki biçim (alt görev sonucu döndürür,
            // `for await` ile toplanır) Release derlemede sonuçları hiç vermiyordu: bağlantı ve komut
            // başarılı, liste boş ve "bağlanıyor…" (6 Ara 2026, simülatörde Release ile yeniden üretildi).
            await withTaskGroup(of: Void.self) { g in
                for id in idler {
                    let m = b.makine(id)
                    g.addTask { @MainActor [weak self] in
                        let r: Result<Rapor, Error>
                        do { r = .success(try await m.raporGetir()) } catch { r = .failure(error) }
                        self?.isle(id, r)
                    }
                }
            }
            let var_ = Set(idler)
            self.raporlar = self.raporlar.filter { var_.contains($0.key) }
            self.yoklamalar = self.yoklamalar.filter { var_.contains($0.key) }
            self.birlestir()
        }
        suren = t
        await t.value
        suren = nil
    }

    private func isle(_ id: String, _ r: Result<Rapor, Error>) {
        var y = yoklamalar[id] ?? MakineYoklamasi()
        switch r {
        case .success(let rap):
            if y.hata != nil || y.sonBasari == nil { Tani.yaz(id, nil, "liste alındı: \(rap.sessions.count) oturum") }
            raporlar[id] = rap
            y.saatFarki = Int(Date().timeIntervalSince1970) - rap.now
            y.hata = nil
            y.sonBasari = Date()
        case .failure(let e):
            // Son bilinen hâl kalır (soluk).
            if y.hata != Baglanti.okunur(e) { Tani.yaz(id, nil, "liste alınamadı: \(Tani.hata(e))") }
            y.hata = Baglanti.okunur(e)
        }
        yoklamalar[id] = y
    }

    func makineKaldirildi(_ id: String) {
        raporlar[id] = nil
        yoklamalar[id] = nil
        birlestir()
    }

    private func birlestir() {
        let b = Baglanti.ortak
        var hepsi: [Satir] = []
        for m in b.makineler {
            guard let r = raporlar[m.id] else { continue }
            let y = yoklamalar[m.id] ?? MakineYoklamasi()
            let etiket = b.etiket(m.id)
            hepsi += r.sessions.map { o in
                Satir(makine: etiket, o: o, bayat: y.hata != nil, sira: siraZamani(m.id, o, kayma: y.saatFarki))
            }
        }
        if let d = donuk {
            // Dondurulmuş sıra: var olan satırlar yerinde kalır (grubu da), yeniler sona.
            let yer = Dictionary(d.sira.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
            hepsi.sort { a, b in
                (oncelik(a), yer[a.id] ?? Int.max, a.id) < (oncelik(b), yer[b.id] ?? Int.max, b.id)
            }
        } else {
            hepsi.sort { a, b in
                oncelik(a) != oncelik(b) ? oncelik(a) < oncelik(b) : (a.sira, a.id) > (b.sira, b.id)
            }
        }
        if hepsi != satirlar {
            withAnimation(.easeOut(duration: 0.22)) { satirlar = hepsi }
        }
        ilkYukleme = false
    }

    /// Parmak listedeyken sıra donar (satır kaçmasın); bırakılınca kısa bir süre sonra çözülür.
    private var donuk: (sira: [String], grup: [String: Int])?
    private var cozulme: Task<Void, Never>?

    func sirayiDondur(_ d: Bool) {
        cozulme?.cancel()
        if d {
            if donuk == nil {
                donuk = (satirlar.map(\.id), Dictionary(satirlar.map { ($0.id, gercekOncelik($0)) }, uniquingKeysWith: { a, _ in a }))
            }
        } else if donuk != nil {
            cozulme = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(700))
                guard !Task.isCancelled, let self else { return }
                self.donuk = nil
                self.birlestir()
            }
        }
    }

    private func oncelik(_ s: Satir) -> Int {
        donuk?.grup[s.id] ?? gercekOncelik(s)
    }

    private func gercekOncelik(_ s: Satir) -> Int {
        switch s.o.state { case "waiting": return 0; case "busy", "running": return 1; default: return 2 }
    }

    var gruplar: [Grup] {
        [(0, "waiting", String(localized: "Waiting for you")), (1, "busy", String(localized: "Working")),
         (2, "idle", String(localized: "Idle"))].compactMap { o, k, b in
            let l = satirlar.filter { oncelik($0) == o }
            return l.isEmpty ? nil : Grup(id: k, baslik: b, satirlar: l)
        }
    }

    // MARK: sıra (Mac ile aynı kural)

    private var siraKaydi: [String: Int] = [:]
    /// Bu telefonun bir oturuma bağlandığı an (cihaz saatiyle), makine|hedef başına.
    private var baglantilar: [String: Int] = [:]

    func baglandi(_ makine: String, _ hedef: String) {
        baglantilar[makine + "|" + hedef] = Int(Date().timeIntervalSince1970)
    }

    /// Claude oturumlarında `oturum`un verdiği son tur zamanı. Diğerlerinde tmux
    /// `session_activity`; ama telefonun kendi bağlanması onu ilerletirse (bağlanma anının
    /// −3/+20 sn çevresi) önceki değer korunur.
    private func siraZamani(_ makine: String, _ o: Oturum, kayma: Int) -> Int {
        if let g = o.input, g > 0 { return g + kayma }
        let id = makine + "|" + o.id
        let ham = o.activity
        var kabul = ham
        if let onceki = siraKaydi[id], ham > onceki {
            let b = ([o.target, o.name] + o.members).compactMap { baglantilar[makine + "|" + $0] }.max()
            if let b, ham >= b - kayma - 3, ham <= b - kayma + 20 { kabul = onceki }
        }
        siraKaydi[id] = kabul
        return kabul + kayma
    }

    /// Uzak saatle verilen zamanın bu cihazdaki karşılığı ("son etkinlik" için).
    func yerelZaman(_ makine: String, _ uzak: Int) -> Int { uzak + (yoklamalar[makine]?.saatFarki ?? 0) }

    // MARK: alt ajan ağacı

    @Published private(set) var agacSecimi: [String: Bool] =
        (UserDefaults.standard.dictionary(forKey: "tinux.agaclar") as? [String: Bool]) ?? [:]

    func agacAcik(_ s: Satir) -> Bool { agacSecimi[s.id] ?? (s.calisanAjan > 0) }

    func agaciDegistir(_ s: Satir) {
        var d = agacSecimi
        d[s.id] = !agacAcik(s)
        let var_ = Set(satirlar.map(\.id))
        d = d.filter { var_.contains($0.key) }
        withAnimation(.easeOut(duration: 0.18)) { agacSecimi = d }
        if !Baglanti.ortak.demo { UserDefaults.standard.set(d, forKey: "tinux.agaclar") }
    }

    // MARK: bildirim

    func bildir(_ m: String?) {
        uyari = m
        uyariGorevi?.cancel()
        guard m != nil else { return }
        uyariGorevi = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { self?.uyari = nil }
        }
    }
}
