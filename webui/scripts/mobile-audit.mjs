#!/usr/bin/env node
/**
 * BE7000 Console - mobile compatibility audit via Chrome DevTools Protocol.
 *
 * Zero dependencies: needs Node >= 22 for global WebSocket + fetch.
 *
 *   node scripts/mobile-audit.mjs --help
 *   node scripts/mobile-audit.mjs --url http://127.0.0.1:4173
 *   node scripts/mobile-audit.mjs --devices iphone-se,pixel-7 --pages overview,containers
 *
 * Exit codes: 0 pass | 1 layout checks failed | 2 tooling error
 */

import { spawn } from 'node:child_process'
import { mkdtemp, mkdir, writeFile, rm } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { existsSync } from 'node:fs'

/* ------------------------------------------------------------------ devices */
// width/height are CSS px of the layout viewport; dpr is devicePixelRatio.
// mobile:true below enables the mobile viewport model (layout + visual viewport).
export const DEVICES = {
  'iphone-se':   { width: 375, height: 667, dpr: 2,     ua: 'Mozilla/5.0 (iPhone; CPU iPhone OS 15_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/15.7 Mobile/15E148 Safari/604.1' },
  'iphone-15':   { width: 390, height: 844, dpr: 3,     ua: 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1' },
  'pixel-7':     { width: 412, height: 915, dpr: 2.625, ua: 'Mozilla/5.0 (Linux; Android 14; Pixel 7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36' },
  'android-360': { width: 360, height: 800, dpr: 3,     ua: 'Mozilla/5.0 (Linux; Android 13; SM-A536B) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36' },
  'ipad-mini':   { width: 744, height: 1133, dpr: 2,    ua: 'Mozilla/5.0 (iPad; CPU OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1' },
  // baseline: the desktop target the layout was designed for, to prove a
  // mobile-only failure is really mobile-only
  'desktop':     { width: 1280, height: 800, dpr: 1,    ua: 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36' }
}

/* ------------------------------------------------------- deterministic mocks */
// Mocking /api at the CDP layer keeps baselines stable and needs no live router.
const MOCK = {
  '/api/system/info': { HostName: 'BE7000', OS: 'OpenWrt', Arch: 'aarch64', Core: 4 },
  '/api/container': [
    { Id: 'c1' + '0'.repeat(62), Names: ['/adguardhome'], Image: 'adguard/adguardhome:latest', State: 'running', Status: 'Up 3 days', Ports: [{ PublicPort: 3000, PrivatePort: 3000 }] },
    { Id: 'c2' + '0'.repeat(62), Names: ['/openclash'], Image: 'vernesong/openclash:latest', State: 'running', Status: 'Up 3 days', Ports: [{ PublicPort: 9090, PrivatePort: 9090 }] },
    { Id: 'c3' + '0'.repeat(62), Names: ['/qinglong'], Image: 'whyour/qinglong:latest', State: 'exited', Status: 'Exited (0) 2 days ago', Ports: [] }
  ],
  '/api/image': [
    { Id: 'sha256:' + 'a'.repeat(64), RepoTags: ['adguard/adguardhome:latest'], Size: 45123456, Created: 1710000000 },
    { Id: 'sha256:' + 'b'.repeat(64), RepoTags: ['vernesong/openclash:latest'], Size: 187654321, Created: 1710500000 }
  ],
  '/api/volume': { Volumes: [{ Name: 'openclash-data', Driver: 'local', Scope: 'local' }, { Name: 'qinglong-data', Driver: 'local', Scope: 'local' }] },
  '/api/network': { Data: [{ Id: 'n1' + '0'.repeat(62), Name: 'bridge', Driver: 'bridge', Scope: 'local' }, { Id: 'n2' + '0'.repeat(62), Name: 'host', Driver: 'host', Scope: 'local' }] }
}

// Overview.vue does NOT use /api: it fetches http://<hostname>:9002/cgi-bin/<name>,
// so that origin needs its own mock table or the page renders its loading state.
const CGI_MOCK = {
  sysinfo: { host: 'BE7000', model: 'Redmi AX6000', fw: 'ImmortalWrt 23.05', kernel: '5.15.150', uptime: '12d 4h', wan: 'pppoe-wan', lan: '192.168.31.1', gw: '192.168.31.1', dns: '223.5.5.5', ports: ['up', 'up', 'up', 'down'], disk: { total: 33554432 } },
  wan: { up: true, uptime: '12d 4h', proto: 'pppoe', ip: '113.88.12.34' },
  conn: { total: 1482 },
  metrics: 'cpu 3 0 97\nmem 220 810\n',
  'clients?action=clients': [ { mac: 'aa:bb:cc:dd:ee:ff', ip: '192.168.31.42', hostname: 'iPhone', rx: 1048576, tx: 524288 }, { mac: 'aa:bb:cc:dd:ee:00', ip: '192.168.31.51', hostname: 'Pixel', rx: 2097152, tx: 1048576 } ],
  'activity?limit=200': { data: [ { time: 1710000000, host: 'iPhone', app: 'youtube', bytes: 52428800 }, { time: 1710003600, host: 'Pixel', app: 'bilibili', bytes: 20971520 } ] },
  apps: [ { name: 'YouTube', bytes: 52428800 }, { name: '哔哩哔哩', bytes: 20971520 } ],
  remark: { remarks: {} },
  devnames: { devices: {} }
}

// Nav is state-based (no router), so pages are reached by clicking the label.
const PAGES = {
  overview: '概览', containers: '容器', images: '镜像', volumes: '存储卷', networks: '网络',
  behavior: '行为管理', compose: 'Docker Compose', mirror: 'GitHub 加速',
  terminal: '终端', clash: 'ShellClash', tools: '工具', settings: '设置'
}

/* -------------------------------------------------------------- cdp client */
class CDP {
  constructor(ws) {
    this.ws = ws
    this.id = 0
    this.pending = new Map()
    this.listeners = new Map()
    ws.addEventListener('message', (ev) => {
      const msg = JSON.parse(ev.data)
      if (msg.id && this.pending.has(msg.id)) {
        const p = this.pending.get(msg.id)
        this.pending.delete(msg.id)
        if (msg.error) p.reject(new Error(msg.error.message))
        else p.resolve(msg.result)
        return
      }
      if (msg.method) {
        const fns = this.listeners.get(msg.method) || []
        for (const fn of fns) fn(msg.params)
      }
    })
  }
  static connect(url) {
    return new Promise((resolve, reject) => {
      const ws = new WebSocket(url)
      ws.addEventListener('open', () => resolve(new CDP(ws)))
      ws.addEventListener('error', () => reject(new Error('CDP WebSocket failed: ' + url)))
    })
  }
  on(method, fn) {
    if (!this.listeners.has(method)) this.listeners.set(method, [])
    this.listeners.get(method).push(fn)
    return () => {
      const arr = this.listeners.get(method) || []
      const i = arr.indexOf(fn)
      if (i >= 0) arr.splice(i, 1)
    }
  }
  once(method) {
    return new Promise((resolve) => {
      const off = this.on(method, (p) => { off(); resolve(p) })
    })
  }
  send(method, params, sessionId) {
    const id = ++this.id
    const payload = { id, method, params: params || {} }
    if (sessionId) payload.sessionId = sessionId
    this.ws.send(JSON.stringify(payload))
    return new Promise((resolve, reject) => {
      this.pending.set(id, { resolve, reject })
      setTimeout(() => {
        if (this.pending.has(id)) { this.pending.delete(id); reject(new Error('CDP timeout: ' + method)) }
      }, 30000)
    })
  }
}

/* ------------------------------------------------------------ chrome runner */
const CHROME_CANDIDATES = [
  'C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe',
  'C:\\Program Files (x86)\\Google\\Chrome\\Application\\chrome.exe',
  join(process.env.LOCALAPPDATA || '', 'Google\\Chrome\\Application\\chrome.exe'),
  'C:\\Program Files\\Microsoft\\Edge\\Application\\msedge.exe',
  '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
  '/usr/bin/google-chrome'
]

function findChrome() {
  if (process.env.CHROME_PATH && existsSync(process.env.CHROME_PATH)) return process.env.CHROME_PATH
  for (const p of CHROME_CANDIDATES) if (p && existsSync(p)) return p
  throw new Error('Chrome/Edge not found. Install Chrome or set CHROME_PATH.\n  set CHROME_PATH=C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe')
}

const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

async function launchChrome(port) {
  const bin = findChrome()
  const userDataDir = await mkdtemp(join(tmpdir(), 'be7000-audit-'))
  const args = [
    '--headless=new',
    '--remote-debugging-port=' + port,
    '--user-data-dir=' + userDataDir,
    '--no-first-run', '--no-default-browser-check',
    '--disable-gpu', '--hide-scrollbars', '--mute-audio',
    '--disable-background-timer-throttling',
    '--disable-renderer-backgrounding',
    'about:blank'
  ]
  const proc = spawn(bin, args, { stdio: 'ignore' })
  for (let i = 0; i < 120; i++) {
    try {
      const res = await fetch('http://127.0.0.1:' + port + '/json/version')
      if (res.ok) {
        const v = await res.json()
        return { proc, userDataDir, wsUrl: v.webSocketDebuggerUrl, version: v.Browser }
      }
    } catch (e) { /* not up yet */ }
    await sleep(100)
  }
  proc.kill()
  throw new Error('Chrome did not expose a debugging port within 12s (port ' + port + '). Try --port 9444.')
}

/* ------------------------------------------------------- in-page diagnostics */
// Declared as a real function and serialised with toString(), so its body can
// contain regexes and backslashes without any string escaping.
function collectDiagnostics() {
  const vw = window.innerWidth
  const de = document.documentElement
  const describe = (el) => {
    if (!el || el.nodeType !== 1) return '?'
    let s = el.tagName.toLowerCase()
    if (el.id) s += '#' + el.id
    const cls = String(el.className || '').split(/\s+/).filter(Boolean).slice(0, 4).join('.')
    if (cls) s += '.' + cls
    return s
  }
  const pathOf = (el) => {
    const out = []
    let n = el
    while (n && n.nodeType === 1 && out.length < 4) { out.unshift(describe(n)); n = n.parentElement }
    return out.join(' > ')
  }
  const rectOf = (el) => el.getBoundingClientRect()

  const docOverflow = Math.max(de.scrollWidth, document.body ? document.body.scrollWidth : 0) - vw

  const overflowing = []
  for (const el of document.querySelectorAll('body *')) {
    const r = rectOf(el)
    if (r.width === 0 && r.height === 0) continue
    if (el.closest('svg')) continue
    if (r.right > vw + 1 || r.left < -1) {
      overflowing.push({ sel: pathOf(el), right: Math.round(r.right), width: Math.round(r.width) })
    }
  }

  const clipped = []
  for (const el of document.querySelectorAll('body *')) {
    const cs = getComputedStyle(el)
    if (cs.overflowX === 'hidden' && el.scrollWidth > el.clientWidth + 1) {
      clipped.push({ sel: pathOf(el), scrollWidth: el.scrollWidth, clientWidth: el.clientWidth })
    }
  }

  const zoomInputs = []
  for (const el of document.querySelectorAll('input, select, textarea')) {
    const fs = parseFloat(getComputedStyle(el).fontSize) || 0
    if (fs > 0 && fs < 16) {
      const r = rectOf(el)
      if (r.width === 0 && r.height === 0) continue
      zoomInputs.push({ sel: pathOf(el), fontSize: fs, type: el.type || el.tagName.toLowerCase() })
    }
  }

  const smallTargets = []
  for (const el of document.querySelectorAll('button, a, [role="button"], input[type="checkbox"], input[type="radio"]')) {
    const r = rectOf(el)
    if (r.width === 0 && r.height === 0) continue
    if (r.height < 44 || r.width < 44) {
      smallTargets.push({ sel: pathOf(el), w: Math.round(r.width), h: Math.round(r.height) })
    }
  }

  const vm = document.querySelector('meta[name="viewport"]')

  return {
    innerWidth: vw,
    innerHeight: window.innerHeight,
    dpr: window.devicePixelRatio,
    hasTouch: 'ontouchstart' in window || navigator.maxTouchPoints > 0,
    maxTouchPoints: navigator.maxTouchPoints || 0,
    viewportContent: vm ? vm.getAttribute('content') : null,
    docOverflow: Math.round(docOverflow),
    docScrollWidth: de.scrollWidth,
    overflowing: overflowing.slice(0, 12),
    overflowingCount: overflowing.length,
    clipped: clipped.slice(0, 8),
    clippedCount: clipped.length,
    zoomInputs: zoomInputs.slice(0, 8),
    zoomInputsCount: zoomInputs.length,
    smallTargets: smallTargets.slice(0, 10),
    smallTargetsCount: smallTargets.length
  }
}

/* ------------------------------------------------------------------- driver */
async function capture(opts, cdp, sessionId, deviceName, pageId) {
  const device = DEVICES[deviceName]
  if (!device) throw new Error('Unknown device: ' + deviceName)

  // device metrics: the part that actually makes this a phone
  await cdp.send('Emulation.setDeviceMetricsOverride', {
    width: device.width,
    height: device.height,
    deviceScaleFactor: device.dpr,
    mobile: true,
    screenWidth: device.width,
    screenHeight: device.height,
    screenOrientation: { type: 'portraitPrimary', angle: 0 }
  }, sessionId)

  // UA: drives CSS/JS UA sniffing and iOS-only branches
  const isIOS = device.ua.indexOf('iPhone') >= 0 || device.ua.indexOf('iPad') >= 0
  await cdp.send('Emulation.setUserAgentOverride', {
    userAgent: device.ua,
    platform: isIOS ? 'iPhone' : 'Linux armv8l',
    acceptLanguage: 'zh-CN,zh;q=0.9'
  }, sessionId)

  // touch: makes ontouchstart true and (hover:none) match
  await cdp.send('Emulation.setTouchEmulationEnabled', { enabled: true, maxTouchPoints: 5 }, sessionId)
  await cdp.send('Emulation.setEmitTouchEventsForMouse', { enabled: true, configuration: 'mobile' }, sessionId)

  const isLogin = pageId === 'login'
  const sep = opts.url.indexOf('?') >= 0 ? '&' : '?'
  const noSeedUrl = opts.url + sep + 'audit_noseed=1'

  if (isLogin) {
    // Load once with the token to obtain a page context, clear it, then reload
    // with seeding suppressed so the app renders its login form.
    let l = cdp.once('Page.loadEventFired')
    await cdp.send('Page.navigate', { url: opts.url }, sessionId)
    await l
    await sleep(250)
    await cdp.send('Runtime.evaluate', {
      expression: "localStorage.removeItem('sd_token')"
    }, sessionId)
    l = cdp.once('Page.loadEventFired')
    await cdp.send('Page.navigate', { url: noSeedUrl }, sessionId)
    await l
    await sleep(450)
  } else {
    const loaded = cdp.once('Page.loadEventFired')
    await cdp.send('Page.navigate', { url: opts.url }, sessionId)
    await loaded
    await sleep(450)
  }

  if (pageId && !isLogin) {
    const label = PAGES[pageId]
    if (!label) throw new Error('Unknown page: ' + pageId)
    const expr = '(() => {' +
      'const want = ' + JSON.stringify(label) + ';' +
      'const btns = Array.from(document.querySelectorAll("nav button, aside button"));' +
      'const b = btns.find(x => x.textContent.trim() === want);' +
      'if (!b) return "NOT_FOUND";' +
      'b.click(); return "OK";' +
      '})()'
    const r = await cdp.send('Runtime.evaluate', { expression: expr, returnByValue: true }, sessionId)
    if (r.result.value === 'NOT_FOUND') {
      throw new Error('nav button not found for page "' + label + '" (is the app logged in and mounted?)')
    }
    await sleep(400)
  }

  const diagRes = await cdp.send('Runtime.evaluate', {
    expression: '(' + collectDiagnostics.toString() + ')()',
    returnByValue: true
  }, sessionId)
  const diag = diagRes.result.value

  let shotPath = null
  if (opts.shots) {
    await mkdir(opts.outDir, { recursive: true })
    if (opts.fullPage) {
      const metrics = await cdp.send('Page.getLayoutMetrics', {}, sessionId)
      const cs = metrics.cssContentSize || metrics.contentSize
      await cdp.send('Emulation.setDeviceMetricsOverride', {
        width: device.width, height: Math.ceil(cs.height),
        deviceScaleFactor: device.dpr, mobile: true
      }, sessionId)
    }
    const shot = await cdp.send('Page.captureScreenshot', { format: 'png', fromSurface: true }, sessionId)
    shotPath = join(opts.outDir, deviceName + '__' + pageId + '.png')
    await writeFile(shotPath, Buffer.from(shot.data, 'base64'))
    if (opts.fullPage) {
      await cdp.send('Emulation.setDeviceMetricsOverride', {
        width: device.width, height: device.height,
        deviceScaleFactor: device.dpr, mobile: true
      }, sessionId)
    }
  }

  return { device: deviceName, page: pageId, diag, shotPath }
}

/* ------------------------------------------------------------------- checks */
function evaluateResult(result) {
  const diag = result.diag
  const fails = []
  const warns = []

  if (diag.docOverflow > 0) {
    fails.push('horizontal overflow ' + diag.docOverflow + 'px (scrollWidth ' + diag.docScrollWidth + ' > viewport ' + diag.innerWidth + ')')
  }
  if (diag.overflowingCount > 0) {
    fails.push(diag.overflowingCount + ' element(s) past the viewport: ' + diag.overflowing.slice(0, 3).map((o) => o.sel + ' right=' + o.right).join('; '))
  }
  if (diag.clippedCount > 0) {
    fails.push(diag.clippedCount + ' element(s) clip content with overflow:hidden: ' + diag.clipped.slice(0, 2).map((c) => c.sel + ' ' + c.scrollWidth + '>' + c.clientWidth).join('; '))
  }
  if (diag.zoomInputsCount > 0) {
    fails.push(diag.zoomInputsCount + ' input(s) under 16px font-size (iOS focus auto-zoom): ' + diag.zoomInputs.slice(0, 3).map((i) => i.sel + ' ' + i.fontSize + 'px').join('; '))
  }
  if (!diag.viewportContent) {
    fails.push('no meta viewport tag')
  } else if (!/width\s*=\s*device-width/.test(diag.viewportContent)) {
    fails.push('meta viewport lacks width=device-width: "' + diag.viewportContent + '"')
  }
  if (diag.smallTargetsCount > 0) {
    warns.push(diag.smallTargetsCount + ' tap target(s) under 44x44 CSS px: ' + diag.smallTargets.slice(0, 3).map((t) => t.sel + ' ' + t.w + 'x' + t.h).join('; '))
  }
  if (!diag.hasTouch) warns.push('touch not detected even though touch emulation was requested')

  return {
    device: result.device,
    page: result.page,
    viewport: diag.innerWidth + 'x' + diag.innerHeight,
    dpr: diag.dpr,
    hasTouch: diag.hasTouch,
    fails: fails,
    warns: warns,
    shot: result.shotPath
  }
}

/* ---------------------------------------------------------------------- cli */
function parseArgs(argv) {
  const opts = {
    url: 'http://127.0.0.1:4173',
    devices: ['iphone-se', 'iphone-15', 'pixel-7'],
    pages: ['overview', 'containers', 'images'],
    outDir: 'shots',
    fullPage: false,
    shots: true,
    json: false,
    port: 9333,
    help: false
  }
  let devicesSet = false
  let pagesSet = false
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i]
    const next = () => argv[++i]
    if (a === '-h' || a === '--help') opts.help = true
    else if (a === '--url') opts.url = next()
    else if (a === '--device') {
      if (!devicesSet) { opts.devices = []; devicesSet = true }
      opts.devices.push(next())
    }
    else if (a === '--devices') { opts.devices = next().split(',').map((s) => s.trim()).filter(Boolean); devicesSet = true }
    else if (a === '--page') {
      if (!pagesSet) { opts.pages = []; pagesSet = true }
      opts.pages.push(next())
    }
    else if (a === '--pages') { opts.pages = next().split(',').map((s) => s.trim()).filter(Boolean); pagesSet = true }
    else if (a === '--out') opts.outDir = next()
    else if (a === '--full') opts.fullPage = true
    else if (a === '--no-shots') opts.shots = false
    else if (a === '--json') opts.json = true
    else if (a === '--port') opts.port = Number(next())
    else {
      console.error('Unknown option: ' + a + '\nRun with --help.')
      process.exit(2)
    }
  }
  return opts
}

