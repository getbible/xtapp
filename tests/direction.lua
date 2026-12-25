-- Keep the v2 translations.txt column order. The service direction is
-- authoritative even for an edition absent from the packaged language map.
package.path = "app/?.lua;" .. package.path
local Catalogue = require("domain.catalogue")
local Bible = require("domain.bible")
local Support = require("tests.support")
local url = "https://api.getbible.net/v2/translations.txt"
local index = [[#	language	translation	abbreviation	direction	filename	sha
6	Arabic	Smith and Van Dyke	arabicsv	RTL	arabicsv	aa
23	Coptic	New Testament	coptic	LTR	coptic	bb
50	English	King James Version	kjv	LTR	kjv	cc
82	Coptic	Sahidic NT	sahidic	LTR	sahidic	dd
101	Unknown	Future edition	future	RTL	future	ee
102	Français	Édition révisée	revision	LTR	revision	ff
]]

local function check(rows)
    local names = {}
    for _,row in ipairs(rows) do names[row.id] = row.name end
    assert(not names.arabicsv and not names.future)
    assert(names.kjv and names.coptic and names.sahidic)
    assert(#rows == 4 and names.revision == "Édition révisée")
end

local function translations(ctx,offline,refresh)
    local result
    Bible.translations(ctx,offline,function(rows,err)
        assert(rows and not err,err)
        result = rows
    end,refresh)
    ctx:drain()
    return assert(result)
end

check(Catalogue.parse(index))

-- Earlier releases saved only the name, language, ID and hash. This card
-- must remain useful before the reader is able to refresh the catalogue.
local ctx = Support.new()
assert(ctx.files:write("gb-v2-catalog.json",ctx.json:encode({rows={
    {id="arabicsv",name="Smith and Van Dyke",language="Arabic",sha="aa"},
    {id="kjv",name="King James Version",language="English",sha="cc"},
}})))
local old = translations(ctx,true)
assert(#old == 1 and old[1].id == "kjv" and ctx.requests == 0)

ctx.responses[url] = index
check(translations(ctx,false,true))
assert(ctx.requests == 1 and ctx.urls[1] == url)

local cold = Support.new()
cold.files.data = ctx.files.data
check(translations(cold,true))
assert(cold.requests == 0)
print("Translation direction, legacy card, UTF-8 names and offline restart passed")

-- A previous version may have stored an RTL position, sleep favourite and
-- note. Neither startup path should request that Bible or erase personal data.
local prior, g = Support.new()
local favorite = {tr="arabicsv",text="نص",reference="يوحنا 3:16"}
local position = {tr="arabicsv",book="43",name="يوحنا",ch=3,v=16,note="My note"}
prior.state = {translation="arabicsv",last=position,offline=true,sleepMode="favorite",favorite=favorite}
local private = prior.json:encode({position})
assert(prior.storage:write("personal-v1.json",private))
local verse = require("domain.wallpaper").read(prior)
assert(verse.reference == "John 3:16" and not verse.favorite)
local function blocked(rows,err) assert(not rows and err) end
for _,id in ipairs({"aleppo","arabicsv","codex","dari","modernhebrew","peshitta"}) do
    Bible.books(prior,id,false,blocked)
    Bible.verses(prior,id,"43",3,false,blocked)
    Bible.bulk(prior,id,{{id="43"}},true,blocked)
    Bible.notice(prior,{id=id},false,blocked)
    assert(not require("domain.online_search").valid(id,"love",0,{}))
end

dofile("app/index.lua")
local function draw(key)
    if key then
        on_input(prior,{type="key",key=key,phase=key=="back" and "up" or "down"})
    end
    prior:drain()
    on_draw(prior,g)
    return table.concat(g.texts,"\n")
end
on_load(prior)
assert(draw():find("Nicodemus",1,true) and prior.state.translation == "kjv")
draw("back")
for _=2,6 do draw("down") end
assert(draw("ok"):find("My note",1,true))
draw("ok")
assert(draw("down"):find("KJV",1,true))
draw("ok")
on_leave()
assert(prior.state.last.tr == "kjv" and prior.state.last.v == 16)
assert(prior.requests == 0 and prior.storage:read("personal-v1.json") == private)
assert(prior.state.favorite == favorite)
print("Hidden edition restore, download guards, sleep fallback and note navigation passed")
