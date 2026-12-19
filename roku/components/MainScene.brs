' 📘 MainScene.brs: comportamento da tela do canal Roku.
'    Menu (esquerda): seções de canais e filmes, Favoritos, Guia de TV, Descobrir filmes, Descobrir séries e Buscar.
'    Controle: ▲▼◀▶ navegam · OK abre · * (Options) favorita · Voltar fecha o player/painel ou sai.
'    No player de um canal ao vivo, ▲/▼ trocam para o canal anterior/seguinte da mesma lista.

sub init()
    m.menu = m.top.findNode("menu")
    m.chGrid = m.top.findNode("chGrid")
    m.vodGrid = m.top.findNode("vodGrid")
    m.chips = m.top.findNode("chips")
    m.chips.observeField("itemSelected", "onChip")
    m.epsPanel = m.top.findNode("epsPanel")
    m.eps = m.top.findNode("eps")
    m.epsTitle = m.top.findNode("epsTitle")
    m.infoPanel = m.top.findNode("infoPanel")
    m.video = m.top.findNode("video")
    m.status = m.top.findNode("status")
    m.secTitle = m.top.findNode("secTitle")
    m.toast = m.top.findNode("toast")
    m.toastText = m.top.findNode("toastText")
    m.toastTimer = m.top.findNode("toastTimer")
    m.guideTimer = m.top.findNode("guideTimer")
    m.guideView = m.top.findNode("guideView")
    m.tg = m.top.findNode("tg")
    m.tg.observeField("programFocused", "onTgFocus")
    m.tg.observeField("channelFocused", "onTgFocus")
    m.tg.observeField("programSelected", "onTgSelect")

    m.toastTimer.observeField("fire", "hideToast")
    m.guideTimer.observeField("fire", "onGuideTick")
    m.menu.observeField("itemFocused", "onMenuFocus")
    m.menu.observeField("itemSelected", "onMenuSelect")
    m.chGrid.observeField("itemSelected", "onGridSelect")
    m.vodGrid.observeField("itemSelected", "onGridSelect")
    m.eps.observeField("itemSelected", "onEpSelect")
    m.video.observeField("state", "onVideoState")

    m.root = invalid
    m.guide = {}
    m.disc = invalid
    m.entries = []
    m.lastQuery = ""
    m.searchSec = invalid
    m.panelMode = ""
    m.favs = loadFavs()
    m.status.text = "Carregando listas do GitHub..."

    m.task = CreateObject("roSGNode", "LoaderTask")
    m.task.observeField("content", "onLoaded")
    m.task.control = "RUN"
    m.menu.setFocus(true)
end sub

sub onLoaded()
    m.root = m.task.content
    m.guide = m.task.guide
    if m.guide = invalid then m.guide = {}
    m.disc = m.task.discover
    m.status.text = m.task.stamp
    buildMenu()
    if m.root.getChildCount() = 0 then
        m.secTitle.text = "Não consegui baixar as listas. Confira a internet e abra de novo."
        return
    end if
    showEntry(0)
    m.guideTimer.control = "start"
end sub

' 📘 buildMenu(): monta o menu e guarda em m.entries o que cada linha abre
sub buildMenu()
    mc = CreateObject("roSGNode", "ContentNode")
    m.entries = []
    for i = 0 to m.root.getChildCount() - 1
        s = m.root.getChild(i)
        addEntry(mc, s.title + "   " + s.getChildCount().ToStr(), { type: "sec", node: s })
    end for
    addEntry(mc, "Favoritos   " + m.favs.Count().ToStr(), { type: "favs" })
    if m.guide.Count() > 0 then addEntry(mc, "Guia de TV", { type: "guide" })
    if m.disc <> invalid then
        for i = 0 to m.disc.getChildCount() - 1
            addEntry(mc, m.disc.getChild(i).title, { type: "sec", node: m.disc.getChild(i) })
        end for
    end if
    addEntry(mc, "Buscar", { type: "search" })
    m.menu.content = mc
end sub

sub addEntry(mc as Object, title as String, e as Object)
    c = mc.createChild("ContentNode")
    c.title = title
    m.entries.Push(e)
end sub

