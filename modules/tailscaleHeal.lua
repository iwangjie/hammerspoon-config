local task = require "hs.task"
local timer = require "hs.timer"

local module = {}

local targetIP = "100.69.217.98" -- wangjie-ms7d46
local nethealPath = "/Users/wangjie/mycode/macbook/netheal.sh"
local interval = 1800
local retryDelay = 60
local retries = 1
local pingTimeout = 8
local pathEnv = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

local busy = false

local function runNetheal()
    hs.printf("tailscaleHeal: 连续 %d 次 ping %s 不通，执行 netheal.sh", retries + 1, targetIP)
    local healTask = task.new("/usr/bin/env", function(exitCode)
        busy = false
        hs.printf("tailscaleHeal: netheal.sh 结束，exit=%s", tostring(exitCode))
    end, {"PATH=" .. pathEnv, "/bin/bash", nethealPath})

    if not healTask then
        busy = false
        hs.printf("tailscaleHeal: netheal.sh 创建任务失败")
        return
    end

    local ok, err = healTask:start()
    if not ok then
        busy = false
        hs.printf("tailscaleHeal: netheal.sh 启动失败: %s", tostring(err))
    end
end

local function ping(retriesLeft)
    local pingTask = task.new("/sbin/ping", function(exitCode)
        if exitCode == 0 then
            busy = false
            hs.printf("tailscaleHeal: ping %s 正常", targetIP)
            return
        end

        if retriesLeft > 0 then
            hs.printf("tailscaleHeal: ping %s 失败，%d 秒后重试", targetIP, retryDelay)
            timer.doAfter(retryDelay, function()
                ping(retriesLeft - 1)
            end)
            return
        end

        runNetheal()
    end, {"-c", "3", "-W", "2000", "-t", tostring(pingTimeout), targetIP})

    if not pingTask then
        busy = false
        hs.printf("tailscaleHeal: ping 创建任务失败")
        return
    end

    local ok, err = pingTask:start()
    if not ok then
        busy = false
        hs.printf("tailscaleHeal: ping 启动失败: %s", tostring(err))
    end
end

function module.checkNow()
    if busy then return false end
    busy = true
    ping(retries)
    return true
end

module.timer = timer.doEvery(interval, module.checkNow)

return module
