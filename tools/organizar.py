"""Greedy IPTV — organizador para listas M3U bagunçadas: TV ao vivo, filmes, séries, desenhos e videoclipes.

📘 O PROBLEMA
   Listas "cruas" chegam assim:
     #EXTINF:-1 tvg-logo='x.png' group-title=FILMES | AÇÃO,🇧🇷 BR: Nosferatu (1922) ᴴᴰ [DUB]
     #EXTINF:-1,|BR| GLOBO FHD H265            ← país no prefixo, qualidade no nome
     #EXTINF:-1,Globo SD                       ← o mesmo canal, outra qualidade
     #EXTINF:-1 group-title="SÉRIES",Bonanza.1x03.LEG
     #EXTINF:-1,Temporada 2 Episódio 5 - Flash Gordon
     #EXTINF:-1 group-title="Infantil",Popeye - Ep. 7 (1936)
     #EXTINF:-1 group-title="Music",a-ha - Take On Me (Official Video)
     https://servidor/filme.mp4|User-Agent=VLC&Referer=https://site   ← cabeçalhos colados no link (estilo Kodi)
     https://servidor/sem-extinf.mp4                                  ← link sem a linha #EXTINF

📘 O QUE ESTE ARQUIVO FAZ (cada etapa é uma função, na ordem em que a rotina usa)
   1) parse_messy()  → lê qualquer M3U: sem #EXTM3U, com BOM, aspas simples ou sem aspas, #EXTGRP,
                       cabeçalhos "|User-Agent=" no link, link sem #EXTINF, #EXTINF sem link.
   2) clean_name()   → limpa o nome: emojis e bandeiras, prefixo de país ("BR:", "|BR|", "[BR]"),
                       qualidade (FHD, 4K, H265, ᴴᴰ), "Backup", "Alt", "Opção 2"... e devolve país e qualidade.
   3) analyze()      → decide o que é cada item: canal ao vivo, filme, episódio ou videoclipe, e a categoria
                       (TV, Filmes, Séries, Desenhos, Clipes) pelo link, pelo nome e pelo grupo.
   4) organize()     → junta repetidos (canal em várias qualidades, filme duplicado, episódio duplicado, clipe repetido),
                       agrupa episódios soltos por série em ordem, aplica a regra "desenhos só até 2000".
   5) to_vod_m3u()   → grava filmes, séries, desenhos e clipes no padrão que o app lê.

📘 ONDE É USADO: tools/greedy_refresh.py (rotina diária). A leitura (parse_messy) e a limpeza de nome (clean_name)
   rodam ANTES do filtro legal; a organização (organize) roda DEPOIS dele — só organiza o que já passou no filtro.
   Só usa a biblioteca padrão do Python.
"""
import re
import unicodedata

# ───────────────────────── 1) LEITURA TOLERANTE ─────────────────────────

# 📘 Atributos do #EXTINF em qualquer formato: chave="valor", chave='valor' ou chave=valor (sem espaços).
ATTR_ANY = re.compile(r'([\w-]+)\s*=\s*(?:"([^"]*)"|\'([^\']*)\'|([^\s,"\']+))')
# 📘 Apelidos usados por listas diferentes para o mesmo atributo → nome padrão do Greedy.
ATTR_ALIAS = {"logo": "tvg-logo", "tvg-logo-small": "tvg-logo", "group": "group-title", "tvg-group": "group-title",
              "tvg-chno": "tvg-chno", "channel-id": "tvg-id", "tvg-language": "tvg-language", "country": "tvg-country"}
URL_START = re.compile(r"^(https?|rtmp|rtsp|rtp|udp|mms)://", re.I)


# 📘 _split_extinf(line): separa os atributos do nome. O nome é o que vem depois da última vírgula que esteja
#    FORA de aspas (há nomes de grupo com vírgula, ex.: group-title="Ação, Aventura").
def _split_extinf(line):
    body = line.split(":", 1)[1] if ":" in line else ""
    quote, cut = None, -1
    for i, ch in enumerate(body):
        if ch in "\"'":
            quote = None if quote == ch else (quote or ch)
        elif ch == "," and not quote:
            cut = i
    head, name = (body[:cut], body[cut + 1:]) if cut >= 0 else (body, "")
    attrs = {}
    for k, v1, v2, v3 in ATTR_ANY.findall(head):
        k = ATTR_ALIAS.get(k.lower(), k.lower())
        attrs.setdefault(k, (v1 or v2 or v3).strip())
    return attrs, name.strip()


# 📘 _split_url_headers(url): converte cabeçalhos colados no link (estilo Kodi: "link|User-Agent=X&Referer=Y")
#    nas linhas #EXTVLCOPT que o app e o VLC entendem. Devolve (link limpo, [opções]).
def _split_url_headers(url):
    if "|" not in url:
        return url.strip(), []
    url, _, tail = url.partition("|")
    opts = []
    for part in re.split(r"[&|]", tail):
        k, _, v = part.partition("=")
        k = k.strip().lower()
        if k == "user-agent" and v:
            opts.append(f"#EXTVLCOPT:http-user-agent={v.strip()}")
        elif k in ("referer", "referrer") and v:
            opts.append(f"#EXTVLCOPT:http-referrer={v.strip()}")
        elif k == "origin" and v:
            opts.append(f"#EXTVLCOPT:http-origin={v.strip()}")
    return url.strip(), opts


# 📘 parse_messy(text): lê uma lista M3U, por pior que esteja, e devolve [{name, attrs, opts, url}],
#    o mesmo formato do parse() da rotina. Regras: um #EXTINF sem link é descartado quando chega o próximo;
#    um link sem #EXTINF ganha o nome do arquivo; #EXTGRP vira group-title; linhas estranhas são ignoradas.
def parse_messy(text):
    text = (text or "").lstrip("\ufeff").replace("\r\n", "\n").replace("\r", "\n")
    out, cur = [], None
    for raw in text.split("\n"):
        line = raw.strip()
        if not line or line.upper().startswith("#EXTM3U"):
            continue
        up = line.upper()
        if up.startswith("#EXTINF"):
            attrs, name = _split_extinf(line)
            cur = {"name": name or attrs.get("tvg-name", ""), "attrs": attrs, "opts": []}
        elif up.startswith("#EXTGRP:") and cur is not None:
            cur["attrs"].setdefault("group-title", line.split(":", 1)[1].strip())
        elif up.startswith(("#EXTVLCOPT", "#KODIPROP")) and cur is not None:
            cur["opts"].append(line)
        elif line.startswith("#"):
            continue
        elif URL_START.match(line):
            url, extra = _split_url_headers(line)
            if cur is None:                                  # link "órfão": nome vem do arquivo
                fname = re.sub(r"\.[a-z0-9]{2,4}$", "", url.split("?")[0].rstrip("/").split("/")[-1], flags=re.I)
                cur = {"name": re.sub(r"[_\.]+", " ", fname).strip() or "Sem nome", "attrs": {}, "opts": []}
            cur["url"], cur["opts"] = url, cur["opts"] + extra
            cur["name"] = cur["name"] or cur["attrs"].get("tvg-id", "") or "Sem nome"
            out.append(cur)
            cur = None
    return out


# ───────────────────────── 2) LIMPEZA DE NOME ─────────────────────────

# 📘 Códigos de país aceitos em prefixos ("BR:", "|US|", "[PT]"). UK vira GB (padrão ISO).
COUNTRIES = set("AR AT AU BE BO BR CA CH CL CN CO CR CU CZ DE DK DO EC ES FI FR GB GR GT HK HN HU ID IE IL IN IT "
                "JM JP KR LU MX MY NI NL NO NZ PA PE PH PK PL PR PT PY RO RU SA SE SG SV TH TR TW UA UK US UY VE ZA".split())
