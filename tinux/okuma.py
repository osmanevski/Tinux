#!/usr/bin/env python3
# Tinux: telefonun okuma görünümü için yardımcı. Oturuma tmux istemcisi olarak BAĞLANMAZ
# (pencere boyu ve Mac'in kaydırması değişmez); yalnız okur ve satır satır JSON basar.
#
#   okuma.py claude --hedef =OTURUM [--tmux YOL] [-L SOKET] [--yol P --son N]
#       Oturumun etkin bölmesindeki Claude Code'un transkriptini (~/.claude/projects/…/<id>.jsonl)
#       ileti olarak basar ve izler. Claude bulunamazsa {"k":"yok"} basar ve çıkar.
#   okuma.py ajan --ajan KİMLİK            alt ajan transkripti (salt-okunur, aynı biçim)
#   okuma.py gecmis --yol P --bitis N      P'de N baytından önceki iletiler (tembel geçmiş)
#   okuma.py ekran --hedef =OTURUM [...]   bölmenin metni (capture-pane -J -e), değiştikçe
#
# Çıktı (her satır bir JSON nesnesi):
#   {"k":"kaynak","yol":…}                      kaynak (yeniden) seçildi; istemci listeyi sıfırlar
#   {"k":"ogeler","o":[…],"bas":B,"son":S}     iletiler; bas = ilk iletinin bayt konumu (0: baş)
#   {"k":"durum","s":"busy|waiting|idle","kutu":"…"|null}
#   {"k":"ekran","kes":N,"ek":[satırlar]}       ilk N satırı tut, gerisini bunlarla değiştir
#   {"k":"claude"}                              ekran kipinde bölmede Claude bulundu (istemci döner)
#   {"k":"nabiz"}                               bağlantı kopunca süreç yazamayıp çıksın diye
#   {"k":"yok","neden":"…"}
# Yalnız standart kütüphane; Python 3.8+. Transkript biçimi Claude Code sürümüyle değişebilir:
# bilinmeyen kayıtlar sessizce atlanır. Hiçbir yere yazmaz.
import glob
import hashlib
import json
import os
import re
import select
import subprocess
import sys
import time

ARGS = globals().get("TINUX_ARGS") or sys.argv[1:]
ILK_ADET = 120
SAYFA_ADET = 150
KISA = 1500


def arg(ad, vars=None):
    if ad in ARGS:
        i = ARGS.index(ad)
        if i + 1 < len(ARGS):
            return ARGS[i + 1]
    return vars


def yaz(d):
    sys.stdout.write(json.dumps(d, ensure_ascii=False, separators=(",", ":")) + "\n")
    sys.stdout.flush()


def tmux(*a):
    komut = [arg("--tmux") or "tmux"]
    if arg("-L"):
        komut += ["-L", arg("-L")]
    try:
        r = subprocess.run(komut + list(a), stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, timeout=10)
    except Exception:
        return None
    if r.returncode != 0:
        return None
    return r.stdout.decode("utf-8", "replace")


def girdi_kapandi(sure):
    """`sure` saniye bekle; istemci kanalı kapattıysa (stdin EOF) True."""
    try:
        r, _, _ = select.select([sys.stdin], [], [], sure)
    except Exception:
        time.sleep(sure)
        return False
    if r:
        try:
            return os.read(sys.stdin.fileno(), 4096) == b""
        except OSError:
            return True
    return False


# ---------------------------------------------------------------- transkript → iletiler

def kisalt(s, n=KISA):
    s = str(s or "")
    return s if len(s) <= n else s[: n - 1] + "…"


def arac_ozeti(ad, girdi):
    if not isinstance(girdi, dict):
        return ""
    for k in ("description", "command", "file_path", "pattern", "url", "query", "prompt",
              "message", "skill", "path", "notebook_path"):
        v = girdi.get(k)
        if isinstance(v, str) and v.strip():
            if k == "description" and isinstance(girdi.get("command"), str):
                return girdi["description"] + "  $ " + girdi["command"]
            return v
    try:
        return json.dumps(girdi, ensure_ascii=False)
    except Exception:
        return ""


def sonuc_metni(icerik):
    if isinstance(icerik, str):
        return icerik
    if isinstance(icerik, list):
        out = []
        for x in icerik:
            if isinstance(x, dict) and x.get("type") == "text":
                out.append(x.get("text") or "")
            elif isinstance(x, dict) and x.get("type") == "image":
                out.append("[image]")
        return "\n".join(out)
    return ""


KOMUT_RE = re.compile(r"<command-name>\s*([^<]+?)\s*</command-name>")
ETIKET_RE = re.compile(r"<(system-reminder|local-command-stdout|local-command-caveat|command-message|"
                       r"command-args|bash-input|bash-stdout|bash-stderr|task-notification)>")


