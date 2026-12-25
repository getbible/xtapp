-- Reading the translation list must not request any Bible or license data.
package.path = "app/?.lua;" .. package.path
local Bible = require("domain.bible")
local ctx = require("tests.support").new()
local root = "https://api.getbible.net/v2/"
local list, fallback = root .. "translations.txt", root .. "translations.json"
local header = "#\tlanguage\ttranslation\tabbreviation\tdirection\tfilename\tsha\n"
ctx.responses[list] = header .. "1\tEnglish\tSample\tab\tLTR\tab\taabbcc\n2\tEnglish\tAnother\tcd\tLTR\tcd\tabcdef"

local function run(start)
    local result
    start(function(...)
        assert(not result, "Duplicate callback")
        result = table.pack(...)
    end)
    ctx:drain()
    assert(result and not ctx.files:exists("gb-v2-download.tmp"))
    return table.unpack(result, 1, result.n)
end
local function translations(offline, refresh)
    return run(function(done) Bible.translations(ctx, offline, done, refresh) end)
end
local function read(t, offline)
    return run(function(done) Bible.notice(ctx, t, offline, done) end)
end

local previous = '[{"id":"old","name":"Old","language":"English","license":"Legacy text"}]'
ctx.files.data["gb-v3-catalog.json"] = previous
local old = translations(true)
assert(old[1].id == "old" and not old[1].license and ctx.requests == 0)
local rows = translations(false)
local ab = rows[2]
assert(ab.id == "ab" and ab.sha == "aabbcc" and not ab.license and not ab.about)
assert(ctx.requests == 1 and ctx.urls[1] == list)
assert(ctx.files.data["gb-v3-catalog.json"] == previous)
assert(not ctx.files.data["gb-v2-catalog.json"]:find("license"))
ctx.responses[list] = header .. "1\tEnglish\tBroken\t../bad\tLTR\tab\tabcdef\n"
assert(not translations(false, true))
assert(translations(true)[2].sha == ab.sha)
assert(not read(ab, true) and not read({id="../bad"}, false) and ctx.requests == 2)

local request = ctx.net.request
function ctx.net:request(opts, cb)
    assert(opts.timeout_ms <= 8000)
    if opts.url == fallback then
        assert(opts.save.to == "files" and not opts.headers.Range)
    else
        assert(opts.url == root .. "ab.json" and not opts.save)
        assert(opts.headers.Range == "bytes=-16384" and opts.headers["Accept-Encoding"] == "identity")
    end
    return request(self, opts, cb)
end
local url = root .. "ab.json"
local body = [=[...]}],
  "distribution_lcsh":"Bible.English","distribution_abbreviation":"Other",
  "distribution_license":"Permission granted","distribution_about":"Rights\\par Holder © 2000",
  "distribution_source":"Source","distribution_version":"2.1","distribution_version_date":"2023-12-27",
  "distribution_history":{"ignore":"not part of notice"}}]=]
body = ("x"):rep(16384 - #body) .. body
local function partial()
    return {ok=true, status=206, body=body, bytes=#body,
        headers={["content-range"]="bytes 1000-17383/17384"}}
end
ctx.responses[url] = partial()
local row, err, cached = read(ab, false)
assert(row and not err and not cached and row.license == "Permission granted")
assert(row.about == "Rights\\par Holder © 2000" and row.source == "Source")
assert(row.version == "2.1" and row.date == "2023-12-27" and not row.history)
assert(ctx.requests == 3)
local saved, _, hit = read(ab, true)
assert(hit and saved.about == row.about and read(ab, false).date == row.date)
local fresh = {id=ab.id, sha="fedcba"}
local stale, _, onCard, previousVersion = read(fresh, true)
assert(onCard and previousVersion and stale.about == row.about and ctx.requests == 3)
ctx.device = {radios=function() return {wifi_connected=false} end}
assert(read(fresh, false).about == row.about and ctx.requests == 3)
ctx.device = nil

-- A server ignoring Range can also report a truncated in-memory body.
-- The fallback must skip an unrelated record larger than the JSON limit.
ctx.responses[url] = {status=200, ok=true, body=body, err="limit_exceeded"}
ctx.responses[fallback] = '{"cd":{"distribution_about":"' .. ("x"):rep(270000) .. '"},' ..
    '"ab":{"abbreviation":"ab","distribution_license":"","distribution_about":"Credit this edition"},' ..
    '"ef":{"distribution_license":"Unrelated"}}'
local newer, warning = read(fresh, false)
assert(not warning and newer.license == "" and newer.about == "Credit this edition")
assert(ctx.requests == 5 and ctx.urls[4] == url and ctx.urls[5] == fallback)
assert(read(fresh, true).about == newer.about and read(ab, true).about == newer.about)
assert(not read(rows[1], true) and ctx.requests == 5)
-- A timeout must not retry via the much larger catalogue or discard the
-- previous notice. A restart must still find that notice by edition ID.
ctx.responses[url] = {ok=false, err="timeout"}
local retained, problem, hit, previousVersion = read(ab, false)
assert(hit and previousVersion and retained.about == newer.about and not problem and ctx.requests == 6)
package.loaded["domain.bible"] = nil
Bible = require("domain.bible")
assert(read(fresh,true).about == newer.about and read(ab,true).about == newer.about)
for name, value in pairs(ctx.files.data) do
    assert(#value < 1000 and not value:find("Unrelated") and not value:find("distribution_history"), name)
end
assert(Bible.remove(ctx, "ab") and not read(fresh, true))

-- Neither invalid byte ranges nor changed JSON shapes can be mistaken
-- for a matching record. A failed fallback must leave no notice behind.
local wrong, encoded, changed = partial(), partial(), partial()
wrong.headers["content-range"] = "bytes 0-16383/17384"
encoded.headers["content-encoding"] = "gzip"
changed.body = body:gsub("distribution_lcsh", "distribution_XXXX")
ctx.responses[fallback] = '{"ab":{"abbreviation":"cd","distribution_license":"Wrong edition"}}'
for _, response in ipairs({wrong, encoded, changed}) do
    local before = ctx.requests
    ctx.responses[url] = response
    local failed, why = read(ab, false)
    assert(not failed and why and ctx.requests == before + 2 and not read(ab, true))
end
local function cancelled() error("Cancelled request returned") end
Bible.notice(ctx, ab, false, cancelled)
Bible.cancel()
ctx:drain()
ctx.responses[fallback] = '{"cd":{"skip":"' .. ("a"):rep(100000) .. '"},"ab":{"abbreviation":"ab"}}'
Bible.notice(ctx, ab, false, cancelled)
while not ctx.files:exists("gb-v2-download.tmp") do assert(ctx:tick()) end
Bible.cancel()
ctx:drain()
assert(not ctx.files:exists("gb-v2-download.tmp") and not read(ab, true))
ctx.responses[url], ctx.files.failWrite = partial(), true
local unsaved, failure = read(ab, false)
assert(unsaved.about == row.about and failure:find("io_error") and not read(ab, true))
print("Compact catalogue, on-demand notices, range validation, fallback, offline cache and cancellation passed")
