#!/usr/bin/env python3
"""Greedy IPTV — daily refresh of free, public, legal channels (Brazil + USA).

Open-source sources only (links to streams the broadcasters themselves make public; no video hosted):
  Channels  : Free-TV/IPTV, iptv-org/iptv
  Types     : iptv-org/database (categories, adult flag)
Steps: download -> drop web pages (YouTube...) and adult channels -> classify by type
       -> de-duplicate (backup streams kept) -> optional health check -> write playlists.
Outputs (in --out): greedy-all.m3u, greedy-br.m3u, greedy-us.m3u, greedy-filmes.m3u,
                    greedy-series.m3u, report.json
Usage: python3 greedy_refresh.py --out playlists [--check] [--drop-geo]

📘 COMO LER ESTE ARQUIVO (comentários marcados com 📘 são explicações para o Fred)
   - Linhas que começam com # são comentários: o Python ignora, servem só para pessoas.
   - Isto é código Python, não JSON. As diferenças que mais derrubam a rotina:
       Python: True / False / None      JSON (sources.json): true / false / null
   - Para incluir ou desligar listas NÃO edite este arquivo: edite o sources.json.
     Este arquivo é o "motor"; o sources.json é o "cardápio" de listas.
   - Se a rotina der ❌, abra Actions → o job → o passo vermelho: a última linha
     do erro (ex.: NameError, SyntaxError) diz o arquivo e a linha do problema.
"""
import argparse, concurrent.futures as cf, csv, gzip, io, json, os, re, sys, threading, time, urllib.parse, urllib.request, urllib.error
from datetime import datetime, timezone

# 📘 Organizador (tools/organizar.py): leitura tolerante de listas bagunçadas, limpeza de nomes e organização de
#    TV, filmes, séries, desenhos e clipes. Precisa estar na mesma pasta tools/.
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from organizar import parse_messy, clean_name, analyze, organize, to_vod_m3u   # noqa: E402

# 📘 SOURCES é a lista PADRÃO, usada só se o sources.json não existir ou estiver vazio.
#    Quando existe, a função load_sources() (mais abaixo) troca esta lista pela do sources.json.
#    Repare na sintaxe Python: cada lista é um dicionário {"chave": valor}, separados por vírgula.
SOURCES = [
    {"id": "free-tv-br", "country": "BR", "urls": ["https://raw.githubusercontent.com/Free-TV/IPTV/master/playlists/playlist_brazil.m3u8"]},
    {"id": "free-tv-us", "country": "US", "urls": ["https://raw.githubusercontent.com/Free-TV/IPTV/master/playlists/playlist_usa.m3u8"]},
    {"id": "iptv-org-br", "country": "BR", "urls": ["https://iptv-org.github.io/iptv/countries/br.m3u",
                                                   "https://raw.githubusercontent.com/iptv-org/iptv/master/streams/br.m3u"]},
    {"id": "iptv-org-us", "country": "US", "urls": ["https://iptv-org.github.io/iptv/countries/us.m3u",
                                                   "https://raw.githubusercontent.com/iptv-org/iptv/master/streams/us.m3u"]},
    # world-wide movie and series channels (country taken from the tvg-id suffix)
    {"id": "iptv-org-movies", "country": "*", "urls": ["https://iptv-org.github.io/iptv/categories/movies.m3u"]},
    {"id": "iptv-org-series", "country": "*", "urls": ["https://iptv-org.github.io/iptv/categories/series.m3u"]},
    {"id": "iptv-org-music", "country": "*", "urls": ["https://iptv-org.github.io/iptv/categories/music.m3u"]},
]
LABEL_OTHER = "Mundo"

