#!/bin/bash
# Tinux — prepare a GitHub Release DRAFT for the current tinux/VERSION. Nothing is published:
# the draft is reviewed and published by hand on GitHub.
#
#   bash tinux/yayinla.sh            build (signed + notarized per tinux/yerel.env), then draft
#   ATLA_DERLEME=1 bash tinux/yayinla.sh   use the existing tinux/dist/Tinux.{zip,dmg}
#
# Needs: gh (authenticated), a clean work tree, CHANGELOG.md section "## <version>".
# The repository comes from the app's single constant (TinuxAd.depo).
set -euo pipefail
KOK="$(cd "$(dirname "$0")/.." && pwd)"
cd "$KOK"
DEPO=$(sed -n 's/.*static let depo = "\(.*\)".*/\1/p' macos/Sources/Features/Tinux/TinuxAd.swift)
SURUM=$(tr -d '[:space:]' < tinux/VERSION)
ETIKET="tinux-v$SURUM"
DIST=${TINUX_DIST:-tinux/dist}
[ -n "$DEPO" ] || { echo "repository constant not found" >&2; exit 1; }
command -v gh >/dev/null || { echo "gh is not installed" >&2; exit 1; }
if [ -n "$(git status --porcelain)" ]; then echo "work tree is not clean" >&2; exit 1; fi
if gh release view "$ETIKET" -R "$DEPO" >/dev/null 2>&1; then echo "release $ETIKET already exists" >&2; exit 1; fi

if [ "${ATLA_DERLEME:-0}" != 1 ]; then bash tinux/build.sh; fi
for f in "$DIST/Tinux.zip" "$DIST/Tinux.dmg"; do [ -f "$f" ] || { echo "missing $f" >&2; exit 1; }; done
# A release for others must be notarized: refuse an ad-hoc or unstapled app.
xcrun stapler validate "$DIST/Tinux.app" >/dev/null || { echo "app is not notarized/stapled (set NOTER in tinux/yerel.env)" >&2; exit 1; }

NOTLAR=$(mktemp)
awk -v v="$SURUM" '$0 ~ "^## "v"( |$)" {f=1; next} /^## / && f {exit} f' CHANGELOG.md > "$NOTLAR"
[ -s "$NOTLAR" ] || { echo "no CHANGELOG.md section for $SURUM" >&2; exit 1; }
{
  echo
  echo "SHA-256:"
  echo '```'
  (cd "$DIST" && shasum -a 256 Tinux.zip Tinux.dmg)
  echo '```'
} >> "$NOTLAR"

# Tags are prefixed (tinux-v…) so they never collide with Ghostty's own v* tags in this fork.
gh release create "$ETIKET" -R "$DEPO" --draft --target "$(git rev-parse HEAD)" \
  --title "Tinux $SURUM" --notes-file "$NOTLAR" "$DIST/Tinux.dmg" "$DIST/Tinux.zip"
rm -f "$NOTLAR"
echo "Draft created. Review and publish it on GitHub: https://github.com/$DEPO/releases"
