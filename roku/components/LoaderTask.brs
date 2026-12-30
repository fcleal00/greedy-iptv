' 📘 LoaderTask.brs: baixa as listas prontas da pasta playlists/ do GitHub (as mesmas dos outros apps),
'    lê cada linha #EXTINF e monta uma árvore de ContentNode:
'      raiz → seções (TV Brasil, TV EUA, TV Mundo, Filmes, Séries, Desenhos, Clipes) → itens.
'    Séries organizadas (group-title "Séries · Nome") viram um item com os episódios dentro.
'    O filtro legal NÃO está aqui: ele roda só na rotina do GitHub, como nos outros apps.

sub init()
    m.top.functionName = "load"
end sub

' 📘 GENRES: os mesmos botões de gênero do app web. Cada um junta os nomes que o TMDB usa (pt-BR e inglês).
function genreChips() as Object
    return [
        ["Ação", "ação|action|action & adventure"], ["Aventura", "aventura|adventure|action & adventure"], ["Comédia", "comédia|comedy"],
        ["Drama", "drama"], ["Romance", "romance"], ["Suspense", "mistério|mystery|suspense"], ["Thriller", "thriller"],
        ["Terror", "terror|horror"], ["Crime", "crime"], ["Ficção científica", "ficção científica|science fiction|sci-fi & fantasy|fantasia|fantasy"],
        ["Faroeste", "faroeste|western"], ["Guerra", "guerra|war|war & politics"], ["Infantil", "família|family|animação|animation|kids|infantil"],
        ["Documentário", "documentário|documentary"], ["Musical", "música|music"], ["História", "história|history"]
    ]
end function

' 📘 genreTags("Comédia, Romance") → "|Comédia|Romance|" (compara gênero a gênero: "Animação" não vira "Ação")
function genreTags(g as String) as String
    if g = "" then return ""
    toks = {}
    for each part in g.Tokenize(",")
        toks[LCase(part.Trim())] = true
    end for
    out = "|"
    for each chip in genreChips()
        for each alias in chip[1].Tokenize("|")
            if toks.DoesExist(alias) then
                out = out + chip[0] + "|"
                exit for
            end if
        end for
    end for
    if out = "|" then return ""
    return out
end function

function base() as String
    return "https://raw.githubusercontent.com/fcleal00/greedy-iptv/main/playlists/"
end function

function sections() as Object
    return [
        { t: "TV Brasil", kind: "live", files: ["greedy-br.m3u"] }
        { t: "TV EUA", kind: "live", files: ["greedy-us.m3u"] }
        { t: "TV Mundo", kind: "live", files: ["greedy-world.m3u"] }
        { t: "Filmes", kind: "vod", files: ["greedy-filmes-vod.m3u", "greedy-wikiflix-vod.m3u", "greedy-loc-vod.m3u", "greedy-extra-filmes-vod.m3u"] }
        { t: "Séries", kind: "vod", files: ["greedy-series-vod.m3u", "greedy-extra-series-vod.m3u"] }
        { t: "Desenhos", kind: "vod", files: ["greedy-desenhos-vod.m3u", "greedy-extra-desenhos-vod.m3u"] }
        { t: "Clipes", kind: "vod", files: ["greedy-clipes-vod.m3u", "greedy-extra-clipes-vod.m3u"] }
    ]
end function

