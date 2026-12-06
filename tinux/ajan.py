#!/usr/bin/env python3
# Tinux: alt ajan izleyici. Claude Code alt ajanının transkriptini okunur biçimde basar ve
# izler (salt-okunur; ajana hiçbir şey göndermez, hiçbir yere yazmaz).
#   ajan.py <ajan-id> [--tum]
# Tinux bunu oturumun yaşadığı makinede çalıştırır; uzakta kurulum gerekmez (betik komut
# satırında base64 olarak gider). Yalnız standart kütüphane. Transkript biçimi Claude Code
# sürümüyle değişebilir: bilinmeyen kayıtlar sessizce atlanır.
import glob
import json
import os
import shutil
import sys
import textwrap
import time

ARGS = globals().get("TINUX_ARGS") or sys.argv[1:]
SON_N = 150

R = "\033[0m"
KALIN = "\033[1m"
SOLUK = "\033[2m"
CAMGOBEGI = "\033[36m"
SARI = "\033[33m"
KIRMIZI = "\033[31m"
YESIL = "\033[32m"
MOR = "\033[35m"


def genislik():
    return max(40, min(shutil.get_terminal_size((100, 30)).columns, 140) - 2)


def sar(metin, onek="", renk=""):
    w = genislik() - len(onek)
    satirlar = []
    for p in (metin or "").splitlines() or [""]:
        parca = textwrap.wrap(p, w, replace_whitespace=False, drop_whitespace=False) or [""]
        satirlar.extend(parca)
    return "\n".join(onek + renk + s + (R if renk else "") for s in satirlar)


def tek_satir(s, n=None):
    s = " ".join(str(s or "").split())
    n = n or genislik() - 8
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
                out.append("[görsel]")
        return "\n".join(out)
    return ""


class Gosterici:
    def __init__(self):
        self.ilk_istem = True
        self.rapor = None
        self.son_metin = None

    def bas(self, k):
        """Bir transkript kaydını yazdır; bir şey yazdırdıysa True."""
        if not isinstance(k, dict):
            return
        t = k.get("type")
        m = k.get("message") if isinstance(k.get("message"), dict) else None
        if t == "user" and m:
            c = m.get("content")
            if isinstance(c, str):
                self.kullanici(c)
            elif isinstance(c, list):
                for b in c:
                    if not isinstance(b, dict):
                        continue
                    if b.get("type") == "tool_result":
                        metin = sonuc_metni(b.get("content"))
                        satir = metin.strip().splitlines()
                        hata = b.get("is_error")
                        ozet = tek_satir(satir[0] if satir else "(boş)")
                        ek = "  (+%d satır)" % (len(satir) - 1) if len(satir) > 1 else ""
                        print(("  " + KIRMIZI + "↳ " if hata else "  " + SOLUK + "↳ ") + ozet + ek + R)
                    elif b.get("type") == "text":
                        self.kullanici(b.get("text") or "")
        elif t == "assistant" and m:
            for b in m.get("content") or []:
                if not isinstance(b, dict):
                    continue
                if b.get("type") == "text" and (b.get("text") or "").strip():
                    self.son_metin = b["text"]
                    print()
                    print(sar(b["text"].strip()))
                elif b.get("type") == "tool_use":
                    ad = b.get("name") or "?"
                    girdi = b.get("input") or {}
                    if ad in ("SubagentHandback",) and isinstance(girdi, dict):
                        self.rapor = girdi.get("message") or ""
                        print(SARI + "▸ " + KALIN + ad + R + SOLUK + "  (son rapor aşağıda)" + R)
                        continue
                    if ad == "SendMessage" and isinstance(girdi, dict) and girdi.get("message"):
                        print(SARI + "▸ " + KALIN + ad + R + SOLUK + " → " + str(girdi.get("to") or "") + R)
                        print(sar(str(girdi.get("message")).strip(), "  │ ", MOR))
                        continue
                    print(SARI + "▸ " + KALIN + ad + R + "  " + SOLUK + tek_satir(arac_ozeti(ad, girdi), genislik() - len(ad) - 6) + R)
        elif t == "system" and k.get("subtype") in ("compact_boundary",):
            print(SOLUK + "── bağlam özetlendi ──" + R)

    def kullanici(self, c):
        c = c.strip()
        if not c:
            return
        if self.ilk_istem:
            self.ilk_istem = False
            print(CAMGOBEGI + KALIN + "Görev" + R)
            print(sar(c, "  ", CAMGOBEGI))
            print()
            return
        satir = c.splitlines()
        kisa = "\n".join(satir[:6]) + ("\n…" if len(satir) > 6 else "")
        print()
        print(MOR + "▷ gelen mesaj" + R)
        print(sar(kisa, "  │ ", MOR))


