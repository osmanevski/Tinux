#!/usr/bin/env python3
"""Tinux iOS — App Store Connect API yardımcısı (yalnız standart kitaplık + openssl).
testflight.sh çağırır.

  asc.py bundle <bundle_id>               paket kimliği kayıtlı mı (VAR / YOK)
  asc.py uygulama <bundle_id>             uygulama kaydı var mı (VAR / YOK)
  asc.py profil <bundle_id> <dağıtım SHA-1> <çıkış.mobileprovision>
                                          o sertifikayı içeren etkin App Store profilini indir (yoksa çıkış 3)
  asc.py sonyapi <bundle_id>              yüklenmiş en büyük yapı numarası (yoksa 0)
  asc.py durum <bundle_id> <sürüm> <yapı>     yapının işlenme durumu (YOK / PROCESSING / VALID / …)
  asc.py gruplar <bundle_id>              dahili test grupları (ad, dahili mi, tüm yapılara otomatik erişim)
  asc.py grubaekle <bundle_id> <sürüm> <yapı> <grup adı>   yapıyı dahili gruba ekle



Yalnız okur (+ yapıyı test grubuna ekler): paket kimliği, sertifika, profil, uygulama kaydı
OLUŞTURMAZ; bunlar geliştiricinin elle adımı (developer.apple.com / App Store Connect).

Kimlik ortamdan: KEY_ID, ISSUER_ID, KEY_PATH (TINUX_ASC_ENV dosyasından, bkz. testflight.sh). Değerler hiçbir yere yazılmaz.
"""
import base64, hashlib, json, os, subprocess, sys, time, urllib.error, urllib.parse, urllib.request

API = "https://api.appstoreconnect.apple.com/v1"


def b64u(b: bytes) -> str:
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode()


def der_to_raw(der: bytes) -> bytes:
    """ECDSA DER imzası → JWT'nin istediği r||s (32+32 bayt)."""
    assert der[0] == 0x30
    i = 2 if der[1] < 0x80 else 2 + (der[1] & 0x7F)
    out = b""
    for _ in range(2):
        assert der[i] == 0x02
        n = der[i + 1]
        v = der[i + 2:i + 2 + n].lstrip(b"\x00")
        out += v.rjust(32, b"\x00")
        i += 2 + n
    return out


def jeton() -> str:
    kid, iss, yol = os.environ["KEY_ID"], os.environ["ISSUER_ID"], os.path.expanduser(os.environ["KEY_PATH"])
    simdi = int(time.time())
    govde = b64u(json.dumps({"alg": "ES256", "kid": kid, "typ": "JWT"}).encode()) + "." + b64u(
        json.dumps({"iss": iss, "iat": simdi, "exp": simdi + 15 * 60, "aud": "appstoreconnect-v1"}).encode())
    der = subprocess.run(["openssl", "dgst", "-sha256", "-sign", yol], input=govde.encode(),
                         capture_output=True, check=True).stdout
    return govde + "." + b64u(der_to_raw(der))


