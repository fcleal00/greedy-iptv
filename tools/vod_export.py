#!/usr/bin/env python3
"""Greedy IPTV — on-demand films and series as M3U, from the Internet Archive.

Legal criteria: only items whose license is public domain or Creative Commons
(licenseurl contains 'publicdomain' or 'creativecommons'), adult subjects excluded.
Films : collection feature_films   Series: collection classic_tv (one entry per episode)
Also: WikiFlix (Wikidata films with copyright status = public domain and a video) and the
Library of Congress National Screening Room (only titles offered as MP4 download).
Also: Desenhos up to 2000 (Classic Cartoons + Wikidata animation, public domain) and Clipes
(Wikimedia Commons music videos, reviewed free licenses).
Outputs: greedy-filmes-vod.m3u, greedy-series-vod.m3u, greedy-wikiflix-vod.m3u, greedy-loc-vod.m3u,
         greedy-desenhos-vod.m3u, greedy-clipes-vod.m3u (+ counts in vod-report.json)
Optional: set TMDB_API_KEY (your own free TMDB key) to use TMDB posters. TMDB is metadata only.
This product uses the TMDB API but is not endorsed or certified by TMDB.
Usage: python3 vod_export.py --out playlists [--films 300] [--series 60]
"""
import argparse, concurrent.futures as cf, gzip, json, os, re, sys, time, urllib.error, urllib.parse, urllib.request
from datetime import datetime, timezone

# 📘 Filtros de busca no Internet Archive: só domínio público / Creative Commons (LICENSE) e sem conteúdo adulto (SAFE).
# 📘 QUERY: a busca de cada aba. PREF: ordem de preferência de formato de vídeo (h.264 toca no iPhone e no navegador).
LICENSE = "(licenseurl:*publicdomain* OR licenseurl:*creativecommons*)"
SAFE = ("NOT subject:(sex OR erotic OR erotica OR adult OR nudity OR nudist OR sexploitation OR exploitation) "
        "AND NOT title:(sex OR nude OR erotic)")
QUERY = {"filmes": f"collection:(feature_films) AND mediatype:movies AND {LICENSE} AND {SAFE}",
         "series": f"collection:(classic_tv) AND mediatype:movies AND {LICENSE} AND {SAFE}"}
PREF = ["h.264", "h.264 IA", "MPEG4", "512Kb MPEG4"]
UA = {"User-Agent": "GreedyIPTV/1.0 (vod export)"}


# 📘 get_json(url): baixa e lê um JSON (APIs do Archive, Wikidata, LoC, Commons). Base de todas as outras funções.
# 📘 v2.5 · relógio: o passo do workflow tem 15 min. O script para sozinho antes (--minutes, padrão 13): o que
#    não deu tempo fica com a lista do dia anterior em vez de o GitHub matar o processo no meio.
DEADLINE = [time.time() + 13 * 60]


def left():
    return DEADLINE[0] - time.time()


def get_json(url, timeout=60):
    """v2.5.3: timeout é o tempo TOTAL da resposta (antes valia por pedaço: um servidor mandando devagar um JSON
    enorme prendia a conexão por minutos sem nunca "estourar")."""
    if left() <= 0: raise TimeoutError("sem tempo neste passo")
    t = max(5, min(timeout, left()))
    end, buf = time.time() + t, []
    with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=t) as r:
        while True:
            chunk = r.read1(65536)
            if not chunk: break
            buf.append(chunk)
            if time.time() > end: raise TimeoutError(f"resposta lenta (> {t:.0f} s)")
    return json.loads(b"".join(buf))


# 📘 v2.5 · save(out, fn, lines): grava a lista, MAS se a nova tiver menos da metade dos itens da anterior (fonte fora do
#    ar, API com erro, tempo esgotado), mantém a anterior. Ex.: 01/01 a Biblioteca do Congresso deu 404 na página 2
#    e a lista caiu de 426 para 150 títulos.
def save(out, fn, lines):
    path, new = os.path.join(out, fn), sum(1 for l in lines if l.startswith("#EXTINF"))
    try:
        old = sum(1 for l in open(path, encoding="utf-8") if l.startswith("#EXTINF"))
    except FileNotFoundError:
        old = 0
    if old >= 20 and new < old * 0.5:
        print(f"! {fn}: veio com {new} itens (antes {old}) — mantida a lista anterior", flush=True)
        return {"entries": old, "kept_previous": True, "new_would_be": new}
    with open(path, "w", encoding="utf-8") as f:
        f.write("\n".join(lines) + "\n")
    return {"entries": new}


