-- visit_sessions.lua — 输出某终端某一天的访问会话（应用/域名 + 开始/结束时间 + 是否访问中）
-- 用法：lua visit_sessions.lua <ip> [YYYYMMDD]
-- 数据源：/data/monitor/visits/sessions/YYYYMMDD.tsv（已结束会话，按开始日期归档）
--         /data/monitor/visits/sessions/active.tsv（当前仍在访问的会话，仅属于今天）
-- 输出：{ ok, ip, day, now, days:[最近 7 天 YYYYMMDD], total, sessions:[[host, aid, start, end, active]] }
local ip = arg[1] or ''
local SD = '/data/monitor/visits/sessions'
local now = os.time()
-- IPv6 隐私地址 → IPv4 设备的持久映射（visit_collect.lua 维护）
local ip6map = {}
do
  local mf = io.open('/data/monitor/visits/ip6map.tsv', 'rb')
  if mf then
    for line in mf:lines() do
      local a, v4 = line:match('^([%x:]+)\t([%d%.]+)\t%d+$')
      if a and v4 then ip6map[a:lower()] = v4 end
    end
    mf:close()
  end
end

local function readFile(p)
  local f = io.open(p, 'rb')
  if not f then return nil end
  local s = f:read('*a')
  f:close()
  return s
end

local function jstr(s)
  if s == nil then return '""' end
  s = tostring(s)
  s = s:gsub('\\', '\\\\'):gsub('"', '\\"'):gsub('[%z\1-\31\127]', function(c)
    return string.format('\\u%04x', string.byte(c))
  end)
  return '"' .. s .. '"'
end

local function dayStart(t)
  local d = os.date('*t', t)
  return t - (d.hour * 3600 + d.min * 60 + d.sec)
end

local todayKey = os.date('%Y%m%d', now)
local todayStart = dayStart(now)
local day = arg[2] or todayKey
if not day:match('^%d%d%d%d%d%d%d%d$') then day = todayKey end

-- 最近 7 天（今天-6 .. 今天）
local days = {}
for i = 6, 0, -1 do days[#days + 1] = os.date('%Y%m%d', now - i * 86400) end

local out = {}
local function add(vip, host, aid, s, e, active)
  if (ip6map[tostring(vip):lower()] or vip) == ip then
    out[#out + 1] = { host = host, aid = aid or '', s = tonumber(s) or 0, e = tonumber(e) or 0, a = active }
  end
end

if ip ~= '' then
  local f = io.open(SD .. '/' .. day .. '.tsv', 'rb')
  if f then
    for line in f:lines() do
      local vip, host, aid, s, e = line:match('^([^\t]+)\t([^\t]+)\t([^\t]*)\t(%d+)\t(%d+)$')
      if vip then add(vip, host, aid, s, e, 0) end
    end
    f:close()
  end
  -- 今天：并入仍在访问的会话
  if day == todayKey then
    local fa = io.open(SD .. '/active.tsv', 'rb')
    if fa then
      for line in fa:lines() do
        local vip, host, aid, s, l = line:match('^([^\t]+)\t([^\t]+)\t([^\t]*)\t(%d+)\t(%d+)$')
        if vip and tonumber(s) and tonumber(s) >= todayStart then add(vip, host, aid, s, l, 1) end
      end
      fa:close()
    end
  end
end

table.sort(out, function(x, y)
  if x.s ~= y.s then return x.s > y.s end
  if x.e ~= y.e then return x.e > y.e end
  return x.host < y.host
end)
local total = #out
local LIM = 2000
if #out > LIM then
  local cut = {}
  for i = 1, LIM do cut[i] = out[i] end
  out = cut
end

local buf = {}
buf[#buf + 1] = '{"ok":true,"ip":' .. jstr(ip) .. ',"day":' .. jstr(day) .. ',"now":' .. now .. ',"days":['
for i = 1, #days do
  if i > 1 then buf[#buf + 1] = ',' end
  buf[#buf + 1] = jstr(days[i])
end
buf[#buf + 1] = '],"total":' .. total .. ',"sessions":['
for i = 1, #out do
  local o = out[i]
  if i > 1 then buf[#buf + 1] = ',' end
  buf[#buf + 1] = '[' .. jstr(o.host) .. ',' .. jstr(o.aid) .. ',' .. math.floor(o.s) .. ',' .. math.floor(o.e) .. ',' .. o.a .. ']'
end
buf[#buf + 1] = ']}\n'
io.write(table.concat(buf))
