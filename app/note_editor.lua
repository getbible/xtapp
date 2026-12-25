-- Keep the system input method for language support. Touch devices let
-- the app place controls above the keyboard. Classic takes over the entire
-- display for typing, so the note and both actions share one screen there.
local N = require("navigation")
local View = require("view")
local T = require("domain.i18n").t
local Editor = {}
Editor.__index = Editor
local LIMIT = 256

function Editor:close()
    if self.input then
        self.draft = self.input:close() or self.draft
        self.input = nil
    end
end

-- A failed storage write opens an error page. Keep the user's draft and
-- reopen the keyboard only when the error has been dismissed.
function Editor:commit(value)
    if self.save(value) then return end
    if self.page.field then
        self.page.onReturn = function()
            self.page.onReturn = nil
            self:dock()
        end
    else
        self.page.text = self.draft
    end
end

function Editor:remove()
    self:close()
    N.confirm(T("Delete note"),self.reference,function()
        self:commit(nil)
    end,function()
        if self.page.field then self:dock() end
    end)
end

function Editor:accept(text)
    local trimmed = text:match("^%s*(.-)%s*$")
    if trimmed == "" then return self:remove() end
    self.draft = text
    self:commit(trimmed)
end

function Editor:dock()
    local page,ctx = self.page,self.ctx
    page.bytes = #self.draft
    local input,err = ctx.input:edit({
        rect=page.field,text=self.draft,max_chars=LIMIT,multiline=true,enter="save",
        on_change=function(_,value)
            -- The docked keyboard counts code points. Preserve the same
            -- UTF-8 byte limit as the full-screen editor on Classic.
            if #value > LIMIT then return self.input:set_text(self.draft) end
            self.draft,page.bytes = value,#value
            ctx:invalidate()
        end,
        on_end=function(_,value,how)
            self.input = nil
            if how ~= "enter" then return N.back() end
            if #value > LIMIT then return self:dock() end
            self:accept(value)
        end
    })
    if not input then
        N.back()
        return N.error(err)
    end
    self.input = input
end

function Editor.open(ctx,reference,note,save)
    local self = setmetatable({ctx=ctx,reference=reference,draft=note,save=save},Editor)
    local remove = {label=T("Delete note"),run=function() self:remove() end}
    local page = N.text(T("Edit note"),reference,note)
    self.page = page
    page.field = View.noteArea(ctx)
    if page.field then
        page.action = remove
        page.cancel = function() self:close() end
        self:dock()
    else
        page.action = {label=T("Edit note"),alternate=remove,run=function()
            N.ask(T("Edit note"),self.draft,LIMIT,function(value) self:accept(value) end,true)
        end}
    end
end

return Editor
