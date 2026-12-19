sub showContent()
    c = m.top.itemContent
    if c = invalid then return
    m.top.findNode("lbl").text = c.title
    m.top.findNode("lblOn").text = c.title
    m.top.findNode("ring").visible = (c.on = true)
end sub

sub showFocus()
    f = m.top.focusPercent
    m.top.findNode("hi").opacity = f
    m.top.findNode("lblOn").opacity = f
    m.top.findNode("lbl").opacity = 1 - f
end sub