PREFIX = re.compile(r"^\s*[\[\(\|]?\s*([A-Za-z]{2})\s*[\]\)\|:\-–•●▸»]\s*")
QUALITY_TAGS = {"2160p": 5, "4k": 5, "uhd": 5, "8k": 5, "1080p": 4, "1080i": 4, "fhd": 4, "fullhd": 4, "full hd": 4,
                "720p": 3, "hd": 3, "hdtv": 3, "480p": 2, "sd": 2, "576p": 2, "360p": 1, "lq": 1, "cam": 0}
QUALITY_RX = re.compile(r"(?<![\w])(2160p|4k|uhd|8k|1080p|1080i|fhd|full ?hd|720p|hdtv|hd|480p|576p|sd|360p|lq|cam)(?![\w])", re.I)
NOISE_RX = re.compile(r"(?<![\w])(h\.?26[45]|hevc|x26[45]|avc|aac|ac3|dd5\.?1|hdr10?|dolby|vision|60fps|50fps|"
                      r"backup|alt(?:ernativo)?|op[cç][aã]o\s*\d+|opt\s*\d+|link\s*\d+|server\s*\d+|s\d{1,2}(?=$)|"
                      r"vip|premium|plus\+?|new|novo|test|teste|raw|direto|multi(?:audio)?|"
                      r"hdrip|web-?dl|webrip|bluray|brrip|dvdrip|bdrip|remux)(?![\w])", re.I)
LANG = [("Dublado", re.compile(r"(?<![\w])(dub|dublado|pt-?br|portugu[eê]s|nacional|audio pt)(?![\w])", re.I)),
        ("Legendado", re.compile(r"(?<![\w])(leg|legendado|legendas?|sub(?:s|bed)?)(?![\w])", re.I)),
        ("Dual", re.compile(r"(?<![\w])dual(?:\s*audio)?(?![\w])", re.I))]
# 📘 v2: resoluções "estranhas" que as listas do iptv-org põem no nome: "(712p)", "(540p)", "(396p)".
RES_RX = re.compile(r"\(\s*\d{3,4}\s*[pi]\s*\)|(?<![\w])\d{3,4}[pi](?![\w])", re.I)
# 📘 v2: país por extenso entre parênteses — "(United States)", "(Brasil)" — vira código e sai do nome.
COUNTRY_NAMES = {"united states": "US", "usa": "US", "estados unidos": "US", "eua": "US", "brazil": "BR", "brasil": "BR",
                 "portugal": "PT", "mexico": "MX", "méxico": "MX", "argentina": "AR", "spain": "ES", "españa": "ES",
                 "espanha": "ES", "france": "FR", "frança": "FR", "germany": "DE", "alemanha": "DE", "italy": "IT",
                 "itália": "IT", "united kingdom": "GB", "uk": "GB", "reino unido": "GB", "canada": "CA", "canadá": "CA",
                 "chile": "CL", "colombia": "CO", "colômbia": "CO", "peru": "PE", "uruguay": "UY", "uruguai": "UY",
                 "latin america": "", "latam": "", "latinoamérica": "", "international": "", "internacional": "",
                 "worldwide": "", "global": ""}
COUNTRY_PAREN = re.compile(r"\(\s*(" + "|".join(sorted(map(re.escape, COUNTRY_NAMES), key=len, reverse=True)) + r")\s*\)", re.I)
SUPERSCRIPT = str.maketrans("ᴬᴮᴰᴱᴳᴴᴵᴶᴷᴸᴹᴺᴼᴾᴿᵀᵁⱽᵂ", "ABDEGHIJKLMNOPRTUVW")


# 📘 _flag_country(s): bandeiras em emoji são dois "indicadores regionais" (🇧🇷 = B + R); converte em "BR".
def _flag_country(s):
    pts = [ord(c) - 0x1F1E6 + 65 for c in s if 0x1F1E6 <= ord(c) <= 0x1F1FF]
    return chr(pts[0]) + chr(pts[1]) if len(pts) >= 2 else ""


# 📘 _strip_symbols(s): tira emojis e símbolos decorativos (★ ● ▶ ✔), mantendo letras, números e pontuação comum.
def _strip_symbols(s):
    return "".join(c for c in s if not (unicodedata.category(c) in ("So", "Sk", "Cs", "Co", "Cf") or 0x1F1E6 <= ord(c) <= 0x1F1FF))


# 📘 clean_name(name): devolve (nome limpo, país encontrado, nota de qualidade 0–5, idioma).
#    Ex.: "🇧🇷 |BR| GLOBO FHD H265 ★" → ("Globo", "BR", 4, "").
#    Marcas [Geo-blocked] e [Not 24/7] NÃO são tiradas aqui: a rotina já as trata antes.
def clean_name(name):
    raw = name or ""
    country = _flag_country(raw)
    s = _strip_symbols(raw.translate(SUPERSCRIPT)).strip()
    m = PREFIX.match(s)
    if m and m.group(1).upper() in COUNTRIES and len(s) > m.end():
        country = country or m.group(1).upper().replace("UK", "GB")
        s = s[m.end():]
    q = [QUALITY_TAGS.get(t.lower().replace("  ", " "), -1) for t in QUALITY_RX.findall(s)]
    quality = max([x for x in q if x >= 0], default=2)
    lang = next((l for l, rx in LANG if rx.search(s)), "")
    keep_flags = re.findall(r"\[(?:Geo-blocked|Not 24/7)\]", s)
    s = re.sub(r"\[(?:Geo-blocked|Not 24/7)\]", " ", s)
    m = COUNTRY_PAREN.search(s)                                       # v2: "(United States)" → US
    if m:
        country = country or COUNTRY_NAMES[m.group(1).lower()]
        s = COUNTRY_PAREN.sub(" ", s)
    q2 = RES_RX.findall(s)                                            # v2: "(712p)" conta como qualidade
    if q2:
        px = max(int(re.sub(r"\D", "", x)) for x in q2)
        quality = max(quality, 4 if px >= 1000 else 3 if px >= 700 else 2 if px >= 460 else 1)
        s = RES_RX.sub(" ", s)
    s = re.sub(r"\[[^\]]*\]|\{[^}]*\}", " ", s)                       # [HD] {x264} [BR]
    s = re.sub(r"\(\s*\)", " ", QUALITY_RX.sub(" ", NOISE_RX.sub(" ", s)))
    for _, rx in LANG:
        s = rx.sub(" ", s)
    s = re.sub(r"\(\s*[\-|/]*\s*\)", " ", s)
    s = re.sub(r"\s*[\-–|:•/]+\s*$|^\s*[\-–|:•/]+\s*", "", re.sub(r"\s{2,}", " ", s)).strip()
    tail = re.search(r"\s([A-Z]{2})$", s)                             # v2: sufixo solto " BR" / " US"
    if tail and tail.group(1) in COUNTRIES and len(s) > 6:
        country = country or tail.group(1).replace("UK", "GB")
        s = s[:tail.start()].rstrip()
    if s.isupper() and len(s) > 4:                                    # "GLOBO NEWS" → "Globo News"; siglas curtas ficam
        s = " ".join(w if len(w) <= 4 else w.capitalize() for w in s.split())
    s = (s + " " + " ".join(keep_flags)).strip()
    return (s or raw.strip()), country, quality, lang


# ───────────────────────── 3) ANÁLISE: O QUE É CADA ITEM ─────────────────────────

VOD_EXT = re.compile(r"\.(mp4|mkv|avi|mov|m4v|webm|mpg|mpeg|wmv|ogv)(\?|$)", re.I)   # arquivo inteiro = sob demanda
LIVE_HINT = re.compile(r"24\s*/\s*7|24h|ao vivo|live\b|canal|channel", re.I)          # canal temático 24h é TV, não VOD

