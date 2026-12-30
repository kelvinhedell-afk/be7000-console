// 应用 / 域名识别公共模块（与后端 device/root/libmatch.lua 保持完全相同的打分规则）
// 目标：把「域名 / IP → 应用」的判定统一到一处，并让「正在访问」「应用访问分布」「设备正在访问」共用同一套特征码规则。
//
// 规则优先级与后端一致：score = prio * 1000000 + spec
//   exact  : spec = 100000 + 域名长度
//   suffix : spec = 域名长度（显式规则 prio 默认 100，TSV domains 列兜底 prio=10）
//   glob   : spec = 50000 + 非星号字符数
// 同分按 appId 字典序小者胜。被 drop 规则屏蔽的「应用+域名」组合永不归到该应用。

// 系统自动流量类域名（推送与在线保活、自动更新、时间同步、联网状态检测、证书校验、统计上报、公网 IP 查询等）：不是用户在"访问"，不进正在访问榜单
const BG = [
  'msftconnecttest.com', 'msftncsi.com', 'wns.windows.com',
  'ipw.cn', 'icanhazip.com', 'ipify.org', 'ident.me', 'ipinfo.io', 'ip.sb',
  'ipip.net', 'ifconfig.me', 'ip-api.com', 'myip.com', 'checkip.amazonaws.com',
  'whatismyip.akamai.com', 'ip.skk.moe',
  'pool.ntp.org', 'ntp.org', 'time.nist.gov', 'time.windows.com',
  'time.apple.com', 'time.android.com', 'time1.google.com', 'time.google.com', 'time.cloudflare.com',
  'ntp.tencent.com', 'tpns.tencent.com', 'mirrors.cloud.tencent.com',
  'miwifi.com', 'ota.miui.com', 'update.miui.com', 'mistat.xiaomi.com', 'tracking.miui.com', 'sentry.d.xiaomi.net',
  'data.mistat.xiaomi.com',
  'fnnas.com',
  'push.apple.com', 'gateway.push.apple.com', 'courier.push.apple.com',
  'mtalk.google.com', 'fcm.googleapis.com', 'app-measurement.com',
  'crashlytics.com', 'doubleclick.net', 'googlesyndication.com',
  'google-analytics.com', 'googletagmanager.com',
  'umeng.com', 'umengcloud.com', 'cnzz.com', 'beacon.qq.com', 'gdt.qq.com', 'jpush.cn', 'getui.com', 'igexin.com',
  'connectivitycheck.gstatic.com', 'connectivitycheck.android.com',
  'clients3.google.com', 'clients2.google.com', 'captive.apple.com',
  'ctldl.windowsupdate.com', 'windowsupdate.com',
  'v10.events.data.microsoft.com',
  'ocsp.apple.com', 'ocsp2.apple.com', 'ocsp.digicert.com', 'ocsp.godaddy.com', 'ocsp.sectigo.com',
  'crl3.digicert.com', 'crl.sectigo.com', 'crl.pki.goog',
  'stun.l.google.com', 'stun1.l.google.com', 'stun.qq.com', 'stun.miwifi.com', 'stun.l.google.com:19302',
  'zhenyunpan.com', 'init.itunes.apple.com', 'bag.itunes.apple.com', 'windows.com',
  'cip.cc', 'ip138.com', 'teg.tencent-cloud.net', 'beacon.qq.com', 'ipinfo.io', 'ip-api.com',
]
const BG_RE = /(^|\.)(analytics|telemetry|metrics|tracking|tracker)\.[a-z0-9-]+\./i
const IPV4_RE = /^\d{1,3}(\.\d{1,3}){3}$/

// 前端静态兜底 isBackground（仅在 visits 未给出 aid 时用；后端 visit_collect 已用 libmatch.is_bg 精确过滤并计入 bgBytes）
export function isBackground(host) {
  if (!host) return true
  const h = String(host).toLowerCase().replace(/\.$/, '')
  if (IPV4_RE.test(h) || h.indexOf(':') >= 0) return true
  for (const s of BG) {
    if (h === s || h.endsWith('.' + s)) return true
  }
  return BG_RE.test(h)
}

// 多段后缀，用于取"可注册域名"（近似 eTLD+1）
const MULTI = new Set(['com.cn', 'net.cn', 'org.cn', 'gov.cn', 'edu.cn', 'ac.cn',
  'com.hk', 'com.tw', 'com.mo', 'co.uk', 'co.jp', 'co.kr', 'com.au', 'com.sg',
  'com.br', 'co.nz', 'com.my', 'com.vn', 'co.in'])

export function etld(host) {
  const p = String(host || '').toLowerCase().replace(/\.$/, '').split('.')
  if (p.length <= 2) return p.join('.')
  const l2 = p.slice(-2).join('.')
  if (MULTI.has(l2) && p.length >= 3) return p.slice(-3).join('.')
  return l2
}

