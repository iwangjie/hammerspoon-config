-- 微信隐私保护：仅在「外接显示器」或「会议共享屏幕」时拦截微信，普通参会不干预。
-- 支持 30 分钟临时放行（持久化到 hs.settings，重载不丢状态；放行期间状态栏显示倒计时）。
local alert = require "hs.alert"
local application = require "hs.application"
local menubar = require "hs.menubar"
local settings = require "hs.settings"
local timer = require "hs.timer"
local urlevent = require "hs.urlevent"
local windowFilter = require "hs.window.filter"

local module = {}

local weChatBundleIDs = {
    ["com.tencent.xinWeChat"] = true,
    ["com.tencent.flue.WeChatAppEx"] = true,
    ["com.tencent.xinWeChat.WeChatHelper"] = true,
}

local SNOOZE_SETTING_KEY = "wechatPrivacySnoozeUntil"
local DEFAULT_SNOOZE_MINUTES = 30
local UNLOCK_TAP_WINDOW = 3
local UNLOCK_TAP_COUNT = 3

local lastNotifyAt = 0
local recheckTimer
local snoozeUntil = 0
local snoozeExpireTimer
local snoozeWarnTimer
local menubarRefreshTimer
local snoozeMenubar
local blockedTapTimes = {}

local enforceWeChat

local function appsForBundleID(bundleID)
    return application.applicationsForBundleID(bundleID) or {}
end

local function isWeChatApp(app)
    if not app then return false end
    local bundleID = app:bundleID()
    return bundleID and weChatBundleIDs[bundleID] == true
end

local function rawProtected()
    local externalDisplay = displayPrivacy and displayPrivacy.isPresenting
    local screenSharing = meetingScreenShare and meetingScreenShare.isSharing
    return (externalDisplay == true) or (screenSharing == true)
end

function module.snoozeRemainingSeconds()
    local remaining = snoozeUntil - timer.secondsSinceEpoch()
    if remaining <= 0 then return 0 end
    return math.ceil(remaining)
end

function module.isSnoozed()
    return module.snoozeRemainingSeconds() > 0
end

function module.isProtected()
    return rawProtected() and not module.isSnoozed()
end

local function stopTimer(t)
    if t then t:stop() end
    return nil
end

local function destroyMenubar()
    menubarRefreshTimer = stopTimer(menubarRefreshTimer)
    if snoozeMenubar then
        snoozeMenubar:delete()
        snoozeMenubar = nil
    end
end

local function formatRemaining(seconds)
    if seconds <= 0 then return "0m" end
    if seconds < 60 then return "<1m" end
    return tostring(math.ceil(seconds / 60)) .. "m"
end

local function updateMenubar()
    local remaining = module.snoozeRemainingSeconds()
    if remaining <= 0 then
        destroyMenubar()
        return
    end

    if not snoozeMenubar then
        snoozeMenubar = menubar.new()
        if not snoozeMenubar then return end
    end

    local label = formatRemaining(remaining)
    snoozeMenubar:setTitle("微信放行 " .. label)
    snoozeMenubar:setTooltip("微信隐私保护已临时放行，剩余 " .. label)
    snoozeMenubar:setMenu(function()
        local rem = module.snoozeRemainingSeconds()
        return {
            { title = "临时放行中（剩余 " .. formatRemaining(rem) .. "）", disabled = true },
            { title = "-" },
            { title = "立即恢复保护", fn = function() module.clearSnooze(true) end },
            { title = "再延长 30 分钟", fn = function() module.snooze(30) end },
            { title = "改为 15 分钟", fn = function() module.snooze(15) end },
        }
    end)

    if not menubarRefreshTimer then
        menubarRefreshTimer = timer.doEvery(15, updateMenubar)
    end
end

local function scheduleSnoozeTimers()
    snoozeExpireTimer = stopTimer(snoozeExpireTimer)
    snoozeWarnTimer = stopTimer(snoozeWarnTimer)

    local remaining = snoozeUntil - timer.secondsSinceEpoch()
    if remaining <= 0 then
        snoozeUntil = 0
        settings.clear(SNOOZE_SETTING_KEY)
        destroyMenubar()
        return
    end

    if remaining > 60 then
        snoozeWarnTimer = timer.doAfter(remaining - 60, function()
            snoozeWarnTimer = nil
            if module.isSnoozed() and rawProtected() then
                hs.notify.new({
                    title = "HS Robot",
                    informativeText = "微信临时放行将在 1 分钟后结束。",
                    withdrawAfter = 8,
                }):send()
            end
        end)
    end

    snoozeExpireTimer = timer.doAfter(remaining, function()
        snoozeExpireTimer = nil
        snoozeWarnTimer = stopTimer(snoozeWarnTimer)
        snoozeUntil = 0
        settings.clear(SNOOZE_SETTING_KEY)
        destroyMenubar()
        hs.notify.new({
            title = "HS Robot",
            informativeText = "微信临时放行已到期，恢复隐私保护。",
            withdrawAfter = 6,
        }):send()
        enforceWeChat()
    end)

    updateMenubar()
