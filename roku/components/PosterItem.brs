sub showContent()
    c = m.top.itemContent
    if c = invalid then return
    m.top.findNode("title").text = c.title
    m.top.findNode("ph").text = c.title
    sub1 = c.description
    if c.kind = "series" then sub1 = c.getChildCount().ToStr() + " episódios"
    m.top.findNode("sub").text = sub1
    if c.HDPosterUrl <> invalid then m.top.findNode("img").uri = c.HDPosterUrl
end sub

sub showFocus()
    m.top.findNode("ring").opacity = m.top.focusPercent
end sub