# 📘 FILTRO LEGAL — por que existe:
#    Canais pagos (Telecine, HBO, ESPN...) não são distribuídos de graça pelos donos. Quando
#    aparecem em listas "grátis", são retransmissões não autorizadas. Duas regras simples pegam
#    quase todos esses casos:
#      1) IP_HOST: links que usam só um endereço numérico (ex.: http://45.185.15.154:9080/...).
#         Emissoras oficiais usam domínio próprio ou CDN (ex.: cdn.emissora.com).
#      2) PAY_TV: nome de canal pago fora dos serviços oficiais grátis com anúncios (FAST_HOSTS,
#         como Pluto TV e Samsung TV Plus), que têm licença para exibir esses conteúdos.
#    re.compile(...) "compila" uma expressão regular (regex): um padrão de texto.
#      \b = início/fim de palavra · | = "ou" · re.I = ignora maiúsculas/minúsculas.
#    Atenção: re.compile() precisa SEMPRE de um padrão dentro dos parênteses; vazio dá erro.
# Legal filter: pay-TV channels only reach free lists through unauthorised restreams.
PAY_TV = re.compile(r"\b(telecine|hbo|cinemax|showtime|starz|axn|espn|sportv|premiere|combate|megapix|tnt|warner channel|"
                    r"space|sony channel|universal tv|studio universal|fox( sports| channel|\b)|discovery|history( channel)?|a&e|"
                    r"lifetime|globonews|multishow|gnt|canal brasil|gloob|cartoon network|disney( channel| junior| xd)?|"
                    r"nickelodeon|paramount network|star channel|amc|bandsports|dazn|sky sports|bein|eleven sports)\b", re.I)
FAST_HOSTS = ("jmp2.uk", "pluto.tv", "amagi.tv", "samsung", "roku", "plex.tv", "wurl", "xumo", "tubi", "stirr",
              "redbox", "lg", "vizio", "rakuten", "youtube", "akamaized.net")
IP_HOST = re.compile(r"^[a-z]+://(\d{1,3}\.){3}\d{1,3}([:/]|$)", re.I)
# 📘 3) XTREAM_PANEL: formato de painel "Xtream Codes" de IPTV revendido, com usuário e senha no link:
#       http://servidor:80/USUARIO/SENHA/81599.ts        (canal ao vivo)
#       http://servidor:80/movie/USUARIO/SENHA/123.mp4   (filme)   /series/... (episódio)
#    Painéis assim vendem acesso a canais pagos e filmes atuais sem licença, então ficam de fora.
#    (O app continua aceitando um Xtream SEU, contratado, pela aba Listas → Xtream.)
#    \d{1,7} = id de 1 a 7 dígitos; (?!streams?/) evita confundir com servidores de vídeo legítimos
#    (Wowza, Ant Media) que usam caminhos parecidos, como /live/tvhugo/stream/2.m3u8.
XTREAM_PANEL = re.compile(r"^https?://[^/]+(/(movie|series)/[^/]+/[^/]+/\d{1,7}\.\w+"
                          r"|:\d+/(live/)?[^/]+/(?!streams?/)[^/]+/\d{1,7}(\.ts|\.m3u8)?)$", re.I)


# 📘 Função = bloco de código reutilizável. Recebe o nome e o link do canal e devolve
#    o motivo do bloqueio ("ip", "xtream" ou "pay") ou None (Python para "nada") quando está tudo certo.
def legal_issue(name, url):
    """'ip' for bare-IP restream hosts, 'pay' for pay-TV channels outside official FAST hosts, else None."""
    if IP_HOST.match(url): return "ip"
    if XTREAM_PANEL.match(url): return "xtream"
    host = re.sub(r"^[a-z]+://", "", url.lower()).split("/")[0]
    if PAY_TV.search(name) and not any(h in host for h in FAST_HOSTS): return "pay"
    return None


# 📘 Lê o sources.json. json.load() converte o texto JSON (true/false) em Python (True/False)
#    automaticamente — por isso no sources.json se escreve true minúsculo e aqui não.
#    "global SOURCES" avisa que vamos substituir a lista padrão definida no topo.
#    Só entram listas com "enabled": true e com pelo menos uma URL.
def load_sources(path):
    """sources.json in the repo root lets you add/remove GitHub M3U lists without touching the code."""
    global SOURCES
    if not path or not os.path.exists(path): return
    with open(path, encoding="utf-8") as f: cfg = json.load(f)
    lists = [x for x in cfg.get("playlists", []) if x.get("enabled", True) and x.get("urls")]
    if lists: SOURCES = [{"id": x["id"], "country": x.get("country", "*"), "urls": x["urls"]} for x in lists]
    for n in cfg.get("blocked_names", []): BLOCKED.append(n.lower())
BLOCKED = []


# 📘 country_of(src, tvg_id): decide o país de um canal.
# 📘 Se a lista tem país fixo no sources.json (BR, US, NL), usa esse. Se é "*", lê o sufixo do tvg-id
# 📘 (ex.: "CineCrime.us@BR" → "US"). Usada no laço de main() para separar greedy-br / greedy-us / greedy-world.
def country_of(src, tvg_id):
    if src["country"] != "*":
        return src["country"]
    m = re.search(r"\.([a-z]{2})(@|$)", tvg_id or "", re.I)
    return m.group(1).upper() if m else "INT"