# 📘 search(kind, rows): pede ao Internet Archive os itens mais baixados de um tipo ("filmes" ou "series").
def search(kind, rows):
    qs = urllib.parse.urlencode([("q", QUERY[kind]), ("fl[]", "identifier"), ("fl[]", "title"), ("fl[]", "year"),
                                 ("fl[]", "licenseurl"), ("fl[]", "downloads"), ("rows", rows), ("output", "json"),
                                 ("sort[]", "downloads desc")])
    return get_json("https://archive.org/advancedsearch.php?" + qs)["response"]["docs"]


# 📘 videos(identifier, files): escolhe, entre os arquivos de um item, os vídeos no melhor formato da lista PREF.
# 📘 Para séries devolve vários (episódios); para filmes, o principal.
def videos(identifier, files):
    best = {}
    for f in files:
        name = f.get("name", "")
        if not name.lower().endswith(".mp4"):
            continue
        key = f.get("original", name) if f.get("source") == "derivative" else name
        rank = PREF.index(f.get("format")) if f.get("format") in PREF else 9
        if key not in best or rank < best[key][1]:
            best[key] = (f, rank)
    out = []
    for key, (f, _) in best.items():
        path = "/".join(urllib.parse.quote(p) for p in f["name"].split("/"))
        title = (f.get("title") or re.sub(r"\.[^.]+$", "", key)).replace("_", " ").strip()
        try: length = float(f.get("length") or 0)
        except ValueError: length = 0.0
        out.append({"name": title, "length": length,
                    "url": f"https://archive.org/download/{urllib.parse.quote(identifier)}/{path}"})
    return sorted(out, key=lambda v: [int(t) if t.isdigit() else t.lower() for t in re.split(r"(\d+)", v["name"])])


