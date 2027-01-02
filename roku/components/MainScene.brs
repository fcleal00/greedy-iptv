' 📘 MainScene.brs: comportamento da tela do canal Roku.
'    Menu (esquerda): seções de canais e filmes, Favoritos, Guia de TV, Descobrir filmes, Descobrir séries e Buscar.
'    Controle: ▲▼◀▶ navegam · OK abre · * (Options) favorita · Voltar fecha o player/painel ou sai.
'    No player de um canal ao vivo, ▲/▼ trocam para o canal anterior/seguinte da mesma lista.

sub init()
    m.menu = m.top.findNode("menu")
    m.top.findNode("empty").text = "Carregando as listas do GitHub..."     ' v2.6: tela não fica vazia na abertura
    m.chGrid = m.top.findNode("chGrid")
    m.vodGrid = m.top.findNode("vodGrid")
    m.chips = m.top.findNode("chips")
    m.chips.observeField("rowItemSelected", "onChip")
    m.chips.observeField("rowItemFocused", "onChipFocus")
    m.chipTimer = CreateObject("roSGNode", "Timer")
    m.chipTimer.duration = 0.3
    m.chipTimer.observeField("fire", "onChipTimer")
    m.top.appendChild(m.chipTimer)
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
    m.home = m.top.findNode("home")
    m.home.observeField("rowItemSelected", "onHomeSelect")
    m.cw = loadCw()
    m.pendingSeek = 0
    m.video.observeField("state", "onVideoState")

    m.root = invalid
    m.guide = {}
    m.disc = invalid
    m.entries = []
    m.lastQuery = ""
    m.searchRoot = invalid
    m.searchCount = 0
    m.homeMode = ""
    m.lastQuery = ""
    m.reNonAscii = CreateObject("roRegex", "[^\x00-\x7F]", "")
    m.accents = [["á","a"],["à","a"],["â","a"],["ã","a"],["ä","a"],["é","e"],["è","e"],["ê","e"],["ë","e"],["í","i"],["ì","i"],["î","i"],["ï","i"],["ó","o"],["ò","o"],["ô","o"],["õ","o"],["ö","o"],["ú","u"],["ù","u"],["û","u"],["ü","u"],["ç","c"],["ñ","n"],["Á","a"],["À","a"],["Â","a"],["Ã","a"],["É","e"],["Ê","e"],["Í","i"],["Ó","o"],["Ô","o"],["Õ","o"],["Ú","u"],["Ü","u"],["Ç","c"],["Ñ","n"]]
    m.panelMode = ""
    m.favs = loadFavs()
    m.status.text = "Carregando listas do GitHub..."

    ' v2.4: carga em etapas — o menu aparece com as seções "carregando" e cada uma entra quando fica pronta
    m.root = CreateObject("roSGNode", "ContentNode")
    m.plan = []
    m.loadedCount = 0
    m.menuQuiet = false
    m.shownEntry = invalid
    m.guide = {}
    m.task = CreateObject("roSGNode", "LoaderTask")
    m.task.observeField("plan", "onPlan")
    m.task.observeField("section", "onSection")
    m.task.observeField("done", "onDone")
    m.task.control = "RUN"
    m.menu.setFocus(true)
    m.top.observeField("focusedChild", "onFocusChange")
    tickClock()
end sub

sub onFocusChange()
    setHint()
end sub

sub tickClock()
    m.top.findNode("clock").text = hhmm(nowSecs())
end sub

' 📘 v2.4 · onPlan(): a tarefa avisou quais seções vêm (e em que posição do menu). Mostra o menu já completo,
'    com "···" nas que ainda estão carregando.
sub onPlan()
    m.plan = m.task.plan
    m.guide = m.task.guide
    if m.guide = invalid then m.guide = {}
    m.disc = m.task.discover
    buildMenu()
end sub

' 📘 onSection(): uma seção ficou pronta. Entra no lugar certo, marca favoritos, atualiza menu e Início.
sub onSection()
    sec = m.task.section
    if sec = invalid then return
    m.loadedCount = m.loadedCount + 1
    if sec.getChildCount() > 0 then
        at = m.root.getChildCount()
        for i = 0 to m.root.getChildCount() - 1
            if m.root.getChild(i).pos > sec.pos then
                at = i
                exit for
            end if
        end for
        m.root.insertChild(sec, at)
        for each k in m.favs
            if favIn(sec, k) then markFav(k, true)
        end for
    end if
    m.status.text = m.task.stamp
    if m.loadedCount < m.plan.Count() then m.status.text = m.status.text + "   ·   carregando " + (m.plan.Count() - m.loadedCount).ToStr() + " seções..."
    shown = m.shownEntry
    buildMenu()
    if m.loadedCount = 1 then
        showEntry(0)
        m.guideTimer.control = "start"
    else if shown <> invalid then
        e = m.entries[shown]
        if e <> invalid and e.type = "sec" and e.node <> invalid and e.node.isSameNode(sec) and m.panelMode = "" and not m.infoPanel.visible then
            showEntry(shown)                        ' estava esperando esta seção na tela: mostra agora
        else if m.home.visible and not m.infoPanel.visible and not m.video.visible then
            refreshHome()                           ' trilhos novos no Início
        end if
    end if
end sub

