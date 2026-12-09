# Tinux — Ghostty çatalı (geliştirici notları)

Ghostty'nin (MIT, https://github.com/ghostty-org/ghostty) macOS uygulaması, penceresinin içinde bir
oturum kenar çubuğuyla. Taban: **v1.4.0**. Terminalin kendisi (çizim, bölmeler, sekmeler, tuşlar,
`~/.config/ghostty/config`) dokunulmamış Ghostty'dir. Kullanıcı belgesi: [README.md](README.md);
ayar dosyası: [tinux/docs/config.md](tinux/docs/config.md); güvenlik: [SECURITY.md](SECURITY.md).

Bu belgede "bu Mac" Tinux penceresinin açık olduğu Mac, "uzak makine" ayar dosyasındaki
`machines[]` kayıtlarından biri (örnek adı `studio`), "yedek makine" de `browser.backup: true` olan
makinedir.

## Neye dokunuldu

Yeni dosyalar (`macos/` Xcode projesi `Sources/` klasörünü kendiliğinden derler, proje dosyası
değişmedi):

- `macos/Sources/Features/Tinux/`
  - `TinuxKenar.swift` — pencereye yerleşme, aç/kapa (⌥⌘O, Görünüm menüsü, başlık çubuğu
    düğmesi), güncellemenin kapatılması
  - `TinuxAyar.swift` — ayar dosyası (okuma, değişince yeniden okuma, atomik yazma); şema
    `tinux/docs/config.md` ve `tinux/config.schema.json`
  - `TinuxAyarlar.swift` — Ayarlar penceresi (⌘,): General, Machines, Phones, Browser, Appearance,
    Updates; `TinuxMakineAyarlari.swift` (makine ekle/düzenle/sil, bağlantı sınaması, CLI'yi
    makineye kopyalama), `TinuxTelefon.swift` (QR ile telefon eşleştirme, eşleşmiş telefonlar)
  - `TinuxDurum.swift` — tek ortak oturum modeli (her makinenin yoklaması bir kez)
  - `TinuxAcici.swift` — sekme/bölme/pencere açma, açık oturumu öne getirme (Ghostty'nin kendi
    denetleyicileriyle; AppleScript yok)
  - `TinuxKenarGorunum.swift`, `TinuxSurukle.swift`, `TinuxTema.swift` — görünüm, tık / sağ tık /
    sürükle-bırak, ilk açılış boş durumu (tmux yok uyarısı, "Add a machine", "Pair a phone")
  - `TinuxGecmisGorunum.swift` — Oturumlar / Geçmiş seçicisi ve sohbet geçmişi listesi
  - `TinuxModel.swift`, `TinuxMakine.swift`, `TinuxCalistir.swift` — oturum modeli, makine (ssh,
    yoklama, bağlanma komutları), süreç çalıştırma
  - `TinuxKayit.swift` — hangi yüzeyde hangi (makine, oturum) açık
  - `TinuxBirak.swift` — uzak oturuma dosya bırakma/yapıştırma
  - `TinuxAjanIzle.swift` — alt ajan izleyici bölmesi
  - `TinuxHareket.swift` — trackpad kenar hareketi
  - `TinuxGhosttyTakip.swift`, `TinuxGuncelleme.swift` — Ghostty ve Tinux sürüm haberleri (aşağıda)
  - `TinuxTasima.swift` — eski paket kimliğinden tercih/tarayıcı verisi taşıma
  - `TinuxAd.swift` — uygulama adı, GitHub deposu, uzak bırakma klasörü tek yerde
  - `TinuxDeneme.swift` — yalnız `TINUX_DENE` ortam değişkeniyle çalışan doğrulama kancası
  - `Tarayici/` — ajanın sürdüğü tarayıcı (panel, sayfa sekmeleri), başsız yedek ve çerez eşitleme (aşağıda)
- `tinux/` — `build.sh` (derle, paketle, imzala, noter, DMG), `bin/tinux` (CLI), `oturum` (oturum
  verisi betiği), `ajan.py` (alt ajan izleyici), `skill/SKILL.md` (ajan becerisi), `ikon/`, `docs/`,
  `VERSION`, `yerel.env.example`
- `ios/` — iPhone uygulaması (aşağıda)

Simge: kaynak `tinux/ikon/tinux-ikon.svg`; `Tinux.icon` (Icon Composer: düz zemin + SVG hayalet)
build.sh'te actool ile varlık kataloğuna derlenir (`CFBundleIconName`); `Tinux.icns` 1024 PNG'den,
eski macOS yedeği; uygulama içi `AppIconImage` de Tinux simgesiyle değiştirilir. macOS 26+ kataloğu
olmayan .icns'i gri bir çerçeveye koyuyordu. Ghostty'nin `macos-icon` ayarı Tinux'ta yok sayılır
(`AppIcon.swift`).

Eski paket kimliğinden gelen kurulumlar: build.sh'e `TINUX_ESKI_KIMLIK=<eski kimlik>` verilirse
ilk açılışta `TinuxTasima.swift` eski alandaki tercihleri ve tarayıcı verisini
(`~/Library/WebKit`, `~/Library/HTTPStorages`) bir kez kopyalar; eski alan silinmez.

## Ayarlar nerede

Kullanıcı ayarlarının tek kaynağı ayar dosyasıdır (`$TINUX_CONFIG_DIR`, `$XDG_CONFIG_HOME/tinux`
ya da `~/.config/tinux`, içinde `config.json`); Ayarlar penceresi de aynı dosyayı yazar, bilinmeyen
anahtarları korumaz. Eskiden `defaults write` ile verilen ayarların yeni yeri:

| Eski `defaults` anahtarı | Ayar dosyasında |
|---|---|
| `tinux.hareket.<kenar\|kapanisKenari\|karar\|yataylik\|tamYol\|firlatma>` | `appearance.gesture.<edge\|closeEdge\|decision\|horizontality\|fullTravel\|fling>` |
| `tinux.ghosttyTakip` | `updates.ghostty` |
| `tinux.tarayici.yedekBosta` (sn) | `browser.backupIdleMinutes` (dk) |
| `tinux.tarayici.esitleMakine` | `browser.syncWith` (makine kimliği) |
| `tinux.tarayici.uzakUygulama` | `browser.remoteApp` |

`tinux.tarayici.esitleMakine` artık okunmaz (eşitleme yalnız `browser.syncWith` ile başlar); öbür
eski anahtarlar hâlâ okunur, ama dosya onları ezer.

**Bilerek UserDefaults'ta kalanlar:** çerez eşitlemenin aç/kapası (`tinux.tarayici.esitle`) ve
eşitleme dışı alan listesi (`tinux.tarayici.esitleDisi`). Bunları eşitlemenin iki ucu bağlanınca
değişim zamanıyla (`tinux.tarayici.esitleZaman`) uzlaşır, yeni olan kazanır; dosyada dursalar iki
makinenin dosyaları birbirini ezerdi. Değiştirmek: `tinux browser sync on|off|exclude|include` ya da
Ayarlar → Browser. Ayrıca uygulamanın kendi durumu (çubuk açık mı, alt ajan seçimleri, sürüm
denetiminin son sonucu, "bu sürümü hatırlatma") UserDefaults'tadır; köprüyü tümden kapatmak için
`defaults write <paket kimliği> tinux.tarayici.kopru -bool false` hâlâ çalışır.

## Davranış

- **Yalın tık:** odaklı bölmenin içeriği o oturuma geçer. Bölme bu Mac'in tmux istemcisiyse ve oturum
  da bu Mac'teyse `tmux switch-client`; Tinux'un açtığı bir oturum ya da istemde bekleyen boş kabuksa
  yüzey yerinde yenisiyle değişir (eski istemci kapanır, oturum yaşar); başka bir iş çalışıyorsa
  öldürülmez, yeni sekmede (sekme açılamıyorsa sağa bölerek) açılır. ⌥ sağa, ⌥⇧ alta böler, ⌘ yeni
  sekme; yeni pencere yalnız sağ tık menüsünde.
- **Bir oturum, bir yüzey:** `TinuxKayit` hangi yüzeyde hangi (makine, oturum) açık tutar; zaten
  açıksa her kip o yüzeyi öne getirir. Ağ sorgusuna bağlı değil; yerel tmux istemcileri ayrıca tty
  ile düzeltilir.
- Oturumlar yüzeyin **komutu** olarak açılır (`$SHELL -l -i -c '<bağlan>; exec $SHELL -l'`):
  bağlantı bitince yerinde kabuk kalır, hata görünür. Uzak bağlanma `ssh -t <hedef> …` ya da
  makinenin `connectCommand` şablonu.
