-- 每 30 分钟用 omp -p 执行 prompts/checkmac.md 巡检。
-- 提示词负责判定异常并推送；正常时只在控制台输出一行结果。
local task = require "hs.task"
local timer = require "hs.timer"

local module = {}

local OMP_BIN = "/Users/wangjie/Library/Application Support/Tern/omp/bin/omp"
local PROMPT_PATH = hs.configdir .. "/prompts/checkmac.md"
local INTERVAL = 30 * 60
local MAX_TIME = "20m"
-- Hammerspoon 由 launchd 启动，PATH 不含 Homebrew；巡检里的 jq 需要它
local PATH = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

local state = {
    busy = false,
    lastExit = nil,
    lastStartedAt = nil,
    lastFinishedAt = nil,
}

local function log(fmt, ...)
    hs.printf("[ompPatrol] " .. fmt, ...)
end

local function finished(exitCode, stdout, stderr)
    state.busy = false
    state.lastExit = exitCode
    state.lastFinishedAt = os.time()

    local output = (stdout or ""):gsub("%s+$", "")
    if exitCode ~= 0 or output == "" then
        log("巡检失败 exit=%s stdout=%s stderr=%s", tostring(exitCode), output, (stderr or ""):gsub("%s+$", ""))
        return
    end
    log("巡检完成: %s", output)
end

function module.checkNow()
    if state.busy then
        log("上一轮巡检仍在运行，跳过")
        return false
    end
    if not hs.fs.attributes(PROMPT_PATH) then
        log("提示词不存在: %s", PROMPT_PATH)
        return false
    end

    state.busy = true
    state.lastStartedAt = os.time()
    log("开始巡检")

    local patrol = task.new("/usr/bin/env", finished, {
        "PATH=" .. PATH,
        OMP_BIN,
        "-p", "@" .. PROMPT_PATH,
        "--no-session",
        "--max-time=" .. MAX_TIME,
    })
    if not patrol then
        state.busy = false
        log("创建任务失败")
        return false
    end
    patrol:setWorkingDirectory(hs.configdir)

    local ok, err = patrol:start()
    if not ok then
        state.busy = false
        log("启动失败: %s", tostring(err))
        return false
    end
    return true
end

function module.status()
    return {
        busy = state.busy,
        interval = INTERVAL,
        lastExit = state.lastExit,
        lastStartedAt = state.lastStartedAt,
        lastFinishedAt = state.lastFinishedAt,
    }
end

module.timer = timer.doEvery(INTERVAL, function()
    module.checkNow()
end)

return module
