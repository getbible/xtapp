-- Network permission can exist while Wi-Fi is off. Never reconnect just
-- to check revisions or refresh the foreground sleep-screen cache.
return function(ctx)
    if not ctx.net then return false end
    if not ctx.device or not ctx.device.radios then return true end
    local radios = ctx.device:radios()
    return radios and radios.wifi_connected == true
end