// 网站 favicon URL（走后端 /cgi-bin/fav 按 etld 抓取+缓存）：只给未归类域名或 site_ 网站卡做兜底，绝不给 App 卡乱配官网 favicon
export function favUrl(host) {
  const h = String(host || '').toLowerCase().replace(/\.$/, '')
  if (!h || h.indexOf('.') < 0 || h.indexOf(':') >= 0 || /[^a-z0-9.-]/.test(h)) return ''
  if (/^[0-9.]+$/.test(h)) return '' // 纯 IP 不抓 favicon
  const hname = (typeof location !== 'undefined' && location.hostname) ? location.hostname : '192.168.31.1'
  // 统一按主域（etld）请求：同站子域共用一张图标与一份缓存，cap=etld 让后端直接命中 / 落盘 etld 缓存
  return 'http://' + hname + ':9002/cgi-bin/fav?d=' + encodeURIComponent(etld(h))
}

function cleanDom(d) {
  return String(d || '').toLowerCase().trim().replace(/^\*\./, '').replace(/^\.\+/, '').replace(/\.$/, '')
}

function globToRe(pat) {
  // 与 libmatch.glob_to_lua 语义一致：* 匹配任意字符（含点号）
  const esc = pat.replace(/[.+?^${}()|[\]\\]/g, '\\$&').replace(/\*/g, '.*')
  return new RegExp('^' + esc + '$')
}

function ipv4ToInt(ip) {
  const p = String(ip || '').split('.')
  if (p.length !== 4) return null
  let n = 0
  for (let i = 0; i < 4; i++) {
    const v = Number(p[i])
    if (!Number.isInteger(v) || v < 0 || v > 255 || (p[i].length > 1 && p[i][0] === '0')) return null
    n = n * 256 + v
  }
  return n
}

export function buildAppIndex(apps) {
  const list = Array.isArray(apps) ? apps : []
  const map = new Map()            // 向后兼容：domain -> app（首个命中）
  const appById = new Map()        // id -> app
  const appByKey = new Map()       // 小写 id / pkg / user_<pkg> -> app
  const byExact = new Map()        // dom -> [{ app, prio, spec }]
  const bySuffix = new Map()       // suf -> [{ app, prio, spec }]
  const globs = []
  const cidrs = []

  const seenSuffix = new Set()     // "appId|dom" 防同一应用同一后缀重复入列
  const dropSet = new Set()        // "appId|dom"
  for (const a of list) {
    const arr = Array.isArray(a.rules) ? a.rules : []
    for (const r of arr) {
      if (!Array.isArray(r)) continue
      if (r[0] === 'drop') dropSet.add(a.id + '|' + cleanDom(r[1]))
    }
  }
  const isDropped = (appId, dom) => dropSet.has(appId + '|' + dom)

  for (const a of list) {
    if (!a || !a.id) continue
    if (!appById.has(a.id)) appById.set(a.id, a)
    for (const k of [a.id, a.pkg, a.pkg ? ('user_' + a.pkg) : '']) {
      if (k) {
        const lk = String(k).toLowerCase()
        if (!appByKey.has(lk)) appByKey.set(lk, a)
      }
    }
    for (const d0 of (a.domains || [])) {
      const d = cleanDom(d0)
      if (!d || isDropped(a.id, d)) continue
      if (!map.has(d)) map.set(d, a)
      const sk = a.id + '|' + d
      if (!seenSuffix.has(sk)) {
        seenSuffix.add(sk)
        if (!bySuffix.has(d)) bySuffix.set(d, [])
        bySuffix.get(d).push({ app: a, prio: 10, spec: d.length })
      }
    }
  }

  // 显式规则最后加（可覆盖 prio=10 的兜底项，同一 app+suffix 只留最高 prio）
  const exactRules = []
  const suffixRules = []
  for (const a of list) {
    if (!a || !a.id) continue
    for (const r of (Array.isArray(a.rules) ? a.rules : [])) {
      if (!Array.isArray(r)) continue
      const kind = r[0], val = String(r[1] || ''), prio = Number(r[2]) || 100
      if (kind === 'exact') {
        const d = cleanDom(val)
        if (d && !isDropped(a.id, d)) exactRules.push({ app: a, prio, spec: 100000 + d.length, d, explicit: true })
      } else if (kind === 'suffix') {
        const d = cleanDom(val)
        if (d && !isDropped(a.id, d)) suffixRules.push({ app: a, prio, spec: d.length, d })
      } else if (kind === 'glob') {
        const pat = val.toLowerCase()
        if (pat) globs.push({ app: a, prio, spec: 50000 + pat.replace(/\*/g, '').length, re: globToRe(pat) })
      } else if (kind === 'cidr') {
        const m = val.match(/^([0-9.]+)\/(\d+)$/)
        if (m) {
          const bits = Number(m[2])
          const n = ipv4ToInt(m[1])
          if (n !== null && bits >= 1 && bits <= 32) {
            const div = Math.pow(2, 32 - bits)
            cidrs.push({ app: a, prio, bits, div, net: Math.floor(n / div) })
          }
        }
      }
    }
  }
  // 用显式 suffix 规则替换掉同 app+suffix 的 prio=10 兜底
  for (const r of suffixRules) {
    const sk = r.app.id + '|' + r.d
    const arr = bySuffix.get(r.d) || []
    const idx = arr.findIndex(x => x.app.id === r.app.id)
    if (idx >= 0) { if (r.prio >= arr[idx].prio) arr[idx] = r }
    else arr.push(r)
    bySuffix.set(r.d, arr)
  }
  for (const r of exactRules) {
    if (!byExact.has(r.d)) byExact.set(r.d, [])
    byExact.get(r.d).push(r)
  }
  const sortRule = (x, y) => (y.prio - x.prio) || (y.spec - x.spec) || (x.app.id < y.app.id ? -1 : (x.app.id > y.app.id ? 1 : 0))
  for (const arr of bySuffix.values()) arr.sort(sortRule)
  for (const arr of byExact.values()) arr.sort(sortRule)
  globs.sort(sortRule)
  cidrs.sort((a, b) => (b.prio - a.prio) || (b.bits - a.bits) || (a.app.id < b.app.id ? -1 : 1))

  return { map, apps: list, appById, appByKey, byExact, bySuffix, globs, cidrs }
}

