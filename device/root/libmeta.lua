-- libmeta.lua — 应用宝 / Google Play / iTunes 元数据精确提取与分类映射（纯 Lua 5.1，无外部依赖）
-- 原则：只认「严格核对过包名/精确名称」的对象，绝不用商店搜索页或推荐位第一条兜底。

local cmd = arg and arg[1] or ""

local function plain_find(s, sub, init)
  return string.find(s, sub, init or 1, true)
end

local function esc_utf8(cp)
  if cp < 0x80 then return string.char(cp)
  elseif cp < 0x800 then
    return string.char(192 + math.floor(cp / 64), 128 + (cp % 64))
  elseif cp < 0x10000 then
    return string.char(224 + math.floor(cp / 4096), 128 + (math.floor(cp / 64) % 64), 128 + (cp % 64))
  else
    return string.char(240 + math.floor(cp / 262144), 128 + (math.floor(cp / 4096) % 64), 128 + (math.floor(cp / 64) % 64), 128 + (cp % 64))
  end
end

local ESC = { ['"'] = '"', ['\\'] = '\\', ['/'] = '/', ['b'] = ' ', ['f'] = ' ', ['n'] = ' ', ['r'] = ' ', ['t'] = ' ' }

local function unesc(raw)
  local out = {}
  local i = 1
  local n = string.len(raw)
  while i <= n do
    local c = string.sub(raw, i, i)
    if c == '\\' and i < n then
      local nx = string.sub(raw, i + 1, i + 1)
      if nx == 'u' then
        local hex = string.sub(raw, i + 2, i + 5)
        local cp = tonumber(hex, 16)
        if cp then out[#out + 1] = esc_utf8(cp); i = i + 6
        else out[#out + 1] = ' '; i = i + 2 end
      else
        out[#out + 1] = ESC[nx] or nx
        i = i + 2
      end
    else
      out[#out + 1] = c
      i = i + 1
    end
  end
  local s = table.concat(out)
  s = string.gsub(s, '[\t\r\n]', ' ')
  return s
end

-- 从 obj 字符串的字段位置取 JSON 字符串值（正确处理转义引号）
local function jfield(obj, key)
  local pat = '"' .. key .. '"%s*:%s*"'
  local pos = 1
  while true do
    local a, b = string.find(obj, pat, pos)
    if not b then return '' end
    local p = b + 1
    local st = p
    while p <= string.len(obj) do
      local ch = string.sub(obj, p, p)
      if ch == '\\' then
        p = p + 2
      elseif ch == '"' then
        return unesc(string.sub(obj, st, p - 1))
      else
        p = p + 1
      end
    end
    pos = b + 1
  end
end

local function jnum(obj, key)
  local pat = '"' .. key .. '"%s*:%s*"?' .. '([0-9]+)' .. '"?'
  local v = string.match(obj, pat)
  return v or ''
end

local function readfile(path)
  local f = io.open(path, 'rb')
  if not f then return nil end
  local s = f:read('*a')
  f:close()
  return s
end

local function html_unesc(s)
  s = string.gsub(s, '&quot;', '"')
  s = string.gsub(s, '&#39;', "'")
  s = string.gsub(s, '&#039;', "'")
  s = string.gsub(s, '&lt;', '<')
  s = string.gsub(s, '&gt;', '>')
  s = string.gsub(s, '&amp;', '&')
  s = string.gsub(s, '[\t\r\n]', ' ')
  return s
end

local function parse_yyb(path, pkg)
  if pkg == '' then os.exit(1) end
  local s = readfile(path)
  if not s then os.exit(1) end
  local pos = 1
  while true do
    local a, b, p = string.find(s, '"pkg_name"%s*:%s*"([^"]+)"', pos)
    if not a then break end
    if p == pkg then
      local _, nxt = string.find(s, '"pkg_name"%s*:%s*"', b + 1)
      local limit = (nxt or (b + 8000)) - 1
      if limit > b + 8000 then limit = b + 8000 end
      local obj = string.sub(s, a, limit)
      local name = jfield(obj, 'name')
      local icon = jfield(obj, 'icon')
      local isg = jnum(obj, 'is_game')
      local cate = jfield(obj, 'cate_name_new')
      local tags = jfield(obj, 'tags')
      if name == '' and icon == '' then os.exit(1) end
      if string.sub(icon, 1, 4) ~= 'http' then
        local alt = string.match(obj, '(https?://pp%.myapp%.com/ma_icon/[^"\\]+)')
        if alt then icon = alt end
      end
      print(table.concat({ name, icon, isg, cate, tags }, '\t'))
      os.exit(0)
    end
    pos = b + 1
  end
  os.exit(1)
end

local function parse_play(path, pkg)
  local s = readfile(path)
  if not s or pkg == '' then os.exit(1) end
  -- 必须确认页面确实是该包名的详情页（Play 未收录会跳搜索或 404 页）
  local found_id = false
  local opos = 1
  while true do
    local a, b = plain_find(s, 'details?id=', opos)
    if not a then break end
    local after = string.sub(s, b + 1, b + string.len(pkg) + 2)
    if string.sub(after, 1, string.len(pkg)) == pkg then
      local term = string.sub(after, string.len(pkg) + 1, string.len(pkg) + 1)
      if term == '&' or term == '"' or term == "'" or term == ' ' or term == '' then found_id = true; break end
    end
    opos = b + 1
  end
  if not found_id then os.exit(1) end
  local title = ''
  for m in string.gmatch(s, '<meta%s+property="og:title"%s+content="([^"]*)"') do title = m; break end
  if title == '' then
    for m in string.gmatch(s, '<meta%s+content="([^"]*)"%s+property="og:title"') do title = m; break end
  end
  title = html_unesc(title)
  title = string.gsub(title, '%s*%-%s*Google Play.*$', '')
  local byp = string.match(title, '^([^%s]+)%s+by%s+.+$')
  if byp and string.len(byp) <= 24 then title = byp end
  local icon = ''
  for m in string.gmatch(s, '<meta%s+property="og:image"%s+content="([^"]*)"') do icon = m; break end
  if icon == '' then
    for m in string.gmatch(s, '<meta%s+content="([^"]*)"%s+property="og:image"') do icon = m; break end
  end
  icon = html_unesc(icon)
  if icon ~= '' then icon = string.gsub(icon, '=.*$', '=s128') end
  local code, label = string.match(s, 'category/([A-Z_]+)"%s+aria%-label="([^"]+)"')
  code = code or ''
  label = label and html_unesc(label) or ''
  if title == '' then os.exit(1) end
  print(table.concat({ title, icon, code, label }, '\t'))
  os.exit(0)
end

-- 判断 hay（cate/tags 拼接小写）里是否含任一关键词（plain find，不会触发模式魔法字符）
local function has_any(hay, list)
  for _, k in ipairs(list) do
    if plain_find(hay, k, 1) then return true end
  end
  return false
end

-- 精确包名权威映射：防止商店「社交」标签里混入「社区」、或「工具」分类不带 AI 标签导致的误判
local KNOWN_PKG = {
  -- IM 聊天
  ['com.tencent.mm']='聊天', ['com.tencent.mobileqq']='聊天', ['com.tencent.qqlite']='聊天',
  ['com.tencent.tim']='聊天', ['com.tencent.wework']='聊天', ['com.alibaba.android.rimet']='聊天',
  ['com.ss.android.lark']='聊天', ['org.telegram.messenger']='聊天', ['org.telegram.messenger.web']='聊天',
  ['com.whatsapp']='聊天', ['com.whatsapp.w4b']='聊天', ['jp.naver.line.android']='聊天',
  ['com.skype.raider']='聊天', ['com.viber.voip']='聊天', ['im.ricochet']='聊天',
  ['com.slack']='聊天', ['us.zoom.videomeetings']='聊天', ['com.microsoft.teams']='聊天',
  -- 浏览器（商店 tags 常带「小说/阅读」，绝不能被阅读关键词抢走）
  ['com.tencent.mtt']='工具', ['com.ucmobile']='工具', ['com.android.chrome']='工具',
  ['com.quark.browser']='工具', ['com.browser2345']='工具', ['org.mozilla.firefox']='工具',
  ['org.mozilla.firefox_beta']='工具', ['com.opera.browser']='工具', ['com.sec.android.app.sbrowser']='工具',
  -- 内容社区 / 新闻（不是聊天软件，归 常用网站）
  ['com.sina.weibo']='常用网站', ['com.zhihu.android']='常用网站', ['com.douban.frodo']='常用网站',
  ['com.ss.android.article.news']='常用网站', ['com.sina.news']='常用网站', ['com.netease.newsreader.activity']='常用网站',
  ['com.ifeng.news2']='常用网站', ['com.tencent.news']='常用网站', ['com.xingin.xhs']='常用网站',
  ['com.reddit.frontpage']='常用网站', ['com.twitter.android']='常用网站', ['com.x.android']='常用网站',
  ['com.instagram.android']='常用网站', ['com.facebook.katana']='常用网站',
  -- 视频
  ['com.ss.android.ugc.aweme']='视频', ['com.ss.android.ugc.aweme.lite']='视频', ['com.smile.gifmaker']='视频',
  ['tv.danmaku.bili']='视频', ['com.tencent.qqlive']='视频', ['com.qiyi.video']='视频', ['com.youku.phone']='视频',
  ['com.sohu.sohuvideo']='视频', ['com.hunantv.imgo.activity']='视频', ['com.google.android.youtube']='视频',
  ['com.netflix.mediaclient']='视频', ['com.phoenix.video']='视频', ['tv.danmaku.bilibilihd']='视频',
  -- 音乐
  ['com.tencent.qqmusic']='音乐', ['com.netease.cloudmusic']='音乐', ['cn.kuwo.player']='音乐',
  ['com.kugou.android']='音乐', ['com.kugou.android.lite']='音乐', ['com.spotify.music']='音乐',
  ['com.apple.android.music']='音乐',
  -- 阅读
  ['com.tencent.weread']='阅读', ['com.dragon.read']='阅读', ['com.qidian.QDReader']='阅读',
  ['com.qidian.qdreader']='阅读', ['com.kmxs.reader']='阅读', ['com.amazon.kindle']='阅读', ['com.duokan.reader']='阅读',
  -- 教育
  ['com.chaoxing.mobile']='教育', ['com.able.wisdomtree']='教育', ['com.baidu.homework']='教育',
  ['com.duolingo']='教育', ['com.baicizhan.online']='教育',
  -- AI 助手（商店常只标「工具」且 tags 为空，必须按包名精确识别）
  ['com.tencent.hunyuan.app.chat']='AI', ['com.larus.nova']='AI', ['com.deepseek.chat']='AI',
  ['com.moonshot.kimichat']='AI', ['com.openai.chatgpt']='AI', ['com.anthropic.claude']='AI',
  ['com.google.android.apps.bard']='AI', ['ai.perplexity.app.android']='AI', ['ai.perplexity.android']='AI',
  ['com.baidu.newapp']='AI',
  -- 下载 / 网盘（应用宝常归「系统」、tags 只写「云服务」）
  ['com.baidu.netdisk']='下载', ['com.alicloud.databox']='下载', ['com.xunlei.downloadprovider']='下载',
  ['com.quark.cloud']='下载',
  -- 智能家居 / 生活
  ['com.xiaomi.smarthome']='生活', ['com.huawei.smarthome']='生活', ['com.tplink.ipc']='生活',
  -- 应用商店（常被误归工具，且小米商店包名与小米服务混淆）
  ['com.xiaomi.market']='下载', ['com.huawei.appmarket']='下载',
  -- 江苏广电视听客户端（名字以 ai 开头但不是 AI 助手，必须钉死在包名级）
  ['com.jsbc.ailitchi']='视频',
  -- 金融 / 购物
  ['com.eg.android.AlipayGphone']='金融', ['com.jingdong.app.mall']='购物', ['com.taobao.taobao']='购物',
  ['com.xunmeng.pinduoduo']='购物'
}
for k, v in pairs(KNOWN_PKG) do KNOWN_PKG[string.lower(k)] = v end

local function mapcat(is_game, cate, tags, name, pkg)
  pkg = string.lower(pkg or '')
  if pkg ~= '' and KNOWN_PKG[pkg] then return KNOWN_PKG[pkg] end
  is_game = is_game or ''
  cate = string.lower(cate or '')
  tags = string.lower(tags or '')
  name = string.lower(name or '')
  local chay = '|' .. cate .. '|'
  local hay = '|' .. cate .. '|' .. tags .. '|'
  local nhay = '|' .. name .. '|'

  local game_cats = { '游戏', 'slg', 'avg', 'stg', 'rpg', 'moba', '棋牌', '休闲益智', '射击', '策略', '动作', '冒险', '角色', '卡牌', '竞速', '塔防', '格斗', '桌游' }
  if is_game == '1' or is_game == 1 then return '游戏' end
  if has_any(chay, game_cats) then return '游戏' end
  if is_game == '' and cate == '' and has_any(nhay, { '斗地主', '消消乐', '跑酷', '传奇' }) then return '游戏' end

  -- AI 优先于泛「工具」「视频」标签（很多 AI 助手带「ai绘画/智能对话」但商店挂在工具或摄影下）
  if has_any(hay, { '人工智能', '大模型', 'ai助手', 'ai聊天', 'ai对话', 'ai工具', 'ai绘画', 'ai写作', 'ai生成', 'ai智能', '智能对话', 'chatgpt', 'deepseek', 'claude', 'perplexity' })
     or has_any(nhay, { '元宝', '豆包', 'kimi', '通义', '文心一言', '讯飞星火', 'chatgpt', 'deepseek', 'claude' })
     or string.find(nhay, '|ai[^%w]') or string.find(nhay, '[^a-z0-9]ai|') then return 'AI' end

  if has_any(nhay, { '浏览器', 'chrome' }) or has_any(chay, { '浏览器' }) then return '工具' end
  if has_any(hay, { '教育', '英语', '考试', '题库', '网课', '考研' }) or has_any(nhay, { '教育', '作业帮', '学习通', '知到' }) then return '教育' end
  if has_any(hay, { '阅读', '小说', '电子书', '书城', '漫画', '听书' }) or has_any(nhay, { '小说' }) then return '阅读' end
  if has_any(hay, { '网盘', '云盘', '离线下载', '应用商店', '应用市场', '应用宝' }) or has_any(nhay, { '网盘', '云盘' }) or cate == '下载工具' or cate == '下载' then return '下载' end
  if has_any(hay, { '招聘', '求职' }) or has_any(nhay, { '招聘' }) then return '招聘' end
  if has_any(hay, { '理财', '金融', '银行', '证券', '股票', '基金', '期货', '支付', '保险', '外汇' }) then return '金融' end
  if has_any(hay, { '购物', '电商', '商城', '海淘', '特卖', '团购' }) then return '购物' end
  if has_any(hay, { '音乐', '音频', '电台', '播客', 'k歌', '唱k' }) then return '音乐' end
  if has_any(hay, { '视频', '短视频', '影音', '影视', '追剧', '短剧' }) or has_any(chay, { '直播' }) or has_any(nhay, { '电视直播', '电视之家', '电视大全' }) then return '视频' end
  -- 社区/新闻只查 cate（tags 只查「微博/贴吧」，不查泛「社区」，避免微信标签里的「社区」误判）
  if has_any(chay, { '新闻', '资讯', '微博', '论坛' }) or has_any(hay, { '微博', '贴吧', '今日头条' }) then return '常用网站' end
  if has_any(hay, { '社交', '聊天', '通讯', '即时通讯', '交友', '婚恋' }) then return '聊天' end
  if has_any(hay, { '出行', '旅游', '地图', '导航', '美食', '外卖', '酒店', '生活', '健康', '医疗', '运动', '健身', '天气', '房产', '家居', '智能家居', '票务' }) then return '生活' end
  if has_any(hay, { '摄影', '拍照', '相机', '图片', '壁纸', '浏览器', '搜索', '工具', '办公', '效率', '商务', '笔记', '扫描', '输入法', '时钟', '系统', '安全', '优化', '定位' }) then return '工具' end
  return ''
end

local PLAY_MAP = {
  GAME = '游戏', GAME_ACTION = '游戏', GAME_ADVENTURE = '游戏', GAME_ARCADE = '游戏',
  GAME_BOARD = '游戏', GAME_CARD = '游戏', GAME_CASINO = '游戏', GAME_CASUAL = '游戏',
  GAME_EDUCATIONAL = '游戏', GAME_MUSIC = '游戏', GAME_PUZZLE = '游戏', GAME_RACING = '游戏',
  GAME_ROLE_PLAYING = '游戏', GAME_SIMULATION = '游戏', GAME_SPORTS = '游戏', GAME_STRATEGY = '游戏',
  GAME_TRIVIA = '游戏', GAME_WORD = '游戏',
  VIDEO_PLAYERS = '视频', ENTERTAINMENT = '视频',
  MUSIC_AND_AUDIO = '音乐',
  COMMUNICATION = '聊天', SOCIAL = '聊天', DATING = '聊天',
  FINANCE = '金融',
  SHOPPING = '购物',
  EDUCATION = '教育', BOOKS_AND_REFERENCE = '阅读',
  MAPS_AND_NAVIGATION = '生活', TRAVEL_AND_LOCAL = '生活', FOOD_AND_DRINK = '生活',
  HEALTH_AND_FITNESS = '生活', MEDICAL = '生活', LIFESTYLE = '生活', HOUSE_AND_HOME = '生活',
  EVENTS = '生活', AUTO_AND_VEHICLES = '生活', PARENTING = '生活',
  NEWS_AND_MAGAZINES = '常用网站',
  TOOLS = '工具', PRODUCTIVITY = '工具', BUSINESS = '工具', PERSONALIZATION = '工具',
  WEATHER = '工具', ART_AND_DESIGN = '工具', PHOTOGRAPHY = '工具', LIBRARIES_DEMO = '工具'
}

local function mapplay(code, label, pkg, name)
  local lp = string.lower(pkg or '')
  if lp ~= '' and KNOWN_PKG[lp] then return KNOWN_PKG[lp] end
  code = code or ''
  -- 名称里带强游戏词时优先判游戏（关键词搜索页 code 为空）
  if code == '' and name then
    if mapcat('', '', '', name, pkg) == '游戏' then return '游戏' end
  end
  if PLAY_MAP[code] and PLAY_MAP[code] ~= '工具' then return PLAY_MAP[code] end
  local m = mapcat('', label or '', '', name or label or '', pkg)
  if m ~= '' then return m end
  return PLAY_MAP[code] or '工具'
end

-- 规范化应用名用于 iTunes 精确匹配
local function norm_name(s)
  s = string.gsub(s or '', '%s+', '')
  s = string.lower(s)
  -- 只保留字母数字与中日韩字符（UTF-8 三字节序列中匹配 CJK 区间）
  s = string.gsub(s, '[^a-z0-9\128-\255]', '')
  return s
end

local function base_name(s)
  -- 去掉括号说明和横线副标题，用于商店名与预期名的双向包含判定
  s = string.gsub(s or '', '[%(（][^%)）]*[%|%)）]', '')
  s = string.gsub(s or '', '[%(（].*$', '')
  s = string.gsub(s or '', '%s*[%-%—:_：].*$', '')
  return norm_name(s)
end

local function exp_n_ok(e)
  return e ~= nil and e ~= '' and norm_name(e) ~= ''
end

local function parse_itunes(path, expected, exp_bundle)
  local s = readfile(path)
  if not s then os.exit(1) end
  expected = html_unesc(expected or '')
  exp_bundle = string.lower(html_unesc(exp_bundle or ''))
  -- iTunes JSON 中 artworkUrl512/artworkUrl100 出现在 trackName **之前**（相差约 300~800 字节），
  -- 因此必须从「上一个 trackName 之后、本 trackName 之前」的窗口里取最后出现的 artwork URL，绝不会串到下一个 App。
  local pos = 1
  local prev_b = 1
  local best_name, best_url, best_score = nil, nil, nil
  local function score_name(tn, exp_n, exp_b)
    local tnn = norm_name(tn)
    local tnb = base_name(tn)
    if exp_n ~= '' and tnn == exp_n then return 1 end
    if exp_b ~= '' and string.len(exp_b) >= 2 and tnb == exp_b then return 2 end
    if exp_n ~= '' and string.len(exp_n) >= 4 then
      local tl = string.lower(tn)
      local el = string.lower(string.gsub(expected, '^%s+', ''))
      el = string.gsub(el, '%s+$', '')
      if string.len(el) >= 4 and string.sub(tl, 1, string.len(el)) == el then
        local nxt = string.sub(tl, string.len(el) + 1, string.len(el) + 1)
        local b2 = string.sub(tl, string.len(el) + 1, string.len(el) + 3)
        local seps = { ['-']=1, ['_']=1, [':']=1, [' ']=1, ['|']=1, ['(']=1, ['[']=1 }
        if seps[nxt] or b2 == '：' or b2 == '（' or b2 == '【' or b2 == '—' or b2 == '－' or b2 == '·' then
          return 3
        end
      end
    end
    return nil
  end

  while true do
    local a, b = plain_find(s, '"trackName"', pos)
    if not a then break end
    local na = plain_find(s, '"trackName"', b + 1) or (string.len(s) + 1)
    local art_start = prev_b
    -- 在 [art_start, a) 里找最后一个 artworkUrl512 或 artworkUrl100
    local best_art_pos, best_art_url = nil, nil
    for _, key in ipairs({ 'artworkUrl512', 'artworkUrl100' }) do
      local p = art_start
      while true do
        local f1, f2 = string.find(s, '"' .. key .. '"%s*:%s*"', p)
        if not f1 or f2 >= a then break end
        local e1 = string.find(s, '"', f2 + 1, true)
        if e1 and e1 < a then
          local u = string.sub(s, f2 + 1, e1 - 1)
          if key == 'artworkUrl100' then u = string.gsub(u, '100x100bb', '512x512bb') end
          if not best_art_pos or f2 > best_art_pos then
            best_art_pos = f2; best_art_url = u
          end
        end
        p = f2 + 1
      end
    end
    local seg = string.sub(s, a, na - 1)
    local tn = jfield(seg, 'trackName')
    local bid = string.lower(jfield(seg, 'bundleId'))
    local url = best_art_url or ''
    if tn ~= '' and string.sub(url, 1, 4) == 'http' then
      local sc = nil
      if exp_bundle ~= '' and bid == exp_bundle then
        sc = 0.5   -- bundleId 与请求包名精确一致，最高优先级
      elseif exp_n_ok(expected) then
        sc = score_name(tn, norm_name(expected), base_name(expected))
      end
      if sc then
        if not best_score or sc < best_score then
          best_score = sc; best_name = tn; best_url = url
        end
      end
    end
    prev_b = a
    pos = b + 1
  end
  if best_name then
    print(best_name .. '\t' .. best_url)
    os.exit(0)
  end
  os.exit(1)
end

local function imgcheck(path, minbytes)
  local f = io.open(path, 'rb')
  if not f then os.exit(1) end
  local h = f:read(24)
  f:seek('end', 0)
  local sz = f:seek('end', 0)
  f:close()
  if not h or string.len(h) < 4 then os.exit(1) end
  if sz and minbytes and sz < tonumber(minbytes) then os.exit(1) end
  local png = string.char(137, 80, 78, 71, 13, 10, 26, 10)
  local b3 = string.sub(h, 1, 3)
  local b4 = string.sub(h, 1, 4)
  local b6 = string.sub(h, 1, 6)
  if string.sub(h, 1, 8) == png then
    if string.len(h) >= 24 then
      local bw = { string.byte(h, 17, 20) }
      local bh = { string.byte(h, 21, 24) }
      local w = ((bw[1] * 256 + bw[2]) * 256 + bw[3]) * 256 + bw[4]
      local hh = ((bh[1] * 256 + bh[2]) * 256 + bh[3]) * 256 + bh[4]
      if w < 16 or hh < 16 then os.exit(1) end
    end
    print('png'); os.exit(0)
  end
  if b3 == string.char(255, 216, 255) then print('jpg'); os.exit(0) end
  if b6 == 'GIF87a' or b6 == 'GIF89a' then print('gif'); os.exit(0) end
  if b4 == 'RIFF' and string.sub(h, 9, 12) == 'WEBP' then print('webp'); os.exit(0) end
  if string.sub(h, 1, 4) == string.char(0, 0, 1, 0) then
    -- ICO 常为多分辨率容器，首项可能是 16x16，浏览器会自动挑 ≥32 的那层，不在这里按首项大小拒绝
    print('ico'); os.exit(0)
  end
  os.exit(1)
end

if cmd == 'parse-yyb' then
  parse_yyb(arg[2], arg[3])
elseif cmd == 'parse-play' then
  parse_play(arg[2], arg[3])
elseif cmd == 'mapcat' then
  print(mapcat(arg[2] or '', arg[3] or '', arg[4] or '', arg[5] or '', arg[6] or ''))
elseif cmd == 'mapcat-batch' then
  -- 每行输入：is_game \t cate \t tags \t name \t pkg（pkg 第 5 列可选）
  for line in io.lines() do
    local f = {}
    local pos = 1
    for i = 1, 5 do
      local j = string.find(line, '\t', pos, true)
      if j then f[i] = string.sub(line, pos, j - 1); pos = j + 1
      else f[i] = string.sub(line, pos); pos = string.len(line) + 1 end
    end
    local c = mapcat(f[1] or '', f[2] or '', f[3] or '', f[4] or '', f[5] or '')
    if c == '' then c = '工具' end
    print(c)
  end
elseif cmd == 'mapplay' then
  print(mapplay(arg[2] or '', arg[3] or '', arg[4] or '', arg[5] or ''))
elseif cmd == 'mapplay-batch' then
  -- 每行输入：code \t label \t name \t pkg（code 为 Play 分类代码如 TOOLS / GAME_ACTION，搜索页为空）
  for line in io.lines() do
    local f = {}
    local pos = 1
    for i = 1, 4 do
      local j = string.find(line, '\t', pos, true)
      if j then f[i] = string.sub(line, pos, j - 1); pos = j + 1
      else f[i] = string.sub(line, pos); pos = string.len(line) + 1 end
    end
    local c = mapplay(f[1] or '', f[2] or '', f[4] or '', f[3] or '')
    if c == '' then c = '工具' end
    print(c)
  end
elseif cmd == 'parse-itunes' then
  parse_itunes(arg[2], arg[3], arg[4] or '')
elseif cmd == 'itunes-lookup-url' then
  -- 单条 lookup 响应里只有一个结果，取 artworkUrl512 / artworkUrl100 即可
  local s = readfile(arg[2])
  if not s then os.exit(1) end
  local r = s:find('"results"', 1, true)
  local seg = r and s:sub(r) or s
  local u = jfield(seg, 'artworkUrl512')
  if u == '' then u = jfield(seg, 'artworkUrl100') end
  if u == '' then os.exit(1) end
  print(u)
  os.exit(0)
elseif cmd == 'imgcheck' then
  imgcheck(arg[2], tonumber(arg[3]) or 0)
else
  io.stderr:write('usage: libmeta.lua parse-yyb|parse-play|mapcat|mapplay|parse-itunes|imgcheck ...\n')
  os.exit(2)
end