- **Makine seçimi:** bir makinenin birden çok `ssh` hedefi varsa sonuncusu dışındakiler kısa bir TCP
  denemesiyle yoklanır, ilk cevap veren kullanılır. Liste, dosya bırakma ve köprü etkileşimsiz ssh
  (`BatchMode=yes`) kullanır; etkileşimli bölmeler kullanmaz (anahtar parolası bölmede sorulabilir).
  `~/.ssh/config` her yerde geçerli. Oturum betiği (`oturum`) her yoklamada `python3 -`'e stdin'den
  gider; uzakta kurulum yok.
- **Sıra:** satırlar son mesaj/girdi zamanına göre dizilir, bakmak sırayı değiştirmez. Claude
  oturumlarında `oturum --json`'un `input` alanı (Claude'un durum dosyasındaki `statusUpdatedAt`:
  mesaj gönderildi ya da yanıt bitti). Diğerlerinde tmux `session_activity` (tuş girdisiyle ilerler);
  Tinux'un kendi bağlanması/geçişi onu ilerletirse (bağlanma anı −3/+20 sn) önceki değer korunur.
  Fare çubuğun üstündeyken ya da sürüklerken sıra ve gruplar donar, çıkınca canlandırılarak yerleşir.
- **Yeniden başlatmada kapananlar** (`oturum` → `geri_kaydi`, `TinuxDurum.geriAc/unut`): her
  yoklama, o tmux sunucusunun bölmelerinde açık Claude Code konuşmalarını oturumların yaşadığı
  makinede `~/.local/state/tinux/geri.json`'a yazar (sunucu başına: `-L`/`-S` ayrı; kilitli, atomik).
  Eşleme: `~/.claude/sessions/<pid>.json` (`sessionId`, `cwd`, `tmux` "%N") ve Claude sürecinin o
  bölmenin `pane_pid`'i altında olması (bölme kimliği başka sunucuda da olabilir). Sunucunun
  kimliği (`pid:start_time`) değişince ya da sunucu yokken, son kayıtta açık olanlar (ve sunucu
  ölmeden en çok 45 sn önce kaybolanlar; kapanışta Claude süreçleri tmux'tan önce ölebilir) geri
  alınabilir olur; sunucu yaşarken kaybolan konuşma bilerek kapatılmıştır, düşer. Transkripti olmayan
  (hiç mesaj yazılmamış) konuşma alınmaz. Başlık transkriptin son `custom-title`'ı, yoksa
  `ai-title`'ı. JSON'da `restorable[]`; çubukta "Closed by restart" grubu, soluk satır, ↺ işareti.
  Tık/Enter: `oturum --restore <id>` → özgün dizinde yeni tmux oturumu (eski adı boştaysa o adla),
  `$SHELL -l -i -c 'cd <dizin> && claude --resume <id>; exec $SHELL -l'`, sonra yalın tıktaki gibi
  bağlanır. Kayıt "açılıyor" diye işaretlenir; açık görününce düşer, 90 sn içinde görünmezse
  (claude başlamadı) yine listelenir. Devam ettirilen konuşma aynı kimlikle sürer. × ya da sağ tık →
  Dismiss: `oturum --dismiss <id>` (`*`: makinedeki hepsi). 30 günden eski kayıt düşer. Kayıt yalnız
  Tinux (herhangi bir Mac'ten) o makineyi yoklarken güncellenir; ayrıca arka plan işi yok.
- **Sohbet geçmişi** (`oturum --history` / `--open-chat`, `TinuxGecmisGorunum.swift`): arama
  alanının altındaki seçici çubuğu iki listeden birine çevirir (hatırlanır): **Oturumlar** (canlı
  tmux oturumları, yukarıdaki her şey) ve **Geçmiş** (her makinenin Claude Code konuşmaları, tmux'tan
  bağımsız, açık olsun olmasın). Geçmiş sohbet uygulamalarındaki gibi: en yeni üstte, Bugün / Dün /
  Bu hafta / Daha eski; satırda başlık (`custom-title`, yoksa `ai-title`, yoksa ilk istem), ikincil
  bilgi proje, makine (birden çok varsa), yaş. Geçmişteyken bekleyen oturum varsa Oturumlar'ın
  yanında turuncu nokta. Kaynak `~/.claude/projects/<proje>/<id>.jsonl` (alt ajanların
  `<id>/subagents/` kayıtları, hiç istem ya da yanıt olmayan oturumlar ve `claude -p` oturumları,
  yani `entrypoint` `sdk-*`/`mcp` olanlar gösterilmez); en yeni 150. Zaman dosyadaki son
  kullanıcı/asistan satırının `timestamp`'i (mtime değil: içerik yazılmadan da değişiyor). Dosya
  baştan sona okunmaz: baş 512 KB (ilk istem, `cwd`, giriş noktası) dosya başına bir kez, son 1 MB
  (son zaman, başlıklar; yalnız aday satırlar çözülür) dosya değişince; 512 KB'tan büyük dosya
  büyüdüyse yalnız yeni kısmı. Sonuç oturumların makinesinde `~/.cache/tinux/sohbet.json`'da (0600;
  boy + mtime + inode değişmemişse dosyaya bakılmaz). Liste yalnız Geçmiş görünürken ve en sık 20
  sn'de bir istenir (geçince ve sohbet açınca hemen). **Açık işareti:** `oturum --json` her oturum
  için bölmelerinde açık Claude konuşmalarının kimliklerini verir (`claude`; eşleme yeniden başlatma
  kaydıyla aynı: `~/.claude/sessions/<pid>.json` + süreç soyu); açık konuşma o oturumun durum
  noktasını, "açık" yazısını ve ekrandaysa soldaki şeridi taşır. **Tık** (⌥ sağa, ⌥⇧ alta, ⌘ sekme,
  sürükle-bırak; satırlarla aynı): açıksa `--open-chat` o bölmeyi oturumunda öne alır (select-window
  + select-pane) ve oturum yalın tıktaki gibi açılır/öne gelir; yeniden başlatmada kapanmışsa
  `--restore` yolu; değilse kaydın `cwd`'sinde yeni tmux oturumu (adı proje klasörü, doluysa `-2`…)
  `$SHELL -l -i -c 'cd <dizin> && claude --resume <id>; exec $SHELL -l'`, sonra bağlanır. Dizin
  silinmişse hata notu. Uzak kipte hepsi o makinede (betik ssh stdin'inden, kurulum yok).
- **Alt ajanlar:** Claude oturumunun alt ajanları satırın altında girintili ağaç (ok ile açılır,
  seçim hatırlanır; varsayılan: çalışan varsa açık; kapalıyken çalışan sayısı). Kaynak
  `oturum --json` → `agents` (`~/.claude/projects/<proje>/<oturum>/subagents/*.meta.json`:
  açıklama, tür, `parentAgentId`, `finished`; yalnız üst veri). Çalışanlar, son 20 dk'da bitenler
  (en çok 6) ve ataları. Bitmemiş ama 45 dk sessiz ajan gösterilmez.
- **Alt ajanı izle** (`TinuxAjanIzle.swift`, `tinux/ajan.py`): alt ajan satırına tık → ajanın
  transkripti (görev, yazdıkları, araç çağrıları tek satır, gelen mesajlar, son rapor) bir terminal
  bölmesinde canlı akar; bitince "bitti", q kapatır. Salt-okunur. İzleyici oturumun makinesinde
  koşar; betik komut satırında base64 gider (uzakta kurulum yok). Yalın tık: açık izleme bölmesi
  varsa o bu ajana geçer, yoksa ebeveyn oturumun bölmesinin sağına; ⌥ sağa, ⌥⇧ alta, ⌘ sekme. Aynı
  ajan iki kez açılmaz; bölme açıkken ajan listeden düşmez.
- **Başlık yalnız dosya yoluysa** (bırakılan dosya mesaj olarak gitmiş) çubukta "📎 dosya adı".
- **Uzak oturuma dosya** (`TinuxBirak.swift`): uzak oturumlu bölmeye bırakılan dosyalar (Finder,
  ekran görüntüsü küçük resmi, dosya sözü) ve ⌘V ile panodaki dosya/görüntü, tar + listelemedeki ssh
  yoluyla `~/.cache/tinux/birakilan/<damga>/` altına gider. Uzak yol baştan belirlenip (ev klasörü
  listeleme raporunun `home` alanından; yoksa bir kez sorulur) terminale hemen yazılır. Uzakta
  `<damga>/` hemen `.tinux-geliyor` işaretiyle açılır; tar akışı uygulama üzerinden (bayt sayılarak,
  belleğe dolmadan) `ssh -T`'ye aktarılır ve `.<damga>.part`'a iner; yalnız yerel tar da uzak açma
  da başarılıysa ikinci bir ssh öğeleri `<damga>/`'ya taşıyıp işareti siler (yarım ya da eksik
  dosya yazılan yolda hiç görünmez). Hata: .part, işaret ve boş klasör silinir, not çıkar. Süre
  sınırı yok, 60 sn hiç bayt ilerlemezse kesilir; etiket yüzde gösterir. Uzak ad: denetim
  karakterleri `_` olur; tar `-H`: yapıştırılan sembolik bağın hedefi gider, klasör içindeki bağlar
  bağ kalır. Damga 12 onaltılık; var olan klasöre dokunulmaz. 7 günden eski bırakmalar (yarım
  `.part`'lar dahil) her yüklemede silinir; 2 GB üstü yüklenmez (yerel yol yazılır). Uzak bölme
  önce Tinux kaydından, kayıt yoksa ya da kayıt yerel bir oturumsa bölmenin süreçlerinden tanınır
  (`TinuxUzakTani.swift`): ön plan süreç grubunun bütün üyeleri (`mini` gibi ssh'yi çocuk olarak
  çalıştıran betik), ön plan yerel tmux istemcisiyse gösterdiği tmux bölmesinin ön plan grubu; ssh
  hedefi bir adayla aynıysa, `ssh -G` ile çözülen adlar kesişiyorsa ya da ssh soketinin karşı
  adresi adayların çözülmüş adreslerinden biriyse (arkada 5 dakikada bir çözülür) eşleşir. Bölmede
  ssh var ama makine eşleşmiyorsa panodaki/bırakılan dosyanın yerel yolu yazılmaz, not çıkar (yalnız
  metin olarak kopyalanmış yol yazı olarak gider); ssh yoksa Ghostty'nin yerel davranışı aynen.
  Tanınmama nedeni günlükte (`⌘V uzak tanınmadı: …`). ⌘V (Caps Lock vb. bayraklar sayılmaz),
  menüden ve sağ tıkla Yapıştır tek yoldan geçer (`yapistirIstegi`): panoda dosya/görüntü varsa
  olay hemen devralınır, bölme arkada tanınır (arayüz beklemez), yerelse Ghostty'nin kendi
  yapıştırması çalıştırılır. Devralınmayan her durum (başka değiştirici, odak bölmede değil)
  günlükte. 64 MB altı tek dosyalar yapıştırma anında kopyalanır (geçici kaynak silinse de gider);
  yerele geri düşüşte geçici dosyanın yolu yazılmaz. Tamamlama yarıda kalırsa uzak klasör tümüyle
  silinir. Dosyalar üç yoldan okunur: öğe başına
  `public.file-url`, NSURL nesnesi, yalnız metin olarak gelen var olan mutlak yol. Günlük (dosya adı yok):
  `log show --last 30m --predicate 'subsystem == "<paket kimliği>" AND category == "birak"'`.
- **Kenar hareketi** (`TinuxHareket.swift`, Bildirim Merkezi'nin aynası): iki parmaktan en soldakinin
  trackpad'in sol şeridinde başlaması ve sağa kaydırma açar; açıkken iki parmakla her yerden sola
  kaydırma kapatır; çubuk parmağı izler, terminal yalnız oturunca bir kez yeniden boyutlanır.
  Eşikler Ayarlar → Appearance ya da `appearance.gesture`. Tanı: `TINUX_HAREKET_GUNLUK=1` ile aç ve
  `/usr/bin/log stream --style compact --predicate 'process == "ghostty" AND eventMessage CONTAINS "Tinux hareket"'`.

Yukarı akış dosyalarına küçük dokunuşlar (her biri `Tinux` yorumuyla işaretli):

| Dosya | Değişiklik |
|---|---|
| `Features/Terminal/TerminalViewContainer.swift` | `terminalView` private değil; `tinux` özelliği; `viewDidMoveToWindow` içinde `tinuxPencereyeGirdi()` ve `tinuxTarayiciPencereyeGirdi()` |
| `Features/Terminal/Window Styles/TerminalWindow.swift` | `makeFirstResponder`: ajanın tetiklediği WebKit odak isteği geri çevrilir |
| `App/AppDelegate.swift` | açılışta `TinuxKenar.basla()`; `application(_:openFile:)` telefonun `.tinuxkey` dosyasını eşleştirmeye verir |
| `App/main.swift` | ilk satırda `TarayiciBassiz.belkiCalistir()` (`--tinux-yedek` / `--tinux-esitle` kipleri) |
| `Ghostty/Ghostty.App.swift` | ⌘, / "Settings…" Tinux Ayarlar'ını açar; Ghostty'nin dosyası oradaki düğmeden |
| `Ghostty/Surface View/SurfaceView_AppKit.swift` | sürükle-bırakta ve `paste:` (menü, sağ tık) eyleminde önce `TinuxBirak` (uzak oturum) |
| `Features/Update/UpdateController.swift` | Sparkle başlatılmaz; "güncellemeleri denetle" uyarı verir |
| `Features/About/AboutView.swift` | ad, simge, "Ghostty tabanlı · MIT" satırı, Ghostty sürüm takibi satırı |
| `Features/Custom App Icon/AppIcon.swift` | `AppIconUpdater.update` Tinux'ta hiçbir şey yapmaz (`macos-icon` Ghostty simgesini geri getirmesin) |

Paketleme (`tinux/build.sh`, kaynakta değil): paket kimliği `TINUX_BID` (varsayılan
`app.tinux.Tinux`), ad ve simge Tinux, `SUPublicEDKey` / Ghostty'nin dosya türleri / Hizmetler / Dock
eklentisi / Sparkle'ın güncelleyici parçaları çıkarılır; yerine Tinux'un tek belge türü
(`app.tinux.phone-key`, `.tinuxkey`) eklenir. Çalıştırılabilir adı `ghostty` kalır (oturum betiği
süreç adına bakıyor). Ghostty'nin ayar yolu Zig çekirdeğinde sabit (`~/.config/ghostty/config` ve
`~/Library/Application Support/com.mitchellh.ghostty/config`), paket kimliğinden bağımsız.

## Tarayıcı (ajanın sürdüğü)

`macos/Sources/Features/Tinux/Tarayici/`, CLI `tinux/bin/tinux`, beceri `tinux/skill/SKILL.md`
(`{{CLI}}` yer tutucusu kurulumda CLI adıyla değişir).

- **Panel, bölme değil.** Ghostty'nin bölme ağacı (`SplitTree<Ghostty.SurfaceView>`) ve onu kullanan
  her yer yaprakların terminal yüzeyi olduğunu varsayıyor; tarayıcıyı yaprak yapmak yukarı akışın
  onlarca dosyasına dokunmak demekti. Bunun yerine her pencerenin (Ghostty'de her sekme ayrı bir
  NSWindow) terminal alanının sağında yeniden boyutlanan bir panel: terminal görünümünün sağ kısıtı
  panele bağlanır (kenar çubuğunun sol kısıtla yaptığının aynası). Terminalin kendi bölmeleri
  dokunulmadan kalır. Aç/kapa ⌥⌘B (Görünüm → Tarayıcı) ya da panelin ✕'i; genişlik sol kenardan
  sürüklenir, hatırlanır; terminale en az ~240 pt bırakılır. Tam ekranda pencere çerçevesine
  dokunulmaz. Kenar çubuğu başlığında da aç/kapa düğmesi (🌐; tam ekranda menü görünmediği için).
- **Sayfa sekmeleri** (`TarayiciSekme.swift`, şerit `TarayiciSekmeSeridi.swift`): panelin üstünde
  küçük bir şerit; her sekme kendi WKWebView'ı, konsol/hata kaydı ve yükleme durumu, hepsi aynı
  `WKWebsiteDataStore.default()` (girişler ve çerez eşitleme ortak; sekme başına depo yok). Kimlikler
  `t1`, `t2` … süreç boyunca tek, pencereler arası çakışmaz; panel artık ajana kimlikle görünmez.
  Tık seçer, × ya da orta tık kapatır, + yeni boş sekme. Son sekme kapanınca yerine boş sekme açılır
  (ajanın `tab close`'u bunu yapınca panel de gizlenir). Kapanan etkin sekmeden sonra açan sekmeye,
  yoksa sağdakine geçilir. `target=_blank`/`window.open` açan sekmenin yanında yeni sekme olur (WebKit'in
  verdiği yapılandırmayla, `window.opener` çalışır); ⌘-tık ve orta tık bağlantıyı arkada, ⌘⇧-tık önde
  açar; `window.close()` açılır sekmeyi kapatır. Açılır sekme açanın içerik denetleyicisini paylaşır;
  konsol iletisi `message.webView` üzerinden kendi sekmesine gider. Arkadaki sekmenin görünümü gizlidir
  (`isHidden`; WebKit sayfayı görünmez sayar, zamanlayıcıları kısabilir); `screenshot` onu kısa süre
  etkin sekmenin altında görünür yapıp çeker. **Kısayol yok:** ⌘T/⌘W, ⌘⇧[ ]/⌃Tab, ⌘1–9 Ghostty'nin
  terminal sekmelerine ait. **Kalıcı değil:** sekmeler uygulama yeniden açılınca geri gelmez
  (pencere geri yüklemesi Ghostty'nin; panel ona bağlanmadı).
- **Odak çalınmaz.** Web görünümü (`TarayiciWeb`) pencerenin ilk yanıtlayıcısı yalnız kullanıcı ona
  tıklayınca ya da kullanıcı eylemiyle (adres çubuğunda Enter, ⌥⌘B ile açma) olur;
  `TerminalWindow.makeFirstResponder`'daki tek satırlık kanca ajanın click/type/fill/focus'unun
  tetiklediği WebKit isteğini geri çevirir. Sayfa içi odak (`document.activeElement`) değişir.
- **Panelde düzenleme kısayolları.** Ghostty ⌘C/⌘V/⌘Z'yi "performable" bağ yapar ve performable
  bağlar menü kısayolu olmaz (`Binding.zig`, `reverse`): Düzen menüsünde Kes/Kopyala/Yapıştır/Geri
  Al/Yinele'nin tuşu boştur. Terminal bunları kendi keyDown'unda işler, ama adres çubuğu ve WKWebView
  menüye güvenir. `TarayiciKisayol` (TarayiciPanel.swift) yalnız ilk yanıtlayıcı panelin içindeyken
  ⌘X/C/V/A/Z, ⇧⌘Z'yi standart eyleme (`paste:` vb.), ⌘L'yi adres çubuğuna, ⌘R'yi yenilemeye çevirir.
  Terminal odaktayken araya girmez. Bedeli: panelde ⌘V sayfaya `keydown` olarak gitmez, doğrudan
  yapıştırma komutu olur (`paste` olayı yine gelir).
- **`eval`** sayfada `eval()` kullanmaz (CSP `unsafe-eval` yasaklıyorsa kırılıyordu): ifade gövdeye
  yazılır (`callAsyncJavaScript`), deyimse `evaluateJavaScript`; ikisi de CSP'ye takılmaz.
- **WKWebView**, `WKWebsiteDataStore.default()` (kalıcı: `~/Library/WebKit/<paket kimliği>`;
  girişler uygulama kapanınca kalır). Adres çubuğu (alan adı → https, `localhost:…` → http, boşluklu
  metin → DuckDuckGo), geri/ileri/yenile-durdur, başlık, yükleniyor çizgisi, yakınlaştırma, Web
  Denetçisi (`isInspectable`; düğme WebKit'in özel `_inspector.show`'unu dener, yoksa sağ tık → Öğeyi
  Denetle). `target=_blank` yeni sekmede açılır (yukarıda). `alert/confirm/prompt` beklemeden geçilir (confirm =
  kabul) ve `console`a yazılır: ajan kilitlenmesin. Panel ajan tarafından açılınca klavye odağı
  terminalde kalır; kullanıcı açınca adres çubuğuna geçer.
- **`tinux browser …`** (Vercel agent-browser'ın komut adları; Apache-2.0, yalnız adlar ve
  `[ref=e1]`/`@e1` biçimi örnek alındı, kod alınmadı): `open/navigate`, `back`, `forward`, `reload`,
  `url`, `title`, `snapshot [-i] [-c] [-d N] [-s seçici]`, `click`, `dblclick`, `hover`, `focus`,
  `fill`, `type`, `press`, `select`, `check`/`uncheck`, `scroll`, `wait` (`<ms>`, `<seçici>
  [--state]`, `--text`, `--url`, `--load-state load|domcontentloaded|networkidle`, `--fn`,
  `--timeout-ms`), `get title|url|text|html|value|attr|count|box|styles`, `is
  visible|hidden|enabled|disabled|checked|editable`, `find role|text|label|placeholder|alt|title|
  testid|first|last|nth … [eylem]`, `eval`, `screenshot [yol] [--out]`, `console [--clear]`, `errors
  [--clear]`, `zoom`, `close` (paneli gizler), `tab [list|new [url] [--label]|<id>|close [id]]`, `status`,
  `sync status|exclude|include|on|off`. Değiştiren komutlarda `--snapshot-after`; her yerde `--json`,
  `--tab <t1|etiket>`. CLI iletileri yerele göre İngilizce ya da Türkçe (`TINUX_LANG=en|tr` ezer).
  Olaylar sayfada JS ile üretilir (`isTrusted=false`; metin girişi önce `execCommand('insertText')`
  ile, React gibi denetimli alanlar için değer ayarlayıcısıyla). Gerçek NSEvent gönderilmez: klavye
  odağını terminalden çalmamak için. `press` tuşun varsayılan işini taklit eder (Enter → form
  gönderimi, Tab → sonraki öğe, Backspace, ok tuşları, Control+a). Sınır: isTrusted denetleyen
  siteler, dosya yükleme, sürükle-bırak, tam sayfa ekran görüntüsü yok.
  Snapshot/ref kütüphanesi Tinux'un ayrı JS dünyasında (`WKContentWorld "tinux"`) çalışır; sayfa onu
  göremez/bozamaz. Konsol/hata/ağ sayacı kancası sayfanın dünyasındadır (sayfa bozabilir).
- **Diğer CLI komutları:** `tinux phone add|list|remove|info` (eşleştirme, aşağıda), `tinux skill
  install [--yes] | uninstall [--yes] | list [--json]` (beceriyi bulunan her ajan aracının klasörüne
  `<CLI adı>-browser/` olarak yazar: `~/.claude/skills` (yoksa `~/.claude` varsa oluşturulur),
  `~/.gemini/skills`, `~/.agents/skills`, `~/.codex/skills`; klasörü olmayan araç atlanır; `--yes`
  yoksa sorar, terminal yoksa reddeder), `tinux browser status -q` (çıktısız; çıkış kodu 0 = Tinux
  penceresi cevap veriyor, 2 = yalnız yedek, 3 = hiçbiri: ajanın "Tinux içindeyim" denetimi), `tinux version [--check]`.

### Soket ve protokol

- Yerel Unix soketi `~/.tinux/tarayici/yerel-<makine>-<pid>.sock`; klasör 0700, soket 0600; bağlanan
  sürecin uid'i (`getpeereid`) bu kullanıcı değilse bağlantı kapanır. **TCP dinleyen hiçbir şey yok.**
- Bağlantı başına bir istek: tek satır JSON `{"v":1,"cmd","args","opts","caller","tab"}` → tek satır
  JSON `{"ok","text","data","warning"}` / `{"ok":false,"error"}`. `caller`: tty, tmux oturumu/grubu ve
  (yerelde) o oturumun istemci tty'leri, makine adı.
- **Hangi sekme:** `--tab <t2|etiket>`; bu çağıranın `tab <id>` ile başka bir pencerenin panelinde
  seçtiği sekme; çağıranın bölmesinin göründüğü penceredeki panelin **etkin sekmesi** (yerelde tty /
  tmux istemci tty'si, uzakta Tinux'un kendi oturum kaydı `TinuxKayit` ile (makine, tmux oturumu));
  en son kullanılan sekme. Kendi panelindeki `tab <id>` o sekmeyi etkin yapar, ayrıca hatırlanmaz:
  kullanıcı şeritte sekme değiştirince ajan da onu izler. `open` panel yoksa çağıranın penceresinde
  (bulunamazsa öndeki pencerede) açar. Arkadaki sekmeye giden komut onu öne getirmez.
- **`tab`:** `list` bütün panellerin sekmeleri (`shown` etkin ve panel açık, `background`, `hidden`
  panel gizli; `*` komutların gideceği); `new [url] [--label]` çağıranın panelinde yeni sekme ve onu
  etkin yapar (panel yoksa açar, ilk boş sekmesini kullanır; eskiden yeni terminal sekmesinde ikinci
  panel açılıyordu, o yol kalktı); `<id>` seçer ve öne getirir; `close [id]` kapatır.
- **Yetki sınırı:** komutlar yalnız tarayıcıyı sürer; dosya sistemi ya da kabuk komutu yok.
  `screenshot` PNG baytlarını yanıtta döndürür, dosyayı CLI çağıranın makinesine yazar.
  **`eval` bilinen ve istenen bir yetkidir:** açık sayfada, sayfanın kökeniyle (çerezler, girişli
  oturum) JS çalıştırır. Soketi açabilen her süreç (bu kullanıcı; uzakta aynı kullanıcı) bunu
  yapabilir; o yüzden soketler yalnız kullanıcıya açık.

### Uzak oturumdan sürme (bu Mac'teki pencere, uzak makinedeki ajan)

- Yalnız `browserBridge: true` olan makineler için (Ayarlar → Machines → "Let agents on this machine
  use the browser panel"; varsayılan kapalı). Tinux, makineye erişebildiği sürece (kenar çubuğunun
  yoklaması başarılı) ona **kendi ayrı ssh bağlantısını** açar: `ssh -R
  <uzak>/.tinux/tarayici/uzak-<bu Mac>-<pid>-<zaman>.sock:<yerel köprü soketi> … 'cat >/dev/null; rm -f
  <soket>'` (`TarayiciKopru.swift`; yerel uç `~/.tinux/kopru/`). Önce uzakta klasör 0700 yapılır.
  Uzak soketi sshd açar; izni sshd'nin `StreamLocalBindMask`'ı (varsayılan 0177 → 0600) belirler.
  Tinux kapanır ya da çökerse ssh'nin girdisi kapanır, uzak komut soketi siler, bağlantı biter (öksüz
  ssh kalmaz; SIGKILL ile sınandı). Koparsa 5 sn'den 2 dk'ya artan aralıkla yeniden kurulur. Ssh
  hedefi ve seçenekleri kenar çubuğununkiyle aynı (`Makine.sshHedefi`, `sshSecenekleri`). Uzak sshd'de
  `AllowTcpForwarding no` ya da `AllowStreamLocalForwarding no` varsa köprü kurulamaz.
- **CLI soketi bulma:** `~/.tinux/tarayici/*.sock` (yalnız bu kullanıcının soketleri) en yeniden
  eskiye `merhaba` ile yoklanır: çağıranın oturumunu penceresinde gösteren Tinux seçilir, yoksa en
  yeni canlı soket. Dinleyeni olmayan soket (bağlantı reddi) bayattır ve silinir; köprüsü açık ama
  Tinux'u cevapsız soket atlanır. Hiçbiri yoksa açıklamalı hata. `tinux browser status` hepsini
  döker. `TINUX_SOKET=<yol>` ya da `--socket` ile sabitlenir. tmux içindeki süreçler istemcinin
  ortamını görmediği için ortam değişkenine dayanılmaz.
- **localhost:** uzak kökenli bir `open` `localhost/127.0.0.1/::1/*.localhost` adresine giderse sayfa
  yine açılır ama uyarı döner (o adres tarayıcının makinesidir). Doğru çözüm (yapılmadı): köprü
  ssh'sini ControlMaster ile açıp böyle bir adreste `ssh -O forward -L <boş port>:localhost:<port>`
  ekleyerek adresi yeniden yazmak, ya da CLI'ye `--proxy` ile köprü üzerinden HTTP vekili.
- **CLI kurulumu:** paketin içinde `Tinux.app/Contents/Resources/bin/tinux` (build.sh `KOMUT_ADI` ile
  adlandırır ve `AD =` satırını yazar). Bu Mac'te Ayarlar → General → Install… (`~/.local/bin/tinux`
  bağlantısı) ya da elle `ln -s /Applications/Tinux.app/Contents/Resources/bin/tinux ~/.local/bin/tinux`.
  Uzak makineye Ayarlar → Machines → "Install `tinux` there…" (onayla, tek dosya
  `~/.local/bin/tinux`) ya da `scp …/Resources/bin/tinux studio:.local/bin/tinux`. Python 3.9+
  standart kütüphanesi yeter.
- **Ad:** CLI adı, soket klasörü (`~/.<ad>/`) ve UserDefaults anahtarları `TarayiciAd.swift`'ten:
  Info.plist `TinuxKomutAdi` (build.sh), yoksa `TinuxAd.kisa`.

### Yedek tarayıcı (yedek makinede, başsız)

Bu Mac'teki Tinux kapalı/uykudayken uzak makinedeki ajanlar da tarayıcı kullanabilsin diye.
`TarayiciBassiz.swift`; sürme kodu (TarayiciKomut/Panel/Sekme/JS) pencereyle ortak, panellerin evi
`TarayiciEv` protokolüyle soyutlandı (`TarayiciYonetici` pencere, `TarayiciBassizEv` başsız).

- **Aynı ikilinin kipi:** `Tinux.app/Contents/MacOS/ghostty --tinux-yedek`. `main.swift`'in ilk satırı
  yakalar; Ghostty (`ghostty_init`, AppDelegate, pencereler) hiç başlamaz. `NSApplication`
  `.prohibited`: Dock simgesi, menü, etkinleşme yok (`lsappinfo`: BackgroundOnly). Paneller hiç sıraya
  alınmayan bir pencerenin içeriği (1280×860; `orderFront` yok): ekranda görünmez, ekranı uyandırmaz
  (`pmset -g assertions`'ta iz yok). ssh/tmux oturumundan (launchd "Background", pencere sunucusu
  bağlantısı yok) başlatıldığında da WKWebView yükler, sürer, `takeSnapshot` alır.
- **Görünmeyen sayfa:** `document.visibilityState` "hidden", `requestAnimationFrame` çalışmaz.
  setTimeout kısılmasın diye WebKit'in özel tercihleri kapatılır (`_hiddenPageDOMTimerThrottling…`,
  `_pageVisibilityBasedProcessSuppressionEnabled`; yoksa dokunulmaz). rAF'a dayanan sayfa davranışları
  (bazı animasyonlar, tembel yüklemeler) yedekte farklı olabilir.
- **Veri deposu:** `WKWebsiteDataStore(forIdentifier: TarayiciAd.yedekDepoKimligi)` (macOS 14+):
  yedek makinede açık bir Tinux penceresinin varsayılan deposundan ayrı (iki süreç aynı depoya
  yazmasın).
- **Yaşam döngüsü:** LaunchAgent yok. CLI ihtiyaç anında başlatır (`start_new_session`), soket
  `~/.tinux/tarayici/yedek.sock`, tek örnek kilidi `yedek.kilit` (flock; çökünce çekirdek bırakır).
  Son istekten `browser.backupIdleMinutes` (varsayılan 30) dakika sonra kapanır; eşitleme bağlantısı
  açıkken kapanmaz. Deneme için `TINUX_YEDEK_BOSTA=<sn>`. Çökerse sonraki komut bayat soketi görüp
  yeniden başlatır. Pencere tarafı bağlıyken eşitleme yüzünden yedek ayakta kalır (~100 MB + WebKit
  ağ süreci).
- **CLI seçimi:** önce canlı bir Tinux penceresi (yerel ya da köprü), yoksa ve makine yedek
  makinesiyse (`browser.backup: true`; `TINUX_YEDEK=1/0` ezer) yedek. İkili: `TINUX_UYGULAMA`, CLI'nin
  içinde durduğu paket, `/Applications/Tinux.app`, `~/Applications/Tinux.app`; bulunamazsa açık hata.
  Yedek kullanılınca stderr'e tek satır not (`--json`'da `note`). Hedef değişince (çağıran başına,
  `~/.tinux/tarayici/son-hedef.json`, 0600) bağlantının koptuğu ve yedeğe geçildiği, sayfanın yeniden
  açılması gerektiği söylenir (önceki sayfa yalnız bildirilir, açılmaz: form tekrar gönderimi); geri
  dönüşte tersi. `status` ilk satırda hangisine konuşulacağını söyler. Yedekte localhost uyarısı yok
  (yedek zaten o makinede).
