-- play_parse.lua <is_game> <cat_hint> <file1.html> [file2.html ...]
-- Google Play 分类页/榜单页/搜索页解析（兼容 Lua 5.1，无 goto）
-- Play 现代页面在 <a href="/store/apps/details?id=PKG" aria-label="名称" ...></a> 后紧跟兄弟 <div> 内放图标与标题
-- 同时兜底 AF_initDataCallback JSON 结构
-- 输出 TSV：pkg \t name \t icon \t is_game \t cat_hint（分类由外层 libmeta.mapcat-batch 统一计算）

local is_game = arg[1] or '0'
local cat_hint = arg[2] or '工具'

local function unesc(s)
  if not s then return '' end
  s = s:gsub('\\u([0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F])', function(h)
    local n = tonumber(h, 16)
    if not n or n == 0 then return ' ' end
    if n < 128 then return string.char(n)
    elseif n < 2048 then return string.char(192 + math.floor(n / 64), 128 + (n % 64))
    else return string.char(224 + math.floor(n / 4096), 128 + (math.floor(n / 64) % 64), 128 + (n % 64)) end
  end)
  s = s:gsub('\\"', '"'):gsub('\\/', '/'):gsub('\\n', ' ')
  return s
end

local function clean(nm)
  nm = unesc(nm or ''):gsub('&amp;', '&'):gsub('&#39;', "'"):gsub('&quot;', '"'):gsub('&nbsp;', ' ')
  nm = nm:gsub('<%/?[a-zA-Z][^>]->', ''):gsub('[%c|\t]', ' '):gsub('%s+', ' ')
  nm = nm:gsub('^%s+', ''):gsub('%s+$', '')
  nm = nm:gsub('^[Ii]con [Ii]mage%s+', ''):gsub('^[Aa]pp [Ii]con%s*:%s*', ''):gsub('^图标[:：]?%s*', '')
  if #nm > 90 then nm = nm:sub(1, 90) end
  return nm
end

local function icon_norm(u)
  if not u or u == '' then return '' end
  u = unesc(u)
  if not u:find('^https://[%w%-%.]*googleusercontent%.com/') then return '' end
  u = u:gsub('=[sw][^&"]*$', ''):gsub('=[hw][^&"]*$', ''):gsub('%-rw$', '')
  return u .. '=s256-rw'
end

local function ok_pkg(p)
  if not p then return false end
  if not p:match('^[%a][%w_]*%.[%w_.]+$') then return false end
  if p:find('%.pcgame') then return false end
  if p == 'com.android.vending' then return false end
  return true
end

for i = 3, #arg do
  local path = arg[i]
  local f = io.open(path, 'rb')
  local s = f and f:read('*a') or ''
  if f then f:close() end
  os.remove(path)

  if #s >= 2000 then
    local seen = {}

    -- ---------- 1) HTML 锚点卡片 ----------
    local pos = 1
    local hits = 0
    while hits < 200 do
      local a, b, pkg = s:find('href="/store/apps/details%?id=([^"&]+)"', pos)
      if not a then break end
      -- 跳到该 <a ...> 标签结束（标签内 aria-label 才是卡片名）
      local tag_end = s:find('>', b + 1, true) or b
      local tag = s:sub(a, tag_end)
      local name_in_tag = tag:match('aria%-label="([^"]*)"') or ''

      local nb = s:find('href="/store/apps/details?id=', tag_end + 1, true)
      -- 卡片内容窗口：到下一个卡片链接（最多 7000 字节）
      local epos = nb and (nb - 1) or math.min(#s, tag_end + 7000)
      if epos - tag_end > 7000 then epos = tag_end + 7000 end
      local seg = s:sub(tag_end + 1, epos)

      pos = tag_end + 1
      if ok_pkg(pkg) then
        local lp = pkg:lower()
        if not seen[lp] then
          local name = clean(name_in_tag)
          if name == '' then
            name = clean(seg:match('title="([^"]+)"') or '')
          end
          if name == '' then
            name = clean(seg:match('alt="([^"]+)"') or '')
          end
          if name == '' then
            -- 第一个非空文本 div（排除「安装」「安装」按钮、评分、下载量）
            for cand in seg:gmatch('>([^<>&]-)<') do
              cand = clean(cand)
              if cand ~= '' and cand ~= '安装' and cand ~= 'Install' and cand ~= '获取' and cand ~= 'Get'
                 and not cand:match('^[%d%.]+[万亿%+]*$') and not cand:match('^[0-9%.]+$') and not cand:find('次下载') then
                name = cand
                break
              end
            end
          end

          -- 图标：找正方形图标尺寸的 play-lh 图（width 与 height 相等或图标 img），其次第一张 play-lh 图
          local icon = ''
          for u in seg:gmatch('src="(https://play%-lh%.googleusercontent%.com/[^"]+)"') do
            local iu = icon_norm(u)
            if iu ~= '' and not iu:find('avatar') then icon = iu; break end
          end
          if icon == '' then
            icon = icon_norm(seg:match('src="(https://lh%d%.googleusercontent%.com/[^"]+)"') or '')
          end

          if name ~= '' then
            seen[lp] = true
            hits = hits + 1
            io.write(pkg, '\t', name, '\t', icon, '\t', is_game, '\t', cat_hint, '\n')
          end
        end
      end
    end

    -- ---------- 2) JSON 卡片兜底（页面没有 HTML href 链接时，例如纯 AF_initData 变体） ----------
    if hits < 5 then
      pos = 1
      local jn = 0
      while jn < 150 do
        local a, b, pkg = s:find('"%s*",?7%]', pos)
        if not a then break end
        -- 往前找 ["PKG",7]
        local pa, pb = s:find('%["([%w%._]+)"%s*,%s*7%]', math.max(1, a - 30))
        -- 直接在附近 120 字节内找 ["pkg",7]
        local chunk = s:sub(math.max(1, a - 80), b)
        local pk2 = chunk:match('%["([%w%._]+)"%s*,%s*7%]')
        pos = b + 1
        if pk2 and ok_pkg(pk2) then
          local lp = pk2:lower()
          if not seen[lp] then
            local card = s:sub(b + 1, math.min(#s, b + 6000))
            local icon = ''
            for u in card:gmatch('"(https://play%-lh%.googleusercontent%.com/[^"\\]+)"') do
              icon = icon_norm(u)
              if icon ~= '' then break end
            end
            local name = ''
            for cand, ver in card:gmatch('"([^"\\]+)"%s*,%s*%["([%d%.]+)"') do
              if #cand >= 1 and #cand <= 80 and not cand:find('http') then name = cand; break end
            end
            name = clean(name)
            if name ~= '' and icon ~= '' then
              seen[lp] = true
              jn = jn + 1
              io.write(pk2, '\t', name, '\t', icon, '\t', is_game, '\t', cat_hint, '\n')
            end
          end
        end
      end
    end
  end
end
