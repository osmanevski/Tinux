#!/bin/bash
# Tinux iOS — imzalı arşiv + TestFlight yüklemesi.
#
#   bash ios/tools/testflight/testflight.sh               arşivle, imzala, yükle, durumu bir kez sor
#   bash ios/tools/testflight/testflight.sh --yuklemeden  arşivle + imzala + doğrula; yükleme yok
#   bash ios/tools/testflight/testflight.sh --durum       project.yml'deki yapının App Store Connect durumu
#
# Kişisel değerler betikte değil; ortamdan ya da ios/yerel.xcconfig'ten (bkz. yerel.xcconfig.example):
#   DEVELOPMENT_TEAM, PRODUCT_BUNDLE_IDENTIFIER   takım ve paket kimliği
#   TINUX_ASC_ENV        App Store Connect API anahtarı ortam dosyası (KEY_ID, ISSUER_ID, KEY_PATH)
#   TINUX_IMZA_ZINCIRI   dağıtım sertifikasının anahtar zinciri (boşsa varsayılan arama listesi)
#   TINUX_IMZA_PAROLA    o zincirin parolasını tutan dosya (verilirse zincirin kilidi açılır)
# Ön koşul (bir kez): paket kimliği ve App Store Connect'te "Tinux" uygulama kaydı.
# Dağıtım kimliği zincirden SHA-1 ile seçilir (sertifika adında Ç/İ gibi harfler olabilir; ad kullanılmaz).
# Vendor/TailscaleKit.xcframework varsa arşiv uygulama içi tailnet'le yapılır (tools/proje-tailscale.sh).
# Yeniden imza: codesign varsayılan gereksinime adı NFD yazar, sertifikada NFC → "Invalid Signature";
# gereksinim takım kimliğine (OU) bağlanır.
set -euo pipefail
cd "$(dirname "$0")/../.."   # ios/
KIP=${1:-}
. tools/yerel.sh
TEAM=$(yerel_deger DEVELOPMENT_TEAM)
BID=$(yerel_deger PRODUCT_BUNDLE_IDENTIFIER app.tinux.ios)
ZINCIR=$(yerel_deger TINUX_IMZA_ZINCIRI)
PAROLA=$(yerel_deger TINUX_IMZA_PAROLA)
ASC_ENV=$(yerel_deger TINUX_ASC_ENV)
ASC=tools/testflight/asc.py
[ -n "$TEAM" ] || { echo "DEVELOPMENT_TEAM yok (ios/yerel.xcconfig ya da ortam)" >&2; exit 1; }
[ -f "$ASC_ENV" ] || { echo "TINUX_ASC_ENV dosyası yok: '$ASC_ENV'" >&2; exit 1; }

