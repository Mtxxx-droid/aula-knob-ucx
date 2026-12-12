-- knob.lua —— 狼蛛 F3298（带屏三模，F98 Pro 家族）旋钮全局控制 RME UCX（2026-12-12 改版）
-- 旋转：任何前台软件下都只调 TotalMix 硬件输出 AN 1/2 推子（外置音箱）
-- 例外：Cubase 在前台时点一下波浪号键（数字键左边 ` 键）开关时间线模式
--       （点一下开、再点一下关，屏幕提示），开时转旋钮＝小键盘加/减号
--       走 Cubase 时间线（一格连发多次、转得越快步子越大），关时调音箱。
--       （实测按住波浪号时旋钮信号进不了电脑，故用点按开关、不用一直按住。）
-- 按下：48V 常开，切换 Mic 2 增益 0/30 dB（即时开/关麦，屏幕显开/关）
-- 通道：Hammerspoon 拦截旋钮的系统音量键信号，经 OSC(UDP 7001) 发给
-- TotalMix FX；回送(9001)由 muse-exec/osc-state.py 小进程收包，状态写
-- out/knob-state.txt，本模块每次动作前读它同步真实值。
-- （Hammerspoon 的 UDP 回调拿不到含 \0 的二进制包，故不用它收包。）
-- UCX 不支持系统音量键，所以必须走这条翻译路线。
-- 旧版按软件映射备份在 knob.lua.bak-perapp-20261212。
-- 前提：旋钮停在音量模式（Fn+短按旋钮切换音量/屏幕，滚轮灯常亮=音量）；
-- TotalMix 已开 Enable OSC Control，Remote 1 In Use，7001/9001，主机 127.0.0.1。

local HOME = os.getenv("HOME")
local LOG_PATH = HOME .. "/muse-exec/out/knob.log"
local STATE_PATH = HOME .. "/muse-exec/out/knob-state.txt"
local function knobLog(msg)
  local f = io.open(LOG_PATH, "a")
  if f then f:write(os.date("%Y-%m-%d %H:%M:%S") .. " " .. msg .. "\n"); f:close() end
end

local OSC_HOST, OSC_SEND_PORT = "127.0.0.1", 7001
local VOL_MAX = 0.817204   -- AN1/2 推子 0 dB 对应的 OSC 值，上限钳在这里防爆音
local DB_STEP = 1.5        -- 每格 1.5 dB（按 dB 步进，全程手感均匀）

local state = { vol = nil, phantom = nil, bus = nil, lastSetAt = 0, phantomSetAt = 0, gain = nil, gainSetAt = 0, tildeHeld = false }
local GAIN_ON = 30 / 65 -- Mic2 增益 30 dB 对应的 OSC 值（实测 micgain2=0.461538）

local function readStateFile()
  local f = io.open(STATE_PATH, "r")
  if not f then return end
  for line in f:lines() do
    local k, v = line:match("^(%w+)=(.*)$")
    if k == "vol" and v ~= "" then
      if hs.timer.secondsSinceEpoch() - state.lastSetAt > 0.5 then
        state.vol = tonumber(v)
      end
    elseif k == "phantom" and v ~= "" then
      if hs.timer.secondsSinceEpoch() - state.phantomSetAt > 1.0 then
        state.phantom = tonumber(v)
      end
    elseif k == "gain" and v ~= "" then
      -- 只在启动同步时采纳文件里的增益；之后本地状态为准，
      -- 防止 TotalMix 迟到的旧回送把刚切换的状态盖回去。
      if state.gainSetAt == 0 then state.gain = tonumber(v) end
    elseif k == "bus" and v ~= "" then state.bus = v end
  end
  f:close()
end

local udp = hs.socket.udp.new()
local function oscSend(addr, val)
  local a = addr .. "\0"
  a = a .. string.rep("\0", (4 - (#a % 4)) % 4)
  udp:send(a .. ",f\0\0" .. string.pack(">f", val), OSC_HOST, OSC_SEND_PORT)
end

local function ensureOutputBus()
  readStateFile()
  if state.bus ~= "output" then
    oscSend("/1/busOutput", 1.0)
    oscSend("/setBankStart", 0.0)
    state.bus = "output"
  end
end

-- TotalMix 推子曲线（OSC 归一化值 <-> dB，0 dB = 0.817204）
local function volToDb(v)
  if not v or v <= 0.001 then return -65 end
  local p = v * 1023
  if p >= 649 then return p * 0.0320855615 - 26.8235294118 end
  return p * p * (-1 / 11033) + p * 0.1497326203 - 65
end
local function dbToVol(db)
  if db <= -65 then return 0 end
  if db >= 0 then return VOL_MAX end
  local pos
  if db >= -6 then pos = (db + 26.8235294118) / 0.0320855615
  else pos = 826 - math.sqrt(-34869 - 11033 * db) end
  return pos / 1023
end
local function dbText(v)
  if not v or v <= 0.001 then return "-oo dB" end
  return string.format("%.1f dB", volToDb(v))
end

local function hud(text)
  hs.alert.closeAll()
  hs.alert.show(text, 0.9)
end

local function turnVolume(dir)
  ensureOutputBus()
  readStateFile()
  local curDb = volToDb(state.vol or 0)
  local nv
  if dir > 0 and curDb <= -64 then
    nv = dbToVol(-50) -- 从拉到底起步先跳到 -50 dB，免得空转很多格
  else
    local nd = curDb + dir * DB_STEP
    if nd < -65 then nd = -65 end
    if nd > 0 then nd = 0 end
    nv = dbToVol(nd)
  end
  if nv > VOL_MAX then nv = VOL_MAX end
  state.vol = nv
  state.lastSetAt = hs.timer.secondsSinceEpoch()
  oscSend("/1/volume1", nv)
  knobLog(string.format("vol %s -> %.4f (%s)", dir > 0 and "up" or "down", nv, dbText(nv)))
  hud("AN 1/2  " .. dbText(nv))
end

-- 短按：48V 保持常开（开关 48V 有延迟，不利快速开录），
-- 改为切换 Mic2 增益 0 <-> 30 dB 实现即时开/关，屏幕只显示开/关。
local function pressPhantom()
  readStateFile()
  local on = not (state.gain and state.gain > 0.1)
  local target = on and GAIN_ON or 0.0
  oscSend("/1/busInput", 1.0)
  oscSend("/setBankStart", 0.0)
  state.bus = "input"
  state.gain = target
  state.gainSetAt = hs.timer.secondsSinceEpoch()
  state.phantom = 1
  state.phantomSetAt = hs.timer.secondsSinceEpoch()
  knobLog("micgain Mic2 -> " .. (on and "30dB (开)" or "0dB (关)"))
  hud(on and "Mic 2  开" or "Mic 2  关")
  hs.timer.doAfter(0.15, function()
    oscSend("/1/phantom/1/2", 1.0)
    oscSend("/1/micgain2", target)
  end)
  hs.timer.doAfter(0.35, function() oscSend("/1/micgain2", target) end)
  hs.timer.doAfter(0.7, function()
    oscSend("/1/busOutput", 1.0)
    oscSend("/setBankStart", 0.0)
    state.bus = "output"
  end)
end

-- 启动回送状态守护进程（先杀旧的，防重复绑 9001）
hs.task.new("/bin/bash", nil, { "-c",
  "pkill -f osc-state.py; sleep 0.5; nohup /usr/bin/python3 "
  .. HOME .. "/muse-exec/osc-state.py >/dev/null 2>&1 &" }):start()

-- 启动同步：先切输入行拿 48V 状态，再切回输出行拿 AN1/2 推子值
hs.timer.doAfter(1.2, function()
  oscSend("/1/busInput", 1.0)
  oscSend("/setBankStart", 0.0)
  hs.timer.doAfter(0.7, function()
    oscSend("/1/busOutput", 1.0)
    oscSend("/setBankStart", 0.0)
    hs.timer.doAfter(0.7, function()
      readStateFile()
      knobLog(string.format("sync done vol=%s (%s) phantom=%s bus=%s",
        tostring(state.vol), dbText(state.vol), tostring(state.phantom), tostring(state.bus)))
    end)
  end)
end)

-- 波浪号键（`，keyCode 50）作修饰键：Cubase 在前台时按住它转旋钮走时间线。
-- 只在 Cubase 前台时吞掉这个键，其他软件里它照常打字。
local function frontIsCubase()
  local app = hs.application.frontmostApplication()
  local bid = app and app:bundleID() or ""
  return bid:sub(1, 20) == "com.steinberg.cubase" or bid:lower():find("cubase", 1, true) ~= nil