function favIn(sec as Object, k as String) as Boolean
    for i = 0 to sec.getChildCount() - 1
        if sec.getChild(i).key = k then return true
    end for
    return false
end function

sub onDone()
    if m.root.getChildCount() = 0 then
        m.secTitle.text = "Não consegui baixar as listas. Confira a internet e abra de novo."
        m.home.visible = false
    end if
    m.status.text = m.task.stamp
end sub

' 📘 buildMenu(): monta o menu e guarda em m.entries o que cada linha abre
sub buildMenu()
    mc = CreateObject("roSGNode", "ContentNode")
    m.entries = []
    addEntry(mc, "Início", { type: "home" })
    ' v2.6: Buscar sobe para o topo do menu, como a barra de busca do app web
    if m.searchRoot <> invalid then
        addEntry(mc, "Buscar   " + m.searchCount.ToStr(), { type: "search" })
    else
        addEntry(mc, "Buscar", { type: "search" })
    end if
    ' seções na ordem do menu (pos); as que ainda não chegaram aparecem com "···"
    ordered = []
    for each p in m.plan
        ordered.Push(p)
    end for
    ordered.SortBy("pos")
    for each p in ordered
        node = invalid
        for i = 0 to m.root.getChildCount() - 1
            if m.root.getChild(i).title = p.t then node = m.root.getChild(i)
        end for
        if node <> invalid then
            addEntry(mc, node.title + "   " + node.getChildCount().ToStr(), { type: "sec", node: node })
        else if m.loadedCount < m.plan.Count() then
            addEntry(mc, p.t + "   ···", { type: "pending", t: p.t })
        end if
    end for
    addEntry(mc, "Favoritos   " + m.favs.Count().ToStr(), { type: "favs" })
    if m.guide.Count() > 0 then addEntry(mc, "Guia de TV", { type: "guide" })
    if m.disc <> invalid then
        for i = 0 to m.disc.getChildCount() - 1
            addEntry(mc, m.disc.getChild(i).title, { type: "sec", node: m.disc.getChild(i) })
        end for
    end if
    ' v2.4.1: troca sempre o conteúdo inteiro (trocar só o texto das linhas não redesenhava o menu: ficava "···").
    '         O foco volta para a mesma linha e m.menuQuiet impede que isso abra outra tela.
    keep = m.menu.itemFocused
    m.menuQuiet = true
    m.menu.content = mc
    if keep <> invalid and keep > 0 and keep < mc.getChildCount() then m.menu.jumpToItem = keep
    m.menuQuiet = false
end sub

sub addEntry(mc as Object, title as String, e as Object)
    c = mc.createChild("ContentNode")
    c.title = title
    m.entries.Push(e)
end sub

sub onMenuFocus()
    if m.menuQuiet = true then return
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
    m.shownEntry = i
    if e.type = "home" then
        showHome()
        return
    end if
    if e.type = "search" then
        showSearch()
        return
    end if
    if e.type = "favs" then
        showFavs()
        return
    end if
    m.homeMode = ""
    m.home.visible = false
    if e.type = "pending" then                     ' v2.4: seção ainda carregando
        m.chGrid.visible = false
        m.vodGrid.visible = false
        m.chips.visible = false
        m.secTitle.text = e.t
        m.top.findNode("empty").text = "Carregando " + e.t + "..."
        return
    end if
    if e.type = "sec" then
        sec = e.node
    else if e.type = "favs" then
        sec = buildFavs()
    else if e.type = "guide" then
        sec = buildGuide()
    else
        return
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
    ' 📘 seção vazia: explica o que fazer em vez de mostrar um espaço em branco
    em = m.top.findNode("empty")
    em.text = ""
    if sec.getChildCount() = 0 then
        if sec.kind = "favs" then
            em.text = "Nenhum favorito ainda. Aperte * em qualquer canal, filme ou série para guardar aqui."
        else if sec.kind = "search" then
            em.text = "Aperte OK em Buscar para digitar o nome de um canal, filme ou série."
        else
            em.text = "Nada aqui por enquanto."
        end if
    end if
end sub

' ---------- Gêneros (Filmes, Séries, Desenhos) ----------

' 📘 showChips(seção): mostra os botões de gênero da seção (se ela tiver) e desce a grade de pôsteres
sub showChips(sec as Object)
    data = sec.chips
    if type(data) <> "roArray" or data.Count() < 2 then
        m.chips.visible = false
        return
    end if
    m.chipData = data
    ' RowList: raiz → uma linha → um item por categoria
    cc = CreateObject("roSGNode", "ContentNode")
    row = cc.createChild("ContentNode")
    for each d in data
        n = row.createChild("ContentNode")
        n.title = d[0] + "  " + d[1].ToStr()
        n.addFields({ on: (d[0] = m.genre) })
    end for
    m.chips.content = cc
    m.chips.visible = true
end sub

' 📘 onChip(): filtra a seção pelo gênero escolhido (ou volta a mostrar todos) e leva o foco aos pôsteres
' 📘 ao passar pelas categorias (◀ ▶) a lista já muda; OK leva o foco para a lista.
'    Um temporizador curto (0,3 s) evita refazer a lista a cada passo quando você passa rápido.
sub onChipFocus()
    f = m.chips.rowItemFocused
    if type(f) <> "roArray" or f.Count() < 2 or not m.chips.hasFocus() then return
    m.pendingChip = f[1]
    m.chipTimer.control = "stop"
    m.chipTimer.control = "start"