SURUM=$(awk -F'"' '/MARKETING_VERSION:/{print $2; exit}' project.yml)
YAPI=$(awk -F'"' '/CURRENT_PROJECT_VERSION:/{print $2; exit}' project.yml)
[ -n "$SURUM" ] && [ -n "$YAPI" ] || { echo "project.yml'de sürüm/yapı okunamadı" >&2; exit 1; }
set -a; source "$ASC_ENV"; set +a
: "${KEY_ID:?$ASC_ENV}" "${ISSUER_ID:?$ASC_ENV}" "${KEY_PATH:?$ASC_ENV}"
KEY_PATH=${KEY_PATH/#\~/$HOME}
asc() { python3 -I "$ASC" "$@"; }

if [ "$KIP" = --durum ]; then echo "$SURUM ($YAPI): $(asc durum "$BID" "$SURUM" "$YAPI")"; exit 0; fi
[ "$(asc uygulama "$BID")" != YOK ] || { echo "App Store Connect'te Tinux uygulama kaydı yok (API açamaz; elle aç)" >&2; exit 1; }
onceki=$(asc durum "$BID" "$SURUM" "$YAPI")
[ "$onceki" = YOK ] || { echo "$SURUM ($YAPI) zaten var ($onceki): project.yml'de yapıyı artır" >&2; exit 1; }

if [ -n "$ZINCIR" ] && [ -n "$PAROLA" ]; then
  security unlock-keychain -p "$(cat "$PAROLA")" "$ZINCIR"
  security set-keychain-settings -t 3600 "$ZINCIR"
fi
DAGITIM=$(security find-identity -v -p codesigning ${ZINCIR:+"$ZINCIR"} | awk '/Apple Distribution/{print $2; exit}')
ZINCIR_SECENEGI=(); XC_EK=()
if [ -n "$ZINCIR" ]; then ZINCIR_SECENEGI=(--keychain "$ZINCIR"); XC_EK=(OTHER_CODE_SIGN_FLAGS="--keychain $ZINCIR"); fi
[ -n "$DAGITIM" ] || { echo "Dağıtım kimliği zincirde yok" >&2; exit 1; }

B=build/testflight; rm -rf "$B"; mkdir -p "$B"
echo "== profil"
asc profil "$BID" "$DAGITIM" "$B/AppStore.mobileprovision" "Tinux App Store"
security cms -D -i "$B/AppStore.mobileprovision" > "$B/profil.plist"
UUID=$(plutil -extract UUID raw "$B/profil.plist")
PD=~/Library/MobileDevice/Provisioning\ Profiles; mkdir -p "$PD"; cp "$B/AppStore.mobileprovision" "$PD/$UUID.mobileprovision"

echo "== arşiv"
if [ -d Vendor/TailscaleKit.xcframework ]; then PROJE=$(tools/proje-tailscale.sh); else xcodegen generate -q; PROJE=Tinux.xcodeproj; fi
nice -n 10 xcodebuild -project "$PROJE" -scheme Tinux -configuration Release -destination 'generic/platform=iOS' \
  -archivePath "$B/Tinux.xcarchive" -derivedDataPath build/dd-yayin -skipPackagePluginValidation -skipMacroValidation \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$DAGITIM" TINUX_PROFIL="$UUID" DEVELOPMENT_TEAM="$TEAM" \
  ${XC_EK[@]+"${XC_EK[@]}"} archive > "$B/arsiv.log" 2>&1 \
  || { grep -E 'error:' "$B/arsiv.log" | sort -u | head -20; echo "arşiv başarısız: $B/arsiv.log" >&2; exit 1; }
grep -q 'ARCHIVE SUCCEEDED' "$B/arsiv.log"
# Paket kimliği yerel.xcconfig'ten gelir (komut satırında verilse paket hedeflerine de giderdi).
ABID=$(plutil -extract CFBundleIdentifier raw "$B/Tinux.xcarchive/Products/Applications/Tinux.app/Info.plist")
[ "$ABID" = "$BID" ] || { echo "arşivdeki paket kimliği $ABID, beklenen $BID: ios/yerel.xcconfig'e PRODUCT_BUNDLE_IDENTIFIER yaz" >&2; exit 1; }

echo "== dışa aktarım"
cat > "$B/Export.plist" <<P
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>method</key><string>app-store-connect</string><key>destination</key><string>export</string>
<key>teamID</key><string>$TEAM</string><key>signingStyle</key><string>manual</string>
<key>signingCertificate</key><string>$DAGITIM</string>
<key>provisioningProfiles</key><dict><key>$BID</key><string>$UUID</string></dict>
<key>uploadSymbols</key><true/><key>manageAppVersionAndBuildNumber</key><false/></dict></plist>
P
xcodebuild -exportArchive -archivePath "$B/Tinux.xcarchive" -exportOptionsPlist "$B/Export.plist" -exportPath "$B/disari" \
  > "$B/disari.log" 2>&1 || { grep -iE 'error' "$B/disari.log" | head -20; echo "dışa aktarım başarısız" >&2; exit 1; }

echo "== yeniden imza (önce çerçeveler, sonra uygulama)"
mkdir "$B/yeniden" && (cd "$B/yeniden" && unzip -q ../disari/Tinux.ipa)
APP="$B/yeniden/Payload/Tinux.app"
for fw in "$APP"/Frameworks/*.framework; do
  [ -d "$fw" ] || continue
  fbid=$(plutil -extract CFBundleIdentifier raw "$fw/Info.plist")
  codesign -f -s "$DAGITIM" ${ZINCIR_SECENEGI[@]+"${ZINCIR_SECENEGI[@]}"} --timestamp \
    -r="designated => anchor apple generic and identifier \"$fbid\" and certificate leaf[subject.OU] = \"$TEAM\"" "$fw"
done
codesign -d --entitlements :- "$APP" > "$B/ent.plist" 2>/dev/null
codesign -f -s "$DAGITIM" ${ZINCIR_SECENEGI[@]+"${ZINCIR_SECENEGI[@]}"} --timestamp --entitlements "$B/ent.plist" \
  -r="designated => anchor apple generic and identifier \"$BID\" and certificate leaf[subject.OU] = \"$TEAM\"" "$APP"
codesign --verify --deep --strict "$APP"
codesign -d -r- "$APP" 2>&1 | grep designated
[ "$(plutil -extract CFBundleVersion raw "$APP/Info.plist")" = "$YAPI" ] || { echo "ipa'daki yapı $YAPI değil" >&2; exit 1; }
IPA="$B/Tinux-$SURUM-$YAPI.ipa"; (cd "$B/yeniden" && zip -qry "../$(basename "$IPA")" .)
echo "ipa: $IPA ($(du -h "$IPA" | cut -f1))"
[ "$KIP" = --yuklemeden ] && { echo "--yuklemeden: yükleme yapılmadı"; exit 0; }

echo "== yükleme"
xcrun altool --upload-app -f "$IPA" -t ios --apiKey "$KEY_ID" --apiIssuer "$ISSUER_ID" > "$B/yukleme.log" 2>&1 || true
grep -qiE 'UPLOAD SUCCEEDED|No errors uploading' "$B/yukleme.log" || { tail -15 "$B/yukleme.log"; echo "yükleme başarısız" >&2; exit 1; }
echo "altool başarılı diyor; API'den doğrulama:"
for i in 1 2 3 4 5 6; do d=$(asc durum "$BID" "$SURUM" "$YAPI"); echo "$(date +%H:%M:%S) $d"; [ "${d%% *}" = YOK ] || break; sleep 30; done