def kullanici_metni(c):
    """Kullanıcının yazdığı metin; sistem eklemeleri boş döner, /komut kısaltılır."""
    c = (c or "").strip()
    if not c:
        return ""
    if c.startswith("<"):
        m = KOMUT_RE.search(c)
        if m:
            a = re.search(r"<command-args>([\s\S]*?)</command-args>", c)
            return m.group(1) + ((" " + a.group(1).strip()) if a and a.group(1).strip() else "")
        b = re.match(r"<bash-input>([\s\S]*?)</bash-input>", c)
        if b:
            return "! " + b.group(1)
        if ETIKET_RE.match(c) or c.startswith("<"):
            return ""
    return c


def ogeler(kayit, konum):
    """Bir transkript satırından iletiler (sıfır ya da daha çok)."""
    if not isinstance(kayit, dict) or kayit.get("isSidechain"):
        return []
    t = kayit.get("type")
    m = kayit.get("message") if isinstance(kayit.get("message"), dict) else None
    u = kayit.get("uuid") or str(konum)
    z = kayit.get("timestamp") or ""
    sonuc = []
    if t == "user" and m and not kayit.get("isMeta"):
        c = m.get("content")
        if isinstance(c, str):
            s = kullanici_metni(c)
            if s:
                sonuc.append({"t": "kullanici", "id": u, "m": s, "z": z, "o": konum})
        elif isinstance(c, list):
            parca, gorsel = [], 0
            for i, b in enumerate(c):
                if not isinstance(b, dict):
                    continue
                if b.get("type") == "tool_result":
                    metin = sonuc_metni(b.get("content"))
                    r = kayit.get("toolUseResult")
                    d = {"t": "sonuc", "id": b.get("tool_use_id") or "", "sn": kisalt(metin.strip()),
                         "hata": bool(b.get("is_error")), "o": konum}
                    if isinstance(r, dict) and r.get("agentId"):
                        d["a"] = r.get("agentId")
                    sonuc.append(d)
                elif b.get("type") == "text":
                    s = kullanici_metni(b.get("text"))
                    if s:
                        parca.append(s)
                elif b.get("type") == "image":
                    gorsel += 1
            if parca or gorsel:
                s = "\n\n".join(parca)
                sonuc.append({"t": "kullanici", "id": u, "m": s, "g": gorsel, "z": z, "o": konum})
    elif t == "assistant" and m:
        for i, b in enumerate(m.get("content") or []):
            if not isinstance(b, dict):
                continue
            if b.get("type") == "text" and (b.get("text") or "").strip():
                sonuc.append({"t": "metin", "id": "%s:%d" % (u, i), "m": b["text"].strip(), "z": z, "o": konum})
            elif b.get("type") == "tool_use":
                ad = b.get("name") or "?"
                girdi = b.get("input") or {}
                d = {"t": "arac", "id": b.get("id") or "%s:%d" % (u, i), "n": ad,
                     "oz": kisalt(" ".join(arac_ozeti(ad, girdi).split()), 300), "z": z, "o": konum}
                if ad in ("Agent", "Task"):
                    d["t"] = "ajan"
                    d["oz"] = kisalt((girdi.get("description") if isinstance(girdi, dict) else "") or d["oz"], 200)
                    d["tur"] = (girdi.get("subagent_type") if isinstance(girdi, dict) else "") or ""
                else:
                    try:
                        d["ay"] = kisalt(json.dumps(girdi, ensure_ascii=False, indent=1))
                    except Exception:
                        pass
                sonuc.append(d)
    elif t == "system" and kayit.get("subtype") == "compact_boundary":
        sonuc.append({"t": "sinir", "id": u, "m": "", "z": z, "o": konum})
    return sonuc


def satirlari_coz(ham, taban):
    """`ham` (tam satırlar) → iletiler; konumlar `taban`a göre."""
    out = []
    konum = taban
    for satir in ham.split(b"\n"):
        if satir.strip():
            try:
                out.extend(ogeler(json.loads(satir), konum))
            except ValueError:
                pass
        konum += len(satir) + 1
    return out


def geriye_oku(yol, bitis, adet):
    """`bitis` baytından geriye, en az `adet` ileti (görünür olanlar) toplanana dek oku.
    Döner: (iletiler, bas) — bas: okunan ilk tam satırın konumu."""
    parca = 512 * 1024
    with open(yol, "rb") as f:
        while True:
            bas = max(0, bitis - parca)
            f.seek(bas)
            ham = f.read(bitis - bas)
            if bas > 0:
                nl = ham.find(b"\n")
                if nl < 0:
                    if bas == 0:
                        break
                    parca *= 2
                    continue
                ham = ham[nl + 1:]
                bas += nl + 1
            o = satirlari_coz(ham.rstrip(b"\n") if ham.endswith(b"\n") else ham, bas)
            gorunur = [x for x in o if x["t"] != "sonuc"]
            if len(gorunur) >= adet or bas == 0 or parca >= 64 * 1024 * 1024:
                if len(gorunur) > adet:
                    kes = gorunur[-adet]["o"]
                    o = [x for x in o if x["o"] >= kes]
                    bas = kes
                return o, bas
            parca *= 4
    return [], 0


