sub showContent()
    c = m.top.itemContent
    if c = invalid then return
    ' 📘 estrela de favorito: acompanha o campo isFav do item
    if m.watched = invalid or not m.watched.isSameNode(c) then
        if m.watched <> invalid then m.watched.unobserveFieldScoped("isFav")
        c.observeFieldScoped("isFav", "showStar")
        m.watched = c
    end if
    showStar()
    m.top.findNode("title").text = c.title
    m.top.findNode("ph").text = c.title
    sub1 = c.description
    if c.kind = "series" then sub1 = c.getChildCount().ToStr() + " episódios"
    if sub1 = invalid then sub1 = ""
    m.top.findNode("sub").text = sub1
    if c.HDPosterUrl <> invalid then m.top.findNode("img").uri = c.HDPosterUrl
end sub

sub showFocus()
    f = m.top.focusPercent
    if not m.top.gridHasFocus then f = 0
    m.top.findNode("ring").opacity = f
    if f > 0.5 then m.top.findNode("title").color = "0xFFFFFFFF" else m.top.findNode("title").color = "0xFFFFFFCC"
end sub

sub showStar()
    c = m.top.itemContent
    on = (c <> invalid and c.isFav = true)
    m.top.findNode("star").visible = on
    m.top.findNode("starL").visible = on
end sub
