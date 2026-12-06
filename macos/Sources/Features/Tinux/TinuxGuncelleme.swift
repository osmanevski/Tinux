// Tinux: tell the user about a new Tinux release. Notify only: no download, no install.
//
// - Source: GitHub Releases of `TinuxAd.depo` (`/releases/latest`; drafts and pre-releases are not
//   returned there). 404 (no repository / no release yet) and network errors are silent.
// - Request: no authentication, no cookies (ephemeral session), User-Agent "Tinux"; nothing about
//   the user is sent.
// - When: at launch and hourly, if 24 h passed since the last check. Off in Settings → Updates
//   (settings `updates.tinux: false`).
// - Shown as a calm marker in the sidebar footer (like the Ghostty marker) and in Settings.
import AppKit
import SwiftUI

@MainActor
final class TinuxSurumTakip: ObservableObject {
    static let ortak = TinuxSurumTakip()

    static var kaynak: URL {
        URL(string: ProcessInfo.processInfo.environment["TINUX_SURUM_KAYNAK"]
            ?? "https://api.github.com/repos/\(TinuxAd.depo)/releases/latest")!
    }

    /// This build's Tinux version (Info.plist CFBundleShortVersionString, from tinux/VERSION).
    let surum: String = ProcessInfo.processInfo.environment["TINUX_SURUM_SAHTE"]
        ?? (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0"

    @Published private(set) var enSon: String?
    @Published private(set) var sayfa: URL?
    @Published private(set) var sonDenetim: Date?
    @Published private(set) var sustur: String?
    @Published private(set) var denetleniyor = false

    private let d = UserDefaults.standard
    private var zamanlayici: Timer?
    private var basladi = false

    private init() {
        enSon = d.string(forKey: TinuxAd.anahtar("surumEnSon"))
        sayfa = d.string(forKey: TinuxAd.anahtar("surumSayfa")).flatMap(URL.init(string:))
        let t = d.double(forKey: TinuxAd.anahtar("surumSonDenetim"))
        sonDenetim = t > 0 ? Date(timeIntervalSince1970: t) : nil
        sustur = d.string(forKey: TinuxAd.anahtar("surumSustur"))
    }

    var etkin: Bool { !TinuxDemo.etkin && (TinuxAyar.ortak.dosya.updates?.tinux ?? true) }

    func basla() {
        guard !basladi else { return }
        basladi = true
        denetle(zorla: false)
        zamanlayici = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in
            MainActor.assumeIsolated { TinuxSurumTakip.ortak.denetle(zorla: false) }
        }
    }

    func denetle(zorla: Bool) {
        guard zorla || etkin else { return }
        guard zorla || Date().timeIntervalSince(sonDenetim ?? .distantPast) >= 86400 else { return }
        Task { await getir() }
    }

    /// Check now; returns whether the check got an answer (404 counts as an answer: no release).
    @discardableResult
    func getir() async -> Bool {
        denetleniyor = true
        defer { denetleniyor = false }
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 15
        c.httpCookieAcceptPolicy = .never
        c.httpShouldSetCookies = false
        c.urlCache = nil
        var r = URLRequest(url: Self.kaynak)
        r.setValue("Tinux", forHTTPHeaderField: "User-Agent")
        r.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let s = URLSession(configuration: c)
        defer { s.finishTasksAndInvalidate() }
        guard let (veri, yanit) = try? await s.data(for: r), let h = yanit as? HTTPURLResponse else { return false }
        sonDenetim = Date()
        d.set(Date().timeIntervalSince1970, forKey: TinuxAd.anahtar("surumSonDenetim"))
        guard h.statusCode == 200,
              let j = try? JSONSerialization.jsonObject(with: veri) as? [String: Any],
              let etiket = j["tag_name"] as? String else { return h.statusCode == 404 }
        // Release tags are "tinux-v1.2.3" (tinux/yayinla.sh; Ghostty's own tags are v*); "v1.2.3" also accepted.
        var v = etiket.hasPrefix("tinux-") ? String(etiket.dropFirst(6)) : etiket
        if v.hasPrefix("v") { v.removeFirst() }
        enSon = v
        sayfa = (j["html_url"] as? String).flatMap(URL.init(string:))
        d.set(v, forKey: TinuxAd.anahtar("surumEnSon"))
        d.set(sayfa?.absoluteString, forKey: TinuxAd.anahtar("surumSayfa"))
        return true
    }

    var yeniVar: Bool {
        guard let e = enSon else { return false }
        return GhosttyTakip.kiyasla(e, surum) > 0
    }

    var goster: Bool { etkin && yeniVar && sustur != enSon }

    func hatirlatma() {
        guard let e = enSon else { return }
        sustur = e
        d.set(e, forKey: TinuxAd.anahtar("surumSustur"))
    }

    func sayfayiAc() {
        NSWorkspace.shared.open(sayfa ?? URL(string: "https://github.com/\(TinuxAd.depo)/releases")!)
    }

    /// "Check for Updates…" menu item.
    func menudenDenetle() {
        Task {
            let cevap = await getir()
            let a = NSAlert()
            if !cevap {
                a.messageText = String(localized: "Could not check for updates")
                a.informativeText = String(localized: "No answer from GitHub. Check your network and try again.")
            } else if yeniVar, let e = enSon {
                a.messageText = String(localized: "Tinux \(e) is available")
                a.informativeText = String(localized: "You have \(surum). Tinux does not update itself: download the new version from its release page.")
                a.addButton(withTitle: String(localized: "Open Release Page"))
                a.addButton(withTitle: String(localized: "Later"))
                if a.runModal() == .alertFirstButtonReturn { sayfayiAc() }
                return
            } else {
                a.messageText = String(localized: "Tinux is up to date")
                a.informativeText = String(localized: "Version \(surum).")
            }
            a.runModal()
        }
    }
}

/// Calm marker in the sidebar footer.
struct TinuxSurumIsareti: View {
    @ObservedObject var takip = TinuxSurumTakip.ortak
    @State private var acik = false

    var body: some View {
        if takip.goster, let e = takip.enSon {
            Button { acik.toggle() } label: {
                Text("Tinux \(e)").font(.system(size: 10.5)).foregroundStyle(Tema.soluk)
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .overlay(Capsule().strokeBorder(Tema.soluk.opacity(0.5), lineWidth: 0.8))
            }
            .buttonStyle(.plain)
            .help(String(localized: "A new Tinux version is available"))
            .popover(isPresented: $acik, arrowEdge: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Tinux \(e) is available").font(.system(size: 12, weight: .semibold))
                    Text("You have \(takip.surum).").font(.system(size: 11))
                    Text("Tinux does not update itself: download it from the release page.")
                        .font(.system(size: 10.5)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Open Release Page") { acik = false; takip.sayfayiAc() }
                        Button("Don't remind me about this version") { acik = false; takip.hatirlatma() }
                    }
                    .controlSize(.small)
                }
                .padding(12)
                .frame(width: 290)
            }
        }
    }
}