end sub

sub onChipTimer()
    if m.pendingChip <> invalid then applyChip(m.pendingChip, false)
end sub

sub onChip()
    sel = m.chips.rowItemSelected
    if type(sel) <> "roArray" or sel.Count() < 2 then return
    m.chipTimer.control = "stop"
    applyChip(sel[1], true)
end sub

sub applyChip(idx as Integer, moveFocus as Boolean)
    d = m.chipData[idx]
    if d = invalid then return
    g = activeGrid()
    if d[0] = m.genre and not moveFocus then return
    if d[0] <> m.genre then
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
        ' marca a categoria escolhida sem recriar a linha (o foco continua onde está)
        row = m.chips.content.getChild(0)
        for i = 0 to row.getChildCount() - 1
            row.getChild(i).on = (m.chipData[i][0] = m.genre)
        end for
        m.current = list
        if g.isSameNode(m.chGrid) then updateNow(list)
        g.content = list
    end if
    if moveFocus and g.content <> invalid and g.content.getChildCount() > 0 then g.setFocus(true)
end sub

function activeGrid() as Object
    if m.home.visible then return m.home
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
    tickClock()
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
    m.epsTitle.text = c.title
    m.top.findNode("epsMeta").text = "Programação das próximas horas   ·   OK assiste o canal"
    m.top.findNode("epsPoster").uri = ""
    m.eps.content = list
    m.epsFromInfo = false
    m.epsPanel.visible = true
    m.eps.setFocus(true)
end sub

' ---------- Busca ----------

sub openKeyboard()
    kb = CreateObject("roSGNode", "StandardKeyboardDialog")
    kb.title = "Buscar canal, filme ou série"
    kb.buttons = ["Buscar", "Cancelar"]
    ' 📘 cores do teclado no tema do Greedy (fundo escuro, foco vermelho)
    pal = CreateObject("roSGNode", "RSGPalette")
    pal.colors = { DialogBackgroundColor: "0x1A0A0EFF", DialogItemColor: "0xFFFFFFCC", DialogTextColor: "0xFFFFFFFF",
        DialogFocusColor: "0xE50914FF", DialogFocusItemColor: "0xFFFFFFFF", DialogSecondaryTextColor: "0xFFFFFF99",
        DialogSecondaryItemColor: "0xFFFFFF66", DialogInputFieldColor: "0x2A1216FF", DialogKeyboardColor: "0x2A1216FF",
        DialogFootprintColor: "0x3A1A1EFF" }
    kb.palette = pal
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
    m.afterKb = "menu"
    if pressed = 0 and q.Trim() <> "" then runSearch(q.Trim())
    if m.searchCount > 0 and m.home.visible then m.afterKb = "home"
end sub

sub onKeyboardClosed()
    if m.afterKb = "home" and m.home.visible then m.home.setFocus(true) else m.menu.setFocus(true)
    setHint()
end sub

' 📘 v2.6 · fold(texto): minúsculas e sem acento, para "acao" achar "Ação" e "sao paulo" achar "São Paulo"
function fold(t as Dynamic) as String
    if t = invalid then return ""
    s = LCase(t)
    if not m.reNonAscii.IsMatch(s) then return s
    for each pair in m.accents
        s = s.Replace(pair[0], pair[1])
    end for
    return s
end function

' 📘 v2.6 · runSearch(texto): procura em canais, filmes, séries (pelo nome da série), desenhos, clipes e Descobrir,
'    sem diferenciar acentos. Mostra um trilho por tipo, como na busca do app web (até 40 por trilho).
'    Nada é baixado: usa o que já está carregado no Roku.
sub runSearch(q as String)
    m.lastQuery = q
    lq = fold(q.Trim())
    root = CreateObject("roSGNode", "ContentNode")
    sizes = [] : heights = []
    total = 0
    groups = []                     ' [título do trilho, [seções]]
    liveSecs = []
    for i = 0 to m.root.getChildCount() - 1
        sc = m.root.getChild(i)
        if sc.kind = "live" then liveSecs.Push(sc) else groups.Push([sc.title, [sc]])
    end for
    groups.Unshift(["Canais", liveSecs])
    if m.disc <> invalid then
        ds = []
        for i = 0 to m.disc.getChildCount() - 1
            ds.Push(m.disc.getChild(i))
        end for
        groups.Push(["Em alta (Descobrir)", ds])
    end if
    for each g in groups
        row = invalid
        seen = {}
        wide = (g[0] = "Canais")
        for each sc in g[1]
            for j = 0 to sc.getChildCount() - 1
                it = sc.getChild(j)
                if fold(it.title).Instr(lq) >= 0 and not seen.DoesExist(it.key) then
                    if row = invalid then row = root.createChild("ContentNode")
                    seen[it.key] = true
                    if row.getChildCount() < 40 then row.appendChild(it.clone(true))
                end if
            end for
        end for
        if row <> invalid then
            n = seen.Count()
            total = total + n
            row.title = g[0] + "  ·  " + n.ToStr()
            if n > 40 then row.title = row.title + "  (mostrando 40)"
            if wide then
                sizes.Push([320, 180]) : heights.Push(290)
            else
                sizes.Push([200, 300]) : heights.Push(400)
            end if
        end if
    end for
    m.searchRoot = root
    m.searchSizes = sizes
    m.searchHeights = heights
    m.searchCount = total
    buildMenu()
    showSearch()
    if total > 0 then m.home.setFocus(true) else m.menu.setFocus(true)
    setHint()
