-- Foreground Bible navigation. A disconnected radio can join saved Wi-Fi
-- when the host receives a request. Only the user's Offline choice forbids it.
local Bible = require("domain.bible")
local Jobs = require("domain.jobs")
local N = require("navigation")
local T = require("domain.i18n").t
local R = {}

local function connectionError(err)
    return err == "no_network" or err == "timeout" or err == "busy"
        or err == "io_error" or err == "Network unavailable"
        or (type(err) == "string" and err:match("^HTTP %d+$"))
end

function R.canUseSaved(err)
    return err == "Unavailable offline" or connectionError(err)
end

-- The same operation owns the loading page and any retry. Pop the error
-- first so repeated retries never bury the selected book or page.
function R.load(ctx, title, tr, start, success, savedOnly)
    local function run()
        local function action()
            if savedOnly or not ctx.net then return end
            local offline = ctx.state.offline
            return {label=(offline and T("Online") or T("Try again")) .. "  •  Wi-Fi", run=function()
                N.back()
                if offline then ctx.state.offline = false end
                run()
            end}
        end
        local function failed(err)
            local offline = err == "Unavailable offline" and ctx.state.offline
            if not offline and not connectionError(err) then return N.error(err) end
            local message = offline and T("Unavailable offline") or T("Download failed")
            N.text(title,T("Error"),message,action()).titleTr = tr
        end
        N.reading(title,function(done,progress)
            local reported = false
            start(done,function(message)
                reported = true
                progress(message)
            end,action)
            -- progress ignores completed card reads and cancelled screens.
            if not reported then progress(T("Loading") .. "  •  Wi-Fi…") end
        end,success,Bible.cancel,tr,failed)
    end
    run()
end

-- A chapter opened via Search can exist without either index. Keep it
-- accessible after a failed request, but never use sparse rows for paging.
local function saved(ctx, tr, book)
    local rows = {}
    for _, r in ipairs(Jobs.saved(ctx,tr)) do
        if book then
            if r.book == book.id then rows[#rows+1] = {id=r.ch} end
        elseif not rows[1] or rows[#rows].id ~= r.book then
            rows[#rows+1] = {id=r.book, name=r.name}
        end
    end
    return rows
end

local function download(ctx, tr, book, progress, complete)
    progress(T("Download book") .. "  •  Wi-Fi…")
    Bible.bulk(ctx,tr,{book},false,function(total,err,_,smaller)
        -- Some editions only serve individual chapters. Do not initiate
        -- a second transfer on a failed join or a card write error.
        if total or smaller then return complete(total ~= nil) end
        complete(nil,err)
    end,function(_,ch)
        if ch == 1 or ch % 10 == 0 then progress(T("Chapters") .. "  •  " .. ch) end
    end)
end

function R.index(ctx, tr, book, success, mode)
    local title = book and book.name or tr:upper() .. " • " .. T("Books")
    R.load(ctx,title,book and tr,function(done,progress,action)
        local function finish(rows,err,cached)
            if rows then
                if #rows == 0 then return done(nil,"This book has no chapters.") end
                return done(rows,err,cached)
            end
            if mode ~= "paging" and R.canUseSaved(err) then
                local localRows = saved(ctx,tr,book)
                if #localRows > 0 then return done(localRows,nil,true,action()) end
            end
            done(nil,err)
        end
        if not book then return Bible.books(ctx,tr,ctx.state.offline,finish) end
        if mode ~= "select" or ctx.state.offline or not ctx.net then
            return Bible.chapters(ctx,tr,book.id,ctx.state.offline,finish)
        end

        -- A saved list is enough to choose a saved chapter immediately.
        -- Otherwise one book response provides both the list and the text.
        Bible.chapters(ctx,tr,book.id,true,function(rows,err)
            if not rows and err ~= "Unavailable offline" then return finish(nil,err) end
            if rows and next(Bible.available(ctx,tr,book.id,rows)) then
                return Bible.chapters(ctx,tr,book.id,false,finish)
            end
            download(ctx,tr,book,progress,function(imported,why)
                if why then return finish(nil,why) end
                Bible.chapters(ctx,tr,book.id,imported,function(list,issue,cached)
                    -- Avoid trying the same unsuitable book endpoint again
                    -- when the user chooses a chapter in this grid.
                    if list and not imported then list.individual = true end
                    finish(list,issue,cached)
                end)
            end)
        end)
    end,success)
end

-- A partial book should still open a saved chapter without waking Wi-Fi.
-- Selecting a missing chapter from the grid fills the rest of the book.
function R.verses(ctx, tr, book, ch, options, done, progress)
    local offline = options.savedOnly or ctx.state.offline
    if not options.whole or offline or not ctx.net or Bible.cached(ctx,tr,book.id,ch) then
        return Bible.verses(ctx,tr,book.id,ch,offline,done)
    end
    download(ctx,tr,book,progress,function(_,err)
        if err then return done(nil,err) end
        Bible.verses(ctx,tr,book.id,ch,false,done)
    end)
end

return R
