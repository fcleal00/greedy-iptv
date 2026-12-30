' 📘 v2 · HomeItem.brs — desenha um cartão do Início conforme o tipo do item.
sub showContent()
    c = m.top.itemContent
    if c = invalid then return
    wide = (c.kind = "live")
    if wide then
        w = 320 : h = 180
    else
        w = 200 : h = 300
    end if
    for each id in ["bgCard", "img"]
        n = m.top.findNode(id) : n.width = w : n.height = h
    end for
    ph = m.top.findNode("ph") : ph.width = w - 28 : ph.height = h - 28
    ring = m.top.findNode("ring") : ring.width = w + 12 : ring.height = h + 12
    m.top.findNode("title").translation = [0, h + 12] : m.top.findNode("title").width = w
    m.top.findNode("sub").translation = [0, h + 44] : m.top.findNode("sub").width = w
    m.top.findNode("star").translation = [w - 44, 10] : m.top.findNode("starL").translation = [w - 44, 10]
    img = m.top.findNode("img")
    if wide then
        ' logo do canal centralizado sobre o cartão escuro; sem logo, as iniciais
        img.loadDisplayMode = "scaleToFit"
        img.width = w - 80 : img.height = h - 60 : img.translation = [40, 30]
        ph.text = c.initials : ph.horizAlign = "center" : ph.vertAlign = "center" : ph.font = "font:LargeBoldSystemFont"
    else
        img.loadDisplayMode = "scaleToFill" : img.translation = [0, 0]
        ph.text = c.title : ph.horizAlign = "left" : ph.vertAlign = "bottom" : ph.font = "font:SmallBoldSystemFont"
    end if
    img.uri = ""
    if c.HDPosterUrl <> invalid then img.uri = c.HDPosterUrl
    m.top.findNode("title").text = c.title
    sub1 = ""
    if wide then
        if c.nowText <> invalid then sub1 = c.nowText.Replace("Agora: ", "")
    else if c.homeSub <> invalid and c.homeSub <> "" then
        sub1 = c.homeSub
    else if c.kind = "series" then
        sub1 = c.getChildCount().ToStr() + " episódios"
    else if c.description <> invalid then
        sub1 = c.description
    end if
    m.top.findNode("sub").text = sub1
    onAir = wide and sub1 <> ""
    m.top.findNode("live").visible = onAir : m.top.findNode("liveL").visible = onAir
    p = 0.0
    if c.progress <> invalid then p = c.progress
    m.top.findNode("pgBg").visible = p > 0 : m.top.findNode("pg").visible = p > 0
    m.top.findNode("pgBg").translation = [0, h - 6] : m.top.findNode("pgBg").width = w
    m.top.findNode("pg").translation = [0, h - 6] : m.top.findNode("pg").width = Int(w * p)
    fav = (c.isFav = true)
    m.top.findNode("star").visible = fav : m.top.findNode("starL").visible = fav
end sub

sub showFocus()
    f = m.top.focusPercent
    if not m.top.rowListHasFocus then f = 0
    m.top.findNode("ring").opacity = f
    if f > 0.5 then m.top.findNode("title").color = "0xFFFFFFFF" else m.top.findNode("title").color = "0xFFFFFFCC"
end sub