def tam_son(yol, boy):
    """`boy`dan önceki son satır sonunun hemen arkası (yazılmakta olan yarım satır hariç)."""
    if boy <= 0:
        return 0
    with open(yol, "rb") as f:
        bas = max(0, boy - 4 * 1024 * 1024)
        f.seek(bas)
        ham = f.read(boy - bas)
    nl = ham.rfind(b"\n")
    return bas + nl + 1 if nl >= 0 else bas


# ---------------------------------------------------------------- Claude'u bul

def surec_agaci():
    try:
        r = subprocess.run(["ps", "-axo", "pid=,ppid="], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    except Exception:
        return {}
    ebeveyn = {}
    for s in r.stdout.decode().splitlines():
        p = s.split()
        if len(p) == 2:
            ebeveyn[int(p[0])] = int(p[1])
    return ebeveyn


def soyundan(pid, ata, ebeveyn):
    n = 0
    while pid and n < 64:
        if pid == ata:
            return True
        pid = ebeveyn.get(pid)
        n += 1
    return False


def claude_bul(hedef):
    """Hedef oturumun etkin bölmesindeki Claude Code: (jsonl yolu, durum dosyası) ya da None."""
    o = tmux("display-message", "-p", "-t", hedef, "#{pane_id}\t#{pane_pid}")
    if not o:
        return None
    p = o.strip().split("\t")
    if len(p) != 2:
        return None
    bolme, bolme_pid = p[0], int(p[1] or 0)
    ebeveyn = None
    adaylar = []
    for yol in glob.glob(os.path.expanduser("~/.claude/sessions/*.json")):
        try:
            with open(yol) as f:
                d = json.load(f)
            pid = int(d.get("pid") or 0)
            os.kill(pid, 0)
        except (OSError, ValueError, TypeError):
            continue
        t = d.get("tmux") or ""
        if not t.endswith("." + bolme):
            continue
        # Bölme kimliği başka tmux sunucusunda da olabilir: süreç bu bölmenin soyundan mı?
        if ebeveyn is None:
            ebeveyn = surec_agaci()
        if bolme_pid and not soyundan(pid, bolme_pid, ebeveyn):
            continue
        adaylar.append((int(d.get("statusUpdatedAt") or 0), yol, d))
    if not adaylar:
        return None
    _, durum_yolu, d = max(adaylar, key=lambda x: x[0])
    if not d.get("cwd") or not d.get("sessionId"):
        return None
    j = os.path.expanduser("~/.claude/projects/%s/%s.jsonl" % (
        re.sub(r"[^A-Za-z0-9]", "-", d["cwd"]), d["sessionId"]))
    return j, durum_yolu


def durum_oku(yol):
    try:
        with open(yol) as f:
            return json.load(f).get("status") or ""
    except Exception:
        return ""


DURUM = {"busy": "busy", "waiting": "waiting", "needs_user": "waiting", "blocked": "waiting", "idle": "idle"}


def kutu(hedef):
    """Claude onay/soru beklerken ekranın alt kısmı (yalnız metin)."""
    o = tmux("capture-pane", "-p", "-J", "-t", hedef)
    if not o:
        return None
    satirlar = [s.rstrip() for s in o.splitlines()]
    while satirlar and not satirlar[-1].strip():
        satirlar.pop()
    alt = satirlar[-24:]
    # Kutunun üst kenarından başla (varsa).
    for i in range(len(alt) - 1, -1, -1):
        s = alt[i].lstrip()
        if s.startswith("╭") or (s.startswith("─" * 8) and i < len(alt) - 2):
            alt = alt[i:]
            break
    while alt and not alt[0].strip():
        alt.pop(0)
    return "\n".join(alt) or None


# ---------------------------------------------------------------- kipler

def izle(yol, son, hedef, durum_yolu):
    """Transkripti izle. `son` verilirse oradan (yeniden bağlanma), yoksa sondan ILK_ADET ileti."""
    yaz({"k": "kaynak", "yol": yol})
    try:
        boy = os.path.getsize(yol)
    except OSError:
        boy = 0
    if son is not None and 0 <= son <= boy:
        konum = son
    else:
        # Yarım kalmış son satır sonraki okumaya kalsın.
        konum = tam_son(yol, boy)
        o, bas = geriye_oku(yol, konum, ILK_ADET) if konum else ([], 0)
        yaz({"k": "ogeler", "o": o, "bas": bas, "son": konum})
    kalan = b""
    son_durum, son_kutu, son_kontrol, son_nabiz = None, None, 0.0, time.time()
    f = open(yol, "rb") if os.path.exists(yol) else None
    if f:
        f.seek(konum)
    while True:
        veri = f.read() if f else b""
        if veri:
            ham = kalan + veri
            nl = ham.rfind(b"\n")
            if nl >= 0:
                tam, kalan = ham[: nl], ham[nl + 1:]
                bas = konum
                konum += len(tam) + 1
                o = satirlari_coz(tam, bas)
                if o:
                    yaz({"k": "ogeler", "o": o, "son": konum, "yeni": True})
            else:
                kalan = ham
        simdi = time.time()
        if hedef and simdi - son_kontrol >= 1.0:
            son_kontrol = simdi
            # Oturum değişti mi (/clear, yeni Claude)?
            b = claude_bul(hedef)
            if b and b[0] != yol:
                return b
            if b:
                durum_yolu = b[1]
            s = DURUM.get(durum_oku(durum_yolu) if durum_yolu else "", "idle")
            k = kutu(hedef) if s == "waiting" else None
            if s != son_durum or k != son_kutu:
                son_durum, son_kutu = s, k
                yaz({"k": "durum", "s": s, "kutu": k})
        if simdi - son_nabiz >= 10:
            son_nabiz = simdi
            yaz({"k": "nabiz"})
        if f is None and os.path.exists(yol):
            f = open(yol, "rb")
            f.seek(konum)
        if girdi_kapandi(0.25 if veri else 0.4):
            return None


def ekran(hedef):
    onceki = []
    son_nabiz = son_ara = time.time()
    while True:
        # Bölmede Claude başladıysa (ör. güven sorusu geçildi) istemci konuşma görünümüne dönsün.
        if time.time() - son_ara >= 2:
            son_ara = time.time()
            if claude_bul(hedef):
                yaz({"k": "claude"})
                return
        o = tmux("capture-pane", "-p", "-J", "-e", "-S", "-3000", "-t", hedef)
        if o is None:
            yaz({"k": "yok", "neden": "pane"})
            return
        satirlar = [s.rstrip() for s in o.split("\n")]
        while satirlar and not re.sub(r"\x1b\[[0-9;:]*m", "", satirlar[-1]).strip():
            satirlar.pop()
        if satirlar != onceki:
            # Ortak baş (tarih sınırında kayma olursa baştan).
            n = 0
            m = min(len(satirlar), len(onceki))
            while n < m and satirlar[n] == onceki[n]:
                n += 1
            yaz({"k": "ekran", "kes": n, "ek": satirlar[n:]})
            onceki = satirlar
            bekle = 0.3
        else:
            bekle = 0.8
        if time.time() - son_nabiz >= 10:
            son_nabiz = time.time()
            yaz({"k": "nabiz"})
        if girdi_kapandi(bekle):
            return


def ajan_yolu(aid):
    adaylar = glob.glob(os.path.expanduser("~/.claude/projects/*/*/subagents/agent-%s.jsonl" % aid))
    return max(adaylar, key=os.path.getmtime) if adaylar else None


def main():
    kip = ARGS[0] if ARGS else ""
    if kip == "gecmis":
        yol, bitis = arg("--yol"), int(arg("--bitis", "0"))
        try:
            o, bas = geriye_oku(yol, bitis, SAYFA_ADET) if bitis > 0 else ([], 0)
        except OSError:
            o, bas = [], 0
        yaz({"k": "ogeler", "o": o, "bas": bas})
        return 0
    if kip == "ekran":
        ekran(arg("--hedef"))
        return 0
    if kip == "ajan":
        yol = ajan_yolu(arg("--ajan") or "")
        if not yol:
            yaz({"k": "yok", "neden": "agent"})
            return 0
        son = arg("--son")
        izle(yol, int(son) if son and arg("--yol") == yol else None, None, None)
        return 0
    if kip == "claude":
        hedef = arg("--hedef")
        b = claude_bul(hedef)
        if not b:
            yaz({"k": "yok", "neden": "claude"})
            return 0
        son = arg("--son")
        son = int(son) if son and arg("--yol") == b[0] else None
        while b:
            b = izle(b[0], son, hedef, b[1])
            son = None
        return 0
    sys.stderr.write("usage: okuma.py claude|ajan|gecmis|ekran …\n")
    return 2


if __name__ == "__main__" or "TINUX_ARGS" in globals():
    try:
        sys.exit(main())
    except (KeyboardInterrupt, BrokenPipeError):
        sys.exit(0)
