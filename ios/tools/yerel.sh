# Tinux iOS betikleri için ortak: kişisel değerleri ortamdan, yoksa ios/yerel.xcconfig'ten okur.
#   . "$(dirname "$0")/yerel.sh"        (tools/ altından; testflight/ altından ../yerel.sh)
#   TEAM=$(yerel_deger DEVELOPMENT_TEAM)
# `~` başta ise $HOME'a açılır. Yorum satırları (//) yok sayılır.
IOS=${IOS:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}
YEREL=${TINUX_YEREL:-$IOS/yerel.xcconfig}

yerel_deger() {
  local k=$1 v="${!1:-}"
  if [ -z "$v" ] && [ -f "$YEREL" ]; then
    v=$(sed -n -E "s/^[[:space:]]*$k[[:space:]]*=[[:space:]]*(.*)$/\1/p" "$YEREL" | tail -1 | sed -E 's/[[:space:]]+$//')
  fi
  [ -n "$v" ] || v=${2:-}
  printf '%s' "${v/#\~/$HOME}"
}
