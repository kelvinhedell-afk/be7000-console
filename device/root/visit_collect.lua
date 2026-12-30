-- visit_collect.lua — 概览「正在访问」与行为管理「应用访问分布」的数据采集核心
-- 设计原则：宁可标为未识别（unknown），绝不把无依据的字节张冠李戴到某个 App 上。
--
-- 数据源组合（双通道互补，且用源端口去重防双算）：
--   A. Clash /connections（覆盖所有经 Clash 的连接，自带 host 或 sniffHost 与精确上下行字节）
--      - host 为空时尝试 sniffHost，再尝试 DNS 反查缓存与 CIDR 特征，仍无域名则进 unknown（不编造）
--   B. /proc/net/nf_conntrack 增量（覆盖未走 Clash 的直连 TCP、UDP/443 QUIC、短连接 TIME_WAIT 残留）
--      - 跳过 Clash 已占用的 (srcIP|sport) 连接，避免与 A 重复计数
--      - 域名反查优先级：fake-IP(198.18.x) 1:1 反查 > 该客户端自身 DNS 解析记录 > 全网唯一域名 IP > CIDR 特征库
--   C. AdGuard querylog 窗口聚合（dns 字段：按客户端 IP 统计窗口内真实查询的非后台域名及次数）
--
-- 输出文件：/tmp/visits/out.json
--   { ok, ts, win, live, clash, rows:[[srcIP, host, bytes, last, n, appId], ...], dns:[[clientIP, host, count, last, appId], ...], unknown:[[srcIP, bytes], ...], quic:[] }
--   rows 里的 src 统一是客户端 IP（无歧义对应「每个 IP 客户端」），appId 由 libmatch.lua 域名/CIDR 规则精确给出

local cjson = require('cjson')
local dir = '/data/monitor'
local D = '/tmp/visits'
local mode = arg[1] or 'collect'

local lm = dofile(dir .. '/libmatch.lua')
local ctx = lm.load({ dir = dir })

local function readFile(p)
  local f = io.open(p, 'rb')
  if not f then return nil end
  local s = f:read('*a')
  f:close()
  return s
end

local function writeAtomic(p, s)
  -- 本机 Lua 没有 os.getpid（posix 库也无 getpid），用表地址作为进程内唯一后缀做原子写
  local uid = tostring({}):match('0x%x+') or tostring(math.random(1000000))
  local tmp = p .. '.tmp.' .. uid
  local f = io.open(tmp, 'wb')
  if not f then return false end
  f:write(s)
  f:close()
  os.rename(tmp, p)
  return true
end

local function jstr(s)
  if s == nil then return '""' end
  s = tostring(s)
  s = s:gsub('\\', '\\\\'):gsub('"', '\\"'):gsub('[%z\1-\31\127]', function(c)
    return string.format('\\u%04x', string.byte(c))
  end)
  return '"' .. s .. '"'
end

-- 精确 UTC epoch（AGH time 字段形如 2026-12-28T15:04:54.317519Z，不带本地时区偏移）
local function days_from_civil(y, m, d)
  if m <= 2 then y = y - 1 end
  local era = math.floor(y / 400)
  local yoe = y - era * 400
  local mp = m + (m > 2 and -3 or 9)
  local doy = math.floor((153 * mp + 2) / 5) + d - 1
  local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
  return era * 146097 + doe - 719468
end

local function parseIsoTs(t)
  if type(t) ~= 'string' then return 0 end
  local y, m, d, hh, mm, ss = t:match('^(%d+)%-(%d+)%-(%d+)T(%d+):(%d+):(%d+)')
  if not y then return 0 end
  return days_from_civil(tonumber(y), tonumber(m), tonumber(d)) * 86400
    + tonumber(hh) * 3600 + tonumber(mm) * 60 + tonumber(ss)
end

local function cleanHost(h)
  if not h or type(h) ~= 'string' then return '' end
  h = h:lower():gsub('^%s+', ''):gsub('%s+$', ''):gsub('%.+$', '')
  h = h:gsub('[^a-z0-9%._%-]', '')
  if h == '' or #h > 253 or h:find('..', 1, true) then return '' end
  return h
end

-- 把 IPv6 客户端地址通过邻居表 MAC 归一到该设备的 IPv4 地址：
-- 同一条连接在 Clash/conntrack 里可能是 v6 源地址，而 DNS querylog 里该设备用 v4 查询，不归一就会「找不到 DNS 反查 + 同一台手机拆成两台」
local macTo4 = {}
local ip6To4 = {}
do
  local f = io.open('/proc/net/arp', 'r')
  if f then
    for line in f:lines() do
      local ip, hwtype, flags, mac = line:match('^(%S+)%s+(%S+)%s+(%S+)%s+(%S+)')
      if ip and mac and flags and (tonumber(flags, 16) or 0) % 4 >= 2 and not ip:match('^169%.254%.') and not ip:match('^172%.17%.') then
        mac = mac:lower()
        if mac ~= '00:00:00:00:00:00' and (not macTo4[mac] or ip:match('^192%.168%.31%.')) then macTo4[mac] = ip end
      end
    end
    f:close()
  end
  local pn = io.popen('ip -6 neigh show 2>/dev/null')
  if pn then
    for line in pn:lines() do
      local a, dev, mac = line:match('^(%S+)%s+dev%s+(%S+)%s+lladdr%s+(%S+)')
      -- fe80 链路本地地址也落盘：iPhone 发 DNS 时源地址常是 fe80::，上网记录要靠它认回设备
      if a and dev and mac and (dev == 'br-lan' or dev == 'br-miot' or dev:match('^br%-')) and not line:match('FAILED') then
        local v4 = macTo4[mac:lower()]
        if v4 then ip6To4[a:lower()] = v4 end
      end
    end
    pn:close()
  end
