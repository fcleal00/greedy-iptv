sub showContent()
    c = m.top.itemContent
    if c = invalid then return
    ' 📘 acompanha a troca da categoria escolhida (campo "on") sem recriar a linha
    if m.watched = invalid or not m.watched.isSameNode(c) then
        if m.watched <> invalid then m.watched.unobserveFieldScoped("on")
        c.observeFieldScoped("on", "paint")
        m.watched = c
    end if
    m.top.findNode("lbl").text = c.title
    paint()
end sub

sub showFocus()
    paint()
end sub

sub paint()
    c = m.top.itemContent
    if c = invalid then return
    f = m.top.focusPercent
    if not m.top.rowListHasFocus then f = 0
    on = (c.on = true)
    bg = m.top.findNode("bg")
    lbl = m.top.findNode("lbl")
    if f > 0.5 then
        bg.uri = "pkg:/images/pill_white.9.png"
        lbl.color = "0x140608FF"
    else if on then
        bg.uri = "pkg:/images/pill_sel.9.png"
        lbl.color = "0xFFFFFFFF"
    else
        bg.uri = "pkg:/images/pill_soft.9.png"
        lbl.color = "0xFFFFFFB3"
    end if
    m.top.findNode("bar").visible = on and f <= 0.5
end sub