# 📘 item_files(doc): busca a lista de arquivos de um item do Archive (API /metadata).
# 📘 v2.5.2 · CACHE (playlists/ia-cache.json.gz): a lista de arquivos de um filme de domínio público quase nunca muda,
#    mas era baixada de novo TODO dia para ~1.900 itens (WikiFlix + desenhos + filmes + séries). O Archive responde
#    devagar a tantas consultas seguidas: em 01/01 só os desenhos levaram 10 min. Agora cada item fica guardado
#    IA_DAYS dias (só os .mp4, que é o que os apps usam) e, por dia, só os novos ou vencidos são consultados.
#    Cada consulta tem no máximo 20 s: item que trava não prende mais a fila.
IA_CACHE, IA_DAYS, IA_PATH = {}, 21, [None]
TODAY = int(time.time() // 86400)


def ia_cache_load(out):
    IA_PATH[0] = os.path.join(out, "ia-cache.json.gz")
    try:
        with gzip.open(IA_PATH[0], "rt", encoding="utf-8") as f:
            IA_CACHE.update(json.load(f))
    except Exception:
        pass


def ia_cache_save():
    if not IA_PATH[0]: return
    keep = {k: v for k, v in IA_CACHE.items() if TODAY - v.get("d", 0) <= IA_DAYS * 2}
    with gzip.open(IA_PATH[0], "wt", encoding="utf-8") as f:
        json.dump(keep, f, ensure_ascii=False, separators=(",", ":"))


def item_files(doc):
    ident = doc["identifier"]
    c = IA_CACHE.get(ident)
    # cada item vence num dia diferente (hash), para não renovar tudo no mesmo dia
    if c and TODAY - c["d"] < IA_DAYS - (sum(map(ord, ident)) % 5):
        return doc, c["f"]
    if left() <= 0: return doc, (c or {}).get("f", [])
    try:     # /files devolve só a lista de arquivos (bem menor que o /metadata completo)
        j = get_json(f"https://archive.org/metadata/{urllib.parse.quote(ident)}/files", timeout=15)
        files = j.get("result") if isinstance(j, dict) else None
        if not isinstance(files, list):          # formato inesperado: usa o /metadata completo
            files = get_json("https://archive.org/metadata/" + urllib.parse.quote(ident), timeout=15).get("files", [])
    except Exception as e:
        print(f"! {ident}: {e}", file=sys.stderr)
        # falhou: usa a versão guardada, se houver, e só tenta de novo daqui a 3 dias
        IA_CACHE[ident] = {"d": TODAY - IA_DAYS + 3, "f": (c or {}).get("f", [])}
        return doc, IA_CACHE[ident]["f"]
    keep = [{k: f[k] for k in ("name", "format", "length", "original", "source", "title") if k in f}
            for f in files if str(f.get("name", "")).lower().endswith(".mp4")]
    IA_CACHE[ident] = {"d": TODAY, "f": keep}
    return doc, keep


# 📘 year_of(doc): extrai o ano do item (campo year ou date) para mostrar "Título (1950)".
def year_of(doc):
    m = re.search(r"\d{4}", str(doc.get("year", "")))
    return int(m.group()) if m else 0


# 📘 TMDB_KEY: chave do TMDB guardada como segredo do GitHub (Settings → Secrets → TMDB_API_KEY). Opcional:
# 📘 sem ela as listas saem sem pôster do TMDB, mas funcionam.
TMDB_KEY = os.environ.get("TMDB_API_KEY", "").strip()   # optional GitHub secret: TMDB posters on the VOD lists
_tmdb_cache = {}


# 📘 tmdb_poster(title, year, kind): procura o pôster oficial no TMDB (só imagem/metadado, nunca vídeo).
def tmdb_poster(title, year, kind):
    """Poster from TMDB (metadata only). Needs TMDB_API_KEY; returns '' when missing or not found."""
    if not TMDB_KEY:
        return ""
    clean = re.sub(r"\(\d{4}\)|\[[^\]]*\]", "", title).replace("_", " ").strip()
    key = (clean.lower(), year, kind)
    if key in _tmdb_cache:
        return _tmdb_cache[key]
    t = "tv" if kind == "series" else "movie"
    params = {"query": clean, "include_adult": "false", "language": "pt-BR"}
    if year:
        params["first_air_date_year" if t == "tv" else "year"] = year
    headers = dict(UA)
    if TMDB_KEY.startswith("eyJ"):
        headers["Authorization"] = "Bearer " + TMDB_KEY
    else:
        params["api_key"] = TMDB_KEY
    try:
        req = urllib.request.Request(f"https://api.themoviedb.org/3/search/{t}?" + urllib.parse.urlencode(params), headers=headers)
        res = json.load(urllib.request.urlopen(req, timeout=30)).get("results", [])
        path = res[0].get("poster_path") if res else None
    except Exception:
        path = None
    _tmdb_cache[key] = f"https://image.tmdb.org/t/p/w342{path}" if path else ""
    return _tmdb_cache[key]


# 📘 entry(...): monta as 2 linhas M3U de um título (#EXTINF com logo/grupo + link do vídeo).
def entry(title, url, logo, group, extra=""):
    t = title.replace(",", " ").replace("\n", " ").strip()
    return f'#EXTINF:-1 tvg-logo="{logo}" group-title="{group}"{extra},{t}\n{url}'


# 📘 WD_SPARQL: consulta ao Wikidata (projeto WikiFlix) — filmes marcados como DOMÍNIO PÚBLICO (P6216=Q19652)
# 📘 que têm arquivo de vídeo no Wikimedia Commons (P10) ou no Internet Archive (P724).
WD_SPARQL = """SELECT ?film (SAMPLE(?pt) AS ?ptl) (SAMPLE(?en) AS ?enl) (MIN(YEAR(?d)) AS ?year) (SAMPLE(?video) AS ?v) (SAMPLE(?ia) AS ?a) WHERE {
 ?film wdt:P31 wd:Q11424; wdt:P6216 wd:Q19652.
 OPTIONAL{?film wdt:P10 ?video} OPTIONAL{?film wdt:P724 ?ia}
 FILTER(BOUND(?video)||BOUND(?ia))
 FILTER NOT EXISTS {?film wdt:P136 wd:Q185529}
 OPTIONAL{?film wdt:P577 ?d}
 OPTIONAL{?film rdfs:label ?pt FILTER(LANG(?pt)="pt")}
 OPTIONAL{?film rdfs:label ?en FILTER(LANG(?en)="en")}
} GROUP BY ?film"""


# 📘 wikiflix(out): roda a consulta WD_SPARQL e grava greedy-wikiflix-vod.m3u.
# 📘 v2: wd_query(sparql): consulta o Wikidata com paciência. O servidor às vezes limita a "1 pedido por minuto"
#    (HTTP 429); antes isso derrubava a lista de desenhos inteira. Agora espera o tempo pedido e tenta até 3 vezes.
_WD_LAST = [0.0]


def wd_query(sparql, tries=3):
    url = "https://query.wikidata.org/sparql?" + urllib.parse.urlencode({"format": "json", "query": sparql})
    req = urllib.request.Request(url, headers={**UA, "Accept": "application/sparql-results+json"})
    for n in range(tries):
        wait = 65 - (time.time() - _WD_LAST[0])          # no máximo 1 consulta por minuto, como o Wikidata pede
        if left() < max(wait, 0) + 30: raise TimeoutError("sem tempo para o Wikidata")
        if _WD_LAST[0] and wait > 0: time.sleep(wait)
        try:
            _WD_LAST[0] = time.time()
            return json.load(urllib.request.urlopen(req, timeout=max(10, min(120, left()))))["results"]["bindings"]
        except urllib.error.HTTPError as e:
            if e.code not in (429, 502, 503, 504) or n == tries - 1: raise
            time.sleep(min(int(e.headers.get("Retry-After") or 65), max(0, left() - 30)))


# 📘 v2.1: ia_files_many(ids): baixa a lista de arquivos de vários itens do Archive AO MESMO TEMPO (12 por vez).
#    Antes era um por vez: com ~1.300 filmes do WikiFlix e ~500 desenhos, esse passo levava mais de 40 minutos.
def ia_files_many(ids):
    ids = sorted({i for i in ids if i})
    with cf.ThreadPoolExecutor(12) as ex:
        return {doc["identifier"]: files for doc, files in ex.map(lambda i: item_files({"identifier": i}), ids)}


def wikiflix(out):
    rows = wd_query(WD_SPARQL)
    files_of = ia_files_many(b.get("a", {}).get("value") for b in rows)
    lines = ["#EXTM3U"]
    for b in rows:
        title = (b.get("ptl") or b.get("enl") or {"value": b["film"]["value"].rsplit("/", 1)[-1]})["value"]
        yr = int(b["year"]["value"]) if "year" in b else 0
        ia = b.get("a", {}).get("value")
        video = b.get("v", {}).get("value", "").replace("http://", "https://", 1)
        if ia:   # prefer the Internet Archive copy (MP4 plays everywhere)
            vids = videos(ia, files_of.get(ia, []))
            if vids:
                best = max(vids, key=lambda v: v["length"])
                lines.append(entry(f"{title} ({yr})" if yr else title, best["url"], f"https://archive.org/services/img/{ia}",
                                   f"WikiFlix · Anos {yr // 10 * 10}" if yr else "WikiFlix"))
                continue
        if video:
            lines.append(entry(f"{title} ({yr})" if yr else title, video, video + "?width=240",
                               f"WikiFlix · Anos {yr // 10 * 10}" if yr else "WikiFlix"))
    return {"films": len(rows), **save(out, "greedy-wikiflix-vod.m3u", lines)}


# 📘 library_of_congress(out): filmes de domínio público do acervo da Biblioteca do Congresso dos EUA
# 📘 (API loc.gov, formato JSON) → greedy-loc-vod.m3u.
def library_of_congress(out):
    lines, page, seen = ["#EXTM3U"], 1, set()
    while page <= 8:   # 📘 ACELERADO: até 8 páginas (≈1.200 títulos olhados) em vez de 20; quase todos com vídeo vêm antes
        url = f"https://www.loc.gov/collections/national-screening-room/?fo=json&c=150&sp={page}&at=results,pagination"
        try:   # v2.1: página que falha encerra a busca, mas o que já veio é gravado · v2.5: tenta de novo 1 vez após 8 s
            try:
                j = get_json(url)
            except Exception:
                time.sleep(8); j = get_json(url)
        except Exception as e:
            print(f"! library_of_congress página {page}: {e}", file=sys.stderr)
            if page == 1: raise
            break
        for it in j.get("results", []):
            res = (it.get("resources") or [{}])[0]
            if not res.get("video"):
                continue   # only downloadable titles (believed public domain by the Library)
            yr = re.search(r"\d{4}", str(it.get("date", "")))
            title = str(it.get("title", "Sem título")).strip()
            title = re.sub(r"\s*\[\d{4}\]\s*$", "", title)          # v2: "... [1917]" duplicava o ano
            k = (re.sub(r"\W+", "", title.lower()), yr.group() if yr else "")
            if k in seen: continue                                   # v2: mesmo título + ano = repetido
            seen.add(k)
            lines.append(entry(f"{title} ({yr.group()})" if yr else title, res["video"], res.get("poster") or res.get("image", ""),
                               "Library of Congress"))
        if not (j.get("pagination") or {}).get("next"):
            break
        page += 1
    return save(out, "greedy-loc-vod.m3u", lines)


# 📘 CARTOON_MAX / WD_CARTOONS: desenhos só até o ano 2000 (pedido do Fred) — mesma consulta do Wikidata, trocando
# 📘 "filme" por "animação".
CARTOON_MAX = 2000
WD_CARTOONS = WD_SPARQL.replace("?film wdt:P31 wd:Q11424; wdt:P6216 wd:Q19652.",
    "{ ?film wdt:P31 wd:Q202866 } UNION { ?film wdt:P31 wd:Q11424; wdt:P136 wd:Q202866 } UNION { ?film wdt:P31 wd:Q17517379 }\n ?film wdt:P6216 wd:Q19652.")


# 📘 cartoons(out): junta desenhos clássicos do Internet Archive (coleção classic_cartoons) e do Wikidata,
# 📘 corta os posteriores a 2000 e grava greedy-desenhos-vod.m3u.
def cartoons(out):
    """Desenhos até 2000: Internet Archive Classic Cartoons (PD/CC) + Wikidata animation in the public domain."""
    lines, seen = ["#EXTM3U"], set()
    qs = urllib.parse.urlencode([("q", f"collection:(classic_cartoons) AND mediatype:movies AND {LICENSE} AND {SAFE}"),
                                 ("fl[]", "identifier"), ("fl[]", "title"), ("fl[]", "year"), ("rows", 300), ("output", "json")])
    docs = get_json("https://archive.org/advancedsearch.php?" + qs)["response"]["docs"]
    # 📘 ACELERADO: antes era map() (um desenho de cada vez, ~300 chamadas em fila); agora 8 ao mesmo tempo.
    with cf.ThreadPoolExecutor(12) as ex:
        pares = list(ex.map(item_files, [d for d in docs if year_of(d) <= CARTOON_MAX]))
    for doc, files in pares:
        vids = videos(doc["identifier"], files)
        if vids:
            seen.add(doc["identifier"]); yr = year_of(doc)
            best = max(vids, key=lambda v: v["length"])
            lines.append(entry(f"{doc.get('title', doc['identifier'])} ({yr})" if yr else str(doc.get("title", doc["identifier"])),
                               best["url"], f"https://archive.org/services/img/{doc['identifier']}", "Desenhos"))
    try:                                   # v2: se o Wikidata falhar, os desenhos do Archive continuam na lista
        rows = wd_query(WD_CARTOONS)
    except Exception as e:
        print(f"! desenhos/Wikidata: {e}", file=sys.stderr); rows = []
    files_of = ia_files_many(b.get("a", {}).get("value") for b in rows
                             if b.get("a", {}).get("value") not in seen and (int(b["year"]["value"]) if "year" in b else 0) <= CARTOON_MAX)
    for b in rows:
        yr = int(b["year"]["value"]) if "year" in b else 0
        if yr > CARTOON_MAX: continue
        title = (b.get("ptl") or b.get("enl") or {"value": "Desenho"})["value"]
        ia = b.get("a", {}).get("value")
        if ia and ia in seen: continue
        if ia:
            vids = videos(ia, files_of.get(ia, []))
            if vids:
                lines.append(entry(f"{title} ({yr})" if yr else title, max(vids, key=lambda v: v["length"])["url"], f"https://archive.org/services/img/{ia}", "Desenhos")); continue
        v = b.get("v", {}).get("value", "").replace("http://", "https://", 1)
        if v: lines.append(entry(f"{title} ({yr})" if yr else title, v, v + "?width=240", "Desenhos"))
    return save(out, "greedy-desenhos-vod.m3u", lines)


# 📘 v2: tidy_clip(nome): "BEHEMOTH - Off To War! (OFFICIAL MUSIC VIDEO).webm" → "Behemoth – Off To War!".
CLIP_NOISE = re.compile(r"\s*[\(\[]\s*(official|oficial|music|video|vídeo|clipe|clip|lyric|lyrics|audio|áudio|hd|4k|"
                        r"remaster(?:ed)?|visuali[sz]er|live|ao vivo|mv)[^\)\]]*[\)\]]", re.I)


def tidy_clip(name):
    s = re.sub(r"\.(webm|ogv|mp4|mov|mkv)$", "", name, flags=re.I)
    s = CLIP_NOISE.sub("", s)
    s = re.sub(r"\s*[-–]\s*(official )?(music ?video|musicvideo|videoclip|clipe)\s*$", "", s, flags=re.I)
    s = re.sub(r"[_]+", " ", s)
    s = re.sub(r"\s+[-–]\s+", " – ", re.sub(r"\s{2,}", " ", s)).strip(" -–")
    parts = s.split(" – ", 1)
    if parts[0].isupper() and len(parts[0]) > 4:           # artista em CAIXA ALTA → Capitalizado (siglas curtas ficam)
        parts[0] = " ".join(w.capitalize() if len(w) > 4 and w.isalpha() else w for w in parts[0].split())
    return " – ".join(parts) or name


# 📘 music_videos(out): clipes musicais com licença livre da categoria "Music videos" do Wikimedia Commons.
# 📘 Usa a versão .mov/.mp4 transcodificada (toca no iPhone) → greedy-clipes-vod.m3u.
def music_videos(out, pages=5):
    """Clipes: Wikimedia Commons Category:Music_videos (reviewed free licenses). MP4/MOV transcode when available."""
    lines, cont = ["#EXTM3U"], {}
    strip = lambda t: re.sub(r"\s+", " ", re.sub(r"<[^>]*>", "", t or "")).strip()
    for _ in range(pages):
        params = {"action": "query", "generator": "categorymembers", "gcmtitle": "Category:Music_videos", "gcmtype": "file", "gcmlimit": "200",
                  "prop": "videoinfo", "viprop": "url|derivatives|mediatype|extmetadata", "viurlwidth": "240",
                  "viextmetadatafilter": "LicenseShortName|Artist|ObjectName", "format": "json", **cont}
        j = get_json("https://commons.wikimedia.org/w/api.php?" + urllib.parse.urlencode(params))
        for pg in (j.get("query", {}).get("pages") or {}).values():
            vi = (pg.get("videoinfo") or [{}])[0]
            if vi.get("mediatype") != "VIDEO": continue
            md = vi.get("extmetadata", {})
            mp4 = next((d["src"] for d in vi.get("derivatives", []) if "mp4" in d.get("type", "") or "quicktime" in d.get("type", "")), None)
            name = tidy_clip(strip(md.get("ObjectName", {}).get("value")) or pg["title"][5:])
            artist, lic = strip(md.get("Artist", {}).get("value"))[:60], strip(md.get("LicenseShortName", {}).get("value"))
            lines.append(entry(name, mp4 or vi["url"].split("?")[0], vi.get("thumburl", ""), "Clipes", f' tvg-license="{lic}" tvg-artist="{artist}"'))
        if "continue" not in j: break
        cont = j["continue"]
    return save(out, "greedy-clipes-vod.m3u", lines)


# 📘 main(): chamada pelo workflow ("On-demand films..."). Gera filmes e séries do Archive e depois chama
# 📘 wikiflix, library_of_congress, cartoons e music_videos. Cada fonte que falhar é pulada sem derrubar as outras.
def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default="playlists")
    ap.add_argument("--films", type=int, default=300)
    ap.add_argument("--series", type=int, default=60)
    ap.add_argument("--minutes", type=float, default=13, help="tempo máximo do script (o passo do workflow tem 15)")
    a = ap.parse_args()
    DEADLINE[0] = time.time() + a.minutes * 60
    ia_cache_load(a.out)
    try:
        run(a)
    finally:
        ia_cache_save()                  # guarda o cache mesmo se algo falhar no meio