end
-- IPv6 隐私地址 → IPv4 设备的映射持久化（/data/monitor/visits/ip6map.tsv）
-- 手机隐私 IPv6 地址会轮换、邻居项会变 FAILED；只在内存里临时查邻居表的话，
-- 事后看历史会话 / 网站访问时同一台设备会拆成 IPv6 + IPv4 两个终端。这里把
-- 邻居表确认过的映射和「同域名唯一 IPv4 设备」学到的映射落盘，读历史时也能归并。
local IP6MAP = dir .. '/visits/ip6map.tsv'
local ip6Dirty = false
local ip6MapOrig = ''
do
  local s = readFile(IP6MAP)
  if s then
    ip6MapOrig = s
    local now0 = os.time()
    for line in s:gmatch('[^\n]+') do
      local a, v4, ts = line:match('^([%x:]+)\t([%d%.]+)\t(%d+)$')
      if a and v4 and (now0 - (tonumber(ts) or 0)) < 30 * 86400 then
        ip6To4[a:lower()] = v4
      end
    end
  end
end
local function saveIp6Map()
  local now0 = os.time()
  local pn = io.popen('ip -6 neigh show 2>/dev/null')
  if pn then
    for line in pn:lines() do
      local a, dev, mac = line:match('^(%S+)%s+dev%s+(%S+)%s+lladdr%s+(%S+)')
      if a and dev and mac and (dev == 'br-lan' or dev == 'br-miot' or dev:match('^br%-')) and not line:match('FAILED') and a:sub(1, 4) ~= 'fe80' then
        local v4 = macTo4[mac:lower()]
        if v4 then ip6To4[a:lower()] = v4 end
      end
    end
    pn:close()
  end
  local lines, n = {}, 0
  for a, v4 in pairs(ip6To4) do
    n = n + 1
    lines[#lines + 1] = a .. '\t' .. v4 .. '\t' .. now0
  end
  if n > 400 then return end
  table.sort(lines)
  local content = table.concat(lines, '\n') .. (n > 0 and '\n' or '')
  if content ~= ip6MapOrig then
    writeAtomic(IP6MAP, content)
    ip6MapOrig = content
  end
end
local function normClient(ip)
  if not ip or ip == '' then return '' end
  if ip:find(':', 1, true) then return ip6To4[ip:lower()] or ip end
  return ip
end

local function isFakeIP(ip)
  return type(ip) == 'string' and ip:sub(1, 7) == '198.18.' or (type(ip) == 'string' and ip:sub(1, 7) == '198.19.')
end

-- =========================================================================
-- 模式 1：dnsupdate —— 解析 /tmp/visits/qlog.json，生成 IP→域名 与 窗口DNS 缓存
-- =========================================================================
if mode == 'dnsupdate' then
  local raw = readFile(D .. '/qlog.json')
  if not raw or #raw < 20 then os.exit(1) end
  local ok, j = pcall(cjson.decode, raw)
  if not ok or type(j) ~= 'table' or type(j.data) ~= 'table' then os.exit(1) end

  local now = os.time()
  -- 1) 把持久化历史缓存（最近 2 小时）读进来，补 TTL 过期或客户端未重复查询的记录
  local cipBest = {}   -- "cip|ip" -> { dom=, ts=, bg= }
  local ipDoms = {}    -- ip -> { dom1=true, ... }（仅非后台域名计入唯一性）
  local dnsAgg = {}    -- "cip|name" -> { c, last }

  local old = readFile(D .. '/ipmap_store.tsv')
  if old then
    for line in old:gmatch('[^\n]+') do
      local ip, cip, dom, ts = line:match('^([^\t]+)\t([^\t]+)\t([^\t]+)\t(%d+)$')
      ts = tonumber(ts or '0') or 0
      if ip and cip and dom and ts >= now - 7200 then
        local k = cip .. '|' .. ip
        local cur = cipBest[k]
        if not cur or ts >= cur.ts then cipBest[k] = { dom = dom, ts = ts } end
        ipDoms[ip] = ipDoms[ip] or {}
        ipDoms[ip][dom] = true
      end
    end
  end

  for i = 1, #j.data do
    local e = j.data[i]
    local q = type(e.question) == 'table' and e.question or {}
    local name = cleanHost(q.name)
    local cip = normClient(type(e.client) == 'string' and e.client or '')
    local ts = parseIsoTs(e.time)
    if name ~= '' and name:find('.', 1, true) and cip ~= '' and cip ~= '127.0.0.1' and cip ~= '::1' and ts > 0 and ts <= now + 60 then
      local bg = lm.is_bg(ctx, name)
      if not bg and ts >= now - 7200 then
        local dk = cip .. '\t' .. name
        local da = dnsAgg[dk]
        if da then da.c = da.c + 1; if ts > da.last then da.last = ts end
        else dnsAgg[dk] = { c = 1, last = ts } end
      end
      if type(e.answer) == 'table' and not bg then
        for a = 1, #e.answer do
          local an = e.answer[a]
          local at = an.type
          local val = type(an.value) == 'string' and an.value or ''
          if (at == 'A' or at == 1) and val:match('^%d+%.%d+%.%d+%.%d+$') then
            local k = cip .. '|' .. val
            local cur = cipBest[k]
            if not cur or ts >= cur.ts then cipBest[k] = { dom = name, ts = ts } end
            ipDoms[val] = ipDoms[val] or {}
            ipDoms[val][name] = true
          elseif (at == 'AAAA' or at == 28) and val:find(':', 1, true) then
            local k = cip .. '|' .. val:lower()
            local cur = cipBest[k]
            if not cur or ts >= cur.ts then cipBest[k] = { dom = name, ts = ts } end
            ipDoms[val:lower()] = ipDoms[val:lower()] or {}
            ipDoms[val:lower()][name] = true
          end
        end
      end
    end
  end

  -- 输出 ipmap（全网视角）：fake-IP 全部保留 1:1；真实 IP 只在「只解析到 1 个非后台域名」时写
  local outIp = {}
  local store = {}
  for ip, set in pairs(ipDoms) do
    local cnt = 0
    local one = ''
    for d in pairs(set) do cnt = cnt + 1; one = d end
    if isFakeIP(ip) then
      -- fake-IP 可能累计多条历史域名（IP 复用）：取最新一次非后台
      local bestDom, bestTs = nil, -1
      for k, v in pairs(cipBest) do
        local c, dip = k:match('^([^|]+)|(.+)$')
        if dip == ip and v.ts >= bestTs then bestDom, bestTs = v.dom, v.ts end
      end
      if bestDom then outIp[#outIp + 1] = ip .. '\t' .. bestDom end
    elseif cnt == 1 then
      outIp[#outIp + 1] = ip .. '\t' .. one
    end
  end

  -- 输出 cipmap（按客户端精确匹配，非后台优先）与历史缓存
  local outCip = {}
  for k, v in pairs(cipBest) do
    local cip, ip = k:match('^([^|]+)|(.+)$')
    if cip and ip then
      outCip[#outCip + 1] = cip .. '\t' .. ip .. '\t' .. v.dom
      store[#store + 1] = ip .. '\t' .. cip .. '\t' .. v.dom .. '\t' .. tostring(v.ts)
    end
  end

  -- dnswin：窗口 DNS 活动，按次数排序截断 4000 条
  local dlist = {}
  for k, v in pairs(dnsAgg) do
    if v.last >= now - 3600 then
      local cip, name = k:match('^([^\t]+)\t(.+)$')
      if cip and name then dlist[#dlist + 1] = { cip = cip, name = name, c = v.c, last = v.last } end
    end
  end
  table.sort(dlist, function(a, b) if a.c ~= b.c then return a.c > b.c end return a.last > b.last end)
  local outDns = {}
  for i = 1, math.min(#dlist, 4000) do
    local d = dlist[i]
    outDns[#outDns + 1] = d.cip .. '\t' .. d.name .. '\t' .. d.c .. '\t' .. d.last
  end

  writeAtomic(D .. '/ipmap.tsv', table.concat(outIp, '\n') .. '\n')
  writeAtomic(D .. '/cipmap.tsv', table.concat(outCip, '\n') .. '\n')
  writeAtomic(D .. '/ipmap_store.tsv', table.concat(store, '\n') .. '\n')
  writeAtomic(D .. '/dnswin.tsv', table.concat(outDns, '\n') .. '\n')
  os.exit(0)
end

-- =========================================================================
-- 模式 2：collect —— 汇总 Clash + conntrack 增量并输出窗口聚合 JSON
-- =========================================================================
local WIN = tonumber(mode) or 600
if WIN < 60 then WIN = 60 elseif WIN > 3600 then WIN = 3600 end
local now = os.time()

-- 滑动窗口分桶：字节按分钟累计进桶，超窗的桶丢弃。
-- 旧实现只按「最后活跃时间」过期：只要连接一直有流量，bytes 就永远累加（一个连接能攒到 GB 级），
-- 「近 10 分钟」的数字实际是「自会话开始以来的累计」。见 docs/VISITS.md §16。
local function bAdd(b, t, v)
  if not b or not v or v <= 0 then return end
  local m = math.floor(t / 60) * 60
  b[m] = (b[m] or 0) + v
end
local function bSum(b, t)
  local cut = t - WIN
  local s = 0
  for m, v in pairs(b) do
    if m + 60 <= cut then b[m] = nil else s = s + v end
  end
  return s
end
local function bStr(b)
  local ks = {}
  for m in pairs(b) do ks[#ks + 1] = m end
  table.sort(ks)
  local out = {}
  for _, m in ipairs(ks) do out[#out + 1] = m .. ':' .. math.floor(b[m]) end
  return table.concat(out, ',')
end
local function bParse(s)
  local b = {}
  if not s or s == '' then return b end
  for m, v in s:gmatch('(%d+):(%d+)') do b[tonumber(m)] = tonumber(v) or 0 end
  return b
end

-- 单实例锁：cron 的 visit_auto.sh 与 CGI（visits/sessions）可能同时触发 collect，后到者直接退出
os.execute('mkdir -p "' .. D .. '" 2>/dev/null')
local luaLock = D .. '/.lua.lock'
do
  local got = (os.execute('mkdir "' .. luaLock .. '" 2>/dev/null') == 0)
  if not got then
    local ts = tonumber(readFile(luaLock .. '/ts') or '0') or 0
    if ts > 0 and (now - ts) > 60 then
      os.execute('rm -rf "' .. luaLock .. '"')
      got = (os.execute('mkdir "' .. luaLock .. '" 2>/dev/null') == 0)
    end
  end
  if not got then return end
  writeAtomic(luaLock .. '/ts', tostring(now))
end

-- 1) 本机 IP 集合（排除路由器自身流量、Docker 网桥流量）
local ownIP = { ['127.0.0.1'] = true }
local pip = io.popen("ip -4 addr show 2>/dev/null | awk '/inet / {print $2}' | cut -d/ -f1")
if pip then
  for line in pip:lines() do
    line = line:gsub('%s+', '')
    if line ~= '' then ownIP[line] = true end
  end
  pip:close()
end

local function isLanClientIP(ip)
  if not ip or ip == '' or ownIP[ip] then return false end
  if ip:find(':', 1, true) then
    local l = ip:lower()
    return not (l:sub(1, 4) == 'fe80' or l:sub(1, 2) == 'ff' or l == '::1')
  end
  if ip:sub(1, 10) == '192.168.' then return true end
  if ip:sub(1, 3) == '10.' then
    -- 排除路由器 WAN 网段 10.160.x.x（上游 ISP 内网）——仅保留本机 LAN 网段，若 LAN 是 192.168 则 WAN 10.x 上游设备非终端
    -- 检查是否是本机 br-lan/br-miot 同段或 DHCP 客户端（ip neigh）
    return false
  end
  local m = ip:match('^172%.(%d+)%.')
  if m then
    local n = tonumber(m)
    if n >= 16 and n <= 31 and n ~= 17 then return true end
  end
  return false
end

-- 把 IP neigh 里的非网关邻居也视为 LAN 客户端（兼容 LAN 是 10.x 段的情况）
local neighIP = {}
local pneigh = io.popen('ip neigh show 2>/dev/null')
if pneigh then
  for line in pneigh:lines() do
    local a = line:match('^(%S+)')
    if a and not a:find(':', 1, true) and not a:match(' FAILED$') then neighIP[a] = true end
  end
  pneigh:close()
end
local function isClientIP(ip)
  if not ip or ownIP[ip] then return false end
  if isLanClientIP(ip) then return true end
  if neighIP[ip] and not ip:match('^10%.160%.') then return true end
  return false
end

local function isPublicDest(ip)
  if not ip or ip == '' then return false end
  if ip:find(':', 1, true) then
    local l = ip:lower()
    if l == '::1' or l:sub(1, 4) == 'fe80' or l:sub(1, 2) == 'ff' then return false end
    if l:sub(1, 2) == 'fc' or l:sub(1, 2) == 'fd' then return false end
    return true
  end
  if isFakeIP(ip) then return true end
  if ip:sub(1, 3) == '10.' or ip:sub(1, 10) == '192.168.' or ip:sub(1, 4) == '127.' then return false end
  if ip:sub(1, 8) == '169.254.' or ip == '0.0.0.0' or ip == '255.255.255.255' then return false end
  local m = ip:match('^172%.(%d+)%.')
  if m and tonumber(m) >= 16 and tonumber(m) <= 31 then return false end
  local a = tonumber(ip:match('^(%d+)%.'))
  if a and (a >= 224 or a == 0) then return false end
  return true
end

-- 2) 读入 DNS 反查表
local ipDomain = {}
local cipDomain = {}
do
  local s = readFile(D .. '/ipmap.tsv')
  if s then
    for line in s:gmatch('[^\n]+') do
      local ip, dom = line:match('^([^\t]+)\t([^\t]+)$')
      if ip and dom and not isFakeIP(ip) then ipDomain[ip] = dom end
      if ip and dom and isFakeIP(ip) then ipDomain[ip] = dom end
    end
  end
  s = readFile(D .. '/cipmap.tsv')
  if s then
    for line in s:gmatch('[^\n]+') do
      local cip, ip, dom = line:match('^([^\t]+)\t([^\t]+)\t([^\t]+)$')
      if cip and ip and dom then cipDomain[cip .. '|' .. ip] = dom end
    end
  end
end

-- Clash 会话学习到的 (客户端, 目标IP)->域名 映射（持久化 30 分钟，弥补不走 AdGuard/DoH 直连或历史 DNS 过期时的纯 IP 流）
local learned = {}
do
  local s = readFile(D .. '/clash_ip.tsv')
  if s then
    for line in s:gmatch('[^\n]+') do
      local cip, ip, dom, ts = line:match('^([^\t]+)\t([^\t]+)\t([^\t]+)\t(%d+)$')
      if cip and ip and dom and ts and (now - tonumber(ts)) <= 1800 and not isFakeIP(ip) then
        learned[cip .. '|' .. ip] = { dom = dom, ts = tonumber(ts) }
        if cipDomain[cip .. '|' .. ip] == nil then cipDomain[cip .. '|' .. ip] = dom end
        if ipDomain[ip] == nil then ipDomain[ip] = dom end
      end
    end
  end
end
local function learnDip(sip, dip, dom)
  if not sip or not dip or not dom or dom == '' or isFakeIP(dip) then return end
  if not dip:find('%.') or not dom:find('.', 1, true) then return end
  local k = sip .. '|' .. dip
  learned[k] = { dom = dom, ts = now }
  cipDomain[k] = dom
  if ipDomain[dip] == nil then ipDomain[dip] = dom end
end

-- 3) Clash /connections 处理（增量 + 占用端口集合）
local clashSport = {}
local cbytes = {}     -- id -> totalBytes
local cprev = {}      -- id -> totalBytes (上次快照)
local clashLive = 0
local clashOk = 0
local addAgg = {}     -- key = srcIP \t host -> { bytes, last, n }
local addBg = {}      -- srcIP -> { src, bytes, last }（系统自动流量：推送保活/自动更新/时间同步/证书校验/统计上报等，单独累计，不进前台访问榜）

local function addBgBytes(src, b)
  if not src or not b or b <= 0 then return end
  local e = addBg[src]
  if not e then e = { src = src, bytes = 0, last = now }; addBg[src] = e end
  e.bytes = e.bytes + b
  e.last = now
end

local prevCbRaw = readFile(D .. '/cbytes.tsv')
if prevCbRaw then
  for line in prevCbRaw:gmatch('[^\n]+') do
    local id, b = line:match('^([^\t]+)\t(%d+)$')
    if id and b then cprev[id] = tonumber(b) end
  end
end

local curRaw = readFile(D .. '/cur.json')
if curRaw and #curRaw >= 20 then
  local ok, j = pcall(cjson.decode, curRaw)
  if ok and type(j) == 'table' and type(j.connections) == 'table' then
    clashOk = 1
    for i = 1, #j.connections do
      local c = j.connections[i]
      local m = type(c.metadata) == 'table' and c.metadata or {}
      local sip = normClient(type(m.sourceIP) == 'string' and m.sourceIP or '')
      local sport = type(m.sourcePort) == 'string' and m.sourcePort or ''
      if sip ~= '' and sport ~= '' then clashSport[sip .. '|' .. sport] = true end
      if isClientIP(sip) then
        clashLive = clashLive + 1
        local id = type(c.id) == 'string' and c.id or ''
        local tot = (tonumber(c.upload) or 0) + (tonumber(c.download) or 0)
        local add = 0
        local isNew = false
        if id ~= '' then
          if cprev[id] then
            add = tot - cprev[id]
            if add < 0 then add = (tot < 1048576) and tot or 0 end
          else
            add = (tot < 20971520) and tot or 0
            isNew = true
          end
          cbytes[id] = tot
        end
        if add > 0 or isNew then
          local host = cleanHost(m.host)
          if host == '' then host = cleanHost(m.sniffHost) end
          local ldip = type(m.destinationIP) == 'string' and m.destinationIP or ''
          if host ~= '' and ldip ~= '' then learnDip(sip, ldip, host) end
          local appId = nil
          local dip = type(m.destinationIP) == 'string' and m.destinationIP or ''
          if host == '' and dip ~= '' then
            host = cipDomain[sip .. '|' .. dip] or ipDomain[dip] or ''
          end
          if host == '' then
            local cid = lm.match_ip(ctx, dip)
            if cid then
              appId = cid
              host = lm.cid_host(ctx, cid, dip)
            end
          end
          if host ~= '' and lm.is_bg(ctx, host) then
            if add > 0 then addBgBytes(sip, add) end
          elseif host ~= '' then
            local k = sip .. '\t' .. host
            local e = addAgg[k]
            if not e then e = { src = sip, host = host, bytes = 0, last = now, n = 0, aid = appId or '' }; addAgg[k] = e end
            if not e.aid and appId then e.aid = appId end
            e.bytes = e.bytes + add
            if add > 0 then e.last = now end
            e.n = e.n + (isNew and 1 or 0)
          elseif add > 0 then
            local k = sip .. '\t-unknown-'
            local e = addAgg[k]
            if not e then e = { src = sip, host = '', bytes = 0, last = now, n = 0, unk = true, aid = '' }; addAgg[k] = e end
            e.bytes = e.bytes + add
            e.last = now
          end
        end
      end
    end
  end
end
-- 持久化学习到的 (cip,dip)->domain（保留 30 分钟内有效记录）
do
  local lines = {}
  for k, v in pairs(learned) do
    if (now - v.ts) <= 1800 then
      local cip, ip = k:match('^([^|]+)|(.+)$')
      if cip and ip then lines[#lines + 1] = cip .. '\t' .. ip .. '\t' .. v.dom .. '\t' .. tostring(v.ts) end
    end
  end
  writeAtomic(D .. '/clash_ip.tsv', table.concat(lines, '\n') .. (#lines > 0 and '\n' or ''))
end
-- 持久化 cbytes（本轮未出现的 id 不留，防止陈旧；若 Clash 本轮拉取失败则保留上一轮）
if clashOk == 1 then
  local lines = {}
  for id, b in pairs(cbytes) do lines[#lines + 1] = id .. '\t' .. tostring(b) end
  writeAtomic(D .. '/cbytes.tsv', table.concat(lines, '\n') .. '\n')
end

-- 4) conntrack 非 Clash 流增量
local ctprev = {}
local prevCt = readFile(D .. '/ctprev.tsv')
if prevCt then
  for line in prevCt:gmatch('[^\n]+') do
    local k, b = line:match('^([^\t]+)\t(%d+)$')
    if k and b then ctprev[k] = tonumber(b) end
  end
end

local ctcurLines = {}
local ctf = io.open('/proc/net/nf_conntrack', 'r')
if ctf then
  for line in ctf:lines() do
    local proto = nil
    local sip, dip, sport, dport, b1, b2 = nil, nil, nil, nil, nil, nil
    for t in line:gmatch('%S+') do
      if not proto then
        if t == 'tcp' or t == 'udp' then proto = t end
      elseif not sip and t:sub(1, 4) == 'src=' then sip = t:sub(5)
      elseif not dip and t:sub(1, 4) == 'dst=' then dip = t:sub(5)
      elseif not sport and t:sub(1, 6) == 'sport=' then sport = t:sub(7)
      elseif not dport and t:sub(1, 6) == 'dport=' then dport = t:sub(7)
      elseif t:sub(1, 6) == 'bytes=' then
        if not b1 then b1 = tonumber(t:sub(7)) or 0
        elseif not b2 then b2 = tonumber(t:sub(7)) or 0; break end
      end
    end
    if sip then sip = normClient(sip) end
    if proto and sip and dip and sport and dport and b1 and isClientIP(sip) and isPublicDest(dip)
       and dport ~= '53' and not clashSport[sip .. '|' .. sport] then
      local k = sip .. '|' .. sport .. '|' .. dip .. '|' .. dport .. '|' .. proto
      local curB = b1 + (b2 or 0)
      ctcurLines[#ctcurLines + 1] = k .. '\t' .. curB
      local add = 0
      local isNew = false
      if ctprev[k] then
        add = curB - ctprev[k]
        if add < 0 then add = (curB < 65536) and curB or 0 end
      else
        add = (curB < 65536) and curB or 0
        isNew = true
      end
      if add > 0 or isNew then
        local host = nil
        local appId = nil
        if isFakeIP(dip) then
          host = cipDomain[sip .. '|' .. dip] or ipDomain[dip] or ''
        else
          host = cipDomain[sip .. '|' .. dip] or ipDomain[dip] or ''
        end
        if host == '' or host == nil then
          local cid = lm.match_ip(ctx, dip)
          if cid then appId = cid; host = lm.cid_host(ctx, cid, dip) end
        end
        if host and host ~= '' and lm.is_bg(ctx, host) then
          if add > 0 then addBgBytes(sip, add) end
        else
          local key = (host and host ~= '') and (sip .. '\t' .. host) or (sip .. '\t-unknown-')
          local e = addAgg[key]
          if not e then e = { src = sip, host = host or '', bytes = 0, last = now, n = 0, aid = appId or '' }; addAgg[key] = e end
          if not e.aid and appId then e.aid = appId end
          e.bytes = e.bytes + add
          if add > 0 then e.last = now end
          if isNew then e.n = e.n + 1 end
        end
      end
    end
  end
  ctf:close()
end
writeAtomic(D .. '/ctprev.tsv', table.concat(ctcurLines, '\n') .. '\n')

-- 4.5) 终端访问会话追踪（最近 7 天：某终端对某域名的访问起止时间） ————————————
-- 数据逻辑：每 40s 一次 tick，把本轮真实流量里出现的 (ip, host) 视为「正在访问」；
-- 会话状态存 /data/monitor/visits/sessions/active.tsv，超过 150s 没再出现才关闭，
-- 关闭的会话按「开始日期」追加到 sessions/YYYYMMDD.tsv；跨午夜自动拆成两段。
do
  local SESS_D = '/data/monitor/visits/sessions'
  local TICK = D .. '/sess_lasttick'
  local lastTick = tonumber(readFile(TICK) or '0') or 0
  if now - lastTick >= 60 then
    writeAtomic(TICK, tostring(now))
    os.execute('mkdir -p "' .. SESS_D .. '"')
    local function dayStart(t)
      local d = os.date('*t', t)
      return t - (d.hour * 3600 + d.min * 60 + d.sec)
    end
    local todayStart = dayStart(now)
    local todayKey = os.date('%Y%m%d', now)
    local GRACE = 180
    -- 读入上一轮活跃表
    local active = {}
    local as = readFile(SESS_D .. '/active.tsv')
    if as then
      for line in as:gmatch('[^\n]+') do
        local ip, host, aid, s, l = line:match('^([^\t]+)\t([^\t]+)\t([^\t]*)\t(%d+)\t(%d+)$')
        if ip then
          local nip = normClient(ip)
          active[nip .. '\t' .. host] = { ip = nip, host = host, aid = aid, start = tonumber(s), last = tonumber(l) }
        end
      end
    end
    -- 学习：未归一的 IPv6 客户端，若它的域名在活跃会话/本轮流量里只属于某一台 IPv4 终端，就绑定到该终端
    local hostV4 = {}
    local function addV4(host, v4)
      if not host or host == '' or v4:find(':', 1, true) then return end
      local t = hostV4[host]
      if not t then t = {}; hostV4[host] = t end
      t[v4] = true
    end
    for _, v in pairs(active) do addV4(v.host, v.ip) end
    for _, e in pairs(addAgg) do
      if e.host and e.host ~= '' and not e.unk and (now - e.last) <= WIN
         and not lm.is_bg(ctx, e.host) then
        local sip = normClient(e.src or '')
        addV4(e.host:lower(), sip)
      end
    end
    for _, e in pairs(addAgg) do
      if e.host and e.host ~= '' and not e.unk and (now - e.last) <= WIN
         and not lm.is_bg(ctx, e.host) then
        local sip = tostring(e.src or ''):lower()
        if sip:find(':', 1, true) and not ip6To4[sip] then
          local t = hostV4[e.host:lower()]
          if t then
            local cand, cnt = nil, 0
            for v4 in pairs(t) do cnt = cnt + 1; cand = v4 end
            if cnt == 1 and cand then
              ip6To4[sip] = cand
              ip6Dirty = true
            end
          end
        end
      end
    end
    -- 本轮活跃会话（只看前景真实域名，系统自动流量域名不算）
    local seen = {}
    for k, e in pairs(addAgg) do
      if e.host and e.host ~= '' and not e.unk and (now - e.last) <= WIN
         and not lm.is_bg(ctx, e.host) then
        local host = e.host:lower()
        local aid = lm.match_host(ctx, host) or e.aid or ''
        local sip = normClient(e.src or '')
        seen[sip .. '\t' .. host] = { ip = sip, host = host, aid = aid }
      end
    end
    local closing = {}   -- dayKey -> { 行, ... }
    local function close(v, s, e)
      if e < s then e = s end
      local dk = os.date('%Y%m%d', s)
      local t = closing[dk]; if not t then t = {}; closing[dk] = t end
      t[#t + 1] = v.ip .. '\t' .. v.host .. '\t' .. (v.aid or '') .. '\t' .. s .. '\t' .. e
    end
    local outAct = {}
    for k, v in pairs(active) do
      local s = seen[k]
      if s then
        if os.date('%Y%m%d', v.start) ~= todayKey then
          close(v, v.start, todayStart - 1)
          v.start = todayStart
        end
        if s.aid and s.aid ~= '' then v.aid = s.aid end
        v.last = now
        outAct[k] = v
        seen[k] = nil
      elseif now - v.last > GRACE then
        close(v, v.start, v.last)
      else
        outAct[k] = v
      end
    end
    for k, s in pairs(seen) do
      outAct[k] = { ip = s.ip, host = s.host, aid = s.aid or '', start = now, last = now }
    end
    -- 追加已结束会话（按开始日期归档）
    for dk, lines in pairs(closing) do
      local f = io.open(SESS_D .. '/' .. dk .. '.tsv', 'a')
      if f then f:write(table.concat(lines, '\n') .. '\n'); f:close() end
    end
    -- 写活跃表
    local al = {}
    for k, v in pairs(outAct) do
      al[#al + 1] = v.ip .. '\t' .. v.host .. '\t' .. (v.aid or '') .. '\t' .. v.start .. '\t' .. v.last
    end
    writeAtomic(SESS_D .. '/active.tsv', table.concat(al, '\n') .. (#al > 0 and '\n' or ''))
    saveIp6Map()
    -- 每小时一次：删除 7 天前的历史文件；单文件过大截断保留最后 3000 行
    if os.date('%M', now) == '00' then
      local cutoff = os.date('%Y%m%d', now - 6 * 86400)
      local p = io.popen('ls -1 "' .. SESS_D .. '" 2>/dev/null')
      if p then
        for fn in p:lines() do
          local dk = fn:match('^(%d%d%d%d%d%d%d%d)%.tsv$')
          if dk then
            local pth = SESS_D .. '/' .. fn
            if dk < cutoff then
              os.remove(pth)
            else
              local f = io.open(pth, 'rb')
              local sz = 0
              if f then sz = f:seek('end') or 0; f:close() end
              if sz > 500000 then
                local s2 = readFile(pth) or ''
                local lines = {}
                for l in s2:gmatch('[^\n]+') do lines[#lines + 1] = l end
                local keep = {}
                for i = math.max(1, #lines - 2999), #lines do keep[#keep + 1] = lines[i] end
                writeAtomic(pth, table.concat(keep, '\n') .. '\n')
              end
            end
          end
        end
        p:close()
      end
    end
  end
end

-- 5) 与持久化窗口累加器合并（src + host -> bytes, last, n），仅保留窗口内活跃项
local agg = {}
local oldAgg = readFile(D .. '/agg_ct.tsv')
if oldAgg then
  for line in oldAgg:gmatch('[^\n]+') do
    local src, hk, b, l, n, bs = line:match('^([^\t]+)\t([^\t]+)\t(%d+)\t(%d+)\t(%d+)\t?(.*)$')
    if src and hk and b and l and n and (now - tonumber(l)) <= WIN then
      local host = (hk == '-unknown-') and '' or hk
      local buckets = bParse(bs)
      if next(buckets) == nil then bAdd(buckets, tonumber(l), tonumber(b)) end -- 旧格式：整笔归到最后活跃分钟，最多再留 WIN 秒自然过期
      agg[src .. '\t' .. hk] = { src = src, host = host, bytes = 0, last = tonumber(l), n = tonumber(n), aid = '', buckets = buckets }
    end
  end
end
for k, e in pairs(addAgg) do
  if (now - e.last) <= WIN then
    local hk = (e.host == '' or e.unk) and '-unknown-' or e.host
    local key = e.src .. '\t' .. hk
    local g = agg[key]
    if not g then g = { src = e.src, host = e.host, bytes = 0, last = e.last, n = 0, aid = e.aid or '', buckets = {} }; agg[key] = g end
    if e.aid and (not g.aid or g.aid == '') then g.aid = e.aid end
    bAdd(g.buckets, now, e.bytes)
    if e.last > g.last then g.last = e.last end
    g.n = g.n + (e.n or 0)
  end
end
-- 收口：按滑动窗口重算字节，窗口内 0 字节或已失活的项删掉
for k, g in pairs(agg) do
  g.bytes = bSum(g.buckets, now)
  if g.bytes <= 0 or (now - g.last) > WIN then agg[k] = nil end
end

local persist = {}
for k, g in pairs(agg) do
  if (now - g.last) <= WIN then
    local hk = (g.host == '') and '-unknown-' or g.host
    persist[#persist + 1] = g.src .. '\t' .. hk .. '\t' .. math.floor(g.bytes) .. '\t' .. g.last .. '\t' .. math.floor(g.n or 0) .. '\t' .. bStr(g.buckets)
  end
end
writeAtomic(D .. '/agg_ct.tsv', table.concat(persist, '\n') .. '\n')

-- 后台流量窗口累加器（分桶滑动窗口，同 agg）
local bgAgg = {}
local oldBg = readFile(D .. '/bg_ct.tsv')
if oldBg then
  for line in oldBg:gmatch('[^\n]+') do
    local src, b, l, bs = line:match('^([^\t]+)\t(%d+)\t(%d+)\t?(.*)$')
    if src and b and l and (now - tonumber(l)) <= WIN then
      local buckets = bParse(bs)
      if next(buckets) == nil then bAdd(buckets, tonumber(l), tonumber(b)) end
      bgAgg[src] = { src = src, bytes = 0, last = tonumber(l), buckets = buckets }
    end
  end
end
for k, e in pairs(addBg) do
  local g = bgAgg[k]
  if not g then g = { src = e.src, bytes = 0, last = e.last, buckets = {} }; bgAgg[k] = g end
  bAdd(g.buckets, now, e.bytes)
  if e.last > g.last then g.last = e.last end
end
-- 重新评估窗口内旧记录的归属：规则更新（如新增后台域或新服务）后立即生效，不把旧的误判保留满窗口
for k, g in pairs(agg) do
  if g.host ~= '' and lm.is_bg(ctx, g.host) then
    local b = bgAgg[g.src]
    if not b then b = { src = g.src, bytes = 0, last = g.last, buckets = {} }; bgAgg[g.src] = b end
    for m, v in pairs(g.buckets) do bAdd(b.buckets, m, v) end
    if g.last > b.last then b.last = g.last end
    agg[k] = nil
  end
end
local bgList = {}
local bgPersist = {}
local bgTotal = 0
for k, g in pairs(bgAgg) do
  g.bytes = bSum(g.buckets, now)
  if (now - g.last) <= WIN and g.bytes > 0 then
    bgList[#bgList + 1] = { src = g.src, bytes = math.floor(g.bytes), last = g.last }
    bgPersist[#bgPersist + 1] = g.src .. '\t' .. math.floor(g.bytes) .. '\t' .. g.last .. '\t' .. bStr(g.buckets)
    bgTotal = bgTotal + g.bytes
  end
end
writeAtomic(D .. '/bg_ct.tsv', table.concat(bgPersist, '\n') .. ( #bgPersist > 0 and '\n' or '' ))
table.sort(bgList, function(a, b) return a.bytes > b.bytes end)

local rlist = {}
local ulist = {}
for _, g in pairs(agg) do
  if (now - g.last) <= WIN and g.bytes > 0 then
    if g.host == '' then
      ulist[#ulist + 1] = g
    else
      local aid = lm.match_host(ctx, g.host) or g.aid
      rlist[#rlist + 1] = { src = g.src, host = g.host, bytes = math.floor(g.bytes), last = g.last, n = math.floor(g.n), aid = aid or '' }
    end
  end
end
table.sort(rlist, function(a, b) return a.bytes > b.bytes end)
table.sort(ulist, function(a, b) return a.bytes > b.bytes end)

-- 6) dns 窗口活动（近 WIN 秒该客户端发起过的非后台域名解析）
local dnsOut = {}
local ds = readFile(D .. '/dnswin.tsv')
if ds then
  for line in ds:gmatch('[^\n]+') do
    local cip, host, c, l = line:match('^([^\t]+)\t([^\t]+)\t(%d+)\t(%d+)$')
    if cip and host and (now - tonumber(l)) <= WIN and host:find('.', 1, true) and not lm.is_bg(ctx, host) then
      local aid = lm.match_host(ctx, host)
      dnsOut[#dnsOut + 1] = { cip = cip, host = host, c = tonumber(c), l = tonumber(l), aid = aid or '' }
    end
  end
end
table.sort(dnsOut, function(a, b) if a.c ~= b.c then return a.c > b.c end return a.l > b.l end)

-- 7) 拼 JSON（全部显式构造数组，绝不输出空对象 {} 代替 []）
local buf = {}
buf[#buf + 1] = '{"ok":true,"ts":' .. now .. ',"win":' .. WIN .. ',"live":' .. clashLive .. ',"clash":' .. clashOk .. ',"rows":['
local lim = math.min(#rlist, 800)
for i = 1, lim do
  local r = rlist[i]
  if i > 1 then buf[#buf + 1] = ',' end
  buf[#buf + 1] = '[' .. jstr(r.src) .. ',' .. jstr(r.host) .. ',' .. r.bytes .. ',' .. r.last .. ',' .. r.n .. ',' .. jstr(r.aid) .. ']'
end
buf[#buf + 1] = '],"dns":['
local dlim = math.min(#dnsOut, 600)
for i = 1, dlim do
  local d = dnsOut[i]
  if i > 1 then buf[#buf + 1] = ',' end
  buf[#buf + 1] = '[' .. jstr(d.cip) .. ',' .. jstr(d.host) .. ',' .. d.c .. ',' .. d.l .. ',' .. jstr(d.aid) .. ']'
end
buf[#buf + 1] = '],"unknown":['
for i = 1, math.min(#ulist, 30) do
  local u = ulist[i]
  if i > 1 then buf[#buf + 1] = ',' end
  buf[#buf + 1] = '[' .. jstr(u.src) .. ',' .. math.floor(u.bytes) .. ']'
end
buf[#buf + 1] = '],"quic":[],"bgRows":['
for i = 1, #bgList do
  if i > 1 then buf[#buf + 1] = ',' end
  buf[#buf + 1] = '[' .. jstr(bgList[i].src) .. ',' .. bgList[i].bytes .. ']'
end
buf[#buf + 1] = '],"bgBytes":' .. math.floor(bgTotal) .. '}\n'
writeAtomic(D .. '/out.json', table.concat(buf))

-- 释放单实例锁：之前建了锁却从不删除，下一次运行只能等 60 秒 TTL 过期，
-- 导致「正在访问」/活跃域名数据每分钟最多更新一次（前端 10 秒轮询全部拿到旧 out.json）。
os.execute('rm -rf "' .. luaLock .. '"')
