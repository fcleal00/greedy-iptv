#!/usr/bin/env python3
"""Greedy IPTV — build a small EPG (XMLTV) for the channels in a playlist.

Takes one or more XMLTV sources (URL or file, .xml or .xml.gz) — e.g. the US guide listed in
iptv-org/epg GUIDES.md and the Brazil guide grabbed with iptv-org/epg — keeps only channels present
in the playlist (matched by tvg-id, ignoring the @SD/@HD suffix) and programmes from 2 h ago to +48 h.
Usage: python3 epg_build.py --playlist playlists/greedy-all.m3u --source A --source B --out playlists/epg.xml
       (writes epg.xml and epg.xml.gz)
"""
import argparse, gzip, io, re, sys, unicodedata, urllib.request
import xml.etree.ElementTree as ET
from datetime import datetime, timedelta, timezone


# 📘 open_source(src): abre um guia XMLTV, seja um link (https://...) ou um arquivo local (/tmp/epg-br.xml),
# 📘 descompactando .gz automaticamente.
def open_source(src):
    if re.match(r"https?://", src):
        req = urllib.request.Request(src, headers={"User-Agent": "GreedyIPTV/1.0"})
        data = urllib.request.urlopen(req, timeout=180).read()
    else:
        data = open(src, "rb").read()
    if data[:2] == b"\x1f\x8b":
        data = gzip.decompress(data)
    return io.BytesIO(data)


# 📘 norm(s): normaliza nomes de canal para comparar ("TV Globo HD" → "tvglobo") quando o tvg-id não bate.
def norm(s):
    s = unicodedata.normalize("NFD", s.lower())
    s = "".join(ch for ch in s if unicodedata.category(ch) != "Mn")
    s = re.sub(r"\b(hd|sd|fhd|uhd|4k|tv|channel|canal)\b", "", s)
    return re.sub(r"[^a-z0-9]", "", s)


# 📘 xmltv_time(s): converte o horário XMLTV ("20261213200000 +0000") em data/hora para filtrar a janela.
def xmltv_time(s):
    s = s.strip()
    dt = datetime.strptime(s[:14], "%Y%m%d%H%M%S")
    tz = s[14:].strip()
    if re.match(r"^[+-]\d{4}$", tz):
        off = timedelta(hours=int(tz[1:3]), minutes=int(tz[3:5])) * (1 if tz[0] == "+" else -1)
        return dt.replace(tzinfo=timezone(off))
    return dt.replace(tzinfo=timezone.utc)


# 📘 main(): chamada pelo workflow ("Trim EPG..."). Lê os canais do greedy-all.m3u, abre cada guia (--source),
# 📘 guarda só os programas desses canais entre 2 h atrás e 48 h à frente, e grava epg.xml e epg.xml.gz
# 📘 (o app baixa o .gz ao abrir para montar a aba Guia).
def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--playlist", required=True)
    ap.add_argument("--source", action="append", required=True)
    ap.add_argument("--out", default="epg.xml")
    ap.add_argument("--hours", type=int, default=48)
    a = ap.parse_args()

    text = open(a.playlist, encoding="utf-8").read()
    wanted = {i.split("@")[0].lower() for i in re.findall(r'tvg-id="([^"]+)"', text)}
    names = {norm(n.split(" [")[0]) for n in re.findall(r"^#EXTINF[^\n]*,(.+)$", text, re.M)}
    names.discard("")
    now = datetime.now(timezone.utc)
    lo, hi = now - timedelta(hours=2), now + timedelta(hours=a.hours)

    root = ET.Element("tv", {"generator-info-name": "Greedy IPTV (iptv-org/epg sources)"})
    channels, programmes, have = [], [], set()
    for src in a.source:
        try:
            for _, el in ET.iterparse(open_source(src), events=("end",)):
                if el.tag == "channel":
                    cid = el.get("id", "").split("@")[0].lower()
                    if cid not in wanted and any(norm(d.text or "") in names for d in el.findall("display-name")):
                        wanted.add(cid)   # matched by channel name (playlist entry without tvg-id)
                    if cid in wanted and cid not in have:
                        el.set("id", cid); channels.append(el); have.add(cid)
                    else:
                        el.clear()
                elif el.tag == "programme":
                    cid = el.get("channel", "").split("@")[0].lower()
                    try:
                        keep = cid in wanted and xmltv_time(el.get("stop")) > lo and xmltv_time(el.get("start")) < hi
                    except Exception:
                        keep = False
                    if keep:
                        el.set("channel", cid); programmes.append(el)
                    else:
                        el.clear()
            print(f"✓ {src}")
        except Exception as e:
            print(f"! {src}: {e}", file=sys.stderr)
    root.extend(channels); root.extend(sorted(programmes, key=lambda p: (p.get("channel"), p.get("start"))))
    data = ET.tostring(root, encoding="utf-8", xml_declaration=True)
    open(a.out, "wb").write(data)
    open(a.out + ".gz", "wb").write(gzip.compress(data))
    print(f"{len(channels)} channels with guide, {len(programmes)} programmes -> {a.out}(.gz)")


if __name__ == "__main__":
    main()
