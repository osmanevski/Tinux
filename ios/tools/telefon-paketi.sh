#!/bin/bash
# Derleme makinesinde: telefona kurulum paketi → ~/.cache/tinux-ios-paket.tar.gz
# İçerik: HEAD'deki ios/ + tinux/ajan.py + tinux/okuma.py + tinux/oturum (git archive), varsa ios/yerel.xcconfig ve
# derlenmiş TailscaleKit.xcframework (kurulum yapılan Mac'te Go/xcodegen gerekmesin diye proje
# pakette üretilir). Kurulum: paketteki tools/telefona-kur.sh (başındaki komut).
# Derleme burada (derleme makinesinde) yapılır: Release, imzasız Tinux.app pakette ios/hazir/'da
# (dSYM yok). Telefonun bağlı olduğu Mac yalnız imzalayıp yükler (telefona-kur.sh).
#   TINUX_DERLEME=0    hazır uygulamasız paket (kurulum yapılan Mac derler)
#   TINUX_TAILSCALE=0  uygulama içi tailnet'siz paket (çerçeve olsa da)
#   TINUX_YEREL=<yol>  ios/yerel.xcconfig yerine bu dosya pakete girer
#   TINUX_TAILSCALEKIT=<yol>  ios/Vendor/TailscaleKit.xcframework yerine bu çerçeve
#   TINUX_IOS_PAKET=<yol>  çıktı (varsayılan ~/.cache/tinux-ios-paket.tar.gz)
set -euo pipefail
KOK=$(cd "$(dirname "$0")/../.." && pwd)
FW=${TINUX_TAILSCALEKIT:-$KOK/ios/Vendor/TailscaleKit.xcframework}
G=$(mktemp -d); trap 'rm -rf "$G"' EXIT
git -C "$KOK" archive HEAD ios tinux/ajan.py tinux/okuma.py tinux/oturum | tar -x -C "$G"
Y=${TINUX_YEREL:-$KOK/ios/yerel.xcconfig}
if [ -f "$Y" ]; then cp "$Y" "$G/ios/yerel.xcconfig"; fi
TS=
if [ "${TINUX_TAILSCALE:-1}" != 0 ] && [ -d "$FW" ]; then
  mkdir -p "$G/ios/Vendor" && cp -R "$FW" "$G/ios/Vendor/"
  TS=1
fi
(cd "$G/ios" && TINUX_TAILSCALE=$TS TINUX_KOK= xcodegen generate -q)
git -C "$KOK" rev-parse --short HEAD > "$G/ios/SURUM"
if [ "${TINUX_DERLEME:-1}" != 0 ]; then
  DD=$(mktemp -d); LOG=$DD.log
  echo "== derleme (Release, imzasız)"
  (cd "$G/ios" && xcodebuild -project Tinux.xcodeproj -scheme Tinux -configuration Release \
    -destination 'generic/platform=iOS' -derivedDataPath "$DD" \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= DEBUG_INFORMATION_FORMAT=dwarf \
    -skipPackagePluginValidation -skipMacroValidation build) > "$LOG" 2>&1 \
    || { grep -E 'error:' "$LOG" | sort -u | head -20; echo "derleme başarısız: $LOG" >&2; exit 1; }
  mkdir -p "$G/ios/hazir"
  ditto "$DD/Build/Products/Release-iphoneos/Tinux.app" "$G/ios/hazir/Tinux.app"
  find "$G/ios/hazir" -name '*.dSYM' -prune -exec rm -rf {} +
  # İmzada gereken: paket kimliği ve takım (yerel.xcconfig'ten derlemeye girenler).
  /usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$G/ios/hazir/Tinux.app/Info.plist" > "$G/ios/hazir/PAKET_KIMLIGI"
  rm -rf "$DD" "$LOG"
fi
OUT=${TINUX_IOS_PAKET:-$HOME/.cache/tinux-ios-paket.tar.gz}
mkdir -p "$(dirname "$OUT")"
COPYFILE_DISABLE=1 tar -czf "$OUT.tmp" -C "$G" ios tinux && mv "$OUT.tmp" "$OUT"
echo "paket: $OUT ($(du -h "$OUT" | cut -f1), $(cat "$G/ios/SURUM")$([ -n "$TS" ] && echo ', tailnet')$([ -d "$G/ios/hazir" ] && echo ', hazır uygulama'))"
