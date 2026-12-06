# Tinux iOS telefona kurulum: telefona-kur.sh ile mini-kur.sh'in ortak işlevleri (source edilir).
#   . tools/kurulum-ortak.sh

# telefon_bul [seçici]: bağlı iPhone'u bulur (simülatörler elenir; bağlı olan önce).
# CIHAZ (devicectl kimliği), UDID, AD, GELISTIRICI (geliştirici modu) değişkenlerini doldurur; yoksa 1 döner.
telefon_bul() {
  local secici=${1:-} j i
  CIHAZ=- UDID=- AD=- GELISTIRICI=-
  j=$(mktemp)
  for i in 1 2 3; do
    xcrun devicectl list devices --json-output "$j" >/dev/null 2>&1 || true
    read -r CIHAZ UDID AD GELISTIRICI < <(python3 - "$j" "$secici" <<'PY'
import json, sys
try: d = json.load(open(sys.argv[1]))["result"]["devices"]
except Exception: d = []
d = [x for x in d if x.get("hardwareProperties", {}).get("platform") == "iOS"
     and x.get("hardwareProperties", {}).get("reality", "physical") == "physical"
     and x.get("connectionProperties", {}).get("tunnelState") != "unavailable"]
s = sys.argv[2]
if s: d = [x for x in d if s in (x.get("identifier"), x.get("hardwareProperties", {}).get("udid"),
                                 x.get("deviceProperties", {}).get("name"))]
d.sort(key=lambda x: x.get("connectionProperties", {}).get("tunnelState") != "connected")
if d:
    x = d[0]
    print(x["identifier"], x.get("hardwareProperties", {}).get("udid", "-"),
          x.get("deviceProperties", {}).get("name", "?").replace(" ", "_"),
          x.get("deviceProperties", {}).get("developerModeStatus", "?"))
else:
    print("- - - -")
PY
    ) || true
    [ -n "$CIHAZ" ] && [ "$CIHAZ" != "-" ] && break
    echo "   iPhone görünmüyor (deneme $i/3): kilidi aç, kabloyu tak ya da aynı Wi-Fi'da ol"; sleep 3
  done
  rm -f "$j"
  [ -n "$CIHAZ" ] && [ "$CIHAZ" != "-" ]
}

# anahtarlik_ipucu <codesign/xcodebuild çıktısı>: anahtar zinciri kaynaklı imza hatasında ne yapılacağını yazar.
# Parola istemez, anahtar zinciri ayarına dokunmaz. Eşleşme yoksa 1 döner.
anahtarlik_ipucu() {
  case "$1" in
    *errSecInternalComponent*|*"User interaction is not allowed"*|*"interaction is not allowed"*)
      cat >&2 <<'MSG'
İmza anahtarı bu oturumdan kullanılamıyor: anahtar zinciri kilitli (ssh/tmux oturumunda olağan) ya da
anahtarın erişim izni codesign'a verilmemiş. Yapılacak (Osman):
  1) Aynı ssh oturumunda: security unlock-keychain ~/Library/Keychains/login.keychain-db
     (parolayı sen yaz; betik parola istemez, saklamaz), sonra betiği yeniden çalıştır.
  2) Kilit açıkken de aynı hata çıkarsa: Mac mini'nin kendi ekranında bir kez imzala ve gelen
     anahtar zinciri sorusuna "Her Zaman İzin Ver" de (betik anahtar zinciri ayarını değiştirmez).
MSG
      return 0 ;;
  esac
  return 1
}

# yukle <uygulama>: devicectl ile yükler, geçici hatalarda yeniden dener. CIHAZ dolu olmalı.
# TINUX_CIHAZ_UDID doluysa (kuru sınama) yüklemez.
yukle() {
  local app=$1 out="" i
  if [ -n "${TINUX_CIHAZ_UDID:-}" ]; then echo "== yükleme atlandı (kuru sınama)"; return 0; fi
  echo "== yükleme"
  for i in 1 2 3 4 5; do
    if out=$(xcrun devicectl device install app --device "$CIHAZ" "$app" 2>&1); then
      echo "$out" | tail -2
      return 0
    fi
    echo "   deneme $i/5 başarısız: $(echo "$out" | grep -iE 'error|reset|4016|denied|locked|tunnel' | head -2 | tr '\n' ' ')"
    sleep 4
  done
  echo "--- devicectl son çıktı:" >&2; echo "$out" | tail -25 >&2
  echo "yüklenemedi. Telefonun kilidini aç, kabloyu çıkarıp tak ve tekrar dene." >&2
  exit 1
}