const HELP_LINES = [
  'BE7000 Console - mobile compatibility audit',
  '',
  'Renders the built app in headless Chrome with real mobile device metrics,',
  'reports layout and interaction problems, and saves PNGs for comparison.',
  '',
  'USAGE',
  '  node scripts/mobile-audit.mjs [options]',
  '',
  'OPTIONS',
  '  --url <url>       App URL (default http://127.0.0.1:4173, i.e. vite preview)',
  '  --devices <list>  Comma list. Default: iphone-se,iphone-15,pixel-7',
  '                    Choices: ' + Object.keys(DEVICES).join(' '),
  '  --pages <list>    Comma list of page ids. Default: overview,containers,images',
  '                    Choices: ' + Object.keys(PAGES).join(' '),
  '  --out <dir>       Screenshot directory (default ./shots)',
  '  --full            Full-page screenshots instead of viewport only',
  '  --no-shots        Measure only, write no PNGs',
  '  --json            Machine-readable JSON on stdout (for CI)',
  '  --port <n>        Remote debugging port (default 9333)',
  '  -h, --help        This help',
  '',
  'CHECKS (failures exit 1)',
  '  horizontal overflow, elements past the viewport, content clipped by',
  '  overflow:hidden, inputs under 16px font-size (iOS focus auto-zoom),',
  '  meta viewport correctness. Warnings: tap targets under 44px, touch state.',
  '',
  'EXAMPLES',
  '  node scripts/mobile-audit.mjs --url http://127.0.0.1:4173',
  '  node scripts/mobile-audit.mjs --devices iphone-se --pages overview,containers,settings --full',
  '  node scripts/mobile-audit.mjs --json --no-shots --devices android-360,iphone-se',
  '',
  'EXIT CODES',
  '  0 pass   1 layout checks failed   2 tooling error',
  ''
]

