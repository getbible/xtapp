-- A list owns one short-lived page of verse text. The topic itself contains
-- only coordinates. Reopening it in a different Bible cannot reuse old text.
local Api = require("domain.api")
local Bible = require("domain.bible")
local Edition = require("domain.edition")
local N = require("navigation")
local T = require("domain.i18n").t
local Passages = {}
Passages.__index = Passages
local ROOT = "https://query.getbible.net/v2/"

local function label(p)
    return p.name .. " " .. p.ch .. ":" .. p.v
end

local function show(item, name, text)
    if name and name ~= "" then item.ref.name = name end
    item.label, item.detail = label(item.ref), text
end

local function render(item, chapter)
    for _,v in ipairs(chapter.verses) do
        if type(v) == "table" and (v.id or v.verse) == item.ref.v
            and type(v.text) == "string" and v.text:find("%S") then
            return show(item,chapter.name,v.text)
        end
    end
    show(item,chapter.name,T("No results"))
end

function Passages.new(ctx, reader, page)
    local self = setmetatable({ctx=ctx,reader=reader,page=page},Passages)
    page.detailLines = 3
    page.onVisible = function(first,last) self:visible(first,last) end
    page.onHide = function() self:cancel() end
    return self
end

function Passages:cancel()
    if self.job then self.job:cancel() end
    if N.background == self.stop then N.background = nil end
    self.job,self.stop,self.remaining = nil,nil,nil
    self.first,self.last = nil,nil
end

-- Keep the row height constant while the response is in flight. A fast
-- swipe cancels the previous page before it consumes the only HTTP slot.
function Passages:visible(first,last)
    if first == self.first and last == self.last then return end
    N.stopBackground()
    self:cancel()
    self.first,self.last = first,last
    for _,item in ipairs(self.pending or {}) do item.detail = nil end
    self.pending = {}
    for i=first,last do
        local item = self.page.items[i]
        if item.ref then self.pending[#self.pending+1] = item end
    end
    local function stop() self:cancel() end
    self.stop,N.background = stop,stop
    self.job = self.ctx:after(1,function()
        if self.stop == stop then self:load() end
    end)
    if not self.job then self:finish(T("Try again")) end
end

-- A failed single-verse retry must also settle the rest of the queue.
-- Only pending rows change. Already resolved Scripture remains readable.
function Passages:finish(message)
    if message then
        for _,item in ipairs(self.pending) do
            if not item.resolved then show(item,nil,message) end
        end
    end
    if N.background == self.stop then N.background = nil end
    self.job,self.stop,self.remaining = nil,nil,nil
    self.ctx:invalidate()
end

-- Query accepts numeric book IDs followed by a space and chapter:verse.
-- Only coordinates and the edition leave the reader, never topic names.
function Passages:query(items, retries)
    local ctx,tr,token = self.ctx,self.reader.tr,self.stop
    if #items == 0 then return self:finish() end
    if ctx.state.offline or not ctx.net or not Edition.supported(tr) then
        return self:finish(T("Unavailable offline"))
    end
    local refs = {}
    for i,item in ipairs(items) do
        local p = item.ref
        refs[i] = p.book .. "%20" .. p.ch .. "%3A" .. p.v
    end
    local url = ROOT .. tr .. "/" .. table.concat(refs,"%3B")
    local function receive(_,res)
        if self.stop ~= token then return end
        -- Query rejects the entire batch if one book is absent in this
        -- edition. Isolate that reference without losing its neighbours.
        if res.status == 404 and #items > 1 then
            return self:nextItem(items)
        end
        if res.err == "no_network" then return self:finish(T("Unavailable offline")) end
        local data = res.ok and res.status == 200 and not res.err and type(res.body) == "string"
            and ctx.json:decode(res.body)
        if res.status ~= 404 and type(data) ~= "table" then return self:finish(T("Download failed")) end
        for _,item in ipairs(items) do
            local p = item.ref
            local row = data and data[tr.."_"..p.book.."_"..p.ch]
            if type(row) == "table" and row.abbreviation == tr and tostring(row.book_nr) == p.book
                and row.chapter == p.ch and type(row.book_name) == "string" and type(row.verses) == "table" then
                render(item,{name=row.book_name,verses=row.verses})
            else
                show(item,nil,T("No results"))
            end
            item.resolved = true
        end
        if self.remaining then return self:nextItem(self.remaining) end
        self:finish()
    end
    local handle,err = Api.request(ctx, {url=url,timeout_ms=30000},receive)
    if not handle and err == "busy" and (retries or 0)<8 then
        handle = ctx:after(200,function()
            if self.stop == token then self:query(items,(retries or 0)+1) end
        end)
    end
    self.job = handle
    if not handle then self:finish(T("Unavailable offline")) end
end

function Passages:nextItem(items)
    local nextItem = table.remove(items,1)
    self.remaining = items
    if not nextItem then return self:finish() end
    self:query({nextItem})
end

-- Card reads complete synchronously. Hold just one chapter while resolving
-- adjacent rows, and never request a verse already available on the device.
function Passages:chapter(book,ch)
    local reader,ctx = self.reader,self.ctx
    if book == reader.book and ch == reader.ch then
        return {name=reader.name,verses=reader.verses}
    end
    local chapter
    Bible.verses(ctx,reader.tr,book,ch,true,function(rows)
        if rows and rows[1] then chapter = {name=rows[1].bookName,verses=rows} end
    end)
    if not chapter and reader.tr=="kjv" and book=="43" and ch==3 then
        chapter = {name="John",verses=ctx.json:decode(ctx.package:read("john3.json"))}
    end
    return chapter
end

function Passages:load()
    if self.ctx.budget then self.ctx.budget:extend() end
    local missing,book,ch,chapter = {}
    for _,item in ipairs(self.pending) do
        local p = item.ref
        if book ~= p.book or ch ~= p.ch then
            book,ch = p.book,p.ch
            chapter = self:chapter(book,ch)
        end
        item.resolved = chapter ~= nil
        if chapter then
            render(item,chapter)
        else
            item.detail = T("Loading") .. "…"
            missing[#missing+1] = item
        end
    end
    if #missing < #self.pending and #missing > 0 then self.ctx:invalidate() end
    self:query(missing)
end

return Passages
