-- One layout drives rendering, key navigation and hit testing on all devices.
-- Pages hold positions, never copies of whole chapters or fonts in ctx.state.
local View = {}
local T = require("domain.i18n").t
local Grid = require("grid")
local max, min = math.max, math.min
local function clamp(n, last) return max(1, min(n or 1, last)) end

local function font(ctx, size, large)
    local f = ctx.fonts:size(large and (size * 5 + 2) // 4 or size)
    if f and f.px then return f end
    return size >= 28 and ctx.fonts.large or ctx.fonts.medium
end

function View.prepare(ctx, size)
    local large = min(ctx.screen.width, ctx.screen.height) >= 700
    for _, px in ipairs({18, 24, size or 24}) do font(ctx, px, large) end
end

-- The firmware rejects an entire string containing RTL glyphs. Preserve the
-- source, including any notes; show unsupported runs explicitly in mixed text.
local function supported(text)
    local out, start, skipping = {}, 1, false
    for at, cp in utf8.codes(text) do
        local rtl = (cp >= 0x590 and cp <= 0x8ff) or (cp >= 0xfb1d and cp <= 0xfdff)
            or (cp >= 0xfe70 and cp <= 0xfeff) or (cp >= 0x1ee00 and cp <= 0x1eeff)
        if rtl and not skipping then
            out[#out + 1] = text:sub(start, at - 1) .. "[RTL]"
        elseif skipping and not rtl then
            start = at
        end
        skipping = rtl
    end
    if not skipping then out[#out + 1] = text:sub(start) end
    return table.concat(out)
end

local function slice(text, at, limit)
    if #text < at + limit then return text:sub(at) end
    return text:sub(at, utf8.offset(text, 0, at + limit) - 1)
end

local function label(g, f, x, y, w, text, bold, align, inverse)
    local opts = {font = f, bold = bold or false, color = inverse and 0 or 15,
        align = align or "left", overflow = "ellipsis", wrap = "none"}
    local line = slice(tostring(text or ""), 1, 768):gsub("[\r\n]+", " ")
    local _, err = g:text_box(x, y, w, f.line_height, line, opts)
    if err == "invalid_argument" then
        g:text_box(x, y, w, f.line_height, supported(line), opts)
    end
end

local function metrics(ctx, g, s)
    local width, height = g:size()
    local edge = ctx.screen.occlusion or {}
    local w = width - (edge.left or 0) - (edge.right or 0)
    local h = height - (edge.top or 0) - (edge.bottom or 0)
    local large = min(w, h) >= 700
    local pad = large and 26 or 16
    local x, y = (edge.left or 0) + pad, (edge.top or 0) + 9
    local small, normal = font(ctx, 18, large), font(ctx, 24, large)
    local body = font(ctx, s.size or 24, large)
    local reading = s.kind == "reader"
    local head = small.line_height + (reading and 10 or normal.line_height + 8)
    local foot = small.line_height + 14
    local top = y + head + (reading and 8 or pad * 3 // 4)
    local footer = (edge.top or 0) + h - foot - 4
    local bottom = footer - 8
    local buttonText = T("Back")
    local button = reading and (large and 60 or 50) or min(small:measure(buttonText) + 20, w * 2 // 5)
    if not ctx.input.pointer then button = 0 end
    return {
        x = x, y = y, w = w - 2 * pad, pad = pad, top = top,
        bottom = bottom - (s.action and foot + 8 or 0), header = head, footer = footer, footHeight = foot,
        small = small, normal = normal, body = body,
        lineGap = max(4, body.line_height // 5),
        button = button, buttonText = buttonText, buttonHeight = small.line_height + 6,
    }
end

local fill = {fill = true}
local function backButton(ctx, g, m)
    local right = m.x + m.w - m.button
    if ctx.input.pointer then
        local by = m.y + (m.header - m.buttonHeight) // 2
        g:rect(right, by, m.button, m.buttonHeight, {radius = 5})
        label(g, m.small, right, by + 3, m.button, m.buttonText, false, "center")
    end
end

local function header(ctx, g, m, s)
    local right = m.x + m.w - m.button
    if s.kind == "reader" then
        local caption = (s.title or "") .. "  •  " .. (s.subtitle or "")
        label(g, m.small, m.x, m.y + 2, m.w - 3 * m.button, caption, true)
        if ctx.input.pointer then
            -- Draw the controls with device primitives, independent of glyph coverage.
            local mid, radius = m.y + m.small.line_height // 2 + 2, m.button // 4
            local x = right + m.button // 2
            for i = -1, 1 do g:rect(x - radius, mid + i * 8 - 1, 2 * radius, 3, fill) end
            x = x - m.button
            for i = -1, 1, 2 do
                local y, cx = mid + i * 6, x - i * 5
                g:rect(x - radius, y - 1, 2 * radius, 2, fill)
                g:rect(cx - 5, y - 5, 10, 10, {fill=true, radius=5})
                g:rect(cx - 2, y - 2, 4, 4, {fill=true, radius=2, color=0})
            end
            local cx, cy, r = x - m.button - 3, mid - 3, m.button // 6 + 1
            g:rect(cx - r, cy - r, 2 * r, 2 * r, {radius=r, line_width=3})
            local join = r * 2 // 3
            g:line(cx + join, cy + join, cx + r + 5, cy + r + 5, {line_width=3})
        end
        g:rect(m.x, m.y + m.header, m.w, 1, fill)
        return
    end
    backButton(ctx,g,m)
    local h = m.header - 6
    local left = m.x
    if s.title == "getBible" and ctx.package and ctx.package.image then
        local logo = ctx.package:image("getbible")
        if logo then
            g:image(logo, left - m.pad // 2, m.y, {w = h, h = h})
            left = left + h
        end
    end
    local area = right - left - m.pad
    local title = s.title or "getBible"
    local face = m.normal
    if (face:measure(title) or area) > area then face = m.small end
    label(g, face, left, m.y + (m.normal.line_height - face.line_height) // 2, area, title, true)
    label(g, m.small, left, m.y + m.normal.line_height + 2, area,
        (s.subtitle and s.subtitle ~= "") and s.subtitle or "getBible")
    g:rect(m.x, m.y + m.header, m.w, 1, fill)
end

local function arrow(g, x, y, dir)
    g:polyline({x - 6 * dir, y - 10, x + 4 * dir, y, x - 6 * dir, y + 10}, {line_width = 3})
end

local function footer(g, m, caption, progress, total, prev, nextPage)
    local x, y = m.x, m.footer
    -- Preserve the central reading position and both arrows in every locale.
    local side = max(32, min(m.w // 3, (m.w - m.small:measure(caption)) // 2 - 6))
    local previous, following = T("Previous"), T("Next")
    local showWords = max(m.small:measure(previous), m.small:measure(following)) <= side - 28
    local cy = y + m.footHeight // 2 + 1
    g:rect(x, y, m.w, 1, fill)
    if total > 0 then g:rect(x, y - 2, max(2, m.w * progress // total), 4, fill) end
    if prev then
        arrow(g, x + 10, cy, -1)
        if showWords then label(g, m.small, x + 28, cy - m.small.line_height // 2, side - 28, previous) end
    end
    if nextPage then
        arrow(g, x + m.w - 10, cy, 1)
        if showWords then
            label(g, m.small, x + m.w - side, cy - m.small.line_height // 2, side - 28,
                following, false, "right")
        end
    end
    label(g, m.small, x + side, cy - m.small.line_height // 2, m.w - 2 * side, caption, false, "center")
end

local function menu(g, m, s)
    local n = #s.items
    s.index = clamp(s.index, n)
    if s.intro then
        local opts = {font=m.small, wrap="word", line_gap=3}
        local height = m.bottom - m.top - m.pad - 84
        local _, used, bytes = m.small:layout(s.intro, m.w, height, opts)
        if bytes == #s.intro then
            g:text_box(m.x, m.top, m.w, used, s.intro, opts)
            m.headerEnd = m.top
            m.top = m.top + used + m.pad
        end
    end
    -- A consistent row height across pages keeps touch targets in place.
    if s._details == nil or s._items ~= s.items then
        s._details, s._items = false, s.items
        for _, item in ipairs(s.items) do
            if item.detail and item.detail ~= "" then s._details = true; break end
        end
    end
    local gap = s._details and m.small.line_height + 2 or 0
    local content = m.normal.line_height + gap
    local depth = max(54, content + (s.intro and 10 or m.pad))
    local per = max(1, (m.bottom - m.top) // depth)
    local row = (m.bottom - m.top) // per
    local page = (s.index - 1) // per
    m.row, m.per, m.first = row, per, page * per + 1
    m.last = min(n, m.first + per - 1)
    for i = m.first, m.last do
        local item, active = s.items[i], i == s.index
        local y = m.top + (i - m.first) * row
        local detail = item.detail and item.detail ~= ""
        local textY = y + (row - m.normal.line_height - (detail and gap or 0)) // 2
        local tx = m.x + m.pad
        local tw = m.w - m.pad * 2 - 20
        if active then
            g:rect(m.x, y, m.w, row - 2, {fill = true, radius = 7})
            local rx, mid = m.x + m.w - m.pad, y + row // 2
            g:polyline({rx - 8, mid - 9, rx, mid, rx - 8, mid + 9}, {color = 0, line_width = 3})
        elseif i < m.last and i + 1 ~= s.index then
            g:rect(tx, y + row - 1, m.w - 2 * m.pad, 1, fill)
        end
        label(g, m.normal, tx, textY, tw, item.label, active, "left", active)
        if detail then
            label(g, m.small, tx, textY + m.normal.line_height + 2, tw, item.detail, false, "left", active)
        end
    end
    if n == 0 then label(g, m.normal, m.x, m.top, m.w, T("No results")) end
    local pages = (n + per - 1) // per
    footer(g, m, n > 0 and (page + 1) .. " / " .. pages or "", m.last, n, page > 0, page + 1 < pages)
end

-- One line at a time lets a verse number share the preceding line in
-- paragraph mode. The same segments drive painting and touch hit testing.
-- The host breaks text on Unicode boundaries and returns the consumed bytes.
local function passage(m, s, flow, start)
    local i, at = start[1], start[2]
    local x, y, rows = 0, m.top, {}
    local height = m.body.line_height
    local gap = max(1, height // 18)
    local stride = height + gap
    while i <= #s.verses and y + height <= m.bottom do
        local verse = s.verses[i]
        local source = flow.safe[i] or verse.text
        local chunk = slice(source, at, 1024)
        local marker = at == 1 and (m.small:measure(tostring(verse.id)) + 6) or 0
        local inset = marker > 0 and marker + 4 or 0
        if x > 0 then
            local word = chunk:match("^%s*(%S+)") or ""
            local minimum = min(m.body:measure(word) or m.w, m.w // 2)
            if not s.paragraphs or verse.paragraph or x + inset + minimum > m.w then
                x, y = 0, y + stride
                if y + height > m.bottom then break end
            end
        end
        local width = m.w - x - inset
        local _, _, used = m.body:layout(chunk, width, height, m.opts)
        if not used then
            source = supported(source)
            flow.safe[i] = source
            chunk = slice(source, at, 1024)
            _, _, used = m.body:layout(chunk, width, height, m.opts)
        end
        if not used or used == 0 then
            chunk = "[" .. T("Error") .. "]"
            source, at, used = chunk, 1, #chunk
        end
        local part = chunk:sub(1, used)
        rows[#rows + 1] = {i=i, x=m.x+x, y=y, h=height, text=part,
                           marker=marker, inset=inset, width=width}
        at = at + used
        if at <= #source then
            x, y = 0, y + stride
        else
            local ink = part:match("^%s*(.-)%s*$")
            x = x + inset + (m.body:measure(ink) or width) + max(6, height // 4)
            i, at = i + 1, 1
        end
    end
    return rows, i <= #s.verses and {i, at} or nil
end

-- The native word wrapper reports byte counts. Ask for one line at a time
-- so links can straddle line and page breaks without changing the source.
local function commentary(m, s, at)
    local rows, y, h = {}, m.top, m.body.line_height
    while at <= #s.text and y+h <= m.bottom do
        local chunk = slice(s.text, at, 1024):match("^[^\n]*")
        local used = 0
        if #chunk > 0 then
            local _, _, bytes = m.body:layout(chunk, m.w, h, m.opts)
            used = bytes
            if not used or used == 0 then return end
        end
        rows[#rows+1] = {i=1, x=m.x, y=y, h=h, text=chunk:sub(1,used), at=at, inset=0, width=m.w}
        at = at + used
        if s.text:byte(at) == 10 then at = at + 1 end
        y = y + h + m.lineGap
    end
    if #rows > 0 then return rows, at <= #s.text and {1, at} or nil end
end

local function page(m, s, flow, start)
    if s.kind == "reader" then return passage(m, s, flow, start) end
    local at = start[2]
    if s.links and not flow.safe[1] then
        local rows, following = commentary(m, s, at)
        if rows then return rows, following end
    end
    local source = flow.safe[1] or s.text or ""
    local chunk = slice(source, at, 8192)
    local _, h, used = m.body:layout(chunk, m.w, m.bottom - m.top, m.opts)
    if not used then
        source = supported(source)
        flow.safe[1] = source
        chunk = slice(source, at, 8192)
        _, h, used = m.body:layout(chunk, m.w, m.bottom - m.top, m.opts)
    end
    if not used or used == 0 then
        return {{i=1,x=m.x,y=m.top,h=m.body.line_height,text="",inset=0,width=m.w}}, nil
    end
    local row = {i=1, x=m.x, y=m.top, h=h, text=chunk:sub(1,used), inset=0, width=m.w}
    return {row}, at + used <= #source and {1, at + used} or nil
end

local function paginate(m, s)
    local flow = s._flow
    local source = s.kind == "reader" and s.verses or s.text
    local anchor = s.resumeOffset or 1
    s.resumeOffset = nil
    if not flow or flow.width ~= m.w or flow.bottom ~= m.bottom
        or flow.size ~= s.size or flow.source ~= source or flow.paragraphs ~= s.paragraphs then
        -- Keep the same passage in sight on rotation, even mid-verse.
        if flow and flow.source == source then
            local previous = flow.starts[flow.number]
            if s.kind == "text" or previous[1] == s.index then anchor = previous[2] end
            if s.focus then anchor = s.links[s.focus].first end
        end
        flow = {width = m.w, bottom = m.bottom, size = s.size, source = source, paragraphs = s.paragraphs,
            safe = {}, starts = {{1, 1}}, number = 1}
        s._flow = flow
    end
    local target = s.kind == "reader" and clamp(s.index, #s.verses) or 1
    m.opts = {font = m.body, line_gap = m.lineGap, wrap = "word", overflow = "clip"}
    -- A direct verse jump can reuse measured page starts after returning from
    -- notes. For normal page turns the cursor is already at the requested page.
    while flow.number > 1 and flow.starts[flow.number][1] > target do
        flow.number = flow.number - 1
    end
    repeat
        m.rows, m.following = page(m, s, flow, flow.starts[flow.number])
        if not m.following then break end
        flow.starts[flow.number + 1] = m.following
        if not s.lastPage and (m.following[1] > target
            or (m.following[1] == target and m.following[2] > anchor)) then break end
        flow.number = flow.number + 1
    until false
    m.first, m.last = m.rows[1].i, m.rows[#m.rows].i
    m.page = flow.number
    s.index = (s.lastPage or flow.focusLast) and m.last or target
    s.lastPage, flow.focusLast = nil, nil
end

local function verseNumber(g, m, r, verse, active, daily)
    local x, y, w = r.x, r.y, r.marker
    local h = min(m.small.line_height, r.h)
    if active then g:rect(x, y, w, h, {radius=3, fill=true}) end
    if daily then g:rect(x - 4, y + 1, 2, h - 2, fill) end
    label(g, m.small, x, y, w, verse.id, false, "center", active)
    if verse.marked then g:rect(x, y + h, w, 2, fill) end
    if verse.note then g:rect(x + w - 3, y + h - 3, 5, 5, fill) end
end

-- Calculate each touch box from the same glyph advances as the printed line.
local function citations(g, m, s)
    local hits, i = {}, 1
    local visible
    for _, row in ipairs(m.rows) do
        local stop = row.at + #row.text - 1
        while s.links[i] and s.links[i].last < row.at do i = i+1 end
        local j = i
        while s.links[j] and s.links[j].first <= stop do
            local span = s.links[j]
            local left = max(0, span.first-row.at)
            local right = min(#row.text, span.last-row.at+1)
            local x = m.body:measure(row.text:sub(1,left)) or 0
            local w = min(m.w, m.body:measure(row.text:sub(1,right)) or 0) - x
            if w > 0 then
                local selected = j == s.focus
                if selected then visible = true end
                local thickness = selected and 4 or 1
                g:rect(m.x+x, row.y+row.h-thickness, w, thickness, fill)
                hits[#hits+1] = {x=m.x+x, y=row.y, w=w, h=row.h+m.lineGap, index=j}
            end
            j = j+1
        end
    end
    if not visible then s.focus = nil end
    if #hits > 0 then m.hits = hits end
end

local function actions(g, m, s)
    local y = m.footer - m.footHeight - 8
    local other = s.action.alternate
    local w = other and (m.w - 8) // 2 or m.w
    local function button(x, name, selected)
        local active = other and selected or false
        g:rect(x, y, w, m.footHeight, {radius=5, fill=active})
        label(g, m.small, x + 6, y + 7, w - 12, name, true, "center", active)
    end
    local prefix = (other or s.focus) and "" or "OK   "
    button(m.x, prefix .. s.action.label, not s.alt)
    if other then button(m.x + m.w - w, other.label, s.alt) end
end

local function document(g, m, s)
    local reading = s.kind == "reader"
    if reading and #s.verses == 0 then
        label(g, m.normal, m.x, m.top, m.w, T("The passage could not be loaded."))
        return
    end
    paginate(m, s)
    local daily = {}
    if reading and s.daily then
        for _, id in ipairs(s.daily) do daily[id] = true end
    end
    for _, r in ipairs(m.rows) do
        if reading and r.marker > 0 then
            local verse = s.verses[r.i]
            verseNumber(g, m, r, verse, s.index == r.i, daily[verse.id])
        end
        g:text_box(r.x + r.inset, r.y, r.width, r.h, r.text, m.opts)
    end
    local pageLabel = T("Page") .. " " .. s._flow.number
    if reading then
        local id = s.verses[s.index].id
        local caption = pageLabel .. "  •  " .. T("Verse {verse}", {verse = id})
        if m.small:measure(caption) > m.w - 64 then caption = pageLabel .. "  •  " .. id end
        footer(g, m, caption, m.last, #s.verses, true, true)
    else
        local total = #(s._flow.safe[1] or s.text or "")
        local done = m.following and m.following[2] - 1 or total
        if s.links then
            if m.rows[1].at then citations(g, m, s) else s.focus = nil end
            if s.focus then pageLabel = "OK   " .. s.links[s.focus].ref.label end
        end
        if s.action then actions(g, m, s) end
        footer(g, m, pageLabel, done, total, s._flow.number > 1, m.following ~= nil)
    end
end

local function link(ctx, g, m, s)
    local side = s.code.width
    local opts = {font=m.small, align="center", wrap="word", line_gap=3}
    -- The code always contains the complete link. Limit only its caption
    -- when a long list of individual verses wraps in landscape.
    local room = m.footer + m.footHeight - m.top - side - m.pad
    local _, linesHeight, bytes = m.small:layout(s.url, m.w, room, opts)
    local top = m.top + (room - linesHeight) // 2
    g:image(s.code, m.x + (m.w - side) // 2, top,
        {w=side, h=side, invert=ctx.device:display().dark})
    local caption = bytes < #s.url and s.url:sub(1,bytes-3) .. "..." or s.url
    g:text_box(m.x, top + side + m.pad, m.w, linesHeight, caption, opts)
end

function View.draw(ctx, g, s)
    if not s._layout or s.lastPage or s._layout.size ~= s.size
        or s._layout.width ~= ctx.screen.width then ctx.budget:extend() end
    local m = metrics(ctx, g, s)
    m.size, m.width = s.size, ctx.screen.width
    s._layout = m
    g:clear(0)
    if s.kind == "loading" then
        backButton(ctx,g,m)
        return require("loading").draw(ctx,g,m,s,label)
    end
    header(ctx, g, m, s)
    if s.groups then require("search_view").draw(g, m, s, label)
    elseif s.kind == "menu" then menu(g, m, s)
    elseif s.kind == "grid" then Grid.draw(g, m, s, label, footer)
    elseif s.kind == "link" then link(ctx, g, m, s)
    else document(g, m, s) end
end

local function turn(s, m, delta, byRow)
    if m.targets then
        s.keyFocus = true
        s.index = clamp(s.index + delta, #s.items)
    elseif s.kind == "menu" then
        if not byRow and ((delta > 0 and m.last == #s.items) or (delta < 0 and m.first == 1)) then
            return
        end
        s.index = clamp(s.index + (byRow and 1 or m.per) * delta, #s.items)
    elseif m.rows then
        if byRow and s.action and s.action.alternate then
            s.alt = not s.alt
        elseif byRow and m.hits then
            -- One stop per reference even if it wraps. The extra stop
            -- before the first/after the last is the full References list.
            local nextFocus
            for _, hit in ipairs(m.hits) do
                if delta > 0 and (not s.focus or hit.index > s.focus) then
                    nextFocus = hit.index
                    break
                elseif delta < 0 and (not s.focus or hit.index < s.focus) then
                    nextFocus = hit.index
                end
            end
            s.focus = nextFocus
        elseif byRow and s.kind == "reader" and s.index + delta >= m.first and s.index + delta <= m.last then
            s.index = s.index + delta
        else
            local flow = s._flow
            local number = flow.number + delta
            if not flow.starts[number] then
                if s.kind == "reader" then return delta < 0 and "prev" or "next" end
            else
                s.focus = nil
                flow.number = number
                flow.focusLast = byRow and delta < 0
                s.index = flow.starts[number][1]
            end
        end
    end
end

local function tap(s, m, x, y)
    if y < m.top then
        if m.headerEnd and y >= m.headerEnd then return end
        -- The full-height hit area extends beyond the compact button outline.
        if s.kind == "reader" then
            if x >= m.x + m.w - m.button then return "menu" end
            if x >= m.x + m.w - 2 * m.button then return "settings" end
            if x >= m.x + m.w - 3 * m.button then return "search" end
            return "books"
        end
        if x >= m.x + m.w - m.button - 8 then return "back" end
    elseif m.targets then
        for i,box in ipairs(m.targets) do
            if x >= box.x and y >= box.y and x < box.x+box.w and y < box.y+box.h then
                s.index,s.keyFocus = i,nil
                return "select"
            end
        end
    elseif y >= m.footer then
        if x < m.x + m.w // 3 then return turn(s, m, -1) end
        if x >= m.x + m.w * 2 // 3 then return turn(s, m, 1) end
    elseif s.action and y >= m.bottom then
        if s.action.alternate then
            s.alt = x >= m.x + m.w // 2
            if s.alt then return "alternate" end
        end
        return "action"
    elseif m.hits then
        for _, box in ipairs(m.hits) do
            if x >= box.x and x < box.x+box.w and y >= box.y and y < box.y+box.h then
                s.focus = box.index
                return "reference"
            end
        end
    elseif s.kind == "menu" then
        local i = m.first + (y - m.top) // m.row
        if i <= m.last then s.index = i; return "select" end
    elseif s.kind == "reader" and m.rows then
        for j,r in ipairs(m.rows) do
            local following = m.rows[j+1]
            if y >= r.y and y < r.y + r.h + max(1, r.h // 18)
                and (not following or following.y ~= r.y or x < following.x - 3) then
                s.index = r.i
                return "select"
            end
        end
    end
end

function View.input(ctx, ev, s)
    if ev.type == "pointer" and not ctx.input.pointer then return nil end
    if s.kind == "grid" then return Grid.input(ctx, ev, s) end
    if ev.type == "key" and ev.key == "back" then
        -- Only the release determines whether the firmware closes the app.
        if ev.phase ~= "up" then return "handled" end
        return s.kind == "reader" and "menu" or "back"
    end
    local m = s._layout
    -- Key repeats can arrive before an e-ink refresh. Don't mistake an
    -- unmeasured page for the end of the chapter.
    if not m or (s._flow and m.page ~= s._flow.number) then return "handled" end
    local action
    if ev.type == "key" and ev.phase == "down" then
        local key = ev.key
        if key == "ok" then
            if s.kind == "link" then return "back" end
            if s.focus then return "reference", s.focus end
            if s.action and s.action.alternate and s.alt then return "alternate" end
            if s.action then return "action" end
            if s.kind == "text" or not m.last or m.last == 0 then return "handled" end
            return "select", s.index
        elseif key == "up" or key == "down" then
            action = turn(s, m, key == "up" and -1 or 1, true)
        elseif key == "left" or key == "right" then
            action = turn(s, m, key == "left" and -1 or 1)
        else return nil end
    elseif ev.type == "pointer" and ev.phase == "up" then
        local gesture = ev.gesture
        if gesture == "tap" then
            action = tap(s, m, ev.x, ev.y)
        elseif gesture == "swipe_up" or gesture == "swipe_left" then
            action = turn(s, m, 1)
        elseif gesture == "swipe_down" or gesture == "swipe_right" then
            action = turn(s, m, -1)
        else return nil end
    else return nil end
    if action then return action, action == "reference" and s.focus or s.index end
    ctx:invalidate()
    return "handled"
end

return View
