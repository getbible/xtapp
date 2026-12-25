-- The first frame can be drawn before Wi-Fi connects. Never replace a saved
-- reading until today's complete selection has been fetched and saved.
local Wallpaper = require("domain.wallpaper")
local Daily = require("domain.daily")
local Edition = require("domain.edition")
local ATTEMPT = "daily-lock-window"
local verse, failed

function on_load(ctx)
    require("domain.fonts").reset()
    verse, failed = Wallpaper.read(ctx), false
    if not ctx.lock or (verse and verse.favorite) then return end
    local now = ctx.clock and ctx.clock:now()
    if not now or not now.valid or not now.year or not now.month or not now.day then return end
    local date = now.year * 10000 + now.month * 100 + now.day
    local tr = Edition.selected(ctx)
    if verse and (verse.tr or "kjv") == tr and verse.date == date then return end

    -- The host can deny Wi-Fi even on a timer wake. Today's reference
    -- and a downloaded chapter can still supply the selected edition.
    local window = date .. "-" .. ((now.hour or 0) // 4) .. "-" .. tr
    local online = ctx.lock.net and ctx.net and not ctx.state.offline
    failed = ctx.storage:read(ATTEMPT) == window
    if not online or failed then
        if tr ~= "kjv" then
            Daily.fetch(ctx, true, function(data)
                if data then verse, failed = data, false end
            end, tr)
        end
        return
    end

    -- A stale reading plus an attempt in this window also covers a
    -- previous session terminated by the firmware's preparation timeout.
    if not ctx.storage:write(ATTEMPT, window) then return end
    Daily.fetch(ctx, false, function(data, err)
        if data and not err then verse = data else failed = true end
    end, tr)
end

function on_draw(ctx, g)
    Wallpaper.draw(ctx, g, verse)
    if failed then
        -- A crossed-out Wi-Fi symbol leaves the original date visible.
        local x = g:size() - 24
        local pen = {line_width=2}
        g:polyline({x-10,15,x-5,12,x,11,x+5,12,x+10,15},pen)
        g:polyline({x-6,19,x-3,17,x,16,x+3,17,x+6,19},pen)
        g:rect(x-1,21,3,3,{fill=true})
        g:line(x-10,8,x+9,27,pen)
    end
end
