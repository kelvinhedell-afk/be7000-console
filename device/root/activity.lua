-- activity.lua — 行为管理「上网记录」数据：从 AdGuard querylog 取记录、把 IPv6 客户端归一到 IPv4 设备。
-- 用法: lua activity.lua <limit> <ip> <q>
--   limit 1..2000；ip 是终端 IPv4（可选）；q 是域名关键词（可选）。
-- 背景：IPv6 DNS 被重定向到 AdGuard 后，querylog 的 client 会是 IPv6（fe80:: 或 2408:...），
-- 页面按 IPv4 认设备就会显示成裸地址、按终端过滤也匹配不到；这里统一归一成 IPv4 再输出。
local cjson = require('cjson')
local dir = '/data/monitor'

local function readFile(p)
  local f = io.open(p, 'rb')
  if not f then return nil end
  local s = f:read('*a')
  f:close()
  return s
end

local lim = tonumber(arg[1]) or 200
if lim < 1 then lim = 200 end
if lim > 2000 then lim = 2000 end
local ip = arg[2] or ''
local q = arg[3] or ''

local auth = (readFile(dir .. '/agh.auth') or ''):gsub('%s+$', '')

-- 设备映射：IPv6 → IPv4。来源 1) /proc/net/arp（MAC→IPv4）2) ip6map.tsv 持久化
-- 3) ip -6 neigh（IPv6→MAC，含 fe80 链路本地地址；iPhone 的 DNS 源常是 fe80）。
local macTo4, v6To4, v4To6 = {}, {}, {}
local function addV6(a, v4)
  if not a or not v4 or a == '' or v4 == '' then return end
  a = a:lower()
  if v6To4[a] then return end
  v6To4[a] = v4
  local t = v4To6[v4]
  if not t then t = {}; v4To6[v4] = t end
  t[#t + 1] = a
end
do
  local f = io.open('/proc/net/arp', 'r')
  if f then
    for line in f:lines() do
      local a, _, flags, mac = line:match('^(%S+)%s+(%S+)%s+(%S+)%s+(%S+)')
      local fl = flags and tonumber(flags, 16) or 0
      if a and mac and fl % 4 >= 2 and not a:match('^169%.254%.') and not a:match('^172%.17%.')
         and mac ~= '00:00:00:00:00:00' then
        macTo4[mac:lower()] = a
      end
    end
    f:close()
  end
  local s = readFile(dir .. '/visits/ip6map.tsv')
  if s then
    for line in s:gmatch('[^\n]+') do
      local a, v4 = line:match('^([%x:]+)\t(%d+%.%d+%.%d+%.%d+)\t')
      addV6(a, v4)
    end
  end
  local pn = io.popen('ip -6 neigh show 2>/dev/null')
  if pn then
    for line in pn:lines() do
      local a, dev, mac = line:match('^(%S+)%s+dev%s+(%S+)%s+lladdr%s+(%S+)')
      if a and dev and mac and dev:match('^br%-') and not line:match('FAILED') then
        addV6(a, macTo4[mac:lower()])
      end
    end
    pn:close()
  end
end

local function normClient(c)
  if not c or c == '' then return '' end
  if c:find(':', 1, true) then return v6To4[c:lower()] or c end
  return c
end

local function curlJson(url)
  local p = io.popen('curl -s -m 30 -H "Authorization: Basic ' .. auth .. '" "' .. url .. '" 2>/dev/null')
  if not p then return {} end
  local s = p:read('*a')
  p:close()
  if not s or #s < 2 then return {} end
  local ok, j = pcall(cjson.decode, s)
  if ok and type(j) == 'table' and type(j.data) == 'table' then return j.data end
  return {}
end

local seen, out = {}, {}
local function add(e)
  if type(e) ~= 'table' then return end
  local c = normClient(e.client or '')
  if c ~= '' then e.client = c end
  if ip ~= '' and c ~= ip then return end
  local qn = ''
  if type(e.question) == 'table' then qn = tostring(e.question.name or '') end
  local key = tostring(e.time or '') .. '|' .. c .. '|' .. qn .. '|' .. tostring(type(e.question) == 'table' and e.question.type or '')
  if seen[key] then return end
  seen[key] = true
  out[#out + 1] = e
end

local function fetch(search)
  local u = 'http://127.0.0.1:3000/control/querylog?limit=' .. tostring(lim)
  if search and search ~= '' then
    u = u .. '&search=' .. search
  end
  return curlJson(u)
end

if q ~= '' then
  -- 域名关键词：AdGuard 服务端过滤；若同时选了终端，在归一后再按终端过滤
  for _, e in ipairs(fetch(q)) do add(e) end
elseif ip ~= '' then
  -- 终端过滤：IPv4 本身 + 该终端学到的全部 IPv6 别名（隐私地址/链路本地），逐个拉再合并
  local aliases, seenA = {}, {}
  local function push(a)
    if not a or a == '' or seenA[a] then return end
    seenA[a] = true
    aliases[#aliases + 1] = a
  end
  push(ip)
  for _, a in ipairs(v4To6[ip] or {}) do push(a) end
  for _, a in ipairs(aliases) do
    local s = a
    if s:find(':', 1, true) then s = s:gsub(':', '%%3A') end
    for _, e in ipairs(fetch(s)) do add(e) end
  end
else
  for _, e in ipairs(fetch('')) do add(e) end
end

table.sort(out, function(a, b)
  return tostring(a.time or '') > tostring(b.time or '')
end)
if #out > lim then
  local t = {}
  for i = 1, lim do t[i] = out[i] end
  out = t
end

if #out == 0 then
  io.write('{"data":[]}')
else
  io.write(cjson.encode({ data = out }))
end