# 📘 Endereços fixos: banco de canais do iptv-org (categorias e flag adulto) e o guia de TV dos EUA (reserva).
DATABASE = "https://raw.githubusercontent.com/iptv-org/database/master/data/channels.csv"
EPG_US = "https://epg.kanya.io/us/guide.xml.gz"   # community guide listed in iptv-org/epg GUIDES.md

# 📘 TYPES: traduz as categorias do iptv-org para os rótulos do app. A ORDEM importa: a primeira que bater
# 📘 vira o tipo principal (typ). Ex.: um canal "movies" + "news" vira "Filmes".
TYPES = {  # iptv-org category -> label (priority = order)
    "movies": "Filmes", "series": "Séries", "kids": "Infantil", "animation": "Animação", "sports": "Esportes",
    "news": "Notícias", "documentary": "Documentários", "music": "Música", "religious": "Religioso",
    "classic": "Clássicos", "comedy": "Comédia", "entertainment": "Entretenimento", "cooking": "Culinária",
    "lifestyle": "Estilo de vida", "education": "Educação", "science": "Ciência", "travel": "Viagem",
    "culture": "Cultura", "business": "Negócios", "shop": "Compras", "weather": "Clima", "family": "Família",
    "public": "Público", "legislative": "Legislativo", "outdoor": "Ar livre", "relax": "Relax",
    "auto": "Automóveis", "woman": "Feminino", "interactive": "Interativo", "general": "Geral",
}

# 📘 KEYWORDS: plano C da classify() — palavras no nome do canal que indicam o tipo quando ele não está no banco.
KEYWORDS = [  # fallback when a channel is not in the database
    ("movies", r"movie|filme|cine|film\b"), ("series", r"series|séries|sitcom"), ("kids", r"kids|infantil|cartoon|criança"),
    ("sports", r"sport|esporte|futebol|soccer|nfl|nba"), ("news", r"news|notícia|noticia|jornal|cnn|cbsn"),
    ("music", r"music|música|musica|mtv|hits\b|radio"), ("religious", r"gospel|church|igreja|católic|catolic|jesus|canção nova|rede vida|evang|bible|bíblia"),
    ("documentary", r"document|history|discovery"), ("weather", r"weather|tempo\b"), ("shop", r"shop|compras"),
]

# 📘 PAGE_HOSTS: links de páginas (YouTube, Twitch...) não são vídeo direto; o player não toca, então são descartados.
# 📘 UA: "identidade" que o script mostra aos servidores. ATTR: regex que lê pares chave="valor" da linha #EXTINF.
PAGE_HOSTS = ("youtube.com", "youtu.be", "twitch.tv", "dailymotion.com", "facebook.com")
UA = "GreedyIPTV/1.0 (daily public refresh)"
ATTR = re.compile(r'([\w-]+)="([^"]*)"')


# 📘 fetch(url): baixa um texto da internet (lista M3U, CSV). Usada por load_database() e pelo laço de main().
# 📘 timeout=60: desiste após 60 s para a rotina não travar.
def fetch(url, timeout=30):
    req = urllib.request.Request(url, headers={"User-Agent": UA})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return r.read().decode("utf-8", "replace")


# 📘 base_id(tvg_id): tira o sufixo de qualidade/país ("Globo.br@SD" → "globo.br") para achar o canal no banco.
def base_id(tvg_id):
    return tvg_id.split("@")[0].strip().lower()


# 📘 load_database(): baixa o channels.csv do iptv-org e monta um dicionário {tvg-id: (categorias, adulto?)}.
# 📘 Chamada uma vez no início de main(); o resultado (db) vai para cada chamada de classify().
def load_database():
    db = {}
    try:
        for row in csv.DictReader(io.StringIO(fetch(DATABASE))):
            db[row["id"].lower()] = {"cats": [c for c in row["categories"].split(";") if c],
                                     "nsfw": row["is_nsfw"].upper() == "TRUE"}
    except Exception as e:
        print(f"! database: {e}", file=sys.stderr)
    return db


