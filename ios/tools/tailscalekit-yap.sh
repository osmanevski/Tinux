#!/bin/bash
# TailscaleKit.xcframework'ü (tailscale/libtailscale, BSD-3) sabit bir commit'ten derler.
# Çıktı: ios/Vendor/TailscaleKit.xcframework (git'e girmez). Gerekenler: Xcode (iOS SDK) ve Go.
# İsteğe bağlıdır: uygulama onsuz da derlenir; varsa uygulama içi tailnet ayarı açılabilir
# (tailnet'e kendi düğümüyle katılır, VPN yuvası kullanmaz). Proje: tools/proje-tailscale.sh.
set -euo pipefail
COMMIT=${LIBTAILSCALE_COMMIT:-0f16785}   # "swift/TailscaleKit: update localAPI and samples for 1.104"
KAYNAK=${LIBTAILSCALE_KAYNAK:-https://github.com/tailscale/libtailscale.git}
IOS=$(cd "$(dirname "$0")/.." && pwd)
SRC=$IOS/build.noindex/libtailscale
OUT=$IOS/Vendor/TailscaleKit.xcframework
[ -d "$SRC/.git" ] || git clone -q "$KAYNAK" "$SRC"
git -C "$SRC" cat-file -e "$COMMIT^{commit}" 2>/dev/null || git -C "$SRC" fetch -q origin
git -C "$SRC" checkout -q "$COMMIT"
(cd "$SRC/swift" && GOTOOLCHAIN=auto make ios-fat)
mkdir -p "$IOS/Vendor"
rm -rf "$OUT"
cp -R "$SRC/swift/build/Build/Products/Release-iphonefat/TailscaleKit.xcframework" "$OUT"
echo "hazır: $OUT ($(git -C "$SRC" log -1 --format='%h %cs'))"