def run(a):
    os.makedirs(a.out, exist_ok=True)
    report = {"generated_utc": datetime.now(timezone.utc).isoformat(timespec="seconds")}

    for kind, rows in (("filmes", a.films), ("series", a.series)):
        if left() < 60:
            print(f"! greedy-{kind}-vod.m3u: sem tempo — fica a lista anterior", flush=True); continue
        try:                               # v2.5: Archive fora do ar não derruba o resto (fica a lista anterior)
            docs = search(kind, rows)
        except Exception as e:
            report[f"greedy-{kind}-vod.m3u"] = {"error": str(e)}; print(f"! greedy-{kind}-vod.m3u: {e}", flush=True); continue
        lines, skipped = ["#EXTM3U"], 0
        # 📘 ACELERADO: cada "trabalhador" baixa a lista de arquivos E procura o pôster no TMDB do mesmo item.
        #    Antes o pôster era buscado em fila, um título por vez (até 360 chamadas seguidas ao TMDB).
        def preparar(doc, kind=kind):
            doc, files = item_files(doc)
            vids = videos(doc["identifier"], files)
            title = str(doc.get("title") or doc["identifier"]).strip()
            poster = tmdb_poster(title, year_of(doc), kind) if vids else None
            return doc, vids, title, poster
        with cf.ThreadPoolExecutor(8) as ex:
            for doc, vids, title, poster in ex.map(preparar, docs):
                if not vids:
                    skipped += 1; continue
                yr = year_of(doc)
                logo = poster or f"https://archive.org/services/img/{doc['identifier']}"
                lic = f' tvg-license="{doc.get("licenseurl", "")}"'
                if kind == "filmes":
                    best = max(vids, key=lambda v: v["length"])
                    group = f"Filmes · Anos {yr // 10 * 10}" if yr else "Filmes"
                    lines.append(entry(f"{title} ({yr})" if yr else title, best["url"], logo, group, lic))
                else:
                    for v in vids:
                        lines.append(entry(v["name"], v["url"], logo, f"Séries · {title}", lic))
        fn = f"greedy-{kind}-vod.m3u"
        report[fn] = {"items": len(docs), "without_mp4": skipped, **save(a.out, fn, lines)}
        print(f"✓ {fn}: {report[fn]}", flush=True)
    for name, fn in (("wikiflix", wikiflix), ("library_of_congress", library_of_congress), ("clipes", music_videos), ("desenhos", cartoons)):
        if left() < 60:
            report[name] = {"skipped": "sem tempo"}; print(f"! {name}: sem tempo — fica a lista anterior", flush=True); continue
        t0 = time.time()
        try:
            report[name] = fn(a.out); print(f"✓ {name}: {report[name]} ({time.time() - t0:.0f} s)", flush=True)
        except Exception as e:
            report[name] = {"error": str(e)}; print(f"! {name}: {e} ({time.time() - t0:.0f} s)", file=sys.stderr, flush=True)
    with open(os.path.join(a.out, "vod-report.json"), "w") as f:
        json.dump(report, f, indent=2, ensure_ascii=False)


if __name__ == "__main__":
    main()
