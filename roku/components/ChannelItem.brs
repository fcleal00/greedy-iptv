sub showContent()
    c = m.top.itemContent
    if c = invalid then return
    m.top.findNode("title").text = c.title
    sub1 = c.description
    if c.nowText <> invalid and c.nowText <> "" then sub1 = c.nowText
    m.top.findNode("sub").text = sub1
    logo = m.top.findNode("logo")
    bg = m.top.findNode("logoBg")
    ini = m.top.findNode("ini")
    if c.HDPosterUrl <> invalid and c.HDPosterUrl <> "" then
        logo.uri = c.HDPosterUrl
        bg.color = "0x1D2A4AFF"
        ini.text = ""
    else
        logo.uri = ""
        bg.color = "0x00000066"
        if c.initials <> invalid then ini.text = c.initials else ini.text = ""
    end if
end sub

sub showFocus()
    m.top.findNode("ring").opacity = m.top.focusPercent
end sub
