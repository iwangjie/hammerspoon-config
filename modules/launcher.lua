hs.fnutils.each(applist, function(entry)
    hs.hotkey.bind(launcherHotkey, entry.shortcut, entry.appname, function()
        if (entry.appname == "WeChat" or entry.appname == "微信")
            and wechatPrivacy and wechatPrivacy.isProtected
            and wechatPrivacy.isProtected() then
            if not (wechatPrivacy.handleBlockedLaunch and wechatPrivacy.handleBlockedLaunch()) then
                return
            end
        end
        hs.application.launchOrFocus(entry.appname)
    end)
end)