sub load()
    q = Chr(34)
    ' 📘 expressões regulares criadas uma vez só (criar uma por item deixaria a carga lenta)
    m.reAttr = CreateObject("roRegex", "([A-Za-z0-9_-]+)=" + q + "([^" + q + "]*)" + q, "")
    m.reShow = CreateObject("roRegex", "^(Séries|Series|Desenhos)\s*·\s*(.+)$", "")
    m.reYear = CreateObject("roRegex", "\s*\((\d{4})\)\s*$", "")
    m.reTag = CreateObject("roRegex", "\s*[\[(]([^\])]+)[\])]\s*$", "")
    ' 📘 guia (guide.json) e Descobrir (discover.json): gerados pela rotina do GitHub (tools/tv_extras.py)
    g = ParseJson(fetch(base() + "guide.json"))
    if type(g) <> "roAssociativeArray" then g = { ids: {}, names: {} }
    if type(g.ids) <> "roAssociativeArray" then g.ids = {}
    if type(g.names) <> "roAssociativeArray" then g.names = {}
    m.guide = g
    m.top.discover = buildDiscover(ParseJson(fetch(base() + "discover.json")))
    root = CreateObject("roSGNode", "ContentNode")
    nLive = 0
    nVod = 0
    seen = {}
    for each s in sections()
        sec = CreateObject("roSGNode", "ContentNode")
        sec.title = s.t
        sec.addFields({ kind: s.kind })
        items = []
        for each f in s.files
            for each it in parseM3U(fetch(base() + f))
                if not seen.DoesExist(it.url) then
                    seen[it.url] = true
                    items.Push(it)
                end if
            end for
        end for
        if s.kind = "vod" then items.SortBy("sortkey")
        shows = {}
        for each it in items
            fmt = streamFormat(it.url)
            if fmt <> "" then
                if it.show <> "" then
                    ' 📘 episódio de série: entra dentro do item da série (criado na 1ª vez que aparece)
                    if not shows.DoesExist(it.show) then
                        sh = sec.createChild("ContentNode")
                        sh.title = it.show
                        sh.HDPosterUrl = it.logo
                        sh.FHDPosterUrl = it.logo
                        sh.description = vodLine(it, true)
                        sh.addFields({ kind: "series", key: "serie:" + it.show, gtags: genreTags(it.genre), isFav: false, score: score(it) })
                        shows[it.show] = sh
                    end if
                    ep = shows[it.show].createChild("ContentNode")
                    fill(ep, it, fmt, "ep")
                    ep.title = episodeTitle(it.name, it.show)
                else
                    node = sec.createChild("ContentNode")
                    fill(node, it, fmt, s.kind)
                end if
            end if
        end for
        if s.kind = "vod" and s.t <> "Clipes" then sec.addFields({ chips: countChips(sec) })
        if s.kind = "live" then sec.addFields({ chips: countTags(sec) })
        if sec.getChildCount() > 0 then
            root.appendChild(sec)
            if s.kind = "live" then nLive = nLive + sec.getChildCount() else nVod = nVod + sec.getChildCount()
        end if
    end for
    m.top.stamp = nLive.ToStr() + " canais · " + nVod.ToStr() + " títulos sob demanda"
    m.top.guide = g.ids
    m.top.content = root
end sub

' 📘 fetch(url): baixa um arquivo de texto por https (o Roku exige o pacote de certificados).
function fetch(url as String) as String
    t = CreateObject("roUrlTransfer")
    t.SetCertificatesFile("common:/certs/ca-bundle.crt")
    t.InitClientCertificates()
    t.EnableEncodings(true)
    t.AddHeader("User-Agent", "GreedyRoku/1.0")
    t.SetUrl(url)
    txt = t.GetToString()
    if txt = invalid then return ""
    return txt
end function

' 📘 parseM3U(texto): devolve [{name, url, logo, group, year, genre, rating, country, artist, opts, show}]
function parseM3U(text as String) as Object
    items = []
    if text.Instr("#EXTINF") < 0 then return items
    inf = ""
    opts = []
    for each raw in text.Tokenize(Chr(10))
        ln = raw.Trim()
        if ln.Left(7) = "#EXTINF" then
            inf = ln
            opts = []
        else if ln.Left(11) = "#EXTVLCOPT:" then
            opts.Push(ln.Mid(11))
        else if ln <> "" and ln.Left(1) <> "#" and inf <> "" then
            it = parseInf(inf)
            it.url = ln
            it.opts = opts
            items.Push(it)
            inf = ""
        end if
    end for
    return items
end function

function parseInf(inf as String) as Object
    q = Chr(34)
    a = {}
    for each mt in m.reAttr.MatchAll(inf)
        a[LCase(mt[1])] = mt[2]
    end for
    ' nome = o que vem depois da primeira vírgula que aparece após o último atributo entre aspas
    lastQ = -1
    p = inf.Instr(q)
    while p >= 0
        lastQ = p
        p = inf.Instr(p + 1, q)
    end while
    c = inf.Instr(lastQ + 1, ",")
    name = ""
    if c >= 0 then name = inf.Mid(c + 1).Trim()
    it = {
        name: name, logo: get(a, "tvg-logo"), group: get(a, "group-title"), year: get(a, "tvg-year"),
        genre: get(a, "tvg-genre"), rating: get(a, "tvg-rating"), votes: get(a, "tvg-votes"), country: get(a, "tvg-country"),
        artist: get(a, "tvg-artist"), show: "", tvgid: LCase(get(a, "tvg-id")), cats: get(a, "tvg-categories")
    }
    ' 📘 "Séries · Bonanza" / "Desenhos · Popeye" = episódio de uma série organizada ("Desenhos · Anos 30" não é série)
    sm = m.reShow.Match(it.group)
    if sm.Count() > 2 and Left(sm[2], 5) <> "Anos " then it.show = sm[2].Trim()
    ' ano no fim do nome: "Nosferatu (1922)"
    yre = m.reYear
    ym = yre.Match(it.name)
    if ym.Count() > 1 then
        if it.year = "" then it.year = ym[1]
        it.name = yre.Replace(it.name, "")
    end if
    it.sortkey = LCase(it.name)
    return it