# 📘 Pistas de categoria no grupo ou no nome. A ordem importa: "desenho" ganha de "série" ("Séries Infantis" → Desenhos).
CATEGORY_HINTS = [
    ("desenhos", re.compile(r"desenho|cartoon|toons?\b|anima[cçt]|infantil|kids|crian[cç]a|anime|disney|looney|hanna", re.I)),
    ("clipes", re.compile(r"clipe|clip\b|video ?clip|music ?video|videoclipe|karaok|m[uú]sica|music\b|official (?:music )?video|"
                          r"clipe oficial|lyric video|ao vivo no", re.I)),
    ("series", re.compile(r"s[eé]ries?\b|tv shows?|novelas?|sitcom|minis?s[eé]rie|temporada|season", re.I)),
    ("filmes", re.compile(r"filmes?\b|movies?\b|cinema|lan[cç]amentos?|longa|cl[aá]ssicos do cinema|vod\b", re.I)),
]
EPISODE = [
    re.compile(r"\bS(?P<s>\d{1,2})\s*[\.\-_ ]?\s*E(?P<e>\d{1,3})\b", re.I),                                # S01E02
    re.compile(r"\b(?P<s>\d{1,2})x(?P<e>\d{1,3})\b", re.I),                                                  # 1x02
    re.compile(r"\bT(?P<s>\d{1,2})\s*[\.\-_ ]?\s*E(?P<e>\d{1,3})\b", re.I),                               # T1E2
    re.compile(r"\b(?:temporada|season|temp)\.?\s*(?P<s>\d{1,2})\D{0,12}?"
               r"\b(?:epis[oó]dio|episode|ep|cap[ií]tulo|cap)\.?\s*(?P<e>\d{1,3})\b", re.I),               # Temporada 1 Episódio 2
    re.compile(r"\b(?:epis[oó]dio|episode|ep|cap[ií]tulo|cap)\.?\s*(?P<e>\d{1,3})\b", re.I),               # Ep. 4
]
YEAR = re.compile(r"(?<!\d)((?:18[89]|19\d|20[0-3])\d)(?!\d)")
CLIP = re.compile(r"^(?P<artist>.+?)\s+[\-–]\s+(?P<song>.+?)\s*(?:\((?:official|oficial|clipe|video|videoclipe|lyric|"
                  r"music video|ao vivo|live)[^)]*\))?\s*$", re.I)
DESENHOS_MAX = 2000   # 📘 regra do Fred: desenhos só até 2000


# 📘 category_hint(group, name): devolve "desenhos", "clipes", "series", "filmes" ou "" pela primeira pista que bater.
def category_hint(group, name=""):
    for cat, rx in CATEGORY_HINTS:
        if rx.search(group or ""):
            return cat
    for cat, rx in CATEGORY_HINTS[:2]:                    # no NOME, só pistas fortes (desenho, clipe oficial)
        if rx.search(name or ""):
            return cat
    return ""


# 📘 _title_part(text): limpa o pedaço de texto que sobra ao redor de um código de episódio ou de um ano.
def _title_part(text):
    t = re.sub(r"[_\.]+", " ", text)
    t = re.sub(r"\(\s*\)|\[\s*\]", " ", t)
    return re.sub(r"\s*[\-–|:•]+\s*$|^\s*[\-–|:•]+\s*", "", re.sub(r"\s{2,}", " ", t)).strip(" -–|:")


# 📘 analyze(name, group, url): "lê" um item já com nome limpo e devolve:
#    kind  = "live" (canal ao vivo) | "movie" (filme/desenho avulso) | "episode" | "clip"
#    cat   = "tv" | "filmes" | "series" | "desenhos" | "clipes"
#    title, year, season, episode, artist, song.
def analyze(name, group="", url=""):
    info = {"kind": "live", "cat": "tv", "title": name, "year": 0, "season": 0, "episode": 0, "artist": "", "song": ""}
    hint = category_hint(group, name)
    is_file = bool(VOD_EXT.search(url))
    if LIVE_HINT.search(name) and not is_file:                     # "Simpsons 24/7", "Canal Desenhos" → TV
        return info
    group_show = re.sub(r"^.*?(s[eé]ries?|tv shows?|desenhos?|cartoons?|anime|novelas?)\s*[·:|\-–]\s*", "", group or "", flags=re.I).strip()
    for rx in EPISODE:
        m = rx.search(name)
        if m:
            before, after = _title_part(name[:m.start()]), _title_part(name[m.end():])
            show = before or (after if not re.match(r"^(epis|cap)", after, re.I) else "") or group_show or name
            y = YEAR.search(name)                                   # ano em qualquer parte: "Gumball S01E01 (2011)"
            show = _title_part(YEAR.sub(" ", show)) or show
            info.update(kind="episode", cat="desenhos" if hint == "desenhos" else "series", title=show,
                        year=int(y.group(1)) if y else 0,
                        season=int(m.groupdict().get("s") or 1), episode=int(m.group("e")))
            return info
    y = YEAR.search(name)
    looks_vod = is_file or (hint in ("filmes", "desenhos", "clipes") and (y or hint == "clipes") and ".m3u8" not in url.lower()
                            and "/live" not in url.lower())
    if not looks_vod:
        return info                                                 # canal ao vivo: categoria vem da classify() da rotina
    c = CLIP.match(name)
    if hint == "clipes" or (c and re.search(r"official|oficial|clipe|music video|videoclipe|lyric", name, re.I)):
        artist, song = (c.group("artist"), c.group("song")) if c else ("", name)
        info.update(kind="clip", cat="clipes", artist=_title_part(artist), song=_title_part(YEAR.sub(" ", song)) or song,
                    title=name, year=int(y.group(1)) if y else 0)
        return info
    title = _title_part(name.replace(y.group(0), " ")) if y else name
    title = re.sub(r"\(\s*\)", "", title).strip() or name
    info.update(kind="movie", cat="desenhos" if hint == "desenhos" else "filmes", title=title, year=int(y.group(1)) if y else 0)
    return info


# ───────────────────────── 4) ORGANIZAÇÃO ─────────────────────────

# 📘 norm(s): versão "comparável" de um texto — sem acentos, minúsculas, só letras e números e sem artigo inicial.
#    "O Fantasma da Ópera" e "fantasma da opera" viram "fantasmadaopera".
def norm(s):
    s = unicodedata.normalize("NFKD", s or "").encode("ascii", "ignore").decode().lower()
    s = re.sub(r"^(the|a|an|o|os|as|um|uma|el|la|los|las|le|les)\s+", "", s.strip())
    return re.sub(r"[^a-z0-9]", "", s)


# 📘 _score(item): nota para escolher a melhor cópia: qualidade → https → tem logo/pôster → nome mais curto.
def _score(it):
    return (it.get("quality", 2), it["url"].startswith("https"), bool(it.get("logo")), -len(it.get("_raw", it["name"])))


