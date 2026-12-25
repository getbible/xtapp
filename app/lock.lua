-- The first frame can be drawn before Wi-Fi connects. Never replace a saved
-- reading until today's complete selection has been fetched and saved.
local Wallpaper = require("domain.wallpaper")
local Daily = require("domain.daily")
local Edition = require("domain.edition")
local ATTEMPT = "daily-lock-window"
local verse

function on_load(ctx)
    require("domain.fonts").reset()
    verse = Wallpaper.read(ctx)
    if not ctx.lock or not ctx.lock.net or not ctx.net or ctx.state.offline then return end
    if verse and verse.favorite then return end
    local now = ctx.clock and ctx.clock:now()
    if not now or not now.valid or not now.year or not now.month or not now.day then return end
    local date = now.year * 10000 + now.month * 100 + now.day
    local tr = Edition.selected(ctx)
    if verse and (verse.tr or "kjv") == tr and verse.date == date then return end

    -- A new day or a change of translation gets a fresh attempt even after
    -- a timeout in the current four-hour window.
    local window = date .. "-" .. ((now.hour or 0) // 4) .. "-" .. tr
    if ctx.storage:read(ATTEMPT) == window then return end
    if not ctx.storage:write(ATTEMPT, window) then return end
    Daily.fetch(ctx, false, function(data, err)
        if data and not err then verse = data end
    end, tr)
end

function on_draw(ctx, g)
    Wallpaper.draw(ctx, g, verse)
end