end sub

'' 📘 v2.6 · showFavs(): favoritos em trilhos, como no app web: Canais · Séries · Filmes e desenhos
sub showFavs()
    m.chGrid.visible = false
    m.vodGrid.visible = false
    m.chips.visible = false
    m.current = invalid
    m.baseSec = invalid
    m.secTitle.text = "Favoritos"
    fv = buildFavs()
    em = m.top.findNode("empty")
    if fv.getChildCount() = 0 then
        m.home.visible = false
        m.homeMode = "favs"
        em.text = "Nenhum favorito ainda. Aperte ⏯ (ou *) em qualquer canal, filme ou série para guardar aqui."
        return
    end if
    em.text = ""
    root = CreateObject("roSGNode", "ContentNode")
    sizes = [] : heights = []
    for each g in [["Canais", "live"], ["Séries", "series"], ["Filmes e desenhos", "other"]]
        row = invalid
        for i = 0 to fv.getChildCount() - 1
            it = fv.getChild(i)
            k = it.kind
            if k <> "live" and k <> "series" then k = "other"
            if k = g[1] then
                if row = invalid then row = root.createChild("ContentNode")
                row.appendChild(it.clone(true))
            end if
        end for
        if row <> invalid then
            row.title = g[0] + "  ·  " + row.getChildCount().ToStr()
            if g[1] = "live" then
                sizes.Push([320, 180]) : heights.Push(290)
            else
                sizes.Push([200, 300]) : heights.Push(400)
            end if
        end if
    end for
    m.homeMode = "favs"
    m.home.rowItemSize = sizes
    m.home.rowHeights = heights
    m.home.content = root
    m.home.visible = true
end sub

' 📘 v2.6 · showSearch(): mostra os trilhos da última busca (ou como buscar, se ainda não buscou)
sub showSearch()
    m.chGrid.visible = false
    m.vodGrid.visible = false
    m.chips.visible = false
    m.current = invalid
    m.baseSec = invalid
    em = m.top.findNode("empty")
    if m.searchRoot = invalid then
        m.secTitle.text = "Buscar"
        m.home.visible = false
        em.text = "Aperte OK para digitar o nome de um canal, filme, série ou desenho. Acentos não fazem diferença."
        return
    end if
    m.secTitle.text = "Busca: " + m.lastQuery
    if m.searchCount = 0 then
        m.home.visible = false
        em.text = "Nada encontrado para " + Chr(34) + m.lastQuery + Chr(34) + ". Aperte OK para buscar outra coisa."
        return
    end if
    em.text = ""
    m.homeMode = "search"
    m.home.rowItemSize = m.searchSizes
    m.home.rowHeights = m.searchHeights
    m.home.content = m.searchRoot
    m.home.visible = true
end sub

' ---------- Abrir itens ----------

sub onGridSelect()
    g = activeGrid()
    item = g.content.getChild(g.itemSelected)
    if item = invalid then return
    isClip = (m.baseSec <> invalid and m.baseSec.title = "Clipes")
    if item.kind = "series" or item.kind = "disc" or (item.kind = "vod" and not isClip) then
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

' 📘 openInfo(item): página de detalhes em tela cheia para Descobrir, filmes, desenhos e séries.
'    Botões (nativos, ◀ ▶ e OK): ▶ Assistir / Episódios · Trailer (QR, só no Descobrir) · Favoritar
sub openInfo(item as Object)
    m.infoItem = item
    m.top.findNode("infoPoster").uri = item.HDPosterUrl
    k = item.key
    if k = invalid then k = ""
    if item.kind = "disc" then
        kind = "FILME"
        if k.Instr("tmdb:tv") = 0 then kind = "SÉRIE"
        kind = kind + "  ·  EM ALTA NA SEMANA"
    else if item.kind = "series" then
        kind = "SÉRIE  ·  " + item.getChildCount().ToStr() + " EPISÓDIOS  ·  GRÁTIS NO GREEDY"
    else
        kind = "FILME  ·  GRÁTIS NO GREEDY"
        if m.baseSec <> invalid and m.baseSec.title = "Desenhos" then kind = "DESENHO  ·  GRÁTIS NO GREEDY"
    end if
    m.top.findNode("infoKind").text = kind
    m.top.findNode("infoTitle").text = item.title
    meta = item.description
    if meta = invalid then meta = ""
    m.top.findNode("infoMeta").text = meta
    ov = item.overview
    if ov = invalid or ov = "" then
        if item.kind = "disc" then ov = "Sem sinopse em português." else ov = "Domínio público ou distribuição gratuita autorizada. Dados de título, ano, gênero e pôster: TMDB."
    end if
    m.top.findNode("infoOverview").text = ov
    prov = ""
    if item.kind = "disc" then
        if item.prov <> invalid and item.prov <> "" then prov = "Onde assistir: " + item.prov else prov = "Sem informação de onde assistir nesta região."
        if item.playurl <> invalid and item.playurl <> "" then prov = prov + "   ·   Grátis no Greedy"
    end if
    m.top.findNode("infoProv").text = prov
    m.acts = []
    labels = []
    if item.kind = "series" then
        m.acts.Push("eps")
        labels.Push("Episódios")
    else if item.kind <> "disc" or (item.playurl <> invalid and item.playurl <> "") then
        m.acts.Push("play")
        r = resumeFor(item.url)
        if r > 0 then labels.Push("Continuar de " + mmss(r)) else labels.Push("Assistir")
    end if
    if item.qr <> invalid and item.qr <> "" then
        m.acts.Push("trailer")
        labels.Push("Trailer")
    end if
    m.acts.Push("fav")
    labels.Push(favLabel(item))
    bg = m.top.findNode("btnGroup")
    bg.buttons = labels
    bg.unobserveField("buttonSelected")
    bg.buttonSelected = -1
    bg.observeField("buttonSelected", "onInfoButton")
    m.top.findNode("qrBox").visible = false
    paintFavBadge()
    m.infoPanel.visible = true
    bg.setFocus(true)
    bg.focusButton = 0
    setHint()
