#!/bin/bash
# Telefonun bağlı olduğu Mac'te (imza anahtar zincirini ister: ssh oturumunda önce kilidi açılmalı).
# Telefon derleme makinesine (Mac mini) bağlıysa bunun yerine tek komut: tools/mini-kur.sh
# Paket derleme makinesinde tools/telefon-paketi.sh ile yapılır; <makine> o makinenin ssh adı
# (yerel.xcconfig'teki TINUX_PAKET_SSH):
#   rm -rf ~/.cache/tinux-ios-kur && mkdir -p ~/.cache/tinux-ios-kur && \
#     ssh <makine> 'cat ~/.cache/tinux-ios-paket.tar.gz' | tar -xz -C ~/.cache/tinux-ios-kur && \
#     bash ~/.cache/tinux-ios-kur/ios/tools/telefona-kur.sh
#
# Derleme YOK: paketteki hazır (imzasız) uygulama, bu Mac'teki Xcode'un yönetilen geliştirme profiliyle
# (paket kimliği + takım + bu telefonun UDID'i, süresi geçmemiş) "Apple Development" kimliğiyle
# imzalanır ve yüklenir. Profil/kimlik yoksa ya da proje yetkileri profile uymuyorsa (yeni yetenek)
# nedenini yazıp eski yola düşer: burada Release derler (-allowProvisioningUpdates).
#   TINUX_CIHAZ=<ad ya da kimlik>  birden çok cihaz varsa hangisi (yoksa ilk bağlı iPhone)
#   TINUX_DERLE=1                  hazır uygulamayı kullanma, burada derle
# Sınama (kuru): TINUX_CIHAZ_UDID=<udid> (cihaz aranmaz, yüklenmez), TINUX_PROFIL_DIZINI=<dizin>,
#   TINUX_ANAHTARLIK=<anahtar zinciri>, TINUX_KIMLIK_TUMU=1 (güvenilmeyen kimlikler de),
#   TINUX_IMZALI_CIKTI=<yol> (imzalı uygulama oraya kopyalanır).
set -euo pipefail
cd "$(dirname "$0")/.."
. tools/yerel.sh
TEAM=$(yerel_deger DEVELOPMENT_TEAM)
[ -n "$TEAM" ] || { echo "takım yok: ios/yerel.xcconfig'e DEVELOPMENT_TEAM yaz" >&2; exit 1; }
echo "Tinux iOS kurulumu · sürüm $(cat SURUM 2>/dev/null || echo '?') · takım $TEAM · macOS $(sw_vers -productVersion) · Xcode $(xcodebuild -version 2>/dev/null | head -1 | cut -d' ' -f2)"

# --- telefon -----------------------------------------------------------------------------------------
. tools/kurulum-ortak.sh
CIHAZ= UDID=${TINUX_CIHAZ_UDID:-}
if [ -z "$UDID" ]; then
  echo "== telefon"
  telefon_bul "${TINUX_CIHAZ:-}" || { echo "bağlı iPhone bulunamadı (kilidi aç, kabloyu tak)" >&2; exit 1; }
  echo "   $AD · UDID $UDID"
fi

# --- eski yol: burada derle -------------------------------------------------------------------------------
derle_ve_kur() {
  echo "== hazır uygulama kullanılmıyor: $1"
  if [ -n "${TINUX_CIHAZ_UDID:-}" ]; then echo "== kuru sınama: burada derleme yoluna düşülecekti"; exit 4; fi
  echo "== bu Mac'te derleniyor (Release, otomatik imza)"
  local DD=~/.cache/tinux-ios-kur/dd
  mkdir -p "$(dirname "$DD")"
  # Hedef bu telefon: Xcode yönetilen profili oluştururken telefonu da takıma kaydedebilsin.
  # (Hesap Xcode'da girilmiş olmalı; App Store Connect anahtarı bilerek kullanılmaz.)
  xcodebuild -project Tinux.xcodeproj -scheme Tinux -configuration Release -destination "platform=iOS,id=$UDID" \
    -derivedDataPath "$DD" -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
    -skipPackagePluginValidation -skipMacroValidation build \
    > "$DD.log" 2>&1 || {
      grep -E 'error:' "$DD.log" | sort -u | head -20
      anahtarlik_ipucu "$(cat "$DD.log")" || true
      if grep -qiE 'No Accounts|No account for team|sign in|not signed in' "$DD.log"; then
        echo "Xcode'da hesap yok: Mac mini'de Xcode > Ayarlar > Hesaplar'dan Apple kimliğinle gir (takım $TEAM)." >&2
      fi
      echo "derleme başarısız: $DD.log" >&2; exit 1; }
  yukle "$DD/Build/Products/Release-iphoneos/Tinux.app"
  rm -rf "$DD"
  echo "kuruldu (burada derlendi). Önbellek silindi; kaynak ~/.cache/tinux-ios-kur'da kalır."
  exit 0
}

