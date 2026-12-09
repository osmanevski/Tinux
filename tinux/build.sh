#!/bin/bash
# Tinux — build the Ghostty fork, package it as Tinux, sign, optionally notarize, zip + DMG.
#
#   bash tinux/build.sh                 → tinux/dist/Tinux.app, Tinux.zip, Tinux.dmg
#
# Identity and signing come from the environment or from tinux/yerel.env (git-ignored; copy
# tinux/yerel.env.example). Without a signing identity the app is signed ad hoc (runs on the
# machine that built it; Gatekeeper on other Macs refuses it).
#
#   TINUX_BID             bundle id (default app.tinux.Tinux)
#   TINUX_TAKIM           Apple team id (Developer ID builds; designated requirement)
#   IMZA_KIMLIGI          signing identity: SHA-1 of the Developer ID Application certificate
#                         (names with non-ASCII letters break codesign's name lookup)
#   IMZA_ANAHTARLIK       keychain holding the identity and the notary profile (optional;
#                         empty = sign from the login keychain only)
#   IMZA_PAROLA_DOSYASI   file with that keychain's password (optional; unlocks it)
#   NOTER                 notarytool keychain profile; empty = no notarization
#   TINUX_ESKI_KIMLIK     previous bundle id whose preferences/browser data are copied once
#   KOMUT_ADI             CLI / socket folder name (default: tinux)
#   TINUX_DIST            output folder (default tinux/dist)
#   DMG=0                 skip the DMG
#
# Test build with its own bundle id and data (preferences, sockets, browser data stay apart):
#   TINUX_BID=app.tinux.deneme KOMUT_ADI=tinuxdeneme TINUX_DIST=/tmp/tinux-deneme NOTER= bash tinux/build.sh
set -euo pipefail
KOK="$(cd "$(dirname "$0")/.." && pwd)"
cd "$KOK"

# Local identity (not in git). Variables already set by the caller win (also when set empty).
if [ -f tinux/yerel.env ]; then
  while IFS='=' read -r k v; do
    [[ "$k" =~ ^[A-Z_][A-Z0-9_]*$ ]] || continue
    [ -n "${!k+x}" ] && continue
    v="${v%\"}"; v="${v#\"}"
    export "$k=${v/#\~/$HOME}"
  done < <(grep -v '^[[:space:]]*#' tinux/yerel.env)
fi

