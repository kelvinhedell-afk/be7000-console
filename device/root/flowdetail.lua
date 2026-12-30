-- flowdetail.lua — 行为管理「流量统计」下钻数据：按天/小时给出 WAN 与逐终端流量。
-- 用法: lua flowdetail.lua <day> <hour> <range>
--   day: YYYY-MM-DD（空=今天）；hour: 0..23（空=全天）；range: 1..7（默认 7）
-- 数据源：acct/flow-YYYY-MM-DD.tsv（5 分钟增量，按小时归桶，保留 14 天）、
--         acct/hist-YYYY-MM-DD.tsv（每日合计，保留 30 天）、
--         acct/ipmac-YYYY-MM-DD.tsv（IP→MAC）、wan_state/wan_hours/wan_hourly.tsv/wan_daily、
--         /tmp/ctmon/tot.tsv 与 acct/last.tsv（实时尾量，仅今天）。
local ACC = '/data/monitor/acct'
local D = '/data/monitor'

local function readFile(p)
  local f = io.open(p, 'rb')
  if not f then return nil end
  local s = f:read('*a')
  f:close()
  return s
end

local function splitTab(line)
  local out = {}
  for f in (line .. '\t'):gmatch('([^\t]*)\t') do out[#out + 1] = f end
  return out
end

-- 本机 Lua 5.1.5 (double int32) 的 tonumber() 对 >2^32 的字符串会回绕
-- （实测 tonumber("9609995523")=1020060931），逐位解析可以拿到精确的 double。
-- 所有流量字节数都必须走这个函数。
local function num(v)
  if type(v) == 'number' then return v end
  local s = tostring(v or ''):match('%d+') or '0'
  local n = 0
  for d in s:gmatch('%d') do n = n * 10 + (d:byte() - 48) end
  return n
end

local today = os.date('%Y-%m-%d')
local selDay = arg[1] or ''
if not selDay:match('^%d%d%d%d%-%d%d%-%d%d$') then selDay = today end
local hour = nil
if arg[2] and arg[2] ~= '' then
  local h = tonumber(arg[2])
  if h and h >= 0 and h <= 23 then hour = h end
end
local rangeDays = tonumber(arg[3]) or 7
if rangeDays < 1 then rangeDays = 1 end
if rangeDays > 7 then rangeDays = 7 end

local function addDays(d, n)
  local y, m, dd = d:match('^(%d%d%d%d)%-(%d%d)%-(%d%d)$')
  y, m, dd = tonumber(y), tonumber(m), tonumber(dd)
  if not y then return d end
  local t = os.time({ year = y, month = m, day = dd, hour = 12 })
  return os.date('%Y-%m-%d', t + n * 86400)
end

-- 今天的实时尾量：tot.tsv − last.tsv（每台终端自上次 acct 快照以来的增量）
local tailUp, tailDn = {}, {}
if selDay == today then
  local ts = readFile('/tmp/ctmon/tot.tsv')
  if ts then
    local last = {}
    local ls = readFile(ACC .. '/last.tsv')
    if ls then
      for line in ls:gmatch('[^\n]+') do
        local a = splitTab(line)
        if #a >= 3 then last[a[1]] = { num(a[2]), num(a[3]) } end
      end
    end
    for line in ts:gmatch('[^\n]+') do
      local a = splitTab(line)
      if #a >= 3 then
        local ip = a[1]
        local cu, cd = num(a[2]), num(a[3])
        local lu, ld = 0, 0
        local lr = last[ip]
        if lr then lu, ld = lr[1], lr[2] end
        local du, dd = cu - lu, cd - ld
        if du < 0 then du = 0 end
        if dd < 0 then dd = 0 end
        if du > 0 or dd > 0 then
          tailUp[ip] = du
          tailDn[ip] = dd
        end
      end
    end
  end
end

-- 某一天的逐终端合计：今天 = flow + 实时尾量；历史日 = hist（缺失才回退 flow 合计）
local function readDayTotals(d)
  local up, dn = {}, {}
  local s = readFile(ACC .. '/flow-' .. d .. '.tsv')
  if s then
    for line in s:gmatch('[^\n]+') do
      local a = splitTab(line)
      if #a >= 5 and a[1] == d then
        local ip = a[3]
        up[ip] = (up[ip] or 0) + num(a[4])
        dn[ip] = (dn[ip] or 0) + num(a[5])
      end
    end
  end
  if d == today then
    for ip, v in pairs(tailUp) do up[ip] = (up[ip] or 0) + v end
    for ip, v in pairs(tailDn) do dn[ip] = (dn[ip] or 0) + v end
  else
    local hs = readFile(ACC .. '/hist-' .. d .. '.tsv')
    if hs then
      local hu, hd = {}, {}
      for line in hs:gmatch('[^\n]+') do
        local a = splitTab(line)
        if #a >= 3 then
          local ip = a[1]
          local u, v = num(a[2]), num(a[3])
          if u < 0 then u = 0 end
          if v < 0 then v = 0 end
          hu[ip] = u
          hd[ip] = v
        end
      end
      up, dn = hu, hd
    end
  end
  return up, dn
end

-- 所选日期的 24 小时分桶（逐终端），今天把实时尾量归入当前小时
local hourUp, hourDn = {}, {}
do
  local s = readFile(ACC .. '/flow-' .. selDay .. '.tsv')
  if s then
    for line in s:gmatch('[^\n]+') do
      local a = splitTab(line)
      if #a >= 5 and a[1] == selDay then
        local h = tonumber(a[2])
        if h and h >= 0 and h <= 23 then
          local ip = a[3]
          local t = hourUp[ip]
          if not t then t = {}; hourUp[ip] = t end
          local t2 = hourDn[ip]
          if not t2 then t2 = {}; hourDn[ip] = t2 end
          t[h] = (t[h] or 0) + num(a[4])
          t2[h] = (t2[h] or 0) + num(a[5])
        end
      end
    end
  end
  if selDay == today then
    local ch = tonumber(os.date('%H')) or 0
    for ip, u in pairs(tailUp) do
      local t = hourUp[ip]
      if not t then t = {}; hourUp[ip] = t end
      t[ch] = (t[ch] or 0) + u
    end
    for ip, v in pairs(tailDn) do
      local t = hourDn[ip]
      if not t then t = {}; hourDn[ip] = t end
      t[ch] = (t[ch] or 0) + v
    end
  end
end

-- 高峰小时：所选日期内 up+down 最大的小时（全 0/无数据 → -1）
local peak = {}
do
  local all = {}
  for ip in pairs(hourUp) do all[ip] = true end
  for ip in pairs(hourDn) do all[ip] = true end
  for ip in pairs(all) do
    local t = hourUp[ip] or {}
    local t2 = hourDn[ip] or {}
    local best, bh = 0, -1
    for h = 0, 23 do
      local v = (t[h] or 0) + (t2[h] or 0)
      if v > best then best = v; bh = h end
    end
    if bh >= 0 then peak[ip] = bh end
  end
end

local dayUp, dayDn = readDayTotals(selDay)

-- 近 rangeDays 天窗口 [selDay-(N-1), selDay]
local rangeUp, rangeDn, activeDays = {}, {}, {}
local winStart = addDays(selDay, -(rangeDays - 1))
for i = rangeDays - 1, 0, -1 do
  local d = addDays(selDay, -i)
  local u, v
  if d == selDay then u, v = dayUp, dayDn else u, v = readDayTotals(d) end
  local seen = {}
  for ip, x in pairs(u) do
    rangeUp[ip] = (rangeUp[ip] or 0) + x
    seen[ip] = true
  end
  for ip, x in pairs(v) do
    rangeDn[ip] = (rangeDn[ip] or 0) + x
    seen[ip] = true
  end
  for ip in pairs(seen) do
    if (u[ip] or 0) + (v[ip] or 0) > 0 then activeDays[ip] = (activeDays[ip] or 0) + 1 end
  end
end

local selUp, selDn = {}, {}
if hour then
  for ip, t in pairs(hourUp) do selUp[ip] = t[hour] or 0 end
  for ip, t in pairs(hourDn) do selDn[ip] = t[hour] or 0 end
else
  selUp, selDn = dayUp, dayDn
end

local ipSet = {}
for ip in pairs(dayUp) do ipSet[ip] = true end
for ip in pairs(dayDn) do ipSet[ip] = true end
for ip in pairs(rangeUp) do ipSet[ip] = true end
for ip in pairs(rangeDn) do ipSet[ip] = true end

-- IP → MAC（当天 ipmac 表；缺则用当前邻居表）
local macOf = {}
do
  local s = readFile(ACC .. '/ipmac-' .. selDay .. '.tsv')
  if s then
    for line in s:gmatch('[^\n]+') do
      local ip, mac = line:match('^(%S+)%s+(%S+)')
      if ip and mac and mac ~= '00:00:00:00:00:00' then macOf[ip] = mac:upper() end
    end
  end
  local s2 = readFile('/tmp/ctmon/mac2ip.tsv')
  if s2 then
    for line in s2:gmatch('[^\n]+') do
      local mac, ip = line:match('^(%S+)%s+(%S+)')
      if ip and mac and not macOf[ip] and mac ~= '00:00:00:00:00:00' then macOf[ip] = mac:upper() end
    end
  end
end

-- ── WAN ─────────────────────────────────────────────────────────────────────
-- wan_state 由 wanstat.sh 每分钟写：sday brx btx arx atx lrx ltx iface
-- 当天 = arx + lrx - brx（lrx 是上次采样的 /proc/net/dev 原始值；
-- 不用实时 /proc/net/dev：pppoe-wan 重拨后计数器会归零，和 brx 不可比）
local function wanLive()
  local s = readFile(D .. '/wan_state')
  if not s then return 0, 0 end
  local a = {}
  for x in s:gmatch('%S+') do a[#a + 1] = x end
  local sday, brx, btx, arx, atx, lrx, ltx = a[1], num(a[2]), num(a[3]), num(a[4]), num(a[5]), num(a[6]), num(a[7])
  if sday == today then
    local rx, tx = arx + lrx - brx, atx + ltx - btx
    if rx < 0 then rx = 0 end
    if tx < 0 then tx = 0 end
    return rx, tx
  end
  return 0, 0
end

local wanDaily = {}
do
  local s = readFile(D .. '/wan_daily')
  if s then
    for line in s:gmatch('[^\n]+') do
      local d, rx, tx = line:match('^(%S+)%s+(%d+)%s+(%d+)')
      if d then wanDaily[d] = { num(rx), num(tx) } end
    end
  end
end

local wanTodayRx, wanTodayTx = wanLive()
local function wanDayFor(d)
  if d == today then return wanTodayRx, wanTodayTx, true end
  local m = wanDaily[d]
  if m then return m[1], m[2], true end
  return 0, 0, false
end

local function wanHoursFor(d)
  if d == today then
    local s = readFile(D .. '/wan_hours')
    if not s then return nil end
    local lines = {}
    for line in s:gmatch('[^\n]+') do lines[#lines + 1] = line end
    if lines[1] ~= d then return nil end
    local rx, tx = {}, {}
    local i = 0
    for x in ((lines[2] or '') .. ' '):gmatch('%S+') do i = i + 1; if i <= 24 then rx[i - 1] = num(x) end end
    i = 0
    for x in ((lines[3] or '') .. ' '):gmatch('%S+') do i = i + 1; if i <= 24 then tx[i - 1] = num(x) end end
    return rx, tx
  end
  local s = readFile(D .. '/wan_hourly.tsv')
  if not s then return nil end
  for line in s:gmatch('[^\n]+') do
    local dd = line:match('^(%S+)')
    if dd == d then
      local a = {}
      for x in line:gmatch('%S+') do a[#a + 1] = num(x) end
      if #a >= 49 then
        local rx, tx = {}, {}
        for h = 0, 23 do rx[h] = a[2 + h]; tx[h] = a[26 + h] end
        return rx, tx
      end
    end
  end
  return nil
end

local wdRx, wdTx, wdAvail = wanDayFor(selDay)
local hoursRx, hoursTx = wanHoursFor(selDay)
local wSelRx, wSelTx = wdRx, wdTx
if hour then
  if hoursRx then wSelRx, wSelTx = hoursRx[hour], hoursTx[hour] else wSelRx, wSelTx = 0, 0 end
end
local wRangeRx, wRangeTx = 0, 0
for i = rangeDays - 1, 0, -1 do
  local rx, tx = wanDayFor(addDays(selDay, -i))
  wRangeRx = wRangeRx + rx
  wRangeTx = wRangeTx + tx
end

-- 输出：按近 N 天流量降序
local ids = {}
for ip in pairs(ipSet) do ids[#ids + 1] = ip end
table.sort(ids, function(a, b)
  local ra = (rangeUp[a] or 0) + (rangeDn[a] or 0)
  local rb = (rangeUp[b] or 0) + (rangeDn[b] or 0)
  if ra ~= rb then return ra > rb end
  return a < b
end)

local sumDayU, sumDayD, sumSelU, sumSelD, sumRangeU, sumRangeD = 0, 0, 0, 0, 0, 0
for _, ip in ipairs(ids) do
  sumDayU = sumDayU + (dayUp[ip] or 0)
  sumDayD = sumDayD + (dayDn[ip] or 0)
  sumSelU = sumSelU + (selUp[ip] or 0)
  sumSelD = sumSelD + (selDn[ip] or 0)
  sumRangeU = sumRangeU + (rangeUp[ip] or 0)
  sumRangeD = sumRangeD + (rangeDn[ip] or 0)
end

local function esc(s)
  s = tostring(s)
  s = s:gsub('\\', '\\\\'):gsub('"', '\\"'):gsub('[\r\n\t]', ' ')
  return s
end

local o = {}
o[#o + 1] = '{"today":"' .. today .. '","sel":{"kind":"' .. (hour and 'hour' or 'day') .. '","day":"' .. selDay .. '","hour":' .. (hour ~= nil and tostring(hour) or 'null') .. '}'
o[#o + 1] = ',"range":{"from":"' .. winStart .. '","to":"' .. selDay .. '","days":' .. rangeDays .. '}'
o[#o + 1] = ',"wan":{"day":{"rx":' .. wdRx .. ',"tx":' .. wdTx .. ',"total":' .. (wdRx + wdTx) .. ',"avail":' .. (wdAvail and 'true' or 'false') .. '}'
o[#o + 1] = ',"sel":{"rx":' .. wSelRx .. ',"tx":' .. wSelTx .. ',"total":' .. (wSelRx + wSelTx) .. '}'
o[#o + 1] = ',"range":{"rx":' .. wRangeRx .. ',"tx":' .. wRangeTx .. ',"total":' .. (wRangeRx + wRangeTx) .. '}'
o[#o + 1] = ',"hours":'
if hoursRx then
  local t = {}
  for h = 0, 23 do t[#t + 1] = '[' .. (hoursRx[h] or 0) .. ',' .. (hoursTx[h] or 0) .. ']' end
  o[#o + 1] = '[' .. table.concat(t, ',') .. ']'
else
  o[#o + 1] = 'null'
end
o[#o + 1] = '},"devices":['
local items = {}
for _, ip in ipairs(ids) do
  local pk = peak[ip]
  items[#items + 1] = '{"ip":"' .. esc(ip) .. '","mac":"' .. esc(macOf[ip] or '') .. '","day":[' .. (dayUp[ip] or 0) .. ',' .. (dayDn[ip] or 0) .. '],"sel":[' .. (selUp[ip] or 0) .. ',' .. (selDn[ip] or 0) .. '],"range":[' .. (rangeUp[ip] or 0) .. ',' .. (rangeDn[ip] or 0) .. '],"days":' .. (activeDays[ip] or 0) .. ',"peak":' .. (pk ~= nil and tostring(pk) or '-1') .. '}'
end
o[#o + 1] = table.concat(items, ',') .. ']'
o[#o + 1] = ',"sum":{"day":[' .. sumDayU .. ',' .. sumDayD .. '],"sel":[' .. sumSelU .. ',' .. sumSelD .. '],"range":[' .. sumRangeU .. ',' .. sumRangeD .. ']}'
o[#o + 1] = '}'
io.write(table.concat(o))