[ "${TINUX_DERLE:-0}" = 1 ] && derle_ve_kur "TINUX_DERLE=1"
[ -d hazir/Tinux.app ] || derle_ve_kur "pakette hazır uygulama yok (eski paket ya da TINUX_DERLEME=0)"
[ -d hazir/Tinux.app/PlugIns ] && derle_ve_kur "uygulamada uzantı var; bu betik yalnız çerçeveleri imzalar"
PAKET=$(cat hazir/PAKET_KIMLIGI 2>/dev/null || /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' hazir/Tinux.app/Info.plist)

# --- profil + kimlik + yetkiler -----------------------------------------------------------------------------
echo "== profil ($PAKET)"
I=$(mktemp -d); trap 'rm -rf "$I"' EXIT
# -v: yalnız geçerli (güvenilen) kimlikler. Kuru sınamada kendinden imzalı kimlik için TINUX_KIMLIK_TUMU=1.
security find-identity $([ "${TINUX_KIMLIK_TUMU:-0}" = 1 ] || echo -v) -p codesigning ${TINUX_ANAHTARLIK:+"$TINUX_ANAHTARLIK"} > "$I/kimlikler" 2>&1 || true
if ! SECIM=$(python3 tools/profil-sec.py "$TEAM" "$PAKET" "$UDID" Tinux/Tinux.entitlements "$I" "$I/kimlikler"); then
  derle_ve_kur "${SECIM:-profil seçimi başarısız}"
fi
IFS=$'\t' read -r PROFIL KIMLIK PBILGI KADI <<< "$SECIM"
echo "   profil: $PBILGI"
echo "   kimlik: ${KIMLIK:0:8}… ($KADI)"
echo "   yetkiler: $(/usr/libexec/PlistBuddy -c Print "$I/yetkiler.plist" | tr -s ' \n' ' ' | cut -c1-240)"

# --- imza (kimlik SHA-1 ile: addaki Türkçe harf eşleşmeyi bozmasın) -----------------------------------------
echo "== imza"
ditto hazir/Tinux.app "$I/Tinux.app"
APP=$I/Tinux.app
cp "$PROFIL" "$APP/embedded.mobileprovision"
KC=(); [ -n "${TINUX_ANAHTARLIK:-}" ] && KC=(--keychain "$TINUX_ANAHTARLIK")
imzala() {
  local out
  if ! out=$(codesign --force --sign "$KIMLIK" --timestamp=none ${KC[@]+"${KC[@]}"} "$@" 2>&1); then
    echo "$out" >&2
    anahtarlik_ipucu "$out" || true
    exit 1
  fi
}
if [ -d "$APP/Frameworks" ]; then
  while IFS= read -r -d '' f; do
    echo "   $(basename "$f")"; imzala "$f"
  done < <(find "$APP/Frameworks" -maxdepth 1 \( -name '*.framework' -o -name '*.dylib' \) -print0)
fi
echo "   Tinux.app"
imzala --entitlements "$I/yetkiler.plist" --generate-entitlement-der "$APP"
codesign --verify --deep --strict --verbose=2 "$APP" 2>&1 | sed 's/^/   /'
[ -n "${TINUX_IMZALI_CIKTI:-}" ] && { rm -rf "$TINUX_IMZALI_CIKTI"; ditto "$APP" "$TINUX_IMZALI_CIKTI"; }

yukle "$APP"
if [ -n "${TINUX_CIHAZ_UDID:-}" ]; then echo "kuru sınama tamam: imzalandı ve doğrulandı, yüklenmedi."
else echo "kuruldu (derleme yok: paketteki uygulama burada imzalandı)."; fi