end sub

function favLabel(item as Object) as String
    if item.key <> invalid and m.favs.DoesExist(item.key) then return "Remover favorito"
    return "Favoritar"
end function

sub paintFavBadge()
    on = (m.infoItem <> invalid and m.infoItem.key <> invalid and m.favs.DoesExist(m.infoItem.key))
    m.top.findNode("infoFav").visible = on
    m.top.findNode("infoFavL").visible = on
end sub

sub onInfoButton()
    bg = m.top.findNode("btnGroup")
    i = bg.buttonSelected
    if i = invalid or i < 0 or i >= m.acts.Count() then return
    qr = m.top.findNode("qrBox")
    if qr.visible then
        qr.visible = false
        return
    end if
    act = m.acts[i]
    it = m.infoItem
    if act = "play" then
        if it.kind = "disc" then
            v = CreateObject("roSGNode", "ContentNode")
            v.title = it.title
            v.url = it.playurl
            if LCase(v.url).Instr("m3u8") >= 0 then v.streamFormat = "hls" else v.streamFormat = "mp4"
            v.addFields({ kind: "vod", key: it.key })
            play(v, invalid, 0)
        else
            play(it, invalid, 0)
        end if
    else if act = "eps" then
        openEpisodes(it)
    else if act = "trailer" then
        m.top.findNode("infoQR").uri = it.qr
        qr.visible = true
    else if act = "fav" then
        toggleFav(it)
        labels = bg.buttons
        labels[i] = favLabel(it)
        bg.buttons = labels
        bg.setFocus(true)
        bg.focusButton = i
        paintFavBadge()
    end if
end sub

sub openEpisodes(item as Object)
    reopen = (m.epsPanel.visible and m.epsShow <> invalid and m.epsShow.isSameNode(item))
    keepIdx = m.eps.itemFocused
    m.panelMode = "eps"
    m.epsShow = item
    m.epsTitle.text = item.title
    m.top.findNode("epsMeta").text = item.getChildCount().ToStr() + " episódios   ·   " + item.description
    m.top.findNode("epsPoster").uri = item.HDPosterUrl
    ' v2.6: episódio começado mostra "▶ parou em 12:34" e o cursor já abre nele (como "Continuar" no app web)
    lst = CreateObject("roSGNode", "ContentNode")
    startAt = 0
    for i = 0 to item.getChildCount() - 1
        ep = item.getChild(i).clone(true)
        r = resumeFor(ep.url)
        if r > 0 then
            ep.title = ep.title + "      ▶ parou em " + mmss(r)
            startAt = i
        end if
        lst.appendChild(ep)
    end for
    m.eps.content = lst
    if reopen and keepIdx <> invalid and keepIdx >= 0 then startAt = keepIdx   ' volta do vídeo: fica no episódio visto
    ' v2.5.4: a página de detalhes fica por cima na tela: escondia a lista de episódios ("a tela não atualiza").
    '         Agora ela sai de cena enquanto os episódios estão abertos e volta com Voltar/◀.
    if m.infoPanel.visible then m.epsFromInfo = true
    m.infoPanel.visible = false
    m.epsPanel.visible = true
    m.eps.jumpToItem = startAt
    m.eps.setFocus(true)
    setHint()
end sub

' 📘 setHint(): o rodapé diz o que as teclas fazem na tela atual
sub setHint()
    h = m.top.findNode("hint")
    if m.menu.hasFocus() then
        h.text = "▲ ▼ escolhe a seção   ·   ▶ entra   ·   Voltar sai"
    else if m.chips.hasFocus() then
        h.text = "◀ ▶ troca a categoria   ·   ▼ lista   ·   OK confirma"
    else if m.home.hasFocus() then
        h.text = "▲ ▼ trilhos   ·   ◀ ▶ itens   ·   OK abre   ·   ⏯ ou * favorita"
    else
        if m.chips.visible then
            h.text = "OK abre   ·   ◀ menu   ·   ▲ categorias   ·   ⏯ ou * favorita"
        else
            h.text = "OK abre   ·   ◀ menu   ·   ⏯ ou * favorita"
        end if
    end if
end sub

