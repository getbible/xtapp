-- Give the GetBible APIs a stable client name, without any device or user ID.
-- Font files and the daily reference feed use GitHub directly.
local Api = {userAgent = "XTAppGetBible/1.0"}
local hosts = {}

function Api.request(ctx, options, receive)
    local origin = options.url:match("^https://([^/]+)")
    if hosts[origin] == false then return ctx.net:request(options,receive) end

    -- Keep the original headers intact for retries, ranges and POST searches.
    local tagged = {}
    for key,value in pairs(options) do tagged[key] = value end
    tagged.headers = {["User-Agent"]=Api.userAgent}
    for key,value in pairs(options.headers or {}) do tagged.headers[key] = value end
    if hosts[origin] then return ctx.net:request(tagged,receive) end

    -- A browser preview can reject the header before the server responds.
    -- Only probe once per origin and session. Never retry a server response,
    -- an offline request or a failed card write to change the user agent.
    local job,err
    job,err = ctx.net:request(tagged,function(host,reply)
        if reply.ok then
            hosts[origin] = true
        elseif reply.status == 0 and reply.err == "io_error" and not reply.saved then
            hosts[origin] = true
            local retry = ctx.net:request(options,function(context,result)
                if result.ok then hosts[origin] = false end
                receive(context,result)
            end)
            if retry then job = retry; return end
        end
        receive(host,reply)
    end)
    if not job then
        if err == "invalid_argument" then
            hosts[origin] = false
            return ctx.net:request(options,receive)
        end
        return nil,err
    end
    -- Back cancels whichever request currently owns the network slot.
    return {cancel=function() job:cancel() end}
end

return Api
