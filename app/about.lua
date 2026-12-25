-- The introduction and links share a continuous list of pages. Shorter
-- translations leave room for the first links under the two paragraphs.
local N = require("navigation")
local T = require("domain.i18n").t
local About = {}

function About.open()
    local repo = "https://github.com/getbible/xtapp"
    local function link(title, url, detail)
        return {label=title, detail=detail or url, run=function() N.link(title, url) end}
    end
    local page = N.menu("GetBible", nil, {
        link("CrossWire Bible Society", "https://wiki.crosswire.org/Frontends:getBible", "The SWORD Project"),
        link(T("CrossWire Module Integration"), "https://getbible.net/project/builders/"),
        link(T("App Functionality Support"), "https://git.vdm.dev/getBible/support"),
        link(T("API Documentation"), "https://getbible.net/"),
        link(T("Source code"), repo),
        link("Apache License 2.0", repo .. "?tab=Apache-2.0-1-ov-file", "getBible XTApp"),
        link("© True Christian Church", "https://truechristian.church/", "GetBible XTApp · GetBible APIs")
    })
    page.intro = T("GetBible is an open-source platform and a recognised front end for the CrossWire Bible Society’s SWORD Project.") .. " "
        .. T("United by a shared commitment to making God’s Word accessible to everyone, GetBible provides a unified collection of APIs that remain synchronised with their corresponding SWORD modules, preserving the integrity and consistency of the source material.") .. "\n\n"
        .. T("Each Bible translation, dictionary and commentary remains subject to its respective copyright, licensing and distribution terms.")
    page.introAt = 1
end

-- Keep the same row height for long link titles in every orientation.
local function linkHeight(m,items,width)
    for _,item in ipairs(items) do
        if m.small:measure(item.label) > width then return m.small.line_height * 2 + 2 end
    end
    return m.normal.line_height
end

-- Retain the paragraph offset or the selected link across rotation.
-- Use the host's consumed byte count so page breaks stay on UTF-8 boundaries.
function About.layout(g,m,s,width,gap)
    m.linkHeight = linkHeight(m,s.items,width)
    local depth = m.linkHeight + gap + 10
    local opts = {font=m.small,wrap="word",line_gap=3}
    local pages, active = {}, 1
    local at, nextLink = 1, 1
    while at <= #s.intro or nextLink <= #s.items do
        local page = {first=nextLink,at=at,top=m.top}
        if at <= #s.intro then
            local remaining = s.intro:sub(at)
            local _, height, bytes = m.small:layout(remaining,m.w,m.bottom-m.top,opts)
            -- If a font cannot measure this script, leave the links usable
            -- and never change navigation from inside the draw callback.
            if not bytes or bytes <= 0 then return false end
            page.text, page.height = remaining:sub(1,bytes), height
            at = at + bytes
            page.top = m.top + height + m.pad
            if s.introAt and s.introAt >= page.at and s.introAt < at then active = #pages+1 end
        end
        local capacity = (m.bottom-page.top) // depth
        if not page.text then capacity = math.max(1,capacity) end
        page.count = at > #s.intro and math.max(0,capacity) or 0
        page.last = math.min(#s.items,nextLink+page.count-1)
        if not s.introAt and s.index >= page.first and s.index <= page.last then active = #pages+1 end
        nextLink = page.last+1
        pages[#pages+1] = page
    end
    local page = pages[active]
    m.aboutPages, m.aboutPage = pages,active
    m.first, m.last = page.first,page.last
    if page.text then
        g:text_box(m.x,m.top,m.w,page.height,page.text,opts)
        m.headerEnd = m.top
    end
    m.top = page.count == 0 and m.footer or page.top
    m.row = page.count == 0 and 1 or (m.bottom-m.top) // page.count
    return true
end

function About.turn(s,m,delta,byRow)
    local index = s.index + delta
    if byRow and index >= m.first and index <= m.last then
        s.index,s.introAt = index,nil
        return
    end
    local page = m.aboutPages[m.aboutPage+delta]
    if not page then return end
    s.index = byRow and delta < 0 and page.last > 0 and page.last or page.first
    s.introAt = page.text and s.index == page.first and page.at or nil
end

return About