sub onMenuFocus()
    showEntry(m.menu.itemFocused)
end sub

sub onMenuSelect()
    e = m.entries[m.menu.itemSelected]
    if e = invalid then return
    if e.type = "search" then
        openKeyboard()
    else if e.type = "guide" then
        openGuideGrid()
    else
        g = activeGrid()
        if g.content <> invalid and g.content.getChildCount() > 0 then g.setFocus(true)
    end if
end sub

' 📘 showEntry(i): mostra o que a linha i do menu abre. Canais, favoritos, guia e busca usam a grade de logos;
'    filmes, séries e Descobrir usam a grade de pôsteres.
sub showEntry(i as Integer)
    if m.root = invalid then return
    e = m.entries[i]
    if e = invalid then return
    if e.type = "sec" then
        sec = e.node
    else if e.type = "favs" then
        sec = buildFavs()
    else if e.type = "guide" then
        sec = buildGuide()
    else
        if m.searchSec = invalid then
            m.searchSec = CreateObject("roSGNode", "ContentNode")
            m.searchSec.title = "Buscar: aperte OK para digitar"
            m.searchSec.addFields({ kind: "search" })
        end if
        sec = m.searchSec
    end if
    m.current = sec
    m.secTitle.text = sec.title
    useLogos = (sec.kind = "live" or sec.kind = "favs" or sec.kind = "guide" or sec.kind = "search")
    if useLogos then updateNow(sec)
    m.chGrid.visible = useLogos
    m.vodGrid.visible = not useLogos
    m.baseSec = sec
    m.genre = "Todos"
    showChips(sec)
    if useLogos then
        m.chGrid.content = sec
    else
        m.vodGrid.content = sec
    end if
end sub

' ---------- Gêneros (Filmes, Séries, Desenhos) ----------

' 📘 showChips(seção): mostra os botões de gênero da seção (se ela tiver) e desce a grade de pôsteres
sub showChips(sec as Object)
    data = sec.chips
    if type(data) <> "roArray" or data.Count() < 2 then
        m.chips.visible = false
        m.vodGrid.translation = [560, 150]
        m.chGrid.translation = [560, 150]
        m.chGrid.numRows = 5
        return
    end if
    m.chipData = data
    cc = CreateObject("roSGNode", "ContentNode")
    for each d in data
        n = cc.createChild("ContentNode")
        n.title = d[0] + "  " + d[1].ToStr()
        n.addFields({ on: (d[0] = m.genre) })
    end for
    m.chips.content = cc
    m.chips.visible = true
    m.vodGrid.translation = [560, 272]
    m.chGrid.translation = [560, 272]
    m.chGrid.numRows = 4
end sub

' 📘 onChip(): filtra a seção pelo gênero escolhido (ou volta a mostrar todos) e leva o foco aos pôsteres
sub onChip()
    d = m.chipData[m.chips.itemSelected]
    if d = invalid then return
    m.genre = d[0]
    if m.genre = "Todos" then
        list = m.baseSec
    else
        list = CreateObject("roSGNode", "ContentNode")
        list.title = m.baseSec.title
        list.addFields({ kind: m.baseSec.kind })
        tag = "|" + m.genre + "|"
        for i = 0 to m.baseSec.getChildCount() - 1
            it = m.baseSec.getChild(i)
            if it.gtags <> invalid and it.gtags.Instr(tag) >= 0 then list.appendChild(it.clone(true))
        end for
    end if
    m.secTitle.text = m.baseSec.title + "  ·  " + m.genre
    keep = m.chips.itemFocused
    showChips(m.baseSec)
    m.chips.jumpToItem = keep
    m.current = list
    g = activeGrid()
    if g.isSameNode(m.chGrid) then updateNow(list)
    g.content = list
    if list.getChildCount() > 0 then g.setFocus(true)
end sub

function activeGrid() as Object
    if m.chGrid.visible then return m.chGrid
    return m.vodGrid
end function

' ---------- Guia de TV ----------

' 📘 programmes(canal): lista [[início, fim, título], ...] do guide.json para o canal (ou [] se não tiver guia)
function programmes(c as Object) as Object
    if c = invalid or c.epg = invalid or c.epg = "" then return []
    p = m.guide[c.epg]
    if type(p) <> "roArray" then return []
    return p