# 📘 organize(items): recebe itens da rotina ({name, url, logo, group, country, quality, lang, alternates...}) e devolve
#    (ao_vivo, {"filmes": [...], "series": [...], "desenhos": [...], "clipes": [...]}, resumo).
#    - Canais ao vivo iguais (mesmo país + mesmo nome limpo) viram UM canal; as outras qualidades ficam como
#      "alternates" (reserva que o --check usa se o principal estiver fora do ar).
#    - Filmes/desenhos avulsos: um por título+ano. Clipes: um por artista+música. Episódios: um por série+T+E.
#    - Desenhos com ano depois de 2000 saem (regra DESENHOS_MAX).
def organize(items):
    live_by_key, live = {}, []
    movies = {"filmes": {}, "desenhos": {}}
    shows = {"series": {}, "desenhos": {}}
    clips = {}
    st = {"ao_vivo": 0, "variantes_unidas": 0, "filmes": 0, "filmes_duplicados": 0, "series": 0, "episodios": 0,
          "episodios_duplicados": 0, "desenhos": 0, "desenhos_pos_2000": 0, "clipes": 0, "clipes_duplicados": 0}
    for it in items:
        a = analyze(it["name"], it.get("group", ""), it["url"])
        it = {**it, "_raw": it.get("_raw", it["name"])}
        if a["kind"] == "live":
            key = (it.get("country", ""), norm(it["name"]))
            if key in live_by_key:                                  # mesma emissora em outra qualidade
                main = live_by_key[key]
                st["variantes_unidas"] += 1
                if _score(it) > _score(main):                       # a nova é melhor: vira a principal
                    it["alternates"] = [main] + main.get("alternates", []) + it.get("alternates", [])
                    main["alternates"] = []
                    live[live.index(main)] = it
                    live_by_key[key] = it
                else:
                    main.setdefault("alternates", []).append(it)
            else:
                live_by_key[key] = it
                live.append(it)
            continue
        if a["cat"] == "desenhos" and a["year"] and a["year"] > DESENHOS_MAX:
            st["desenhos_pos_2000"] += 1
            continue
        if a["kind"] == "clip":
            key = (norm(a["artist"]), norm(a["song"]))
            it.update(name=f"{a['artist']} – {a['song']}" if a["artist"] else a["song"], _artist=a["artist"],
                      group=f"Clipes · {a['artist']}" if a["artist"] else "Clipes")
            if key in clips:
                st["clipes_duplicados"] += 1
                if _score(it) > _score(clips[key]):
                    it["logo"] = it.get("logo") or clips[key].get("logo")
                    clips[key] = it
            else:
                clips[key] = it
            continue
        if a["kind"] == "movie":
            bucket = movies[a["cat"]]
            key = (norm(a["title"]), a["year"])
            if not a["year"]:                                       # sem ano: casa com o mesmo título que tenha ano
                key = next((k for k in bucket if k[0] == key[0]), key)
            elif (key[0], 0) in bucket:                             # já havia sem ano: passa a usar o ano
                bucket[key] = bucket.pop((key[0], 0))
            it.update(_title=a["title"], _year=key[1])
            if key in bucket:
                st["filmes_duplicados"] += 1
                old = bucket[key]
                keep = it if _score(it) > _score(old) else old
                keep["logo"] = keep.get("logo") or old.get("logo") or it.get("logo")
                bucket[key] = keep
            else:
                bucket[key] = it
            continue
        # episódio
        bucket = shows[a["cat"]]
        show = bucket.setdefault(norm(a["title"]), {"title": a["title"], "logo": "", "year": a["year"], "eps": {}})
        show["logo"] = show["logo"] or it.get("logo", "")
        pos = (a["season"], a["episode"])
        prefix = "Desenhos" if a["cat"] == "desenhos" else "Séries"
        it.update(name=f"{show['title']} S{a['season']:02d}E{a['episode']:02d}", group=f"{prefix} · {show['title']}")
        if pos in show["eps"]:
            st["episodios_duplicados"] += 1
            if _score(it) > _score(show["eps"][pos]):
                show["eps"][pos] = it
        else:
            show["eps"][pos] = it

    # 📘 Monta as saídas em ordem: filmes por título; episódios por série → temporada → episódio; clipes por artista.
    out = {"filmes": [], "series": [], "desenhos": [], "clipes": []}
    for cat in ("filmes", "desenhos"):
        for (k, year), it in sorted(movies[cat].items(), key=lambda kv: (kv[1]["_title"].lower(), kv[0][1])):
            it["name"] = f"{it['_title']} ({year})" if year else it["_title"]
            label = "Filmes" if cat == "filmes" else "Desenhos"
            it["group"] = f"{label} · Anos {year // 10 * 10}" if year else label
            out[cat].append(it)
    for cat in ("series", "desenhos"):
        for show in sorted(shows[cat].values(), key=lambda s: s["title"].lower()):
            for pos in sorted(show["eps"]):
                ep = show["eps"][pos]
                ep["logo"] = ep.get("logo") or show["logo"]
                out[cat].append(ep)
    out["clipes"] = sorted(clips.values(), key=lambda c: (c.get("_artist", "").lower(), c["name"].lower()))
    st.update(ao_vivo=len(live), filmes=len(out["filmes"]), series=len(shows["series"]),
              episodios=sum(len(s["eps"]) for s in shows["series"].values()),
              desenhos=len(out["desenhos"]), clipes=len(out["clipes"]))
    return live, out, st


# ───────────────────────── 5) GRAVAÇÃO ─────────────────────────

# 📘 to_vod_m3u(items, epg): grava filmes, episódios, desenhos ou clipes no formato das listas *-vod.m3u
#    que o app lê (o mesmo do vod_export.py). Clipes levam tvg-artist; itens com idioma levam tvg-language.
def to_vod_m3u(items, epg=""):
    out = ["#EXTM3U" + (f' x-tvg-url="{epg}"' if epg else "")]
    for it in items:
        attrs = f'tvg-logo="{it.get("logo", "")}" group-title="{it["group"]}"'
        if it.get("_artist"):
            attrs += f' tvg-artist="{it["_artist"]}"'
        if it.get("lang"):
            attrs += f' tvg-language="{it["lang"]}"'
        out.append(f'#EXTINF:-1 {attrs},{it["name"]}')
        out.extend(it.get("opts") or [])
        out.append(it["url"])
    return "\n".join(out) + "\n"


# ───────────────────────── 6) METADADOS DO TMDB ─────────────────────────
# 📘 PARA QUE SERVE: muitos itens chegam sem ano, com nome de arquivo ("Nosferatu_DVD_quality") ou sem pôster,
#    e o app mostrava "undefined" / "Ano desconhecido". Esta etapa consulta o TMDB (The Movie Database) e grava
#    na própria lista: nome oficial em português, ano de lançamento, pôster, gênero, nota e o código tmdb-id
#    (com ele o app abre sinopse, elenco, trailer e "onde assistir" sem nova busca). Episódios ganham o título
#    do episódio ("Bonanza S01E02 · O Fantasma").
#    O TMDB só fornece INFORMAÇÕES (nunca vídeo). Precisa da chave TMDB_API_KEY (segredo do GitHub).
#    Para não repetir buscas todo dia, as respostas ficam em playlists/tmdb-cache.json.
#
# 📘 COMO RODA: pelo workflow, depois do vod_export.py:
#       python tools/organizar.py --tmdb playlists
#    Ele passa por todos os playlists/*-vod.m3u (menos clipes, que o TMDB não cataloga) e regrava cada um.
import gzip, json, os, sys, threading, time, http.client, urllib.error, urllib.parse, urllib.request
import concurrent.futures as cf

TMDB_API = "https://api.themoviedb.org/3"
TMDB_IMG = "https://image.tmdb.org/t/p/w342"
# 📘 Palavras comuns em nomes de arquivo que atrapalham a busca ("Nosferatu_DVD_quality", "Metropolis restored full movie").
FILE_NOISE = re.compile(r"(?<![\w])(dvd|vhs|quality|qualidade|version|vers[aã]o|restored|restaurad[oa]|remastered|remasterizad[oa]|"
                        r"full movie|filme completo|complete|completo|colorized|colorid[oa]|silent|mudo|public domain|"
                        r"dom[ií]nio p[uú]blico|feature|cut|edit|edition|edi[cç][aã]o|mp4|avi|mkv|ogv)(?![\w])", re.I)
VOD_ATTR = re.compile(r'([\w-]+)="([^"]*)"')
# 📘 FAKE: nomes que NÃO são o filme ou a série, mesmo que o TMDB ache um título parecido — trailer, prévia,
#    cena solta, making of, crítica, reação, paródia, "fan edit", resumo, amostra, teste. Esses itens são apagados.
FAKE = re.compile(r"(?<![\w])(trailers?|teasers?|preview|pr[eé]via|sample|amostra|scene|"
                  r"making[ -]of|bastidores|behind the scenes|featurette|review|cr[ií]tica|reaction|rea[cç][aã]o|"
                  r"parod(?:y|ia)|fan[ -]?(?:edit|made|film)|recap|resumo|explained|explica[cç][aã]o|"
                  r"tribute|homenagem|compilation|compila[cç][aã]o|bloopers?|erros de grava[cç][aã]o|deleted scenes?|"
                  r"countdown|top ?\d+|re-?upload)(?![\w])", re.I)