- Sınır: yedekte dosya seçici yok. Yedekte şerit yok: her sekme ayrı bir başsız panel (tek sekmeli);
  `tab new` yenisini açar, `tab close` kaldırır, `target=_blank` aynı sayfada açılır.

### Çerez eşitleme (bu Mac'in penceresi ⇄ yedek makinedeki yedek)

`TarayiciEsitleme.swift`; protokol ve kurallar dosyanın başında. Yalnız `browser.syncWith` verilmişse.

- **Yol:** bu Mac'teki Tinux, köprüyle aynı hedef/seçeneklerle ayrı bir ssh açar; uzak komut
  `<Tinux.app>/Contents/MacOS/ghostty --tinux-esitle` (aktarıcı): stdin/stdout'u yedeğin soketine
  bağlar, yedek çalışmıyorsa başlatır. Pencere tarafı çerezi yalnız kendi ssh sürecinin çıktısından
  alır; yedek, `esitle` isteğini yalnız akranı bu ikilinin kendisiyse (`LOCAL_PEERPID` +
  `proc_pidpath`) kabul eder. Bulut, açık port, üçüncü servis yok. Uzak uygulama yolu
  `browser.remoteApp`, yoksa /Applications, ~/Applications. Yedek makinedeki pencere eşitleme
  başlatmaz.