sub play(item as Object, list as Dynamic, idx as Integer)
    m.pendingSeek = 0
    if item.kind <> "live" then m.pendingSeek = resumeFor(item.url)
    m.playing = item
    m.playList = list
    m.playIdx = idx
    m.video.content = item
    m.video.visible = true
    m.video.control = "play"
    m.video.setFocus(true)
    m.toast.visible = false
end sub

sub closeVideo()
    rememberPosition(false)
    m.video.control = "stop"
    m.video.visible = false
    if m.guideView.visible then
        m.tg.setFocus(true)
    else if m.infoPanel.visible and not m.epsPanel.visible then
        m.top.findNode("btnGroup").setFocus(true)
    else if m.epsPanel.visible then
        if m.panelMode = "eps" and m.epsShow <> invalid then
            openEpisodes(m.epsShow)             ' v2.6: atualiza "parou em" e deixa o cursor no episódio visto
        else
            m.eps.setFocus(true)
        end if
    else
        if m.home.visible then refreshHome()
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
    else if st = "playing" and m.pendingSeek > 0 then
        m.video.seek = m.pendingSeek
        showToast("Continuando de " + mmss(m.pendingSeek))
        m.pendingSeek = 0
    else if st = "finished" then
        rememberPosition(true)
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
    if m.epsPanel.visible then
        if key = "back" or key = "left" then
            m.epsPanel.visible = false
            if m.epsFromInfo = true then
                m.epsFromInfo = false
                m.infoPanel.visible = true
                m.top.findNode("btnGroup").setFocus(true)
            else
                activeGrid().setFocus(true)
            end if
            setHint()
            return true
        end if
        if key = "options" then
            if m.panelMode = "sched" then toggleFav(m.schedChannel) else toggleFav(m.epsShow)
            return true
        end if
        return false
    end if
    if m.infoPanel.visible then
        qr = m.top.findNode("qrBox")
        if key = "back" then
            if qr.visible then
                qr.visible = false
            else
                m.infoPanel.visible = false
                if m.home.visible then refreshHome()
                activeGrid().setFocus(true)
                setHint()
            end if
            return true
        end if
        if key = "options" or key = "play" then
            toggleFav(m.infoItem)
            openInfo(m.infoItem)
            return true
        end if
        return false
    end if
    if m.menu.hasFocus() then
        ' v2.6: Voltar no menu vai primeiro para o Início; no Início, sai do canal
        if key = "back" and m.menu.itemFocused <> invalid and m.menu.itemFocused > 0 then
            m.menu.jumpToItem = 0
            return true
        end if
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
    if (key = "options" or key = "play") and m.chips.hasFocus() then return true
    if key = "options" or key = "play" then
        g = activeGrid()
        if g.isSameNode(m.home) then
            it = homeItem(m.home.rowItemFocused)
            if it <> invalid then
                toggleFav(it)
                refreshHome()
            end if
            return true
        end if
        it = g.content.getChild(g.itemFocused)
        if it <> invalid then toggleFav(it)
        return true
    end if
    return false
end function

' ---------- v2 · Início ----------

' 📘 showHome(): mostra os trilhos no lugar das grades
sub showHome()
    m.chGrid.visible = false
    m.vodGrid.visible = false
    m.chips.visible = false
    m.top.findNode("empty").text = ""
    m.secTitle.text = "Início"
    m.current = invalid
    m.baseSec = invalid
    m.homeMode = "home"
    m.home.content = buildHome()
    m.home.visible = true
end sub

' 📘 refreshHome(): refaz os trilhos (ex.: depois de assistir ou favoritar) sem perder o lugar
sub refreshHome()
    if m.homeMode = "search" then return          ' v2.6: os trilhos da busca não são refeitos
    if m.homeMode = "favs" then                    ' v2.6: favoritos refeitos (some o que deixou de ser favorito)
        keep = m.home.rowItemFocused
        showFavs()
        if m.home.visible and type(keep) = "roArray" and keep.Count() = 2 then
            r = keep[0] : rows = m.home.content.getChildCount()
            if r >= rows then r = rows - 1
            c = keep[1] : n = m.home.content.getChild(r).getChildCount()
            if c >= n then c = n - 1
            if r >= 0 and c >= 0 then m.home.jumpToRowItem = [r, c]
        else if not m.home.visible then
            m.menu.setFocus(true)
        end if
        return
    end if
    keep = m.home.rowItemFocused
    oldTitle = ""
    if type(keep) = "roArray" and keep.Count() = 2 and m.home.content <> invalid then
        orow = m.home.content.getChild(keep[0])
        if orow <> invalid then oldTitle = orow.title
    end if
    m.home.content = buildHome()
    if type(keep) = "roArray" and keep.Count() = 2 then
        rows = m.home.content.getChildCount()
        r = keep[0]
        ' o trilho pode ter mudado de posição (ex.: "Continuar assistindo" apareceu no topo): procura pelo nome
        for k = 0 to rows - 1
            if m.home.content.getChild(k).title = oldTitle then r = k
        end for
        if r >= rows then r = rows - 1
        if r >= 0 then
            n = m.home.content.getChild(r).getChildCount()
            c = keep[1]
            if c >= n then c = n - 1
            if c >= 0 then m.home.jumpToRowItem = [r, c]
        end if
    end if
end sub

