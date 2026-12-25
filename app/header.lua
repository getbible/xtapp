-- The reader uses a single line with optional touch controls. Other pages
-- share a compact Back button, title and optional subtitle. Hit testing
-- uses the same metrics, including the space reserved for device controls.
local Header = {}
local fill = {fill = true}

function Header.backButton(ctx, g, m, label)
    local right = m.x + m.w - m.button
    if ctx.input.pointer then
        local by = m.y + (m.header - m.buttonHeight) // 2
        g:rect(right, by, m.button, m.buttonHeight, {radius = 5})
        label(g, m.small, right, by + 3, m.button, m.buttonText, false, "center")
    end
end

function Header.draw(ctx, g, m, s, label)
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
    Header.backButton(ctx,g,m,label)
    local h = m.header - 6
    local left = m.x
    if (s.title == "getBible" or s.title == "GetBible") and ctx.package and ctx.package.image then
        local logo = ctx.package:image("getbible")
        if logo then
            g:image(logo, left - m.pad // 2, m.y, {w = h, h = h})
            left = left + h
        end
    end
    local area = right - left - m.pad
    local title = s.title or "getBible"
    local face = m.title
    if (face:measure(title) or area) > area then face = m.titleSmall end
    local titleHeight = m.single and (m.header - 6) or m.normal.line_height
    label(g, face, left, m.y + (titleHeight - face.line_height) // 2, area, title, true)
    if not m.single then
        label(g, m.small, left, m.y + m.normal.line_height + 2, area,
            (s.subtitle and s.subtitle ~= "") and s.subtitle or "getBible")
    end
    g:rect(m.x, m.y + m.header, m.w, 1, fill)
end

return Header
