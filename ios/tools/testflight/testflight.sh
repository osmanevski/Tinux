#!/bin/bash
# Tinux iOS — imzalı Release arşivi + TestFlight yüklemesi (imzalayan Mac'in kendi terminalinde; tek komut):
#
#   bash ios/tools/testflight/testflight.sh               denetle, arşivle, imzala, yükle, durumu sor
#   bash ios/tools/testflight/testflight.sh --denetim     yalnız ön koşulları denetle (derleme yok)
#   bash ios/tools/testflight/testflight.sh --kuru        ön koşullar + imzasız Release arşivi (imza/yükleme yok)
#   bash ios/tools/testflight/testflight.sh --yuklemeden  arşivle + imzala + doğrula; yükleme yok
#   bash ios/tools/testflight/testflight.sh --durum       son yüklenen yapının App Store Connect durumu
#
# Kişisel değerler betikte değil; ortamdan ya da ios/yerel.xcconfig'ten (bkz. yerel.xcconfig.example):
#   DEVELOPMENT_TEAM, PRODUCT_BUNDLE_IDENTIFIER   takım ve paket kimliği
#   TINUX_ASC_ENV        App Store Connect API anahtarı ortam dosyası (KEY_ID, ISSUER_ID, KEY_PATH)
# Dağıtım kimliği arama listesindeki zincirlerden SHA-1 ile seçilir: özel anahtarı şu an kullanılabilen,
# en yeni önce (kilitli zincirdeki aynı adlı sertifika atlanır; seçim ve nedeni yazılır).
# API anahtarı yalnız okumak (paket kimliği, kayıt, profil, yapı numarası) ve yüklemek için kullanılır;
# hiçbir şey oluşturmaz. Paket kimliği ve uygulama kaydı yoksa yapılacak elle adımları yazıp durur.
# Profil: elle açılmış etkin bir App Store profili (bu paket + bu dağıtım sertifikası) varsa o; yoksa
# otomatik imza (-allowProvisioningUpdates, Xcode'da girili hesap) ve Xcode yönetilen profili kendisi açar.
# Anahtar zinciri kilidini açmaz, parola okumaz: ssh'ta kilitliyse Mac'in kendi terminalinden çalıştırılır.
#
# Yapı numarası: App Store Connect'teki en büyük yapı + 1 (project.yml'deki değer taban).
# Uygulama içi tailnet (TailscaleKit; telefonda sınanan yapı) varsayılan olarak GİRER. WireGuard'ın
# şifrelemesi iOS'unki değil (Go'da standart algoritmalar). ITSAppUsesNonExemptEncryption yazılmaz: YES
# yazılsa App Store Connect uyum belgesinden gelen ITSEncryptionExportComplianceCode ister (90592); anahtar
# yokken her yapıda soruyu arayüzde sorar (cevap: standart algoritmalar, iOS'unkine ek olarak; Fransa: hayır).
# TINUX_TAILSCALE=0: tailnet'siz; o zaman yalnız iOS şifrelemesi (CryptoKit) → NO.
# Dağıtım kimliği SHA-1 ile seçilir (sertifika adında Ç/İ var). Yeniden imza: codesign varsayılan
# gereksinime adı NFD yazar, sertifikada NFC → "Invalid Signature"; gereksinim takım kimliğine (OU) bağlanır.
set -euo pipefail
cd "$(dirname "$0")/../.."   # ios/
KIP=${1:-}
# Çalışma kopyasında (git worktree) git dışı yerel.xcconfig ve TailscaleKit yoksa ana kopyadakilere bağlanır.
ANA=$(dirname "$(git rev-parse --path-format=absolute --git-common-dir)")
if [ ! -e yerel.xcconfig ] && [ -z "${TINUX_YEREL:-}" ] && [ -f "$ANA/ios/yerel.xcconfig" ]; then
  ln -s "$ANA/ios/yerel.xcconfig" yerel.xcconfig
fi
if [ ! -e Vendor/TailscaleKit.xcframework ] && [ -d "$ANA/ios/Vendor/TailscaleKit.xcframework" ]; then
  mkdir -p Vendor && ln -s "$ANA/ios/Vendor/TailscaleKit.xcframework" Vendor/TailscaleKit.xcframework