function homeItem(rc as Dynamic) as Dynamic
    if type(rc) <> "roArray" or rc.Count() < 2 or m.home.content = invalid then return invalid
    row = m.home.content.getChild(rc[0])
    if row = invalid then return invalid
    return row.getChild(rc[1])
end function

' 📘 buildHome(): monta os trilhos com o que já foi carregado (nada novo é baixado):
'    Continuar assistindo · Seus favoritos · Ao vivo agora · Em alta (filmes e séries) · Filmes bem avaliados ·
'    Séries · Desenhos. Cada trilho tem até 20 cartões (cópias dos itens, para não tirá-los das seções).
function buildHome() as Object
    root = CreateObject("roSGNode", "ContentNode")
    sizes = []
    heights = []
    ' continuar assistindo
    if m.cw.Count() > 0 then
        row = root.createChild("ContentNode")
        row.title = "Continuar assistindo"
        for each r in m.cw
            n = row.createChild("ContentNode")
            n.title = r.t
            n.url = r.u
            n.streamFormat = r.f
            n.HDPosterUrl = r.p
            prog = 0.0
            if r.dur > 0 then prog = r.pos / r.dur
            sub1 = "parou em " + mmss(r.pos)
            if r.dur > 0 then sub1 = "faltam " + mmss(r.dur - r.pos)
            n.addFields({ kind: r.kind, key: r.u, progress: prog, homeSub: sub1, isFav: false })
        end for
        sizes.Push([200, 300]) : heights.Push(400)
    end if
    ' favoritos · v2.6: canais num trilho (cartão largo) e o resto em outro (pôster) — misturados, os cartões
    '   largos dos canais invadiam o espaço dos pôsteres
    fv = buildFavs()
    rowL = invalid : rowP = invalid
    for i = 0 to fv.getChildCount() - 1
        it = fv.getChild(i)
        if it.kind = "live" then
            if rowL = invalid then rowL = root.createChild("ContentNode") : rowL.title = "Canais favoritos" : sizes.Push([320, 180]) : heights.Push(290)
            if rowL.getChildCount() < 20 then rowL.appendChild(it.clone(true))
        else
            if rowP = invalid then rowP = root.createChild("ContentNode") : rowP.title = "Seus favoritos" : sizes.Push([200, 300]) : heights.Push(400)
            if rowP.getChildCount() < 20 then rowP.appendChild(it.clone(true))
        end if
    end for
    ' ao vivo agora (com programa do guia), Brasil primeiro
    live = []
    for i = 0 to m.root.getChildCount() - 1
        s = m.root.getChild(i)
        if s.kind = "live" then
            updateNow(s)
            for j = 0 to s.getChildCount() - 1
                c = s.getChild(j)
                if c.nowText <> invalid and c.nowText <> "" then live.Push(c)
                if live.Count() >= 20 then exit for
            end for
        end if
        if live.Count() >= 20 then exit for
    end for
    if live.Count() > 0 then
        row = root.createChild("ContentNode")
        row.title = "Ao vivo agora"
        for each c in live
            row.appendChild(c.clone(true))
        end for
        sizes.Push([320, 180]) : heights.Push(290)
    end if
    ' em alta (Descobrir)
    if m.disc <> invalid then
        for i = 0 to m.disc.getChildCount() - 1
            d = m.disc.getChild(i)
            if d.getChildCount() > 0 then
                row = root.createChild("ContentNode")
                row.title = d.title.Replace("Descobrir", "Em alta ·")
                for j = 0 to d.getChildCount() - 1
                    if j >= 20 then exit for
                    row.appendChild(d.getChild(j).clone(true))
                end for
                sizes.Push([200, 300]) : heights.Push(400)
            end if
        end for
    end if
    ' acervo grátis: os mais bem avaliados de cada seção (nota ponderada)
    for i = 0 to m.root.getChildCount() - 1
        s = m.root.getChild(i)
        if s.kind = "vod" and s.title <> "Clipes" and s.getChildCount() > 0 then
            arr = []
            for j = 0 to s.getChildCount() - 1
                it = s.getChild(j)
                sc = 0
                if it.score <> invalid then sc = it.score
                arr.Push({ s: sc, n: it })
            end for
            arr.SortBy("s", "r")
            row = root.createChild("ContentNode")
            if s.title = "Filmes" then
                row.title = "Filmes grátis mais bem avaliados"
            else if s.title = "Desenhos" then
                row.title = "Desenhos clássicos"
            else
                row.title = s.title + " clássicas"
            end if
            for j = 0 to arr.Count() - 1
                if j >= 20 then exit for
                row.appendChild(arr[j].n.clone(true))
            end for
            sizes.Push([200, 300]) : heights.Push(400)
        end if
    end for
    if sizes.Count() > 0 then
        m.home.rowItemSize = sizes
        m.home.rowHeights = heights
    end if
    return root
end function

sub onHomeSelect()
    item = homeItem(m.home.rowItemSelected)
    if item = invalid then return
    row = m.home.content.getChild(m.home.rowItemSelected[0])
    if item.progress <> invalid and item.progress > 0 then
        play(item, invalid, 0)
    else if item.kind = "series" or item.kind = "disc" or item.kind = "vod" then
        openInfo(item)
    else
        play(item, row, m.home.rowItemSelected[1])
    end if
end sub