- **Ne zaman yedek ayakta:** eşitleme bağlantısı varken yedek sunucu açık kalır (çerezler onun
  deposunda; depoya başka süreç yazamaz). "Köprü kurulunca kısa süre kalk" yerine bu seçildi:
  penceredeki değişikliklerin saniyeler içinde yedeğe yazılması sürekli bir yazar ister; diske
  bekleyen çerez dökümü bırakmak yasak.
- **Akış:** bağlanınca iki taraf ayarını (aç/kapa, eşitleme dışı liste, değişim zamanı) yollar, yeni
  olan kazanır; SONRA tam mutabakat, sonra `WKHTTPCookieStoreObserver` ile farklar (0,6 sn birleştirme;
  ölçülen gecikme <1 sn).
- **Çakışma:** çerez başına (ad, alan, yol) son gözlenen değişiklik kazanır, eşitlikte pencere
  tarafı. Silme değişikliktir: mezar taşı (30 gün). Yankı yok: gelen değişiklik uygulanmadan önce
  kayda (z, iz) işlenir. Süresi dolmuş çerez taşınmaz.
- **Oturum çerezleri:** eşitlenir. Bu Mac'te Tinux yeniden açılınca (WebKit onları atar) kaybolanlar
  için açılış anıyla mezar yazılır: yedekteki kopyalar da silinir (tarayıcıyı yeniden açmak gibi).
  Yedek boşta kapanıp açılınca kaybettiklerine mezar YAZMAZ; pencere bağlanınca geri alır.
