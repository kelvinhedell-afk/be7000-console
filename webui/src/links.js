// 容器入口链接：自动端口 + 手工配置（服务端 links.tsv）
import { CGI_BASE, withToken } from './cgi'
import { routerHost, routerPortUrl } from './runtime'

const API = CGI_BASE + '/links'

async function requestLinkApi(url) {
  const response = await fetch(withToken(url))
  const text = await response.text()
  let data
  try { data = text ? JSON.parse(text) : null } catch { throw new Error('链接接口返回了无效数据') }
  if (!response.ok) throw new Error('HTTP ' + response.status)
  if (data && data.ok === false) throw new Error(data.msg || '链接操作失败')
  return data
}

export async function fetchLinks() {
  try {
    const d = await requestLinkApi(API + '?action=get')
    return (d && d.links) || {}
  } catch (e) { return {} }
}

export async function saveLink(key, url) {
  const b = btoa(unescape(encodeURIComponent(url)))
  await requestLinkApi(API + '?action=set&key=' + encodeURIComponent(key) + '&url_b64=' + encodeURIComponent(b))
}

export async function deleteLink(key) {
  await requestLinkApi(API + '?action=del&key=' + encodeURIComponent(key))
}

// 已发布端口 → 链接
export function portLinks(c) {
  const seen = new Set()
  const out = []
  for (const p of (c && c.Ports) || []) {
    if (!p.PublicPort || (p.Type && p.Type !== 'tcp')) continue
    if (seen.has(p.PublicPort)) continue
    seen.add(p.PublicPort)
    out.push({ url: routerPortUrl(p.PublicPort), label: ':' + p.PublicPort })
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

export function hostUrl() { return 'http://' + routerHost() }