# 📘 PD_FILES / PD_MAX_YEAR: listas dos acervos de domínio público (Internet Archive, WikiFlix, Library of Congress).
#    Um filme recente nelas quase sempre é cópia pirata ou arquivo falso com nome de filme famoso → apagado.
#    1990 cobre os clássicos que caíram em domínio público (ex.: A Noite dos Mortos-Vivos, 1968; Charada, 1963).
PD_FILES = {"greedy-filmes-vod.m3u", "greedy-series-vod.m3u", "greedy-wikiflix-vod.m3u", "greedy-loc-vod.m3u",
            "greedy-desenhos-vod.m3u"}
PD_MAX_YEAR = 1990


# 📘 TMDB: guarda a chave, o cache e a lista de gêneros; get() faz uma chamada à API (aceita chave v3 ou token v4).
# 📘 v2.2 · TMDB pensado para listas MUITO grandes. O que mudou e por quê:
#    1. Conexão reaproveitada (keep-alive), uma por linha de execução: antes cada consulta abria uma conexão HTTPS
#       nova (o "aperto de mão" TLS custa quase o mesmo que a consulta).
#    2. Ritmo controlado (até RATE consultas por segundo no total) e nova tentativa automática quando o TMDB
#       responde 429 ("devagar") ou 5xx — antes isso virava "erro" e o item ficava sem dados até o dia seguinte.
#    3. "Voo único": se dois itens pedem o MESMO título ao mesmo tempo (comum em listas grandes, com o mesmo filme
#       em várias fontes), só uma consulta sai e a outra espera a resposta.
#    4. "Não encontrado" vale por MISS_DAYS dias e depois é consultado de novo (o TMDB ganha cadastros novos);
#       antes ficava "não encontrado" para sempre.
#    5. Orçamento por rodada (BUDGET consultas novas): uma lista gigante nova é enriquecida aos poucos, em vários
#       dias, sem estourar o tempo do GitHub Actions. O que ficou para depois NÃO entra no cache como "não existe".
#    6. (v2.3) Orçamento também por TEMPO (MINUTES): a rodada para de consultar títulos novos ao atingir o limite.
#    7. (v2.3) Cache compactado (tmdb-cache.json.gz): ~5× menor, longe do limite de 100 MB por arquivo do GitHub.
#    8. (v2.3) Respeita o relógio do workflow: se existir JOB_DEADLINE (definido no 1º passo do daily-refresh.yml),
#       TMDB e teste de links param a tempo de sobrar RESERVE_MIN minutos para os passos finais e o commit.
RATE, BUDGET, MISS_DAYS, WORKERS, MINUTES, RESERVE_MIN = 38, 150000, 30, 16, 45, 8


def time_left():
    """Segundos até o fim do orçamento do workflow (JOB_DEADLINE − reserva). Sem JOB_DEADLINE: infinito."""
    d = float(os.environ.get("JOB_DEADLINE") or 0)
    return d - time.time() - RESERVE_MIN * 60 if d else float("inf")


def _load_json(path):
    """Lê path.gz (novo) ou path (antigo). Sem arquivo → {}."""
    for p, op in ((path + ".gz", gzip.open), (path, open)):
        try:
            with op(p, "rt", encoding="utf-8") as f:
                return json.load(f)
        except FileNotFoundError:
            continue
        except Exception:
            return {}
    return {}


def _save_json(path, data):
    """Grava compactado em path.gz e apaga o path antigo (sem .gz), se existir."""
    with gzip.open(path + ".gz", "wt", encoding="utf-8", compresslevel=6) as f:
        json.dump(data, f, ensure_ascii=False, separators=(",", ":"))
    if os.path.exists(path):
        os.remove(path)