# 📘 classify(name, tvg_id, group, db): descobre o tipo do canal. Devolve (tipo principal, todos os tipos, adulto?).
# 📘 Ordem: 1) banco do iptv-org pelo tvg-id; 2) group-title da lista; 3) palavras-chave do nome; senão "Geral".
def classify(name, tvg_id, group, db):
    info = db.get(base_id(tvg_id)) if tvg_id else None
    cats = list(info["cats"]) if info else []
    if not cats and group:
        cats = [g.strip().lower() for g in group.split(";") if g.strip().lower() in TYPES or g.strip().lower() == "xxx"]
    if not cats:
        low = name.lower()
        cats = [k for k, rx in KEYWORDS if re.search(rx, low)][:1] or ["general"]
    nsfw = (info and info["nsfw"]) or "xxx" in cats
    primary = next((k for k in TYPES if k in cats), "general")
    return TYPES[primary], [TYPES[c] for c in cats if c in TYPES], nsfw


# 📘 display_name(line): pega o nome do canal = tudo depois da última vírgula da linha #EXTINF.
def display_name(line):
    q = False
    for i, c in enumerate(line):
        if c == '"': q = not q
        elif c == "," and not q: return line[i + 1:].strip()
    return ""


# 📘 parse(text): lê uma lista M3U inteira e devolve [(atributos, nome, url, opções extras)] — um item por canal.
# 📘 Guarda também linhas #EXTVLCOPT (user-agent/referer) que alguns canais precisam para tocar.
def parse(text):
    out, cur = [], None
    for raw in text.splitlines():
        line = raw.strip()
        if not line: continue
        if line.startswith("#EXTINF"):
            attrs = {k.lower(): v for k, v in ATTR.findall(line)}
            cur = {"name": display_name(line) or attrs.get("tvg-name", ""), "attrs": attrs, "opts": []}
        elif line.startswith("#EXTVLCOPT") and cur: cur["opts"].append(line)
        elif not line.startswith("#"):
            if cur: cur["url"] = line; out.append(cur)
            cur = None
    return out


# 📘 check(url, opts): teste de consistência do link (opção --check). Faz uma requisição curta e devolve
# 📘 "alive" (funciona), "geo" (bloqueado por país, 401/403/451) ou "dead" (fora do ar). Rodada em paralelo em main().
# 📘 v2: usa o user-agent/referer que o próprio canal declara em #EXTVLCOPT (sem isso alguns servidores recusam e o
#    canal parecia "morto" sem estar) e tenta de novo, com mais paciência, antes de dar um canal como morto.
PROBE_UA = "VLC/3.0.20 LibVLC/3.0.20"   # identificação de player comum; a do canal tem prioridade


def _probe(url, opts, timeout):
    headers = {"User-Agent": PROBE_UA, "Range": "bytes=0-4095"}
    for o in opts or []:
        m = re.match(r"#EXTVLCOPT:http-(user-agent|referrer|referer)=(.+)", o.strip(), re.I)
        if m: headers["User-Agent" if m.group(1).lower() == "user-agent" else "Referer"] = m.group(2).strip()
    req = urllib.request.Request(url, headers=headers)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            head = r.read(4096)
            if ".m3u8" in url.lower() and b"#EXTM3U" not in head[:1024].lstrip(b"\xef\xbb\xbf \r\n"):
                return "dead"
            return "alive"
    except urllib.error.HTTPError as e:
        return "geo" if e.code in (401, 403, 451) else "dead"
    except Exception:
        return "dead"


def check(url, opts=None, timeout=5):
    st = _probe(url, opts, timeout)
    return _probe(url, opts, 8) if st == "dead" else st   # 2ª chance: servidor lento ≠ canal morto


# 📘 REPO / OWN_EPG: dentro do GitHub Actions, GITHUB_REPOSITORY = "fcleal00/greedy-iptv". Com isso o cabeçalho das
# 📘 listas aponta o guia de TV para o epg.xml.gz do SEU repositório (que o navegador consegue baixar, sem bloqueio CORS).
REPO = os.environ.get("GITHUB_REPOSITORY")   # set by GitHub Actions, e.g. fcleal00/greedy-iptv
OWN_EPG = f"https://raw.githubusercontent.com/{REPO}/main/playlists/epg.xml.gz" if REPO else EPG_US