end function

function nowSecs() as Integer
    d = CreateObject("roDateTime")
    return d.AsSeconds()
end function

function hhmm(secs as Integer) as String
    d = CreateObject("roDateTime")
    d.FromSeconds(secs)
    d.ToLocalTime()
    h = d.GetHours().ToStr()
    mi = d.GetMinutes().ToStr()
    if h.Len() < 2 then h = "0" + h
    if mi.Len() < 2 then mi = "0" + mi
    return h + ":" + mi
end function

' 📘 updateNow(seção): escreve "Agora: programa" em cada canal da seção que tem guia
sub updateNow(sec as Object)
    t = nowSecs()
    for i = 0 to sec.getChildCount() - 1
        c = sec.getChild(i)
        if c.kind = "live" and c.epg <> invalid then
            txt = ""
            nxt = ""
            for each p in programmes(c)
                if p[0] <= t and p[1] > t then
                    txt = "Agora: " + p[2]
                else if p[0] > t and nxt = "" then
                    nxt = p[2]
                end if
            end for
            if sec.kind = "guide" and nxt <> "" then txt = txt + "  ·  Depois: " + nxt
            c.nowText = txt
        end if
    end for
end sub

sub onGuideTick()
    if m.current <> invalid and m.chGrid.visible and not m.video.visible then
        updateNow(m.current)
        keep = m.chGrid.itemFocused
        m.chGrid.content = m.current
        m.chGrid.jumpToItem = keep
    end if
end sub

' 📘 buildGuide(): todos os canais ao vivo que têm programação, com Agora e Depois
function buildGuide() as Object
    sec = CreateObject("roSGNode", "ContentNode")
    sec.title = "Guia de TV"
    sec.addFields({ kind: "guide" })
    for i = 0 to m.root.getChildCount() - 1
        s = m.root.getChild(i)
        if s.kind = "live" then
            for j = 0 to s.getChildCount() - 1
                c = s.getChild(j)
                if programmes(c).Count() > 0 then sec.appendChild(c.clone(true))
            end for
        end if
    end for
    return sec
end function

' 📘 openSchedule(canal): painel com a programação das próximas horas; OK num programa abre o canal
sub openSchedule(c as Object)
    list = CreateObject("roSGNode", "ContentNode")
    t = nowSecs()
    for each p in programmes(c)
        if p[1] > t then
            it = list.createChild("ContentNode")
            mark = ""
            if p[0] <= t then mark = "AGORA  "
            it.title = hhmm(p[0]) + "   " + mark + p[2]
        end if
    end for
    m.schedChannel = c
    m.panelMode = "sched"
    m.epsTitle.text = c.title + "  ·  programação (OK assiste o canal)"
    m.eps.content = list
    m.epsPanel.visible = true
    m.eps.setFocus(true)
end sub

' ---------- Busca ----------

sub openKeyboard()
    kb = CreateObject("roSGNode", "StandardKeyboardDialog")
    kb.title = "Buscar canal, filme ou série"
    kb.buttons = ["Buscar", "Cancelar"]
    kb.text = m.lastQuery
    kb.observeField("buttonSelected", "onKeyboardButton")
    kb.observeField("wasClosed", "onKeyboardClosed")
    m.kb = kb
    m.top.dialog = kb
end sub

sub onKeyboardButton()
    q = m.kb.text
    pressed = m.kb.buttonSelected
    m.kb.close = true
    if pressed = 0 and q.Trim() <> "" then runSearch(q.Trim())
end sub

sub onKeyboardClosed()
    m.menu.setFocus(true)
end sub

