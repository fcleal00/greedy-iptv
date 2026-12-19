"""📘 tv_extras.py — arquivos leves para os apps de TV (Roku) e para o Descobrir sem chave.

Roda na rotina diária, depois do guia (epg.xml) e dos metadados do TMDB. Grava em playlists/:

  guide.json     Guia de TV compacto: programas de 1 h atrás até 12 h à frente, por canal.
                 {"generated": "...", "ids": {"canal": [[inicio, fim, "título"], ...]},
                  "names": {"nomecanal": "canal"}}
                 (inicio/fim em segundos desde 1970, UTC). O Roku não abre .gz nem XML grande; JSON pequeno sim.
  discover.json  Descobrir: filmes e séries em alta no TMDB, com pôster, sinopse, nota, trailer (YouTube) e onde assistir
                 legalmente na região (DISCOVER_REGION, padrão BR). Marca o que já existe grátis no Greedy.
                 Precisa do segredo TMDB_API_KEY (o mesmo do organizador); sem ele, só o guide.json é gerado.

Nada aqui contém vídeo: o Descobrir só informa onde assistir. Os links tocáveis continuam vindo das listas
que passaram pelo filtro legal.
Uso: python tools/tv_extras.py playlists
"""
import json, os, re, sys, time, urllib.parse, urllib.request
import xml.etree.ElementTree as ET
from datetime import datetime, timezone

HOURS_AHEAD = 12
REGION = os.environ.get("DISCOVER_REGION", "BR")
LANG = "pt-BR"


# 📘 key(nome): o mesmo "nome simplificado" que o Roku calcula (minúsculas, só letras a-z e números)
def key(name):
    return re.sub(r"[^a-z0-9]", "", name.split(" [")[0].lower())


def xmltv_time(s):
    s = s.strip()
    dt = datetime.strptime(s[:14], "%Y%m%d%H%M%S")
    off = re.search(r"([+-])(\d\d)(\d\d)$", s)
    secs = dt.replace(tzinfo=timezone.utc).timestamp()
    if off:
        sign = 1 if off.group(1) == "+" else -1
        secs -= sign * (int(off.group(2)) * 3600 + int(off.group(3)) * 60)
    return int(secs)


# 📘 guide(pasta): lê playlists/epg.xml (gerado pelo epg_build.py) e grava guide.json
def guide(folder):
    src = os.path.join(folder, "epg.xml")
    if not os.path.exists(src):
        print("! epg.xml não existe — guide.json não foi gerado")
        return
    now = int(time.time())
    lo, hi = now - 3600, now + HOURS_AHEAD * 3600
    ids, names = {}, {}
    for _, el in ET.iterparse(src, events=("end",)):
        if el.tag == "channel":
            cid = el.get("id", "")
            for d in el.findall("display-name"):
                if d.text and key(d.text):
                    names.setdefault(key(d.text), cid)
            el.clear()
        elif el.tag == "programme":
            try:
                a, b = xmltv_time(el.get("start")), xmltv_time(el.get("stop"))
            except Exception:
                el.clear(); continue
            if b > lo and a < hi:
                t = el.find("title")
                ids.setdefault(el.get("channel", ""), []).append([a, b, (t.text or "").strip()[:80] if t is not None else ""])
            el.clear()
    for v in ids.values():
        v.sort()
    # nomes das listas (para canais sem tvg-id no guia): nome do canal → id usado no guia
    out = {"generated": datetime.now(timezone.utc).isoformat(timespec="minutes"), "ids": ids, "names": names}
    with open(os.path.join(folder, "guide.json"), "w", encoding="utf-8") as f:
        json.dump(out, f, ensure_ascii=False, separators=(",", ":"))
    print(f"✓ guide.json: {len(ids)} canais, {sum(len(v) for v in ids.values())} programas")


