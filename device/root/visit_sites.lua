-- visit_sites.lua — 最近 7 天「网站/域名访问」聚合（行为管理 → 网站访问 子模块）
-- 用法：lua visit_sites.lua [ip]
-- 数据源：/data/monitor/visits/sessions/YYYYMMDD.tsv（已结束会话）
--         /data/monitor/visits/sessions/active.tsv（正在访问，仅今天）
--         /tmp/visits/out.json（今日流量字节，可选）
-- 输出：{ ok, now, days:[7 天 YYYYMMDD], total,
--         sites:[[host, aid, count, first, last, active, bytes, ipsCsv]],
--         byip:[[ip, host, aid, count, first, last, active, bytes]] }  -- 按终端的访问记录
local ipFilter = arg[1] or ''
if ipFilter ~= '' and not ipFilter:match('^[%x:%.]+$') then ipFilter = '' end
local SD = '/data/monitor/visits/sessions'
local now = os.time()
-- IPv6 隐私地址 → IPv4 设备的持久映射（visit_collect.lua 维护）：同一台设备的历史会话按 IPv4 归并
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

local function jstr(s)
  if s == nil then return '""' end
  s = tostring(s)
  s = s:gsub('\\', '\\\\'):gsub('"', '\\"'):gsub('[%z\1-\31\127]', function(c)
    return string.format('\\u%04x', string.byte(c))
  end)
  return '"' .. s .. '"'
end

