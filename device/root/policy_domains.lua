-- policy_domains.lua — 为 policy.sh 提供「应用 id/包名 + 手动网站 → 域名与 IP 段」完整展开
-- 用法: lua policy_domains.lua <apps_csv> <sites_csv>
-- 输出:
--   普通行 = 域名（后续走 hexify 生成 DNS 匹配串）
--   IP4: 开头的行 = IPv4 或 CIDR（直接在 FORWARD 链 DROP，防 DoH / 绕过 DNS / 已建立直连）
local dir = os.getenv('MON_DIR') or '/data/monitor'
local lm = dofile(dir .. '/libmatch.lua')
local ctx = lm.load({ dir = dir })

local appsArg = arg and arg[1] or ''
local sitesArg = arg and arg[2] or ''

local selIds = {}
local function addTarget(t)
  t = (t or ''):gsub('^%s+', ''):gsub('%s+$', '')
  if t == '' then return end
  local id = ctx.targetToId[t] or ctx.targetToId[t:lower()]
  if id then selIds[id] = true end
end
for t in appsArg:gmatch('[^,]+') do addTarget(t) end

local doms = {}
local cidrs = {}
local seenDom = {}
local seenIp = {}

for dom, list in pairs(ctx.bySuffix) do
  for _, r in ipairs(list) do
    if selIds[r.id] then
      local dd = ctx.dropByRealId and ctx.dropByRealId[r.id]
      if not (dd and dd[dom]) then doms[dom] = true end
    end
  end
end
for dom, list in pairs(ctx.exact) do
  for _, r in ipairs(list) do
    if selIds[r.id] then
      local dd = ctx.dropByRealId and ctx.dropByRealId[r.id]
      if not (dd and dd[dom]) then doms[dom] = true end
    end
  end
end

for _, c in ipairs(ctx.cidrs) do
  if selIds[c.id] then
    if not seenIp[c.val] then seenIp[c.val] = true; cidrs[#cidrs + 1] = 'IP4:' .. c.val end
  end
end

-- glob 规则：转成可放入 DNS 匹配的通配符根后缀不精确（可能误伤），因此 glob 不自动展开为域名；
-- 若用户手动 sites 里写了域名或 IP，则原样输出
for s in sitesArg:gmatch('[^,]+') do
  s = s:gsub('^%s+', ''):gsub('%s+$', ''):lower()
  if s:match('^%d+%.%d+%.%d+%.%d+') then
    local ip = s:match('^(%d+%.%d+%.%d+%.%d+)')
    if not seenIp[ip] then seenIp[ip] = true; cidrs[#cidrs + 1] = 'IP4:' .. ip end
  elseif s ~= '' then
    doms[s] = true
  end
end

local out = {}
for d in pairs(doms) do
  if not seenDom[d] then seenDom[d] = true; out[#out + 1] = d end
end
table.sort(out)
for i = 1, #out do io.write(out[i] .. '\n') end
table.sort(cidrs)
for i = 1, #cidrs do io.write(cidrs[i] .. '\n') end
