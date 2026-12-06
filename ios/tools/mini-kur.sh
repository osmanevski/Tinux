#!/bin/bash
# Telefon derleme makinesine (Mac mini) kabloyla bağlıyken tek komutla kurulum; ssh/tmux'tan çalışır:
#   ios/tools/mini-kur.sh
# Sıra: ön kontroller (telefon, kullanılabilir "Apple Development" kimliği, uyan profil) → paket
# (telefon-paketi.sh, HEAD'den, Release) → imza + yükleme (paketteki telefona-kur.sh) → telefonda doğrulama.
#   Kimlik + profil varsa: imzasız Release derlenir, burada imzalanıp yüklenir.
#   Kimlik var, profil yoksa: tek Release derlemesi -allowProvisioningUpdates ile (Xcode'daki hesap
#   yönetilen profili oluşturur, telefonu kaydeder), o derleme yüklenir.
#   Kimlik yok ama Xcode'da hesap varsa: aynı Xcode yolu (sertifikayı da Xcode oluşturur).
#   Hesap yoksa / anahtar zinciri kilitliyse: ne eksik, Osman ne yapmalı yazar ve durur.
# Sertifika, profil, cihaz kaydını kendisi oluşturmaz (App Store Connect anahtarı kullanılmaz); parola sormaz.
#   TINUX_CIHAZ=<ad, kimlik ya da UDID>  birden çok telefon varsa hangisi
#   TINUX_YEREL / TINUX_TAILSCALEKIT     varsayılan: bu kopyada yoksa ana kopyadakiler (çalışma kopyası için)
# Kuru sınama: TINUX_CIHAZ_UDID=<udid> (cihaz aranmaz, yüklenmez), TINUX_PROFIL_DIZINI, TINUX_ANAHTARLIK,
#   TINUX_KIMLIK_TUMU=1, TINUX_IMZALI_CIKTI (telefona-kur.sh'e geçer).
# Çıkış: 10 telefon yok, 11 kimlik ve Xcode hesabı yok, 12 anahtar zinciri kilitli / anahtar kullanılamıyor,
#   13 Xcode hesabı yok, 4 kuru sınamada Xcode yolu, 1 diğer.
set -euo pipefail
KOK=$(cd "$(dirname "$0")/../.." && pwd)
ANA=$(dirname "$(git -C "$KOK" rev-parse --path-format=absolute --git-common-dir)")
ilk_var() { local y; for y in "$@"; do [ -e "$y" ] && { printf '%s' "$y"; return; }; done; printf '%s' "$1"; }
export TINUX_YEREL=${TINUX_YEREL:-$(ilk_var "$KOK/ios/yerel.xcconfig" "$ANA/ios/yerel.xcconfig")}
export TINUX_TAILSCALEKIT=${TINUX_TAILSCALEKIT:-$(ilk_var "$KOK/ios/Vendor/TailscaleKit.xcframework" "$ANA/ios/Vendor/TailscaleKit.xcframework")}
. "$KOK/ios/tools/yerel.sh"
. "$KOK/ios/tools/kurulum-ortak.sh"
dur() { local kod=$1; shift; printf '%s\n' "" "DURDU: $1" >&2; shift; [ $# -gt 0 ] && printf '  %s\n' "$@" >&2; exit "$kod"; }

TEAM=$(yerel_deger DEVELOPMENT_TEAM)
PAKET=$(yerel_deger PRODUCT_BUNDLE_IDENTIFIER)
[ -n "$TEAM" ] && [ -n "$PAKET" ] || dur 1 "takım/paket kimliği yok ($TINUX_YEREL)" \
  "ios/yerel.xcconfig'e DEVELOPMENT_TEAM ve PRODUCT_BUNDLE_IDENTIFIER yaz (örnek: yerel.xcconfig.example)."
SURUM=$(git -C "$KOK" rev-parse --short HEAD)
echo "Tinux iOS · Mini'den kurulum · $SURUM ($(git -C "$KOK" branch --show-current)) · $PAKET · takım $TEAM"
if [ -n "$(git -C "$KOK" status --porcelain -- ios tinux/ajan.py tinux/okuma.py tinux/oturum)" ]; then
  echo "   uyarı: commit edilmemiş değişiklik var; pakete yalnız HEAD ($SURUM) girer."
fi

G=$(mktemp -d); trap 'rm -rf "$G"' EXIT

# --- 1. telefon -------------------------------------------------------------------------------------------
echo "== telefon"
if [ -n "${TINUX_CIHAZ_UDID:-}" ]; then
  CIHAZ=- UDID=$TINUX_CIHAZ_UDID AD=kuru_sınama
  echo "   kuru sınama: UDID $UDID (cihaz aranmaz, yüklenmez)"
else
  telefon_bul "${TINUX_CIHAZ:-}" || dur 10 "bu Mac'e bağlı iPhone görünmüyor (xcrun devicectl list devices)." \
    "Telefonu Mac mini'ye kabloyla tak, kilidini aç; ilk bağlantıysa telefonda \"Bu bilgisayara güven\"e dokun."
  echo "   $AD · UDID $UDID · geliştirici modu $GELISTIRICI"
  [ "$GELISTIRICI" = disabled ] && dur 10 "telefonda Geliştirici Modu kapalı." \
    "Telefonda Ayarlar > Gizlilik ve Güvenlik > Geliştirici Modu'nu aç (telefon yeniden başlar), sonra tekrar çalıştır."
fi

# Xcode yolunun (-allowProvisioningUpdates) ön koşulları: Xcode'da hesap girilmiş ve giriş anahtar zinciri bu
# oturumda açık (Xcode hesabın oturum belirtecini ve yeni sertifikanın özel anahtarını orada tutar).
xcode_hesap() {
  defaults export com.apple.dt.Xcode - 2>/dev/null | python3 -c '
import plistlib, sys
try: l = plistlib.loads(sys.stdin.buffer.read())["DVTDeveloperAccountManagerAppleIDLists"]["IDE.Identifiers.Prod"]
except Exception: l = None
print("?" if l is None else len(l))' 2>/dev/null || echo "?"
}
xcode_yolu_hazir() {
  [ "$(xcode_hesap)" = 0 ] && dur 13 "Xcode'da hesap girilmemiş; sertifika/profil oluşturulamaz." \
    "Mac mini'de Xcode > Ayarlar > Hesaplar > + ile Apple kimliğinle gir (takım $TEAM), sonra tekrar çalıştır."
  if [ -z "${TINUX_ANAHTARLIK:-}" ] && ! out=$(security show-keychain-info ~/Library/Keychains/login.keychain-db 2>&1); then
    anahtarlik_ipucu "$out" || echo "$out" >&2
    dur 12 "giriş anahtar zinciri bu oturumda kilitli; Xcode hesabı ve imza anahtarı kullanılamaz (yukarıdaki 1. adım)."
  fi
  if [ -n "${TINUX_CIHAZ_UDID:-}" ]; then echo "kuru sınama: Xcode derleme yoluna düşülecekti (yükleme yok)."; exit 4; fi
  return 0
}

# --- 2. imza kimliği (Apple Development) ve özel anahtarı ----------------------------------------------------
echo "== imza kimliği"
KC=() KCS=(); [ -n "${TINUX_ANAHTARLIK:-}" ] && KC=("$TINUX_ANAHTARLIK") KCS=(--keychain "$TINUX_ANAHTARLIK")
security find-identity $([ "${TINUX_KIMLIK_TUMU:-0}" = 1 ] || echo -v) -p codesigning ${KC[@]+"${KC[@]}"} > "$G/kimlikler" 2>&1 || true
GELISTIRME=$(sed -n -E 's/^ *[0-9]+\) ([0-9A-F]{40}) "((Apple Development|iPhone Developer):[^"]*)".*$/\1\t\2/p' "$G/kimlikler" | sort -u)
YOL=
if [ -z "$GELISTIRME" ]; then
  VAR=$(sed -n -E 's/^ *[0-9]+\) [0-9A-F]{40} "([^:]*):.*/\1/p' "$G/kimlikler" | sort -u | paste -sd, - | sed 's/,/, /g')
  echo "   \"Apple Development\" imza kimliği yok (olanlar: ${VAR:-hiç}; Developer ID / Distribution telefona kurmaz)."
  # Anahtarsız sertifika (başka Mac'te oluşturulmuş ya da artık deneme): kimlik sayılmaz, adı yazılır.
  security find-certificate -a -c "Apple Development" ${KC[@]+"${KC[@]}"} 2>/dev/null \
    | sed -n -E 's/^ *"labl"<blob>=.*"(.*)"$/\1/p' | sort -u | while IFS= read -r ad; do
      ad=$(printf '%s' "$ad" | sed -E 's/\\([0-7]{3})/\\0\1/g'); ad=$(printf '%b' "$ad")
      echo "   not: \"$ad\" sertifikası var ama özel anahtarı bu Mac'te yok; kimlik sayılmaz."
    done
  if [ "$(xcode_hesap)" = 0 ]; then
    dur 11 "\"Apple Development\" imza kimliği yok ve Xcode'da hesap yok." \
      "Yapılacak (Osman, Mac mini'nin ekranında bir kez):" \
      "  1) Xcode > Ayarlar > Hesaplar > + ile Apple kimliğinle gir (takım $TEAM)." \
      "  2) Aynı yerde takımı seç > Sertifikaları Yönet > + > Apple Development." \
      "Sonra bu betiği yeniden çalıştır; profili ve cihaz kaydını Xcode'un hesabı derlemede kendisi yapar."
  fi
  echo "   → Xcode hesabı var: sertifikayı ve profili Xcode oluşturacak (tek Release derlemesi, -allowProvisioningUpdates)"
  YOL=xcode
  xcode_yolu_hazir
else
  # Özel anahtar bu oturumdan kullanılabiliyor mu: geçici bir dosyayı imzala (ssh'ta kilitli zincir burada yakalanır).
  KULLANILIR= HATA=
  while IFS=$'\t' read -r sha ad; do
    cp /usr/bin/true "$G/deneme"
    if out=$(codesign --force --sign "$sha" --timestamp=none ${KCS[@]+"${KCS[@]}"} "$G/deneme" 2>&1); then
      KULLANILIR=$sha; echo "   ${sha:0:8}… ($ad) · özel anahtar kullanılabiliyor"; break
    fi
    HATA="$HATA$out"$'\n'; echo "   ${sha:0:8}… ($ad) · imza denemesi başarısız: $(echo "$out" | tail -1)"
  done <<< "$GELISTIRME"
  if [ -z "$KULLANILIR" ]; then
    anahtarlik_ipucu "$HATA" || echo "$HATA" | tail -5 >&2
    dur 12 "Apple Development kimliği var ama özel anahtarı bu oturumdan kullanılamıyor (yukarıdaki adımlar)."
  fi
fi

# --- 3. profil -----------------------------------------------------------------------------------------------
if [ -z "$YOL" ]; then
  echo "== profil"
  if SECIM=$(python3 "$KOK/ios/tools/profil-sec.py" "$TEAM" "$PAKET" "$UDID" "$KOK/ios/Tinux/Tinux.entitlements" "$G" "$G/kimlikler"); then
    YOL=imza; echo "   $(echo "$SECIM" | cut -f3) → imzasız derle, burada imzala"
  else
    YOL=xcode; echo "   $SECIM"
    echo "   → Xcode yönetilen profili oluşturacak: tek Release derlemesi (-allowProvisioningUpdates)"
    xcode_yolu_hazir
  fi
fi

# --- 4. paket (HEAD, Release) ---------------------------------------------------------------------------------
echo "== paket"
TINUX_IOS_PAKET=$G/paket.tar.gz TINUX_DERLEME=$([ "$YOL" = imza ] && echo 1 || echo 0) bash "$KOK/ios/tools/telefon-paketi.sh"
mkdir -p "$G/kur" && tar -xzf "$G/paket.tar.gz" -C "$G/kur"
SURUM=$(cat "$G/kur/ios/SURUM")

# --- 5. imza + yükleme (telefona-kur.sh: profil seçimi, imza, doğrulama, yeniden denemeli yükleme) -----------------
ONCE=
if [ -z "${TINUX_CIHAZ_UDID:-}" ]; then
  xcrun devicectl device info apps --device "$CIHAZ" --bundle-id "$PAKET" --json-output "$G/once.json" >/dev/null 2>&1 || true
  ONCE=$(python3 -c 'import json,sys
try: print(json.load(open(sys.argv[1]))["result"]["apps"][0]["url"])
except Exception: pass' "$G/once.json")
fi
TINUX_CIHAZ=$CIHAZ TINUX_DERLE=$([ "$YOL" = xcode ] && echo 1 || echo 0) \
  bash "$G/kur/ios/tools/telefona-kur.sh"
if [ -n "${TINUX_CIHAZ_UDID:-}" ]; then echo "kuru sınama tamam ($SURUM): imzalandı, yüklenmedi."; exit 0; fi

# --- 6. telefonda doğrulama (yükleme satırına güvenme) --------------------------------------------------------
echo "== doğrulama"
xcrun devicectl device info apps --device "$CIHAZ" --bundle-id "$PAKET" --json-output "$G/sonra.json" >/dev/null 2>&1 \
  || dur 1 "kurulumdan sonra telefondaki uygulamalar okunamadı (devicectl device info apps)."
read -r VAR SURUMU URL < <(python3 -c 'import json,sys
a = [x for x in json.load(open(sys.argv[1]))["result"]["apps"] if x.get("bundleIdentifier") == sys.argv[2]]
print("1", (a[0].get("version","?") + "/" + a[0].get("bundleVersion","?")), a[0].get("url","-")) if a else print("0 - -")' "$G/sonra.json" "$PAKET")
[ "$VAR" = 1 ] || dur 1 "yükleme bitti dedi ama $PAKET telefonda listelenmiyor."
echo "   $PAKET telefonda · sürüm $SURUMU"
if [ -n "$ONCE" ] && [ "$ONCE" = "$URL" ]; then
  echo "   uyarı: uygulama paketi yeri kurulumdan önceki ile aynı; yeni kopyanın yazıldığı doğrulanamadı." >&2
elif [ -n "$ONCE" ]; then
  echo "   paket yeri değişti: yeni kopya yazıldı"
fi
echo "kuruldu: Tinux $SURUM → $AD ($([ "$YOL" = imza ] && echo 'burada imzalandı' || echo 'Xcode yönetilen profiliyle derlendi'))"
