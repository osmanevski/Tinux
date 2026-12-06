#!/bin/bash
# Uygulama içi tailnet'li (TailscaleKit) projeyi depodakinden ayrı bir yere üretir:
#   ios/build.noindex/tailscale/Tinux.xcodeproj   (git dışı; depodaki Tinux.xcodeproj çerçevesiz kalır)
# Önce: tools/tailscalekit-yap.sh (Go + Xcode). Yolu basar.
set -euo pipefail
IOS=$(cd "$(dirname "$0")/.." && pwd)
[ -d "$IOS/Vendor/TailscaleKit.xcframework" ] || { echo "TailscaleKit yok: önce tools/tailscalekit-yap.sh" >&2; exit 1; }
cd "$IOS"
mkdir -p build.noindex/tailscale
TINUX_TAILSCALE=1 TINUX_KOK=../../ xcodegen generate -q --project build.noindex/tailscale
echo "$IOS/build.noindex/tailscale/Tinux.xcodeproj"
