// CGI 访问层：跨源请求一律走「简单请求」（不带自定义头），令牌放 query 参数 k=
//
// 背景（2026-12 排查结论）：面板页面在 :9001，CGI 在 :9002，属于跨源。
// 以前每个请求都带 Authorization 头 + cache:'no-store'，两者都会触发 CORS 预检（OPTIONS）。
// uhttpd 的 CGI 模式对 OPTIONS 响应后仍保留 keep-alive 连接，但该连接上的后续请求收不到响应，
// Chrome 把这条连接留在连接池里继续派发 → 整个 origin 的请求队列被毒化，
// 表现为「首屏若干请求正常，随后全部 6-12 秒超时，应用名/图标缺失，数据显示不正确」。
// 现在：令牌走 ?k=，且不发任何非安全列表头（不用 Authorization、不用 cache:'no-store'），
// 请求变成 simple request，不产生 OPTIONS；缓存用 ?t= 时间戳击穿。

const HOST = location.hostname
export const CGI_BASE = 'http://' + HOST + ':9002/cgi-bin'
export const cgiToken = () => localStorage.getItem('sd_token') || ''

export function cgiUrl(path, extra) {
  let p = String(path || '')
  if (!p.startsWith('/')) p = '/' + p
  const parts = ['k=' + encodeURIComponent(cgiToken()), 't=' + Date.now()]
  if (extra) parts.push(String(extra))
  return CGI_BASE + p + (p.includes('?') ? '&' : '?') + parts.join('&')
}

// 只保留 CORS 安全列表头（Content-Type 的三种表单值、Accept 等），其余一律剔除
const SAFE = new Set(['accept', 'accept-language', 'content-language', 'content-type'])

export function cgiFetch(path, opts) {
  const o = Object.assign({}, opts || {})
  const h = Object.assign({}, o.headers || {})
  const out = {}
  for (const k of Object.keys(h)) {
    const lk = k.toLowerCase()
    if (!SAFE.has(lk)) continue
    if (lk === 'content-type' && !/^application\/(x-www-form-urlencoded|form-data|text-plain)/i.test(h[k])) continue
    out[k] = h[k]
  }
  o.headers = out
  delete o.cache      // cache:'no-store' 会加 Cache-Control/Pragma 请求头 → 触发预检
  return fetch(cgiUrl(path), o)
}

export async function cgiJson(path, opts) {
  const r = await cgiFetch(path, opts)
  if (!r.ok) throw new Error('HTTP ' + r.status)
  return r.json()
}
// 给任意 CGI URL 追加令牌与时间戳（用于已经在自己拼 query 的调用点）
export function withToken(url) {
  const sep = String(url).includes('?') ? '&' : '?'
  return url + sep + 'k=' + encodeURIComponent(cgiToken()) + '&t=' + Date.now()
}