end
-- 时间线模式是明确开关：点一下波浪号开、再点一下关，不自动过期，
-- 状态只由点按决定（旧版点按锁存 5 秒＋续期，用户反馈切不掉、状态不稳）。
local function timelineArmed()
  return state.timelineMode == true
end
local function releaseTimelineKey()
  if state.timelineKeyHeld then
    hs.eventtap.event.newKeyEvent({}, state.timelineKeyHeld, false):post()
    state.timelineKeyHeld = nil
  end
  if state.timelineReleaseTimer then
    state.timelineReleaseTimer:stop()
    state.timelineReleaseTimer = nil
  end
end
local function turnTimeline(dir)
  local kc = dir > 0 and 69 or 78 -- 小键盘加号 / 减号（Cubase 时间线快捷键）
  -- Cubase 的加/减号是「按住才走」：一瞬间连发多下敲击会被它吃掉，
  -- 轻转一两格就像没反应。改成替用户按住：转一格按住约 0.16 秒，
  -- 连续转就一直按住连续走，停转自动松开。
  if state.timelineKeyHeld ~= kc then
    releaseTimelineKey()
    hs.eventtap.event.newKeyEvent({}, kc, true):post()
    state.timelineKeyHeld = kc
  end
  if state.timelineReleaseTimer then state.timelineReleaseTimer:stop() end
  state.timelineReleaseTimer = hs.timer.doAfter(0.16, releaseTimelineKey)
  knobLog("timeline hold " .. (dir > 0 and "pad+" or "pad-"))