end function

function get(a as Object, k as String) as String
    if a.DoesExist(k) then return a[k]
    return ""
end function

' 📘 streamFormat(url): tipo de vídeo para o player do Roku. "" = formato que o Roku não toca (pulado).
function streamFormat(url as String) as String
    u = LCase(url)
    qm = u.Instr("?")
    if qm >= 0 then u = u.Left(qm)
    if u.Instr("m3u8") >= 0 then return "hls"
    if u.Right(4) = ".mp4" or u.Right(4) = ".m4v" or u.Right(4) = ".mov" then return "mp4"
    if u.Right(4) = ".mkv" then return "mkv"
    if u.Right(4) = ".mp3" then return "mp3"
    if u.Right(5) = ".webm" or u.Right(4) = ".ogv" or u.Right(4) = ".avi" then return ""
    return "hls"
end function

sub fill(node as Object, it as Object, fmt as String, kind as String)
    node.url = it.url
    node.streamFormat = fmt
    node.HDPosterUrl = it.logo
    node.FHDPosterUrl = it.logo
    node.addFields({ kind: kind, key: it.url, isFav: false })
    headers = []
    for each o in it.opts
        lo = LCase(o)
        if lo.Left(15) = "http-user-agent" then headers.Push("User-Agent: " + o.Mid(16))
        if lo.Left(14) = "http-referrer=" or lo.Left(13) = "http-referer=" then headers.Push("Referer: " + o.Mid(o.Instr("=") + 1))
        if lo.Left(12) = "http-origin=" then headers.Push("Origin: " + o.Mid(12))
    end for
    if headers.Count() > 0 then node.HttpHeaders = headers
    if kind = "live" then
        ' 📘 tira marcas como [Geo-blocked] do nome e mostra na segunda linha
        tre = m.reTag
        tag = ""
        tm = tre.Match(it.name)
        if tm.Count() > 1 then
            if LCase(tm[1]).Instr("geo") >= 0 then tag = "só no país de origem" else tag = tm[1]
            it.name = tre.Replace(it.name, "")
        end if
        node.title = it.name
        sub1 = it.group
        if tag <> "" then sub1 = sub1 + " · " + tag
        node.description = sub1
        ' 📘 liga o canal ao guia: pelo tvg-id (sem o "@...") ou, se não tiver, pelo nome simplificado
        gid = it.tvgid
        at = gid.Instr("@")
        if at >= 0 then gid = gid.Left(at)
        if not m.guide.ids.DoesExist(gid) then
            nk = simpleKey(it.name)
            if m.guide.names.DoesExist(nk) then gid = m.guide.names[nk] else gid = ""
        end if
        ' 📘 categorias do canal: o grupo da lista (ex.: Notícias) + as de tvg-categories (ex.: "Geral;Filmes")
        tags = "|"
        parts = [it.group]
        for each x in it.cats.Tokenize(";")
            parts.Push(x)
        end for
        for each cname in parts
            cname = cname.Trim()
            if cname <> "" and tags.Instr("|" + cname + "|") < 0 then tags = tags + cname + "|"
        end for
        if tags = "|" then tags = ""
        node.addFields({ initials: initials(it.name), epg: gid, nowText: "", gtags: tags })
    else
        node.title = it.name
        node.description = vodLine(it, false)
        node.addFields({ gtags: genreTags(it.genre), score: score(it) })
    end if
end sub

' 📘 v2: score(item) = nota ponderada (média bayesiana): 10,0 com 3 votos não passa à frente de 8,1 com 900 votos.
'    Sem contagem de votos (listas antigas) usa 8 votos. Serve para ordenar os trilhos do Início.
function score(it as Object) as Float
    r = Val(it.rating)
    if r <= 0 then return 0
    n = Val(it.votes)
    if n <= 0 then n = 8
    return (r * n + 6 * 40) / (n + 40)
end function

function vodLine(it as Object, isShow as Boolean) as String
    parts = []
    if it.artist <> "" then parts.Push(it.artist)
    if it.rating <> "" and it.rating <> "0" then parts.Push("Nota " + it.rating)
    if it.year <> "" and it.year <> "0" then parts.Push(it.year)
    if it.genre <> "" then parts.Push(it.genre.Tokenize(",")[0].Trim())
    out = ""
    for each p in parts
        if out <> "" then out = out + " · "
        out = out + p
    end for
    return out
