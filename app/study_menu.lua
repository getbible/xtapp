local N = require("navigation")
local S = require("domain.study")
local T = require("domain.i18n").t
local M = {}

local function choose(ctx, term, ref)
    local dictionary = term ~= nil
    local label = dictionary and T("Dictionary") or T("Commentary")
    local prefix = term and term:upper():match("^([GH])%d+$")
    local pref = dictionary and (prefix or "word") or "commentary"
    local defaults = {G="strongsgreek", H="strongshebrew", word="easton", commentary="tsk"}
    local selected = ctx.state[pref] or defaults[pref]
    local subject = term or (ref.name .. " " .. ref.ch .. ":" .. ref.v)
    local function open(module)
        N.wait(module.name, function(cb)
            if dictionary then
                S.lookup(ctx, module.id, term, ctx.state.offline, cb)
            else
                S.comment(ctx, module.id, ref.book, ref.ch, ref.v, ctx.state.offline, cb)
            end
        end, function(text, cached)
            ctx.state[pref] = module.id
            N.text(subject, module.name .. (cached and " • " .. T("Saved locally") or ""), text)
        end, S.cancel)
    end
    N.wait(label, function(cb)
        local fetch = dictionary and S.dictionaries or S.commentaries
        fetch(ctx, ctx.state.offline, cb)
    end, function(modules)
        local items = {}
        for _, module in ipairs(modules) do
            local item = {label=module.name, detail=module.language .. " • " .. module.id,
                          run=function() open(module) end}
            if module.id == selected then table.insert(items, 1, item)
            else items[#items+1] = item end
        end
        N.menu(label, subject, items)
    end, S.cancel)
end

function M.dictionary(ctx, verse)
    local items = {{label=T("Search"), detail=T("Word") .. " • G… / H…", run=function()
        N.ask(T("Dictionary"), "", 192, function(term) choose(ctx, term) end)
    end}}
    for _, code in ipairs(verse.strongs or {}) do
        items[#items+1] = {label=code, run=function() choose(ctx, code) end}
    end
    local used = {}
    for word in verse.text:gmatch("[^%s%p]+") do
        if not used[word:lower()] and #word <= 192 then
            used[word:lower()] = true
            items[#items+1] = {label=word, run=function() choose(ctx, word) end}
        end
        if #items >= 150 then break end
    end
    N.menu(T("Dictionary"), T("Verse {verse}", {verse=verse.id}), items)
end

function M.comment(ctx, ref)
    choose(ctx, nil, ref)
end

return M
