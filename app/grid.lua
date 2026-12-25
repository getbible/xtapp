-- Books and chapters share one row-major grid. Keep only its dimensions
-- between frames so touch, hardware keys and rotation use the same cells.
local T = require("domain.i18n").t
local Grid = {}
local min, max = math.min, math.max
local fill = {fill=true}

local function cell(g, m, item, x, y, selected, label)
    local w, h = m.cell, m.row
    if selected then g:rect(x+2, y+2, w-4, h-4, {fill=true, radius=5}) end
    if item.saved then
        g:rect(x + w//2 - 8, y+h-8, 16, 3, {fill=true, color=selected and 0 or 15})
        h = h - 6
    end
    local name, width = item.label, w - 10
    local face = m.normal
    if (face:measure(name) or w) > width then
        face = m.small
        if (face:measure(name) or w) > width and h >= 2 * face.line_height + 4 then
            local opts = {font=face, line_gap=0, wrap="word", align="center", color=selected and 0 or 15}
            local _, used, bytes = face:layout(name, width, h-4, opts)
            if bytes == #name then
                g:text_box(x+5, y + (h-used)//2, width, used, name, opts)
                return
            end
        end
    end
    label(g, face, x+5, y + (h-face.line_height)//2, width, name, false, "center", selected)
end

function Grid.draw(g, m, s, label, footer)
    local n, height = #s.items, m.bottom - m.top
    s.index = max(1, min(s.index or 1, n))
    local px = m.small.px or 18
    local target = s.numeric and px * 7 // 2 or (m.w > height and px * 7 or px * 15 // 2)
    m.columns = max(1, min(10, m.w // target))
    m.cell = m.w // m.columns
    m.left = m.x + (m.w - m.columns * m.cell) // 2
    local rows = max(1, height // max(48, m.small.line_height * 2 + 4))
    m.row, m.per = height // rows, rows * m.columns
    local page = (s.index - 1) // m.per
    m.first = page * m.per + 1
    m.last = min(n, m.first + m.per - 1)
    for i = m.first, m.last do
        local col, row = (i-m.first) % m.columns, (i-m.first) // m.columns
        local x, y = m.left + col*m.cell, m.top + row*m.row
        if col > 0 then g:rect(x, y + m.row//4, 1, m.row//2, fill) end
        if row > 0 and col == 0 then g:rect(m.left, y, m.cell * m.columns, 1, fill) end
        cell(g, m, s.items[i], x, y, i == s.index, label)
    end

    local pages, caption = (n + m.per - 1) // m.per, ""
    if n == 0 then
        label(g, m.normal, m.x, m.top, m.w, T("No results"))
    else
        local item = s.items[s.index]
        caption = item.label
        if item.saved then caption = caption .. "  •  " .. T("Saved locally") end
        if pages > 1 then caption = caption .. "  •  " .. (page+1) .. " / " .. pages end
        if not m.small:measure(caption) then caption = (page+1) .. " / " .. pages end
    end
    footer(g, m, caption, m.last, n, page > 0, page+1 < pages)
end

function Grid.input(ctx, ev, s)
    if ev.type == "key" and ev.key == "back" then
        return ev.phase == "up" and "back" or "handled"
    end
    local m, n = s._layout, #s.items
    if not m then return "handled" end
    local i = s.index
    if ev.type == "key" and ev.phase == "down" then
        local key = ev.key
        if key == "ok" then
            if n > 0 then return "select", i end
        elseif key == "left" then i = max(1, i-1)
        elseif key == "right" then i = min(n, i+1)
        elseif key == "up" then
            if i > m.columns then i = i - m.columns end
        elseif key == "down" then
            if (i-1) // m.columns < (n-1) // m.columns then i = min(n, i + m.columns) end
        else return nil end
    elseif ev.type == "pointer" and ev.phase == "up" then
        local gesture, x, y = ev.gesture, ev.x, ev.y
        if gesture == "tap" then
            if y < m.top and x >= m.x + m.w - m.button - 8 then return "back" end
            if y >= m.footer then
                if x < m.x + m.w // 3 then gesture = "swipe_right"
                elseif x >= m.x + m.w * 2 // 3 then gesture = "swipe_left" end
            elseif y >= m.top and x >= m.left and x < m.left + m.columns * m.cell then
                local target = m.first + (y-m.top) // m.row * m.columns + (x-m.left) // m.cell
                if target <= m.last then
                    s.index = target
                    return "select", target
                end
            end
        end
        if gesture == "swipe_left" or gesture == "swipe_up" then
            if m.last < n then i = m.last + 1 end
        elseif gesture == "swipe_right" or gesture == "swipe_down" then
            if m.first > 1 then i = m.first - m.per end
        elseif gesture ~= "tap" then return nil end
    else return nil end
    if n > 0 and i ~= s.index then
        s.index = i
        ctx:invalidate()
    end
    return "handled"
end

return Grid
