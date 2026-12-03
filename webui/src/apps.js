// 应用 / 域名识别公共模块
// 目标：把「域名 → 应用」的判定统一到一处，避免各页面各写一套错误逻辑。
// 旧实现是「apps 数组顺序首个命中」，共用域名（gtimg.cn、qq.com…）必然错配；
// 这里改为最长后缀优先，并内置后台/探测流量过滤。

// 后台心跳、探测、更新、推送类域名：不是用户在"访问"，不进正在访问榜单
const BG = [
  'windows.com', 'msftconnecttest.com', 'msftncsi.com', 'wns.windows.com',
  'ipw.cn', 'icanhazip.com', 'ipify.org', 'ident.me', 'ipinfo.io', 'ip.sb',
  'ipip.net', 'ifconfig.me', 'ip-api.com', 'myip.com', 'checkip.amazonaws.com',
  'whatismyip.akamai.com', 'ip.skk.moe',
  'pool.ntp.org', 'ntp.org', 'time.nist.gov', 'time.windows.com',
  'time.apple.com', 'time.android.com', 'time1.google.com', 'time.cloudflare.com',
  'miwifi.com', 'mi.com', 'mistat.xiaomi.com', 'tracking.miui.com',
  'data.mistat.xiaomi.com', 'sec.xiaomi.com', 'wup.xiaomi.net',
  'fnnas.com', 'zhenyunpan.com', 'bandaoapi.com', 'dpdns.org',
  'argotunnel.com', 'trycloudflare.com',
  'npmjs.org', 'yarnpkg.com', 'pypi.org', 'nodejs.org', 'goproxy.io', 'crates.io',
  'push.apple.com', 'gateway.push.apple.com', 'courier.push.apple.com',
  'mtalk.google.com', 'fcm.googleapis.com', 'firebaseinstallations.googleapis.com',
  'play.googleapis.com', 'android.clients.google.com', 'app-measurement.com',
  'crashlytics.com', 'doubleclick.net', 'googlesyndication.com',
  'google-analytics.com', 'googletagmanager.com', 'adservice.google.com',
  'umeng.com', 'cnzz.com', 'beacon.qq.com', 'gdt.qq.com',
  'adash.m.taobao.com', 'alive.github.com', 'connectivitycheck.gstatic.com',
  'clients3.google.com', 'captive.apple.com', 'www.msftconnecttest.com',
  'ctldl.windowsupdate.com', 'settings-win.data.microsoft.com',
  'v10.events.data.microsoft.com', 'edge.microsoft.com', 'config.edge.skype.com',
  'optimizationguide-pa.googleapis.com', 'content-autofill.googleapis.com',
  'clients2.google.com', 'update.googleapis.com', 'safebrowsing.googleapis.com',
  'accounts.google.com', 'oauthaccountmanager.googleapis.com',
  'encrypted-tbn0.gstatic.com', 'scone-pa.clients6.google.com',
]
const BG_RE = /(^|\.)(analytics|telemetry|metrics|tracking|tracker|stats|beacon|log|logs)\.[a-z0-9-]+\./i
const IPV4_RE = /^\d{1,3}(\.\d{1,3}){3}$/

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

// 索引：域名 -> 应用。同一域名被多个应用共用时保留 apps 顺序里的第一个（有 domains 更具体的优先）
export function buildAppIndex(apps) {
  const map = new Map()
  const list = Array.isArray(apps) ? apps : []
  for (const a of list) {
    for (const d of (a.domains || [])) {
      const k = String(d).toLowerCase().replace(/^\.+/, '').replace(/\.$/, '')
      if (!k) continue
      if (!map.has(k)) map.set(k, a)
    }
  }
  return { map, apps: list }
}

// 最长后缀优先匹配：a.b.c.d 依次尝试 a.b.c.d / b.c.d / c.d / d
export function appOfHost(index, host) {
  if (!index || !index.map || !host) return null
  const h = String(host).toLowerCase().replace(/\.$/, '')
  const parts = h.split('.')
  for (let i = 0; i < parts.length - 1; i++) {
    const hit = index.map.get(parts.slice(i).join('.'))
    if (hit) return hit
  }
  return null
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
export function saveAppCache(list) {
  try { if (Array.isArray(list) && list.length) localStorage.setItem(APP_CACHE, JSON.stringify({ ts: Date.now(), list })) } catch (e) { }
}
