import { reactive } from 'vue'
import { API_BASE } from './runtime'

const BASE = API_BASE
export const state = reactive({ token: localStorage.getItem('sd_token') || '', lastOk: 0, lastErr: '' })

export function setToken(t) {
  state.token = t || ''
  if (t) localStorage.setItem('sd_token', t)
  else localStorage.removeItem('sd_token')
}

async function request(path, opts = {}) {
  const { timeoutMs = 30000, ...fetchOpts } = opts
  const headers = { ...(opts.headers || {}) }
  if (state.token) headers['Authorization'] = state.token
  if (opts.body) headers['Content-Type'] = 'application/json'
  const controller = new AbortController()
  let timedOut = false
  const timer = timeoutMs > 0 ? setTimeout(() => { timedOut = true; controller.abort() }, timeoutMs) : null
  let res, text
  try {
    res = await fetch(BASE + path, { ...fetchOpts, headers, signal: controller.signal })
    text = await res.text()
  } catch (e) {
    if (timedOut) throw new Error('请求超时')
    throw e
  } finally {
    if (timer) clearTimeout(timer)
  }
  let data = null
  try { data = text ? JSON.parse(text) : null } catch (e) { data = text }
  if (res.status === 403 || res.status === 401) {
    localStorage.removeItem('sd_token')
    state.token = ''
    if (!sessionStorage.getItem('sd_reauth')) {
      sessionStorage.setItem('sd_reauth', '1')
      location.reload()
    }
    throw new Error('登录已过期，请重新登录')
  }
  if (res.ok) { sessionStorage.removeItem('sd_reauth'); state.lastOk = Date.now(); state.lastErr = '' }
  if (!res.ok) {
    const msg = (data && (data.Msg || data.message)) || ('HTTP ' + res.status)
    throw new Error(msg)
  }
  return data
}

export const api = {
  login: (username, password) => request('/system/login', { method: 'POST', body: JSON.stringify({ username, password }) }),
  logout: () => request('/system/logout', { method: 'POST' }).catch(() => null),
  systemInfo: () => {
    if (!systemInfoInFlight) {
      systemInfoInFlight = request('/system/info', { timeoutMs: 12000 })
        .finally(() => { systemInfoInFlight = null })
    }
    return systemInfoInFlight
  },
  containers: () => request('/container'),
  container: (id) => request('/container/' + id),
  containerTop: (id) => request('/container/' + id + '/top'),
  // 原版接口：GET /api/container/<id>/<start|stop|restart|pause|unpause>，删除走 /delete?force=
  operate: (id, op) => request('/container/' + id + '/' + op),
  removeContainer: (id, force) => request('/container/' + id + '/delete?force=' + (force ? 'true' : 'false')),
  images: () => request('/image'),
  // 原版接口：GET /api/image/<id>/remove/false|true，清理悬空镜像是 DELETE /api/image/prune
  removeImage: (id, force) => request('/image/' + id + '/remove/' + (force ? 'true' : 'false')),
  pruneImages: () => request('/image/prune', { method: 'DELETE' }),
  volumes: () => request('/volume'),
  // 原版接口：GET /api/volume/<name>/delete/false|true
  removeVolume: (name, force) => request('/volume/' + name + '/delete/' + (force ? 'true' : 'false')),
  networks: () => request('/network')
}

let systemInfoInFlight = null
