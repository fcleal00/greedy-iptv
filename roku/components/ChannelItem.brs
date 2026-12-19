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
    sub1 = c.description
    if c.nowText <> invalid and c.nowText <> "" then sub1 = c.nowText
    if sub1 = invalid then sub1 = ""
    m.top.findNode("sub").text = sub1
    logo = m.top.findNode("logo")
    ini = m.top.findNode("ini")
    if c.HDPosterUrl <> invalid and c.HDPosterUrl <> "" then
        logo.uri = c.HDPosterUrl
        ini.text = ""
    else
        logo.uri = ""
        if c.initials <> invalid then ini.text = c.initials else ini.text = ""
    end if
end sub

' 📘 o contorno e o fundo mais claro só aparecem quando a grade está com o foco (um destaque por vez)
sub showFocus()
    f = m.top.focusPercent
    if not m.top.gridHasFocus then f = 0
    m.top.findNode("ring").opacity = f
    if f > 0.5 then m.top.findNode("bg").uri = "pkg:/images/pill_sel.9.png" else m.top.findNode("bg").uri = "pkg:/images/card.9.png"
end sub

sub showStar()
    c = m.top.itemContent
    on = (c <> invalid and c.isFav = true)
    m.top.findNode("star").visible = on
    m.top.findNode("starL").visible = on
end sub