export function appOfId(index, idOrPkg) {
  if (!index || !idOrPkg) return null
  const s = String(idOrPkg)
  return index.appById.get(s) || index.appByKey.get(s.toLowerCase()) || null
}

// 与后端 libmatch.match_host 完全一致的三段匹配：exact -> suffix -> glob，score = prio*1e6 + spec
export function appOfHost(index, host) {
  if (!index || !host) return null
  const h = String(host).toLowerCase().trim().replace(/\.$/, '')
  if (!h) return null
  let bestApp = null, bestScore = -1, bestId = ''
  const consider = (app, prio, spec) => {
    const score = prio * 1000000 + spec
    if (score > bestScore || (score === bestScore && (bestId === '' || app.id < bestId))) {
      bestApp = app; bestScore = score; bestId = app.id
    }
  }
  const ex = index.byExact.get(h)
  if (ex) for (const r of ex) consider(r.app, r.prio, r.spec)

  const parts = h.split('.')
  for (let i = 0; i < parts.length - 1; i++) {
    const suf = parts.slice(i).join('.')
    const arr = index.bySuffix.get(suf)
    if (arr) for (const r of arr) consider(r.app, r.prio, r.spec)
  }

  for (const g of index.globs) {
    if (g.prio * 1000000 + g.spec < bestScore) break
    if (g.re.test(h)) consider(g.app, g.prio, g.spec)
  }
  if (bestApp) return bestApp
  // 兼容没有 bySuffix 的旧缓存
  if (index.map && index.map.size && !index.bySuffix) {
    for (let i = 0; i < parts.length - 1; i++) {
      const hit = index.map.get(parts.slice(i).join('.'))
      if (hit) return hit
    }
  }
  return null
}

export function appOfIp(index, ip) {
  if (!index || !index.cidrs || !ip) return null
  const n = ipv4ToInt(ip)
  if (n === null) return null
  for (const c of index.cidrs) {
    if (Math.floor(n / c.div) === c.net) return c.app
  }
  return null
}

// visits rows: [src, host, bytes, last, n, aid]；dns: [cip, host, count, last, aid]（第 5 位有 aid 时直接用后端权威判定）
export function appOfVisitRow(index, host, aid) {
  if (aid) {
    const a = appOfId(index, aid)
    if (a) return a
  }
  return appOfHost(index, host) || appOfIp(index, host)
}

export function fmtBytes(n) {
  n = Number(n) || 0
  if (n >= 1073741824) return (n / 1073741824).toFixed(2) + ' GB'
  if (n >= 1048576) return (n / 1048576).toFixed(1) + ' MB'
  if (n >= 1024) return (n / 1024).toFixed(0) + ' KB'
  return n + ' B'
}

// 应用库本地缓存：首屏即使 /apps 被队列挤掉，也能用上次的数据做识别
const APP_CACHE = 'sd_apps_cache'
export function loadAppCache() {
  try {
    const o = JSON.parse(localStorage.getItem(APP_CACHE) || 'null')
    if (o && Array.isArray(o.list) && o.list.length) return o.list
  } catch (e) { }
  return []
}
export function loadAppCacheTs() {
  try {
    const o = JSON.parse(localStorage.getItem(APP_CACHE) || 'null')
    if (o && Array.isArray(o.list) && o.list.length) return Number(o.ts) || 0
  } catch (e) { }
  return 0
}
export function saveAppCache(list) {
  try { if (Array.isArray(list) && list.length) localStorage.setItem(APP_CACHE, JSON.stringify({ ts: Date.now(), list })) } catch (e) { }
}
