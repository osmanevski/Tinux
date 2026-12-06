#!/usr/bin/env python3
"""Tinux iOS: telefona imza için geliştirme profili + kimlik seçer, yetkileri türetir.

  profil-sec.py <takım> <paket> <udid> <proje.entitlements> <çıktı dizini> <kimlik listesi>

<kimlik listesi>: `security find-identity [-v] -p codesigning` çıktısı.
Profil dizinleri: TINUX_PROFIL_DIZINI (sınama) ya da Xcode'un iki profil dizini.
Çıkış 0: stdout'ta "<profil yolu>\\t<kimlik SHA-1>\\t<profil bilgisi>\\t<kimlik adı>",
         <çıktı dizini>/yetkiler.plist yazılır.
Çıkış 2: uygun profil yok (neden stdout'ta).  Çıkış 3: proje yetkisi profilde yok (yeni yetenek).
telefona-kur.sh ve mini-kur.sh ortak kullanır.
"""
import datetime, fnmatch, glob, hashlib, os, plistlib, re, sys

team, paket, udid, ent_yolu, cik, kimlik_dosyasi = sys.argv[1:7]
dizinler = [os.environ["TINUX_PROFIL_DIZINI"]] if os.environ.get("TINUX_PROFIL_DIZINI") else [
    os.path.expanduser("~/Library/Developer/Xcode/UserData/Provisioning Profiles"),
    os.path.expanduser("~/Library/MobileDevice/Provisioning Profiles")]
simdi = datetime.datetime.now(datetime.timezone.utc)


def utc(t):
    # plistlib tarihleri saat dilimsiz UTC verir.
    return t if t.tzinfo else t.replace(tzinfo=datetime.timezone.utc)


kimlikler = {}
for s in open(kimlik_dosyasi, errors="replace"):
    m = re.match(r'\s*\d+\)\s+([0-9A-F]{40})\s+"(.*)"', s)
    if m: kimlikler[m.group(1)] = m.group(2)
uygun, retler = [], []
yollar = sorted({y for d in dizinler for u in ("*.mobileprovision", "*.provisionprofile") for y in glob.glob(os.path.join(d, u))})
for yol in yollar:
    # Profilin içindeki plist doğrudan okunur: `security cms -D` imzalayan sertifikayı varsayılan
    # (giriş) anahtar zincirine ekliyor; sahte sınama profilleri oraya sertifika bırakıyordu.
    try:
        ham = open(yol, "rb").read()
        p = plistlib.loads(ham[ham.index(b"<?xml"):ham.index(b"</plist>") + len(b"</plist>")])
    except Exception:
        retler.append((os.path.basename(yol), "okunamadı")); continue
    ad = p.get("Name", "?")
    e = p.get("Entitlements", {})
    neden, ortak = None, []
    if team not in p.get("TeamIdentifier", []): neden = "takım farklı"
    elif not fnmatch.fnmatchcase(f"{team}.{paket}", e.get("application-identifier", "")):
        neden = "paket kimliği uymuyor (" + e.get("application-identifier", "?") + ")"
    elif not (p.get("ProvisionsAllDevices") or udid in p.get("ProvisionedDevices", [])): neden = "bu telefon profilde yok"
    elif p.get("ExpirationDate") and utc(p["ExpirationDate"]) <= simdi: neden = "süresi geçmiş"
    else:
        sertler = {hashlib.sha1(c).hexdigest().upper() for c in p.get("DeveloperCertificates", [])}
        ortak = [k for k in kimlikler if k in sertler]
        if not ortak: neden = "profildeki sertifikaların özel anahtarı bu anahtar zincirinde yok"
    if neden: retler.append((ad, neden)); continue
    gelistirme = [k for k in ortak if kimlikler[k].startswith(("Apple Development", "iPhone Developer"))]
    uygun.append((utc(p.get("CreationDate") or datetime.datetime.min), yol, p, (gelistirme or ortak)[0]))
if not uygun:
    print(f"uygun geliştirme profili yok ({len(yollar)} profil, {len(kimlikler)} imza kimliği bakıldı: "
          + ("; ".join(f"{a}: {n}" for a, n in retler[:6]) or "profil dizini boş") + ")")
    sys.exit(2)
uygun.sort(key=lambda x: x[0], reverse=True)
_, yol, p, kimlik = uygun[0]
pe = p.get("Entitlements", {})


# Proje yetkileri (değişkenler açılır) profilin izin verdikleriyle karşılaştırılır.
def ac(v):
    if isinstance(v, str):
        return (v.replace("$(AppIdentifierPrefix)", team + ".").replace("$(TeamIdentifierPrefix)", team + ".")
                 .replace("$(PRODUCT_BUNDLE_IDENTIFIER)", paket).replace("$(DEVELOPMENT_TEAM)", team))
    if isinstance(v, list): return [ac(x) for x in v]
    return v


proje = {k: ac(v) for k, v in plistlib.load(open(ent_yolu, "rb")).items()}


def izinli(deger, izin):
    if isinstance(deger, bool): return izin is True or deger == izin
    izinler = izin if isinstance(izin, list) else [izin]
    degerler = deger if isinstance(deger, list) else [deger]
    return all(any(isinstance(i, str) and fnmatch.fnmatchcase(d, i) for i in izinler) for d in degerler)


for k, v in proje.items():
    if k not in pe or not izinli(v, pe[k]):
        print(f"yetki uyuşmazlığı: {k}={v}, profilde {'yok' if k not in pe else pe[k]} ({p.get('Name')})")
        sys.exit(3)
ent = {"application-identifier": f"{team}.{paket}", "com.apple.developer.team-identifier": team,
       "get-task-allow": bool(pe.get("get-task-allow", False))}
ent.update(proje)
plistlib.dump(ent, open(os.path.join(cik, "yetkiler.plist"), "wb"))
bitis = p.get("ExpirationDate")
print(f"{yol}\t{kimlik}\t{p.get('Name')} · {p.get('UUID')} · bitiş {f'{bitis:%Y-%m-%d}' if bitis else '?'}\t{kimlikler[kimlik]}")
