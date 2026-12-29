-- libmatch.lua — 特征码域名匹配核心（与前端 webui/src/apps.js 评分规则完全一致）
-- 规则来源：
--   1) /data/monitor/app_domains.tsv：精确规则（prio 默认 100），支持 suffix / exact / glob / cidr / drop
--   2) apps.tsv + custom-apps.tsv 第 5 列 domains：批量导入后缀（prio 默认 10），可被精确规则覆盖
-- 评分：score = prio * 1000000 + spec
--   spec: exact = 100000 + #domain；glob = 50000 + 非星号字符数；suffix = #domain
-- 平分决胜：appId 字符串字典序更小者胜（JS 与 Lua 结果 100% 一致）

local M = {}

local function split_pipes(line)
  local out = {}
  local start = 1
  while true do
    local p = line:find('|', start, true)
    if not p then
      out[#out + 1] = line:sub(start)
      break
    end
    out[#out + 1] = line:sub(start, p - 1)
    start = p + 1
  end
  return out
end

local function clean_domain(d)
  if not d then return '' end
  d = d:lower():gsub('^%s+', ''):gsub('%s+$', '')
  d = d:gsub('^%*%.', '')
  d = d:gsub('%.+$', '')
  d = d:gsub('^%.+', '')
  return d
end

local function glob_to_lua(pat)
  local p = pat:lower()
  -- 逐字符构造：* -> .* （允许跨子域点号），其余正则元字符全部转义，零歧义
  local out = {}
  for i = 1, #p do
    local ch = p:sub(i, i)
    if ch == '*' then
      out[#out + 1] = '.*'
    else
      out[#out + 1] = (ch:gsub('([%.%-%+%?%^%$%(%)%[%]%%])', '%%%1'))
    end
  end
  return '^' .. table.concat(out) .. '$'
end

local function ipv4_to_int(ip)
  local a, b, c, d = ip:match('^(%d+)%.(%d+)%.(%d+)%.(%d+)$')
  if not a then return nil end
  a, b, c, d = tonumber(a), tonumber(b), tonumber(c), tonumber(d)
  if a > 255 or b > 255 or c > 255 or d > 255 then return nil end
  return a * 16777216 + b * 65536 + c * 256 + d
end

local DEFAULT_BG = {
  'ipw.cn', 'ip.sb', 'icanhazip.com', 'ident.me', 'ipinfo.io', 'ifconfig.me', 'api.ipify.org', 'ipify.org',
  'ipip.net', 'ip-api.com', 'myip.com', 'ip.skk.moe', 'checkip.amazonaws.com', 'whatismyip.akamai.com',
  'miwifi.com', 'ota.miui.com', 'update.miui.com', 'tracking.miui.com', 'mistat.xiaomi.com', 'sentry.d.xiaomi.net',
  'push.apple.com', 'courier.push.apple.com', 'gateway.push.apple.com',
  'clients3.google.com', 'clients2.google.com', 'connectivitycheck.gstatic.com', 'connectivitycheck.android.com',
  'captive.apple.com', 'msftconnecttest.com', 'msftncsi.com', 'time.apple.com', 'time.windows.com', 'time.nist.gov',
  'ntp.org', 'pool.ntp.org', 'time.google.com', 'time.cloudflare.com', 'stun.l.google.com', 'stun1.l.google.com', 'stun.qq.com', 'stun.miwifi.com',
  'ntp.tencent.com', 'tpns.tencent.com', 'mirrors.cloud.tencent.com',
  'ocsp.apple.com', 'ocsp2.apple.com', 'ocsp.digicert.com', 'ocsp.godaddy.com', 'ocsp.sectigo.com',
  'crl3.digicert.com', 'crl.sectigo.com', 'crl.pki.goog',
  'metrics.icloud.com', 'bag.itunes.apple.com', 'init.itunes.apple.com',
  'analytics.google.com', 'googletagmanager.com', 'google-analytics.com', 'doubleclick.net', 'googlesyndication.com',
  'umeng.com', 'umengcloud.com', 'cnzz.com', 'jpush.cn', 'getui.com', 'igexin.com', 'beacon.qq.com', 'gdt.qq.com',
  'mtalk.google.com', 'fcm.googleapis.com', 'app-measurement.com', 'crashlytics.com',
  'ctldl.windowsupdate.com', 'windowsupdate.com', 'v10.events.data.microsoft.com', 'fnnas.com',
}

function M.load(opts)
  opts = opts or {}
  local dir = opts.dir or '/data/monitor'
  local ctx = {
    bySuffix = {},   -- suf -> { {id, prio, spec}, ... }
    exact = {},      -- dom -> { {id, prio, spec}, ... }
    globs = {},      -- { {pat, re, id, prio, spec}, ... }
    cidrs = {},      -- { {bits, net, id}, ... }（cidr 规则按 prio 遍历前先按 prio 排）
    drops = {},      -- targetKey -> { [domain]=true }
    bg = {},         -- domain -> true（后缀匹配）
    appMeta = {},    -- targetKey -> { id, name, cat, icon, pkg }
    extraApps = {},  -- 来自 @app 的额外服务卡片
  }

  for _, d in ipairs(DEFAULT_BG) do ctx.bg[d] = true end

  local dropSet = {}  -- map[targetKey .. '|' .. domain] = true

  local fp = io.open(opts.rules_file or (dir .. '/app_domains.tsv'), 'r')
  if fp then
    for line in fp:lines() do
      line = line:gsub('[\r\n]', '')
      if line ~= '' and line:sub(1, 1) ~= '#' then
        local c = split_pipes(line)
        if c[1] == '@app' and c[2] then
          local id = c[2]
          ctx.appMeta[id] = { id = id, name = c[3] or id, cat = c[4] or '网络服务', icon = c[5] ~= '' and c[5] or id, pkg = c[6] or '' }
          ctx.extraApps[#ctx.extraApps + 1] = id
        elseif c[1] == '@bg' and c[2] then
          local d = clean_domain(c[2])
          if d ~= '' then ctx.bg[d] = true end
        elseif c[1] ~= '' and c[2] and c[3] then
          local target, kind, val = c[1], c[2]:lower(), c[3]
          local prio = tonumber(c[4]) or 100
          val = val:gsub('^%s+', ''):gsub('%s+$', '')
          if kind == 'suffix' then
            local d = clean_domain(val)
            if d ~= '' then
              ctx.bySuffix[d] = ctx.bySuffix[d] or {}
              table.insert(ctx.bySuffix[d], { id = target, prio = prio, spec = #d, explicit = true, kind = 'suffix', val = d })
            end
          elseif kind == 'exact' then
            local d = clean_domain(val)
            if d ~= '' then
              ctx.exact[d] = ctx.exact[d] or {}
              table.insert(ctx.exact[d], { id = target, prio = prio, spec = 100000 + #d, explicit = true, kind = 'exact', val = d })
            end
          elseif kind == 'glob' then
            local pat = val:lower()
            local nstar = #pat:gsub('%*', '')
            ctx.globs[#ctx.globs + 1] = { pat = pat, re = glob_to_lua(pat), id = target, prio = prio, spec = 50000 + nstar, explicit = true, kind = 'glob', val = pat }
          elseif kind == 'cidr' then
            local net, bits = val:match('^([0-9%.]+)/(%d+)$')
            bits = tonumber(bits)
            if net and bits and bits >= 1 and bits <= 32 then
              local nint = ipv4_to_int(net)
              if nint then
                local div = 2 ^ (32 - bits)
                ctx.cidrs[#ctx.cidrs + 1] = { net = math.floor(nint / div), bits = bits, div = div, id = target, prio = prio, explicit = true, kind = 'cidr', val = val }
              end
            end
          elseif kind == 'drop' then
            dropSet[target .. '|' .. clean_domain(val)] = true
          end
        end
      end
    end
    fp:close()
  end

  -- 合并 apps.tsv + custom-apps.tsv 第 5 列作为 prio=10 后缀
  local tsvFiles = opts.tsv_files or { dir .. '/apps.tsv', dir .. '/custom-apps.tsv' }
  local targetToId = {}   -- 规则里的 target（短 id 或包名）→ TSV 行真实 id
  local rowByKey = {}
  local order = {}
  local pkgKey = {}       -- 包名小写 -> rowKey（apps.tsv 与 custom-apps.tsv 同包合并）
  for _, tf in ipairs(tsvFiles) do
    local f = io.open(tf, 'r')
    if f then
      for line in f:lines() do
        line = line:gsub('[\r\n]', '')
        local c = split_pipes(line)
        if #c >= 4 and c[1] ~= '' then
          local id, name, pkg, cat, doms = c[1], c[2], c[3] or '', c[4] or '', c[5] or ''
          local pk = pkg:lower()
          local isPkg = (pk ~= '' and pk:find('.', 1, true) ~= nil)
          local mkey = isPkg and ('p:' .. pk) or ('i:' .. id)
          local realKey = (isPkg and pkgKey[pk]) or mkey
          if not rowByKey[realKey] then
            rowByKey[realKey] = { id = id, name = name, pkg = pkg, cat = cat, doms = {}, aliases = {} }
            order[#order + 1] = realKey
          else
            local r = rowByKey[realKey]
            if name ~= '' and r.name == '' then r.name = name end
            if cat ~= '' and cat ~= '常用网站' then r.cat = cat end
          end
          if isPkg then pkgKey[pk] = realKey end
          local rr = rowByKey[realKey]
          rr.aliases[id] = true
          rr.aliases[id:lower()] = true
          if isPkg then rr.aliases[pk] = true end
          if pkg ~= '' then targetToId['user_' .. pk] = nil end
          if isPkg then rr.aliases['user_' .. pk] = true end
          local r = rowByKey[realKey]
          if doms ~= '' then
            for d in doms:gmatch('[^,]+') do
              d = clean_domain(d)
              if d ~= '' and not r.doms[d] then
                r.doms[d] = true
                local dropped = dropSet[r.id .. '|' .. d] or dropSet[id .. '|' .. d] or (pk ~= '' and dropSet[pkg .. '|' .. d]) or (pkg ~= '' and dropSet[pkg:lower() .. '|' .. d])
                if not dropped then
                  -- 若精确规则已经给该 (真实id, domain) 指定 prio>=50，就不必再加 prio=10 的重复项
                  local addLow = true
                  if ctx.bySuffix[d] then
                    for _, ex in ipairs(ctx.bySuffix[d]) do
                      if (ex.id == r.id or targetToId[ex.id] == r.id) and ex.prio >= 50 then addLow = false; break end
                    end
                  end
                  if addLow then
                    ctx.bySuffix[d] = ctx.bySuffix[d] or {}
                    table.insert(ctx.bySuffix[d], { id = r.id, prio = 10, spec = #d })
                  end
                end
              end
            end
          end
        end
      end
      f:close()
    end
  end

  -- 解析所有规则里的 target → 合并后真实 TSV id（所有别名/包名/id 都收敛到同一个 canonical id）
  for _, rk in ipairs(order) do
    local r = rowByKey[rk]
    for al in pairs(r.aliases or {}) do
      targetToId[al] = r.id
      targetToId[al:lower()] = r.id
    end
  end
  for id in pairs(ctx.appMeta) do targetToId[id] = id end
  for _, list in pairs(ctx.bySuffix) do
    for _, r in ipairs(list) do r.id = targetToId[r.id] or targetToId[string.lower(r.id)] or r.id end
  end
  for _, list in pairs(ctx.exact) do
    for _, r in ipairs(list) do r.id = targetToId[r.id] or targetToId[string.lower(r.id)] or r.id end
  end
  for _, g in ipairs(ctx.globs) do g.id = targetToId[g.id] or targetToId[string.lower(g.id)] or g.id end
  for _, c in ipairs(ctx.cidrs) do c.id = targetToId[c.id] or targetToId[string.lower(c.id)] or c.id end

  -- drop 规则同步作用于已入表的 TSV 规则（预解析成 dropByRealId[realId][domain]=true，O(1) 过滤）
  local dropByRealId = {}
  for k in pairs(dropSet) do
    local t, d = k:match('^([^|]+)|(.+)$')
    if t and d then
      local rt = targetToId[t] or targetToId[t:lower()] or t
      dropByRealId[rt] = dropByRealId[rt] or {}
      dropByRealId[rt][d] = true
    end
  end
  for dom, list in pairs(ctx.bySuffix) do
    local keep = {}
    for _, r in ipairs(list) do
      if not (dropByRealId[r.id] and dropByRealId[r.id][dom]) then keep[#keep + 1] = r end
    end
    ctx.bySuffix[dom] = (#keep > 0) and keep or nil
  end
  for dom, list in pairs(ctx.exact) do
    local keep = {}
    for _, r in ipairs(list) do
      if not (dropByRealId[r.id] and dropByRealId[r.id][dom]) then keep[#keep + 1] = r end
    end
    ctx.exact[dom] = (#keep > 0) and keep or nil
  end
  ctx.dropByRealId = dropByRealId

  ctx.metaMap = targetToId
  ctx.targetToId = targetToId
  -- 有效卡片 id 集合：所有规则解析后的 id 必须能落到某张卡片上，杜绝「孤儿 aid」（前端无此卡片导致显示裸 id / 匹配不一致）
  local validIds = {}
  for _, k in ipairs(order) do
    local r = rowByKey[k]
    if r and r.id ~= '' then validIds[r.id] = true end
  end
  for id in pairs(ctx.appMeta) do validIds[id] = true end
  ctx.validIds = validIds
  local function filterValid(list)
    local keep = {}
    for i = 1, #list do
      if validIds[list[i].id] then keep[#keep + 1] = list[i] end
    end
    return (#keep > 0) and keep or nil
  end
  for dom, list in pairs(ctx.bySuffix) do ctx.bySuffix[dom] = filterValid(list) end
  for dom, list in pairs(ctx.exact) do ctx.exact[dom] = filterValid(list) end
  ctx.globs = filterValid(ctx.globs) or {}
  ctx.cidrs = filterValid(ctx.cidrs) or {}

  table.sort(ctx.cidrs, function(a, b)
    if a.prio ~= b.prio then return a.prio > b.prio end
    if a.bits ~= b.bits then return a.bits > b.bits end
    return a.id < b.id
  end)
  -- globs 也可在 load 时排好，加快逐条比较
  table.sort(ctx.globs, function(a, b)
    if a.prio ~= b.prio then return a.prio > b.prio end
    if a.spec ~= b.spec then return a.spec > b.spec end
    return a.id < b.id
  end)
  for _, list in pairs(ctx.bySuffix) do
    table.sort(list, function(a, b)
      if a.prio ~= b.prio then return a.prio > b.prio end
      if a.spec ~= b.spec then return a.spec > b.spec end
      return a.id < b.id
    end)
  end
  for _, list in pairs(ctx.exact) do
    table.sort(list, function(a, b)
      if a.prio ~= b.prio then return a.prio > b.prio end
      return a.id < b.id
    end)
  end
  ctx.rowByKey = rowByKey
  ctx.order = order
  -- 预计算每个 app 的代表域名（CIDR 无域名匹配时展示用）：优先高 prio，再短后缀，再字典序——确定性排序，不随 pairs 顺序漂移
  local canonHost = {}
  local canonBest = {}  -- appId -> { prio, spec, dom }
  for dom, list in pairs(ctx.bySuffix) do
    for _, r in ipairs(list) do
      if r.prio >= 20 then
        local cur = canonBest[r.id]
        if not cur or r.prio > cur.prio or (r.prio == cur.prio and (r.spec < cur.spec or (r.spec == cur.spec and dom < cur.dom))) then
          canonBest[r.id] = { prio = r.prio, spec = r.spec, dom = dom }
        end
      end
    end
  end
  for id, c in pairs(canonBest) do canonHost[id] = c.dom end
  for _, c in ipairs(ctx.cidrs) do
    if not canonHost[c.id] and c.id and validIds[c.id] then canonHost[c.id] = c.val:match('^([^/]+)') end
  end
  ctx.canonHost = canonHost
  return ctx
end

-- 返回最高优先级候选的 id 与 prio；usedBySuffix 用于收集全部命中候选（供 service 与具体 App 双归属）
local function better(r, bestId, bestPrio, bestScore)
  local score = r.prio * 1000000 + r.spec
  if score > bestScore then return r.id, r.prio, score end
  if score == bestScore and (bestId == nil or r.id < bestId) then return r.id, r.prio, score end
  return bestId, bestPrio, bestScore
end

function M.match_host(ctx, host)
  if not host or host == '' or host == '-' then return nil end
  host = host:lower():gsub('%.+$', ''):gsub('^%s+', ''):gsub('%s+$', '')
  local bestId, bestPrio, bestScore = nil, nil, -1

  -- 1) exact（前缀已排序，第一个 score 最大，但仍用 better 兜底同 prio）
  local ex = ctx.exact[host]
  if ex then
    for i = 1, #ex do bestId, bestPrio, bestScore = better(ex[i], bestId, bestPrio, bestScore) end
  end

  -- 2) suffix：从完整 host 逐级向后切后缀
  local pos = 1
  while pos do
    local suf = host:sub(pos)
    local list = ctx.bySuffix[suf]
    if list then
      for i = 1, #list do bestId, bestPrio, bestScore = better(list[i], bestId, bestPrio, bestScore) end
    end
    -- 注意 plain=true 时必须查字面量 '.'，写 '%.' 会去找「百分号+点」导致任何子域都切不到父后缀
    local dot = host:find('.', pos, true)
    pos = dot and (dot + 1) or nil
  end

  -- 3) glob：已按 prio/spec/id 排序，高分者一旦超过当前最高分可直接返回
  for i = 1, #ctx.globs do
    local g = ctx.globs[i]
    local minScore = g.prio * 1000000 + g.spec
    if minScore < bestScore then break end
    if host:match(g.re) then
      bestId, bestPrio, bestScore = better(g, bestId, bestPrio, bestScore)
    end
  end

  return bestId, bestPrio
end

function M.match_ip(ctx, ip)
  local ipint = ipv4_to_int(ip)
  if not ipint then return nil end
  for i = 1, #ctx.cidrs do
    local c = ctx.cidrs[i]
    if math.floor(ipint / c.div) == c.net then
      return c.id
    end
  end
  return nil
end

-- CIDR 命中的 canonical host（预计算代表域名，或 appId）
function M.cid_host(ctx, appId, ip)
  return (ctx.canonHost and ctx.canonHost[appId]) or appId
end

function M.is_bg(ctx, host)
  if not host or host == '' then return true end
  host = host:lower():gsub('%.+$', '')
  local h = host
  if not h:find('.', 1, true) then return true end  -- 裸主机名（mDNS/NetBIOS 如 home）不是互联网服务域名
  -- 1) 后台后缀表优先于应用域名规则：否则 push.apple.com 会被 apple.com 的 prio=80 规则抢走，让每台 iPhone 全天显示「正在访问 Apple」
  local pos = 1
  while pos do
    local suf = h:sub(pos)
    if ctx.bg[suf] then return true end
    local dot = h:find('.', pos, true)
    pos = dot and (dot + 1) or nil
  end
  -- 2) 常见遥测/统计标签特征
  if h:find('umeng', 1, true) or h:find('analytics', 1, true) or h:find('telemetry', 1, true)
     or h:find('.metrics.', 1, true) or h:find('metrics.', 1, true) or h:find('.tracking.', 1, true)
     or h:find('crashlytics', 1, true) or h:find('.sentry.', 1, true) then
    return true
  end
  return false
end

return M