async function main() {
  const opts = parseArgs(process.argv.slice(2))
  if (opts.help) { process.stdout.write(HELP_LINES.join('\n')); return 0 }

  // fail fast, with the fix, if nothing is serving the app
  try {
    const res = await fetch(opts.url)
    if (!res.ok) throw new Error('HTTP ' + res.status)
  } catch (e) {
    console.error(
      'Cannot reach ' + opts.url + ' (' + e.message + ')\n' +
      'Serve the build first:\n' +
      '  npx vite preview --port 4173 --strictPort\n' +
      'or audit a live instance:  --url http://192.168.1.1:3000'
    )
    return 2
  }

  let chrome
  try {
    chrome = await launchChrome(opts.port)
  } catch (e) {
    console.error(e.message)
    return 2
  }

  const results = []
  let fatal = null
  try {
    const cdp = await CDP.connect(chrome.wsUrl)
    const target = await cdp.send('Target.createTarget', { url: 'about:blank' })
    const attached = await cdp.send('Target.attachToTarget', { targetId: target.targetId, flatten: true })
    const sessionId = attached.sessionId

    await cdp.send('Page.enable', {}, sessionId)
    await cdp.send('Runtime.enable', {}, sessionId)

    // Pre-seed the auth token so the login form does not mask the app layout.
    // Navigating with audit_noseed=1 suppresses it, which is how the login
    // page itself gets audited (its inputs are the iOS auto-zoom risk).
    await cdp.send('Page.addScriptToEvaluateOnNewDocument', {
      source: "try { if (!/[?&]audit_noseed=1/.test(location.search)) localStorage.setItem('sd_token','audit-token') } catch (e) {}"
    }, sessionId)

    // mock /api so every run renders identical data, no live router needed
    await cdp.send('Fetch.enable', {
      patterns: [
        { urlPattern: '*://*/api/*', requestStage: 'Request' },
        { urlPattern: '*://*/cgi-bin/*', requestStage: 'Request' }
      ]
    }, sessionId)
    cdp.on('Fetch.requestPaused', async (p) => {
      let body = null
      try {
        const u = new URL(p.request.url)
        if (u.pathname.indexOf('/cgi-bin/') >= 0) {
          // match on basename + query (keys carry their own "?action=..." suffix)
          const seg = u.pathname.split('/cgi-bin/')[1] + u.search
          const k = Object.keys(CGI_MOCK).find((x) => x === seg || x === seg.split('?')[0])
          if (k) {
            const v = CGI_MOCK[k]
            body = typeof v === 'string' ? v : JSON.stringify(v)
          }
        } else {
          const key = Object.keys(MOCK).find((k) => u.pathname === k || u.pathname.indexOf(k + '/') === 0)
          if (key) body = JSON.stringify(MOCK[key])
        }
      } catch (e) { /* fall through to continue */ }
      // The :9002 CGI origin is cross-origin and sends an Authorization header,
      // so a CORS preflight (OPTIONS) arrives first. Answer it properly or the
      // real GET never fires and the page stays in its loading state.
      const CORS = [
        { name: 'Access-Control-Allow-Origin', value: '*' },
        { name: 'Access-Control-Allow-Methods', value: 'GET,POST,OPTIONS' },
        { name: 'Access-Control-Allow-Headers', value: 'Authorization,Content-Type' },
        { name: 'Access-Control-Max-Age', value: '600' }
      ]
      try {
        if (p.request.method === 'OPTIONS') {
          await cdp.send('Fetch.fulfillRequest', {
            requestId: p.requestId, responseCode: 204, responseHeaders: CORS, body: ''
          }, sessionId)
        } else if (body !== null) {
          await cdp.send('Fetch.fulfillRequest', {
            requestId: p.requestId,
            responseCode: 200,
            responseHeaders: CORS.concat([{ name: 'Content-Type', value: 'application/json' }]),
            body: Buffer.from(body).toString('base64')
          }, sessionId)
        } else {
          await cdp.send('Fetch.continueRequest', { requestId: p.requestId }, sessionId)
        }
      } catch (e) { /* request already resolved */ }
    })

    for (const device of opts.devices) {
      for (const page of opts.pages) {
        try {
          const r = await capture(opts, cdp, sessionId, device, page)
          results.push(evaluateResult(r))
        } catch (e) {
          fatal = 'capture ' + device + '/' + page + ': ' + e.message
          break
        }
      }
      if (fatal) break
    }
  } catch (e) {
    fatal = e.message
  } finally {
    try { chrome.proc.kill() } catch (e) { /* ignore */ }
    try { await rm(chrome.userDataDir, { recursive: true, force: true }) } catch (e) { /* ignore */ }
  }

  if (fatal) {
    console.error('CDP failure: ' + fatal)
    return 2
  }

  const failed = results.filter((r) => r.fails.length)

  if (opts.json) {
    process.stdout.write(JSON.stringify({ ok: failed.length === 0, results: results }, null, 2) + '\n')
  } else {
    for (const r of results) {
      console.log((r.fails.length ? 'FAIL' : 'ok  ') + '  ' + r.device.padEnd(12) + r.page.padEnd(13) + r.viewport.padEnd(9) + 'dpr ' + String(r.dpr).padEnd(6) + 'touch=' + r.hasTouch)
      for (const f of r.fails) console.log('        x ' + f)
      for (const w of r.warns) console.log('        ! ' + w)
    }
    console.log('')
    console.log(failed.length + ' of ' + results.length + ' device/page combinations failed.')
    if (opts.shots) console.log('Screenshots: ' + opts.outDir + '/')
  }

  return failed.length ? 1 : 0
}

main().then((code) => { process.exitCode = code }).catch((e) => {
  console.error('Unexpected error: ' + (e && e.message ? e.message : e))
  process.exitCode = 2
})