' 📘 runSearch(texto): procura em todos os canais, filmes, séries e no Descobrir (até 200 resultados)
sub runSearch(q as String)
    m.lastQuery = q
    lq = LCase(q)
    sec = CreateObject("roSGNode", "ContentNode")
    sec.addFields({ kind: "search" })
    seen = {}
    sources = []
    for i = 0 to m.root.getChildCount() - 1
        sources.Push(m.root.getChild(i))
    end for
    if m.disc <> invalid then
        for i = 0 to m.disc.getChildCount() - 1
            sources.Push(m.disc.getChild(i))
        end for
    end if
    for each s in sources
        for j = 0 to s.getChildCount() - 1
            it = s.getChild(j)
            if sec.getChildCount() < 200 and LCase(it.title).Instr(lq) >= 0 and not seen.DoesExist(it.key) then
                seen[it.key] = true
                sec.appendChild(it.clone(true))
            end if
        end for
    end for
    sec.title = "Busca: " + q + "  ·  " + sec.getChildCount().ToStr() + " resultados"
    m.searchSec = sec
    showEntry(m.menu.itemFocused)
    if sec.getChildCount() > 0 then m.chGrid.setFocus(true)
end sub

' ---------- Abrir itens ----------

sub onGridSelect()
    g = activeGrid()
    item = g.content.getChild(g.itemSelected)
    if item = invalid then return
    if item.kind = "series" then
        m.panelMode = "eps"
        m.epsTitle.text = item.title + "  ·  " + item.getChildCount().ToStr() + " episódios"
        m.eps.content = item
        m.epsPanel.visible = true
        m.eps.setFocus(true)
    else if item.kind = "disc" then
        openInfo(item)
    else if g.content.kind = "guide" then
        openGuideGrid()
    else
        play(item, g.content, g.itemSelected)
    end if
end sub

sub onEpSelect()
    if m.panelMode = "sched" then
        play(m.schedChannel, invalid, 0)
        return
    end if
    item = m.eps.content.getChild(m.eps.itemSelected)
    if item <> invalid then play(item, m.eps.content, m.eps.itemSelected)
end sub

' 📘 openInfo(item do Descobrir): pôster, nota, sinopse e onde assistir. Se já existe grátis no Greedy, OK assiste.
sub openInfo(item as Object)
    m.infoItem = item
    m.top.findNode("infoPoster").uri = item.HDPosterUrl
    m.top.findNode("infoTitle").text = item.title
    m.top.findNode("infoMeta").text = item.description
    m.top.findNode("infoOverview").text = item.overview
    if item.prov <> invalid and item.prov <> "" then
        m.top.findNode("infoProv").text = "Onde assistir: " + item.prov
    else
        m.top.findNode("infoProv").text = "Sem informação de onde assistir nesta região."
    end if
    if item.playurl <> invalid and item.playurl <> "" then
        m.top.findNode("infoHint").text = "OK assiste grátis no Greedy  ·  Voltar fecha"
    else if item.greedy = true then
        m.top.findNode("infoHint").text = "Grátis no Greedy: procure na seção Séries  ·  Voltar fecha"
    else
        m.top.findNode("infoHint").text = "Voltar fecha"
    end if
    ' 📘 trailer: o Roku não abre YouTube dentro de outro canal; mostra um QR code para ver no celular
    tr = m.top.findNode("infoTrailer")
    if item.yt <> invalid and item.yt <> "" then
        esc = CreateObject("roUrlTransfer")
        link = "https://www.youtube.com/watch?v=" + item.yt
        m.top.findNode("infoQR").uri = "https://api.qrserver.com/v1/create-qr-code/?size=280x280&margin=8&data=" + esc.Escape(link)
        tr.visible = true
    else
        tr.visible = false
    end if
    m.infoPanel.visible = true
    m.top.setFocus(true)
end sub

sub play(item as Object, list as Dynamic, idx as Integer)
    m.playing = item
    m.playList = list
    m.playIdx = idx
    m.video.content = item
    m.video.visible = true
    m.video.control = "play"
    m.video.setFocus(true)
    showToast(item.title)
end sub

sub closeVideo()
    m.video.control = "stop"
    m.video.visible = false
    if m.guideView.visible then
        m.tg.setFocus(true)
    else if m.infoPanel.visible then
        m.top.setFocus(true)
    else if m.epsPanel.visible then
        m.eps.setFocus(true)
    else
        activeGrid().setFocus(true)
    end if
end sub

' 📘 zap(d): canal seguinte (+1) ou anterior (-1) da mesma lista, pulando o que não é ao vivo.
sub zap(d as Integer)
    if m.playList = invalid then return
    n = m.playList.getChildCount()
    i = m.playIdx
    for k = 1 to n
        i = (i + d + n) mod n
        it = m.playList.getChild(i)
        if it <> invalid and it.kind = "live" then
            m.video.control = "stop"
            play(it, m.playList, i)
            return
        end if
    end for
