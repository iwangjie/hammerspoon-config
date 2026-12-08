scheduledApps = scheduledApps or {}
scheduledAppTimers = scheduledAppTimers or {}

function scheduledApps.openUURemote()
    hs.application.launchOrFocus("UURemote")
end

function scheduledApps.killUURemote()
    hs.execute("launchctl bootout gui/$(id -u) com.netease.uuremote.agent >/dev/null 2>&1", true)
    hs.execute("pkill -f /Applications/UURemote.app", true)
end

local flClashBundleID = "com.follow.clash"
local flClashDelay = 120
local flClashStateKey = "flclashDelayedLaunch"

function scheduledApps.openFlClash()
    local app = hs.application.find(flClashBundleID)
    if app and app:isRunning() then return end
    hs.application.launchOrFocus(flClashBundleID)
end

-- 登录后延迟启动 FlClash；每次启动只调度一次，配置重载不会重复计时或重复拉起
local function scheduleFlClash()
    local bootID = (hs.execute("sysctl -n kern.bootsessionuuid", true) or ""):gsub("%s+", "")
    if bootID == "" then return end

    local state = hs.settings.get(flClashStateKey) or {}
    if state.bootID ~= bootID then
        state = {bootID = bootID, launchAt = hs.timer.secondsSinceEpoch() + flClashDelay}
        hs.settings.set(flClashStateKey, state)
    elseif state.launched then
        return
    end

    local now = hs.timer.secondsSinceEpoch()
    local delay = math.max(0, (tonumber(state.launchAt) or now) - now)
    scheduledAppTimers.openFlClash = hs.timer.doAfter(delay, function()
        hs.settings.set(flClashStateKey, {bootID = bootID, launched = true})
        scheduledApps.openFlClash()
    end)
end
scheduleFlClash()

scheduledAppTimers.openUURemote = hs.timer.doAt("06:00", "1d", scheduledApps.openUURemote)
scheduledAppTimers.killUURemote = hs.timer.doAt("10:00", "1d", scheduledApps.killUURemote)
