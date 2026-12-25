-- A reader owns one current search, independent of the navigation stack.
-- Never retain menus, callbacks or an unbounded history of verse text.
local Jobs = require("domain.jobs")
local Online = require("domain.online_search")
local Session = {}
Session.__index = Session
local FILE = "search-v1.json"
local CACHE_SIZE = 3
local current

function Session:invalidate()
    self.pages, self.position, self.reopen = {}, nil, false
end

-- Save only the current phrase, filters and online position. Reopening the
-- app must never submit a stored query until the user goes to Search.
function Session:save()
    if self.query == "" then return end
    local data = self.ctx.json:encode({
        tr=self.tr, query=self.query, options=self.options, names=self.names,
        position=self.position, reopen=self.reopen,
    })
    if data and data ~= self.saved and self.ctx.storage:write(FILE,data) then self.saved = data end
end

local function restore(ctx)
    local data = ctx.storage:read(FILE)
    local row = data and ctx.json:decode(data)
    if type(row) ~= "table" or type(row.query) ~= "string" or #row.query > 256
        or not Online.valid(row.tr,row.query,0,row.options) then return end
    local p = row.position
    if type(p) ~= "table" or math.type(p.offset) ~= "integer" or p.offset < 0 or p.offset > 10000
        or math.type(p.index) ~= "integer" or p.index < 1 or p.index > 100
        or math.type(p.limit) ~= "integer" or p.limit < 1 or p.limit > 100
        or (p.sha and type(p.sha) ~= "string") then row.position = nil end
    if type(row.names) ~= "table" then row.names = {} end
    for i,name in ipairs(row.names) do
        if i > 2 or type(name) ~= "string" then row.names = {}; break end
    end
    row.options.sha = nil
    -- Keep the serialized fields separate from methods and runtime caches.
    return {tr=row.tr,query=row.query,options=row.options,names=row.names,
        position=row.position,reopen=row.reopen == true,saved=data}
end

function Session.get(ctx,tr)
    if not current or current.ctx ~= ctx then
        local state = restore(ctx) or {query="",options={},names={}}
        current = setmetatable(state,Session)
        current.ctx, current.pages = ctx, {}
    end
    local self = current
    if self.tr ~= tr then
        -- The book IDs and phrase remain useful, but cached hits and book
        -- captions belong to the old language.
        self.tr, self.names = tr, {}
        self:invalidate()
    end
    if self.offline ~= nil and self.offline ~= (ctx.state.offline == true) then self:invalidate() end
    self.offline = ctx.state.offline == true
    return self
end

function Session:clear()
    self.query, self.options, self.names, self.saved = "", {}, {}, nil
    self:invalidate()
    return self.ctx.storage:remove(FILE)
end

function Session:select(index)
    self.reopen = true
    self.pages[1].index = index
    if self.position then self.position.index = index end
    self:save()
end

-- Pages are most-recent first. Consecutive requests use the actual count
-- returned, even when the server or the response size reduces the limit.
local function remember(self,page)
    local prior = self.pages[1]
    if prior and (prior.localOnly ~= page.localOnly or prior.sha ~= page.sha) then self.pages = {} end
    table.insert(self.pages,1,page)
    self.pages[CACHE_SIZE+1] = nil
end

local function cached(self,direction,offset)
    for i,page in ipairs(self.pages) do
        if direction < 0 and page.offset+#page.rows == offset
            or direction >= 0 and page.offset == offset then
            table.remove(self.pages,i)
            return page
        end
    end
end

function Session:load(direction,capacity,starter,done,progress)
    local page, pos = self.pages[1], self.position
    local offset = page and page.offset or pos and pos.offset or 0
    if direction > 0 then offset = offset+#page.rows end
    local function show(result,err)
        if not result then return done(nil,err) end
        local index = 1
        if direction == 0 and result.offset == offset then index = page and page.index or pos and pos.index or 1
        elseif direction < 0 then index = #result.rows end
        result.index = math.max(1,math.min(index,#result.rows))
        remember(self,result)
        self.position = not result.localOnly and {
            offset=result.offset,sha=result.sha,index=result.index,limit=result.limit,
        } or nil
        self.reopen = true
        self:save()
        done(result)
    end

    local hit = cached(self,direction,offset)
    if hit then return show(hit) end

    -- Freeze the batch size for this search. A rotation affects layout, not
    -- the offsets of adjacent batches or a user-selected Results / Page.
    local request = {}
    for key,value in pairs(self.options) do request[key] = value end
    request.limit = page and page.limit or pos and pos.limit or request.limit or capacity

    local function card()
        -- The service and the local matcher can have different orderings.
        -- Losing connectivity partway through starts a fresh local list.
        local cursor, start = nil, 0
        if page and page.localOnly then
            cursor = page.rows[direction < 0 and 1 or #page.rows]
            start = offset
        end
        Jobs.search(self.ctx,self.tr,self.query,starter,function(rows,err)
            if not rows then return done(nil,err) end
            local reverse = cursor and direction < 0
            if reverse then start = math.max(0,start-#rows) end
            show({rows=rows,offset=start,more=reverse or rows.more,localOnly=true,limit=request.limit})
        end,progress,request,cursor,cursor and direction < 0)
    end
    if self.offline or (page and page.localOnly) then return card() end

    -- Only a deliberate request wakes the radio. A sleeping radio alone
    -- does not establish whether a saved network is within reach.
    request.sha = pos and pos.sha
    if direction < 0 then offset = math.max(0,offset-request.limit) end
    Jobs.online(self.ctx,self.tr,self.query,offset,function(result,err,disconnected)
        if disconnected then return card() end
        show(result,err)
    end,request)
end

return Session
