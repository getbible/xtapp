-- Shared by the system lock screen and its in-app preview.
local Daily = require("domain.daily")
local Edition = require("domain.edition")
local Fonts = require("domain.fonts")
local I = require("domain.i18n")
local Wallpaper = {}
local pictures = {"galilee", "bethlehem", "olives"}

local function starter(ctx)
    local bytes = ctx.package:read("john3.json")
    local verses = bytes and ctx.json:decode(bytes)
    for _, verse in ipairs(verses or {}) do
        if verse.id == 16 then return {text = verse.text, reference = "John 3:16"} end
    end
end

local function valid(text, reference)
    return type(text) == "string" and text:find("%S")
        and type(reference) == "string" and reference:find("%S")
end

function Wallpaper.read(ctx)
    local favorite = Edition.favorite(ctx)
    if ctx.state.sleepMode == "favorite" and favorite
        and valid(favorite.text, favorite.reference) then
        -- A saved selection is independent of the date and of the daily cache.
        return {text = favorite.text, reference = favorite.reference, tr = favorite.tr, favorite = true}
    end
    local tr = Edition.selected(ctx)
    local entry = Daily.saved(ctx, tr) or ctx.state.daily
    -- Legacy state without a translation was always KJV.
    if type(entry) == "table" and (entry.tr or "kjv") == tr
        and valid(entry.text, entry.reference) then return entry end
    if tr == "kjv" then return starter(ctx) end
    -- Keep the requested edition on the first frame without rereading storage.
    return {tr = tr}
end

-- Seed the scene with the local calendar date, so waking again on the same
-- day never reshuffles it. No radio, timer or persistent random state needed.
local function landscape(ctx, g, width, height, savedDate)
    local now = ctx.clock:now()
    local date = now.valid and now.year * 10000 + now.month * 100 + now.day or savedDate or 0
    local index = 1 + ctx.hash:crc32(tostring(date)) % #pictures
    local key = pictures[index] .. (width > height and "_wide" or "")
    local image = ctx.package:image(key)
    if not image then return height end

    -- Preserve the horizon. Narrow screens crop only the sides of the image.
    -- Keep the embedded wordmark at native scale on the smaller models.
    local h = math.max(image.height, height // 3)
    local w = math.min(width, (image.width * h + image.height // 2) // image.height)
    local sourceWidth = math.min(image.width, (image.height * w + h // 2) // h)
    local src = {x = (image.width - sourceWidth) // 2, y = 0, w = sourceWidth, h = image.height}
    g:image(image, (width - w) // 2, height - h, {src = src, w = w, h = h})
    return height - h
end

local function citation(verse, reference)
    local tr = type(verse.tr) == "string" and verse.tr:upper() or "KJV"
    local ref = reference .. "  •  " .. tr
    -- Use the original date of the passage even if the device is offline.
    local date = verse.date
    if math.type(date) == "integer" and date >= 10000101 and date <= 99991231 then
        ref = ref .. string.format("  •  %04d-%02d-%02d", date // 10000, date // 100 % 100, date % 100)
    end
    return ref
end

local function compose(ctx, g, width, bottom, verse, first)
    local text = first and verse.firstText or verse.text
    local reference = first and verse.firstReference or verse.reference
    if not valid(text, reference) or #text > 8192 or #reference > 256 then return false end
    local large = math.min(width, ctx.screen.height) >= 700
    local ref = citation(verse, reference)
    local tr = verse.tr or "kjv"
    -- A TTF available at reader sizes can fail at a larger size on a
    -- memory-limited wake. A system font may measure missing-glyph boxes.
    local needsFont = Fonts.script(ctx,tr)
    local function face(px)
        local font = Fonts.get(ctx,px,tr)
        if font and (not needsFont or font.px) then return font end
    end
    local caption = face(large and 24 or 18) or face(Fonts.pixels(ctx,18))
    if not caption then return false end
    local gap = large and 32 or 22
    local margin = width // 14
    local w = width - margin * 2
    local _, refH, refN = caption:layout(ref, w, caption.line_height * 2, {line_gap = 0})
    if refN ~= #ref then return false end
    local available = bottom - gap * 3 - refH
    local sizes = large and {60, 50, 42, 34, 28, 22, 18} or {44, 38, 32, 26, 22, 18, 16}
    local multi = not first and verse.firstText and verse.firstText ~= text
    for i = 1, multi and 4 or #sizes do
        local font = face(sizes[i])
        if font then
            local options = {font = font, align = "center", wrap = "word", line_gap = font.line_height // 5}
            local _, h, used = font:layout(text, w, available, options)
            if not used then return false end -- XTApp rejects RTL strings even at smaller sizes.
            if used == #text then
                local y = (bottom - h - gap - refH) // 2
                g:text_box(margin, y, w, h, text, options)
                g:text_box(margin, y + h + gap, w, refH, ref, {font = caption, align = "center", line_gap = 0})
                return true
            end
        end
    end
    return false
end

function Wallpaper.draw(ctx, g, verse)
    verse = verse or Wallpaper.read(ctx)
    local width, height = g:size()
    g:clear(0)
    local bottom = landscape(ctx, g, width, height, verse and verse.date)
    if not verse then return end
    -- Fit a complete passage, or just its first verse with its own citation.
    if compose(ctx, g, width, bottom, verse) then return end
    if valid(verse.firstText, verse.firstReference) and verse.firstText ~= verse.text
        and compose(ctx, g, width, bottom, verse, true) then return end
    local tr = verse.tr or Edition.selected(ctx)
    if tr == "kjv" and not verse.favorite then
        local fallback = starter(ctx)
        if fallback then compose(ctx, g, width, bottom, fallback) end
        return
    end
    -- A missing or unrenderable passage must never silently change editions.
    I.select(ctx, Edition.selected(ctx))
    compose(ctx, g, width, bottom, {
        tr = tr,
        text = I.t(verse.favorite and "The passage could not be loaded." or "Today’s Scripture could not be loaded."),
        reference = I.t(verse.favorite and "Favorite verse" or "Daily verse"),
    })
end

return Wallpaper