fi
. tools/yerel.sh
. tools/kurulum-ortak.sh
TEAM=$(yerel_deger DEVELOPMENT_TEAM)
BID=$(yerel_deger PRODUCT_BUNDLE_IDENTIFIER app.tinux.ios)
ASC_ENV=$(yerel_deger TINUX_ASC_ENV)
ASC=tools/testflight/asc.py
KOMUT="bash $(pwd)/tools/testflight/testflight.sh"
[ -n "$TEAM" ] || { echo "DEVELOPMENT_TEAM yok (ios/yerel.xcconfig ya da ortam)" >&2; exit 1; }
[ -f "$ASC_ENV" ] || { echo "TINUX_ASC_ENV dosyası yok: '$ASC_ENV'" >&2; exit 1; }
SURUM=$(awk -F'"' '/MARKETING_VERSION:/{print $2; exit}' project.yml)
TABAN=$(awk -F'"' '/CURRENT_PROJECT_VERSION:/{print $2; exit}' project.yml)
[ -n "$SURUM" ] && [ -n "$TABAN" ] || { echo "project.yml'de sürüm/yapı okunamadı" >&2; exit 1; }
set -a; source "$ASC_ENV"; set +a
: "${KEY_ID:?$ASC_ENV}" "${ISSUER_ID:?$ASC_ENV}" "${KEY_PATH:?$ASC_ENV}"
KEY_PATH=${KEY_PATH/#\~/$HOME}
asc() { python3 -I "$ASC" "$@"; }
# App Store Connect'in sık reddettiği Info.plist/paket kusurları (yüklemeden önce, yerelde).
plist_denetle() {
  local app=$1
  otool -L "$app/Tinux" | grep -oE '/System/Library/Frameworks/[A-Za-z]+' | sed 's|.*/||' | sort -u > "$B/cerceveler.txt"
  TS=$TS python3 - "$app" "$B/cerceveler.txt" <<'PY2'
import os, plistlib, re, sys
app, cf = sys.argv[1], set(open(sys.argv[2]).read().split())
p = plistlib.load(open(os.path.join(app, "Info.plist"), "rb"))
hata, uyari = [], []
aile = p.get("UIDeviceFamily", [])
yon = set(p.get("UISupportedInterfaceOrientations", []))
if 2 in aile:
    ipad = set(p.get("UISupportedInterfaceOrientations~ipad", yon))
    if len(ipad) < 4 and not p.get("UIRequiresFullScreen"):
        hata.append(f"UIDeviceFamily {aile} iPad içeriyor ama iPad yönleri 4 değil (90474): TARGETED_DEVICE_FAMILY=1 ya da dört yön")
if not (p.get("UILaunchScreen") is not None or p.get("UILaunchStoryboardName")):
    hata.append("açılış ekranı yok (UILaunchScreen / UILaunchStoryboardName)")
simge = p.get("CFBundleIconName") or p.get("CFBundleIcons", {}).get("CFBundlePrimaryIcon", {}).get("CFBundleIconName")
if not simge or not os.path.exists(os.path.join(app, "Assets.car")):
    hata.append("simge yok (CFBundleIconName + Assets.car)")
for k in ("CFBundleShortVersionString", "CFBundleVersion"):
    if not re.fullmatch(r"\d+(\.\d+){0,2}", str(p.get(k, ""))): hata.append(f"{k} geçersiz: {p.get(k)!r}")
sifre = p.get("ITSAppUsesNonExemptEncryption")
if os.environ.get("TS") == "1":
    if sifre is not None: hata.append(f"tailnet'li yapıda ITSAppUsesNonExemptEncryption olmamalı ({sifre}); YES + uyum kodu yoksa 90592")
elif sifre is not False: hata.append(f"tailnet'siz yapıda ITSAppUsesNonExemptEncryption NO olmalı ({sifre})")
if p.get("ITSAppUsesNonExemptEncryption") and not p.get("ITSEncryptionExportComplianceCode"):
    hata.append("ITSAppUsesNonExemptEncryption YES ama ITSEncryptionExportComplianceCode yok (90592)")
if not p.get("MinimumOSVersion"): hata.append("MinimumOSVersion yok")
amac = {"VisionKit": "NSCameraUsageDescription", "AVFoundation": "NSCameraUsageDescription",
        "Contacts": "NSContactsUsageDescription", "CoreLocation": "NSLocationWhenInUseUsageDescription",
        "EventKit": "NSCalendarsFullAccessUsageDescription", "CoreBluetooth": "NSBluetoothAlwaysUsageDescription",
        "Speech": "NSSpeechRecognitionUsageDescription", "CoreMotion": "NSMotionUsageDescription",
        "LocalAuthentication": "NSFaceIDUsageDescription", "HealthKit": "NSHealthShareUsageDescription"}
for f, k in amac.items():
    if f in cf and not p.get(k): hata.append(f"{f} bağlı ama {k} yok (ITMS-90683)")
if "Photos" in cf and not p.get("NSPhotoLibraryUsageDescription"):
    uyari.append("Photos bağlı, NSPhotoLibraryUsageDescription yok (PhotosPicker izin istemez; Apple sorarsa ekle)")
print(f"   plist: aile {aile}, yönler {len(yon)}, sürüm {p.get('CFBundleShortVersionString')} ({p.get('CFBundleVersion')}), "
      f"şifreleme anahtarı {p.get('ITSAppUsesNonExemptEncryption', 'yok')}, iOS ≥ {p.get('MinimumOSVersion')}")
for u in uyari: print("   uyarı:", u)
for h in hata: print("   HATA:", h)
sys.exit(1 if hata else 0)
PY2
}
TS=${TINUX_TAILSCALE:-1}
if [ "$TS" = 1 ] && [ ! -d Vendor/TailscaleKit.xcframework ]; then
  echo "TailscaleKit yok (ios/Vendor): tools/tailscalekit-yap.sh ya da TINUX_TAILSCALE=0 (tailnet'siz)" >&2; exit 1
fi
echo "Tinux iOS → TestFlight · $BID · $SURUM · $(git rev-parse --short HEAD) · tailnet $([ "$TS" = 1 ] && echo var || echo yok)"

if [ "$KIP" = --durum ]; then
  y=$(asc sonyapi "$BID"); echo "$SURUM ($y): $(asc durum "$BID" "$SURUM" "$y")"; exit 0
fi

# --- 1. ön koşullar (hepsi birden; eksikler elle adım) ----------------------------------------------------
echo "== ön koşullar"
B=build/testflight; rm -rf "$B"; mkdir -p "$B"
EKSIK=() IMZA=otomatik
# Dağıtım kimliği SHA-1 ile seçilir (aynı adlı birden çok sertifika olabilir): özel anahtarı şu an
# kullanılabilen, en yeni önce. Kilitli zincirdeki (ör. parolası bilinmeyen imza zinciri) atlanır.
security find-identity -v -p codesigning > "$B/kimlikler.txt" 2>&1 || true
security find-certificate -a -c "Apple Distribution" -Z > "$B/sert.txt" 2>/dev/null || true
security find-certificate -a -c "Apple Distribution" -Z -p > "$B/sert.pem" 2>/dev/null || true
python3 - "$B" > "$B/adaylar.tsv" <<'PY2'
import re, subprocess, sys, os
b = sys.argv[1]
kimlik = {}
for s in open(os.path.join(b, "kimlikler.txt"), errors="replace"):
    m = re.match(r'\s*\d+\)\s+([0-9A-F]{40})\s+"(Apple Distribution:[^"]*)"', s)
    if m: kimlik[m.group(1)] = m.group(2)
zincir, sha = {}, None
for s in open(os.path.join(b, "sert.txt"), errors="replace"):
    m = re.match(r'SHA-1 hash: ([0-9A-F]{40})', s)
    if m: sha = m.group(1)
    m = re.match(r'keychain: "(.*)"', s)
    if m and sha: zincir.setdefault(sha, os.path.basename(m.group(1)).replace(".keychain-db", ""))
tarih, ham = {}, open(os.path.join(b, "sert.pem"), errors="replace").read()
for sha, pem in re.findall(r'SHA-1 hash: ([0-9A-F]{40})\n(-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----)', ham, re.S):
    out = subprocess.run(["openssl", "x509", "-noout", "-startdate", "-dateopt", "iso_8601"], input=pem.encode(),
                         capture_output=True).stdout.decode()
    if not out:
        out = subprocess.run(["openssl", "x509", "-noout", "-startdate"], input=pem.encode(), capture_output=True).stdout.decode()
    tarih[sha] = out.split("=", 1)[-1].strip()
def anahtar(sha):
    import email.utils, datetime
    t = tarih.get(sha, "")
    for f in ("%Y-%m-%d %H:%M:%SZ", "%b %d %H:%M:%S %Y GMT"):
        try: return datetime.datetime.strptime(t.replace("  ", " "), f)
        except ValueError: pass
    return datetime.datetime.min
for sha in sorted(kimlik, key=anahtar, reverse=True):
    print(f"{sha}\t{zincir.get(sha, '?')}\t{anahtar(sha):%Y-%m-%d}\t{kimlik[sha]}")
PY2
DAGITIM= GIRIS_KILITLI=
while IFS=$'\t' read -r sha zn tarih ad; do
  [ -n "$sha" ] || continue
  cp /usr/bin/true "$B/deneme"
  if [ -z "$DAGITIM" ] && out=$(codesign --force --sign "$sha" --timestamp=none "$B/deneme" 2>&1); then
    DAGITIM=$sha; echo "   dağıtım: ${sha:0:8}… ($zn zinciri, $tarih) · SEÇİLDİ: özel anahtarı şu an kullanılabiliyor, en yeni kullanılabilen"
  elif [ -n "$DAGITIM" ]; then
    echo "   dağıtım: ${sha:0:8}… ($zn zinciri, $tarih) · seçilmedi: daha yeni/kullanılabilir olan var"
  else
    echo "   dağıtım: ${sha:0:8}… ($zn zinciri, $tarih) · kullanılamıyor: $(echo "$out" | tail -1 | sed 's/.*: //') (zincir kilitli ya da izin yok)"
    [ "$zn" = login ] && GIRIS_KILITLI=1
  fi
done < "$B/adaylar.tsv"
if [ -z "$DAGITIM" ]; then
  [ -n "$GIRIS_KILITLI" ] && [ "$KIP" != --kuru ] && \
    EKSIK+=("Giriş zincirindeki Apple Distribution anahtarı bu oturumdan kullanılamıyor (ssh'ta zincir kilitli): betiği bu Mac'in kendi terminalinden çalıştır.")
  [ -n "$GIRIS_KILITLI" ] || EKSIK+=("Kullanılabilir Apple Distribution kimliği yok (varsa kilitli bir zincirde): Bu Mac'te Xcode → Ayarlar → Hesaplar → Sertifikaları Yönet (Manage Certificates) → + → Apple Distribution. Yeni sertifika giriş zincirine düşer; betik onu kendisi seçer.")
fi
if [ "$(asc bundle "$BID")" != VAR ]; then
  EKSIK+=("Paket kimliği kayıtlı değil: developer.apple.com > Certificates, IDs & Profiles > Identifiers > + > App IDs > App, Explicit: $BID (ek yetenek gerekmez).")
elif [ -n "$DAGITIM" ] && asc profil "$BID" "$DAGITIM" "$B/AppStore.mobileprovision" 2> "$B/profil.txt"; then
  IMZA=elle; sed 's/^/   /' "$B/profil.txt"
fi
if [ "$(asc uygulama "$BID")" = YOK ]; then
  EKSIK+=("App Store Connect'te uygulama kaydı yok: appstoreconnect.apple.com > Uygulamalar > + > Yeni Uygulama; iOS, ad Tinux (alınmışsa başka ad), paket kimliği $BID, SKU ör. tinux-ios.")
fi
if [ "$IMZA" = otomatik ]; then
  HESAP=$(defaults export com.apple.dt.Xcode - 2>/dev/null | python3 -c '
import plistlib, sys
try: print(len(plistlib.loads(sys.stdin.buffer.read())["DVTDeveloperAccountManagerAppleIDLists"]["IDE.Identifiers.Prod"]))
except Exception: print("?")' 2>/dev/null || echo "?")
  [ "$HESAP" = 0 ] && EKSIK+=("Xcode'da hesap yok (App Store profilini Xcode açacak): Xcode > Ayarlar > Hesaplar > + (takım $TEAM).")
  echo "   profil: elle açılmış App Store profili yok → otomatik imza, Xcode yönetilen profili açar (-allowProvisioningUpdates)"
fi
if [ ${#EKSIK[@]} -gt 0 ]; then
  echo "" >&2; echo "$([ "$KIP" = --kuru ] && echo "EKSİK (--kuru yine de imzasız arşivler)" || echo DURDU): elle yapılması gerekenler (sırayla):" >&2
  i=1; for e in "${EKSIK[@]}"; do echo "  $i) $e" >&2; i=$((i + 1)); done
  echo "Sonra, bu Mac'in kendi terminalinde: $KOMUT" >&2
  [ "$KIP" = --kuru ] || exit 20
fi
SON=$(asc sonyapi "$BID" 2>/dev/null || echo 0)
YAPI=$(( (SON > TABAN ? SON : TABAN) + 1 ))
echo "   dağıtım kimliği ${DAGITIM:0:8}… · $([ ${#EKSIK[@]} -gt 0 ] && echo "eksikler yukarıda" || echo "paket kimliği ve uygulama kaydı var") · imza $IMZA · yapı $YAPI (App Store Connect'teki en büyük: $SON)"

# Otomatik imzada Xcode hesabın belirtecini ve geliştirme anahtarını giriş zincirinden okur.
if [ "$KIP" != --kuru ] && [ "$IMZA" = otomatik ] && ! out=$(security show-keychain-info ~/Library/Keychains/login.keychain-db 2>&1); then
  echo "$out" >&2
  anahtarlik_ipucu "$out" || true
  echo "" >&2; echo "DURDU: giriş anahtar zinciri bu oturumda kilitli. Bu Mac'in kendi terminalinde tek komut:" >&2
  echo "  $KOMUT" >&2
  exit 12
fi
[ "$KIP" = --denetim ] && { echo "--denetim: ön koşullar tamam, derleme yapılmadı"; exit 0; }

# --- 2. arşiv (Release) ----------------------------------------------------------------------------------
echo "== arşiv"
if [ "$TS" = 1 ]; then PROJE=$(tools/proje-tailscale.sh); else TINUX_TAILSCALE= TINUX_KOK= xcodegen generate -q; PROJE=Tinux.xcodeproj; fi
# TINUX_GECIS_VARSAYILAN boş: kişisel makine/kullanıcı adı mağaza yapısına girmesin.
ORTAK=(-project "$PROJE" -scheme Tinux -configuration Release -destination 'generic/platform=iOS'
       -archivePath "$B/Tinux.xcarchive" -derivedDataPath build/dd-yayin -skipPackagePluginValidation -skipMacroValidation
       DEVELOPMENT_TEAM="$TEAM" CURRENT_PROJECT_VERSION="$YAPI" TINUX_GECIS_VARSAYILAN=)
if [ "$KIP" = --kuru ]; then
  IMZA_EK=(CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=)
elif [ "$IMZA" = elle ]; then
  UUID=$(python3 -c 'import plistlib,sys;h=open(sys.argv[1],"rb").read();print(plistlib.loads(h[h.index(b"<?xml"):h.index(b"</plist>")+8])["UUID"])' "$B/AppStore.mobileprovision")
  PD=~/Library/MobileDevice/Provisioning\ Profiles; mkdir -p "$PD"; cp "$B/AppStore.mobileprovision" "$PD/$UUID.mobileprovision"
  IMZA_EK=(CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$DAGITIM" TINUX_PROFIL="$UUID")
else
  IMZA_EK=(CODE_SIGN_STYLE=Automatic -allowProvisioningUpdates)
fi
nice -n 10 xcodebuild "${ORTAK[@]}" "${IMZA_EK[@]}" archive > "$B/arsiv.log" 2>&1 \
  || { grep -E '^.{0,400}error:' "$B/arsiv.log" | sort -u | head -20; anahtarlik_ipucu "$(cat "$B/arsiv.log")" || true
       echo "arşiv başarısız: $B/arsiv.log" >&2; exit 1; }
grep -q 'ARCHIVE SUCCEEDED' "$B/arsiv.log"
AAPP="$B/Tinux.xcarchive/Products/Applications/Tinux.app"
ABID=$(plutil -extract CFBundleIdentifier raw "$AAPP/Info.plist")
[ "$ABID" = "$BID" ] || { echo "arşivdeki paket kimliği $ABID, beklenen $BID: ios/yerel.xcconfig'e PRODUCT_BUNDLE_IDENTIFIER yaz" >&2; exit 1; }
if [ "$KIP" = --kuru ]; then
  echo "   arşiv tamam (imzasız) · yapı $(plutil -extract CFBundleVersion raw "$AAPP/Info.plist") · çerçeveler: $(ls "$AAPP/Frameworks" 2>/dev/null | tr '\n' ' ')"
  echo "   ITSAppUsesNonExemptEncryption (yeniden imzada): $([ "$TS" = 1 ] && echo "yazılmaz" || echo NO) · TinuxGecisVarsayilan='$(plutil -extract TinuxGecisVarsayilan raw "$AAPP/Info.plist" 2>/dev/null)'"
  # Yeniden imzadaki şifreleme anahtarı ayarı imzasız arşive de uygulanır (atılacak kopya).
  [ "$TS" = 1 ] || plutil -replace ITSAppUsesNonExemptEncryption -bool NO "$AAPP/Info.plist"
  plist_denetle "$AAPP" || { echo "plist denetimi başarısız" >&2; exit 1; }
  echo "--kuru: imza, dışa aktarım ve yükleme yapılmadı"; exit 0
fi

# --- 3. dışa aktarım + yeniden imza ----------------------------------------------------------------------
echo "== dışa aktarım"
if [ "$IMZA" = elle ]; then
  IMZA_PLIST="<key>signingStyle</key><string>manual</string><key>signingCertificate</key><string>$DAGITIM</string>
<key>provisioningProfiles</key><dict><key>$BID</key><string>$UUID</string></dict>"
  DISARI_EK=()
else
  # Dağıtım sertifikası SHA-1 ile verilir: otomatik imza kilitli zincirdeki aynı adlıya düşmesin.
  IMZA_PLIST="<key>signingStyle</key><string>automatic</string><key>signingCertificate</key><string>$DAGITIM</string>"
  DISARI_EK=(-allowProvisioningUpdates)
fi
cat > "$B/Export.plist" <<P
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>method</key><string>app-store-connect</string><key>destination</key><string>export</string>
<key>teamID</key><string>$TEAM</string>$IMZA_PLIST
<key>uploadSymbols</key><true/><key>manageAppVersionAndBuildNumber</key><false/></dict></plist>
P
xcodebuild -exportArchive -archivePath "$B/Tinux.xcarchive" -exportOptionsPlist "$B/Export.plist" -exportPath "$B/disari" \
  ${DISARI_EK[@]+"${DISARI_EK[@]}"} > "$B/disari.log" 2>&1 \
  || { grep -iE 'error' "$B/disari.log" | head -20; anahtarlik_ipucu "$(cat "$B/disari.log")" || true
       echo "dışa aktarım başarısız: $B/disari.log" >&2; exit 1; }

echo "== yeniden imza (önce çerçeveler, sonra uygulama; gereksinim takım kimliğiyle)"
mkdir "$B/yeniden" && (cd "$B/yeniden" && unzip -q ../disari/Tinux.ipa)
APP="$B/yeniden/Payload/Tinux.app"
if [ "$TS" = 1 ]; then plutil -remove ITSAppUsesNonExemptEncryption "$APP/Info.plist" 2>/dev/null || true
else plutil -replace ITSAppUsesNonExemptEncryption -bool NO "$APP/Info.plist"; fi
for fw in "$APP"/Frameworks/*.framework; do
  [ -d "$fw" ] || continue
  fbid=$(plutil -extract CFBundleIdentifier raw "$fw/Info.plist")
  codesign -f -s "$DAGITIM" --timestamp \
    -r="designated => anchor apple generic and identifier \"$fbid\" and certificate leaf[subject.OU] = \"$TEAM\"" "$fw"
done
codesign -d --entitlements :- "$APP" > "$B/ent.plist" 2>/dev/null
codesign -f -s "$DAGITIM" --timestamp --entitlements "$B/ent.plist" \
  -r="designated => anchor apple generic and identifier \"$BID\" and certificate leaf[subject.OU] = \"$TEAM\"" "$APP"
codesign --verify --deep --strict "$APP"
codesign -d -r- "$APP" 2>&1 | grep -q "leaf\[subject.OU\] = \"$TEAM\"" || { echo "gereksinim takım kimliğine bağlanmadı" >&2; exit 1; }
[ "$(plutil -extract CFBundleVersion raw "$APP/Info.plist")" = "$YAPI" ] || { echo "ipa'daki yapı $YAPI değil" >&2; exit 1; }
echo "   şifreleme beyanı: ITSAppUsesNonExemptEncryption=$(plutil -extract ITSAppUsesNonExemptEncryption raw "$APP/Info.plist" 2>/dev/null || echo "yok (App Store Connect soracak)")"
IPA="$B/Tinux-$SURUM-$YAPI.ipa"; (cd "$B/yeniden" && zip -qry "../$(basename "$IPA")" .)
echo "ipa: $IPA ($(du -h "$IPA" | cut -f1))"
plist_denetle "$APP" || { echo "plist denetimi başarısız; yüklenmedi" >&2; exit 1; }
[ "$(plutil -extract get-task-allow raw "$B/ent.plist" 2>/dev/null || echo false)" = false ] \
  || { echo "get-task-allow açık (geliştirme imzası): dağıtım profiliyle dışa aktarılmamış" >&2; exit 1; }

echo "== doğrulama (App Store Connect, yüklemeden)"
if ! xcrun altool --validate-app -f "$IPA" -t ios --apiKey "$KEY_ID" --apiIssuer "$ISSUER_ID" > "$B/dogrulama.log" 2>&1 \
   || ! grep -qiE 'VALIDATION SUCCEEDED|No errors validating' "$B/dogrulama.log"; then
  grep -E '^.{0,600}(rror|code :|NSLocalizedFailureReason|message)' "$B/dogrulama.log" | sort -u | head -15
  echo "doğrulama başarısız: $B/dogrulama.log (yüklenmedi)" >&2; exit 1
fi
echo "   doğrulama tamam"
[ "$KIP" = --yuklemeden ] && { echo "--yuklemeden: yükleme yapılmadı"; exit 0; }

# --- 4. yükleme (altool; kuruluysa Transporter) ------------------------------------------------------------
echo "== yükleme"
if ! { xcrun altool --upload-app -f "$IPA" -t ios --apiKey "$KEY_ID" --apiIssuer "$ISSUER_ID" > "$B/yukleme.log" 2>&1 \
       && grep -qiE 'UPLOAD SUCCEEDED|No errors uploading' "$B/yukleme.log"; }; then
  echo "--- altool hatası (asıl hata bu):"
  grep -E '^.{0,600}(rror|code :|NSLocalizedFailureReason|message)' "$B/yukleme.log" | sort -u | head -15
  if [ -d /Applications/Transporter.app ]; then
    echo "   Transporter kurulu; onunla bir kez deneniyor"
    xcrun iTMSTransporter -m upload -assetFile "$IPA" -apiKey "$KEY_ID" -apiIssuer "$ISSUER_ID" -v informational \
      > "$B/transporter.log" 2>&1 || { tail -15 "$B/transporter.log"; echo "yükleme başarısız (altool ve Transporter)" >&2; exit 1; }
  else
    echo "yükleme başarısız: $B/yukleme.log (Transporter kurulu değil, denenmedi)" >&2; exit 1
  fi
fi
echo "yükleyici başarılı diyor; API'den doğrulama:"
[ "$TS" = 1 ] && echo "   App Store Connect bu yapı için şifreleme sorusunu soracak (TestFlight > yapı > Eksik Uyum):
   \"standart şifreleme algoritmaları, Apple'ın işletim sistemindekine ek olarak\" · Fransa'da dağıtım: hayır."
for i in 1 2 3 4 5 6 7 8 9 10; do d=$(asc durum "$BID" "$SURUM" "$YAPI"); echo "$(date +%H:%M:%S) $d"; [ "${d%% *}" = YOK ] || break; sleep 30; done