local todayKey = os.date('%Y%m%d', now)
local todayStart = now - (os.date('*t', now).hour * 3600 + os.date('*t', now).min * 60 + os.date('*t', now).sec)
local days = {}
for i = 6, 0, -1 do days[#days + 1] = os.date('%Y%m%d', now - i * 86400) end

local agg = {}
local ipagg = {}
local aidcnt = {}
local pend = {}
for _, day in ipairs(days) do pend[#pend + 1] = { day = day, active = false } end
local function addRow(vip, host, aid, s, e, active, srcTs)
  if not host or host == '' then return end
  if vip == nil or vip == '' then return end
  vip = ip6map[tostring(vip):lower()] or vip
  if ipFilter ~= '' and vip ~= ipFilter then return end
  host = host:lower()
  local a = agg[host]
  if not a then
    a = { host = host, count = 0, first = s, last = e, active = 0, ips = {}, aidbest = '', aidbestn = 0 }
    agg[host] = a
  end
  a.count = a.count + 1
  if s < a.first then a.first = s end
  if e > a.last then a.last = e end
  if active and active > 0 then a.active = 1 end
  a.ips[vip] = true
  a._aidc = a._aidc or {}
  if aid and aid ~= '' then a._aidc[aid] = (a._aidc[aid] or 0) + 1 end
  -- 按终端维度累计（byip）
  local p = ipagg[vip .. '\t' .. host]
  if not p then
    p = { vip = vip, host = host, count = 0, first = s, last = e, active = 0, aidbest = '', aidbestn = 0 }
    ipagg[vip .. '\t' .. host] = p
  end
  p.count = p.count + 1
  if s < p.first then p.first = s end
  if e > p.last then p.last = e end
  if active and active > 0 then p.active = 1 end
  p._aidc = p._aidc or {}
  if aid and aid ~= '' then p._aidc[aid] = (p._aidc[aid] or 0) + 1 end
end

for _, p in ipairs(pend) do
  local f = io.open(SD .. '/' .. p.day .. '.tsv', 'rb')
  if f then
    for line in f:lines() do
      local vip, host, aid, s, e = line:match('^([^\t]+)\t([^\t]+)\t([^\t]*)\t(%d+)\t(%d+)$')
      if vip then addRow(vip, host, aid, tonumber(s) or 0, tonumber(e) or 0, 0) end
    end
    f:close()
  end
  if p.day == todayKey then
    local fa = io.open(SD .. '/active.tsv', 'rb')
    if fa then
      for line in fa:lines() do
        local vip, host, aid, s, l = line:match('^([^\t]+)\t([^\t]+)\t([^\t]*)\t(%d+)\t(%d+)$')
        if vip then
          local ss = tonumber(s) or 0
          if ss >= todayStart then addRow(vip, host, aid, ss, now, 1) end
        end
      end
      fa:close()
    end
  end
end

-- 今日流量字节（out.json rows: [src, host, bytes, last, n, aid]）
local okc, cjson = pcall(require, 'cjson')
if okc then
  local f = io.open('/tmp/visits/out.json', 'rb')
  if f then
    local txt = f:read('*a') or ''
    f:close()
    local okd, data = pcall(cjson.decode, txt)
    if okd and type(data) == 'table' and type(data.rows) == 'table' then
      for _, r in ipairs(data.rows) do
        if type(r) == 'table' then
          local h = tostring(r[2] or ''):lower()
          local b = tonumber(r[3]) or 0
          if h ~= '' and agg[h] then agg[h].bytes = (agg[h].bytes or 0) + b end
          local src = tostring(r[1] or '')
          src = ip6map[src:lower()] or src
          if h ~= '' and b > 0 and src:match('^%d+%.%d+%.%d+%.%d+$') then
            local p = ipagg[src .. '\t' .. h]
            if p then p.bytes = (p.bytes or 0) + b end
          end
        end
      end
    end
  end
end

local out = {}
for _, a in pairs(agg) do
  for aid, n in pairs(a._aidc or {}) do
    if n > a.aidbestn or (n == a.aidbestn and aid < a.aidbest) then a.aidbest = aid; a.aidbestn = n end
  end
  local ips = {}
  for vip in pairs(a.ips) do ips[#ips + 1] = vip end
  table.sort(ips)
  out[#out + 1] = { host = a.host, aid = a.aidbest or '', count = a.count, first = a.first, last = a.last,
    active = a.active, bytes = a.bytes or 0, ips = table.concat(ips, ',') }
end

-- 按终端聚合（byip）
local ipout = {}
for _, p in pairs(ipagg) do
  for aid, n in pairs(p._aidc or {}) do
    if n > p.aidbestn or (n == p.aidbestn and aid < p.aidbest) then p.aidbest = aid; p.aidbestn = n end
  end
  ipout[#ipout + 1] = { ip = p.vip, host = p.host, aid = p.aidbest or '', count = p.count, first = p.first,
    last = p.last, active = p.active, bytes = p.bytes or 0 }
end
table.sort(ipout, function(x, y)
  if x.ip ~= y.ip then return x.ip < y.ip end
  if x.last ~= y.last then return x.last > y.last end
  if x.count ~= y.count then return x.count > y.count end
  return x.host < y.host
end)
local LIMIP = 4000
if #ipout > LIMIP then
  local cut = {}
  for i = 1, LIMIP do cut[i] = ipout[i] end
  ipout = cut
end

table.sort(out, function(x, y)
  if x.last ~= y.last then return x.last > y.last end
  if x.count ~= y.count then return x.count > y.count end
  return x.host < y.host
end)

local total = #out
local LIM = 800
if #out > LIM then
  local cut = {}
  for i = 1, LIM do cut[i] = out[i] end
  out = cut
end

local buf = {}
buf[#buf + 1] = '{"ok":true,"now":' .. now .. ',"days":['
for i = 1, #days do
  if i > 1 then buf[#buf + 1] = ',' end
  buf[#buf + 1] = jstr(days[i])
end
buf[#buf + 1] = '],"total":' .. total .. ',"sites":['
for i = 1, #out do
  local o = out[i]
  if i > 1 then buf[#buf + 1] = ',' end
  buf[#buf + 1] = '[' .. jstr(o.host) .. ',' .. jstr(o.aid) .. ',' .. o.count .. ',' .. math.floor(o.first) .. ',' .. math.floor(o.last) .. ',' .. o.active .. ',' .. math.floor(o.bytes) .. ',' .. jstr(o.ips) .. ']'
end
buf[#buf + 1] = '],"byip":['
for i = 1, #ipout do
  local o = ipout[i]
  if i > 1 then buf[#buf + 1] = ',' end
  buf[#buf + 1] = '[' .. jstr(o.ip) .. ',' .. jstr(o.host) .. ',' .. jstr(o.aid) .. ',' .. o.count .. ',' .. math.floor(o.first) .. ',' .. math.floor(o.last) .. ',' .. o.active .. ',' .. math.floor(o.bytes) .. ']'
end
buf[#buf + 1] = ']}\n'
io.write(table.concat(buf))