end sub

sub onVideoState()
    st = m.video.state
    if st = "error" then
        msg = m.video.errorMsg
        if msg = invalid or msg = "" then msg = "canal fora do ar ou bloqueado no país"
        closeVideo()
        showToast("Não foi possível reproduzir: " + msg)
    else if st = "finished" then
        if m.playing <> invalid and m.playing.kind = "ep" and m.playList <> invalid and m.playIdx + 1 < m.playList.getChildCount() then
            play(m.playList.getChild(m.playIdx + 1), m.playList, m.playIdx + 1)
        else
            closeVideo()
        end if
    end if
end sub

function onKeyEvent(key as String, press as Boolean) as Boolean
    if not press then return false
    if m.guideView.visible and not m.video.visible then
        if key = "back" then
            m.guideView.visible = false
            m.menu.setFocus(true)
            return true
        end if
        return false
    end if
    if m.video.visible then
        if key = "back" then
            closeVideo()
            return true
        end if
        if m.playing <> invalid and m.playing.kind = "live" then
            if key = "up" then
                zap(-1)
                return true
            else if key = "down" then
                zap(1)
                return true
            end if
        end if
        return false
    end if
    if m.infoPanel.visible then
        if key = "back" or key = "left" then
            m.infoPanel.visible = false
            activeGrid().setFocus(true)
            return true
        end if
        if key = "OK" and m.infoItem.playurl <> invalid and m.infoItem.playurl <> "" then
            v = CreateObject("roSGNode", "ContentNode")
            v.title = m.infoItem.title
            v.url = m.infoItem.playurl
            u = LCase(v.url)
            if u.Instr("m3u8") >= 0 then v.streamFormat = "hls" else v.streamFormat = "mp4"
            v.addFields({ kind: "vod", key: m.infoItem.key })
            play(v, invalid, 0)
            return true
        end if
        if key = "options" then
            toggleFav(m.infoItem)
            return true
        end if
        return true
    end if
    if m.epsPanel.visible then
        if key = "back" or key = "left" then
            m.epsPanel.visible = false
            activeGrid().setFocus(true)
            return true
        end if
        if key = "options" then
            if m.panelMode = "sched" then toggleFav(m.schedChannel) else toggleFav(m.eps.content)
            return true
        end if
        return false
    end if
    if m.menu.hasFocus() then
        if key = "right" and m.root <> invalid then
            g = activeGrid()
            if g.content <> invalid and g.content.getChildCount() > 0 then g.setFocus(true)
            return true
        end if
        return false
    end if
    if key = "up" and (m.vodGrid.hasFocus() or m.chGrid.hasFocus()) and m.chips.visible then
        m.chips.setFocus(true)
        return true
    end if
    if key = "down" and m.chips.hasFocus() then
        g = activeGrid()
        if g.content <> invalid and g.content.getChildCount() > 0 then g.setFocus(true)
        return true
    end if
    if key = "left" or key = "back" then
        m.menu.setFocus(true)
        return true
    end if
    if key = "options" and m.chips.hasFocus() then return true
    if key = "options" then
        g = activeGrid()
        it = g.content.getChild(g.itemFocused)
        if it <> invalid then toggleFav(it)
        return true
    end if
    return false
end function

' ---------- Favoritos ----------

' 📘 guardados no próprio Roku (registro "greedy"), pela chave do item (link, "serie:Nome" ou "tmdb:...")
function loadFavs() as Object
    reg = CreateObject("roRegistrySection", "greedy")
    if reg.Exists("favs") then
        v = ParseJson(reg.Read("favs"))
        if type(v) = "roAssociativeArray" then return v
    end if
    return {}
end function

sub toggleFav(item as Object)
    if item = invalid then return
    k = item.key
    if k = invalid or k = "" then return
    if m.favs.DoesExist(k) then
        m.favs.Delete(k)
        showToast("Removido dos favoritos: " + item.title)
    else
        m.favs[k] = true
        showToast("Favorito: " + item.title)
    end if
    reg = CreateObject("roRegistrySection", "greedy")
    reg.Write("favs", FormatJson(m.favs))
    reg.Flush()
    keep = m.menu.itemFocused
    buildMenu()
    m.menu.jumpToItem = keep
