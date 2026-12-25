-- Exercise the card reader through v2 chapter downloads and a fresh session.
package.path = "app/?.lua;" .. package.path
local Support = require("tests.support")
local B = require("domain.bible")
local ctx = Support.new()
local tr = "sample"
local function save(book, name, chapter, texts)
    local doc = {translation="Sample", abbreviation=tr, lang="en", language="English",
        direction="LTR", encoding="UTF-8", book_nr=book, book_name=name,
        chapter=chapter, name=name.." "..chapter, verses={}}
    for i, text in ipairs(texts) do
        doc.verses[i] = {chapter=chapter, verse=i, name=doc.name..":"..i, text=text}
    end
    local url = "https://api.getbible.net/v2/"..tr.."/"..book.."/"..chapter..".json"
    ctx.responses[url] = assert(ctx.json:encode(doc))
    local saved
    B.verses(ctx,tr,tostring(book),chapter,false,function(rows, err, cached)
        assert(rows and not err and not cached, err)
        saved = #rows
    end)
    ctx:drain()
    assert(saved == #texts)
end

-- Direct lookups can arrive out of order, without a book or chapter list.
save(69,"Tobit",1,{"Love love love love", "Love and wisdom"})
save(66,"Revelation",1,{"Love"})
save(40,"Matthew",1,{"Love love", "Love hope", "love love love", "beloved"})
save(39,"Malachi",1,{"Love love"})
save(1,"Genesis",2,{"Love wisdom"})
save(1,"Genesis",1,{"Love light", "love love love", "Love", "Hope"})
local many = {}
for i = 1, 101 do many[i] = "Seed "..i end
save(19,"Psalms",119,many)
assert(B.downloaded(ctx,tr) == 7 and ctx.requests == 7)

local files = ctx.files
ctx = Support.new()
ctx.files = files
function ctx.net:request() error("A saved search attempted to go online") end
package.loaded["domain.bible"] = nil
local J = require("domain.jobs")
local function page(query, options, after, reverse)
    local result
    J.search(ctx,tr,query,nil,function(rows, err)
        assert(rows and not err and not result, err)
        result = rows
    end,function() end,options,after,reverse)
    ctx:drain()
    return assert(result)
end

-- Check both the page boundary and final order, including ties on adjacent
-- pages. A repeated cursor must fail instead of looping forever.
local function expect(options, expected)
    local seen, keys, cursor, batches = {}, {}, nil, {}
    repeat
        local rows = page("love",options,cursor)
        batches[#batches+1] = rows
        if rows.more then assert(#rows == (options.limit or 100)) end
        for _, row in ipairs(rows) do
            local key = row.book.."/"..row.ch.."/"..row.v
            assert(not seen[key], "Duplicate result "..key)
            seen[key], keys[#keys+1] = true, key
            if row.book == "69" then assert(row.name == "Tobit") end
            if options.sort == "relevance" and cursor then assert(row.score <= cursor.score) end
            cursor = row
        end
    until not rows.more
    local actual = table.concat(keys," ")
    assert(actual == expected, "Unexpected search order "..actual)
    -- Walk back through ties and chapter boundaries after page eviction.
    for i=#batches,2,-1 do
        local previous = page("love",options,batches[i][1],true)
        assert(#previous == #batches[i-1])
        for j,row in ipairs(previous) do
            local wanted = batches[i-1][j]
            assert(row.book == wanted.book and row.ch == wanted.ch and row.v == wanted.v)
        end
    end
end

local ot = "1/1/1 1/1/2 1/1/3 1/2/1 39/1/1"
local nt = "40/1/1 40/1/2 40/1/3 66/1/1"
local extra = "69/1/1 69/1/2"
expect({limit=2}, ot.." "..nt.." "..extra)
expect({scope="old_testament",limit=1},ot)
expect({scope="new_testament",limit=2},nt)
expect({scope="deuterocanon",limit=2},extra)
expect({scope="new_testament",books={"1","40","69"},exclude={"hope"}}, "40/1/1 40/1/3")
expect({books={"69","1"},exclude={"wisdom","light"},limit=2}, "1/1/2 1/1/3 69/1/1")
expect({scope="old_testament",books={"40","69"}}, "")
expect({sort="relevance",limit=2},
    "69/1/1 1/1/2 40/1/3 39/1/1 40/1/1 1/1/1 1/1/3 1/2/1 40/1/2 66/1/1 69/1/2")
expect({sort="relevance",limit=1,books={"40","69"},exclude={"wisdom","hope"}},
    "69/1/1 40/1/3 40/1/1")

local first = page("seed")
assert(#first == 100 and first.more and first[100].v == 100)
local last = page("seed",nil,first[100])
assert(#last == 1 and not last.more and last[1].text == "Seed 101")
J.search(ctx,tr,"love",nil,function() error("Cancelled search returned") end,function() end)
assert(ctx:tick())
J.cancel()
ctx:drain()
assert(ctx.requests == 0)
print("Card search after restart, scopes, exclusions, ranking, pagination and cancellation passed")
