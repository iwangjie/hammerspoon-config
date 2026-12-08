-- 会议共享屏幕检测：纯事件驱动，零轮询。
-- 事件源：ControlCenter 的 sensor-indicators（Active activity attributions changed to [...]）。
-- 仅在传感器归属集合发生变化时触发，避免普通参会误伤或 AX 树频繁遍历。
local application = require "hs.application"
local settings = require "hs.settings"
local task = require "hs.task"
local timer = require "hs.timer"
local window = require "hs.window"

local module = {
    isSharing = false,
    sharingBundleID = nil,
}

local LOG_BIN = "/usr/bin/log"
local PREDICATE = 'process == "ControlCenter" AND category == "sensor-indicators" AND eventMessage CONTAINS "Active activity attributions changed to "'
local SETTING_KEY = "meetingScreenSharing"

-- 这些 bundleID 出现 scr: 时直接视为正在共享屏幕
local directShareBundleIDs = {
    ["com.tencent.meeting"] = true,     -- 腾讯会议
    ["com.tencent.wwmapp"] = true,      -- 企业微信会议
    ["com.tencent.VooVMeeting"] = true, -- VooV Meeting
    ["us.zoom.xos"] = true,             -- Zoom
}

-- 企业微信会议共享屏幕时，系统常把 scr: 归属到宿主 com.tencent.WeWorkMac；
-- 仅在企业微信会议活跃时才把 WeWorkMac 的 scr: 视为共享屏幕，避免日常企微截图误触发。
local embeddedShareBundleID = "com.tencent.WeWorkMac"
local wwmappBundleID = "com.tencent.wwmapp"

local stateCallbacks = {}
local hasSharingState = false
local stream
local buffer = ""

local function log(text)
    print("[meetingScreenShare] " .. text)
end

local function isWwmappMeetingActive()
    local apps = application.applicationsForBundleID(wwmappBundleID) or {}
    if #apps == 0 then return false end

    local onscreen
    if window._orderedwinids then
        onscreen = {}
        for _, id in ipairs(window._orderedwinids() or {}) do
            onscreen[id] = true
        end
    end

    for _, app in ipairs(apps) do
        if app:isRunning() then
            for _, win in ipairs(app:allWindows()) do
                local frame = win:frame()
                local id = win:id()
                if frame and (frame.w or 0) >= 80 and (frame.h or 0) >= 80 and id then
                    if onscreen == nil then
                        if not win:isMinimized() then return true end
                    elseif onscreen[id] then
                        return true
                    end
                end
            end
        end
    end

    return false
end

local function parseAttributionsLine(line)
    local list = line:match("Active activity attributions changed to %[(.-)%]")
    if not list then return nil end

    local screenBundles = {}
    local hasWwmappSensor = false

    for item in list:gmatch('"([^"]+)"') do
        if item:sub(1, 4) == "scr:" then
            table.insert(screenBundles, item:sub(5))
        elseif item == "mic:" .. wwmappBundleID
            or item == "cam:" .. wwmappBundleID
            or item == "aud:" .. wwmappBundleID then
            hasWwmappSensor = true
        end
    end

    for _, bundleID in ipairs(screenBundles) do
        if directShareBundleIDs[bundleID] then
            return true, bundleID
        end
    end

    for _, bundleID in ipairs(screenBundles) do
        if bundleID == embeddedShareBundleID and (hasWwmappSensor or isWwmappMeetingActive()) then
            return true, bundleID
        end
    end

    return false, nil
end

local function applySharingState(isSharing, bundleID, silent)
    if hasSharingState and module.isSharing == isSharing and module.sharingBundleID == bundleID then
        return
    end

    local wasSharing = module.isSharing
    module.isSharing = isSharing
    module.sharingBundleID = bundleID
    hasSharingState = true
    settings.set(SETTING_KEY, isSharing)

    for _, callback in pairs(stateCallbacks) do
        local ok, err = pcall(callback, isSharing, bundleID)
        if not ok then log("callback error: " .. tostring(err)) end
    end

    if not silent and wasSharing ~= isSharing then
        hs.notify.new({
            title = "HS Robot",
            informativeText = isSharing
                and "检测到会议正在共享屏幕。"
                or "会议已停止共享屏幕。",
            withdrawAfter = 5,
        }):send()
    end
end

local function handleLine(line)
    if not line:find("^%d%d%d%d%-%d%d%-%d%d ") then return end
    local isSharing, bundleID = parseAttributionsLine(line)
    if isSharing == nil then return end
    applySharingState(isSharing, bundleID, false)
end

local function syncInitialState()
    local t = task.new(LOG_BIN, function(code, stdout)
        if code ~= 0 or type(stdout) ~= "string" then
            if not hasSharingState then applySharingState(false, nil, true) end
            return
        end

        local lastSharing, lastBundle
        for line in stdout:gmatch("[^\r\n]+") do
            if line:find("^%d%d%d%d%-%d%d%-%d%d ") then
                local isSharing, bundleID = parseAttributionsLine(line)
                if isSharing ~= nil then
                    lastSharing = isSharing
                    lastBundle = bundleID
                end
            end
        end

        if lastSharing ~= nil then
            applySharingState(lastSharing, lastBundle, true)
        elseif not hasSharingState then
            applySharingState(false, nil, true)
        end
    end, { "show", "--last", "10m", "--style", "compact", "--predicate", PREDICATE })

    if t then t:start() end
end

local function startStream()
    if stream then return end
    buffer = ""
    stream = task.new(LOG_BIN, function()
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

function module.refresh()
    syncInitialState()
end

function module:subscribe(identifier, callback)
    stateCallbacks[identifier] = callback
    if hasSharingState then callback(module.isSharing, module.sharingBundleID) end
    return module
end

function module:unsubscribe(identifier)
    stateCallbacks[identifier] = nil
    return module
end

syncInitialState()
startStream()

return module