end function

function episodeTitle(name as String, show as String) as String
    if LCase(name.Left(Len(show))) = LCase(show) then
        rest = name.Mid(Len(show)).Trim()
        while rest.Len() > 0 and (rest.Left(1) = "-" or rest.Left(1) = ":" or rest.Left(1) = "·" or rest.Left(1) = "–")
            rest = rest.Mid(1).Trim()
        end while
        if rest <> "" then return rest
    end if
    return name
end function

function initials(s as String) as String
    out = ""
    for each w in s.Tokenize(" ")
        if out.Len() < 2 and w.Len() > 0 then out = out + UCase(w.Left(1))
    end for
    return out
end function

function simpleKey(s as String) as String
    r = CreateObject("roRegex", "[^a-z0-9]", "")
    return r.ReplaceAll(LCase(s), "")
end function

' 📘 buildDiscover(json): monta "Descobrir filmes" e "Descobrir séries" com pôster, nota, sinopse e onde assistir
function buildDiscover(d as Dynamic) as Object
    root = CreateObject("roSGNode", "ContentNode")
    m.esc = CreateObject("roUrlTransfer")
    if type(d) <> "roAssociativeArray" then return root
    for each pair in [["filmes", "Descobrir filmes"], ["series", "Descobrir séries"]]
        list = d[pair[0]]
        if type(list) = "roArray" and list.Count() > 0 then
            sec = root.createChild("ContentNode")
            sec.title = pair[1]
            sec.addFields({ kind: "disc" })
            for each r in list
                n = sec.createChild("ContentNode")
                n.title = r.name
                n.HDPosterUrl = "https://image.tmdb.org/t/p/w342" + r.poster
                n.FHDPosterUrl = n.HDPosterUrl
                parts = []
                if r.vote <> invalid and r.vote > 0 then parts.Push("Nota " + Str(r.vote).Trim())
                if r.year <> invalid and r.year > 0 then parts.Push(r.year.ToStr())
                meta = ""
                for each p in parts
                    if meta <> "" then meta = meta + " · "
                    meta = meta + p
                end for
                n.description = meta
                prov = ""
                if type(r.prov) = "roArray" then
                    for each p in r.prov
                        if prov <> "" then prov = prov + ", "
                        prov = prov + p
                    end for
                end if
                url = ""
                if r.url <> invalid then url = r.url
                yt = ""
                if r.yt <> invalid then yt = r.yt
                ' 📘 QR code do trailer montado aqui (na tarefa): roUrlTransfer não pode ser usado na tela principal
                qr = ""
                if yt <> "" then qr = "https://api.qrserver.com/v1/create-qr-code/?size=280x280&margin=8&data=" + m.esc.Escape("https://www.youtube.com/watch?v=" + yt)
                ov = ""
                if type(r.overview) = "roString" or type(r.overview) = "String" then ov = r.overview
                n.addFields({ kind: "disc", key: "tmdb:" + r.t + r.id.ToStr(), overview: ov, prov: prov, playurl: url, greedy: (r.greedy <> invalid), yt: yt, qr: qr, isFav: false })
            end for
        end if
    end for
    return root
end function

' 📘 countChips(seção): [["Todos", total], ["Comédia", 12], ...] só com os gêneros que existem na seção
function countChips(sec as Object) as Object
    n = sec.getChildCount()
    out = [["Todos", n]]
    for each chip in genreChips()
        k = 0
        tag = "|" + chip[0] + "|"
        for i = 0 to n - 1
            gt = sec.getChild(i).gtags
            if gt <> invalid and gt.Instr(tag) >= 0 then k = k + 1
        end for
        if k > 0 then out.Push([chip[0], k])
    end for
    return out
end function

' 📘 countTags(seção de canais): as 11 categorias mais comuns, com a quantidade, depois de "Todos"
function countTags(sec as Object) as Object
    n = sec.getChildCount()
    counts = {}
    names = []
    for i = 0 to n - 1
        gt = sec.getChild(i).gtags
        if gt <> invalid and gt <> "" then
            for each tg in gt.Tokenize("|")
                if counts.DoesExist(tg) then
                    counts[tg] = counts[tg] + 1
                else
                    counts[tg] = 1
                    names.Push(tg)
                end if
            end for
        end if
    end for
    arr = []
    for each nm in names
        arr.Push({ name: nm, k: counts[nm] })
    end for
    arr.SortBy("k", "r")
    out = [["Todos", n]]
    for each a in arr
        if out.Count() < 12 then out.Push([a.name, a.k])
    end for
    return out
end function
