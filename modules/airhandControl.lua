-- Airhand 被控状态：事件驱动，不轮询。
-- 事件源：replayd 的 updateScreenCaptureDidStart（hasStarted=1/0，即 ScreenCaptureKit 流起停）。
-- 不能用 launchd 的 app.airhand.awdl 起停、也不能用 replayd 的 startWithError/stopAndInvalidate：
-- 这些消息只在 `log show` 的归档里，用户态 `log stream` 收不到（macOS 27 实测）。
-- 事件到达时只读一次 Airhand 托盘的 AXHelp，以 Airhand 自己的控制端列表为准。
local ax          = require "hs.axuielement"
local application = require "hs.application"
local task        = require "hs.task"
local timer       = require "hs.timer"

local module = { isControlled = false }

local CURL = "/usr/bin/curl"
local BUNDLE_ID = "app.airhand.client"
local UNLOCK = (os.getenv("HOME") or "") .. "/.agents/skills/esp32-ai-keyboard/scripts/unlock.sh"
local PREDICATE = 'process == "replayd" AND eventMessage CONTAINS "updateScreenCaptureDidStart"'

local okPush, pushConfig = pcall(dofile, hs.configdir .. "/private/push.lua")
if not okPush or type(pushConfig) ~= "table" or not pushConfig.url then
  pushConfig = nil
end

local callbacks = {}
local stream
local buffer = ""

local function log(text)
  print("[airhandControl] " .. text)
end

local function stamp()
  local t = hs.timer.secondsSinceEpoch()
  return os.date("%H:%M:%S", math.floor(t)) .. string.format(".%03d", math.floor((t % 1) * 1000))
end

local function push(title, content)
  if not pushConfig then return end
  log("push " .. title .. " | " .. content)
  local t = task.new(CURL, function() end, {
    "-s", "--max-time", "5",
    "-X", "POST", pushConfig.url,
    "--data-urlencode", "title=" .. title,
    "--data-urlencode", "content=" .. content,
    "--data-urlencode", "channel=" .. pushConfig.channel,
  })
  if t then t:start() end
end

local function readHelp()
  local app = application.get(BUNDLE_ID)
  if not app then return nil end
  local root = ax.applicationElement(app)
  local bar = root and root:attributeValue("AXExtrasMenuBar")
  local items = bar and bar:attributeValue("AXChildren")
  local item = items and items[1]
  return item and item:attributeValue("AXHelp") or nil
end

-- tooltip: "正在被 N 个控制端控制" / "Being controlled by N controller(s)"
local function parseHelp(help)
  if type(help) ~= "string" then return false, nil end
  if not help:find("正在被", 1, true) and not help:find("Being controlled by", 1, true) then
    return false, nil
  end
  local n = help:match("正在被%s*(%d+)%s*个控制端") or help:match("Being controlled by%s+(%d+)")
  return true, tonumber(n)
end

local function firstLine(text)
  return tostring(text or ""):match("^[^\n]*") or ""
end

-- CGSessionCopyCurrentDictionary：实测 2000 次 318 ms（约 0.16 ms/次），同步、无进程、无轮询。
local function screenLocked()
  local ok, props = pcall(hs.caffeinate.sessionProperties)
  if not ok or type(props) ~= "table" then return false end
  local v = props.CGSSessionScreenIsLocked
  return v == true or v == 1
end

local unlocking = false
local unlockConfirmed = false

local function confirmUnlock()
  if unlockConfirmed then return end
  unlockConfirmed = true
  push("Airhand 已解锁", "屏幕已确认解锁（" .. stamp() .. "）")
end

local function unlockResult(code, out, err)
  if not screenLocked() then
    confirmUnlock()
    return
  end
  if code == 0 then
    push("Airhand 解锁失败", "脚本成功但屏幕仍锁定（" .. stamp() .. "）")
    return
  end
  local reason = firstLine(err ~= "" and err or out)
  if #reason > 180 then reason = reason:sub(1, 180) .. "…" end
  push("Airhand 解锁失败",
    "ESP32 解锁失败（exit " .. tostring(code) .. "）" .. (reason ~= "" and "：" .. reason or ""))
