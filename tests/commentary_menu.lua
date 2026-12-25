-- Drive the real catalogue, reader menus and key/touch handlers. Pause the
-- transfer at each book boundary to exercise Back and a failed second item.
package.path = "app/?.lua;" .. package.path
local saved = {old={complete=true,books=2,total=2}}
local started, current, cancelled = {}, nil, 0
local Store = {}
function Store.status(_,id) return saved[id] end
function Store.remove(_,id) saved[id] = nil; return true end
function Store.download(_,module,done,progress,reuse,retain)
    assert(not current,"Parallel downloads")
    started[#started+1] = module.id
    current = {module=module,done=done,progress=progress,reuse=reuse,retain=retain}
    progress(1,module.book_count)
end
function Store.cancel()
    cancelled = cancelled+1
    current = nil
end
package.loaded["domain.commentary_store"] = Store
dofile("app/index.lua")
local ctx,g = require("tests.support").new()
local labels, textBox = {},g.text_box
function g:text_box(x,y,w,h,text,opts)
    labels[text] = {x=x+w//2,y=y+h//2,selected=opts.color==0}
    return textBox(self,x,y,w,h,text,opts)
end
local function draw(expected)
    ctx:drain()
    labels = {}
    on_draw(ctx,g)
    local visible = table.concat(g.texts,"\n")
    if expected then assert(visible:find(expected,1,true),"Missing "..expected.." in "..visible) end
    return visible
end
local function key(k,expected)
    assert(on_input(ctx,{type="key",key=k,phase=k=="back" and "up" or "down"}))
    return draw(expected)
end
local function tap(label,expected)
    local p = assert(labels[label],"Missing "..label.." in "..table.concat(g.texts," / "))
    assert(on_input(ctx,{type="pointer",phase="up",gesture="tap",x=p.x,y=p.y}))
    return draw(expected)
end
local function finish(err)
    local job = assert(current)
    current = nil
    if not err then
        local count = job.module.book_count
        saved[job.module.id] = {complete=true,books=count,total=count}
    end
    job.done(not err or nil,err)
end
local batch = "Download  •  Favorites"
ctx.responses["https://commentaries.getbible.net/v1/commentaries.json"] = ctx.json:encode({
    schema="getbible-commentaries-catalog-v1",module_count=4,commentaries={
        {id="other",name="Other",language="en",book_count=1,bytes=900000},
        {id="old",name="Saved",language="en",book_count=2,bytes=4000000},
        {id="tsk",name="Treasury",language="en",book_count=3,bytes=5500000},
        {id="new",name="New",language="en",book_count=1,bytes=2000000}
    }})
ctx.state.favoriteCommentaries = {old="Saved",tsk="Treasury"}
on_load(ctx)
draw("John 3")
key("ok","Commentary")
tap("Commentary","Treasury")
tap("Favorites","Add to favorites")
tap("New","★  New")
assert(ctx.state.favoriteCommentaries.new and #started==0)
assert(labels["★  New"].selected and labels["2  •  ~7.5 MB"])
tap(batch,"~7.5 MB")
key("ok","★  New") -- Cancel is initially selected.
assert(#started==0)
tap(batch)
tap("Confirm","Books  1/3")
assert(draw():find("1/2  Treasury",1,true))
assert(not current.reuse and current.retain)
current.progress(1,3,4,10)
draw("Chapters  4/10")
saved.tsk = {books=1,total=3,complete=false}
local late = current.done
key("back",batch)
late(true)
assert(not current and cancelled==1 and #started==1)
key("back","Downloads")
tap("Downloads","Books  1/3")
assert(labels["★  Treasury"].y < labels.Other.y)
tap(batch)
tap("Confirm")
finish()
draw("2/2  New")
assert(current.reuse and not current.retain)
finish("Download failed")
draw("Download failed")
key("back","1  •  ~2.0 MB")
tap(batch)
tap("Confirm")
assert(not current.reuse and not current.retain)
finish()
draw("Download complete")
key("back","Available offline")
assert(not labels[batch] and table.concat(started,",")=="tsk,tsk,new,new")
tap("★  Treasury","Refresh")
tap("Refresh","~5.5 MB")
tap("Confirm")
finish()
draw("Download complete")
key("back","Remove download")
key("back","Available offline")
tap("Other","~900 kB")
tap("Confirm")
finish()
draw("Download complete")
key("back","Other")
assert(saved.other.complete and not ctx.state.favoriteCommentaries.other)

-- An interrupted refresh must preserve the existing copy and ignore late responses.
tap("★  Saved","Refresh")
tap("Refresh")
tap("Confirm")
late = current.done
on_leave(ctx)
late(true)
assert(cancelled==2 and not current and saved.old.complete)

-- Classic reaches the same manager without connecting or opening a verse.
ctx.input.pointer = false
ctx.device = {radios=function() return {wifi_connected=false} end}
ctx.state.offline = true
on_load(ctx)
draw("John 3")
key("back","Books and chapters")
for _=1,6 do key("down") end
key("ok","Commentary")
for _=1,6 do key("down") end
key("ok","★  Saved")
assert(not labels[batch])
key("down")
key("ok","Remove download")
assert(not labels.Refresh)
key("ok","Confirm")
key("down")
key("ok","★  New")
assert(not saved.tsk and saved.new.complete and not labels["★  Treasury"])
assert(ctx.state.favoriteCommentaries.tsk and ctx.requests==1)
print("Commentary downloads, favorites queue, cancellation, partial retry and offline removal passed")
