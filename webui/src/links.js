// 容器入口链接：自动端口 + 手工配置（服务端 links.tsv）
const HOST = location.hostname
const API = 'http://' + HOST + ':9002/cgi-bin/links'
const token = () => localStorage.getItem('sd_token') || ''

export async function fetchLinks() {
  try {
    const r = await fetch(API + '?action=get&t=' + Date.now(), { headers: { Authorization: token() }, cache: 'no-store' })
    const d = await r.json()
    return (d && d.links) || {}
  } catch (e) { return {} }
}

export async function saveLink(key, url) {
  const b = btoa(unescape(encodeURIComponent(url)))
  await fetch(API + '?action=set&key=' + encodeURIComponent(key) + '&url_b64=' + encodeURIComponent(b),
    { headers: { Authorization: token() }, cache: 'no-store' })
}

export async function deleteLink(key) {
  await fetch(API + '?action=del&key=' + encodeURIComponent(key),
    { headers: { Authorization: token() }, cache: 'no-store' })
}

// 已发布端口 → 链接
export function portLinks(c) {
  const seen = new Set()
  const out = []
  for (const p of (c && c.Ports) || []) {
    if (!p.PublicPort || (p.Type && p.Type !== 'tcp')) continue
    if (seen.has(p.PublicPort)) continue
    seen.add(p.PublicPort)
    out.push({ url: 'http://' + HOST + ':' + p.PublicPort + '/', label: ':' + p.PublicPort })
  }
  return out
}

export function customLink(map, key) {
  const u = map && map[key]
  return u ? [{ url: u, label: '入口', custom: true }] : []
}

export function linksFor(c, map) {
  const n = (c.Names && c.Names[0] || '').replace(/^\//, '')
  const all = [...customLink(map, n), ...portLinks(c)]
  const seen = new Set()
  return all.filter(l => {
    const k = l.url.replace(/\/+$/, '')
    if (seen.has(k)) return false
    seen.add(k)
    return true
  })
}

export function hostUrl() { return 'http://' + HOST }
