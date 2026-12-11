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
local flClashDelay = 10
local flClashRetryDelay = 15
local flClashMaxAttempts = 20
local flClashStateKey = "flclashDelayedLaunch"
local flClashLogPath = os.getenv("HOME") .. "/Library/Logs/hammerspoon-flclash.log"

local function flClashLog(fmt, ...)
    local file = io.open(flClashLogPath, "a")
    if not file then return end
    file:write(string.format("[%s] " .. fmt .. "\n", os.date("%Y-%m-%d %H:%M:%S"), ...))
    file:close()
end

local function flClashRunning()
    return hs.application.get(flClashBundleID) ~= nil
end

-- launchOrFocusByBundleID 在登录早期可能失败，回退到 open -b 并记录结果
function scheduledApps.openFlClash()
    if flClashRunning() then return true end
    if hs.application.launchOrFocusByBundleID(flClashBundleID) then
        flClashLog("launchOrFocusByBundleID 已提交")
    else
        flClashLog("launchOrFocusByBundleID 失败，回退 open -b")
        local output, ok = hs.execute("/usr/bin/open -b " .. flClashBundleID .. " 2>&1")
        flClashLog("open -b %s%s", ok and "成功" or "失败",
            (not ok and output and output ~= "") and (": " .. output:gsub("%s+$", "")) or "")
    end
    return flClashRunning()
end

-- 登录后延迟启动 FlClash，确认进程真的起来才算完成；失败每 15s 重试，最多 20 次。
-- 进度持久化在 hs.settings，配置重载后按剩余时间续上，不会重复计时或重复拉起。
local function scheduleFlClash()
    local bootID = (hs.execute("/usr/sbin/sysctl -n kern.bootsessionuuid") or ""):gsub("%s+", "")
    if bootID == "" then
        flClashLog("无法取得 kern.bootsessionuuid，跳过调度")
        return
    end

    local state = hs.settings.get(flClashStateKey) or {}
    if state.bootID ~= bootID then
        state = {bootID = bootID, launchAt = hs.timer.secondsSinceEpoch() + flClashDelay, attempts = 0}
        hs.settings.set(flClashStateKey, state)
        flClashLog("本次启动调度：%d 秒后尝试启动", flClashDelay)
    elseif state.launched or state.gaveUp then
        return
    end

    local function tick()
        if flClashRunning() then
            hs.settings.set(flClashStateKey, {bootID = bootID, launched = true})
            flClashLog("FlClash 已在运行，任务结束")
            return
        end
        local attempts = tonumber(state.attempts) or 0
        if attempts >= flClashMaxAttempts then
            hs.settings.set(flClashStateKey, {bootID = bootID, gaveUp = true})
            flClashLog("连续 %d 次尝试后仍未拉起 FlClash，放弃本轮", attempts)
            return
        end
        scheduledApps.openFlClash()
        state.attempts = attempts + 1
        state.launchAt = hs.timer.secondsSinceEpoch() + flClashRetryDelay
        hs.settings.set(flClashStateKey, state)
        scheduledAppTimers.openFlClash = hs.timer.doAfter(flClashRetryDelay, tick)
    end

    local now = hs.timer.secondsSinceEpoch()
    local delay = math.max(0, (tonumber(state.launchAt) or now) - now)
    scheduledAppTimers.openFlClash = hs.timer.doAfter(delay, tick)
end
scheduleFlClash()

scheduledAppTimers.openUURemote = hs.timer.doAt("06:00", "1d", scheduledApps.openUURemote)
scheduledAppTimers.killUURemote = hs.timer.doAt("10:00", "1d", scheduledApps.killUURemote)
