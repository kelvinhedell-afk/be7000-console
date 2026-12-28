-- siteicon.lua <html_file> <base_url> : 从网页 HTML 解析站点自身图标链接（apple-touch-icon 优先）
local path, base = arg[1], arg[2] or ''
local f = io.open(path, 'rb')
if not f then os.exit(0) end
local s = f:read('*a') or ''
f:close()

local q, sq = string.char(34), string.char(39)
local dq_pat = '^"(.-)"'
local sq_pat = "^'(.-)'"
local function attr(tag, key)
  local low = tag:lower()
  local a, b = low:find('%f[%a]' .. key .. '%s*=')
  if not a then return '' end
  local rest = tag:sub(b + 1)
  local c = rest:sub(1, 1)
  if c == q then return rest:match(dq_pat) or '' end
  if c == sq then return rest:match(sq_pat) or '' end
  return rest:match('^([^%s>]+)') or ''
end

local bpath = base:match('^(https?://[^/]+)') or ''
local bdir = base:match('^(https?://.*/)') or (bpath .. '/')
local touch, other = {}, {}
local seen = {}
for tag in s:gmatch('<[lL][iI][nN][kK]%f[%s>][^>]*>') do
  local rel = attr(tag, 'rel'):lower()
  if rel:find('icon') then
    local href = attr(tag, 'href')
    local lh = href:lower()
    if href ~= '' and not lh:find('%.svg') and lh:sub(1, 5) ~= 'data:' then
      local u
      if href:find('^https?://') then u = href
      elseif href:sub(1, 2) == '//' then u = 'https:' .. href
      elseif href:sub(1, 1) == '/' then u = bpath .. href
      else u = bdir .. href end
      if not seen[u] then
        seen[u] = true
        if rel:find('apple') then table.insert(touch, u) else table.insert(other, u) end
      end
    end
  end
end
for _, u in ipairs(touch) do io.write(u .. '\n') end
for _, u in ipairs(other) do io.write(u .. '\n') end
