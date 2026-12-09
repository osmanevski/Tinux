# Tinux

[English](README.md)

Tinux, [Ghostty](https://github.com/ghostty-org/ghostty) (1.4.0) üzerine kurulu bir macOS
terminalidir. Terminalin kendisi olduğu gibi Ghostty'dir: çizim, bölmeler, sekmeler, tuş bağları ve
`~/.config/ghostty/config` eskisi gibi çalışır. Tinux'un kattıkları: bu Mac'teki ve ssh ile
ulaştığın öbür makinelerdeki tmux oturumlarını gösteren bir kenar çubuğu; uzak oturumun bölmesine
bıraktığın dosyayı o makineye gönderme; kodlama ajanlarının komut satırından sürebildiği gerçek bir
tarayıcı paneli (`tinux browser`); ve aynı oturumlara telefondan ulaşmak için QR koduyla eşleşen bir
iPhone uygulaması. Sunucu yok: her şey zaten kullandığın ssh üzerinden gider.

## Ekran görüntüleri

| Kenar çubuğu | Makineler | Telefon eşleştirme | Tarayıcı paneli |
|---|---|---|---|
| ![Kenar çubuğu](tinux/docs/screenshots/mac-sidebar.png) | ![Ayarlar → Makineler](tinux/docs/screenshots/mac-settings-machines.png) | ![Eşleştirme](tinux/docs/screenshots/mac-pairing.png) | ![Tarayıcı](tinux/docs/screenshots/mac-browser.png) |

| iPhone: oturumlar | iPhone: terminal | iPhone: eşleştirme |
|---|---|---|
| ![Oturumlar](tinux/docs/screenshots/ios-sessions.png) | ![Terminal](tinux/docs/screenshots/ios-terminal.png) | ![Eşleştirme](tinux/docs/screenshots/ios-pairing.png) |

## Kurulum

1. [GitHub Releases](https://github.com/osmanevski/Tinux/releases) sayfasından `Tinux.dmg`'yi
   indir, Tinux'u Uygulamalar'a sürükle.
2. Gerekenler:
   - macOS 13 ya da sonrası (başsız yedek tarayıcı macOS 14 ister).
   - Oturumlarını görmek istediğin her makinede, bu Mac dahil, `tmux` (`brew install tmux`;
     Linux'ta paket yöneticin).
   - Her makinede `python3` (macOS'ta Command Line Tools: `xcode-select --install`).
   - Uzak makineler için Terminal'den çalışan anahtarlı ssh girişi (anahtar ya da ajan; Tinux parola
     sormaz).

Tinux'un paket kimliği kendine ait; Ghostty ile yan yana durabilir ve aynı Ghostty ayar dosyasını
okur.

## Hızlı başlangıç

1. Tinux'u aç. Kenar çubuğu (⌥⌘O ya da trackpad'in sol kenarından iki parmakla sağa) bu Mac'in tmux
   oturumlarını listeler. Hiç oturum yoksa **New session**'a tıkla.
2. Bir oturuma tıklayınca odaklı bölmede açılır. ⌥ ile tık sağa, ⌥⇧ ile alta böler, ⌘ ile yeni
   sekmede açar. Bir yerde zaten açık olan oturum ikinci kez açılmaz, o bölme öne gelir.
3. Ayarlar (⌘,) → **Machines** → **Add a machine** ile başka bir makinenin oturumlarını ekle.
4. Ayarlar → **Phones** ile iPhone uygulamasını eşleştir.

Ayarlar → Genel'de `tinux` komutunu (`~/.local/bin` içinde bir bağlantı) ve ajan araçların için
tarayıcı becerisini tek tıkla kurabilirsin. İkisi de bir şey yazmadan önce sorar.

## Makineler

Makine, `ssh` ile ulaşabildiğin her şeydir: başka bir Mac ya da bir Linux makinesi. Ayarlar →
Machines'ten ya da ayar dosyasından (`~/.config/tinux/config.json`; tam başvuru
[tinux/docs/config.md](tinux/docs/config.md)) eklenir:

```json
{
  "version": 1,
  "machines": [
    { "id": "studio", "name": "Studio", "ssh": ["studio.local", "studio-tailnet"], "color": "#4A5CC7" }
  ]
}
```

- `ssh`, `ssh`'tan sonra yazacağın şeydir: ana makine adı, `kullanıcı@makine`, IP ya da takma ad.
  `~/.ssh/config` geçerlidir. Birden çok hedef verilirse ilk cevap veren kullanılır (önce ev ağı,
  sonra VPN ya da tailnet adresi).
- **Test connection** adresi, ssh girişini, tmux'u, python3'ü ve makinedeki `tinux` komutunu denetler;
  hataları açıklar (bilinmeyen sunucu anahtarı, reddedilen anahtar, 22. portta dinleyen yok…).
  Tinux sunucu anahtarını kendiliğinden kabul etmez; önce Terminal'den bir kez bağlan.
- Makineye hiçbir şey kurulmaz. Oturum betiği her yoklamada ssh üzerinden gönderilir. `tinux`
  komutunu oraya kopyalamak (yalnız tarayıcı köprüsü için gerekir) ayrı bir düğmedir ve önce sorar.
- Uzak oturum gösteren bir bölmeye bırakılan (ya da ⌘V ile yapıştırılan) dosyalar o makinede
  `~/.cache/tinux/birakilan/<damga>/` altına kopyalanır, uzak yol terminale yazılır. 7 günden eski
  bırakmalar bir sonraki yüklemede silinir.

Ayarlar penceresi ve dosya aynı şeydir: birindeki değişiklik öbürüne yansır.

## Telefon eşleştirme

iPhone uygulaması (`ios/`, iOS 26+) eşleştirdiğin makinelerdeki tmux oturumlarını listeler. Oturum
varsayılan olarak yerel metin olarak açılır: Claude Code oturumunda konuşmanın kendisi (telefona göre
sarılır, seçilebilir, Dinamik Yazı'ya uyar), öbür oturumlarda bölmenin metni; alttaki yazı alanı
oturuma gönderir. Bu görünüm tmux'a bağlanmaz: pencere boyu ve Mac'teki kaydırma olduğu gibi kalır.
Sağ üstteki düğme tam terminale geçirir. Her makinenin kendi sshd'sine düz ssh ile bağlanır.

1. Mac'te: Ayarlar → Phones → makineleri seç → **Show pairing code**.
2. iPhone'da: Tinux'u aç ve kodu tara (Kamera da olur).
3. Telefon kendi anahtarının parmak izini gösterir; **Send key to Mac**'e dokun, AirDrop'ta Mac'i
   seç (ya da anahtarı kopyalayıp Phones bölmesine yapıştır).
4. Mac'te onayla. Tinux seçilen her makinede `~/.ssh/authorized_keys` dosyasına bir satır ekler.

Kısaca: QR'da gizli bir şey yok (adresler, ssh kullanıcısı ve portu, sunucu anahtarı parmak
izleri); telefonun özel anahtarı onun Anahtar Zinciri'nde kalır; açık anahtar yalnız sen onaylayınca,
`restrict,pty` satırı olarak (yönlendirme yok) eklenir; telefon her makinenin sunucu anahtarını
QR'dan sabitler. Telefon önce yerel ağı, sonra tailnet adreslerini dener. Eşleşmiş telefonlar aynı
bölmede listelenir ve silinir; makinede `tinux phone list` / `tinux phone remove` ile de olur.

Ayrıntı: [SECURITY.md](SECURITY.md) ve protokol
[tinux/docs/pairing.md](tinux/docs/pairing.md).

## Ajan tarayıcısı

Terminalin sağında bir tarayıcı paneli durur (⌥⌘B). Girişleri kalıcı, sayfa sekmeli
(`target=_blank` ve ⌘-tık yeni sekme açar), sıradan bir WebKit görünümüdür; ajanlar onu kabuktan sürer:

```bash
tinux browser open localhost:3000
tinux browser snapshot -i              # ref'li etkileşimli öğeler: button "Send" [ref=e7]
tinux browser fill @e3 "merhaba"
tinux browser click @e7 --snapshot-after
tinux browser screenshot ekran.png
tinux browser help                     # hepsi
```

Komut adları Vercel'in agent-browser'ından alındı (kod alınmadı). Olaylar sayfanın içinde üretilir;
panel terminalinden klavye odağını hiç çalmaz. Sınırlar: `isTrusted` denetleyen siteler, dosya
yükleme, sürükle-bırak, tam sayfa ekran görüntüsü.

- **Beceri:** `tinux skill install` (ya da Ayarlar → Genel) sorduktan sonra bulduğu her ajan
  aracının beceri klasörüne `tinux-browser/SKILL.md` yazar (`~/.claude/skills`, `~/.gemini/skills`,
  `~/.agents/skills`, `~/.codex/skills`; klasörü olmayan araç atlanır). `tinux skill list` nerede
  kurulu olduğunu gösterir, `tinux skill uninstall` kaldırır. Beceri, `tinux browser status -q` 0
  dönerse (0 = bir Tinux penceresi cevap veriyor, 2 = yalnız yedek tarayıcı, 3 = hiçbiri) ajana öteki
  terminal tarayıcıları yerine bunu kullanmasını söyler. Becerisi olmayan ajanlar `tinux browser
  help` okuyabilir.
- **Uzak köprü:** bir makinede "Let agents on this machine use the browser panel" açıksa Tinux o
  makineye, `~/.tinux/tarayici/` içinde ters Unix soketi olan bir ssh bağlantısı tutar. Oradaki tmux
  oturumlarında çalışan ajanlar `tinux browser …` ile senin Mac'indeki paneli sürer. Köprüden gelen
  komutta `localhost` senin Mac'indir, uzak makine değil (Tinux uyarır).
- **Yedek tarayıcı:** "This machine is a backup machine" açık bir makinede (orada Tinux kurulu
  olmalı), cevap veren bir Tinux penceresi yokken (ör. dizüstün kapalıyken) görünmez, başsız bir
  tarayıcı başlar. 30 dakika boşta kalınca kapanır.
- **Çerez eşitleme:** Ayarlar → Browser → Cookie sync'te o makineyi seçersen panelin çerezleriyle
  yedeğin çerezleri ssh üzerinden iki yönlü eşit tutulur. Alan adlarını
  `tinux browser sync exclude <alan>` ile dışarıda bırak. Çerez değerleri hiçbir yerde gösterilmez,
  günlüğe yazılmaz.

Varsayılan olarak kapalı: köprü (makine başına), yedek rolü, çerez eşitleme, CLI bağlantısı ve
beceri. Yedeği ve eşitlemeyi açmadan önce [SECURITY.md](SECURITY.md)'nin tarayıcı bölümünü oku:
girişlerini bilerek öbür makineye taşırlar.

## Güncellemeler

Tinux kendini güncellemez. Günde bir kez GitHub Releases'a yeni Tinux olup olmadığını sorar ve kenar
çubuğunun altında sakin bir işaret gösterir; Ghostty yeni kararlı sürüm çıkardığında da haber verir
(yeni Ghostty sana yeni bir Tinux sürümüyle gelir). İkisi de Ayarlar → Updates'ten kapatılır.
Ghostty'nin kendi güncelleyicisi (Sparkle) kapalıdır.

## Güvenlik modeli

- Hiçbir yerde dinleyen servis ya da port yok: Mac, uzak makineler ve telefon mevcut ssh üzerinden
  konuşur. Yerel soketler yalnız senin kullanıcının okuyabildiği Unix soketleridir.
- Tinux anahtarlarınla ve ayarınla etkileşimsiz ssh kullanır; sunucu anahtarını asla kendi başına
  kabul etmez.
- Telefon eşleştirme: QR'da gizli bilgi yok, özel anahtar telefondan çıkmaz, anahtar onaydan sonra
  eklenir, sunucu anahtarları sabitlenir.
- Tarayıcı köprüsü, yedek tarayıcı ve çerez eşitleme isteğe bağlıdır. `tinux browser eval` sayfanın
  yetkisiyle JavaScript çalıştırır; senin kullanıcınla çalışan her süreç soketleri kullanabilir.
- Kendiliğinden yapılan ağ istekleri: Tinux sürüm denetimi için GitHub API'si, Ghostty denetimi
  için Ghostty'nin sürüm beslemesi; ikisi de kapatılabilir. Telemetri yok.

Tehdit modelinin tamamı ve açık bildirme yolu: [SECURITY.md](SECURITY.md).

## Ghostty ile ilişkisi

Tinux, Mitchell Hashimoto ve Ghostty katkıcılarının yaptığı Ghostty'nin bir çatalıdır ve ancak
onların emeği sayesinde var. Tinux'un eklemeleri `macos/Sources/Features/Tinux/`, `tinux/` ve
`ios/` altındadır; Ghostty'nin kendi dosyalarındaki az sayıdaki dokunuş, yeni Ghostty sürümleri
alınabilsin diye `Tinux` yorumuyla işaretlidir. Ghostty'nin özgün README'si
[README.ghostty.md](README.ghostty.md) olarak duruyor.

Tinux, Ghostty projesiyle bağlantılı değildir ve onun tarafından desteklenmez. Tinux sorunlarını
Ghostty'ye değil buraya bildir.

## Derleme

Metal Toolchain'li Xcode 26+ (`xcodebuild -downloadComponent MetalToolchain`) ve `build.zig.zon`'un
istediği Zig sürümü (`minimum_zig_version`; `brew install zig`) gerekir.

```bash
bash tinux/build.sh        # → tinux/dist/Tinux.app, Tinux.zip, Tinux.dmg
```

- İmza kimliği yoksa uygulama ad hoc imzalanır ve yalnız derlendiği Mac'te çalışır.
- Developer ID imzası ve noter için `tinux/yerel.env.example`'ı `tinux/yerel.env` olarak kopyala
  (git dışı); kimliği, takımı ve noter profilini doldur.
- Sürüm `tinux/VERSION`'dan gelir.
- Kendi paket kimliğiyle deneme derlemesi; tercihleri, soketleri ve tarayıcı verisi gerçek
  kurulumundan ayrı kalır:

  ```bash
  TINUX_BID=app.tinux.deneme KOMUT_ADI=tinuxdeneme TINUX_DIST=/tmp/tinux-deneme NOTER= bash tinux/build.sh
  ```

iPhone uygulaması: `cd ios && xcodegen generate`, sonra Xcode'da derle. Takımın ve paket kimliğin
için `ios/yerel.xcconfig.example`'ı `ios/yerel.xcconfig` olarak kopyala. Uygulama içi Tailscale
düğümü isteğe bağlıdır ve varsayılan derlemede yoktur.

Geliştirici notları: [TINUX.md](TINUX.md). Ayar başvurusu:
[tinux/docs/config.md](tinux/docs/config.md). Üçüncü taraf kod: [THIRD_PARTY.md](THIRD_PARTY.md).

## Lisans

MIT. Ghostty'nin telif ve lisans metni [LICENSE](LICENSE) dosyasında olduğu gibi korunur;
Tinux'un eklemeleri de MIT'dir: [LICENSE.tinux](LICENSE.tinux).
