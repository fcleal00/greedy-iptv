' 📘 MainScene.brs: comportamento da tela.
'    Controle: ▲▼◀▶ navegam · OK abre · ✱ (Options) favorita · Voltar fecha o player, o painel ou sai.
'    No player de um canal ao vivo, ▲/▼ trocam para o canal anterior/seguinte da mesma seção.

sub init()
    m.menu = m.top.findNode("menu")
    m.chGrid = m.top.findNode("chGrid")
    m.vodGrid = m.top.findNode("vodGrid")
    m.epsPanel = m.top.findNode("epsPanel")
    m.eps = m.top.findNode("eps")
    m.epsTitle = m.top.findNode("epsTitle")
    m.video = m.top.findNode("video")
    m.status = m.top.findNode("status")
    m.secTitle = m.top.findNode("secTitle")
    m.toast = m.top.findNode("toast")
    m.toastText = m.top.findNode("toastText")
    m.toastTimer = m.top.findNode("toastTimer")

    m.toastTimer.observeField("fire", "hideToast")
    m.menu.observeField("itemFocused", "onMenuFocus")
    m.chGrid.observeField("itemSelected", "onGridSelect")
    m.vodGrid.observeField("itemSelected", "onGridSelect")
    m.eps.observeField("itemSelected", "onEpSelect")
    m.video.observeField("state", "onVideoState")

    m.root = invalid
    m.favs = loadFavs()
    m.status.text = "Carregando listas do GitHub..."

    m.task = CreateObject("roSGNode", "LoaderTask")
    m.task.observeField("content", "onLoaded")
    m.task.control = "RUN"
    m.menu.setFocus(true)
end sub

sub onLoaded()
    m.root = m.task.content
    m.status.text = m.task.stamp
    buildMenu()
    if m.root.getChildCount() = 0 then
        m.secTitle.text = "Não consegui baixar as listas. Confira a internet e abra de novo."
        return
    end if
    showSection(0)
end sub

sub buildMenu()
    mc = CreateObject("roSGNode", "ContentNode")
    for i = 0 to m.root.getChildCount() - 1
        s = m.root.getChild(i)
        c = mc.createChild("ContentNode")
        c.title = s.title + "   " + s.getChildCount().ToStr()
    end for
    f = mc.createChild("ContentNode")
    f.title = "Favoritos   " + m.favs.Count().ToStr()
    m.menu.content = mc
end sub

sub onMenuFocus()
    showSection(m.menu.itemFocused)
end sub

' 📘 showSection(i): mostra a seção i. Canais ao vivo e favoritos usam a grade de logos; o resto, a de pôsteres.
sub showSection(i as Integer)
    if m.root = invalid then return
    if i >= m.root.getChildCount() then
        sec = buildFavs()
    else
        sec = m.root.getChild(i)
    end if
    m.current = sec
    m.secTitle.text = sec.title
    useLogos = (sec.kind = "live" or sec.kind = "favs")
    m.chGrid.visible = useLogos
    m.vodGrid.visible = not useLogos
    if useLogos then
        m.chGrid.content = sec
    else
        m.vodGrid.content = sec
    end if
end sub

function activeGrid() as Object
    if m.chGrid.visible then return m.chGrid
    return m.vodGrid
end function

sub onGridSelect()
    g = activeGrid()
    item = g.content.getChild(g.itemSelected)
    if item = invalid then return
    if item.kind = "series" then
        m.epsTitle.text = item.title + "  ·  " + item.getChildCount().ToStr() + " episódios"
        m.eps.content = item
        m.epsPanel.visible = true
        m.eps.setFocus(true)
    else
        play(item, g.content, g.itemSelected)
    end if
end sub

sub onEpSelect()
    item = m.eps.content.getChild(m.eps.itemSelected)
    if item <> invalid then play(item, m.eps.content, m.eps.itemSelected)
end sub

sub play(item as Object, list as Object, idx as Integer)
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
    if m.epsPanel.visible then
        m.eps.setFocus(true)
    else
        activeGrid().setFocus(true)
    end if
end sub

' 📘 zap(d): canal seguinte (+1) ou anterior (-1) da mesma lista, pulando o que não é ao vivo.
sub zap(d as Integer)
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
        if m.playing <> invalid and m.playing.kind = "ep" and m.playIdx + 1 < m.playList.getChildCount() then
            play(m.playList.getChild(m.playIdx + 1), m.playList, m.playIdx + 1)
        else
            closeVideo()
        end if
    end if
end sub

function onKeyEvent(key as String, press as Boolean) as Boolean
    if not press then return false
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
            activeGrid().setFocus(true)
            return true
        end if
        if key = "options" then
            toggleFav(m.eps.content)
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
    if key = "left" or key = "back" then
        m.menu.setFocus(true)
        return true
    end if
    if key = "options" then
        g = activeGrid()
        it = g.content.getChild(g.itemFocused)
        if it <> invalid then toggleFav(it)
        return true
    end if
    return false
end function

' 📘 Favoritos: guardados no próprio Roku (registro "greedy"), pela chave do item (link ou "serie:Nome").
function loadFavs() as Object
    reg = CreateObject("roRegistrySection", "greedy")
    if reg.Exists("favs") then
        v = ParseJson(reg.Read("favs"))
        if type(v) = "roAssociativeArray" then return v
    end if
    return {}
end function

sub toggleFav(item as Object)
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
    for i = 0 to m.root.getChildCount() - 1
        s = m.root.getChild(i)
        for j = 0 to s.getChildCount() - 1
            it = s.getChild(j)
            if it.key <> invalid and m.favs.DoesExist(it.key) then sec.appendChild(it.clone(true))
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
