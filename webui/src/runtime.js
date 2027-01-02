// 运行时基地址：默认「路由器直连」（页面在 http://路由器:9001，CGI/图标在 :9002），
// 也可以由飞牛 fnOS 应用通过 /config.js 注入 window.__BE_CONFIG__：
//   { base: '/app/be7000console', routerHost: '192.168.31.1' }
// 此时页面、API、CGI、图标全部走同一来源的网关路径（/app/be7000console/...），
// nginx 反向代理到路由器的 9001 / 9002。
const CFG = (typeof window !== 'undefined' && window.__BE_CONFIG__) || {}
const RAW_BASE = String(CFG.base || '').trim()
export const APP_BASE = RAW_BASE ? ('/' + RAW_BASE.replace(/^\/+|\/+$/g, '')) : ''
export const IS_GATEWAY = APP_BASE.length > 0
const CFG_HOST = String(CFG.routerHost || '').replace(/^https?:\/\//i, '').replace(/\/.*$/, '')

export function routerHost() {
  if (CFG_HOST) return CFG_HOST
  return (typeof location !== 'undefined' && location.hostname) ? location.hostname : '192.168.31.1'
}

// 路由器自身的访问源（旧版界面、容器端口链接、Clash 控制器的 hostname 参数）
export function routerOrigin() { return 'http://' + routerHost() + ':9001' }
export function routerPortUrl(port) { return 'http://' + routerHost() + ':' + port + '/' }

// API（SimpleDocker /api）
export const API_BASE = APP_BASE + '/api'

// CGI 源：网关模式下是同源的 /app/be7000console（nginx 去掉前缀转发到 :9002）
export function cgiOrigin() { return IS_GATEWAY ? APP_BASE : 'http://' + routerHost() + ':9002' }
export function cgiBase() { return cgiOrigin() + '/cgi-bin' }

// CGI 静态资源（/icons/、/icons-lib/、/devicons/、/zash/ 等）
export function assetBase() { return IS_GATEWAY ? APP_BASE : 'http://' + routerHost() + ':9002' }
export function assetUrl(path) {
  const p = String(path || '')
  return assetBase() + (p.charAt(0) === '/' ? p : '/' + p)
}

// ShellClash 面板页（Zashboard）：网关下走同源前缀，直连时走 :9002
export function zashPageUrl() {
  return (IS_GATEWAY ? APP_BASE + '/zash/index.html' : 'http://' + routerHost() + ':9002/zash/index.html')
}