class TMDB:
    SKIP = "SKIP"   # orçamento da rodada acabou: tenta na próxima

    def __init__(self, key, cache_path, lang="pt-BR"):
        self.key, self.lang, self.cache_path = key, lang, cache_path
        self.cache = _load_json(cache_path)
        # TMDB fica com até 75% do tempo que resta (o teste de links usa o resto), nunca mais que MINUTES
        self.deadline = time.monotonic() + max(0, min(MINUTES * 60, time_left() * 0.75))
        self.today = int(time.time() // 86400)
        for k, v in list(self.cache.items()):            # "não encontrado" antigo (0) passa a valer por MISS_DAYS
            if v == 0: self.cache[k] = {"miss": self.today}
        self.genres = {}
        self.calls = 0
        self._tls = threading.local()
        self._lock = threading.Lock()
        self._inflight = {}
        self._next_slot = 0.0

    def _pace(self):                                       # distribui as consultas: no máximo RATE por segundo
        with self._lock:
            now = time.monotonic()
            slot = max(now, self._next_slot)
            self._next_slot = slot + 1.0 / RATE
        if slot > now: time.sleep(slot - now)

    def _conn(self, fresh=False):
        c = getattr(self._tls, "c", None)
        if c is None or fresh:
            if c is not None:
                try: c.close()
                except Exception: pass
            c = self._tls.c = http.client.HTTPSConnection("api.themoviedb.org", timeout=20)
        return c

    # 📘 get(path, params): GET na API do TMDB. Token v4 (começa com "eyJ") vai no cabeçalho; chave v3 vai no link.
    def get(self, path, **params):
        params.setdefault("language", self.lang)
        headers = {"User-Agent": "GreedyIPTV/1.0", "Accept": "application/json"}
        if self.key.startswith("eyJ"):
            headers["Authorization"] = "Bearer " + self.key
        else:
            params["api_key"] = self.key
        url = "/3" + path + "?" + urllib.parse.urlencode(params)
        for attempt in range(4):
            self._pace()
            with self._lock: self.calls += 1
            try:
                c = self._conn(fresh=attempt > 0)
                c.request("GET", url, headers=headers)
                r = c.getresponse()
                body = r.read()
            except (OSError, http.client.HTTPException):
                if attempt == 3: raise
                time.sleep(1 + attempt); continue
            if r.status == 200:
                return json.loads(body)
            if r.status == 429 or r.status >= 500:              # devagar / instável: espera e tenta de novo
                time.sleep(float(r.getheader("Retry-After") or 1 + attempt)); continue
            raise urllib.error.HTTPError(url, r.status, r.reason, r.headers, None)
        raise OSError("TMDB indisponível")

    # 📘 load_genres(): baixa uma vez os nomes dos gêneros em português (28 → "Ação", 35 → "Comédia"...).
    def load_genres(self):
        for t in ("movie", "tv"):
            try:
                for g in self.get(f"/genre/{t}/list").get("genres", []):
                    self.genres[g["id"]] = g["name"]
            except Exception:
                pass

    # 📘 find(title, year, kind, strict=False): procura um filme ("movie") ou série ("tv") e devolve um resumo,
    #    None (não existe no TMDB) ou TMDB.ERROR (falha de rede — o item NÃO é apagado nesse caso).
    #    Para não "batizar" um filme com o nome de outro, cada candidato ganha uma nota:
    #      título  → 3 se igual (título ou título original), 2 se um contém o outro e são parecidos no tamanho;
    #                 qualquer outro caso é recusado;
    #      ano     → +2 se bate (±1 ano); se o item tem ano e o candidato está a mais de 1 ano (2 em séries), recusa.
    #    strict=True (usado nas tentativas com título encurtado) só aceita se o ano do item existir e bater.
    ERROR = "ERR"

    def _cached(self, ck):
        """Resposta guardada válida: dict (achou), None (não existe, ainda no prazo) ou False (precisa consultar)."""
        hit = self.cache.get(ck)
        if isinstance(hit, dict):
            if "miss" in hit: return None if self.today - hit["miss"] < MISS_DAYS else False
            return hit if "votes" in hit else False          # v2: refaz 1× os antigos sem nº de votos
        return False

    def find(self, title, year, kind, strict=False):
        if strict and not year:
            return None
        ck = f"{kind}|{norm(title)}|{year or ''}|{int(strict)}"
        hit = self._cached(ck)
        if hit is not False:
            return hit
        with self._lock:                                     # voo único: o mesmo título só é consultado uma vez
            ev = self._inflight.get(ck)
            mine = ev is None
            if mine:
                if self.calls >= BUDGET or time.monotonic() > self.deadline: return self.SKIP
                ev = self._inflight[ck] = threading.Event()
        if not mine:
            ev.wait(60)
            hit = self._cached(ck)
            return self.ERROR if hit is False else hit
        try:
            return self._search(ck, title, year, kind, strict)
        finally:
            with self._lock: self._inflight.pop(ck, None)
            ev.set()

    def _search(self, ck, title, year, kind, strict):
        want, tol = norm(title), (1 if kind == "movie" else 2)
        best, best_score = None, 0
        for y in ([year, None] if year else [None]):
            params = {"query": title, "include_adult": "false"}
            if y:
                params["year" if kind == "movie" else "first_air_date_year"] = y
            try:
                res = self.get(f"/search/{kind}", **params).get("results", [])
            except Exception:
                return self.ERROR                              # erro de rede: não grava no cache, tenta amanhã
            for r in res[:10]:
                names = [norm(r.get("title") or r.get("name") or ""), norm(r.get("original_title") or r.get("original_name") or "")]
                if want in names:
                    score = 3
                elif any(n and (n in want or want in n) and min(len(n), len(want)) >= 0.7 * max(len(n), len(want)) for n in names):
                    score = 2
                else:
                    continue
                date = r.get("release_date") or r.get("first_air_date") or ""
                ry = int(date[:4]) if date[:4].isdigit() else 0
                if year and ry:
                    if abs(ry - year) > tol:
                        continue
                    score += 2
                elif strict:
                    continue
                score += min(r.get("vote_count", 0), 1000) / 10000          # desempate: o mais conhecido
                if score > best_score:
                    best, best_score = r, score
            if best and best_score >= 4:                       # título e ano batendo: não precisa tentar sem ano
                break
        info = None
        if best:
            date = best.get("release_date") or best.get("first_air_date") or ""
            info = {"id": best["id"], "title": best.get("title") or best.get("name") or title,
                    "year": int(date[:4]) if date[:4].isdigit() else 0,
                    "poster": TMDB_IMG + best["poster_path"] if best.get("poster_path") else "",
                    "genres": [self.genres.get(g, "") for g in best.get("genre_ids", [])[:3] if self.genres.get(g)],
                    "rating": round(best.get("vote_average") or 0, 1),
                    "votes": int(best.get("vote_count") or 0),   # v2: nº de votos → nota ponderada nos apps
                    "pop": round(best.get("popularity") or 0, 1)}  # v2.4: popularidade TMDB (procura recente)
        self.cache[ck] = info or {"miss": self.today}
        return info

    # 📘 episode_names(tv_id, season): títulos dos episódios de uma temporada {número: "título"} (com cache).
    def episode_names(self, tv_id, season):
        ck = f"season|{tv_id}|{season}"
        if ck not in self.cache:
            if self.calls >= BUDGET or time.monotonic() > self.deadline: return {}
            try:
                eps = self.get(f"/tv/{tv_id}/season/{season}").get("episodes", [])
                self.cache[ck] = {str(e["episode_number"]): e.get("name", "") for e in eps}
            except Exception:
                return {}
        return self.cache[ck]

    # 📘 save(): grava o cache em disco (playlists/tmdb-cache.json) para a próxima rodada.
    def save(self):
        _save_json(self.cache_path, self.cache)


# 📘 _read_vod(path): lê uma lista *-vod.m3u em blocos [{attrs, name, opts, url}] mantendo a ordem.
def _read_vod(path):
    with open(path, encoding="utf-8") as f:
        lines = f.read().splitlines()
    head = lines[0] if lines and lines[0].startswith("#EXTM3U") else "#EXTM3U"
    items, cur = [], None
    for ln in lines[1:] if lines and lines[0].startswith("#EXTM3U") else lines:
        if ln.startswith("#EXTINF"):
            attrs, name = _split_extinf(ln)
            cur = {"attrs": attrs, "name": name, "opts": []}
        elif ln.startswith("#") and cur is not None:
            cur["opts"].append(ln)
        elif ln.strip() and cur is not None:
            cur["url"] = ln.strip()
            items.append(cur)
            cur = None
    return head, items


# 📘 _write_vod(path, head, items): regrava a lista com os atributos (já enriquecidos) de cada item.
def _write_vod(path, head, items):
    out = [head]
    for it in items:
        attrs = " ".join(f'{k}="{str(v).replace(chr(34), chr(39))}"' for k, v in it["attrs"].items() if v not in ("", None))
        out.append(f"#EXTINF:-1 {attrs},{it['name']}")
        out.extend(it["opts"])
        out.append(it["url"])
    with open(path, "w", encoding="utf-8") as f:
        f.write("\n".join(out) + "\n")


# 📘 _apply(attrs, info): copia os dados do TMDB para os atributos do item. O pôster vem SEMPRE do TMDB
#    (regra do Fred: só fontes do TMDB) — as miniaturas dos acervos falhavam ou eram genéricas.
def _apply(attrs, info):
    attrs["tmdb-id"] = info["id"]
    if info["year"]:
        attrs["tvg-year"] = info["year"]
    if info["genres"]:
        attrs["tvg-genre"] = ", ".join(info["genres"])
    if info["rating"]:
        attrs["tvg-rating"] = info["rating"]
    if info.get("votes"):                    # v2: cache antigo não tem; os apps assumem poucos votos
        attrs["tvg-votes"] = info["votes"]
    if info.get("pop"):                      # v2.4: usado para escolher o que entra nas listas leves do Roku
        attrs["tvg-popularity"] = info["pop"]
    attrs["tvg-logo"] = info["poster"]


# 📘 Palavras que aparecem em títulos de COLEÇÕES de episódios ("Bonanza public domain episodes", "Dragnet Collection").
SHOW_NOISE = re.compile(r"(?<![\w])(episodes?|epis[oó]dios?|collection|cole[cç][aã]o|complete series|s[eé]rie completa|"
                        r"season\s*\d+|temporada\s*\d+|vol(?:ume)?\.?\s*\d+|tv series|tv show|series|s[eé]rie|show)(?![\w])", re.I)


# 📘 enrich_file(path, tmdb): enriquece UMA lista e APAGA o que o TMDB não reconhece (pedido do Fred:
#    "fontes não encontradas no TMDB devem ser excluídas"). Se a consulta falhou por erro de rede, o item fica.
#    Filmes/desenhos avulsos: um a um. Séries: uma busca por série (group-title "Séries · Nome"), aplicada a todos
#    os episódios, + título de cada episódio quando há S01E02. Devolve (com_metadados, total, removidos).
# 📘 v2.3: grupo de série = "Séries · Nome" / "Desenhos · Nome", mas NÃO "Desenhos · Anos 1950" (isso é década).
#    A versão antiga deixava o \s* "devolver" o espaço e a década passava como se fosse o nome de uma série:
#    todos os desenhos de uma década viravam UMA série chamada "Anos 1950" (e eram apagados).
SHOW_GROUP = re.compile(r"^(S[eé]ries|Desenhos)\s*·\s*(?!\s|Anos\b)(.+)$")


def enrich_file(path, tmdb):
    head, items = _read_vod(path)
    pd = os.path.basename(path) in PD_FILES
    why = {"falso": 0, "sem_poster": 0, "ano_suspeito": 0}            # motivos extras de remoção (para o relatório)
    shows, films = {}, []
    for it in items:
        g = it["attrs"].get("group-title", "")
        m = SHOW_GROUP.match(g)
        (shows.setdefault(m.group(2).strip(), []) if m else films).append(it)
    drop = set()                                               # ids (id(item)) dos itens a apagar

    def do_film(it):
        name = re.sub(r"[_\.]+", " ", it["name"])
        if FAKE.search(name):                                   # trailer, cena, crítica... não é o filme
            drop.add(id(it)); why["falso"] += 1
            return 0
        y = YEAR.search(name)
        year = int(y.group(1)) if y else 0
        title = _title_part(FILE_NOISE.sub(" ", QUALITY_RX.sub(" ", NOISE_RX.sub(" ", YEAR.sub(" ", name))))) or name
        # 📘 1ª tentativa: título limpo; 2ª: sem parênteses; depois só as primeiras palavras (nomes de arquivo têm
        #    "lixo" no fim) — essas versões encurtadas só valem se o ANO bater (strict), para não trocar de filme.
        words = title.split()
        tries = [(title, False), (_title_part(re.sub(r"\([^)]*\)", " ", title)), False)]
        tries += [(" ".join(words[:n]), True) for n in (4, 3, 2) if n < len(words)]
        info, had_error = None, False
        for t, strict in dict.fromkeys(x for x in tries if x[0] and len(x[0]) >= 3):
            r = tmdb.find(t, year, "movie", strict=strict)
            if r == TMDB.SKIP:                                  # orçamento acabou: fica fora hoje, volta amanhã
                drop.add(id(it))
                return 0
            if r == TMDB.ERROR:
                had_error = True
                continue
            if r:
                info = r
                break
        if info and not info.get("poster"):                     # sem pôster no TMDB: cadastro incompleto → fora
            drop.add(id(it)); why["sem_poster"] += 1
            return 0
        if info and pd and (info["year"] or 0) > PD_MAX_YEAR:      # filme recente num acervo de domínio público
            drop.add(id(it)); why["ano_suspeito"] += 1
            return 0
        if info:
            _apply(it["attrs"], info)
            y2 = info["year"] or year
            it["name"] = f"{info['title']} ({y2})" if y2 else info["title"]
            return 1
        if not had_error:
            drop.add(id(it))
        return 0

    def do_show(show, eps):
        y = YEAR.search(show)
        base = _title_part(SHOW_NOISE.sub(" ", FILE_NOISE.sub(" ", YEAR.sub(" ", re.sub(r"[_\.]+", " ", show))))) or show
        info = tmdb.find(base, int(y.group(1)) if y else 0, "tv")
        if info == TMDB.SKIP:
            drop.update(id(ep) for ep in eps)
            return 0
        if info == TMDB.ERROR:
            return 0
        if FAKE.search(show):
            drop.update(id(ep) for ep in eps); why["falso"] += len(eps)
            return 0
        if not info or not info.get("poster"):
            drop.update(id(ep) for ep in eps)
            if info:
                why["sem_poster"] += len(eps)
            return 0
        n = 0
        for ep in eps:
            if FAKE.search(re.sub(r"[_\.]+", " ", ep["name"])):        # episódio que é trailer/resumo/cena
                drop.add(id(ep)); why["falso"] += 1
                continue
            _apply(ep["attrs"], info)
            ep["attrs"]["group-title"] = re.sub(r"·\s*.+$", f"· {info['title']}", ep["attrs"]["group-title"])
            plain = re.sub(r"[_\.]+", " ", ep["name"])                    # "bonanza_ep_03.mp4" → "bonanza ep 03 mp4"
            code = next((rx.search(plain) for rx in EPISODE if rx.search(plain)), None)
            if code:
                s, e = int(code.groupdict().get("s") or 1), int(code.group("e"))
                title = tmdb.episode_names(info["id"], s).get(str(e), "")
                ep["name"] = f"{info['title']} S{s:02d}E{e:02d}" + (f" · {title}" if title and not re.match(r"^(epis[oó]dio|episode)\s*\d+$", title, re.I) else "")
            n += 1
        return n

    with cf.ThreadPoolExecutor(WORKERS) as ex:                # v2.2: 16 ao mesmo tempo; o ritmo é controlado em TMDB._pace
        done = sum(ex.map(do_film, films)) + sum(ex.map(lambda kv: do_show(*kv), shows.items()))
    kept = [it for it in items if id(it) not in drop]
    _write_vod(path, head, kept)
    return done, len(items), len(items) - len(kept), why


# 📘 Ordem de preferência quando o MESMO título (mesmo tmdb-id) aparece em várias listas: a primeira lista vence.
#    Internet Archive (MP4 h.264, toca em tudo) → Library of Congress → WikiFlix → listas extras do organizador.
PRIORITY = ["greedy-filmes-vod.m3u", "greedy-loc-vod.m3u", "greedy-wikiflix-vod.m3u", "greedy-desenhos-vod.m3u",
            "greedy-series-vod.m3u", "greedy-extra-filmes-vod.m3u", "greedy-extra-desenhos-vod.m3u", "greedy-extra-series-vod.m3u"]


# 📘 dedupe_across(folder): depois do TMDB, cada título tem um tmdb-id — o "CPF" do filme. Esta função percorre
#    TODAS as listas sob demanda e deixa cada filme UMA vez só (na lista de maior prioridade), e cada série numa
#    lista só (a que tem mais episódios). Pega, por exemplo, o mesmo "Nosferatu" vindo do Archive e do WikiFlix.
def dedupe_across(folder):
    files = [f for f in PRIORITY if os.path.exists(os.path.join(folder, f))]
    files += sorted(f for f in os.listdir(folder) if f.endswith("-vod.m3u") and "clipes" not in f and f not in files)
    data = {f: _read_vod(os.path.join(folder, f)) for f in files}
    is_ep = lambda it: SHOW_GROUP.match(it["attrs"].get("group-title", ""))
    # séries: escolhe, para cada tmdb-id, a lista com mais episódios
    best_show = {}
    for f in files:
        count = {}
        for it in data[f][1]:
            tid = it["attrs"].get("tmdb-id")
            if tid and is_ep(it):
                count[tid] = count.get(tid, 0) + 1
        for tid, n in count.items():
            if tid not in best_show or n > best_show[tid][1]:
                best_show[tid] = (f, n)
    seen_film, seen_url, seen_ep, removed = set(), set(), set(), {}
    for f in files:
        head, items = data[f]
        kept = []
        for it in items:
            tid = it["attrs"].get("tmdb-id")
            u = it["url"].split("?")[0].rstrip("/").lower()
            if u in seen_url:                                   # o MESMO arquivo com outro nome
                continue
            seen_url.add(u)
            if tid and is_ep(it):
                if best_show[tid][0] != f:
                    continue
                code = re.search(r"S(\d+)E(\d+)", it["name"])      # mesmo episódio (S01E03) duas vezes
                if code:
                    k = (tid, int(code.group(1)), int(code.group(2)))
                    if k in seen_ep:
                        continue
                    seen_ep.add(k)
            elif tid:
                if tid in seen_film:
                    continue
                seen_film.add(tid)
            kept.append(it)
        removed[f] = len(items) - len(kept)
        if removed[f]:
            _write_vod(os.path.join(folder, f), head, kept)
    return removed


# 📘 check_links(folder): testa cada vídeo sob demanda (inclusive clipes) e APAGA os desconectados.
#    Pede só o 1º byte do arquivo (Range: bytes=0-0), então não baixa o filme. Respostas:
#      200/206 → ok · 404/410 → link morto · 401/403/451 → acesso bloqueado (não toca para ninguém) → apagados.
#    Tempo esgotado ou erro 5xx/rede → o item FICA (pode ser instabilidade; testa de novo amanhã).
#    Links ok ficam guardados 7 dias em playlists/link-cache.json para a rotina não testar tudo todo dia.
LINK_TIMEOUT, LINK_DAYS = 8, 7
# 📘 v2.3: teste de links para listas enormes — 48 testes ao mesmo tempo, no máximo 6 por servidor (não sobrecarrega
#    o archive.org), limite de LINK_MINUTES por rodada; o que não deu tempo fica para amanhã (não é apagado).
LINK_WORKERS, LINK_PER_HOST, LINK_MINUTES = 48, 6, 20
# 📘 v2.5.2: em 01/01 o teste levou 11 min por causa de UM servidor (vídeos da Biblioteca do Congresso) que não
#    respondia: cada link esperava 8 s, 6 por vez, e como "sem resposta" não era guardado, tudo se repetia todo dia.
#    Agora: (1) "sem resposta" fica guardado UNSURE_DAYS dias (chave "?"+link) antes de testar de novo;
#    (2) servidor com HOST_GIVEUP respostas vazias seguidas é deixado para a próxima rodada (nada é apagado).
UNSURE_DAYS, HOST_GIVEUP = 3, 12


def _probe(url):
    req = urllib.request.Request(url, headers={"Range": "bytes=0-0", "User-Agent": "Mozilla/5.0 GreedyIPTV/1.0"})
    try:
        with urllib.request.urlopen(req, timeout=LINK_TIMEOUT) as r:
            r.read(1)
            return "ok" if r.status in (200, 206) else "?"
    except urllib.error.HTTPError as e:
        return "dead" if e.code in (401, 403, 404, 410, 451) else "?"
    except Exception:
        return "?"


def check_links(folder):
    cpath = os.path.join(folder, "link-cache.json")
    cache = _load_json(cpath)
    now = time.time()
    files = sorted(f for f in os.listdir(folder) if f.endswith("-vod.m3u"))
    data = {f: _read_vod(os.path.join(folder, f)) for f in files}
    fresh = lambda u: now - cache.get(u, 0) <= LINK_DAYS * 86400 or now - cache.get("?" + u, 0) <= UNSURE_DAYS * 86400
    todo = sorted({it["url"] for f in files for it in data[f][1] if not fresh(it["url"])},
                  key=lambda u: cache.get(u, 0))                 # os nunca testados (ou mais antigos) primeiro
    sems, lock, stop = {}, threading.Lock(), time.monotonic() + max(0, min(LINK_MINUTES * 60, time_left()))
    misses, skipped_hosts = {}, set()

    def probe(u):
        if time.monotonic() > stop: return "skip"                # sem tempo: fica para a próxima rodada
        host = urllib.parse.urlsplit(u).netloc
        with lock: sem = sems.setdefault(host, threading.Semaphore(LINK_PER_HOST))
        with sem:
            if misses.get(host, 0) >= HOST_GIVEUP:               # servidor não responde: tenta outro dia
                skipped_hosts.add(host); return "skip"
            r = _probe(u)
        with lock: misses[host] = misses.get(host, 0) + 1 if r == "?" else 0
        return r
    with cf.ThreadPoolExecutor(LINK_WORKERS) as ex:
        result = dict(zip(todo, ex.map(probe, todo)))
    if skipped_hosts:
        print(f"! links: servidores sem resposta, testados outro dia: {sorted(skipped_hosts)}", flush=True)
    removed = {}
    for f in files:
        head, items = data[f]
        kept = [it for it in items if result.get(it["url"]) != "dead"]
        for it in kept:
            r = result.get(it["url"])
            if r == "ok":
                cache[it["url"]] = now; cache.pop("?" + it["url"], None)
            elif r == "?":
                cache["?" + it["url"]] = now
        removed[f] = len(items) - len(kept)
        if removed[f]:
            _write_vod(os.path.join(folder, f), head, kept)
    cache = {u: t for u, t in cache.items() if now - t < LINK_DAYS * 86400}
    _save_json(cpath, {u: int(t) for u, t in cache.items()})
    return removed, sum(1 for r in result.values() if r != "skip")


# 📘 v2.3 · fit_size(folder): o GitHub recusa arquivos acima de 100 MB (e avisa acima de 50 MB). Se uma lista
#    passar de MAX_FILE_MB, ficam os títulos mais bem avaliados (nota ponderada) até caber; o resto sai do arquivo
#    e volta sozinho se a lista diminuir. Com ~350 bytes por item, 80 MB ≈ 230 mil itens por lista.
MAX_FILE_MB = 80


def fit_size(folder):
    cut = {}
    for fn in sorted(os.listdir(folder)):
        p = os.path.join(folder, fn)
        if not fn.endswith("-vod.m3u") or os.path.getsize(p) <= MAX_FILE_MB * 1e6:
            continue
        head, items = _read_vod(p)
        size = lambda it: len(it["name"]) + len(it["url"]) + sum(len(k) + len(str(v)) + 4 for k, v in it["attrs"].items()) + 16
        def wr(it):
            r, n = float(it["attrs"].get("tvg-rating") or 0), float(it["attrs"].get("tvg-votes") or 8)
            return (r * n + 6 * 40) / (n + 40) if r else 0
        order = sorted(range(len(items)), key=lambda i: -wr(items[i]))
        keep, total = set(), 0
        for i in order:
            total += size(items[i])
            if total > MAX_FILE_MB * 1e6 * 0.97: break
            keep.add(i)
        kept = [it for i, it in enumerate(items) if i in keep]          # mantém a ordem original
        _write_vod(p, head, kept)
        cut[fn] = len(items) - len(kept)
    return cut


# 📘 main(): uso pela linha de comando — python tools/organizar.py --tmdb playlists
#    1) enriquece cada lista e apaga o que o TMDB não reconhece; 2) tira repetidos entre listas pelo tmdb-id;
#    3) grava o resumo em playlists/tmdb-report.json. Sem a chave TMDB_API_KEY, só avisa e sai (nada é apagado).
def main():
    if len(sys.argv) < 3 or sys.argv[1] != "--tmdb":
        sys.exit("uso: python tools/organizar.py --tmdb <pasta das listas>")
    folder, key = sys.argv[2], os.environ.get("TMDB_API_KEY", "").strip()
    if not key:
        print("! TMDB_API_KEY não configurada — metadados do TMDB não foram adicionados.")
        dead, tested = check_links(folder)                      # o teste de links roda mesmo sem a chave
        print(f"✓ links testados: {tested}; desconectados removidos: {sum(dead.values())}")
        return
    tmdb = TMDB(key, os.path.join(folder, "tmdb-cache.json"))
    tmdb.load_genres()
    report = {}
    for fn in sorted(os.listdir(folder)):
        if fn.endswith("-vod.m3u") and "clipes" not in fn:
            done, total, gone, why = enrich_file(os.path.join(folder, fn), tmdb)
            report[fn] = {"com_metadados": done, "itens": total, "removidos_total": gone,
                          "removidos_falsos": why["falso"], "removidos_sem_poster": why["sem_poster"],
                          "removidos_ano_suspeito": why["ano_suspeito"],
                          "removidos_sem_tmdb": gone - sum(why.values())}
            print(f"✓ TMDB {fn}: {done}/{total} com metadados, {gone} removidos {why}")
    dup = dedupe_across(folder)
    for fn, n in dup.items():
        report.setdefault(fn, {})["repetidos_entre_listas"] = n
    print(f"✓ repetidos removidos: {sum(dup.values())} {dup}")
    dead, tested = check_links(folder)                          # por último: só testa o que sobrou
    for fn, n in dead.items():
        report.setdefault(fn, {})["removidos_link_morto"] = n
    print(f"✓ links testados: {tested}; desconectados removidos: {sum(dead.values())} {dead}")
    cut = fit_size(folder)
    if cut:
        print(f"✓ listas acima de {MAX_FILE_MB} MB reduzidas aos títulos mais bem avaliados: {cut}")
        for fn, n in cut.items():
            report.setdefault(fn, {})["fora_por_tamanho"] = n
    tmdb.save()
    report["consultas_tmdb"] = tmdb.calls
    report["consultas_adiadas"] = "sim (orçamento da rodada)" if tmdb.calls >= BUDGET or time.monotonic() > tmdb.deadline else "não"
    with open(os.path.join(folder, "tmdb-report.json"), "w", encoding="utf-8") as f:
        json.dump(report, f, indent=2, ensure_ascii=False)


if __name__ == "__main__":
    main()