end sub

function buildFavs() as Object
    sec = CreateObject("roSGNode", "ContentNode")
    sec.title = "Favoritos"
    sec.addFields({ kind: "favs" })
    groups = [m.root]
    if m.disc <> invalid then groups.Push(m.disc)
    for each grp in groups
        for i = 0 to grp.getChildCount() - 1
            s = grp.getChild(i)
            for j = 0 to s.getChildCount() - 1
                it = s.getChild(j)
                if it.key <> invalid and m.favs.DoesExist(it.key) then sec.appendChild(it.clone(true))
            end for
        end for
    end for
    return sec
end function

sub showToast(t as String)
    m.toastText.text = t
    m.toast.visible = true
    m.toastTimer.control = "stop"
    m.toastTimer.control = "start"
end sub

sub hideToast()
    m.toast.visible = false
end sub

' ---------- Guia de TV em grade ----------

' 📘 openGuideGrid(): monta a grade (TimeGrid do Roku) com os canais que têm programação.
'    Começa na meia hora atual e mostra 2 h 30 na tela; ◀ ▶ andam no tempo.
sub openGuideGrid()
    if m.root = invalid then return
    now = nowSecs()
    start = now - (now mod 1800)
    root = CreateObject("roSGNode", "ContentNode")
    m.tgChannels = []
    for i = 0 to m.root.getChildCount() - 1
        s = m.root.getChild(i)
        if s.kind = "live" then
            for j = 0 to s.getChildCount() - 1
                c = s.getChild(j)
                progs = programmes(c)
                if progs.Count() > 0 and m.tgChannels.Count() < 300 then
                    row = root.createChild("ContentNode")
                    row.title = c.title
                    row.HDPosterUrl = c.HDPosterUrl
                    for each p in progs
                        if p[1] > start then
                            pn = row.createChild("ContentNode")
                            pn.title = p[2]
                            pn.PlayStart = p[0]
                            pn.PlayDuration = p[1] - p[0]
                        end if
                    end for
                    m.tgChannels.Push(c)
                end if
            end for
        end if
    end for
    if m.tgChannels.Count() = 0 then
        showToast("Guia ainda não disponível. Rode a rotina diária no GitHub.")
        return
    end if
    m.tg.contentStartTime = start
    m.tg.content = root
    m.top.findNode("gClock").text = "Agora: " + hhmm(now) + "  ·  " + m.tgChannels.Count().ToStr() + " canais com programação"
    m.guideView.visible = true
    m.tg.setFocus(true)
    onTgFocus()
end sub

function tgProgram() as Object
    ci = m.tg.channelFocused
    pi = m.tg.programFocused
    if ci = invalid or ci < 0 or m.tg.content = invalid then return invalid
    row = m.tg.content.getChild(ci)
    if row = invalid or pi = invalid or pi < 0 then return invalid
    return row.getChild(pi)
end function

sub onTgFocus()
    ci = m.tg.channelFocused
    p = tgProgram()
    if p = invalid or ci = invalid or ci < 0 then return
    c = m.tgChannels[ci]
    st = p.PlayStart
    en = p.PlayStart + p.PlayDuration
    m.top.findNode("gDetTitle").text = p.title
    live = ""
    if st <= nowSecs() and en > nowSecs() then live = "  ·  AGORA"
    m.top.findNode("gDetMeta").text = c.title + "  ·  " + hhmm(st) + "–" + hhmm(en) + "  ·  " + (p.PlayDuration \ 60).ToStr() + " min" + live
end sub

sub onTgSelect()
    ci = m.tg.channelFocused
    if ci = invalid or ci < 0 then return
    c = m.tgChannels[ci]
    p = tgProgram()
    if p <> invalid and p.PlayStart > nowSecs() then
        showToast(p.title + " começa às " + hhmm(p.PlayStart) + ". Abrindo o canal agora.")
    end if
    play(c, invalid, 0)
end sub