# 📘 tmdb(caminho, parâmetros): consulta a API do TMDB (aceita chave v3 ou token de leitura v4)
def tmdb(path, **params):
    k = os.environ.get("TMDB_API_KEY", "").strip()
    params.setdefault("language", LANG)
    headers = {"accept": "application/json"}
    if k.startswith("eyJ"):
        headers["Authorization"] = "Bearer " + k
    else:
        params["api_key"] = k
    url = "https://api.themoviedb.org/3" + path + "?" + urllib.parse.urlencode(params)
    with urllib.request.urlopen(urllib.request.Request(url, headers=headers), timeout=20) as r:
        return json.load(r)


# 📘 greedy_free(pasta): filmes e séries que já existem nas listas sob demanda (pelo tmdb-id) → link tocável
def greedy_free(folder):
    films, shows = {}, set()
    for fn in os.listdir(folder):
        if not fn.endswith("-vod.m3u") or "clipes" in fn:
            continue
        lines = open(os.path.join(folder, fn), encoding="utf-8").read().splitlines()
        for i, ln in enumerate(lines):
            m = re.search(r'tmdb-id="(\d+)"', ln)
            if not m or i + 1 >= len(lines):
                continue
            if re.search(r'group-title="(Séries|Desenhos) · ', ln) or "series" in fn:
                shows.add(int(m.group(1)))
            else:
                films.setdefault(int(m.group(1)), lines[i + 1].strip())
    return films, shows


def discover(folder):
    if not os.environ.get("TMDB_API_KEY"):
        print("! TMDB_API_KEY não configurada — discover.json não foi gerado")
        return
    films, shows = greedy_free(folder)
    out = {"generated": datetime.now(timezone.utc).isoformat(timespec="minutes"), "region": REGION}
    for kind, t in (("filmes", "movie"), ("series", "tv")):
        items, seen = [], set()
        for page in (1, 2):
            for r in tmdb(f"/trending/{t}/week", page=page).get("results", []):
                if r.get("adult") or r["id"] in seen or not r.get("poster_path"):
                    continue
                seen.add(r["id"])
                prov = []
                try:
                    wp = tmdb(f"/{t}/{r['id']}/watch/providers").get("results", {}).get(REGION, {})
                    for group in ("flatrate", "free", "ads"):
                        for p in wp.get(group, []):
                            if p["provider_name"] not in prov:
                                prov.append(p["provider_name"])
                except Exception:
                    pass
                # 📘 trailer: chave do vídeo no YouTube (prefere dublado/legendado em português, senão inglês)
                yt = ""
                try:
                    vids = tmdb(f"/{t}/{r['id']}/videos", include_video_language="pt,en,null").get("results", [])
                    vids = [v for v in vids if v.get("site") == "YouTube"]
                    vids.sort(key=lambda v: (v.get("type") != "Trailer", v.get("iso_639_1") != "pt", not v.get("official")))
                    if vids:
                        yt = vids[0]["key"]
                except Exception:
                    pass
                date = r.get("release_date") or r.get("first_air_date") or ""
                it = {"id": r["id"], "t": t, "name": r.get("title") or r.get("name"), "year": int(date[:4]) if date[:4].isdigit() else 0,
                      "poster": r["poster_path"], "vote": round(r.get("vote_average") or 0, 1),
                      "overview": (r.get("overview") or "")[:500], "prov": prov[:6], "yt": yt}
                if t == "movie" and r["id"] in films:
                    it["url"] = films[r["id"]]
                if t == "tv" and r["id"] in shows:
                    it["greedy"] = True
                items.append(it)
        out[kind] = items
    with open(os.path.join(folder, "discover.json"), "w", encoding="utf-8") as f:
        json.dump(out, f, ensure_ascii=False, separators=(",", ":"))
    print(f"✓ discover.json: {len(out['filmes'])} filmes, {len(out['series'])} séries ({REGION})")


if __name__ == "__main__":
    folder = sys.argv[1] if len(sys.argv) > 1 else "playlists"
    guide(folder)
    try:
        discover(folder)
    except Exception as e:
        print(f"! Descobrir: {e}")