end

function module.snooze(minutes, silent)
    local mins = tonumber(minutes) or DEFAULT_SNOOZE_MINUTES
    if mins <= 0 then
        module.clearSnooze(not silent)
        return
    end

    snoozeUntil = timer.secondsSinceEpoch() + mins * 60
    settings.set(SNOOZE_SETTING_KEY, snoozeUntil)
    blockedTapTimes = {}
    scheduleSnoozeTimers()

    if not silent then
        alert.show("已临时放行微信 " .. tostring(mins) .. " 分钟", 2)
    end
end

function module.clearSnooze(notify)
    snoozeExpireTimer = stopTimer(snoozeExpireTimer)
    snoozeWarnTimer = stopTimer(snoozeWarnTimer)
    snoozeUntil = 0
    settings.clear(SNOOZE_SETTING_KEY)
    blockedTapTimes = {}
    destroyMenubar()

    if notify then
        alert.show("已恢复微信隐私保护", 1.5)
    end
    enforceWeChat()
end

local function restoreSnooze()
    local saved = tonumber(settings.get(SNOOZE_SETTING_KEY))
    if not saved then return end

    if saved > timer.secondsSinceEpoch() then
        snoozeUntil = saved
        scheduleSnoozeTimers()
    else
        settings.clear(SNOOZE_SETTING_KEY)
    end
end

local function notifyBlocked()
    local now = timer.secondsSinceEpoch()
    if now - lastNotifyAt < 5 then return end

    lastNotifyAt = now
    hs.notify.new({
        title = "HS Robot",
        informativeText = "正在投屏或共享屏幕，已拦截微信。3 秒内连按 3 次 Option+W 可临时放行 30 分钟。",
        withdrawAfter = 8,
    }):send()
end

-- 供 launcher.lua 在 Option+W 被拦截时调用；返回 true 表示已解锁可放行打开微信
function module.handleBlockedLaunch()
    if not module.isProtected() then return true end

    local now = timer.secondsSinceEpoch()
    local recent = {}
    for _, ts in ipairs(blockedTapTimes) do
        if now - ts <= UNLOCK_TAP_WINDOW then
            table.insert(recent, ts)
        end
    end
    table.insert(recent, now)
    blockedTapTimes = recent

    local count = #blockedTapTimes
    if count >= UNLOCK_TAP_COUNT then
        module.snooze(DEFAULT_SNOOZE_MINUTES, false)
        return true
    end

    local left = UNLOCK_TAP_COUNT - count
    if count == 1 then
        notifyBlocked()
        alert.show("投屏/共享中已拦截微信（再按 " .. left .. " 次临时放行 30 分钟）", 2)
    else
        alert.show("再按 " .. left .. " 次 Option+W 临时放行微信 30 分钟", 1.5)
    end
    return false
end

local function killWeChat()
    if not module.isProtected() then return false end

    local killed = false
    for bundleID in pairs(weChatBundleIDs) do
        for _, app in ipairs(appsForBundleID(bundleID)) do
            if isWeChatApp(app) and app:isRunning() then
                app:kill9()
                killed = true
            end
        end
    end

    if killed then notifyBlocked() end
    return killed
end

local function scheduleRecheck()
    if recheckTimer then return end

    recheckTimer = timer.doAfter(0.8, function()
        recheckTimer = nil
        if killWeChat() then scheduleRecheck() end
    end)
end

enforceWeChat = function()
    if killWeChat() then scheduleRecheck() end
end

local function watchApplication(_, eventType, app)
    if not isWeChatApp(app) then return end

    if eventType == application.watcher.launching
        or eventType == application.watcher.launched
        or eventType == application.watcher.activated
        or eventType == application.watcher.unhidden then
        enforceWeChat()
    end
end

urlevent.bind("wechat-snooze", function(_, params)
    params = params or {}
    if params.action == "resume" or params.action == "clear" then
        module.clearSnooze(true)
        return
    end
    module.snooze(tonumber(params.minutes) or DEFAULT_SNOOZE_MINUTES, false)
end)

module.windowFilter = windowFilter.new(false)
module.windowFilter:setAppFilter("微信", {})
module.windowFilter:setAppFilter("WeChat", {})
module.windowFilter:subscribe({
    windowFilter.windowCreated,
    windowFilter.windowFocused,
    windowFilter.windowUnhidden,
    windowFilter.windowUnminimized,
}, enforceWeChat)

if displayPrivacy and displayPrivacy.subscribe then
    displayPrivacy:subscribe("wechatPrivacy", enforceWeChat)
end
if meetingScreenShare and meetingScreenShare.subscribe then
    meetingScreenShare:subscribe("wechatPrivacy", enforceWeChat)
end

restoreSnooze()
module.watcher = application.watcher.new(watchApplication)
module.watcher:start()
enforceWeChat()

return module