' ---------- v2 · Continuar assistindo ----------
' 📘 Guarda no Roku (registro "greedy", chave "cw") onde você parou em filmes, desenhos e episódios.
'    Some da lista quando passa de 95% ou o vídeo termina. Canais ao vivo não entram.
function loadCw() as Object
    reg = CreateObject("roRegistrySection", "greedy")
    if reg.Exists("cw") then
        v = ParseJson(reg.Read("cw"))
        if type(v) = "roArray" then return v
    end if
    return []
end function

function resumeFor(u as Dynamic) as Integer
    if u = invalid then return 0
    for each r in m.cw
        if r.u = u and r.pos > 30 and (r.dur <= 0 or r.pos < r.dur * 0.95) then return r.pos
    end for
    return 0
end function

sub rememberPosition(done as Boolean)
    it = m.playing
    if it = invalid or it.kind = "live" or it.url = invalid then return
    at = Int(m.video.position)
    dur = Int(m.video.duration)
    keep = []
    for each r in m.cw
        if r.u <> it.url then keep.Push(r)
    end for
    if not done and at > 30 and (dur <= 0 or at < dur * 0.95) then
        t = it.title
        if it.kind = "ep" and m.playList <> invalid and m.playList.title <> invalid and m.playList.title <> "" then t = m.playList.title + " · " + it.title
        poster = it.HDPosterUrl
        if (poster = invalid or poster = "") and m.playList <> invalid then poster = m.playList.HDPosterUrl
        if poster = invalid then poster = ""
        fmt = it.streamFormat
        if fmt = invalid then fmt = "mp4"
        keep.Unshift({ u: it.url, t: t, p: poster, f: fmt, kind: it.kind, pos: at, dur: dur })
    end if
    while keep.Count() > 20
        keep.Pop()
    end while
    m.cw = keep
    reg = CreateObject("roRegistrySection", "greedy")
    reg.Write("cw", FormatJson(m.cw))
    reg.Flush()
end sub

function mmss(s as Integer) as String
    h = Int(s / 3600)
    mm = Int((s mod 3600) / 60)
    ss = s mod 60
    out = ""
    if h > 0 then
        out = h.ToStr() + ":"
        if mm < 10 then out = out + "0"
    end if
    out = out + mm.ToStr() + ":"
    if ss < 10 then out = out + "0"
    return out + ss.ToStr()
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
        ' v2.4: guarda também título, link e pôster — assim o favorito continua aparecendo mesmo se um dia ficar
        '       de fora da lista leve do Roku (que só traz os 3.000 mais em alta de cada seção)
        snap = true
        if item.url <> invalid and item.url <> "" and (item.kind = "live" or item.kind = "vod" or item.kind = "ep") then
            fmt = item.streamFormat
            if fmt = invalid then fmt = ""
            poster = item.HDPosterUrl
            if poster = invalid then poster = ""
            snap = { t: item.title, u: item.url, p: poster, f: fmt, kind: item.kind }
        end if
        m.favs[k] = snap
        showToast("Favorito: " + item.title)
    end if
    reg = CreateObject("roRegistrySection", "greedy")
    reg.Write("favs", FormatJson(m.favs))
    reg.Flush()
    ' 📘 marca a estrela em todos os cartões com a mesma chave e atualiza "Favoritos N" no menu
    '    v2.6: renomear só o texto da linha não redesenhava o menu; buildMenu() refaz e mantém o foco
    on = m.favs.DoesExist(k)
    item.isFav = on
    markFav(k, on)
    buildMenu()
end sub

sub markFav(k as String, on as Boolean)
    groups = [m.root]
    if m.disc <> invalid then groups.Push(m.disc)
    if m.current <> invalid then groups.Push(m.current)
    for each grp in groups
        for i = 0 to grp.getChildCount() - 1
            s = grp.getChild(i)
            if s.key <> invalid and s.key = k then s.isFav = on
            for j = 0 to s.getChildCount() - 1
                it = s.getChild(j)
                if it.key <> invalid and it.key = k then it.isFav = on
            end for
        end for
    end for
end sub

function buildFavs() as Object
    sec = CreateObject("roSGNode", "ContentNode")
    sec.title = "Favoritos"
    sec.addFields({ kind: "favs" })
    groups = [m.root]
    found = {}
    if m.disc <> invalid then groups.Push(m.disc)
    for each grp in groups
        for i = 0 to grp.getChildCount() - 1
            s = grp.getChild(i)
            for j = 0 to s.getChildCount() - 1
                it = s.getChild(j)
                if it.key <> invalid and m.favs.DoesExist(it.key) and not found.DoesExist(it.key) then
                    sec.appendChild(it.clone(true))
                    found[it.key] = true
                end if
            end for
        end for
    end for
    ' v2.4: favoritos que não estão nas listas de hoje, recriados a partir do que foi guardado
    for each k in m.favs
        v = m.favs[k]
        if not found.DoesExist(k) and type(v) = "roAssociativeArray" then
            n = sec.createChild("ContentNode")
            n.title = v.t
            n.url = v.u
            n.HDPosterUrl = v.p
            n.FHDPosterUrl = v.p
            if v.f <> "" then n.streamFormat = v.f
            n.addFields({ kind: v.kind, key: k, isFav: true, initials: Left(v.t, 2) })
        end if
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