# 📘 to_m3u(chs): transforma a lista interna de canais de volta em texto M3U (#EXTM3U + #EXTINF + link).
# 📘 Numera os canais (tvg-chno) e grava o tipo em group-title, que vira a aba do app.
def to_m3u(chs, epg=OWN_EPG):
    lines = [f'#EXTM3U x-tvg-url="{epg}"']
    for n, c in enumerate(chs, 1):
        tags = [f'tvg-chno="{n}"']
        if c["tvg_id"]: tags.append(f'tvg-id="{c["tvg_id"]}"')
        if c["logo"]: tags.append(f'tvg-logo="{c["logo"]}"')
        tags += [f'tvg-country="{c["country"]}"', f'group-title="{c["type"]}"']
        if len(c["types"]) > 1: tags.append(f'tvg-categories="{";".join(c["types"])}"')
        if c.get("sources", 1) > 1: tags.append(f'x-sources="{c["sources"]}"')   # v2.4: em quantas fontes o canal aparece
        flag = (" [Geo-blocked]" if c["geo"] else "") + (" [Not 24/7]" if c["part_time"] else "")
        lines.append(f'#EXTINF:-1 {" ".join(tags)},{c["name"]}{flag}')
        lines += c["opts"]
        lines.append(c["url"])
    return "\n".join(lines) + "\n"


# 📘 index.json é o "sumário" que o app lê ao abrir: quais listas existem e a data da versão.
#    O iPhone compara essa data com a última que baixou e só baixa tudo de novo se mudou.
def write_index(out, report=None):
    """index.json: what the app loads at startup (lists, on-demand files, guide) and when it was built."""
    files = sorted(f for f in os.listdir(out) if f.endswith((".m3u", ".xml.gz")))
    idx = {"generated_utc": datetime.now(timezone.utc).isoformat(timespec="seconds"),
           "live": [f for f in files if f.endswith(".m3u") and not f.endswith("-vod.m3u")],
           "vod": [f for f in files if f.endswith("-vod.m3u")],
           "epg": [f for f in files if f.endswith(".xml.gz")]}
    if report: idx["channels"] = report.get("greedy-all.m3u", 0)
    with open(os.path.join(out, "index.json"), "w") as f: json.dump(idx, f, indent=2)
    return idx


# 📘 main(): a rotina completa, chamada pelo workflow. Passos:
# 📘 1) lê opções e o sources.json  2) baixa o banco de canais  3) para cada lista: lê, limpa o nome,
# 📘 FILTRO LEGAL (legal_issue + blocked_names), tira adulto e duplicados, classifica
# 📘 3b) organizar.py une variantes e organiza filmes/séries/desenhos/clipes  4) --check: testa os links  5) grava as listas, o report.json e o index.json em playlists/.
# 📘 v2.3 · check_all(merged, out, workers, minutes, report): teste de links dos canais pensado para listas enormes.
#    • Limite de tempo (--check-minutes, padrão 12): ao estourar, para de testar. O que não foi testado hoje usa o
#      último resultado guardado; se nunca foi testado, fica ("unknown") e é testado primeiro na próxima rodada.
#    • Guarda os resultados em playlists/live-cache.json.gz; um canal testado há menos de LIVE_FRESH_H horas não é
#      testado de novo (útil quando a rotina roda mais de uma vez no dia).
#    • Testa primeiro a versão principal de cada canal; as reservas (outras qualidades) só quando a principal falha.
#    • No máximo PER_HOST testes ao mesmo tempo no mesmo servidor (Pluto, Samsung etc. não nos bloqueiam).
LIVE_FRESH_H, PER_HOST = 20, 8