BID=${TINUX_BID:-app.tinux.Tinux}
TAKIM=${TINUX_TAKIM:-}
KIMLIK=${IMZA_KIMLIGI:-}
KC=${IMZA_ANAHTARLIK:-}
# codesign looks for the identity only in this keychain: with no IMZA_ANAHTARLIK the login
# keychain, so another keychain on the search list holding the same identity (possibly locked)
# is never touched.
IMZA_KC=${KC:-$HOME/Library/Keychains/login.keychain-db}
IMZA_KC=${IMZA_KC/#\~/$HOME}
KC_PAROLA=${IMZA_PAROLA_DOSYASI:-}
NOTER=${NOTER:-}
AD=Tinux
SURUM=$(tr -d '[:space:]' < tinux/VERSION)
# CLI name; the socket folder (~/.<name>/tarayici) and the app's constant derive from it.
KOMUT_ADI=${KOMUT_ADI:-$(echo "$AD" | tr "[:upper:]" "[:lower:]")}
OTURUM=${OTURUM_BETIGI:-tinux/oturum}
grep -q -- "--json" "$OTURUM" || { echo "oturum helper has no --json: $OTURUM" >&2; exit 1; }
if [ -z "$KIMLIK" ] && [ -n "$NOTER" ]; then echo "NOTER needs IMZA_KIMLIGI (Developer ID)" >&2; exit 1; fi

# 0) Kurulum kuralı (TINUX.md → Kurulum): kurulacak yapı (gerçek paket kimliği) yalnız `tinux`
#    dalından, temiz ağaçtan derlenir; worktree'si açık iş dallarının hepsi `tinux`'ta olmalı.
#    Deneme kimliği (TINUX_BID'de "deneme" geçer) denetlenmez. Bilerek geçmek için:
#    DAL_DENETIMI=0 (hepsi) ya da KALAN_DALLAR="dal1 dal2" (yalnız bu dalların eksiği kabul).
if [[ "$BID" != *deneme* ]] && [ "${DAL_DENETIMI:-1}" != 0 ]; then
  DAL=$(git symbolic-ref --short -q HEAD || echo "(ayrık HEAD)")
  [ "$DAL" = tinux ] || { echo "kurulum yapısı yalnız 'tinux' dalından derlenir (şu an: $DAL)" >&2; exit 1; }
  [ -z "$(git status --porcelain --untracked-files=no)" ] || {
    echo "commit'lenmemiş değişiklik var: kurulan yapının commit'i belirsiz olur" >&2; exit 1; }
  EKSIK=""
  while read -r ref; do
    d=${ref#refs/heads/}
    case " tinux main yayin ${KALAN_DALLAR:-} " in *" $d "*) continue ;; esac
    n=$(git rev-list --count "refs/heads/tinux..$ref" 2>/dev/null || echo 0)
    if [ "$n" != 0 ]; then EKSIK="$EKSIK $d($n)"; fi
  done < <(git worktree list --porcelain | sed -n 's/^branch //p')
  if [ -n "$EKSIK" ]; then
    echo "tinux'ta olmayan commit taşıyan açık iş dalları:$EKSIK" >&2
    echo "önce birleştir; bilerek dışarıda bırakılıyorsa KALAN_DALLAR=\"<dallar>\"" >&2
    exit 1
  fi
fi

# 1) libghostty (Zig; same minor version as minimum_zig_version in build.zig.zon)
zig build -Doptimize=ReleaseFast -Demit-macos-app=false

# 2) macOS app (clean environment so Nix etc. don't leak in; like macos/build.nu)
# The previous output is removed first: a failed compile must never be repackaged.
KAYNAK=macos/build/ReleaseLocal/Ghostty.app
rm -rf "$KAYNAK"
XLOG=$(mktemp -t tinux-xcodebuild)
XKOD=0
env -i HOME="$HOME" PATH=/usr/bin:/bin:/usr/sbin:/sbin xcodebuild \
  -project macos/Ghostty.xcodeproj -scheme Ghostty -configuration ReleaseLocal \
  SYMROOT="$KOK/macos/build" -derivedDataPath "$KOK/macos/build/DerivedData" build > "$XLOG" 2>&1 || XKOD=$?
grep -E "error:|warning: .*Tinux|BUILD (SUCCEEDED|FAILED)" "$XLOG" || true
if [ "$XKOD" != 0 ] || ! grep -q "BUILD SUCCEEDED" "$XLOG"; then
  echo "xcodebuild failed (exit $XKOD); full log: $XLOG" >&2; exit 1
fi
rm -f "$XLOG"
[ -x "$KAYNAK/Contents/MacOS/ghostty" ] || { echo "no build output" >&2; exit 1; }

# 3) Package as Tinux
DIST=${TINUX_DIST:-tinux/dist}
APP="$DIST/$AD.app"
ZIP="$DIST/$AD.zip"
DMGF="$DIST/$AD.dmg"
mkdir -p "$DIST"
rm -rf "$APP" "$ZIP" "$DMGF"
ditto "$KAYNAK" "$APP"
PL="$APP/Contents/Info.plist"
pb() { /usr/libexec/PlistBuddy -c "$1" "$PL" 2>/dev/null || true; }
pb "Set :CFBundleIdentifier $BID"
pb "Set :CFBundleName $AD"
pb "Set :CFBundleDisplayName $AD"
pb "Set :CFBundleIconFile $AD"
pb "Set :CFBundleShortVersionString $SURUM"
pb "Set :CFBundleVersion $(git rev-list --count HEAD)"
TABAN_ETIKET=$(git describe --tags --abbrev=0 --match 'v[0-9]*' 2>/dev/null || echo '?')
pb "Add :TinuxTaban string Ghostty $TABAN_ETIKET (MIT)"
# Base Ghostty version for the update marker (TinuxGhosttyTakip.swift; `tinux version`).
pb "Add :TinuxTabanSurum string ${TABAN_ETIKET#v}"
pb "Set :GhosttyCommit $(git rev-parse --short HEAD)"
pb "Add :NSHumanReadableCopyright string Tinux $SURUM, MIT. Based on Ghostty © Mitchell Hashimoto and Ghostty contributors, MIT."
if [ -n "${TINUX_ESKI_KIMLIK:-}" ]; then pb "Add :TinuxEskiKimlik string $TINUX_ESKI_KIMLIK"; fi
# Ghostty's update flow is off (the code doesn't start Sparkle either; see TinuxKenar.swift).
pb "Delete :SUPublicEDKey"
pb "Set :SUEnableAutomaticChecks false"
# Don't take over Ghostty's file types/services; the Dock tile plugin reads Ghostty's preferences.
pb "Delete :CFBundleDocumentTypes"
pb "Delete :NSServices"
pb "Delete :NSDockTilePlugIn"
# Tinux's own document type: the phone's pairing key (.tinuxkey; tinux/docs/pairing.md).
pb "Delete :UTImportedTypeDeclarations"
pb "Add :UTImportedTypeDeclarations array"
pb "Add :UTImportedTypeDeclarations:0 dict"
pb "Add :UTImportedTypeDeclarations:0:UTTypeIdentifier string app.tinux.phone-key"
pb "Add :UTImportedTypeDeclarations:0:UTTypeDescription string Tinux phone key"
pb "Add :UTImportedTypeDeclarations:0:UTTypeConformsTo array"
pb "Add :UTImportedTypeDeclarations:0:UTTypeConformsTo:0 string public.json"
pb "Add :UTImportedTypeDeclarations:0:UTTypeTagSpecification dict"
pb "Add :UTImportedTypeDeclarations:0:UTTypeTagSpecification:public.filename-extension array"
pb "Add :UTImportedTypeDeclarations:0:UTTypeTagSpecification:public.filename-extension:0 string tinuxkey"
pb "Add :CFBundleDocumentTypes array"
pb "Add :CFBundleDocumentTypes:0 dict"
pb "Add :CFBundleDocumentTypes:0:CFBundleTypeName string Tinux phone key"
pb "Add :CFBundleDocumentTypes:0:CFBundleTypeRole string Viewer"
pb "Add :CFBundleDocumentTypes:0:LSHandlerRank string Owner"
pb "Add :CFBundleDocumentTypes:0:LSItemContentTypes array"
pb "Add :CFBundleDocumentTypes:0:LSItemContentTypes:0 string app.tinux.phone-key"
# UI languages: English base, Turkish from Localizable.xcstrings. Listing them lets macOS
# pick Turkish when it is the user's preferred language.
pb "Delete :CFBundleLocalizations"
pb "Add :CFBundleLocalizations array"
pb "Add :CFBundleLocalizations:0 string en"
pb "Add :CFBundleLocalizations:1 string tr"
rm -rf "$APP/Contents/PlugIns/DockTilePlugin.plugin"
rmdir "$APP/Contents/PlugIns" 2>/dev/null || true
SP="$APP/Contents/Frameworks/Sparkle.framework"
rm -rf "$SP/Versions/B/Autoupdate" "$SP/Versions/B/Updater.app" "$SP/Versions/B/XPCServices" \
       "$SP/Autoupdate" "$SP/Updater.app" "$SP/XPCServices"
rm -f "$APP/Contents/Resources/Ghostty.icns"
# Icon (sources in tinux/ikon/: tinux-ikon.svg, tinux-ikon-1024.png, Tinux.icon). The asset catalog
# is recompiled: Tinux.icon instead of Ghostty.icon (CFBundleIconName; macOS 26+ masks it with its
# own shape and put a plain .icns in a grey frame) and the in-app AppIconImage. Tinux.icns:
# fallback for older macOS.
VK=$(mktemp -d)
cp -R macos/Assets.xcassets "$VK/"
for f in "$VK"/Assets.xcassets/AppIconImage.imageset/*.png; do
  b=$(sips -g pixelWidth "$f" | awk '/pixelWidth/{print $2}')
  sips -z "$b" "$b" tinux/ikon/tinux-ikon-1024.png --out "$f" >/dev/null
done
mkdir -p "$VK/out"
xcrun actool "$VK/Assets.xcassets" "$KOK/tinux/ikon/Tinux.icon" --compile "$VK/out" --platform macosx \
  --minimum-deployment-target 13.0 --app-icon "$AD" --output-partial-info-plist "$VK/kismi.plist" >/dev/null
cp "$VK/out/Assets.car" "$APP/Contents/Resources/Assets.car"
cp tinux/ikon/Tinux.icns "$APP/Contents/Resources/$AD.icns"
rm -rf "$VK"
pb "Set :CFBundleIconName $AD"
cp "$OTURUM" "$APP/Contents/Resources/oturum"
chmod 755 "$APP/Contents/Resources/oturum"
cp tinux/ajan.py "$APP/Contents/Resources/ajan.py"
# CLI (one file, Python stdlib): linked onto PATH from the bundle, copied to remote machines.
pb "Add :TinuxKomutAdi string $KOMUT_ADI"
mkdir -p "$APP/Contents/Resources/bin" "$APP/Contents/Resources/skill"
sed "s/^AD = \"tinux\"/AD = \"$KOMUT_ADI\"/" tinux/bin/tinux > "$APP/Contents/Resources/bin/$KOMUT_ADI"
chmod 755 "$APP/Contents/Resources/bin/$KOMUT_ADI"
cp tinux/skill/SKILL.md "$APP/Contents/Resources/skill/SKILL.md"
# The executable stays `ghostty`: the oturum helper and pane scanning look at process names.

# 4) Sign (inside out)
if [ -n "$KIMLIK" ]; then
  if [ -n "$KC" ] && [ -n "$KC_PAROLA" ] && [ -s "$KC_PAROLA" ]; then
    security unlock-keychain -p "$(cat "$KC_PAROLA")" "$KC"
  fi
  GEREK=()
  if [ -n "$TAKIM" ]; then
    GEREK=(-r="designated => anchor apple generic and identifier \"$BID\" and certificate leaf[subject.OU] = \"$TAKIM\"")
  fi
  codesign --force --options runtime --timestamp --keychain "$IMZA_KC" -s "$KIMLIK" "$SP"
  codesign --force --options runtime --timestamp --entitlements macos/Ghostty.entitlements \
    --keychain "$IMZA_KC" -s "$KIMLIK" "${GEREK[@]}" "$APP"
else
  echo "no IMZA_KIMLIGI: ad-hoc signature (this Mac only)" >&2
  codesign --force -s - "$SP"
  codesign --force -s - --entitlements macos/Ghostty.entitlements "$APP"
fi
codesign --verify --deep --strict --verbose=1 "$APP"

NOTER_KC=()
if [ -n "$KC" ]; then NOTER_KC=(--keychain "$KC"); fi

# 5) Notarize the app
if [ -n "$NOTER" ]; then
  ditto -c -k --keepParent "$APP" "$DIST/noter.zip"
  xcrun notarytool submit "$DIST/noter.zip" --keychain-profile "$NOTER" "${NOTER_KC[@]}" --wait
  rm -f "$DIST/noter.zip"
  xcrun stapler staple "$APP"
  spctl -a -vv -t exec "$APP"
fi
ditto -c -k --keepParent "$APP" "$ZIP"

# 6) DMG (drag to Applications), signed and notarized like the app
if [ "${DMG:-1}" != 0 ]; then
  DK=$(mktemp -d)
  ditto "$APP" "$DK/$AD.app"
  ln -s /Applications "$DK/Applications"
  hdiutil create -quiet -volname "$AD" -srcfolder "$DK" -fs HFS+ -format UDZO -ov "$DMGF"
  rm -rf "$DK"
  if [ -n "$KIMLIK" ]; then
    codesign --force --timestamp --keychain "$IMZA_KC" -s "$KIMLIK" "$DMGF"
    if [ -n "$NOTER" ]; then
      xcrun notarytool submit "$DMGF" --keychain-profile "$NOTER" "${NOTER_KC[@]}" --wait
      xcrun stapler staple "$DMGF"
    fi
  fi
fi
lipo -archs "$APP/Contents/MacOS/ghostty"
shasum -a 256 "$ZIP"
if [ -f "$DMGF" ]; then shasum -a 256 "$DMGF"; fi
# Yapının kimliği (kurulum kaydı bundan yazılır; TINUX.md → Kurulum)
YAPI="$SURUM ($(git rev-list --count HEAD)) $(git rev-parse --short HEAD) dal=$(git symbolic-ref --short -q HEAD || echo ayrik) bid=$BID $(date '+%F %T')"
echo "$YAPI" > "$DIST/YAPI.txt"
echo "yapı: $YAPI"
