-- sitetitle.lua <html_file> : 从网页 HTML 里提取 <title> 作为「网站名」
-- 规则：只接受合法 UTF-8（GBK 等页面宁可不给也不错乱码）；压缩空白；优先取分隔符前的站点短名；最多 48 个字符
local path = arg[1]
local f = io.open(path, 'rb')
if not f then os.exit(0) end
local s = f:read('*a') or ''
f:close()
local t = s:match('<[Tt][Ii][Tt][Ll][Ee][^>]*>(.-)</[Tt][Ii][Tt][Ll][Ee]>') or ''
if t == '' then os.exit(0) end
t = t:gsub('<[^>]+>', '')
  :gsub('&#x([0-9a-fA-F]+);', function(h) local n = tonumber(h, 16); return (n and n < 128) and string.char(n) or '' end)
  :gsub('&#(%d+);', function(n) local v = tonumber(n); return (v and v < 128) and string.char(v) or '' end)
  :gsub('&amp;', '&'):gsub('&lt;', '<'):gsub('&gt;', '>'):gsub('&quot;', '"'):gsub('&#39;', "'"):gsub('&nbsp;', ' ')
t = t:gsub('%s+', ' '):gsub('^%s+', ''):gsub('%s+$', '')
if t == '' then os.exit(0) end

-- UTF-8 合法性校验
local function valid_utf8(str)
  local i, n = 1, #str
  while i <= n do
    local c = str:byte(i)
    if c < 0x80 then i = i + 1
    elseif c >= 0xC2 and c <= 0xDF then
      local b1 = str:byte(i + 1)
      if not (b1 and b1 >= 0x80 and b1 <= 0xBF) then return false end
      i = i + 2
    elseif c >= 0xE0 and c <= 0xEF then
      local b1, b2 = str:byte(i + 1), str:byte(i + 2)
      if not (b1 and b2 and b1 >= 0x80 and b1 <= 0xBF and b2 >= 0x80 and b2 <= 0xBF) then return false end
      if c == 0xE0 and b1 < 0xA0 then return false end
      if c == 0xED and b1 > 0x9F then return false end
      i = i + 3
    elseif c >= 0xF0 and c <= 0xF4 then
      local b1, b2, b3 = str:byte(i + 1), str:byte(i + 2), str:byte(i + 3)
      if not (b1 and b2 and b3 and b1 >= 0x80 and b1 <= 0xBF and b2 >= 0x80 and b2 <= 0xBF and b3 >= 0x80 and b3 <= 0xBF) then return false end
      if c == 0xF0 and b1 < 0x90 then return false end
      if c == 0xF4 and b1 > 0x8F then return false end
      i = i + 4
    else
      return false
    end
  end
  return true
end
if not valid_utf8(t) then os.exit(0) end

-- 取站点短名：优先按 " - " / " | " / " · " / " — " 等分隔符前的部分
-- 注意：分隔符多为多字节 UTF-8，必须用 plain find（Lua 字符类按字节匹配，无法匹配「·」这类多字节字符）
local seps = { ' - ', ' | ', ' · ', ' — ', ' – ', '●', '・' }
local cut = nil
for _, sep in ipairs(seps) do
  local p = t:find(sep, 1, true)
  if p and p > 1 and (not cut or p < cut) then cut = p - 1 end
end
if cut then
  local prefix = t:sub(1, cut):gsub('%s+$', '')
  if #prefix >= 2 then t = prefix end
end
-- 截断到 48 个 UTF-8 字符
local out, cnt, i = {}, 0, 1
while i <= #t and cnt < 48 do
  local c = t:byte(i)
  local len = 1
  if c >= 0xF0 then len = 4 elseif c >= 0xE0 then len = 3 elseif c >= 0xC0 then len = 2 end
  out[#out + 1] = t:sub(i, i + len - 1)
  cnt = cnt + 1
  i = i + len
end
io.write(table.concat(out))
