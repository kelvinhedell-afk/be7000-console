-- apps_list.lua — /cgi-bin/apps 的列表输出
-- 合并 apps.tsv + custom-apps.tsv（按包名小写去重，同 id 也合并），并叠加 app_domains.tsv 的精确规则与 @app 服务卡片
-- 供前端 apps.js 做与后端 libmatch.lua 完全一致的匹配（每条带 domains 数组与 rules 显式规则数组）

local cjson = require('cjson')
local dir = os.getenv('MON_DIR') or '/data/monitor'
package.loaded.libmatch = nil
local lm = dofile(dir .. '/libmatch.lua')
local ctx = lm.load({ dir = dir })

-- 收集每个 appId 的显式规则与去重后的 domains
local explicitRules = {}
local extraDomains = {}
local function addRule(appId, kind, val, prio)
  explicitRules[appId] = explicitRules[appId] or {}
  local arr = explicitRules[appId]
  local key = kind .. '|' .. val
  for i = 1, #arr do
    if arr[i].key == key then
      if prio > arr[i].prio then arr[i].prio = prio end
      return
    end
  end
  arr[#arr + 1] = { key = key, kind = kind, val = val, prio = prio }
end

for dom, list in pairs(ctx.bySuffix) do
  for _, r in ipairs(list) do
    if r.explicit then
      addRule(r.id, 'suffix', dom, r.prio)
      if r.prio >= 50 then
        extraDomains[r.id] = extraDomains[r.id] or {}
        extraDomains[r.id][dom] = true
      end
    end
  end
end
for dom, list in pairs(ctx.exact) do
  for _, r in ipairs(list) do
    if r.explicit then
      addRule(r.id, 'exact', dom, r.prio)
      if r.prio >= 50 then
        extraDomains[r.id] = extraDomains[r.id] or {}
        extraDomains[r.id][dom] = true
      end
    end
  end
end
for _, g in ipairs(ctx.globs) do
  if g.explicit then addRule(g.id, 'glob', g.val, g.prio) end
end
for _, c in ipairs(ctx.cidrs) do
  if c.explicit then addRule(c.id, 'cidr', c.val, c.prio) end
end
for appId, dmap in pairs(ctx.dropByRealId or {}) do
  for dom in pairs(dmap) do addRule(appId, 'drop', dom, 1000) end
end

-- 收集 drop 集合（只作用于 domains 数组展示）
local function isDropped(appId, dom)
  local dd = ctx.dropByRealId and ctx.dropByRealId[appId]
  return dd and dd[dom] or false
end

-- 读取 TSV 合并（同包名合并，跨文件 id 不冲突时保持原 id）
local merged = {}
local rowIndex = {}  -- key -> position
local byIdLookup = {} -- 已存在的 id -> 位置
local order = {}

local function readTsv(path, isBuiltinFile)
  local f = io.open(path, 'r')
  if not f then return end
  for line in f:lines() do
    line = line:gsub('[\r\n]', '')
    local c = {}
    local s = 1
    while true do
      local p = line:find('|', s, true)
      if not p then c[#c + 1] = line:sub(s); break end
      c[#c + 1] = line:sub(s, p - 1)
      s = p + 1
    end
    if #c >= 4 and c[1] ~= '' and not c[1]:match('^%s*#') then
      local id, name, pkg, cat, doms = c[1], c[2], c[3] or '', c[4] or '', c[5] or ''
      local pk = pkg:lower()
      local isPkg = (pk ~= '' and pk:find('.', 1, true) ~= nil)
      local k = isPkg and ('p:' .. pk) or ('i:' .. id)
      if byIdLookup[id] and rowIndex[k] == nil then k = 'i:' .. id end
      local idx = rowIndex[k]
      if not idx and byIdLookup[id] then idx = byIdLookup[id] end
      if not idx then
        merged[#merged + 1] = { id = id, name = name, pkg = pkg, cat = cat, doms = {}, builtin = isBuiltinFile, extra = false }
        idx = #merged
        rowIndex[k] = idx
        if isPkg then rowIndex['p:' .. pk] = idx end
        rowIndex['i:' .. id] = idx
        byIdLookup[id] = idx
      else
        local m = merged[idx]
        if m.cat == '' or m.cat == '常用网站' then
          if cat ~= '' then m.cat = cat end
        end
        if m.name == '' and name ~= '' then m.name = name end
        if m.pkg == '' and pkg ~= '' then m.pkg = pkg end
      end
      local m = merged[idx]
      if doms ~= '' then
        for d in doms:gmatch('[^,]+') do
          d = d:lower():gsub('^%s+', ''):gsub('%s+$', ''):gsub('^%.+', ''):gsub('%.+$', '')
          if d ~= '' and not isDropped(m.id, d) and not isDropped(id, d) then m.doms[d] = true end
        end
      end
    end
  end
  f:close()
end

readTsv(dir .. '/apps.tsv', true)
readTsv(dir .. '/custom-apps.tsv', false)

-- 手写 JSON 序列化（设备 cjson 版本无 encode_empty_table_as_object，手写保证空数组是 [] 且字符串转义严格正确）
local function jstr(s)
  s = tostring(s or '')
  s = s:gsub('\\', '\\\\'):gsub('"', '\\"'):gsub('[%z\1-\31\127]', ' ')
  return '"' .. s .. '"'
end

local iconVer = os.getenv('ICON_VER') or ''

local function hasIconFile(id)
  if not id or id == '' or id:find('[^A-Za-z0-9_.-]') then return false end
  local f = io.open(dir .. '/www/icons/' .. id .. '.png', 'rb')
  if not f then return false end
  local sz = f:seek('end', 0) or 0
  f:close()
  return sz > 200
end

local function buildEntry(m, domainsMap, rulesArr)
  local dl = {}
  for d in pairs(domainsMap or {}) do dl[#dl + 1] = d end
  table.sort(dl)
  local dpart = {}
  for i = 1, #dl do dpart[i] = jstr(dl[i]) end
  local rpart = {}
  for i = 1, #(rulesArr or {}) do
    rpart[i] = '[' .. jstr(rulesArr[i][1]) .. ',' .. jstr(rulesArr[i][2]) .. ',' .. rulesArr[i][3] .. ']'
  end
  return '{"id":' .. jstr(m.id) .. ',"name":' .. jstr(m.name) .. ',"pkg":' .. jstr(m.pkg or '')
    .. ',"cat":' .. jstr(m.cat ~= '' and m.cat or '其他')
    .. ',"domains":[' .. table.concat(dpart, ',') .. ']'
    .. ',"rules":[' .. table.concat(rpart, ',') .. ']'
    .. ',"icon":' .. jstr(m.icon or '')
    .. ',"iv":' .. jstr(iconVer)
    .. ',"builtin":' .. (m.builtin and 'true' or 'false')
    .. ',"extra":' .. (m.extra and 'true' or 'false') .. '}'
end

local function sortedRulesFor(appId)
  local ers = explicitRules[appId]
  local out = {}
  if ers then
    table.sort(ers, function(a, b)
      if a.prio ~= b.prio then return a.prio > b.prio end
      return a.key < b.key
    end)
    for j = 1, #ers do out[j] = { ers[j].kind, ers[j].val, ers[j].prio } end
  end
  return out
end

local parts = {}
local usedIds = {}
for i = 1, #merged do
  local m = merged[i]
  if not usedIds[m.id] then
    usedIds[m.id] = true
    local doms = {}
    for d in pairs(m.doms) do doms[d] = true end
    local dd = extraDomains[m.id]
    if dd then for d in pairs(dd) do doms[d] = true end end
    m.icon = hasIconFile(m.id) and m.id or ''
    parts[#parts + 1] = buildEntry(m, doms, sortedRulesFor(m.id))
  end
end

for _, sid in ipairs(ctx.extraApps) do
  if not usedIds[sid] then
    usedIds[sid] = true
    local meta = ctx.appMeta[sid]
    -- 服务卡只在确有专属图标文件时才返回 icon，否则返回 '' 让前端显示首字圆标，绝不借用小米/QQ/谷歌的图标
    local ic = ''
    for _, cand in ipairs({ sid, meta.icon }) do
      if hasIconFile(cand) then ic = cand; break end
    end
    local m = { id = sid, name = meta.name, pkg = meta.pkg or '', cat = meta.cat, icon = ic, builtin = true, extra = true }
    parts[#parts + 1] = buildEntry(m, extraDomains[sid], sortedRulesFor(sid))
  end
end

io.write('[' .. table.concat(parts, ',') .. ']\n')