def bul(aid):
    adaylar = glob.glob(os.path.expanduser("~/.claude/projects/*/*/subagents/agent-%s.jsonl" % aid))
    if not adaylar:
        return None
    return max(adaylar, key=os.path.getmtime)


def bitti_mi(yol):
    try:
        with open(yol[: -len(".jsonl")] + ".meta.json") as f:
            return bool(json.load(f).get("finished"))
    except Exception:
        return False


def tus_bekle():
    try:
        import termios
        import tty
        fd = sys.stdin.fileno()
        eski = termios.tcgetattr(fd)
        try:
            tty.setcbreak(fd)
            while True:
                ch = os.read(fd, 1)
                if ch in (b"q", b"Q", b"\r", b"\n", b"\x1b", b"\x03", b""):
                    return
        finally:
            termios.tcsetattr(fd, termios.TCSADRAIN, eski)
    except Exception:
        try:
            input()
        except Exception:
            pass


def main():
    if not ARGS or ARGS[0] in ("-h", "--help"):
        print("kullanım: ajan.py <ajan-id> [--tum]")
        return 2
    aid = ARGS[0]
    tum = "--tum" in ARGS
    yol = bul(aid)
    if not yol:
        print(KIRMIZI + "Alt ajan bulunamadı: " + aid + R)
        tus_bekle()
        return 1
    try:
        with open(yol[: -len(".jsonl")] + ".meta.json") as f:
            meta = json.load(f)
    except Exception:
        meta = {}
    baslik = meta.get("description") or aid
    tur = meta.get("agentType") or ""
    sys.stdout.write("\033]0;" + tek_satir("ajan · " + baslik, 60) + "\007")
    print(KALIN + baslik + R + SOLUK + ("  · " + tur if tur else "") + "  · " + aid[:10] + "  · salt-okunur" + R)
    print(SOLUK + "─" * min(genislik(), 60) + R)

    g = Gosterici()
    f = open(yol, "rb")
    kayitlar = []
    kalan = b""
    veri = f.read()
    parcalar = (kalan + veri).split(b"\n")
    kalan = parcalar.pop()
    for p in parcalar:
        try:
            kayitlar.append(json.loads(p))
        except Exception:
            pass
    gorunur = [k for k in kayitlar if isinstance(k, dict) and k.get("type") in ("user", "assistant", "system")]
    # Görev her zaman başta; uzun geçmişte son SON_N kayıt.
    if not tum and len(gorunur) > SON_N + 1:
        g.bas(gorunur[0])
        print(SOLUK + "… %d kayıt atlandı (tümü için: --tum) …" % (len(gorunur) - SON_N - 1) + R)
        gorunur = gorunur[-SON_N:]
        g.ilk_istem = False
    for k in gorunur:
        g.bas(k)
    sys.stdout.flush()

    sessiz = 0.0
    while True:
        veri = f.read()
        if veri:
            sessiz = 0.0
            parcalar = (kalan + veri).split(b"\n")
            kalan = parcalar.pop()
            for p in parcalar:
                try:
                    g.bas(json.loads(p))
                except Exception:
                    pass
            sys.stdout.flush()
            continue
        if bitti_mi(yol) and sessiz >= 1.0:
            break
        time.sleep(0.5)
        sessiz += 0.5

    print()
    if g.rapor is not None:
        print(YESIL + KALIN + "Son rapor" + R)
        print(sar(g.rapor.strip(), "  ", ""))
        print()
    print(YESIL + "── bitti ──" + R + SOLUK + "  (kapatmak için q)" + R)
    sys.stdout.flush()
    tus_bekle()
    return 0


if __name__ == "__main__" or "TINUX_ARGS" in globals():
    try:
        sys.exit(main())
    except KeyboardInterrupt:
        sys.exit(0)