- **Kayıt:** `~/.tinux/esitle-<ana|yedek>.json` (0600): anahtar, zaman, son kullanma, değerin tuzlu
  SHA-256 özetinin ilk 16 baytı. Değer yok; günlükte/hatalarda yalnız alan adı ve sayı.
- **Ayar:** `tinux browser sync status | exclude <alan> | include <alan> | off | on` ya da Ayarlar →
  Browser (UserDefaults'ta; neden: yukarıda "Ayarlar nerede"). Alt alan adları kapsanır. Liste ilk
  mutabakattan önce uzlaşılır; dışlamadan önce eşitlenmiş kopyalar karşıda kalır. Pencere tarafında
  kapalıysa o taraf bağlanmaz: yedek makineden açmak pencere tarafına ulaşmaz.
- **Gösterge:** panel başlığında "⇅ eşitlendi / eşitleniyor / kapalı / <makine>'ye ulaşılamıyor".

### Güvenlik notu (yedek ve eşitleme)

Bu özellik **bilerek** kullanıcının girişlerini (çerezlerini) yedek makinede de bulundurur: oradaki
ajanlar yedek tarayıcıyla o girişlerle işlem yapabilir (`eval` dahil, sayfanın yetkisiyle). Soketler
0600, klasörler 0700, `getpeereid` uid denetimi aynen. `tinux browser` komut yüzeyinde ham çerez okuyan
ya da yazan komut yok; `sync status` yalnız alan adı ve sayı gösterir. Sınır yine kullanıcı
kimliğidir: yedek makinede bu kullanıcıyla çalışan bir süreç WebKit'in disk deposunu okuyabilir ya
da aktarıcıyı kendisi çalıştırabilir; bu tasarım buna karşı koruma DEĞİLDİR. Hassas alan adlarını
(banka vb.) `sync exclude` ile dışarıda tut. Ayrıntı: [SECURITY.md](SECURITY.md).

## Telefon eşleştirme (Mac tarafı)

Sözleşme: [tinux/docs/pairing.md](tinux/docs/pairing.md) (v1, donmuş). `TinuxTelefon.swift` ve CLI'nin
`phone` alt komutu.

- Ayarlar → Phones: makineleri seç → QR. QR'ın içeriği her makinede `tinux phone info --json` ile
  toplanır (uzakta CLI ssh stdin'inden çalışır, kurulum yok): Bonjour adı, özel LAN IPv4'leri,
  Tailscale IP'leri (100.64.0.0/10) ve MagicDNS adı, kullanıcı, `/etc/ssh/ssh_host_*_key.pub`
  parmak izleri.
- Telefonun `.tinuxkey` dosyası (AirDrop) `application(_:openFile:)` ile gelir ya da Phones
  bölmesine anahtar satırı/JSON yapıştırılır. Onaydan sonra her makinede `tinux phone add` çalışır.
- Satır `restrict,pty <tür> <anahtar> tinux-telefon <ad> <tarih>`; yalnız `tinux-telefon` satırlarına
  dokunulur, dosya atomik yazılır, kipi korunur. `tinux phone list [--json]`, `tinux phone remove
  <ad|iz|no>`.

## iPhone uygulaması (`ios/`)

Ayrı Xcode projesi: `ios/project.yml` (xcodegen; üretilen `Tinux.xcodeproj` da depoda, TailscaleKit'siz),
SwiftUI, iOS 26+, yalnız iPhone. Kütüphaneler: SwiftTerm (MIT, terminal), apple/swift-nio-ssh +
swift-nio (Apache-2.0, ssh); tam liste [THIRD_PARTY.md](THIRD_PARTY.md). Ghostty'nin iOS yüzeyi bu
çatalda yok (Xcode projesinde iOS hedefi yok, `SurfaceView_UIKit` yok); libghostty kendi sürecini
açıyor, dışarıdan PTY akışı beslenemiyor: bu yüzden SwiftTerm. Arayüz İngilizce, Türkçe çevirisi
String Catalog'da (`Localizable.xcstrings`).

- **Sunucu yok.** Her makinenin kendi sshd'sine tek ssh bağlantısı; liste için exec kanalı, terminal
  ve alt ajan izleyici için PTY kanalı. Liste Mac'tekiyle aynı `tinux/oturum` betiğinden gelir
  (proje onu kaynak olarak paketler); betik makinede bir kez `~/.cache/tinux/ios/oturum-<özet>`'e
  yazılır. Alt ajan izleyici `tinux/ajan.py` (komut satırında base64, Mac'teki gibi). Dosya/görsel
  gönderme: `~/.cache/tinux/birakilan/<damga>/` (TinuxBirak sözleşmesi).
- **Makine listesi QR'dan** (`Makine.swift`): 0..n makine; her biri kimlik, ad, kullanıcı, port, aday
  adresler, renk ve QR'daki sunucu anahtarı parmak izleri. Aynı `id` ve örtüşen parmak iziyle yeniden
  taranan makinenin adresleri güncellenir. Kayıtlar UserDefaults'ta JSON (gizli değil). Bütün
  makineler aynı anda yoklanır; liste tek, her satır makinesinin adını ve rengini taşır.
- **Kimlik:** ilk açılışta Ed25519 anahtarı, Keychain `WhenUnlockedThisDeviceOnly` (iCloud Anahtar
  Zinciri'ne ve yedeğe gitmez). Eşleştirmede telefon parmak izini gösterir, "Send key to Mac" ile
  `.tinuxkey` dosyasını paylaşır (AirDrop) ya da anahtarı kopyalar; pano yalnız kullanıcı basınca
  yazılır.
- **Sunucu anahtarı makine başına sabit:** ilk bağlantıda sunucu anahtarının parmak izi QR'daki
  listedeyse kabul edilir ve tam anahtar sabitlenir; sonra yalnız o anahtar ya da QR'daki izler
  geçer. Listede olmayan değişmiş anahtar reddedilir, geçersiz kılma yok (makineyi silip yeniden
  eşleştir). Sabitleme adrese değil makineye bağlı: yerel ve tailnet yolu aynı anahtara bakar.
  Eşleştirme öncesi sürümden kalan (QR'sız) makinede anahtar parmak iziyle sorulur; geçiş
  varsayılanları `TINUX_GECIS_VARSAYILAN` (Tinux.xcconfig; yeni kurulumda boş).
- **Yol:** adaylar QR'daki sırayla yarışır: yerel adresler hemen (kısa aralıklarla), tailnet
  adresleri 1 sn sonra ya da yereller hata verince. Önce kimliği doğrulanan kazanır, yol alt satırda
  yazar. Tailnet adresine cihazın Tailscale'i açıksa (100.64.0.0/10 adresli arayüz) doğrudan gidilir.
- **Gömülü Tailscale (isteğe bağlı, varsayılan kapalı):** `SSH/Tailnet.swift`. TailscaleKit derlemeye
  `#if canImport` ile girer; çerçeve yoksa ayar görünür ama "bu derlemede yok" der. Açıkken ve
  cihazın Tailscale'i kapalıyken uygulama VPN yuvası kullanmadan tailnet'e ayrı bir düğüm olarak
  katılır (varsayılan ad `tinux-ios`); ssh, `tailscale_dial`ın verdiği soket tanımlayıcısıyla
  `ClientBootstrap.withConnectedSocket` üzerinden gider (SOCKS yok). Katılma bir kez: Ayarlar →
  Tailnet → auth key ya da tarayıcıda giriş; katılınca auth key Keychain'den silinir. Derlemek için:
  `ios/tools/tailscalekit-yap.sh` (Go + Xcode; libtailscale'i sabit bir commit'ten `ios/Vendor/`'a
  derler, git dışı), sonra `ios/tools/proje-tailscale.sh` projeyi
  `ios/build.noindex/tailscale/` altına ayrıca üretir (depodaki proje çerçevesiz kalır).
- **Okuma görünümü (varsayılan):** `Okuma.swift`, `Gorunum/OkumaGorunumu.swift`. Oturuma tmux
  istemcisi bağlanmaz (pencere boyu ve Mac'teki kaydırma değişmez); makinede `tinux/okuma.py`
  (ajan.py gibi komut satırında base64) tek bir uçbirimsiz exec kanalında satır satır JSON basar.
  Claude oturumu: bölmenin `~/.claude/sessions/<pid>.json` kaydından (bölme kimliği + süreç soyu)
  transkript bulunur, iletiler yerel metin olarak (blok Markdown: başlık, liste, kod, tablo; araç
  çağrıları tek satır, açılır; alt ajanlar bağlantı) gösterilir, izlenir; eski iletiler yukarı
  kaydırınca `okuma.py gecmis` ile sayfa sayfa. Claude onay/soru beklerken ekranın kutusu
  `capture-pane` metni olarak üstte. Öbür oturumlar: `capture-pane -J -e` (renkli, geçmiş 3000
  satır), değişince yalnız değişen kuyruk gelir. Gönderme: `load-buffer -` (stdin, bayt bayt) +
  `paste-buffer -p -r` + Enter; hızlı tuşlar `send-keys`. Bölme hedefi `=ad:` (`=ad` yalnız oturumdur).
  Kip (okuma/terminal) oturum türüne göre UserDefaults'ta.
- **Terminal kipi ve tmux boyutu:** oturuma başka istemci (Mac) bağlıysa telefon `attach -f ignore-size`
  ile girer (pencere Mac'in boyutunda kalır, telefon imlecin çevresini görür); kimse yoksa düz girer.
  Fare raporu kapalı: tek parmak kaydırma tmux'a tekerlek olarak gitmez (Mac'i kaydırıyordu), yerel
  kalır. Terminal güvenli alana uyar (son satır ev çubuğunun ve klavyenin üstünde).
- **Arka plan:** uygulama arka plana geçince bağlantılar bilerek kapatılır (tmux istemcisi ayrılır,
  oturum yaşar); öne gelince açık ekran yeniden bağlanır. Ön plandayken 15 sn'de bir nabız; cevapsız
  bağlantı kapatılıp yeniden kurulur.
- **Ekran görüntüsü kipi:** `-demo` başlatma argümanı (`Demo.swift`): uydurma makineler ve oturumlar,
  ağ yok, kayıt yok.
- **Doğrulama:** yalnız DEBUG derlemede, `SIMCTL_CHILD_TINUX_DENE="<adımlar>"` (adımlar
  `ios/Tinux/TinuxDeneme.swift` başında; `eslestir:tinux://pair?d=…`, `anahtardosya:`, `baglan`,
  `liste`, `ac:` …), deneme tmux'u `SIMCTL_CHILD_TINUX_TMUX_SOKET`. Simülatörde 127.0.0.1'de geçici
  sshd (kendi host anahtarı ve authorized_keys'i) ile sınanır.
- **Derleme:** `cd ios && xcodegen generate`. Varsayılanlar `ios/Tinux.xcconfig`'te (paket kimliği
  `app.tinux.ios`, takım yok: simülatör için yeter). Kişisel değerler git dışı `ios/yerel.xcconfig`'te
  (örnek `yerel.xcconfig.example`: `DEVELOPMENT_TEAM`, `PRODUCT_BUNDLE_IDENTIFIER`, TestFlight ve
  imza zinciri yolları); xcconfig onu kendiliğinden içerir, `ios/tools/*.sh` de oradan okur (ortam
  değişkeni ezer). SwiftTerm bir derleme eklentisi taşır: Xcode'da ilk derlemede "Trust & Enable",
  komut satırında `-skipPackagePluginValidation`.
- **Dağıtım:** `bash ios/tools/testflight/testflight.sh` arşivler, imzalar, App Store Connect'e yükler
  (`--yuklemeden`: yalnız arşiv + doğrulama; `--durum`: yapının durumu). Telefona doğrudan kurulum:
  derleme makinesinde `ios/tools/telefon-paketi.sh`, telefonun bağlı olduğu Mac'te paketteki
  `tools/telefona-kur.sh` (komutu dosyanın başında).

## Derleme

Gerekenler: Xcode 26+, Metal Toolchain (`xcodebuild -downloadComponent MetalToolchain`), Zig —
`build.zig.zon` içindeki `minimum_zig_version` ile aynı küçük sürüm (1.4.0 için 0.17.x;
`brew install zig`).

```bash
bash tinux/build.sh          # → tinux/dist/Tinux.app, Tinux.zip, Tinux.dmg
NOTER= bash tinux/build.sh   # imzalı ama noter yok
DMG=0 bash tinux/build.sh    # DMG'siz
```

- **İmza** ortamdan ya da git dışı `tinux/yerel.env`'den (örnek `tinux/yerel.env.example`; ortamda
  verilen değer, boş da olsa, kazanır): `TINUX_BID` (varsayılan `app.tinux.Tinux`), `TINUX_TAKIM`,
  `IMZA_KIMLIGI` (Developer ID Application sertifikasının SHA-1'i; adında Türkçe harf olan
  sertifikada ad araması kırılıyor), `IMZA_ANAHTARLIK`, `IMZA_PAROLA_DOSYASI`, `NOTER` (notarytool
  anahtar zinciri profili), `TINUX_ESKI_KIMLIK`, `KOMUT_ADI`, `TINUX_DIST`.
- **Kimlik yoksa ad hoc** imzalanır: yalnız derlendiği Mac'te çalışır, başka Mac'te Gatekeeper
  reddeder. `NOTER` kimliksiz verilemez.
- **DMG:** uygulama + Uygulamalar kısayolu; kimlik varsa imzalanır, `NOTER` varsa noterlenir ve
  zımbalanır. Sonda zip ve DMG'nin SHA-256'sı basılır.
- **Sürüm:** `tinux/VERSION` → `CFBundleShortVersionString`; yapı numarası `git rev-list --count
  HEAD`; Ghostty tabanı `git describe --tags --match 'v[0-9]*'` → `TinuxTabanSurum`.
- Kenar çubuğunun veri betiği `tinux/oturum` pakete kopyalanır (`OTURUM_BETIGI` ile değiştirilebilir;
  `--json` desteklemeyen betik reddedilir).
- **Dil:** arayüz İngilizce, Türkçe çeviri `macos/Sources/Features/Tinux/Localizable.xcstrings`'te;
  build.sh `CFBundleLocalizations`'a `en` ve `tr` yazar.
- **Yayın:** `bash tinux/yayinla.sh` derler (ya da `ATLA_DERLEME=1` ile var olanı kullanır) ve
  `tinux-v<VERSION>` etiketiyle bir GitHub Release **taslağı** hazırlar; notlar `CHANGELOG.md`'nin o
  sürüm bölümünden. Yayımlama elle. `gh` ve temiz çalışma ağacı ister.

## Deneme ve doğrulama

Hepsi ekran kilitliyken de çalışır. Gerçek veriye dokunmamak için önce ayrı paket kimliğiyle derle:

```bash
TINUX_BID=app.tinux.deneme KOMUT_ADI=tinuxdeneme TINUX_DIST=/tmp/tinux-deneme NOTER= bash tinux/build.sh
```

Tercihler, soketler (`~/.tinuxdeneme/`) ve tarayıcı verisi ayrı kalır. Sonra ayar klasörünü de ayır:

```bash
TINUX_CONFIG_DIR=/tmp/tinux-deneme/ayar TINUX_YALNIZ_YEREL=1 GHOSTTY_MAC_LAUNCH_SOURCE=app \
TINUX_DENE="pencere;bekle:2;durum;tus:d:cmd;kenar;durum;foto:/tmp/x.png;cik" \
  /tmp/tinux-deneme/Tinux.app/Contents/MacOS/ghostty
```

Ortam değişkenleri:

| Değişken | Ne yapar |
|---|---|
| `TINUX_DENE="<adım>;<adım>…"` | Doğrulama kancası (`macos/Sources/Features/Tinux/TinuxDeneme.swift` başında tam liste). Örnekler: `liste:<oturumlar\|gecmis>`, `sohbet:<makine>:<kimlik başı>[:<yer>]`, `sohbetler:<çıktı>`, `pencere`, `bekle:<sn>`, `kenar`, `tus:d:cmd`, `ac:<makine>:<oturum>:<sekme\|sag\|alt\|pencere>`, `birak:…`, `durum`, `foto:<png>`, `yeni:<makine>`, `hareket:<ac\|kapa\|…>`, `tk:<komut>[:arg\|--tab=t2\|--label=x]` (tarayıcı komutu), `tik:<adres\|sayfa\|sayfacmd\|serit:<n>\|kapatx:<n>\|arti>`, `ortatik:<n>`, `sekmeler` (panel sekmeleri ve odak), `ayarlar:<genel\|makineler\|telefonlar\|tarayici\|gorunum\|guncellemeler>`, `ayarfoto:<png>`, `sina:<makine id>:<çıktı>` (bağlantı sınaması), `eslestir:<id,id>:<çıktı>` (QR URL'si), `anahtar:<yol.tinuxkey>`, `telefonlar:<çıktı>`, `makineekle:<JSON>`, `makinesil:<id>`, `satirlar:<çıktı>`, `bekledosya:<yol>:<sn>`, `cik`. |
| `-demo` argümanı ya da `TINUX_DEMO=1` | Ekran görüntüsü kipi (`TinuxDemo.swift`): uydurma makineler ve oturumlar; ssh, tmux, ağ yok, ayar dosyasına yazılmaz (`open -n /Applications/Tinux.app --args -demo`). |
| `TINUX_DENE_ONAY=1` | Onay pencereleri kendiliğinden kabul edilir, bilgi pencereleri yalnız stdout'a yazılır (eşleştirme, CLI kurulumu, makine silme sınamaları için). |
| `TINUX_DENE_TMUX="<id>=<soket>,…"` | O makinenin tmux'u `tmux -L <soket>` olur (gerçek tmux sunucusu yerine atılabilir bir sunucu); bu Mac için kimlik `yerel` de olur. |
| `TINUX_CONFIG_DIR=<klasör>` | Ayar dosyası bu klasörden okunur/yazılır (uygulama ve CLI). |
| `TINUX_AUTHORIZED_KEYS=<dosya>` | `tinux phone add/list/remove` gerçek `~/.ssh/authorized_keys` yerine bu dosyaya dokunur; Mac uygulaması bunu uzak makinedeki CLI çağrısına da geçirir. |
| `TINUX_SSHD_PUB_DIR=<klasör>` | `tinux phone info` sunucu anahtarlarını `/etc/ssh` yerine buradan (`ssh_host_*_key.pub`) okur; uzak çağrıya da geçer. |
| `TINUX_SKILLS_DIR=<klasör>` | `tinux skill` araç listesi yerine yalnız bu klasörü kullanır. |
| `TINUX_YALNIZ_YEREL=1` | Uzak makinelere hiç gidilmez. |
| `TINUX_MAKINE=<id>` | Bu Mac'in kimliği (aynı Mac'te iki rol). |
| `TINUX_SAHTE_UZAK=<tmux -L adı>` + `TINUX_SAHTE_BETIK=<betik>` | Uzak makine bu Mac'te ayrı bir tmux sunucusu; etkileşimli bölmeler betikten geçer (ağsız uzak yol sınaması). |
| `TINUX_TARAYICI_SSH="<ssh argümanları> <hedef>"` | Köprü ve eşitleme ssh'si makine seçimi yerine bunu kullanır (ör. 127.0.0.1'de geçici sshd). |
| `TINUX_TARAYICI_UZAK_UYGULAMA=<yol>/Tinux.app` | Eşitlemenin uzak uygulama yolu. |
| `TINUX_YEDEK=1\|0`, `TINUX_YEDEK_BOSTA=<sn>`, `TINUX_UYGULAMA=<yol>` | Yedek makinesi mi, yedeğin boşta süresi, yedek için ikili (CLI). |
| `TINUX_SOKET=<yol>` | CLI'nin konuşacağı soketi sabitler. |
| `TINUX_LANG=en\|tr` | CLI dili. |
| `TINUX_HAREKET_GUNLUK=1` | Kenar hareketi tanı günlüğü. |
| `TINUX_DENE_KURU=1` | Paneldeki ⌘C/⌘X kısayolu eylemi çalıştırmadan yalnız yazar. |
| `TINUX_TABAN_SAHTE=1.3.0`, `TINUX_GHOSTTY_KAYNAK=<url>` | Ghostty sürüm takibi denemesi. |
| `TINUX_SURUM_SAHTE=0.0.1`, `TINUX_SURUM_KAYNAK=<url>` | Tinux sürüm haberi denemesi. |

Uzak yol ağsız: `TINUX_SAHTE_UZAK` + `TINUX_SAHTE_BETIK` + `TINUX_TARAYICI_SSH="<ssh argümanları>
127.0.0.1"` ile, yalnız 127.0.0.1'de dinleyen geçici bir sshd ve sahte uzak tmux sunucusuna karşı:
sahte uzak oturumun içinden `tinux browser open/snapshot/fill/click/screenshot` köprü üzerinden o
oturumun penceresindeki panele gider.

Yedek ve eşitleme (iki uç aynı Mac'te): deneme derlemesi + 127.0.0.1'de geçici sshd; pencere ucu
`TINUX_MAKINE=laptop TINUX_SAHTE_UZAK=<tmux -L adı> TINUX_TARAYICI_SSH="-p <port> -i <anahtar> …
127.0.0.1" TINUX_TARAYICI_UZAK_UYGULAMA=/tmp/tinux-deneme/Tinux.app TINUX_DENE="pencere;bekle:100000"`
ile açılır, köprü ve eşitleme ssh'si sshd üzerinden aynı Mac'teki yedeğe gider. Test sitesi:
127.0.0.1'de çerez koyan/okuyan küçük bir HTTP sunucusu. Not: panel/yedek ATS yüzünden
`localhost`/`127.0.0.1` dışındaki düz http adreslerini açmıyor (ör. `*.localhost`, `*.localtest.me`).

Eşleştirme (gerçek `authorized_keys`'e dokunmadan): `TINUX_DENE_ONAY=1 TINUX_AUTHORIZED_KEYS=<geçici
dosya> TINUX_SSHD_PUB_DIR=<geçici klasör>` ile `eslestir:` → QR URL'si, iOS simülatöründe
`SIMCTL_CHILD_TINUX_DENE="eslestir:<url>;anahtardosya:<yol>…"`, Mac'te `anahtar:<yol>` →
`telefonlar:<çıktı>`.

## Sürüm haberleri

Tinux kendini güncellemez; yalnız haber verir. İkisi de kimliksiz, çerezsiz, User-Agent "Tinux";
ağ yoksa sessizce geçer; açılışta ve uygulama açıkken saatlik bakılıp son denetimden 24 saat
geçtiyse sorar. LaunchAgent yok.

- **Tinux** (`TinuxGuncelleme.swift`): `https://api.github.com/repos/<TinuxAd.depo>/releases/latest`
  (taslak ve ön sürümler orada dönmez; 404 sessiz). Yeni sürüm varsa kenar çubuğunun alt satırında
  işaret ve Ayarlar → Updates'te "Open Release Page". Kapatmak: `updates.tinux: false`.
- **Ghostty** (`TinuxGhosttyTakip.swift`): Ghostty'nin kararlı beslemesi
  (`https://release.files.ghostty.org/appcast.xml`, Ghostty.app'in kendi Sparkle beslemesi; "tip" ayrı
  beslemede; GitHub'da kararlı "release" yok, `releases/latest` 404). Taban sürüm build.sh'in yazdığı
  `TinuxTabanSurum`. Yeni sürüm varsa kenar çubuğunun alt satırında "Ghostty X.Y.Z çıktı" işareti;
  tıkla: taban, yeni sürüm, yayın tarihi, sürüm notları (Tinux tarayıcı panelinde), "Bu sürümü bir
  daha hatırlatma" (sonraki sürümde yine çıkar). Hakkında penceresinde "Ghostty 1.4.0 tabanlı ·
  güncel / X var". `tinux version [--check]` taban, yapı ve bilinen en son sürümü yazar. Kapatmak:
  `updates.ghostty: false`.

## Yeni Ghostty sürümünü almak

"Ghostty X.Y.Z çıktı" işareti (ya da `tinux version --check`) yeni kararlı sürümü haber verir;
taşıma elle:

```bash
git fetch upstream --tags
git rebase --onto vX.Y.Z v1.4.0 <tinux dalı>    # ya da: git checkout -b tinux-X.Y.Z vX.Y.Z && git cherry-pick <tinux commit'leri>
```

Çakışma beklenen yerler yalnız yukarıdaki tablodaki dosyalar ve `README.md` (Ghostty'ninki
`README.ghostty.md` olarak yeniden adlandırıldı; git yeniden adlandırmayı izler). Sonra Zig sürümünü
(`minimum_zig_version`) kontrol et, bu belgedeki taban sürümü güncelle, derle ve `TINUX_DENE` ile
dene. İç API'ler (`TerminalController.newTab/newWindow`, `BaseTerminalController.newSplit/focusSurface`,
`TerminalSplitDropZone`) değişirse derleme `Features/Tinux` içinde kırılır; düzeltme oradadır.