end

-- 仅在“开始被控”的边沿调用；锁屏判定在进程内完成，脚本自己再确认设备与 agent 状态。
local function maybeUnlock()
  if unlocking then log("unlock already in progress"); return end
  unlocking = true
  unlockConfirmed = false
  log("unlock request")
  local t = task.new(UNLOCK, function(code, out, err)
    timer.doAfter(0, function()
      unlocking = false
      if not unlockConfirmed then unlockResult(code, out, err) end
    end)
  end)
  if t and t:start() then return end
  unlocking = false
  push("Airhand 解锁失败", "无法启动 unlock.sh")
end

local refresh
local recheck

local function stopRecheck()
  if recheck then
    recheck:stop()
    recheck = nil
  end
end

-- 会话期间的保险：万一"结束"事件丢了（日志流断过、tooltip 延迟），10 秒内也能收敛回未受控。
local function ensureRecheck()
  if recheck then return end
  recheck = timer.new(10, function()
    if module.isControlled then refresh() else stopRecheck() end
  end)
  recheck:start()
end

refresh = function()
  local now, count = parseHelp(readHelp())
  if now == module.isControlled then return end
  module.isControlled = now
  if now then
    ensureRecheck()
    local locked = screenLocked()
    push("Airhand 远控开始",
      (count and ("正在被 " .. count .. " 个控制端控制") or "正在被远程控制") ..
      "，" .. (locked and "屏幕已锁定" or "屏幕未锁定") .. "（" .. stamp() .. "）")
    if locked then maybeUnlock() end
  else
    stopRecheck()
    push("Airhand 远控结束", "远程控制已断开（" .. stamp() .. "）")
  end
  for _, cb in pairs(callbacks) do
    local ok, err = pcall(cb, now)
    if not ok then log("callback error: " .. tostring(err)) end
  end
end

local function later(delay)
  timer.doAfter(delay, refresh)
end

local function handleLine(line)
  -- compact 格式的正文行以时间戳开头；流启动时那一行 "Filtering the log data using ..."
  -- 会把谓词里的关键字原样带出来，不能当成事件。
  if not line:find("^%d%d%d%d%-%d%d%-%d%d ") then return end
  if line:find("hasStarted=1", 1, true) then
    log("event: capture started")
    later(0)
    later(0.15)
    later(0.5)
    later(1.5)
    later(3)
  elseif line:find("hasStarted=0", 1, true) then
    log("event: capture stopped")
    later(0)
    later(0.3)
    later(1)
    later(2.5)
    later(6)
  end
end

local function startStream()
  buffer = ""
  stream = task.new("/usr/bin/log", function()
    stream = nil
    timer.doAfter(3, startStream)
  end, function(_, stdout)
    buffer = buffer .. (stdout or "")
    while true do
      local nl = buffer:find("\n", 1, true)
      if not nl then break end
      local line = buffer:sub(1, nl - 1)
      buffer = buffer:sub(nl + 1)
      handleLine(line)
    end
    return true
  end, { "stream", "--style", "compact", "--predicate", PREDICATE })
  if stream then stream:start() end
end

function module:subscribe(id, callback)
  callbacks[id] = callback
  callback(self.isControlled)
  return self
end

function module:unsubscribe(id)
  callbacks[id] = nil
  return self
end

module.isControlled = parseHelp(readHelp())
if module.isControlled then ensureRecheck() end

-- loginwindow 的 com.apple.screenIsUnlocked 是解锁完成的第一手事件；脚本自己的 agent 轮询可能因登录切换而误报失败。
local unlockObserver = hs.distributednotifications.new(function()
  local function check()
    if unlocking and not screenLocked() then confirmUnlock() end
  end
  timer.doAfter(0, check)
  timer.doAfter(0.5, check)
end, "com.apple.screenIsUnlocked")
if unlockObserver then
  unlockObserver:start()
  module.unlockObserver = unlockObserver
end

if module.isControlled and screenLocked() then maybeUnlock() end
log("loaded, controlled=" .. tostring(module.isControlled))
startStream()

return module
