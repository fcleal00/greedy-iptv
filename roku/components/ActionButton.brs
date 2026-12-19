sub paint()
    bg = m.top.findNode("bg")
    lbl = m.top.findNode("lbl")
    bg.width = m.top.bw
    lbl.width = m.top.bw
    lbl.text = m.top.text
    if m.top.focused then
        bg.uri = "pkg:/images/pill_white.9.png"
        lbl.color = "0x140608FF"
    else if m.top.primary then
        bg.uri = "pkg:/images/pill_red.9.png"
        lbl.color = "0xFFFFFFFF"
    else
        bg.uri = "pkg:/images/pill_sel.9.png"
        lbl.color = "0xFFFFFFFF"
    end if
end sub

