-- favdomains.lua — 读 stdin 的 host（每行一个），输出「可注册主域名（eTLD）」去重排序列表
-- 规则与 cgi-bin/fav 的 etld 计算完全一致；供 favfill.sh（一键补缺网站图标）批量抓取用
local two = { ["com.cn"]=1,["net.cn"]=1,["org.cn"]=1,["gov.cn"]=1,["edu.cn"]=1,["ac.cn"]=1,
  ["co.jp"]=1,["ne.jp"]=1,["or.jp"]=1,["co.kr"]=1,["or.kr"]=1,["co.uk"]=1,["org.uk"]=1,["ac.uk"]=1,
  ["com.hk"]=1,["org.hk"]=1,["edu.hk"]=1,["com.tw"]=1,["org.tw"]=1,["com.au"]=1,["net.au"]=1,["org.au"]=1,
  ["co.in"]=1,["co.nz"]=1,["com.sg"]=1,["com.my"]=1,["com.br"]=1,["com.mo"]=1,["com.vn"]=1 }
local LOCAL_SUF = { '.local', '.lan', '.internal', '.home', '.arpa', '.invalid', '.localhost' }
local function etld(h)
  local parts = {}
  for p in h:gmatch("[^%.]+") do parts[#parts + 1] = p end
  local n = #parts
  if n <= 1 then return h end
  local tail2 = parts[n - 1] .. "." .. parts[n]
  if n >= 3 and two[tail2] then return parts[n - 2] .. "." .. tail2 end
  return tail2
end
local function valid(h)
  if not h or h == '' or #h > 253 then return false end
  if not h:match('^[a-z0-9%.%-]+$') then return false end
  if h:sub(1, 1) == '.' or h:sub(-1) == '.' then return false end
  if h:find('..', 1, true) then return false end
  if not h:find('.', 1, true) then return false end
  if h:match('^[%d%.]+$') then return false end
  if h == 'localhost' then return false end
  for _, s in ipairs(LOCAL_SUF) do
    if #h > #s and h:sub(-#s) == s then return false end
  end
  return true
end
local seen, out = {}, {}
for line in io.lines() do
  local h = tostring(line or ''):gsub('%s+', ''):lower()
  h = h:gsub('^%*\\.', ''):gsub('^www\\.', ''):gsub('%.$', '')
  if valid(h) then
    local e = etld(h)
    if valid(e) and not seen[e] then seen[e] = true; out[#out + 1] = e end
  end
end
table.sort(out)
for _, e in ipairs(out) do io.write(e, '\n') end
