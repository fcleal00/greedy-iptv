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

' 📘 v2.4 · ordem de CARGA (o Início aparece assim que a 1ª seção chega; as outras vão chegando em segundo plano).
'    "pos" é a posição no MENU, que continua igual: TV Brasil, TV EUA, TV Mundo, Filmes, Séries, Desenhos, Clipes.
function sections() as Object
    return [
        { t: "TV Brasil", lite: "br.m3u", pos: 0, kind: "live", files: ["greedy-br.m3u"] }
        { t: "Filmes", lite: "filmes.m3u", pos: 3, kind: "vod", files: ["greedy-filmes-vod.m3u", "greedy-wikiflix-vod.m3u", "greedy-loc-vod.m3u", "greedy-extra-filmes-vod.m3u"] }
        { t: "Séries", lite: "series.m3u", pos: 4, kind: "vod", files: ["greedy-series-vod.m3u", "greedy-extra-series-vod.m3u"] }
        { t: "Desenhos", lite: "desenhos.m3u", pos: 5, kind: "vod", files: ["greedy-desenhos-vod.m3u", "greedy-extra-desenhos-vod.m3u"] }
        { t: "TV EUA", lite: "us.m3u", pos: 1, kind: "live", files: ["greedy-us.m3u"] }
        { t: "TV Mundo", lite: "world.m3u", pos: 2, kind: "live", files: ["greedy-world.m3u"] }
        { t: "Clipes", lite: "clipes.m3u", pos: 6, kind: "vod", files: ["greedy-clipes-vod.m3u", "greedy-extra-clipes-vod.m3u"] }
    ]
end function

' 📘 v2.4 · limites para o Roku não travar com listas enormes (os outros apps continuam mostrando tudo):
'    MAX_ITEMS  = no máximo 3.000 itens por seção (canais: os primeiros da lista, que a rotina já ordena com os que
'                 funcionam em primeiro; filmes/desenhos/clipes: os mais bem avaliados; séries: as 400 melhores).
'    MAX_BYTES  = baixa no máximo 4 MB de cada arquivo (~12 mil itens) — o Roku tem pouca memória por canal.
function MAX_ITEMS() as Integer
    return 3000
end function

function MAX_SHOWS() as Integer
    return 400
end function

function MAX_BYTES() as Integer
    return 4000000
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
    m.top.guide = g.ids
    m.top.discover = buildDiscover(ParseJson(fetch(base() + "discover.json")))
    plan = []
    for each s in sections()
        plan.Push({ t: s.t, pos: s.pos })
    end for
    m.top.plan = plan
    nLive = 0
    nVod = 0
    seen = {}
    for each s in sections()
        sec = CreateObject("roSGNode", "ContentNode")
        sec.title = s.t
        sec.addFields({ kind: s.kind, pos: s.pos })
        items = []
        ' v2.4: primeiro a lista LEVE que a rotina do GitHub prepara para o Roku (playlists/roku/), já com o que
        '       está em alta / mais popular; se ela não existir (rotina antiga), usa as listas completas.
        lite = parseM3U(fetch(base() + "roku/" + s.lite))
        files = s.files
        if lite.Count() > 0 then files = []
        for each it in lite
            if not seen.DoesExist(it.url) then
                seen[it.url] = true
                items.Push(it)
            end if
        end for
        for each f in files
            for each it in parseM3U(fetch(base() + f))
                if not seen.DoesExist(it.url) then
                    seen[it.url] = true
                    items.Push(it)
                end if
            end for
        end for
        items = capItems(items, s)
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
        if s.kind = "live" then nLive = nLive + sec.getChildCount() else nVod = nVod + sec.getChildCount()
        m.top.stamp = nLive.ToStr() + " canais · " + nVod.ToStr() + " títulos sob demanda"
        m.top.section = sec          ' entrega a seção pronta (até vazia, para o menu tirar o "carregando")
    end for
    m.top.done = true
end sub

' 📘 capItems(itens, seção): aplica MAX_ITEMS / MAX_SHOWS (ver acima). Usa a nota ponderada (score) para escolher.
function capItems(items as Object, s as Object) as Object
    if s.kind = "live" then
        if items.Count() <= MAX_ITEMS() then return items
        out = []
        for i = 0 to MAX_ITEMS() - 1
            out.Push(items[i])
        end for
        return out
    end if
    if s.t = "Séries" then
        best = {}
        for each it in items
            if it.show <> "" then
                sc = score(it)
                if not best.DoesExist(it.show) or best[it.show] < sc then best[it.show] = sc
            end if
        end for
        if best.Count() <= MAX_SHOWS() then return items
        arr = []
        for each k in best
            arr.Push({ k: k, s: best[k] })
        end for
        arr.SortBy("s", "r")
        keep = {}
        for i = 0 to MAX_SHOWS() - 1
            keep[arr[i].k] = true
        end for
        out = []
        for each it in items
            if it.show = "" or keep.DoesExist(it.show) then out.Push(it)
        end for
        return out
    end if
    if items.Count() <= MAX_ITEMS() then return items
    for each it in items
        it.sc = score(it)
    end for
    items.SortBy("sc", "r")
    out = []
    for i = 0 to MAX_ITEMS() - 1
        out.Push(items[i])
    end for
    return out
end function

' 📘 fetch(url): baixa um arquivo de texto por https (o Roku exige o pacote de certificados).
function fetch(url as String) as String
    t = CreateObject("roUrlTransfer")
    t.SetCertificatesFile("common:/certs/ca-bundle.crt")
    t.InitClientCertificates()
    t.AddHeader("User-Agent", "GreedyRoku/1.0")
    ' v2.4: no máximo MAX_BYTES por arquivo (pedido parcial; sem compressão, para o corte cair em texto puro)
    t.AddHeader("Range", "bytes=0-" + (MAX_BYTES() - 1).ToStr())
    t.SetUrl(url)
    txt = t.GetToString()
    if txt = invalid then return ""
    if txt <> "" and LCase(Right(url, 4)) = ".m3u" and Right(txt, 1) <> Chr(10) then
        ' veio cortado (as listas da rotina sempre terminam com quebra de linha): descarta a última linha incompleta
        i = Len(txt)
        while i > 0 and Mid(txt, i, 1) <> Chr(10)
            i = i - 1
        end while
        txt = Left(txt, i)
    end if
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
    ' nome = o que vem depois da primeira vírgula, depois de tirar os atributos (tvg-logo="..." etc.)
    ' v2.6: antes procurava a última aspa da linha; nomes com aspas ("Shamrock" and "Erin") ficavam sem título
    bare = m.reAttr.ReplaceAll(inf, "")
    c = bare.Instr(",")
    name = ""
    if c >= 0 then name = bare.Mid(c + 1).Trim()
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