end
local function onTildeKey(event)
  if event:getKeyCode() ~= 50 then return false end
  local t = event:getType()
  if t == hs.eventtap.event.types.keyDown then
    if not frontIsCubase() then return false end
    -- 按住不放的自动重复不算点按，防开关被连环翻转
    local p = hs.eventtap.event.properties
    if p.keyboardEventAutorepeat
        and event:getProperty(p.keyboardEventAutorepeat) == 1 then
      return true
    end
    state.timelineMode = not state.timelineMode
    if not state.timelineMode then releaseTimelineKey() end
    state.tildeHeld = true
    hud(state.timelineMode and "时间线模式 开 · 转旋钮走时间线"
      or "时间线模式 关 · 旋钮调音箱")
    knobLog("tilde toggle timelineMode=" .. tostring(state.timelineMode))
    return true -- 吞掉，不让 ` 进 Cubase
  elseif t == hs.eventtap.event.types.keyUp then
    if state.tildeHeld then
      state.tildeHeld = false
      return true
    end
    return false
  end
  return false
end
_G.KNOB_TILDE_TAP = hs.eventtap.new(
  { hs.eventtap.event.types.keyDown, hs.eventtap.event.types.keyUp }, onTildeKey)
_G.KNOB_TILDE_TAP:start()

local function onSystemKey(event)
  local sk = event:systemKey()
  if not sk or not sk.key then
    local p = hs.eventtap.event.properties
    knobLog("systemDefined raw subtype=" .. tostring(p.eventSubtype and event:getProperty(p.eventSubtype))
      .. " keycode=" .. tostring(event:getKeyCode())
      .. " tildeHeld=" .. tostring(state.tildeHeld))
    return false
  end
  local k = sk.key
  if k ~= "SOUND_UP" and k ~= "SOUND_DOWN" then
    knobLog("systemKey " .. tostring(k) .. " down=" .. tostring(sk.down))
  end
  if k ~= "SOUND_UP" and k ~= "SOUND_DOWN" and k ~= "MUTE" and k ~= "PLAY" then
    return false
  end
  if sk.down then
    if (k == "SOUND_UP" or k == "SOUND_DOWN")
        and timelineArmed() and frontIsCubase() then
      turnTimeline(k == "SOUND_UP" and 1 or -1)
    elseif k == "SOUND_UP" then turnVolume(1)
    elseif k == "SOUND_DOWN" then turnVolume(-1)
    else pressPhantom() end
  end
  return true -- 全局吞掉原信号：不再改系统音量、不再播放暂停
end

_G.KNOB_TAP = hs.eventtap.new({ hs.eventtap.event.types.systemDefined }, onSystemKey)
_G.KNOB_TAP:start()
-- 旋钮短按：F3298 短按发 Consumer usage 387，macOS 不映射成系统键，
-- 由 muse-exec/knob-press 小进程直读 HID 后追加触发文件，这里监听文件变化。
local TRIGGER_PATH = HOME .. "/muse-exec/out/knob-press-trigger.txt"
if not hs.fs.attributes(TRIGGER_PATH) then
  local f = io.open(TRIGGER_PATH, "w"); if f then f:close() end
end
local triggerSize = (hs.fs.attributes(TRIGGER_PATH) or {}).size or 0
_G.KNOB_PRESS_WATCHER = hs.pathwatcher.new(TRIGGER_PATH, function()
  local size = (hs.fs.attributes(TRIGGER_PATH) or {}).size or 0
  if size <= triggerSize then return end -- 只认文件变大，防加载时误触发/重复事件
  triggerSize = size
  knobLog("knob press (HID 387)")
  pressPhantom()
end)
_G.KNOB_PRESS_WATCHER:start()
hs.task.new("/bin/bash", nil, { "-c",
  "pkill -x knob-press; sleep 0.3; nohup " .. HOME
  .. "/muse-exec/knob-press >/dev/null 2>&1 &" }):start()
knobLog("knob UCX global v3 loaded, tap enabled=" .. tostring(_G.KNOB_TAP:isEnabled())
  .. " accessibility=" .. tostring(hs.accessibilityState()))
hs.alert.show("旋钮：旋转=AN 1/2 音箱音量，按下=Mic2 开/关", 2)

return true