def istek(yol: str, yontem="GET", veri=None, sorgu=None):
    url = API + yol + ("?" + urllib.parse.urlencode(sorgu) if sorgu else "")
    r = urllib.request.Request(url, method=yontem, data=json.dumps(veri).encode() if veri else None,
                               headers={"Authorization": "Bearer " + jeton(), "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(r, timeout=60) as y:
            return json.load(y)
    except urllib.error.HTTPError as e:
        sys.exit(f"App Store Connect {yontem} {yol}: HTTP {e.code}\n{e.read().decode(errors='replace')}")


def bundle_bul(bid: str):
    v = [d for d in istek("/bundleIds", sorgu={"filter[identifier]": bid, "limit": 20})["data"]
         if d["attributes"]["identifier"] == bid]
    return v[0]["id"] if v else None


def bundle_kaynagi(bid: str) -> str:
    k = bundle_bul(bid)
    if not k:
        sys.exit(f"Bundle kimliği App Store Connect'te yok: {bid}")
    return k


def bundle(bid: str):
    print("VAR" if bundle_bul(bid) else "YOK")


def app_bul(bid: str):
    v = [d for d in istek("/apps", sorgu={"filter[bundleId]": bid})["data"] if d["attributes"]["bundleId"] == bid]
    return v[0] if v else None


def uygulama(bid: str):
    a = app_bul(bid)
    print(f"VAR {a['attributes']['name']}" if a else "YOK")


def profil(bid: str, sha1: str, cikis: str):
    sha1 = sha1.replace(":", "").upper()
    sert = None
    for c in istek("/certificates", sorgu={"limit": 200})["data"]:
        icerik = c["attributes"].get("certificateContent")
        if icerik and hashlib.sha1(base64.b64decode(icerik)).hexdigest().upper() == sha1:
            sert = c
    if not sert:
        print("Dağıtım sertifikası Apple hesabında bulunamadı (yeni sertifika üretilmez).", file=sys.stderr)
        sys.exit(3)
    bkid = bundle_kaynagi(bid)
    y = istek("/profiles", sorgu={"filter[profileType]": "IOS_APP_STORE", "filter[profileState]": "ACTIVE",
                                 "include": "bundleId,certificates", "limit": 200})
    for p in y["data"]:
        a, r = p["attributes"], p.get("relationships", {})
        if (r.get("bundleId", {}).get("data") or {}).get("id") != bkid:
            continue
        if any(c["id"] == sert["id"] for c in (r.get("certificates", {}).get("data") or [])):
            open(cikis, "wb").write(base64.b64decode(a["profileContent"]))
            print(f"profil (var olan): {a['name']}", file=sys.stderr)
            return
    print(f"etkin App Store profili yok ({bid} + bu dağıtım sertifikası); profil oluşturulmaz.", file=sys.stderr)
    sys.exit(3)


def sonyapi(bid: str):
    app = app_bul(bid)
    if not app:
        sys.exit(f"Uygulama App Store Connect'te yok: {bid}")
    en = 0
    for b in istek("/builds", sorgu={"filter[app]": app["id"], "limit": 200, "fields[builds]": "version"})["data"]:
        try: en = max(en, int(b["attributes"]["version"].split(".")[0]))
        except (ValueError, KeyError): pass
    print(en)


def yapi_bul(bid: str, surum: str, yapi: str):
    app = app_bul(bid)
    if not app:
        sys.exit(f"Uygulama App Store Connect'te yok: {bid}")
    b = istek("/builds", sorgu={"filter[app]": app["id"], "filter[version]": yapi,
                                "filter[preReleaseVersion.version]": surum, "limit": 5})["data"]
    return app, (b[0] if b else None)


def durum(bid: str, surum: str, yapi: str):
    _, b = yapi_bul(bid, surum, yapi)
    if not b:
        print("YOK")
        return
    a = b["attributes"]
    print(a["processingState"], "· şifreleme beyanı:", "bekliyor" if a.get("usesNonExemptEncryption") is None else a.get("usesNonExemptEncryption"))


def gruplar(bid: str):
    app = app_bul(bid)
    if not app:
        sys.exit(f"Uygulama App Store Connect'te yok: {bid}")
    g = istek("/betaGroups", sorgu={"filter[app]": app["id"], "limit": 50})["data"]
    if not g:
        print("grup yok")
    for x in g:
        a = x["attributes"]
        print(f"{a['name']} · dahili={a.get('isInternalGroup')} · tüm yapılar={a.get('hasAccessToAllBuilds')}")


def grubaekle(bid: str, surum: str, yapi: str, grup: str):
    app, b = yapi_bul(bid, surum, yapi)
    if not b:
        sys.exit("yapı yok")
    g = [x for x in istek("/betaGroups", sorgu={"filter[app]": app["id"], "limit": 50})["data"]
         if x["attributes"]["name"] == grup and x["attributes"].get("isInternalGroup")]
    if not g:
        sys.exit(f"dahili grup yok: {grup}")
    istek(f"/betaGroups/{g[0]['id']}/relationships/builds", "POST", {"data": [{"type": "builds", "id": b["id"]}]})
    print(f"yapı gruba eklendi: {grup}")


if __name__ == "__main__":
    k = sys.argv[1:]
    komutlar = {("bundle", 2): bundle, ("uygulama", 2): uygulama, ("profil", 4): profil, ("durum", 4): durum,
                ("sonyapi", 2): sonyapi,
                ("gruplar", 2): gruplar, ("grubaekle", 5): grubaekle}
    f = komutlar.get((k[0] if k else "", len(k)))
    if not f:
        sys.exit(__doc__)
    f(*k[1:])