def check_all(merged, out, workers, minutes, report):
    cpath = os.path.join(out, "live-cache.json.gz")
    try:
        with gzip.open(cpath, "rt", encoding="utf-8") as f: cache = json.load(f)
    except Exception:
        cache = {}
    now, stop = time.time(), time.monotonic() + minutes * 60
    sems, lock = {}, threading.Lock()
    tested = [0]

    def probe(c):
        old = cache.get(c["url"])
        if old and now - old[1] < LIVE_FRESH_H * 3600: return old[0]
        if time.monotonic() > stop: return old[0] if old else "unknown"
        host = urllib.parse.urlsplit(c["url"]).netloc
        with lock: sem = sems.setdefault(host, threading.Semaphore(PER_HOST))
        with sem:
            if time.monotonic() > stop: return old[0] if old else "unknown"
            st = check(c["url"], c["opts"])
        with lock:
            cache[c["url"]] = [st, int(time.time())]; tested[0] += 1
        return st

    def run(items):
        items = sorted(items, key=lambda c: (cache.get(c["url"]) or [None, 0])[1])   # nunca testados/mais antigos 1º
        with cf.ThreadPoolExecutor(workers) as ex:
            for c, st in zip(items, ex.map(probe, items)): c["status"] = st
    run(merged)
    alts = [alt for c in merged if c["status"] not in ("alive", "unknown") for alt in c["alternates"]]
    run(alts)
    cache = {u: v for u, v in cache.items() if now - v[1] < 30 * 86400}               # esquece o que sumiu há 30 dias
    with gzip.open(cpath, "wt", encoding="utf-8") as f: json.dump(cache, f, separators=(",", ":"))
    report["link_check_tested_now"] = tested[0]
    report["link_check_time_limit_hit"] = time.monotonic() > stop
    return merged + alts


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", default="playlists")
    ap.add_argument("--check", action="store_true")
    ap.add_argument("--drop-geo", action="store_true")
    ap.add_argument("--workers", type=int, default=32)
    ap.add_argument("--check-minutes", type=float, default=12)   # v2.3: tempo máximo do teste de links
    # 📘 argparse lê as opções da linha de comando. No workflow (.yml) chamamos:
    #    python tools/greedy_refresh.py --out playlists --sources sources.json --check
    #    Cada "--algo" usado lá precisa estar declarado aqui; senão o Python recusa.
    ap.add_argument("--sources", default="sources.json")
    a = ap.parse_args()
    load_sources(a.sources)

    db = load_database()
    report = {"generated_utc": datetime.now(timezone.utc).isoformat(timespec="seconds"),
              "database_channels": len(db), "sources": {}, "adult_removed": 0,
              "duplicates_removed": 0, "invalid_links": 0,
              "unauthorised_removed": {"ip": 0, "pay": 0, "xtream": 0, "blocked": 0}}
    merged, seen_url, seen_id = [], set(), {}
    for src in SOURCES:
        text = used = err = None
        for u in src["urls"]:
            try: text, used = fetch(u), u; break
            except Exception as e: err = str(e)
        if text is None:
            report["sources"][src["id"]] = {"ok": False, "error": err}; continue
        raw, kept = parse_messy(text), 0   # 📘 leitura tolerante (organizar.py): aspas, #EXTGRP, "|User-Agent=", links sem #EXTINF
        for ch in raw:
            url, name, at = ch["url"], ch["name"], ch["attrs"]
            if any(h in url.lower() for h in PAGE_HOSTS): continue
            if not re.match(r"^(https?|rtmp|rtsp)://[^/\s]+", url): report["invalid_links"] += 1; continue
            geo, part_time = ("[Geo-blocked]" in name or "Ⓖ" in name), "[Not 24/7]" in name
            if a.drop_geo and geo: continue
            clean = re.sub(r"\s*(\[(Geo-blocked|Not 24/7)\]|[ⒼⓈⓎ])", "", name).strip()
            # 📘 clean_name (organizar.py): tira emojis, "BR:"/"|BR|", FHD/4K/H265, "Backup"... e devolve país e qualidade.
            clean, name_country, quality, lang = clean_name(clean)
            # 📘 Cada canal passa pelo filtro legal antes de ser classificado. Se tiver problema,
            #    soma no relatório (report.json → unauthorised_removed) e "continue" pula para o próximo.
            issue = legal_issue(clean, url) or ("blocked" if any(b in clean.lower() for b in BLOCKED) else None)
            if issue: report["unauthorised_removed"][issue] += 1; continue
            typ, types, nsfw = classify(clean, at.get("tvg-id", ""), at.get("group-title", ""), db)
            if nsfw: report["adult_removed"] += 1; continue
            key = url.split("?")[0].rstrip("/").lower()
            if key in seen_url: report["duplicates_removed"] += 1; continue
            seen_url.add(key)
            c = {"name": clean, "url": url, "logo": at.get("tvg-logo", ""), "tvg_id": at.get("tvg-id", ""),
                 "country": country_of(src, at.get("tvg-id", "")), "type": typ, "types": types or [typ], "geo": geo,
                 "part_time": part_time, "opts": ch["opts"], "alternates": [],
                 "group": at.get("group-title", ""), "quality": quality, "lang": lang}
            if c["country"] == "INT" and name_country: c["country"] = name_country   # 📘 país do prefixo/bandeira do nome
            if analyze(clean, c["group"], url)["kind"] != "live":   # 📘 filme/episódio/clipe: quem junta repetidos é o organize()
                merged.append(c); kept += 1; continue
            ident = (c["country"], base_id(c["tvg_id"]) or clean.lower())
            if ident in seen_id: seen_id[ident]["alternates"].append(c); report["duplicates_removed"] += 1; continue
            seen_id[ident] = c; merged.append(c); kept += 1
        report["sources"][src["id"]] = {"ok": True, "url": used, "entries": len(raw), "new_channels": kept}
        print(f"✓ {src['id']}: {len(raw)} entries, {kept} new channels")

    # 📘 ORGANIZADOR — roda DEPOIS do filtro legal (só vê o que passou nele):
    #    une o mesmo canal em qualidades diferentes (as outras viram reserva), separa filmes, episódios, desenhos e
    #    clipes, junta repetidos, agrupa episódios por série em ordem, aplica "desenhos só até 2000" e grava
    #    quatro listas extras que o app carrega nas abas Filmes, Séries, Desenhos e Clipes.
    merged, vod, vod_stats = organize(merged)
    report["organizador"] = vod_stats
    os.makedirs(a.out, exist_ok=True)
    for cat, items in vod.items():
        with open(os.path.join(a.out, f"greedy-extra-{cat}-vod.m3u"), "w", encoding="utf-8") as f:
            f.write(to_vod_m3u(items, OWN_EPG))
    print(f"✓ organizador: {vod_stats}")

    if a.check:
        streams = check_all(merged, a.out, a.workers, a.check_minutes, report)
        final = []
        for c in merged:
            options = [c] + c["alternates"]
            pick = next((s for s in options if s.get("status") in ("alive", "unknown")), None) or next((s for s in options if s.get("status") == "geo"), None)
            if pick:
                pick["sources"] = 1 + len(c["alternates"])
                pick["geo"] = pick["geo"] or pick["status"] == "geo"
                pick["type"], pick["types"] = c["type"], c["types"]
                final.append(pick)
        report["dead_removed"] = len(merged) - len(final)
        report["link_check"] = {s: sum(1 for c in streams if c.get("status") == s) for s in ("alive", "geo", "dead", "unknown")}
        merged = final

    for c in merged:
        c.setdefault("sources", 1 + len(c.get("alternates", [])))   # v2.4: canal presente em várias listas = mais popular
    order = list(TYPES.values())
    # 📘 v2: dentro de cada tipo, canais que funcionam em qualquer lugar e 24 h vêm antes dos bloqueados/temporários.
    merged.sort(key=lambda c: ({"BR": 0, "US": 1}.get(c["country"], 2), order.index(c["type"]),
                               bool(c["geo"]), bool(c["part_time"]), c["name"].lower()))
    os.makedirs(a.out, exist_ok=True)
    files = {"greedy-all.m3u": merged,
             "greedy-br.m3u": [c for c in merged if c["country"] == "BR"],
             "greedy-us.m3u": [c for c in merged if c["country"] == "US"],
             "greedy-world.m3u": [c for c in merged if c["country"] not in ("BR", "US")],
             "greedy-filmes.m3u": [c for c in merged if "Filmes" in c["types"] or "Clássicos" in c["types"]],
             "greedy-series.m3u": [c for c in merged if "Séries" in c["types"]],
             "greedy-clipes.m3u": [c for c in merged if "Música" in c["types"]]}
    for fn, chs in files.items():
        with open(os.path.join(a.out, fn), "w", encoding="utf-8") as f: f.write(to_m3u(chs))
        report[fn] = len(chs)
    report["by_type"] = {t: sum(1 for c in merged if c["type"] == t) for t in order if any(c["type"] == t for c in merged)}
    write_index(a.out, report)
    with open(os.path.join(a.out, "report.json"), "w") as f: json.dump(report, f, indent=2, ensure_ascii=False)
    print(json.dumps({k: v for k, v in report.items() if k != "sources"}, ensure_ascii=False))


# 📘 Ponto de entrada: "python greedy_refresh.py ..." roda main(); com --index-only só refaz o index.json
# 📘 (último passo do workflow, depois que VOD e guia foram gerados).
if __name__ == "__main__":
    if sys.argv[1:2] == ["--index-only"]:
        print(json.dumps(write_index(sys.argv[2] if len(sys.argv) > 2 else "playlists")))
    else:
        main()
