-- Exercise the reader-facing API using the public Bookmarks v1 document shapes.
package.path = "app/?.lua;" .. package.path
local Topics = require("domain.topics")
local ctx = require("tests.support").new()
local clock = {valid=true, epoch_sec=1798000000}
function ctx.clock:now() return clock end
local root = "https://bookmarks.getbible.net/v1/"
local function respond(path, value)
    ctx.responses[root .. path .. ".json"] = assert(ctx.json:encode(value))
end
local function get(lang, offline, refresh)
    local result
    Topics.get(ctx, lang, offline, function(rows, err, cached)
        assert(not result, "Callback ran more than once")
        result = {rows, err, cached}
    end, refresh)
    ctx:drain()
    return table.unpack(assert(result), 1, 3)
end

local index = {schema_version=1, catalog_version=2, checksum=string.rep("1", 64),
    counts={topics=2, verses=3, locales=4}, locales={"af","en","fr","zh-hant"}}
local catalog = {schema_version=1, topics={
    {id="adultery", name="Adultery", verses={{2,20,14},{3,18,20}}},
    {id="baptism", name="Baptism", verses={{40,3,16}}}
}}
local af = {schema_version=1, locale="af", topics={adultery="Owerspel"}}
respond("index", index)
respond("catalog", catalog)
respond("locales/af", af)
assert(ctx.storage:write("personal-v1.json", "private"))
assert(not Topics.cached(ctx) and not get("af", true) and ctx.requests == 0)

local rows, err, cached = get("af")
assert(not err and not cached and #rows == 2)
assert(ctx.requests == 3 and ctx.urls[1] == root .. "index.json"
    and ctx.urls[2] == root .. "catalog.json" and ctx.urls[3] == root .. "locales/af.json")
assert(rows[1].name == "Baptism" and rows[2].name == "Owerspel")
assert(rows[2].id == "adultery" and rows[2].english == "Adultery")
assert(table.concat(rows[2].verses[2], "/") == "3/18/20")
local read = ctx.storage.read
function ctx.storage:read() error("Checking download status should not read the catalogue") end
assert(Topics.cached(ctx))
ctx.storage.read = read
rows, err, cached = get("en", true, true)
assert(cached and not err and rows[1].name == "Adultery")
assert(get("af",true)[2].name == "Owerspel" and get("xx")[1].name == "Adultery")
assert(ctx.requests == 3)
rows, err, cached = get("af", false, true)
assert(cached and not err and ctx.requests == 4 and ctx.urls[4] == root .. "index.json")

-- Fetch only the additional locale, retaining earlier translations offline.
respond("locales/zh-hant", {schema_version=1, locale="zh-hant", topics={baptism="洗禮"}})
assert(get("zh-Hant")[2].name == "洗禮" and ctx.requests == 5)
assert(get("fr")[1].name == "Adultery" and ctx.requests == 6)
assert(get("af",true)[2].name == "Owerspel" and ctx.requests == 6)

-- A weekly online check reads the small index only. A failed request leaves
-- the last successful check intact and the next opening can retry.
local week = 7 * 86400
clock.epoch_sec = clock.epoch_sec + week - 1
assert(get("af")[2].name == "Owerspel" and ctx.requests == 6)
clock.epoch_sec = clock.epoch_sec + 1
assert(get("af", true) and ctx.requests == 6)
clock.valid = false
assert(get("af") and ctx.requests == 6)
clock.valid = true
ctx.device = {radios=function() return {wifi_connected=false} end}
assert(get("af")[2].name == "Owerspel" and ctx.requests == 6)
ctx.device = nil
ctx.responses[root.."index.json"] = {ok=false, err="timeout"}
rows, err, cached = get("af")
assert(cached and not err and rows[2].name == "Owerspel" and ctx.requests == 7)
respond("index", index)
rows, err, cached = get("af")
assert(cached and not err and ctx.requests == 8 and ctx.urls[8] == root.."index.json")
package.loaded["domain.topics"] = nil
Topics = require("domain.topics")
assert(get("af") and ctx.requests == 8)

-- Never replace a good snapshot with a truncated update, invalid coordinates,
-- an unrelated locale or a partial private write.
index.checksum, index.catalog_version = string.rep("2",64), 3
respond("index", index)
local function failedUpdate()
    rows, err, cached = get("af", false, true)
    assert(err and rows)
    assert(get("af",true)[2].name == "Owerspel")
end
ctx.responses[root .. "catalog.json"] = {ok=true, status=200, body="{}", bytes=50}
failedUpdate()
catalog.topics[1].verses[1][1] = 0
respond("catalog", catalog)
failedUpdate()
catalog.topics[1].verses[1][1] = 2
respond("catalog", catalog)
respond("locales/af", {schema_version=1,locale="fr",topics={adultery="Adultère"}})
failedUpdate()
af.topics.baptism = "Doop"
respond("locales/af", af)
ctx.storage.failWrite = true
failedUpdate()
ctx.storage.failWrite = nil
local before = ctx.requests
Topics.get(ctx, "af", false, function() error("Cancelled callback") end, true)
assert(ctx:tick())
Topics.cancel()
ctx:drain()
assert(ctx.requests == before + 2 and get("af",true)[1].name == "Baptism")
clock.epoch_sec = clock.epoch_sec + week
before = ctx.requests
rows, err, cached = get("af")
assert(not cached and not err and rows[1].name == "Doop")
assert(ctx.requests == before + 3 and get("af") and ctx.requests == before + 3)
assert(get("af",true)[1].name == "Doop" and get("zh-Hant",true)[2].name == "洗禮")
assert(Topics.remove(ctx) and not Topics.cached(ctx))
assert(not get("af", true) and ctx.storage:read("personal-v1.json") == "private")
assert(get("fr")[1].name == "Adultery" and Topics.cached(ctx))
print("Bookmark catalogue, locale fallback, offline storage, safe refresh and cancellation passed")
