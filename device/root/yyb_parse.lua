-- yyb_parse.lua — 解析应用宝多个 HTML 页（SSR __NEXT_DATA__ / flight 数据），提取去重后的应用条目
-- 输出 TSV（保持首次出现顺序）：pkg \t name \t icon \t is_game \t cate \t tags
-- 用法：lua yyb_parse.lua file1.html [file2.html ...]

local order = {}
local seen = {}

local function clean(s)
  if not s then return '' end
  s = s:gsub('\\u0026', '&'):gsub('\\"', '"'):gsub('\\/', '/')
  s = s:gsub('[\t\r\n]', ' '):gsub('%s+', ' ')
  return (s:gsub('^%s+', ''):gsub('%s+$', ''))
end

local function qfield(seg, key)
  local pat = '"' .. key .. '"%s*:%s*"'
  local a, b = seg:find(pat)
  if not a then return '' end
  local pos = b + 1
  local out = {}
  while pos <= #seg do
    local c = seg:sub(pos, pos)
    if c == '\\' then
      local nx = seg:sub(pos + 1, pos + 1)
      if nx == 'u' then
        local hex = seg:sub(pos + 2, pos + 5)
        out[#out + 1] = '\\u' .. hex
        pos = pos + 6
      else
        out[#out + 1] = nx
        pos = pos + 2
      end
    elseif c == '"' then
      return clean(table.concat(out))
    else
      out[#out + 1] = c
      pos = pos + 1
    end
  end
  return clean(table.concat(out))
end

local function tagsField(seg)
  local t = qfield(seg, 'tags')
  if t ~= '' then return t end
  local arr = seg:match('"tags"%s*:%s*(%b[])')
  if arr then
    local parts = {}
    for s in arr:gmatch('"([^"\\]*)"') do
      parts[#parts + 1] = s
      if #parts >= 6 then break end
    end
    return clean(table.concat(parts, ','))
  end
  return qfield(seg, 'tag_name')
end

local function is_bad_pkg(pkg)
  if not pkg or pkg == '' then return true end
  local lp = pkg:lower()
  if lp == 'com.tencent.android.qqdownloader' then return true end
  if lp:match('^com%.tencent%.pcgame') or lp:find('%.pcgame%.', 1, true) then return true end
  if not lp:match('^[%a][%w_]+%.[%w_%.]+$') then return true end
  if #lp < 5 or #lp > 160 then return true end
  return false
end

local function page_cate_hint(h, path)
  -- 由文件名末尾分类 id（30_acat_<cid>.html / 20_gcat_<cid>.html）精确反查本页分类名，避免导航顺序误导
  local cid = path and path:match('_(%d+)%.html$')
  if cid and cid ~= '0' then
    local name = h:match('"category_id":"' .. cid .. '","category_name":"([^"]+)"')
    if name then return clean(name) end
  end
  return ''
end

local function parse_file(path)
  local f = io.open(path, 'rb')
  if not f then return end
  local h = f:read('*a')
  f:close()
  local pageCate = page_cate_hint(h, path)

  local pos = 1
  while true do
    local p = h:find('"pkg_name":"', pos, true)
    if not p then break end
    local nextp = h:find('"pkg_name":"', p + 12, true)
    local we = math.min(nextp and (nextp - 1) or (#h + 1), p + 12000)
    -- 先剥掉 report_info（含超长 base64 rid 与嵌套 pkg_name 字符串干扰）再截段
    local raw_seg = h:sub(p, we):gsub('"report_info"%s*:%s*%b{}', '')
    local seg = raw_seg:sub(1, 6000)
    local pkg = seg:match('^"pkg_name":"([^"]+)"')

    if not is_bad_pkg(pkg) then
      local key = pkg:lower()
      local name = qfield(seg, 'name')
      local icon = qfield(seg, 'icon')
      local isg = seg:match('"is_game"%s*:%s*"?(%d)"?') or ''
      local cate = qfield(seg, 'cate_name_new')
      if cate == '' then cate = qfield(seg, 'cate_name') end
      local tags = tagsField(seg)
      if cate == '' then cate = pageCate end
      if isg == '' then isg = '0' end

      local rec = { pkg = pkg, name = name, icon = icon, isg = isg, cate = cate, tags = tags }
      if not seen[key] then
        seen[key] = rec
        order[#order + 1] = rec
      else
        local o = seen[key]
        if (o.name == '' or #name > #o.name) and name ~= '' and #name <= 120 then o.name = name end
        if o.icon == '' and icon ~= '' then o.icon = icon end
        if o.isg == '' and isg ~= '' then o.isg = isg end
        if o.cate == '' and cate ~= '' then o.cate = cate end
        if o.tags == '' and tags ~= '' then o.tags = tags end
      end
    end
    pos = p + 12
  end
end

for i = 1, #arg do parse_file(arg[i]) end
for i = 1, #order do
  local r = order[i]
  io.write(r.pkg, '\t', r.name, '\t', r.icon, '\t', r.isg, '\t', r.cate, '\t', r.tags, '\n')
end
