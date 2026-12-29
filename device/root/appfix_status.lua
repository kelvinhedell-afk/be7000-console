-- appfix_status.lua — 特征库「适配进度」JSON：正在适配(running) + 最近适配(recent)
-- 数据：/tmp/appfix/p<pid>.live（ifetch 正在适配，/proc/<pid> 存活才算）
--       /tmp/appfix/id_<id>.live（appimp 后台工人正在适配，工人锁存在才算）
--       /data/monitor/appfix_log.tsv（最近完成的适配，ts/id/name/cat/store/key/result）
local ADIR = '/tmp/appfix'
local ALOG = '/data/monitor/appfix_log.tsv'
local now = os.time()

local function jstr(s)
  if s == nil then return '""' end
  s = tostring(s)
  s = s:gsub('\\', '\\\\'):gsub('"', '\\"'):gsub('[%z\1-\31\127]', function(c)
    return string.format('\\u%04x', string.byte(c))
  end)
  return '"' .. s .. '"'
end

local function exists(p)
  local f = io.open(p, 'rb')
  if f then f:close(); return true end
  return false
end

local running = {}
local p = io.popen('ls -1 ' .. ADIR .. ' 2>/dev/null')
if p then
  for name in p:lines() do
    local pid = name:match('^p(%d+)%.live$')
    local idk = name:match('^id_(.+)%.live$')
    if pid or idk then
      local full = ADIR .. '/' .. name
      local alive = false
      if pid then alive = exists('/proc/' .. pid .. '/cmdline')
      else alive = exists('/tmp/.appimp_worker.lock') end
      if not alive then
        os.remove(full)
      else
        local f = io.open(full, 'rb')
        local line = f and f:read('*l')
        if f then f:close() end
        if line then
          local ts, id, nm, cat, store, key = line:match('^(%d+)|([^|]*)|([^|]*)|([^|]*)|([^|]*)|([^|]*)$')
          if ts then
            running[#running + 1] = { ts = tonumber(ts) or 0, id = id, name = nm, cat = cat, store = store, key = key }
          end
        end
      end
    end
  end
  p:close()
end
table.sort(running, function(a, b)
  if a.ts ~= b.ts then return a.ts > b.ts end
  return a.id < b.id
end)

local recent = {}
local f = io.open(ALOG, 'rb')
if f then
  for line in f:lines() do
    local ts, id, nm, cat, store, key, res = line:match('^(%d+)\t([^\t]*)\t([^\t]*)\t([^\t]*)\t([^\t]*)\t([^\t]*)\t([^\t]*)$')
    if ts then
      recent[#recent + 1] = { ts = tonumber(ts) or 0, id = id, name = nm, cat = cat, store = store, key = key, result = res }
    end
  end
  f:close()
end

local buf = {}
buf[#buf + 1] = '{"running":['
for i = 1, #running do
  local r = running[i]
  if i > 1 then buf[#buf + 1] = ',' end
  buf[#buf + 1] = '{"ts":' .. r.ts .. ',"age":' .. math.max(0, now - r.ts) .. ',"id":' .. jstr(r.id) .. ',"name":' .. jstr(r.name) .. ',"cat":' .. jstr(r.cat) .. ',"store":' .. jstr(r.store) .. ',"key":' .. jstr(r.key) .. '}'
end
buf[#buf + 1] = '],"recent":['
local n = #recent
local lim = 12
local c = 0
for i = n, 1, -1 do
  c = c + 1
  if c > lim then break end
  local r = recent[i]
  if c > 1 then buf[#buf + 1] = ',' end
  buf[#buf + 1] = '{"ts":' .. r.ts .. ',"age":' .. math.max(0, now - r.ts) .. ',"id":' .. jstr(r.id) .. ',"name":' .. jstr(r.name) .. ',"cat":' .. jstr(r.cat) .. ',"store":' .. jstr(r.store) .. ',"key":' .. jstr(r.key) .. ',"result":' .. jstr(r.result) .. '}'
end
buf[#buf + 1] = ']}\n'
io.write(table.concat(buf))
