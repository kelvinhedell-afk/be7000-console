<script setup>
import { ref, computed, onMounted, onUnmounted, onActivated, onDeactivated, watch } from 'vue'
import { enqueue, dropPending } from '../queue'
import { buildAppIndex, appOfHost, appOfVisitRow, isBackground, etld, favUrl, loadAppCache, saveAppCache } from '../apps'
import { cgiFetch, cgiJson } from '../cgi'

const HOST = location.hostname
const ICON = 'http://' + HOST + ':9002/icons/'

const tab = ref('board')
const clients = ref([])
const samples = ref([])
const metrics = ref(null)
const rows = ref([])
const auditPage = ref(1)
// 上网记录实时刷新：仅本页可见时每 5 秒增量拉新增（limit=100），命中上限再补拉全量
const auditAuto = ref(auditAutoOn())
const auditUpdated = ref(0)
const auditAppliedIp = ref('')
const auditAppliedQ = ref('')
let auditBusy = false
const hideBg = ref(true) // 上网记录默认隐藏系统自动流量（推送保活 / 自动更新 / 时间同步 / 证书校验 / 公网 IP 查询 / 统计上报等）
const flow = ref(null)
const policies = ref([])
const apps = ref([])
const appQuery = ref('')
const ruleAppQuery = ref('')
const ruleAppShowAll = ref(false)
const saving = ref(false)
const toast = ref('')
const form = ref({ name: '', type: 'block', users: [], apps: [], sites: '', start: '00:00', end: '23:59', days: [] })
const conn = ref(null)
const wan = ref(null)
const actRows = ref([])
const appsIdx = ref(loadAppCache())
const devQuery = ref('')
const devDetail = ref(null)
// —— 行为详情：最近 7 天访问会话（应用/域名 + 起止时间 + 是否访问中）——
const sessDay = ref('')
const sessDays = ref([])
const sessRows = ref([])
const sessTotal = ref(0)
const sessLoading = ref(false)
const sessErr = ref('')
let sessTimer = null
let sessSeq = 0
const devNames = ref({})
const remarks = ref({})
const appByIp = ref({})
const visitRows = ref([]) // Clash 实时连接累计（真实字节），看板应用分布优先用它
const appIndex = computed(() => buildAppIndex(appsIdx.value))
const newApp = ref({ name: '', pkg: '', domains: '' })
const iconStatus = ref(null)
const iconSrc = ref({})
// —— 网站访问子模块（最近 7 天网站/域名聚合，与终端模块联动）——
const siteRows = ref([])
const siteDays = ref([])
const siteTotal = ref(0)
const siteNow = ref(0)
const siteLoading = ref(false)
const siteErr = ref('')
const siteQ = ref('')
const siteIp = ref('') // 从终端来的 ip 过滤（空=全部终端）
const siteView = ref('term') // 'term' 按终端展示 | 'site' 按网站聚合
const siteByIp = ref([]) // 按终端聚合的访问记录（byip）
const siteTitles = ref({}) // etld -> 网站名（来自 /sitename 缓存）
const siteTitleTried = ref({})
const siteOpen = ref({}) // ip -> 该终端是否展开全部网站
let siteSeq = 0
let siteTitleBusy = false
const siteActiveCount = computed(() => siteRows.value.filter(s => s.active).length)
// 网站图标一键补缺（/cgi-bin/favfill）：批量让后端抓取最近 7 天访问域名的 favicon
const favFill = ref({ loaded: false, running: false, total: 0, done: 0, ok: 0, fail: 0, missing: 0 })
let favFillSeq = 0
async function loadFavFill() {
  const seq = ++favFillSeq
  try {
    const r = await qcg('/favfill?action=status', 15000)
    if (seq !== favFillSeq || !(r && r.ok)) return
    const was = favFill.value.running
    favFill.value = {
      loaded: true, running: !!r.running,
      total: Number(r.total) || 0, done: Number(r.done) || 0,
      ok: Number(r.ok) || 0, fail: Number(r.fail) || 0, missing: Number(r.missing) || 0,
    }
    if (was && !favFill.value.running) {
      // 抓完了：清掉之前的 favicon 失败记录，重新渲染图标并刷新网站访问数据
      favIconErr.value = {}
      loadSites()
    }
  } catch (e) { }
}
async function startFavFill() {
  if (favFill.value.running) return
  try {
    await qcg('/favfill?action=start', 20000, 'POST')
    await loadFavFill()
    if (!favFill.value.running) {
      toast.value = '网站图标补缺已启动；没有缺失图标时会直接结束'
      loadSites()
    }
  } catch (e) { error.value = '启动图标补缺失败：' + e.message }
}
// 按网站聚合：同一 App / 同一 etld 归并成一个网站（含名下域名、终端、计数）
const siteGroupsAll = computed(() => {
  const map = {}
  for (const s of siteRows.value) {
    const a = siteApp(s)
    const e = etld(s.host || '')
    const key = a ? ('a:' + a.id) : ('d:' + e)
    let g = map[key]
    if (!g) g = map[key] = { key, aid: a ? a.id : '', name: a ? a.name : (siteTitles.value[e] || e), cat: a ? a.cat : '', hosts: [], set: {}, count: 0, first: 0, last: 0, active: 0, bytes: 0, ips: {}, logoRow: s }
    if (!g.set[s.host]) { g.set[s.host] = 1; g.hosts.push(s.host) }
    g.count += s.count
    if (!g.first || s.first < g.first) g.first = s.first
    if (s.last > g.last) g.last = s.last
    if (s.active) g.active = 1
    g.bytes += s.bytes || 0
    for (const ip of (s.ips || '').split(',')) if (ip) g.ips[ip] = 1
  }
  return Object.keys(map).map(k => {
    const g = map[k]
    g.ipList = Object.keys(g.ips).sort()
    return g
  }).sort((x, y) => (y.last - x.last) || (y.count - x.count))
})
const siteGroups = computed(() => {
  const q = siteQ.value.trim().toLowerCase()
  if (!q) return siteGroupsAll.value
  return siteGroupsAll.value.filter(g => g.name.toLowerCase().indexOf(q) >= 0 || (g.cat || '').toLowerCase().indexOf(q) >= 0 || g.hosts.some(h => h.indexOf(q) >= 0))
})
// 按终端展示：每台联网终端各自访问了哪些网站/域名（最近 7 天）；在线的终端即使没有记录也列出
const termGroups = computed(() => {
  const map = {}
  const ensure = ip => map[ip] || (map[ip] = { ip, rows: [], last: 0, active: 0, online: false })
  for (const r of siteByIp.value) {
    const g = ensure(r.ip)
    g.rows.push(r)
    if (r.last > g.last) g.last = r.last
    if (r.active) g.active++
  }
  const filterIp = siteIp.value
  for (const c of (clients.value || [])) {
    if (!c.online) continue
    if (filterIp && c.ip !== filterIp) continue
    ensure(c.ip).online = true
  }
  const q = siteQ.value.trim().toLowerCase()
  let list = Object.keys(map).map(ip => {
    const g = map[ip]
    const c = (clients.value || []).find(x => x.ip === ip) || null
    g.client = c
    g.title = c ? name(c) : ip
    g.rows.sort((x, y) => (y.last - x.last) || (y.count - x.count))
    return g
  })
  if (q) {
    list = list.map(g => {
      const nameHit = g.title.toLowerCase().indexOf(q) >= 0
      const rows = nameHit ? g.rows : g.rows.filter(r => r.host.indexOf(q) >= 0 || siteNameOf(r.aid, r.host).toLowerCase().indexOf(q) >= 0)
      if (!rows.length && !nameHit) return null
      return { ...g, rows }
    }).filter(Boolean)
  }
  return list.sort((x, y) => (Number(y.online) - Number(x.online)) || (y.last - x.last) || x.ip.localeCompare(y.ip))
})
const APP_CATS = ['常用网站', '聊天', 'AI', '工具', '游戏', '视频', '音乐', '金融', '购物', '生活', '教育', '阅读', '下载', '招聘', '网络服务', '智能家居', '办公协作']
const catFilter = ref('全部')
const iconVer = ref({})
const catSaving = ref('')
const iconOneBusy = ref('')
const scanSrc = ref('yyb')
const scanMode = ref('hot')
const scanQ = ref('')
const scanItems = ref([])
const scanSel = ref({})
const scanBusy = ref(false)
let scanPollSeq = 0
let scanPollTimer = null
const scanMsg = ref('')
const scanLimit = ref(5000)
const scanHideHave = ref(true)
const scanPage = ref(1)
const scanPerPage = ref(100)
const scanImgErr = ref({})
const badIcons = ref({})
const iconBusy = ref('')
const loadingRows = ref(false)
const inflight = {}
const isPhone = ref(false)
const LOCK_TTL = 15000
function begin(k) {
  const t = inflight[k]
  if (t && Date.now() - t < LOCK_TTL) return false
  inflight[k] = Date.now()
  return true
}
function end(k) { inflight[k] = 0 }
function resetLocks() { for (const k of Object.keys(inflight)) inflight[k] = 0 }
const error = ref('')

const fIp = ref('')
const fQ = ref('')
const fStatus = ref('all')

let timer = null
const timers = []
let prev = null

async function cgi(path, ms, method, body) {
  const limit = ms || 15000
  const ctl = new AbortController()
  let hardTimer
  const hard = new Promise((_, reject) => {
    hardTimer = setTimeout(() => { try { ctl.abort() } catch (e) { } reject(new Error('timeout')) }, limit)
  })
  try {
    const opt = { method: method || 'GET', signal: ctl.signal }
    if (body) {
      opt.headers = { 'Content-Type': 'application/x-www-form-urlencoded' }
      opt.body = body
    }
    const req = cgiJson(path, opt)
    return await Promise.race([req, hard])
  } finally { clearTimeout(hardTimer) }
}
// uhttpd 串行处理 CGI，这里也用串行队列，避免并发排队导致超时
function qcg(path, ms, method, body) {
  const key = (path + '|' + (body || '')).replace(/[?&]t=\d+/, '')
  return enqueue(key, () => cgi(path, ms, method, body))
}


const online = computed(() => clients.value.filter(c => c.online).length)
const blocked = computed(() => clients.value.filter(c => c.blocked).length)
const todayDown = computed(() => wan.value ? wan.value.rx : clients.value.reduce((s, c) => s + (c.today_down || 0), 0))
const todayUp = computed(() => wan.value ? wan.value.tx : clients.value.reduce((s, c) => s + (c.today_up || 0), 0))
const lastSample = computed(() => samples.value[samples.value.length - 1] || [0, 0])
const topDevices = computed(() => clients.value.slice().sort((a, b) => (b.today_up + b.today_down) - (a.today_up + a.today_down)).slice(0, 6))

function bytes(n) {
  n = Number(n) || 0
  if (n >= 1073741824) return (n / 1073741824).toFixed(2) + ' GB'
  if (n >= 1048576) return (n / 1048576).toFixed(1) + ' MB'
  if (n >= 1024) return (n / 1024).toFixed(0) + ' KB'
  return Math.round(n) + ' B'
}
function rate(n) {
  n = Number(n) || 0
  if (n >= 1048576) return (n / 1048576).toFixed(1) + ' MB/s'
  if (n >= 1024) return (n / 1024).toFixed(1) + ' KB/s'
  return Math.round(n) + ' B/s'
}
function name(c) {
  const mac = (c.mac || '').toUpperCase()
  // 优先级：人工备注 > 米家产品库自动命名 > 米家设备名 > 接口 remark > DHCP > IP
  return remarks.value[mac] || c.pname || devNames.value[mac] || c.remark || c.host || c.ip
}
const CATICON = {
  '手机': 'M7 3h10v18H7zM10 5h4M11 18h2',
  '电脑': 'M3 5h18v11H3zM8 20h8M12 16v4',
  '摄像头': 'M4 8h11v8H4zM15 11l5-3v8l-5-3',
  '智能家居': 'M6 10a6 6 0 1112 0c0 4-6 10-6 10S6 14 6 10zM12 7v3',
  '路由器': 'M4 14h16v5H4zM7 14V9m10 5V9M12 14V7',
  '其他': 'M4 6h16v12H4zM9 20h6'
}
function catIcon(c) {
  const t = devType(c)
  return CATICON[t] || CATICON['其他']
}
function iconOf(c) {
  const mac = (c.mac || '').toUpperCase()
  if (customIcons.value[mac]) return customIcons.value[mac]
  if (c.model) return ICONBASE + 'devicons/' + c.model + '.png'
  return ''
}
function devMeta(c) {
  const bits = []
  if (c.pcat) bits.push(c.pcat)
  if (c.pbrand) bits.push(c.pbrand)
  if (c.model) bits.push(c.model)
  return bits.join(' · ')
}

function b64utf8(s) {
  try { return btoa(unescape(encodeURIComponent(s))) } catch (e) { return '' }
}

const ICONSTORE = 'sd_custom_icons'
function loadCustomIcons() {
  try { customIcons.value = JSON.parse(localStorage.getItem(ICONSTORE) || '{}') } catch (e) { customIcons.value = {} }
}
function saveCustomIcons() {
  try { localStorage.setItem(ICONSTORE, JSON.stringify(customIcons.value)) } catch (e) { }
}
async function loadIconLib() {
  if (iconLibLoaded.value) return
  try {
    const d = await qcg('/devicon?action=list', 30000)
    iconLib.value = (d && d.items) || []
    iconLibLoaded.value = true
  } catch (e) { }
}

const iconBrands = computed(() => {
  const s = new Set(iconLib.value.map(i => i.b))
  return Array.from(s).sort()
})
const iconFiltered = computed(() => {
  const q = iconQuery.value.trim().toLowerCase()
  const br = iconBrand.value
  return iconLib.value.filter(i => {
    if (br && i.b !== br) return false
    if (!q) return true
    return (i.n || '').toLowerCase().includes(q) || (i.b || '').toLowerCase().includes(q) || (i.f || '').includes(q)
  })
})

async function openIconPicker(c) {
  const mac = (c.mac || '').toUpperCase()
  if (!mac) { error.value = '该设备没有 MAC，无法绑定图标'; return }
  iconQuery.value = ''
  iconBrand.value = ''
  pickerTab.value = 'local'
  iconPicker.value = { mac, name: name(c) }
  loadIconLib()
}

async function loadMiotMeta() {
  if (miotMeta.value.cats.length) return
  try {
    const d = await qcg('/mioticons?action=meta', 40000)
    if (d && d.ok) miotMeta.value = { cats: d.cats || [], brands: d.brands || [], total: d.total || 0 }
  } catch (e) { }
}

async function loadMiotItems() {
  miotBusy.value = true
  try {
    const qs = new URLSearchParams({ action: 'list', page: String(miotPage.value), size: String(MIOT_PAGE_SIZE) })
    if (miotCat.value) qs.set('cat', miotCat.value)
    if (miotBrand.value) qs.set('brand', miotBrand.value)
    if (miotQ.value.trim()) qs.set('q', miotQ.value.trim())
    const d = await qcg('/mioticons?' + qs.toString(), 60000)
    if (d && d.ok) {
      miotItems.value = d.items || []
      miotTotal.value = d.total || 0
    }
  } catch (e) {
    error.value = '读取米家图标库失败：' + e.message
  } finally { miotBusy.value = false }
}

function switchTab(t) {
  pickerTab.value = t
  if (t === 'miot' && !miotItems.value.length) { loadMiotMeta(); loadMiotItems() }
}

function miotFilterChanged() {
  miotPage.value = 1
  loadMiotItems()
}

function miotGoPage(d) {
  const max = Math.max(1, Math.ceil(miotTotal.value / MIOT_PAGE_SIZE))
  const np = Math.min(max, Math.max(1, miotPage.value + d))
  if (np === miotPage.value) return
  miotPage.value = np
  loadMiotItems()
}

const miotPages = computed(() => Math.max(1, Math.ceil(miotTotal.value / MIOT_PAGE_SIZE)))

function pickMiot(it) {
  if (!iconPicker.value) return
  const mac = iconPicker.value.mac
  customIcons.value = { ...customIcons.value, [mac]: it.i }
  saveCustomIcons()
  iconPicker.value = null
}

function pickIcon(f) {
  if (!iconPicker.value) return
  const mac = iconPicker.value.mac
  customIcons.value = { ...customIcons.value, [mac]: ICONBASE + 'icons-lib/' + f }
  saveCustomIcons()
  iconPicker.value = null
}

function clearIcon() {
  if (!iconPicker.value) return
  delete customIcons.value[iconPicker.value.mac]
  customIcons.value = { ...customIcons.value }
  saveCustomIcons()
  iconPicker.value = null
}

async function setDeviceIcon(c) {
  const mac = (c.mac || '').toUpperCase()
  if (!mac) { error.value = '该设备没有 MAC，无法绑定图标'; return }
  const cur = customIcons.value[mac] || ''
  const v = window.prompt('图标地址（http/https 开头）或留空恢复默认\n\n当前：' + (cur || '（默认）'), cur)
  if (v === null) return
  const s = v.trim()
  if (!s) { delete customIcons.value[mac]; saveCustomIcons(); return }
  if (!/^https?:\/\//i.test(s) && !/^data:image\//i.test(s)) { error.value = '图标地址需以 http(s):// 或 data:image/ 开头'; return }
  customIcons.value = { ...customIcons.value, [mac]: s }
  saveCustomIcons()
}

async function loadRemarks() {
  try { const d = await qcg('/remark', 10000); if (d && d.remarks) remarks.value = d.remarks } catch (e) { }
}
async function renameDevice(c) {
  const cur = remarks.value[(c.mac || '').toUpperCase()] || name(c)
  const v = window.prompt('设备名称（留空恢复米家名称）', cur)
  if (v === null) return
  try {
    const body = 'mac=' + encodeURIComponent(c.mac || '') + '&name_b64=' + encodeURIComponent(b64utf8(v.trim()))
    const r = await cgiFetch('/remark', { method: 'POST', headers: { 'Content-Type': 'application/x-www-form-urlencoded' }, body })
    const d = await r.json()
    if (d && d.remarks) remarks.value = d.remarks
    error.value = ''
  } catch (e) { error.value = '改名失败：' + e.message }
}
async function loadDevNames() {
  try { const d = await qcg('/devnames', 10000); if (d && d.devices) devNames.value = d.devices } catch (e) { }
}
function isBlocked(e) { return (e.reason || '').indexOf('Filtered') === 0 || (e.rules && e.rules.length > 0) }
function clock(t) {
  // AdGuard 返回 UTC 时间（带 Z 与纳秒小数）；转成浏览器本地时间显示
  if (!t) return ''
  const s = String(t).replace(/(\.\d{3})\d+/, '$1')
  const d = new Date(s)
  if (isNaN(d.getTime())) return s.replace('T', ' ').slice(0, 19)
  const p = (n) => String(n).padStart(2, '0')
  return `${d.getFullYear()}-${p(d.getMonth() + 1)}-${p(d.getDate())} ${p(d.getHours())}:${p(d.getMinutes())}:${p(d.getSeconds())}`
}

async function loadClients() {
  if (!begin('clients')) return
  try {
    const d = await qcg('/clients?action=clients')
    if (Array.isArray(d)) {
      clients.value = d; error.value = ''
      if (!Object.keys(orderMap.value).length) captureOrder()
    }
  } catch (e) { error.value = e.message } finally { end('clients') }
}

async function loadMetrics() {
  if (!begin('metrics')) return
  try {
    const d = await qcg('/metrics?t=' + Date.now())
    metrics.value = d
    const w = d['pppoe-wan'] || d.eth3 || { rx: 0, tx: 0 }
    const now = Date.now()
    if (prev) {
      const dt = (now - prev.t) / 1000
      if (dt > 0 && dt < 10) {
        samples.value.push([Math.max(0, (w.tx - prev.tx) / dt), Math.max(0, (w.rx - prev.rx) / dt)])
        if (samples.value.length > 60) samples.value.shift()
      }
    }
    prev = { t: now, tx: w.tx, rx: w.rx }
  } catch (e) { } finally { end('metrics') }
}

function auditUrl(limit) {
  let url = '/activity?limit=' + limit
  if (auditAppliedIp.value) url += '&ip=' + encodeURIComponent(auditAppliedIp.value)
  if (auditAppliedQ.value) url += '&q=' + encodeURIComponent(auditAppliedQ.value)
  return url
}
function auditKey(e) {
  return (e.time || '') + '|' + (e.client || '') + '|' + ((e.question && e.question.name) || '') + '|' + ((e.question && e.question.type) || '')
}
async function loadAudit() {
  auditPage.value = 1
  loadingRows.value = true
  error.value = ''
  auditAppliedIp.value = fIp.value
  auditAppliedQ.value = fQ.value
  auditBusy = true
  try {
    const d = await qcg(auditUrl(400))
    rows.value = (d && d.data) || []
    auditUpdated.value = Date.now()
  } catch (e) { error.value = e.message } finally { loadingRows.value = false; auditBusy = false }
}
function auditAutoOn() {
  try { return localStorage.getItem('beh_audit_auto') !== '0' } catch (e) { return true }
}
function toggleAuditAuto() {
  auditAuto.value = !auditAuto.value
  try { localStorage.setItem('beh_audit_auto', auditAuto.value ? '1' : '0') } catch (e) { }
  if (auditAuto.value) pollAudit()
}
async function pollAudit() {
  if (!auditAuto.value || auditBusy || loadingRows.value || document.hidden || tab.value !== 'audit') return
  auditBusy = true
  try {
    const d = await qcg(auditUrl(100))
    let got = (d && d.data) || []
    auditUpdated.value = Date.now()
    if (got.length >= 100) {
      // 5 秒内新增超过 100 条：拉一次全量，避免漏记录
      const full = await qcg(auditUrl(400))
      got = (full && full.data) || got
      rows.value = got
      return
    }
    if (!got.length) return
    const known = new Set(rows.value.map(auditKey))
    const fresh = got.filter(e => !known.has(auditKey(e)))
    if (!fresh.length) return
    rows.value = fresh.concat(rows.value).slice(0, 400)
  } catch (e) { /* 静默：轮询失败不打断正在看的记录 */ } finally { auditBusy = false }
}
const auditUpdatedText = computed(() => auditUpdated.value ? new Date(auditUpdated.value).toTimeString().slice(0, 8) : '')

async function loadFlow() {
  try { flow.value = await qcg('/flow', 30000); error.value = '' } catch (e) { error.value = '流量数据加载失败：' + e.message }
}

const wanHours = computed(() => {
  if (!wan.value || !wan.value.hours) return null
  const up = wan.value.hours.tx || []
  const down = wan.value.hours.rx || []
  const maxHour = Math.max(1, ...up.map((v, i) => (v || 0) + (down[i] || 0)))
  return { up, down, maxHour }
})

const flowHours = computed(() => {
  if (wanHours.value) return wanHours.value
  return flowAgg.value ? { up: flowAgg.value.hourUp, down: flowAgg.value.hourDn, maxHour: flowAgg.value.maxHour } : null
})
const flowDays = computed(() => {
  if (wan.value) {
    const list = (wan.value.daily || []).map(x => ({ day: x.d, rx: x.rx || 0, tx: x.tx || 0, total: (x.rx || 0) + (x.tx || 0) }))
    const t = { day: wan.value.day, rx: wan.value.rx || 0, tx: wan.value.tx || 0, total: (wan.value.rx || 0) + (wan.value.tx || 0) }
    const merged = list.filter(x => x.day !== t.day).concat([t]).slice(-7)
    return { list: merged, max: Math.max(1, ...merged.map(x => x.total)) }
  }
  return flowAgg.value ? { list: flowAgg.value.days.map(d => ({ day: d.day, total: d.total })), max: flowAgg.value.maxDay } : null
})

const flowAgg = computed(() => {
  const d = flow.value
  if (!d) return null
  const today = d.today
  const hourUp = new Array(24).fill(0)
  const hourDn = new Array(24).fill(0)
  const perIp = {}
  const peak = {}
  const ip7 = {}
  for (const r of (d.flow || [])) {
    if (r[0] !== today) continue
    const h = Number(r[1]) || 0
    const up = Number(r[3]) || 0, dn = Number(r[4]) || 0
    hourUp[h] += up; hourDn[h] += dn
    perIp[r[2]] = (perIp[r[2]] || 0) + up + dn
    const v = up + dn
    if (!peak[r[2]] || v > peak[r[2]][1]) peak[r[2]] = [h, v]
  }
  const cur = d.cur || {}, last = d.last || {}
  for (const ip of Object.keys(cur)) {
    const c = cur[ip] || [0, 0], l = last[ip] || [0, 0]
    perIp[ip] = (perIp[ip] || 0) + Math.max(0, c[0] - l[0]) + Math.max(0, c[1] - l[1])
  }
  for (const r of (d.hist || [])) { ip7[r[1]] = (ip7[r[1]] || 0) + Math.max(0, r[2] || 0) + Math.max(0, r[3] || 0) }
  for (const ip of Object.keys(perIp)) ip7[ip] = (ip7[ip] || 0) + perIp[ip]
  const dayMap = {}
  for (const r of (d.hist || [])) dayMap[r[0]] = (dayMap[r[0]] || 0) + Math.max(0, r[2] || 0) + Math.max(0, r[3] || 0)
  const todayTotal = Object.values(perIp).reduce((a, b) => a + b, 0)
  dayMap[today] = todayTotal
  const days = Object.keys(dayMap).sort().slice(-7).map(k => ({ day: k, total: dayMap[k] }))
  const devices = Object.keys(perIp).map(ip => ({ ip, today: perIp[ip], week: ip7[ip] || perIp[ip], peak: peak[ip] ? peak[ip][0] : null }))
    .sort((a, b) => b.today - a.today)
  const maxHour = Math.max(1, ...hourUp.map((v, i) => v + hourDn[i]))
  const maxDay = Math.max(1, ...days.map(x => x.total))
  return { hourUp, hourDn, days, devices, maxHour, maxDay, todayTotal }
})

// ── 流量统计下钻（/flowdetail：按天/小时给出 WAN 与逐终端流量）──────────────
const flowSel = ref(null)            // null=今日全天 | {kind:'hour',hour,day} | {kind:'day',day}
const flowDetail = ref(null)
const flowLoading = ref(false)
const flowErr = ref('')
const flowQ = ref('')
const flowFilter = ref({ now: '', week: '', avg: '', peak: '' })
const flowSort = ref('now:desc')
const flowHoverHour = ref(null)
const flowHoverDay = ref(null)
let flowDetailSeq = 0
const FLOW_FILTER_OPTS = {
  now: [['', '全部'], ['gt0', '有流量（>0）'], ['m100', '≥ 100 MB'], ['g1', '≥ 1 GB'], ['eq0', '无流量（0）']],
  week: [['', '全部'], ['gt0', '有流量（>0）'], ['g1', '≥ 1 GB'], ['g10', '≥ 10 GB']],
  avg: [['', '全部'], ['gt0', '有流量（>0）'], ['m50', '≥ 50 MB'], ['m500', '≥ 500 MB']],
  peak: [['', '全部'], ['night', '凌晨 00–06 时'], ['morning', '上午 06–12 时'], ['afternoon', '下午 12–18 时'], ['evening', '晚间 18–24 时'], ['none', '无高峰记录']],
}
const FLOW_SORT_OPTS = [
  ['now:desc', '当天流量 高→低'], ['now:asc', '当天流量 低→高'],
  ['sel:desc', '所选时段 高→低'], ['sel:asc', '所选时段 低→高'],
  ['week:desc', '最近 7 天 高→低'], ['week:asc', '最近 7 天 低→高'],
  ['avg:desc', '日均流量 高→低'], ['avg:asc', '日均流量 低→高'],
  ['peak:asc', '高峰期时段 早→晚'], ['peak:desc', '高峰期时段 晚→早'],
  ['name:asc', '终端名 A→Z'],
]
const flowToday = computed(() => (wan.value && wan.value.day) || (flow.value && flow.value.today) || '')
function hourRange(h) { return pad(h) + ':00–' + (h === 23 ? '24:00' : pad(h + 1) + ':00') }
function shortBytes(n) {
  n = Number(n) || 0
  if (n >= 1073741824) { const v = n / 1073741824; return (v >= 10 ? v.toFixed(0) : v.toFixed(1)) + 'G' }
  if (n >= 1048576) { const v = n / 1048576; return (v >= 10 ? v.toFixed(0) : v.toFixed(1)) + 'M' }
  if (n >= 1024) { const v = n / 1024; return (v >= 10 ? v.toFixed(0) : v.toFixed(1)) + 'K' }
  return Math.round(n) + ' B'
}
function flowHourLine(h) {
  const fh = flowHours.value
  const up = fh ? (fh.up[h] || 0) : 0
  const dn = fh ? (fh.down[h] || 0) : 0
  return hourRange(h) + ' · 上行 ' + bytes(up) + ' · 下行 ' + bytes(dn) + ' · 合计 ' + bytes(up + dn)
}
function hourTip(h) { return flowHourLine(h) + '\n点击查看该小时各终端流量，再次点击取消' }
function flowDayInfo(day) { return flowDays.value ? (flowDays.value.list.find(x => x.day === day) || null) : null }
function flowDayLine(day) {
  const it = flowDayInfo(day)
  if (!it) return day
  return day + ' · 当天总计 ' + bytes(it.total) + '（上行 ' + bytes(it.tx) + ' · 下行 ' + bytes(it.rx) + '）'
}
function dayTip(d) {
  return d.day + '\n当天总计 ' + bytes(d.total) + '\n上行 ' + bytes(d.tx) + ' · 下行 ' + bytes(d.rx) + '\n点击查看当天各终端流量，再次点击取消'
}
function flowDetailQuery() {
  const s = flowSel.value
  if (!s) return ''
  if (s.kind === 'hour') return '?day=' + (s.day || flowToday.value) + '&hour=' + s.hour
  return '?day=' + s.day
}
async function loadFlowDetail() {
  const seq = ++flowDetailSeq
  flowLoading.value = true
  try {
    const d = await qcg('/flowdetail' + flowDetailQuery(), 20000)
    if (seq !== flowDetailSeq) return
    if (!d || typeof d !== 'object' || !Array.isArray(d.devices)) throw new Error('返回数据异常')
    flowDetail.value = d
    flowErr.value = ''
  } catch (e) {
    if (seq !== flowDetailSeq) return
    flowErr.value = (e && e.message) || '加载失败'
  } finally {
    if (seq === flowDetailSeq) flowLoading.value = false
  }
}
async function refreshFlow() {
  loadFlow()
  loadWan()
  await loadFlowDetail()
}
watch(flowSel, () => { if (tab.value === 'flow') loadFlowDetail() })
function resetFlowSel() {
  if (flowSel.value) flowSel.value = null
  if (flowSort.value.indexOf('sel:') === 0) flowSort.value = 'now:desc'
}
function pickFlowHour(h) {
  const s = flowSel.value
  if (s && s.kind === 'hour' && s.hour === h) resetFlowSel()
  else { flowSel.value = { kind: 'hour', hour: h, day: flowToday.value }; flowSort.value = 'sel:desc' }
}
function pickFlowDay(day) {
  const s = flowSel.value
  if (s && s.kind === 'day' && s.day === day) resetFlowSel()
  else if (day === flowToday.value) resetFlowSel()
  else { flowSel.value = { kind: 'day', day }; flowSort.value = 'sel:desc' }
}
const flowHasHour = computed(() => !!(flowDetail.value && flowDetail.value.sel && flowDetail.value.sel.kind === 'hour'))
const flowSelDay = computed(() => (flowDetail.value && flowDetail.value.sel && flowDetail.value.sel.day) || flowToday.value)
const flowIsTodaySel = computed(() => flowSelDay.value === flowToday.value)
const flowSelLabel = computed(() => {
  const s = flowSel.value
  if (s && s.kind === 'hour') return (flowIsTodaySel.value ? '今日 ' : (s.day || '').slice(5) + ' ') + hourRange(s.hour)
  if (s && s.kind === 'day') return s.day === flowToday.value ? '今日全天' : s.day.slice(5) + ' 全天'
  return '今日全天'
})
const flowNowCol = computed(() => (flowIsTodaySel.value ? '今日' : flowSelDay.value.slice(5)) + ' 流量')
const flowDayActive = computed(() => {
  const s = flowSel.value
  if (s && s.kind === 'day') return s.day
  if (!s) return flowToday.value
  return ''
})
const flowRows = computed(() => {
  const d = flowDetail.value
  if (!d || !Array.isArray(d.devices)) return []
  const days = (d.range && d.range.days) || 7
  return d.devices.map(x => {
    const du = (x.day && x.day[0]) || 0, dd = (x.day && x.day[1]) || 0
    const ru = (x.range && x.range[0]) || 0, rd = (x.range && x.range[1]) || 0
    const su = (x.sel && x.sel[0]) || 0, sd = (x.sel && x.sel[1]) || 0
    const mac = String(x.mac || '').toUpperCase()
    const c = clients.value.find(c => c.ip === x.ip) || (mac ? clients.value.find(c => String(c.mac || '').toUpperCase() === mac) : null)
    return {
      ip: x.ip, mac, c, title: c ? name(c) : x.ip,
      now: du + dd, nowUp: du, nowDn: dd,
      sel: su + sd, selUp: su, selDn: sd,
      week: ru + rd, weekUp: ru, weekDn: rd,
      avg: (ru + rd) / days,
      peak: (typeof x.peak === 'number' && x.peak >= 0) ? x.peak : null,
      days: x.days || 0,
    }
  })
})
function flowPass(v, code) {
  if (!code) return true
  if (code === 'gt0') return v > 0
  if (code === 'eq0') return v === 0
  if (code === 'm100') return v >= 100 * 1048576
  if (code === 'g1') return v >= 1073741824
  if (code === 'g10') return v >= 10 * 1073741824
  if (code === 'm50') return v >= 50 * 1048576
  if (code === 'm500') return v >= 500 * 1048576
  return true
}
function flowPassPeak(peak, code) {
  if (!code) return true
  if (code === 'none') return peak === null
  if (peak === null) return false
  if (code === 'night') return peak < 6
  if (code === 'morning') return peak < 12
  if (code === 'afternoon') return peak < 18
  return peak >= 18
}
const flowFilterActive = computed(() => flowQ.value.trim() !== '' || !!(flowFilter.value.now || flowFilter.value.week || flowFilter.value.avg || flowFilter.value.peak))
const flowSorted = computed(() => {
  const q = flowQ.value.trim().toLowerCase()
  const f = flowFilter.value
  const list = flowRows.value.filter(r =>
    (!q || r.title.toLowerCase().includes(q) || r.ip.includes(q) || (r.mac && r.mac.toLowerCase().includes(q))) &&
    flowPass(r.now, f.now) && flowPass(r.week, f.week) && flowPass(r.avg, f.avg) && flowPassPeak(r.peak, f.peak))
  const [key, dir] = flowSort.value.split(':')
  const mul = dir === 'asc' ? 1 : -1
  return list.slice().sort((a, b) => {
    if (key === 'name') return a.title.localeCompare(b.title, 'zh-CN') * mul
    if (key === 'peak') {
      if (a.peak === null && b.peak === null) return 0
      if (a.peak === null) return 1
      if (b.peak === null) return -1
      return (a.peak - b.peak) * mul
    }
    const av = a[key] || 0, bv = b[key] || 0
    return (av - bv) * mul
  })
})
function clearFlowFilters() { flowQ.value = ''; flowFilter.value = { now: '', week: '', avg: '', peak: '' } }
function toggleFlowSort(key) {
  const [k, d] = flowSort.value.split(':')
  if (k === key) flowSort.value = key + ':' + (d === 'desc' ? 'asc' : 'desc')
  else flowSort.value = key === 'name' ? 'name:asc' : key + (key === 'peak' ? ':asc' : ':desc')
}
function flowSortArrow(key) {
  const [k, d] = flowSort.value.split(':')
  if (k !== key) return ''
  return d === 'asc' ? '▲' : '▼'
}
const flowWanSel = computed(() => {
  const w = flowDetail.value && flowDetail.value.wan
  if (w && w.sel) return w.sel
  return { rx: 0, tx: 0, total: 0 }
})
const flowSumSel = computed(() => {
  const s = flowDetail.value && flowDetail.value.sum
  if (s && s.sel) return (s.sel[0] || 0) + (s.sel[1] || 0)
  return 0
})
const flowUnaccounted = computed(() => Math.max(0, (flowWanSel.value.total || 0) - flowSumSel.value))
const flowActiveCount = computed(() => flowRows.value.filter(r => r.sel > 0).length)

function deviceName(ip) {
  const c = clients.value.find(x => x.ip === ip)
  return c ? name(c) : ip
}

async function loadWan() {
  if (!begin('wan')) return
  try { wan.value = await qcg('/wan', 20000) } catch (e) { } finally { end('wan') }
}

// 拉一次 Clash 实时连接累计（真实字节），看板应用分布与终端 chip 共用
async function loadVisitsRows() {
  try {
    const v = await qcg('/visits', 8000)
    if (v && v.ok && Array.isArray(v.rows)) visitRows.value = v.rows
    return v
  } catch (e) { return null }
}

async function loadBoardExtra() {
  if (!begin('board')) return
  try {
    loadWan()
    if (!clients.value.length) loadClients()
    try { const d = await qcg('/conn', 5000); if (d) conn.value = d } catch (e) { }
    loadVisitsRows()
    if (!appsIdx.value.length) { try { const d = await qcg('/apps', 8000); if (Array.isArray(d)) appsIdx.value = d } catch (e) { } }
    if (!inflight.act || Date.now() - inflight.act > 60000) {
      inflight.act = Date.now()
      try { const d = await qcg('/activity?limit=200', 10000); if (d && d.data) actRows.value = d.data } catch (e) { }
    }
  } finally { end('board') }
}

function devType(c) {
  const h = ((c.host || '') + ' ' + (c.remark || '')).toLowerCase()
  if (/iphone|oneplus|meizu|redmi|xiaomi|huawei|oppo|vivo|honor|pixel|phone|手机|ace/.test(h)) return '手机'
  if (/pc|desktop|laptop|thinkpad|macbook|windows|电脑/.test(h)) return '电脑'
  if (/camera|ipc|chuangmi|摄像头/.test(h)) return '摄像头'
  if (/tv|box|speaker|plug|ac_|midea|miot|灯|插座|空调/.test(h)) return '智能家居'
  return '其他'
}
function sessions(ip) {
  const c = conn.value && conn.value.clients
  if (!c) return null
  if (Array.isArray(c)) { const hit = c.find(x => Array.isArray(x) && x[0] === ip); return hit ? hit[1] : 0 }
  if (typeof c === 'object') return c[ip] || 0
  return null
}
async function loadDeviceApps() {
  if (!begin('devapps')) return
  try {
    if (!appsIdx.value.length) {
      try { const a = await qcg('/apps', 10000); if (Array.isArray(a)) appsIdx.value = a } catch (e) { }
    }
    const acc = {}
    let got = false
    // 首选：实时连接（Clash /connections 累计，真实字节，按 MAC 归到设备）
    try {
      const v = await loadVisitsRows()
      if (v && v.ok && Array.isArray(v.rows) && v.rows.length) {
        const ipOfMac = {}
        for (const c of clients.value) if (c.mac) ipOfMac[String(c.mac).toUpperCase()] = c.ip
        for (const r of v.rows) {
          const src = String(r[0] || '')
          const host = r[1]
          const b = Number(r[2]) || 0
          const aid = r[5] || ''
          if (!host || !b || (!aid && isBackground(host))) continue
          const ip = src.indexOf(':') >= 0 ? ipOfMac[src.toUpperCase()] : (src.indexOf('.') >= 0 ? src : ipOfMac[src.toUpperCase()])
          if (!ip) continue
          const a = appOfVisitRow(appIndex.value, host, aid)
          const nm = a ? a.name : host
          const ak = a ? ('a:' + a.id) : ('d:' + host)
          acc[ip] = acc[ip] || {}
          const canF = !a || (a.id || '').indexOf('site_') === 0 || a.extra || a.cat === '常用网站'
          const e = acc[ip][ak] || (acc[ip][ak] = { id: a ? a.id : '', icon: a ? (a.icon || '') : '', iv: a ? (a.iv || '') : '', fav: canF ? favUrl(host) : '', name: nm, n: 0, bytes: 0 })
          e.bytes += b
          e.n += 1
        }
        // 叠加该客户端近窗口内的非后台域名解析（覆盖智能家居 / 低流量设备只发少量包的识别场景）
        if (Array.isArray(v.dns)) {
          for (const d of v.dns) {
            const ip = String(d[0] || '')
            const host = d[1]
            const cnt = Number(d[2]) || 0
            const aid = d[4] || ''
            if (!ip || !host || isBackground(host)) continue
            const a = appOfVisitRow(appIndex.value, host, aid)
            if (!a || (!aid && isBackground(host))) continue
            acc[ip] = acc[ip] || {}
            const e = acc[ip]['a:' + a.id] || (acc[ip]['a:' + a.id] = { id: a.id, icon: a.icon || '', iv: a.iv || '', name: a.name, n: 0, bytes: 0 })
            e.n += cnt
          }
        }
        got = Object.keys(acc).length > 0
      }
    } catch (e) { }
    // 回退：DNS 日志
    if (!got) {
      const d = await qcg('/activity?limit=800', 20000)
      for (const e of ((d && d.data) || [])) {
        const ip = e.client
        const host = (e.question || {}).name
        if (!ip || !host || isBackground(host)) continue
        const a = appOfHost(appIndex.value, host)
        const nm = a ? a.name : host
        const canF = !a || (a.id || '').indexOf('site_') === 0 || a.extra || a.cat === '常用网站'
        acc[ip] = acc[ip] || {}
        const x = acc[ip][nm] || (acc[ip][nm] = { id: a ? a.id : '', icon: a ? (a.icon || '') : '', iv: a ? (a.iv || '') : '', fav: canF ? favUrl(host) : '', name: nm, n: 0, bytes: 0 })
        x.n += 1
      }
    }
    const out = {}
    for (const ip of Object.keys(acc)) {
      out[ip] = Object.values(acc[ip]).sort((a, b) => (b.bytes - a.bytes) || (b.n - a.n)).slice(0, 5)
    }
    appByIp.value = out
    if (Object.keys(out).length) error.value = ''
  } catch (e) { } finally { end('devapps') }
}

const devStats = computed(() => {
  const onlineN = clients.value.filter(c => c.online).length
  const dist = {}
  for (const c of clients.value) { const t = devType(c); dist[t] = (dist[t] || 0) + 1 }
  return { onlineN, offlineN: clients.value.length - onlineN, dist }
})
const devFilter = ref('all')
// —— 终端表：列筛选 + 列排序（桌面表头点击 / 手机端排序下拉；菜单位置在卡片下方、表格上方）——
const devIpQ = ref('')
const devAppQ = ref('')
const devUpMin = ref('')
const devDownMin = ref('')
const devConnMin = ref('')
const devAccess = ref('all') // all | has | none
const devNet = ref('all')    // all | normal | limited | blocked
const devState = ref('all')  // all | online | offline
const devSortKey = ref('')
const devSortDir = ref('desc')
const devSortKeys = [['', '默认（在线优先 / 实时速率）'], ['name', '终端信息'], ['ip', 'IP 地址'], ['up', '上行（实时）'], ['down', '下行（实时）'], ['conns', '会话数'], ['app', '常用 APP（TOP5）'], ['access', '正在访问'], ['net', '限速 / 联网状态'], ['status', '状态']]
function devIpNum(ip) { const p = String(ip || '').split('.').map(x => Number(x) || 0); return (p[0] || 0) * 16777216 + (p[1] || 0) * 65536 + (p[2] || 0) * 256 + (p[3] || 0) }
function devAppBytes(c) { let s = 0; for (const a of (appByIp.value[c.ip] || [])) s += Number(a.bytes) || 0; return s }
function devAppText(c) { return (appByIp.value[c.ip] || []).map(a => a.name).join(' ') }
function devConnCount(c) { const n = sessions(c.ip); return n === null || n === undefined ? -1 : (Number(n) || 0) }
function devNetKind(c) {
  if (c.blocked || qosOf(c).blocked) return 'blocked'
  if (hasLimit(c)) return 'limited'
  return 'normal'
}
function devNetRank(c) { const k = devNetKind(c); return k === 'limited' ? 1 : (k === 'blocked' ? 2 : 0) }
function setDevSort(k) {
  if (devSortKey.value === k) devSortDir.value = devSortDir.value === 'asc' ? 'desc' : 'asc'
  else { devSortKey.value = k; devSortDir.value = (k === 'name' || k === 'ip') ? 'asc' : 'desc' }
}
watch(devSortKey, k => { devSortDir.value = (k === 'name' || k === 'ip' || k === '') ? 'asc' : 'desc' })
const devAdvActive = computed(() => !!(devIpQ.value || devAppQ.value || devUpMin.value !== '' || devDownMin.value !== '' || devConnMin.value !== '' || devAccess.value !== 'all' || devNet.value !== 'all' || devState.value !== 'all'))
function clearDevFilters() {
  devIpQ.value = ''; devAppQ.value = ''; devUpMin.value = ''; devDownMin.value = ''; devConnMin.value = ''
  devAccess.value = 'all'; devNet.value = 'all'; devState.value = 'all'
}
const customIcons = ref({})
const iconLib = ref([])
const iconLibLoaded = ref(false)
const iconPicker = ref(null)   // { mac, name }
const iconQuery = ref('')
const iconBrand = ref('')
const pickerTab = ref('local')
const miotMeta = ref({ cats: [], brands: [], total: 0 })
const miotCat = ref('')
const miotBrand = ref('')
const miotQ = ref('')
const miotPage = ref(1)
const miotItems = ref([])
const miotTotal = ref(0)
const miotBusy = ref(false)
const MIOT_PAGE_SIZE = 60
const ICONBASE = 'http://' + HOST + ':9002/'
const DEVTYPES = ['手机', '电脑', '摄像头', '智能家居', '其他']

const orderMap = ref({})
function captureOrder() {
  const m = {}
  const list = clients.value.slice().sort((a, b) => (b.online ? 1 : 0) - (a.online ? 1 : 0) || ((b.rate_up + b.rate_down) - (a.rate_up + a.rate_down)))
  list.forEach((c, i) => { m[c.ip] = i })
  orderMap.value = m
}
const devList = computed(() => {
  const q = devQuery.value.trim().toLowerCase()
  const seq = orderMap.value
  const f = devFilter.value
  const ipq = devIpQ.value.trim()
  const appq = devAppQ.value.trim().toLowerCase()
  const upMin = Number(devUpMin.value) || 0 // KB/s
  const downMin = Number(devDownMin.value) || 0
  const connMin = Number(devConnMin.value) || 0
  const access = devAccess.value
  const net = devNet.value
  const st = devState.value
  const list = clients.value.filter(c => {
    if (f === 'online' && !c.online) return false
    if (f === 'offline' && c.online) return false
    if (DEVTYPES.includes(f) && devType(c) !== f) return false
    if (st === 'online' && !c.online) return false
    if (st === 'offline' && c.online) return false
    if (ipq && !String(c.ip || '').includes(ipq)) return false
    if (net !== 'all' && devNetKind(c) !== net) return false
    if (access !== 'all') { const has = !!lastSeen.value[c.ip]; if (access === 'has' && !has) return false; if (access === 'none' && has) return false }
    if (appq && !devAppText(c).toLowerCase().includes(appq)) return false
    if (upMin > 0 && (Number(c.rate_up) / 1024) < upMin) return false
    if (downMin > 0 && (Number(c.rate_down) / 1024) < downMin) return false
    if (connMin > 0 && devConnCount(c) < connMin) return false
    if (!q) return true
    return name(c).toLowerCase().includes(q) || c.ip.includes(q) || (c.mac || '').toLowerCase().includes(q)
  }).slice()
  const k = devSortKey.value
  if (!k) return list.sort((a, b) => (seq[a.ip] ?? 999) - (seq[b.ip] ?? 999) || name(a).localeCompare(name(b)))
  const dir = devSortDir.value === 'asc' ? 1 : -1
  return list.sort((a, b) => {
    let r = 0
    if (k === 'name') r = name(a).localeCompare(name(b), 'zh')
    else if (k === 'ip') r = devIpNum(a.ip) - devIpNum(b.ip)
    else if (k === 'up') r = (Number(a.rate_up) || 0) - (Number(b.rate_up) || 0)
    else if (k === 'down') r = (Number(a.rate_down) || 0) - (Number(b.rate_down) || 0)
    else if (k === 'conns') r = devConnCount(a) - devConnCount(b)
    else if (k === 'app') r = devAppBytes(a) - devAppBytes(b)
    else if (k === 'access') r = (lastSeen.value[a.ip] || '').localeCompare(lastSeen.value[b.ip] || '')
    else if (k === 'net') r = devNetRank(a) - devNetRank(b)
    else if (k === 'status') r = (a.online ? 1 : 0) - (b.online ? 1 : 0)
    return dir * r || name(a).localeCompare(name(b), 'zh')
  })
})
const lastSeen = computed(() => {
  const m = {}
  for (const e of actRows.value) {
    if (!e.client) continue
    m[e.client] = m[e.client] || (e.question && e.question.name) || ''
  }
  return m
})

function stopSessTimer() {
  if (sessTimer) { clearInterval(sessTimer); sessTimer = null }
}
function closeDetail() {
  devDetail.value = null
  stopSessTimer()
  sessSeq++
}
async function loadSessions(day) {
  const d = devDetail.value
  if (!d || !d.row) return
  const ip = d.row.ip
  const useDay = day || sessDay.value || ''
  const seq = ++sessSeq
  sessLoading.value = true
  sessErr.value = ''
  try {
    const r = await qcg('/sessions?ip=' + encodeURIComponent(ip) + (useDay ? '&day=' + encodeURIComponent(useDay) : ''), 30000)
    if (seq !== sessSeq || !devDetail.value || devDetail.value.row.ip !== ip) return
    if (r && r.ok) {
      if (Array.isArray(r.days) && r.days.length) {
        sessDays.value = r.days
        const today = r.days[r.days.length - 1]
        if (!sessDay.value || !r.days.includes(sessDay.value)) sessDay.value = today
      }
      sessRows.value = Array.isArray(r.sessions) ? r.sessions : []
      sessTotal.value = Number(r.total) || 0
    } else {
      sessErr.value = (r && r.msg) || '加载失败'
    }
  } catch (e) {
    if (seq === sessSeq) sessErr.value = e.message || '加载失败'
  } finally {
    if (seq === sessSeq) sessLoading.value = false
  }
}
function pickSessDay(day) {
  if (sessDay.value === day) return
  sessDay.value = day
  sessRows.value = []
  sessTotal.value = 0
  loadSessions(day)
}
function startSessTimer() {
  stopSessTimer()
  sessTimer = setInterval(() => {
    if (!behActive || document.hidden) return
    const d = devDetail.value
    if (!d || !d.row) return
    const today = sessDays.value[sessDays.value.length - 1] || ''
    if (!sessDay.value || sessDay.value === today) loadSessions(today)
  }, 10000)
}
function fmtClock(ts) {
  const d = new Date((Number(ts) || 0) * 1000)
  const p = n => String(n).padStart(2, '0')
  return p(d.getHours()) + ':' + p(d.getMinutes())
}
function durText(sec) {
  sec = Math.max(0, Number(sec) || 0)
  if (sec < 60) return '不足 1 分钟'
  const m = Math.floor(sec / 60)
  if (m < 60) return m + ' 分钟'
  const h = Math.floor(m / 60), r = m % 60
  return h + ' 小时' + (r ? ' ' + r + ' 分钟' : '')
}
function sessStatus(r) {
  const s = Number(r[2]) || 0, e = Number(r[3]) || 0
  if (r[4]) return '访问中 · 已 ' + durText(Math.floor(Date.now() / 1000) - s)
  return '已结束 · 持续 ' + durText(e - s)
}
function sessApp(r) {
  return appOfVisitRow(appIndex.value, r[0] || '', r[1] || '') || null
}
function sessName(r) {
  const a = sessApp(r)
  if (a && a.name) return a.name
  const e = etld(r[0] || '')
  return siteTitles.value[e] || e || r[0] || '—'
}
function sessLogo(r) {
  const a = sessApp(r)
  if (a) {
    const iu = iconUrlOf(a.id, a)
    if (iu) return iu
  }
  const fv = favUrl(r[0] || '')
  return (fv && !favIconErr.value[fv]) ? fv : ''
}
function sessLogoErr(r) {
  const a = sessApp(r)
  if (a && a.icon) { badIcons.value = { ...badIcons.value, [a.icon]: true }; return }
  onSiteFavErr(favUrl(r[0] || ''))
}
function dayLabel(d, i, n) {
  const md = d.slice(4, 6) + '-' + d.slice(6, 8)
  if (i === n - 1) return '今天 ' + md
  if (i === n - 2) return '昨天 ' + md
  return md
}
async function openDetail(c) {
  stopSessTimer()
  sessSeq++
  sessDay.value = ''
  sessDays.value = []
  sessRows.value = []
  sessTotal.value = 0
  sessErr.value = ''
  devDetail.value = { row: c, loading: true, apps: [], sites: [] }
  loadSessions('')
  startSessTimer()
  try {
    const d = await qcg('/activity?ip=' + encodeURIComponent(c.ip) + '&limit=150', 15000)
    const rows = (d && d.data) || []
    const appHit = {}, siteHit = {}
    for (const e of rows) {
      const n = (e.question && e.question.name) || ''
      if (!n) continue
      siteHit[n] = (siteHit[n] || 0) + 1
      const a = domainAppName(n)
      if (a) appHit[a] = (appHit[a] || 0) + 1
    }
    devDetail.value = {
      row: c, loading: false,
      apps: Object.keys(appHit).map(k => ({ name: k, n: appHit[k] })).sort((x, y) => y.n - x.n).slice(0, 8),
      sites: Object.keys(siteHit).map(k => ({ name: k, n: siteHit[k], fav: favUrl(k) })).sort((x, y) => y.n - x.n).slice(0, 40)
    }
  } catch (e) {
    devDetail.value = { row: c, loading: false, apps: [], sites: [], error: e.message }
  }
}

function domainAppName(name) {
  if (!name || isBackground(name)) return ''
  const a = appOfHost(appIndex.value, name)
  return a ? a.name : ''
}
function ipName(ip) {
  const c = (clients.value || []).find(x => x.ip === ip)
  return c ? name(c) : (ip || '—')
}
function domainAppId(name) {
  if (!name || isBackground(name)) return ''
  const a = appOfHost(appIndex.value, name)
  return a ? a.id : ''
}

const PALETTE = ['#F5A524', '#6EA8FE', '#3DD68C', '#F0584A', '#B794F6', '#4FD1C5', '#E2B93B']
// 应用分布：优先 Clash 真实流量（字节），拿不到再退回 DNS 次数
const appTraffic = computed(() => {
  if (visitRows.value.length) {
    const m = {}
    for (const r of visitRows.value) {
      const host = r[1]
      const b = Number(r[2]) || 0
      const aid = r[5] || ''
      if (!host || !b || (!aid && isBackground(host))) continue
      const a = appOfVisitRow(appIndex.value, host, aid)
      const key = a ? ('a:' + a.id) : ('d:' + host)
      const nm = a ? a.name : host
      const e = m[key] || (m[key] = { name: nm, v: 0 })
      e.v += b
    }
    const list = Object.keys(m).map(k => m[k]).sort((x, y) => y.v - x.v)
    if (list.length) return { list, bytes: true }
  }
  const m = {}
  for (const e of actRows.value) {
    const n = domainAppName((e.question || {}).name)
    if (n) m[n] = (m[n] || 0) + 1
  }
  return { list: Object.keys(m).map(k => ({ name: k, v: m[k] })).sort((x, y) => y.v - x.v), bytes: false }
})
const appCounts = computed(() => appTraffic.value.list)
const donut = computed(() => {
  const top = appCounts.value.slice(0, 6)
  let parts = top.slice()
  const rest = appCounts.value.slice(6).reduce((s, x) => s + x.v, 0)
  if (rest > 0) parts.push({ name: '其他', v: rest })
  const total = parts.reduce((s, x) => s + x.v, 0) || 1
  let acc = 0
  const items = parts.map((x, i) => {
    const from = acc
    acc += (x.v / total) * 100
    return { name: x.name, v: x.v, pct: Math.round((x.v / total) * 100), color: PALETTE[i % PALETTE.length], from, to: acc }
  })
  return { items, total: parts.reduce((s, x) => s + x.v, 0), gradient: items.map(x => x.color + ' ' + x.from.toFixed(1) + '% ' + x.to.toFixed(1) + '%').join(', ') }
})
const blockedRows = computed(() => actRows.value.filter(isBlocked).length)
const top8 = computed(() => clients.value.slice().sort((a, b) => (b.today_up + b.today_down) - (a.today_up + a.today_down)).slice(0, 8))
const maxTop = computed(() => Math.max(1, ...top8.value.map(c => (c.today_up || 0) + (c.today_down || 0))))
const deviceSum = computed(() => clients.value.reduce((s, c) => s + (c.today_up || 0) + (c.today_down || 0), 0))
// WAN 总量与终端侧统计的差额（路由器自身、IPTV、未匹配流量）
const unaccounted = computed(() => (wan.value ? Math.max(0, todayDown.value + todayUp.value - deviceSum.value) : 0))
// 终端实时表：筛选（名称/IP/MAC + 状态）与点表头升/降序排序
const liveQ = ref('')
const liveState = ref('all')
const liveSort = ref('rate:desc')
function ipNum(ip) {
  const p = String(ip || '').split('.').map(x => Number(x) || 0)
  let n = 0
  for (let i = 0; i < 4; i++) n = n * 256 + (p[i] || 0)
  return n
}
function liveVal(c, key) {
  if (key === 'name') return name(c)
  if (key === 'ip') return ipNum(c.ip)
  if (key === 'up') return Number(c.rate_up) || 0
  if (key === 'down') return Number(c.rate_down) || 0
  if (key === 'today') return (Number(c.today_up) || 0) + (Number(c.today_down) || 0)
  if (key === 'state') return c.blocked ? 1 : (c.online ? 0 : 2)
  return 0
}
function toggleLiveSort(key) {
  const [k, d] = liveSort.value.split(':')
  if (k === key) liveSort.value = key + ':' + (d === 'desc' ? 'asc' : 'desc')
  else liveSort.value = key + (key === 'name' || key === 'ip' || key === 'state' ? ':asc' : ':desc')
}
function liveSortArrow(key) {
  const [k, d] = liveSort.value.split(':')
  return k === key ? (d === 'desc' ? ' ↓' : ' ↑') : ''
}
const liveFiltered = computed(() => {
  const q = liveQ.value.trim().toLowerCase()
  return clients.value.filter(c => {
    if (liveState.value === 'online' && !c.online) return false
    if (liveState.value === 'offline' && c.online) return false
    if (liveState.value === 'blocked' && !c.blocked) return false
    if (q) {
      const hay = (name(c) + ' ' + (c.ip || '') + ' ' + (c.mac || '')).toLowerCase()
      if (!hay.includes(q)) return false
    }
    return true
  })
})
const liveTable = computed(() => {
  const [key, dir] = liveSort.value.split(':')
  const arr = liveFiltered.value.slice()
  arr.sort((a, b) => {
    const va = liveVal(a, key)
    const vb = liveVal(b, key)
    let r = (typeof va === 'string') ? va.localeCompare(String(vb), 'zh-CN') : (va - vb)
    if (r !== 0) return dir === 'desc' ? -r : r
    return ((Number(b.rate_up) || 0) + (Number(b.rate_down) || 0)) - ((Number(a.rate_up) || 0) + (Number(a.rate_down) || 0))
  })
  return arr
})
const anomalies = computed(() => {
  const out = []
  const ports = (conn.value && conn.value.dports || []).slice(0, 3)
  for (const p of ports) out.push('端口 ' + p[0] + ' 有 ' + p[1] + ' 个连接')
  out.push('最近 ' + actRows.value.length + ' 条记录中有 ' + blockedRows.value + ' 条被拦截')
  const heavy = clients.value.filter(c => (c.today_up + c.today_down) > 100 * 1048576)
  if (heavy.length) out.push(heavy.length + ' 台终端今日流量超过 100 MB')
  const blocked = clients.value.filter(c => c.blocked).length
  if (blocked) out.push(blocked + ' 台终端处于拉黑状态')
  return out
})

async function loadPolicies() {
  try { const d = await qcg('/policy?action=list'); policies.value = Array.isArray(d) ? d : [] } catch (e) { error.value = e.message }
}
async function loadApps() {
  try {
    const d = await qcg('/apps', 30000)
    apps.value = Array.isArray(d) ? d : []
    if (apps.value.length) { appsIdx.value = apps.value; saveAppCache(apps.value) }
  } catch (e) { if (e.message !== 'dropped') error.value = e.message }
}

function toggleArr(list, v) {
  const i = list.indexOf(v)
  if (i >= 0) list.splice(i, 1)
  else list.push(v)
}

async function savePolicy() {
  const f = form.value
  if (!f.name.trim()) { error.value = '请填写规则名称'; return }
  saving.value = true
  error.value = ''
  try {
    const days = f.days.length === 7 || f.days.length === 0 ? 'ALL' : f.days.join(',')
    const qs = new URLSearchParams({
      action: 'save', id: '', name: f.name.trim(), type: f.type,
      users: f.users.join(','), apps: f.apps.join(','), sites: f.sites.trim(),
      windows: f.start + '-' + f.end, days
    })
    const saved = await qcg('/policy?' + qs.toString(), 15000, 'POST')
    toast.value = (saved && saved.ok) ? '已保存：' + (saved.id || '') : '保存返回异常'
    form.value = { name: '', type: 'block', users: [], apps: [], sites: '', start: '00:00', end: '23:59', days: [] }
    await loadPolicies()
  } catch (e) { toast.value = '保存失败：' + e.message } finally { saving.value = false }
}
async function deletePolicy(p) {
  if (!window.confirm('删除规则「' + p.name + '」？不可恢复。')) return
  try { await qcg('/policy?action=del&id=' + encodeURIComponent(p.id), 15000, 'POST'); await loadPolicies() } catch (e) { error.value = e.message }
}

async function loadIconStatus() {
  try { iconStatus.value = await qcg('/iconfetch?action=status', 30000) } catch (e) { }
  try { const s = await qcg('/iconsrc', 20000); iconSrc.value = (s && s.src) || {} } catch (e) { }
}

const SRC_NAMES = { itunes: 'App Store', yyb: '应用宝', play: 'Play', fav: '官网图标', site: '官网图标', manual: '手动', search: '旧索引' }
function srcOf(id) { return SRC_NAMES[iconSrc.value[id]] || '' }
function iconUrlOf(id, a) {
  const iid = (a && a.icon) || ''
  const useId = a ? iid : id
  if (!useId || badIcons.value[useId]) return ''
  const v = (a && a.iv) || iconVer.value[id] || ''
  return ICON + useId + '.png' + (v ? '?v=' + v : '')
}
const favIconErr = ref({})
// 正在访问标签图标：有 App 官方图标用 App 图标；未归类域名或 site_/svc_ 服务卡允许用该站自身 favicon 兜底；失败再退回首字圆标
function appIconSrc(a) {
  const iid = (a && a.icon) || ''
  if (iid && !badIcons.value[iid]) {
    const iv = (a && a.iv) || ''
    return ICON + iid + '.png' + (iv ? '?v=' + iv : '')
  }
  const fv = (a && a.fav) || ''
  if (fv && !favIconErr.value[fv]) return fv
  return ''
}
function onAppImgErr(a) {
  const cur = appIconSrc(a)
  const iid = (a && a.icon) || ''
  if (iid && cur.indexOf('/icons/') >= 0) {
    badIcons.value = { ...badIcons.value, [iid]: true }
  } else if (a && a.fav) {
    favIconErr.value = { ...favIconErr.value, [a.fav]: true }
  }
}
function tagFav(a) { return (a && a.fav) || '' }
function onSiteFavErr(f) { if (f) favIconErr.value = { ...favIconErr.value, [f]: true } }
function scanIconUrl(it) {
  if (!it || !it.icon || scanImgErr.value[it.pkg]) return ''
  return it.icon
}
function onScanImgErr(it) {
  if (it && it.pkg) scanImgErr.value = { ...scanImgErr.value, [it.pkg]: true }
}
const srcStats = computed(() => {
  const m = { itunes: 0, yyb: 0, play: 0 }
  for (const k in iconSrc.value) { const v = iconSrc.value[k]; if (m[v] !== undefined) m[v]++ }
  return m
})
async function toggleIconAuto() {
  const on = iconStatus.value && iconStatus.value.auto ? 0 : 1
  try { await qcg('/iconfetch?action=auto&on=' + on, 15000); await loadIconStatus() } catch (e) { }
}
async function fetchIcons() {
  iconBusy.value = 'batch'
  try {
    await qcg('/iconfetch?limit=8&sync=1', 120000)
    await loadIconStatus(); await loadApps()
  } catch (e) { error.value = '图标补齐失败：' + e.message } finally { iconBusy.value = '' }
}
async function changeAppCat(a, val) {
  if (!val || val === a.cat || catSaving.value) return
  catSaving.value = a.id
  try {
    const r = await qcg('/apps?action=setcat&id=' + encodeURIComponent(a.id) + '&cat=' + encodeURIComponent(val), 15000, 'POST')
    if (r && r.ok) { a.cat = val; toast.value = '已把「' + a.name + '」改为「' + val + '」（已人工锁定，自动校准不会改回）' }
    else toast.value = '改分类失败：' + ((r && r.msg) || '未知错误')
  } catch (e) { toast.value = '改分类失败：' + e.message } finally { catSaving.value = '' }
}
async function refetchOneIcon(a) {
  if (iconOneBusy.value) return
  iconOneBusy.value = a.id
  try {
    const r = await qcg('/iconfetch?action=one&force=1&id=' + encodeURIComponent(a.id), 60000)
    iconVer.value = { ...iconVer.value, [a.id]: Date.now() }
    badIcons.value = {}
    await loadIconStatus(); await loadApps()
    toast.value = (r && r.ok) ? ('已按包名重拉「' + a.name + '」的图标（来源：' + (SRC_NAMES[r.src] || r.src) + '）') : ('未能找到「' + a.name + '」的精确商店图标，已保留原图')
  } catch (e) { toast.value = '重拉失败：' + e.message } finally { iconOneBusy.value = '' }
}
async function startIconFix() {
  iconBusy.value = 'fix'
  try {
    await qcg('/iconfetch?action=fix', 15000, 'POST')
    await loadIconStatus()
    toast.value = '已启动「后台补缺缺失图标」：只给没有图标的卡补官方图标（含服务卡），绝不覆盖已有好图标；少数官网关停/商店下架的应用会保持干净首字圆标'
  } catch (e) { toast.value = '启动失败：' + e.message } finally { iconBusy.value = '' }
}
let iconFixTimer = null
onMounted(() => {
  iconFixTimer = setInterval(() => {
    if (!behActive || document.hidden || tab.value !== 'apps') return
    if (iconStatus.value && iconStatus.value.fixRunning) loadIconStatus().then(() => loadApps())
    else loadIconStatus()
  }, 6000)
})
onUnmounted(() => { if (iconFixTimer) clearInterval(iconFixTimer) })

watch(scanSrc, v => {
  scanMode.value = v === 'yyb' ? 'hot' : 'hot'
  scanItems.value = []
  scanSel.value = {}
  scanMsg.value = ''
  scanPage.value = 1
  scanImgErr.value = {}
})
watch(scanLimit, () => { if (scanItems.value.length) scanSearch() })
watch(scanHideHave, () => { scanPage.value = 1 })

// —— 网站访问子模块 ——
const adaptRunning = computed(() => (iconStatus.value && iconStatus.value.adapt && iconStatus.value.adapt.running) || [])
const adaptRecent = computed(() => (iconStatus.value && iconStatus.value.adapt && iconStatus.value.adapt.recent) || [])
const autoStateText = computed(() => {
  const s = iconStatus.value && iconStatus.value.autoLastState
  return ({ running: '正在自动补缺', interrupted: '上次运行被中断', ok: '上次运行正常', stale: '超过 15 分钟未运行', none: '尚未运行过' })[s] || '—'
})
const autoStateCls = computed(() => {
  const s = iconStatus.value && iconStatus.value.autoLastState
  if (s === 'ok') return 'bg-ok/15 text-ok'
  if (s === 'running') return 'bg-info/15 text-info'
  if (s === 'none') return 'bg-raised text-faint'
  return 'bg-danger/15 text-danger'
})
async function loadSites() {
  const seq = ++siteSeq
  siteLoading.value = true
  siteErr.value = ''
  try {
    const ip = siteIp.value
    const r = await qcg('/sites' + (ip ? '?ip=' + encodeURIComponent(ip) : ''), 30000)
    if (seq !== siteSeq) return
    if (r && r.ok) {
      siteDays.value = Array.isArray(r.days) ? r.days : []
      siteNow.value = Number(r.now) || 0
      siteTotal.value = Number(r.total) || 0
      siteRows.value = (Array.isArray(r.sites) ? r.sites : []).map(x => ({
        host: String(x[0] || ''), aid: String(x[1] || ''),
        count: Number(x[2]) || 0, first: Number(x[3]) || 0, last: Number(x[4]) || 0,
        active: Number(x[5]) || 0, bytes: Number(x[6]) || 0, ips: String(x[7] || '')
      }))
      siteByIp.value = (Array.isArray(r.byip) ? r.byip : []).map(x => ({
        ip: String(x[0] || ''), host: String(x[1] || ''), aid: String(x[2] || ''),
        count: Number(x[3]) || 0, first: Number(x[4]) || 0, last: Number(x[5]) || 0,
        active: Number(x[6]) || 0, bytes: Number(x[7]) || 0
      }))
      loadSiteTitles()
    } else {
      siteErr.value = (r && r.msg) || '加载失败'
    }
  } catch (e) {
    if (seq === siteSeq) siteErr.value = e.message || '加载失败'
  } finally {
    if (seq === siteSeq) siteLoading.value = false
  }
}
// 未归类网站的「网站名」：读 /sitename 的缓存（icon_auto.sh 预热抓网页 <title>），没有先用 etld 显示
async function loadSiteTitles() {
  if (siteTitleBusy) return
  const need = []
  const seen = siteTitleTried.value
  const collect = (host, aid) => {
    const e = etld(host || '')
    if (!e || e.indexOf('.') < 0) return
    if (siteTitles.value[e] || seen[e]) return
    if (appOfVisitRow(appIndex.value, host, aid || '')) return
    seen[e] = true
    need.push(e)
  }
  for (const s of siteRows.value) collect(s.host, s.aid)
  for (const r of siteByIp.value) collect(r.host, r.aid)
  if (!need.length) return
  siteTitleBusy = true
  try {
    // 一次批量请求（≤200 个 etld），替代几十个并发小 CGI：省 uhttpd 槽位与路由器 CPU
    const batch = need.slice(0, 200)
    try {
      const r = await qcg('/sitename?list=' + encodeURIComponent(batch.join(',')), 8000)
      if (r && r.ok && r.names) siteTitles.value = { ...siteTitles.value, ...r.names }
    } catch (err) { }
  } finally {
    siteTitleBusy = false
  }
}
function siteApp(s) {
  return appOfVisitRow(appIndex.value, s.host, s.aid || '') || null
}
function siteNameOf(aid, host) {
  const a = appOfVisitRow(appIndex.value, host || '', aid || '')
  if (a) return a.name
  const e = etld(host || '')
  return siteTitles.value[e] || e || (host || '—')
}
function siteLogo(s) {
  const a = siteApp(s)
  if (a) {
    const iu = iconUrlOf(a.id, a)
    if (iu) return iu
  }
  const fv = favUrl(s.host)
  return (fv && !favIconErr.value[fv]) ? fv : ''
}
function siteLogoErr(s) {
  const a = siteApp(s)
  if (a && a.icon) { badIcons.value = { ...badIcons.value, [a.icon]: true }; return }
  onSiteFavErr(favUrl(s.host))
}
// 上网记录（AdGuard 查询日志）域名图标：与「网站访问」同源（应用图标 / 官网 favicon）
function auditHost(e) { return (e && e.question && e.question.name) || '' }
function auditLogo(e) { return siteLogo({ host: auditHost(e) }) }
function auditLogoErr(e) { siteLogoErr({ host: auditHost(e) }) }
function termRows(g) { return siteOpen.value[g.ip] ? g.rows : g.rows.slice(0, 10) }
function fmtMd(ts) {
  if (!ts) return '—'
  const d = new Date((Number(ts) || 0) * 1000)
  const p = n => String(n).padStart(2, '0')
  return p(d.getMonth() + 1) + '-' + p(d.getDate()) + ' ' + p(d.getHours()) + ':' + p(d.getMinutes())
}
function sitesFromDetail() {
  const d = devDetail.value
  if (!d || !d.row) return
  siteIp.value = d.row.ip
  siteQ.value = ''
  siteView.value = 'term'
  closeDetail()
  tab.value = 'sites'
  loadSites()
}
function sitesFromRow(c) {
  if (!c) return
  siteIp.value = c.ip
  siteQ.value = ''
  siteView.value = 'term'
  tab.value = 'sites'
  loadSites()
}
function filterTerm(ip) {
  siteIp.value = ip
  siteView.value = 'term'
  loadSites()
}
function openDevByIp(ip) {
  let c = (clients.value || []).find(x => x.ip === ip)
  if (!c) c = { ip, mac: '', online: false, remark: ip }
  tab.value = 'devices'
  openDetail(c)
}

const scanFreshCount = computed(() => scanItems.value.filter(it => it.have !== 'yes').length)
const scanHaveCount = computed(() => scanItems.value.length - scanFreshCount.value)
const scanVisibleItems = computed(() => scanHideHave.value ? scanItems.value.filter(it => it.have !== 'yes') : scanItems.value)
const scanPages = computed(() => Math.max(1, Math.ceil(scanVisibleItems.value.length / scanPerPage.value)))
const scanPageItems = computed(() => {
  const p = Math.min(Math.max(1, scanPage.value), scanPages.value)
  return scanVisibleItems.value.slice((p - 1) * scanPerPage.value, p * scanPerPage.value)
})

async function scanSearch() {
  // 关键词模式但没输入：本次按热门列表模式请求
  const kw = scanQ.value.trim()
  const useKw = scanMode.value === 'kw' && !!kw
  const listMode = scanMode.value === 'kw' ? 'hot' : scanMode.value
  const pollSeq = ++scanPollSeq
  if (scanPollTimer) { clearTimeout(scanPollTimer); scanPollTimer = null }
  scanBusy.value = true
  scanItems.value = []
  scanSel.value = {}
  scanImgErr.value = {}
  scanPage.value = 1
  scanMsg.value = (scanMode.value === 'kw' && !kw) ? '未输入关键词，本次按热门模式搜索' : ''
  const t0 = Date.now()
  try {
    const qs = new URLSearchParams({ action: 'search', src: scanSrc.value, limit: String(scanLimit.value) })
    if (useKw) { qs.set('q', kw); qs.set('list', 'kw') } else { qs.set('list', listMode) }
    let d = await qcg('/appsearch?' + qs.toString(), 300000)
    // Play 全量在设备端后台搜刮（3~5 分钟），期间接口返回 pending，前端每 5 秒轮询同一 URL，命中缓存即返回列表
    let polls = 0
    while (d && d.pending && pollSeq === scanPollSeq && polls < 150) {
      scanMsg.value = d.msg || '正在后台搜刮 Google Play，完成后自动显示…'
      scanBusy.value = true
      await new Promise(resolve => { scanPollTimer = setTimeout(resolve, 5000) })
      if (pollSeq !== scanPollSeq) return
      d = await qcg('/appsearch?' + qs.toString(), 60000)
      polls++
    }
    if (pollSeq !== scanPollSeq) return
    if (d && d.ok === false) { scanMsg.value = d.msg || '搜索失败'; return }
    const items = (d && d.items) || []
    scanItems.value = items
    const secs = ((Date.now() - t0) / 1000).toFixed(1)
    const fresh = items.filter(it => it.have !== 'yes').length
    if (!items.length) {
      scanMsg.value = '没有找到应用（耗时 ' + secs + 's）'
    } else {
      scanMsg.value = '共找到 ' + items.length + ' 个应用：新应用 ' + fresh + ' 个、已收录 ' + (items.length - fresh) + ' 个'
        + (scanHideHave.value ? '（已自动隐藏已收录项）' : '') + '，耗时 ' + secs + 's'
    }
  } catch (e) {
    scanMsg.value = '搜索失败：' + e.message
  } finally { scanBusy.value = false }
}

function scanToggle(it) {
  if (!it || it.have === 'yes') return
  const k = it.pkg
  if (scanSel.value[k]) delete scanSel.value[k]
  else scanSel.value[k] = it
  scanSel.value = { ...scanSel.value }
}

function scanTogglePage(on) {
  const m = { ...scanSel.value }
  for (const it of scanPageItems.value) {
    if (it.have === 'yes') continue
    if (on) m[it.pkg] = it
    else delete m[it.pkg]
  }
  scanSel.value = m
}

function scanToggleAllFresh(on) {
  if (!on) { scanSel.value = {}; return }
  const fresh = scanItems.value.filter(it => it.have !== 'yes')
  if (fresh.length > 300 && !window.confirm('将勾选全部 ' + fresh.length + ' 个未收录应用并加入特征库（图标在后台按包名自动拉取），确认全选？')) return
  const m = {}
  for (const it of fresh) m[it.pkg] = it
  scanSel.value = m
}

const scanSelCount = computed(() => Object.keys(scanSel.value).length)

async function scanImport() {
  const list = Object.values(scanSel.value).filter(it => it.have !== 'yes')
  if (!list.length) { scanMsg.value = '请先勾选要导入的新应用'; return }
  const cats = Array.from(new Set(list.map(x => x.cat || '工具'))).join(' / ')
  if (!window.confirm('把勾选的 ' + list.length + ' 个应用导入特征库？\n\n分类：' + cats + '\n图标：自动从商店下载')) return
  scanBusy.value = true
  // uhttpd 对 URL 长度有限制，改为 POST body + 分批（后端单进程原子入库、图标后台队列拉取，单批毫秒级返回）
  const BATCH = 60
  let processed = 0
  let addedTotal = 0
  let skippedTotal = 0
  const okPkgs = {}
  try {
    for (let i = 0; i < list.length; i += BATCH) {
      const chunk = list.slice(i, i + BATCH)
      const items = chunk.map(x => [x.pkg, (x.name || '').replace(/[;=|]/g, ' ').trim(), x.cat || '工具', x.icon || ''].join('=')).join(';')
      const body = 'action=import&items=' + encodeURIComponent(items)
      const d = await qcg('/appsearch', 60000, 'POST', body)
      if (!d || d.ok !== true) throw new Error((d && d.msg) || '返回异常')
      processed += chunk.length
      addedTotal += (Number(d.added) || 0)
      skippedTotal += (Number(d.skipped) || 0)
      for (const x of chunk) okPkgs[x.pkg] = true
      // 已导入的项立即标记已收录（默认开着「隐藏已收录」，会马上从列表消失，不再碍事）
      scanItems.value = scanItems.value.map(s => okPkgs[s.pkg] ? { ...s, have: 'yes', hit: s.name } : s)
      const sel = { ...scanSel.value }
      for (const x of chunk) delete sel[x.pkg]
      scanSel.value = sel
      scanMsg.value = '正在录入 ' + processed + '/' + list.length + '（新增 ' + addedTotal + '）…'
    }
    scanMsg.value = '导入完成：新增 ' + addedTotal + ' 个应用' + (skippedTotal ? '，跳过已收录 ' + skippedTotal + ' 个' : '') + '。官方图标正在后台按包名逐个拉取，下面每 4 秒自动刷新一次。'
    scanSel.value = {}
    await loadApps(); await loadIconStatus()
    for (let k = 0; k < 8; k++) {
      await new Promise(r => setTimeout(r, 4000))
      await loadApps(); await loadIconStatus()
    }
    scanMsg.value = '导入完成：新增 ' + addedTotal + ' 个应用' + (skippedTotal ? '，跳过已收录 ' + skippedTotal + ' 个' : '') + '（官方图标后台拉取完成一轮，未拉到的可用「一键补缺」继续补）'
  } catch (e) {
    scanMsg.value = '导入中断（已处理 ' + processed + '/' + list.length + '，新增 ' + addedTotal + '）：' + e.message
    await loadApps(); await loadIconStatus()
  } finally { scanBusy.value = false }
}

async function addApp() {
  const a = newApp.value
  if (!a.name.trim() || !a.domains.trim()) { error.value = '请填写名称和域名'; return }
  try {
    const qs = new URLSearchParams({ action: 'add', name: a.name.trim(), pkg: a.pkg.trim(), domains: a.domains.trim() })
    const added = await qcg('/apps?' + qs.toString(), 15000, 'POST')
    newApp.value = { name: '', pkg: '', domains: '' }
    await loadApps()
    // 新特征自动去 App Store / Google Play 搜图标
    if (added && added.id) {
      try { await qcg('/iconfetch?action=one&id=' + encodeURIComponent(added.id), 30000) } catch (e) { }
      await loadIconStatus()
    }
  } catch (e) { error.value = '新增失败：' + e.message }
}
async function deleteApp(a) {
  if (!window.confirm('删除特征「' + a.name + '」？不可恢复。')) return
  try { await qcg('/apps?action=del&id=' + encodeURIComponent(a.id), 15000, 'POST'); await loadApps() } catch (e) { error.value = e.message }
}

const DAYS = ['一', '二', '三', '四', '五', '六', '日']
const cats = computed(() => {
  const q = appQuery.value.trim().toLowerCase()
  const map = {}
  for (const a of apps.value) {
    if (catFilter.value !== '全部' && a.cat !== catFilter.value) continue
    if (q && !(a.name.toLowerCase().includes(q) || (a.pkg || '').toLowerCase().includes(q) || (a.domains || []).some(d => d.toLowerCase().includes(q)))) continue
    ;(map[a.cat] = map[a.cat] || []).push(a)
  }
  const order = APP_CATS
  return Object.keys(map).sort((x, y) => {
    const ix = order.indexOf(x), iy = order.indexOf(y)
    return (ix < 0 ? 99 : ix) - (iy < 0 ? 99 : iy) || x.localeCompare(y, 'zh')
  }).map(k => ({ name: k, list: map[k] }))
})
// 规则添加页签的应用选择：与特征库同一份 apps（全量，不截断 200 个）；user_ 开头的新增/导入特征排最前
const ruleAppList = computed(() => {
  const q = ruleAppQuery.value.trim().toLowerCase()
  const list = apps.value.filter(a => {
    if (!q) return true
    return (a.name || '').toLowerCase().includes(q) || (a.cat || '').toLowerCase().includes(q)
      || (a.pkg || '').toLowerCase().includes(q)
      || (a.domains || []).some(d => String(d).toLowerCase().includes(q))
  })
  const rank = x => ((x.id || '').indexOf('user_') === 0 ? 0 : 1)
  return list.slice().sort((a, b) => rank(a) - rank(b))
})
const ruleAppNew = computed(() => ruleAppList.value.filter(a => (a.id || '').indexOf('user_') === 0).length)
const ruleAppShown = computed(() => (ruleAppShowAll.value || ruleAppQuery.value.trim()) ? ruleAppList.value : ruleAppList.value.slice(0, 300))

async function toggleBlock(c) {
  const act = c.blocked ? 'unblock' : 'block'
  const label = name(c)
  if (!window.confirm(c.blocked ? '恢复「' + label + '」的联网权限？' : '断网「' + label + '」？该设备会立即断网（含走 Clash 代理的流量）。')) return
  qosBusy.value = c.ip
  try {
    await qosCall(act, { ip: c.ip }, false)
  } finally { qosBusy.value = '' }
}

// ===== 终端网络管控：断网 / 一键限速 / 自定义限速 / 智能限速 =====
const qosState = ref({ preset: { onekey_up: 1000, onekey_down: 2000, smart_down: 200000, smart_up: 50000, smart: 0 }, limits: [] })
const qosBusy = ref('')
const selIps = ref({})
const presetUp = ref(1000)
const presetDown = ref(2000)
const smartDownM = ref(200)
const smartUpM = ref(50)
const presetSynced = ref(false)
const limitModal = ref(null)
const customUpK = ref(1024)
const customDownK = ref(2048)

function kbpsLabel(k) {
  k = Number(k) || 0
  if (k <= 0) return '不限'
  if (k >= 1000) return (k / 1000).toFixed(k % 1000 === 0 ? 0 : 1) + 'M'
  return k + 'K'
}
function limitTagText(tag) {
  return tag === 'onekey' ? '一键' : (tag === 'smart' ? '智能' : '自定义')
}
async function qosCall(action, params, reload = true) {
  const qs = new URLSearchParams({ action })
  for (const k of Object.keys(params || {})) qs.set(k, String(params[k]))
  const d = await qcg('/qos?' + qs.toString(), 60000, 'POST')
  if (d && d.ok === false) throw new Error(d.msg || '操作失败')
  if (reload) { await loadQos(); await loadClients() }
  return d
}
async function loadQos() {
  try {
    const d = await qcg('/qos?action=status', 15000)
    if (d && d.ok) {
      qosState.value = d
      if (!presetSynced.value && d.preset) {
        presetUp.value = Number(d.preset.onekey_up) || 1000
        presetDown.value = Number(d.preset.onekey_down) || 2000
        smartDownM.value = Math.round((Number(d.preset.smart_down) || 200000) / 1000)
        smartUpM.value = Math.round((Number(d.preset.smart_up) || 50000) / 1000)
        presetSynced.value = true
      }
    }
  } catch (e) { }
}
const qosMap = computed(() => {
  const m = {}
  for (const it of (qosState.value.limits || [])) m[it.ip] = it
  return m
})
function qosOf(c) {
  const q = qosMap.value[c.ip]
  if (q) return q
  return { up_kbps: c.limit_up || 0, down_kbps: c.limit_down || 0, tag: c.limit_tag || '', blocked: !!c.blocked }
}
function hasLimit(c) {
  const q = qosOf(c)
  return q.up_kbps > 0 || q.down_kbps > 0
}
const smartOn = computed(() => Number(qosState.value.preset && qosState.value.preset.smart) === 1)
const devNetSummary = computed(() => {
  let blk = 0, lim = 0, ok1 = 0, smartN = 0
  for (const c of clients.value) {
    const q = qosOf(c)
    if (c.blocked || q.blocked) blk++
    if (q.up_kbps > 0 || q.down_kbps > 0) {
      lim++
      if (q.tag === 'onekey') ok1++
      if (q.tag === 'smart') smartN++
    }
  }
  return { blk, lim, ok1, smartN, sel: selIpCount.value }
})
const selIpCount = computed(() => Object.keys(selIps.value).filter(k => selIps.value[k]).length)
function toggleSel(ip, on) { selIps.value = { ...selIps.value, [ip]: !!on } }
function selectAllOnline(on) {
  const m = {}
  if (on) for (const c of clients.value) if (c.online) m[c.ip] = true
  selIps.value = m
}
function selectAllVisibleRows(on) {
  const m = {}
  if (on) for (const c of devList.value) m[c.ip] = true
  selIps.value = m
}

async function toggleNetFast(c) {
  const ip = c.ip
  qosBusy.value = ip
  try {
    if (c.blocked || qosOf(c).blocked) {
      await qosCall('unblock', { ip }, false)
      toast.value = '已恢复「' + name(c) + '」上网权限'
    } else {
      if (!window.confirm('确认断网「' + name(c) + '」（' + ip + '）？\n该设备所有外网访问会立即中断（含代理流量），点击「恢复」即可恢复。')) return
      await qosCall('block', { ip }, false)
      toast.value = '已断网「' + name(c) + '」'
    }
    await loadClients(); await loadQos()
  } catch (e) { toast.value = '操作失败：' + e.message } finally { qosBusy.value = '' }
}

async function applyOneKey(c) {
  qosBusy.value = c.ip
  try {
    if (qosOf(c).tag === 'onekey' && hasLimit(c)) {
      await qosCall('clear', { ip: c.ip }, false)
      toast.value = '已取消「' + name(c) + '」的一键限速'
    } else {
      await qosCall('onekey', { ip: c.ip }, false)
      toast.value = '已对「' + name(c) + '」应用一键限速：↑ ' + kbpsLabel(Number(presetUp.value)) + ' / ↓ ' + kbpsLabel(Number(presetDown.value))
    }
    await loadClients(); await loadQos()
  } catch (e) { toast.value = '一键限速失败：' + e.message } finally { qosBusy.value = '' }
}

async function savePresetAndOptionallyApply(applyMode) {
  qosBusy.value = 'preset'
  try {
    const u = Math.max(0, Number(presetUp.value) || 0), d = Math.max(0, Number(presetDown.value) || 0)
    await qosCall('preset', { up: u, down: d, smart_down: Math.round((Number(smartDownM.value) || 200) * 1000), smart_up: Math.round((Number(smartUpM.value) || 50) * 1000) }, false)
    if (applyMode === 'sel') {
      const ips = Object.keys(selIps.value).filter(k => selIps.value[k])
      if (!ips.length) { toast.value = '请先勾选要限速的终端（或点「保存档位」只保存档位）'; return }
      await qosCall('onekey_ips', { ips: ips.join(',') }, false)
      toast.value = '已对 ' + ips.length + ' 台选中终端应用一键限速（↑ ' + kbpsLabel(u) + ' / ↓ ' + kbpsLabel(d) + '）'
    } else if (applyMode === 'all') {
      await qosCall('onekey_all', {}, false)
      toast.value = '已对全部在线终端应用一键限速（↑ ' + kbpsLabel(u) + ' / ↓ ' + kbpsLabel(d) + '）'
    } else {
      toast.value = '一键限速档位已保存'
    }
    await loadClients(); await loadQos()
  } catch (e) { toast.value = '保存失败：' + e.message } finally { qosBusy.value = '' }
}

async function bulkNet(on) {
  const ips = Object.keys(selIps.value).filter(k => selIps.value[k])
  if (!ips.length) { toast.value = '请先勾选终端'; return }
  if (on && !window.confirm('确认对选中的 ' + ips.length + ' 台终端断网？')) return
  qosBusy.value = 'bulk'
  try {
    await qosCall('block_ips', { ips: ips.join(','), on: on ? 1 : 0 }, false)
    toast.value = on ? '已断网 ' + ips.length + ' 台选中终端' : '已恢复 ' + ips.length + ' 台选中终端上网'
    await loadClients(); await loadQos()
  } catch (e) { toast.value = '批量操作失败：' + e.message } finally { qosBusy.value = '' }
}

function openLimitModal(c) {
  const q = qosOf(c)
  customUpK.value = q.up_kbps || 1024
  customDownK.value = q.down_kbps || 2048
  limitModal.value = c
}
async function saveCustomLimit(upK, downK) {
  const c = limitModal.value
  if (!c) return
  qosBusy.value = c.ip
  try {
    const u = Math.max(0, Number(upK) || 0), d = Math.max(0, Number(downK) || 0)
    await qosCall('set', { ip: c.ip, up: u, down: d }, false)
    toast.value = u || d ? ('已设置「' + name(c) + '」限速：↑ ' + kbpsLabel(u) + ' / ↓ ' + kbpsLabel(d)) : ('已取消「' + name(c) + '」的限速')
    limitModal.value = null
    await loadClients(); await loadQos()
  } catch (e) { toast.value = '设置失败：' + e.message } finally { qosBusy.value = '' }
}
async function clearCustomLimit() { await saveCustomLimit(0, 0) }

async function toggleSmartQos() {
  qosBusy.value = 'smart'
  try {
    const next = smartOn.value ? 0 : 1
    const sd = Math.max(1000, Math.round((Number(smartDownM.value) || 200) * 1000))
    const su = Math.max(1000, Math.round((Number(smartUpM.value) || 50) * 1000))
    await qosCall('smart', { on: next, smart_down: sd, smart_up: su }, false)
    if (next === 0) {
      // 关闭智能限速同时清理智能生成的行（避免后台退出的最后一轮残留）
      await qosCall('apply', {}, false)
    }
    toast.value = next === 1 ? ('智能限速已开启（下行预算 ' + smartDownM.value + 'M / 上行预算 ' + smartUpM.value + 'M）') : '智能限速已关闭'
    await loadClients(); await loadQos()
  } catch (e) { toast.value = '智能限速操作失败：' + e.message } finally { qosBusy.value = '' }
}

async function resetAllLimits() {
  if (!window.confirm('确认取消全部终端限速（含一键限速、自定义限速与智能限速）？断网状态不受影响。')) return
  qosBusy.value = 'reset'
  try {
    await qosCall('reset', {}, false)
    toast.value = '已取消全部限速并关闭智能限速'
    await loadClients(); await loadQos()
  } catch (e) { toast.value = '操作失败：' + e.message } finally { qosBusy.value = '' }
}

const pageSize = computed(() => (isPhone.value ? 30 : 50))
const auditPages = computed(() => Math.max(1, Math.ceil(filtered.value.length / pageSize.value)))
const pagedAudit = computed(() => filtered.value.slice((auditPage.value - 1) * pageSize.value, auditPage.value * pageSize.value))

const filtered = computed(() => rows.value.filter(e => {
// 系统自动流量类域名（ipw.cn / icanhazip / ident.me / miwifi / fnnas ...）不是用户在访问，默认折叠
  if (hideBg.value && isBackground(e.question && e.question.name)) return false
  const blk = isBlocked(e)
  if (fStatus.value === 'blocked' && !blk) return false
  if (fStatus.value === 'allowed' && blk) return false
  return true
}))

const chart = computed(() => {
  const arr = samples.value.slice()
  while (arr.length < 60) arr.unshift([0, 0])
  const W = 800, H = 150, pad = 4
  const max = Math.max(1, ...arr.map(s => Math.max(s[0], s[1])))
  const pt = (idx) => arr.map((s, i) => {
    const x = pad + (W - pad * 2) * (i / (arr.length - 1))
    const y = H - pad - (s[idx] / max) * (H - pad * 2)
    return x.toFixed(1) + ',' + y.toFixed(1)
  }).join(' ')
  return { up: pt(0), down: pt(1), max }
})

function pad(n) { return String(n).padStart(2, '0') }

function startTimers() {
  stopTimers()
  behActive = true
  loadClients(); loadMetrics(); loadDevNames(); loadRemarks()
  if (tab.value === 'board') loadBoardExtra()
  if (tab.value === 'devices') loadQos()
  if (tab.value === 'sites') loadSites()
  timer = setInterval(() => { if (!document.hidden && tab.value === 'board') loadMetrics() }, 2000)
  timers.push(timer)
  timers.push(setInterval(() => { if (!document.hidden && tab.value === 'board') loadBoardExtra() }, 15000))
  timers.push(setInterval(() => { if (!document.hidden) loadDevNames() }, 300000))
  let tick5 = 0
  timers.push(setInterval(() => {
    if (document.hidden) return
    tick5 += 1
    if (tab.value === 'devices') { loadQos(); loadClients() }
    else if (tab.value === 'rules' || tab.value === 'audit' || tab.value === 'sites') { if (tick5 % 2 === 0) loadClients() }
  }, 5000))
  // 终端实时（看板）：ctmon 每 2 秒更新一次计数，前端同频拉 clients，上行/下行约 2 秒刷新一次
  timers.push(setInterval(() => { if (!document.hidden && tab.value === 'board') loadClients() }, 2000))
  timers.push(setInterval(() => { if (!document.hidden && tab.value === 'devices') loadDeviceApps() }, 60000))
  timers.push(setInterval(() => { if (!document.hidden && tab.value === 'sites') loadSites() }, 60000))
  timers.push(setInterval(() => { if (!document.hidden && tab.value === 'sites') loadFavFill() }, 3000))
  timers.push(setInterval(pollAudit, 5000))
}

function stopTimers() {
  behActive = false
  for (const t of timers) clearInterval(t)
  timers.length = 0
  if (timer) { clearInterval(timer); timer = null }
}

function onVisible() {
  if (!behActive) return
  if (document.visibilityState !== 'visible') return
  resetLocks()
  loadClients(); loadMetrics()
  if (tab.value === 'board') loadBoardExtra()
  if (tab.value === 'devices') loadQos()
  if (tab.value === 'sites') { loadSites(); loadFavFill() }
  if (tab.value === 'audit') pollAudit()
}

onMounted(() => {
  const coarse = window.matchMedia('(pointer: coarse)').matches
  isPhone.value = (coarse && window.innerWidth < 1024) || window.innerWidth < 768
  loadCustomIcons()
  startTimers()
  document.addEventListener('visibilitychange', onVisible)
})
onActivated(() => { startTimers() })
onDeactivated(() => { stopTimers() })
onUnmounted(() => {
  stopTimers()
  stopSessTimer()
  sessSeq++
  document.removeEventListener('visibilitychange', onVisible)
})
let behActive = false

watch([fIp, fQ, fStatus], () => { auditPage.value = 1 })
// 终端列表刷新后同步弹窗里的终端对象（断网/限速状态跟着最新数据走）
watch(clients, () => {
  const d = devDetail.value
  if (!d || !d.row) return
  const c = clients.value.find(x => x.ip === d.row.ip)
  if (c) d.row = c
})

watch(tab, v => {
  // 离开看板后丢掉排队的 metrics，别让 1 秒轮询把后面的大 CGI 挤超时
  if (v !== 'board') dropPending(k => k.indexOf('/metrics') === 0)
  if (v === 'board') { loadMetrics(); loadBoardExtra(); loadClients() }
  if (v === 'audit') { if (!rows.value.length) loadAudit(); else pollAudit() }
  if (v === 'flow') { if (!flow.value) loadFlow(); if (!wan.value) loadWan(); loadFlowDetail() }
  if (v === 'devices') {
    if (!appsIdx.value.length) loadApps()
    loadDeviceApps(); loadRemarks()
  }
  if (v === 'rules') { if (!policies.value.length) loadPolicies(); loadApps(); loadClients() }
  if (v === 'sites') { if (!appsIdx.value.length) loadApps(); loadSites(); loadFavFill() }
  if (v === 'apps') { if (!apps.value.length) loadApps(); if (!iconStatus.value) loadIconStatus() }
})
</script>

<template>
  <div class="space-y-4">
    <div class="flex flex-wrap items-center gap-1.5">
      <button v-for="t in [['board','看板'],['devices','终端'],['flow','流量统计'],['audit','上网记录'],['sites','网站访问'],['rules','规则添加'],['apps','特征库']]" :key="t[0]"
        class="h-8 px-4 rounded-lg text-[13px] transition-colors shrink-0 whitespace-nowrap"
        :class="tab === t[0] ? 'bg-raised text-ink' : 'text-muted hover:text-ink'"
        @click="tab = t[0]">{{ t[1] }}</button>
    </div>
    <div v-if="error" class="flex items-center gap-2 text-[12px] text-danger">
      <span class="truncate">{{ error }}</span>
      <button class="btn h-6 px-2 text-[11px] shrink-0" @click="error = ''">关闭</button>
    </div>

    <!-- 看板 -->
    <template v-if="tab === 'board'">
      <div class="grid grid-cols-2 lg:grid-cols-4 gap-3">
        <div class="card p-4"><div class="label">联网状态</div><div class="text-[22px] font-semibold mt-1" :class="online > 0 ? 'text-ok' : 'text-danger'">{{ online > 0 ? '已联网' : '未联网' }}</div></div>
        <div class="card p-4"><div class="label">在线终端</div><div class="text-[22px] font-semibold tabular-nums mt-1">{{ online }}<span class="text-faint text-[13px] font-normal"> / {{ clients.length }}</span></div></div>
        <div class="card p-4"><div class="label">活跃应用</div><div class="text-[22px] font-semibold tabular-nums mt-1">{{ appCounts.length }}<span class="text-faint text-[13px] font-normal"> 款</span></div></div>
        <div class="card p-4"><div class="label">活跃连接</div><div class="text-[22px] font-semibold tabular-nums mt-1">{{ conn ? conn.total : '—' }}</div></div>
        <div class="card p-4"><div class="label">今日下行 · WAN</div><div class="text-[22px] font-semibold tabular-nums mt-1 text-signal">{{ wan ? bytes(todayDown) : '—' }}</div></div>
        <div class="card p-4"><div class="label">今日上行 · WAN</div><div class="text-[22px] font-semibold tabular-nums mt-1 text-info">{{ wan ? bytes(todayUp) : '—' }}</div></div>
        <div class="card p-4"><div class="label">今日拦截</div><div class="text-[22px] font-semibold tabular-nums mt-1" :class="blockedRows ? 'text-danger' : ''">{{ blockedRows }}</div></div>
      </div>

      <div class="card p-5">
        <div class="flex items-center justify-between">
          <div class="label">实时流量（WAN）</div>
          <div class="flex items-center gap-4 text-[11px] text-faint">
            <span class="inline-flex items-center gap-1.5"><span class="w-1.5 h-1.5 rounded-full bg-info"></span>上行</span>
            <span class="inline-flex items-center gap-1.5"><span class="w-1.5 h-1.5 rounded-full bg-signal"></span>下行</span>
          </div>
        </div>
        <svg viewBox="0 0 800 150" preserveAspectRatio="none" class="w-full h-[150px] mt-3">
          <polyline :points="chart.up" fill="none" stroke="#6EA8FE" stroke-width="1.5" />
          <polyline :points="chart.down" fill="none" stroke="#F5A524" stroke-width="1.5" />
        </svg>
        <div class="flex justify-between text-[10px] text-faint mt-1"><span>-60s</span><span>-45s</span><span>-30s</span><span>-15s</span><span>现在</span></div>
        <div class="text-center text-[12px] text-muted mt-2">上行 {{ rate(lastSample[0]) }} ｜ 下行 {{ rate(lastSample[1]) }}</div>
      </div>

      <div class="grid grid-cols-1 lg:grid-cols-2 gap-4">
        <div class="card p-5">
          <div class="label mb-3">应用访问分布</div>
          <div class="flex items-center gap-6">
            <div class="w-[150px] h-[150px] rounded-full relative shrink-0" :style="{ background: 'conic-gradient(' + donut.gradient + ')' }">
              <div class="absolute inset-[18px] rounded-full bg-surface flex flex-col items-center justify-center">
                <span class="text-[20px] font-semibold tabular-nums">{{ appTraffic.bytes ? bytes(donut.total) : donut.total }}</span>
                <span class="text-[10px] text-faint">{{ appTraffic.bytes ? '流量' : '次访问' }}</span>
              </div>
            </div>
            <div class="space-y-2 min-w-0 flex-1">
              <div v-for="d in donut.items" :key="d.name" class="flex items-center gap-2 text-[12px]">
                <span class="w-2 h-2 rounded-sm shrink-0" :style="{ background: d.color }"></span>
                <span class="truncate flex-1">{{ d.name }}</span>
                <span class="text-faint tabular-nums">{{ appTraffic.bytes ? bytes(d.v) : d.v }}</span>
              </div>
              <div v-if="!donut.items.length" class="text-[12px] text-faint">暂无数据</div>
            </div>
          </div>
        </div>

        <div class="card p-5">
          <div class="label mb-3">终端流量 Top8</div>
          <div v-for="(c, i) in top8" :key="c.ip" class="flex items-center gap-3 py-1.5">
            <span class="text-[11px] text-faint w-4">{{ i + 1 }}</span>
            <span class="text-[13px] w-[130px] truncate">{{ name(c) }}</span>
            <div class="flex-1 h-1.5 rounded bg-raised overflow-hidden">
              <div class="h-full bg-signal" :style="{ width: Math.min(100, (((c.today_up || 0) + (c.today_down || 0)) / maxTop) * 100) + '%' }"></div>
            </div>
            <span class="text-[12px] text-muted tabular-nums w-[76px] text-right">{{ bytes((c.today_up || 0) + (c.today_down || 0)) }}</span>
          </div>
          <div v-if="unaccounted > 0" class="flex items-center gap-3 py-1.5 border-t border-line mt-1 pt-2">
            <span class="text-[11px] text-faint w-4">—</span>
            <span class="text-[13px] text-muted w-[130px]" title="WAN 今日总量 − 终端今日合计：路由器自身流量，以及无法归属到终端的流量（例如历史上数据采集缺失的时段）">未归属（路由器/其他）</span>
            <div class="flex-1 h-1.5 rounded bg-raised overflow-hidden">
              <div class="h-full bg-info" :style="{ width: Math.min(100, (unaccounted / Math.max(top8[0] ? (top8[0].today_up + top8[0].today_down) : 1, unaccounted)) * 100) + '%' }"></div>
            </div>
            <span class="text-[12px] text-muted tabular-nums w-[76px] text-right">{{ bytes(unaccounted) }}</span>
          </div>
          <div v-if="!top8.length && !unaccounted" class="text-[12px] text-faint">{{ clients.length ? '暂无数据' : '加载中…' }}</div>
        </div>
      </div>

      <div class="card overflow-hidden">
        <div class="px-5 py-4 flex flex-wrap items-center gap-2">
          <span class="label mr-1">终端实时</span>
          <input v-model="liveQ" class="input h-7 px-2 text-[12px] w-[190px]" placeholder="筛选：终端名 / IP / MAC" />
          <select v-model="liveState" class="input h-7 px-2 text-[12px]" title="按状态筛选">
            <option value="all">全部状态</option>
            <option value="online">在线</option>
            <option value="offline">离线</option>
            <option value="blocked">已拉黑</option>
          </select>
          <span class="text-[11px] text-faint">共 {{ liveTable.length }} 台 · 每 2 秒刷新 · 点表头切换升/降序</span>
        </div>
        <table class="w-full">
          <thead><tr>
            <th class="th cursor-pointer select-none" title="按终端名排序" @click="toggleLiveSort('name')">终端{{ liveSortArrow('name') }}</th>
            <th class="th cursor-pointer select-none" title="按 IP 排序" @click="toggleLiveSort('ip')">IP{{ liveSortArrow('ip') }}</th>
            <th class="th cursor-pointer select-none" title="按上行速率排序" @click="toggleLiveSort('up')">上行{{ liveSortArrow('up') }}</th>
            <th class="th cursor-pointer select-none" title="按下行速率排序" @click="toggleLiveSort('down')">下行{{ liveSortArrow('down') }}</th>
            <th class="th cursor-pointer select-none" title="按今日流量排序" @click="toggleLiveSort('today')">今日流量{{ liveSortArrow('today') }}</th>
            <th class="th cursor-pointer select-none" title="按状态排序" @click="toggleLiveSort('state')">状态{{ liveSortArrow('state') }}</th>
          </tr></thead>
          <tbody>
            <tr v-for="c in liveTable" :key="c.ip" class="hover:bg-raised/60">
              <td class="td">
                <div class="flex items-center gap-2">
                  <span class="w-1.5 h-1.5 rounded-full" :class="c.blocked ? 'bg-danger' : (c.online ? 'bg-ok' : 'bg-faint')"></span>
                  <span>{{ name(c) }}</span>
                </div>
              </td>
              <td class="td text-muted font-mono text-[12px]">{{ c.ip }}</td>
              <td class="td text-muted">{{ rate(c.rate_up) }}</td>
              <td class="td text-muted">{{ rate(c.rate_down) }}</td>
              <td class="td">{{ bytes((c.today_up || 0) + (c.today_down || 0)) }}</td>
              <td class="td"><span :class="c.blocked ? 'text-danger' : (c.online ? 'text-ok' : 'text-faint')">{{ c.blocked ? '已拉黑' : (c.online ? '在线' : '离线') }}</span></td>
            </tr>
            <tr v-if="!liveTable.length"><td class="td text-faint" colspan="6">{{ clients.length ? '没有匹配筛选条件的终端' : '加载中…' }}</td></tr>
          </tbody>
        </table>
      </div>

      <div class="card p-5">
        <div class="label mb-2">异常与风险</div>
        <div v-for="(t, i) in anomalies" :key="i" class="flex items-center justify-between py-1.5 border-b border-line last:border-0 text-[12px]">
          <span class="text-muted">{{ t }}</span>
          <span class="text-faint">·</span>
        </div>
        <div v-if="!anomalies.length" class="text-[12px] text-faint">暂无异常</div>
      </div>
    </template>

    <!-- 终端 -->
    <template v-else-if="tab === 'devices'">
      <div class="grid grid-cols-3 lg:grid-cols-6 gap-3">
        <button class="card p-4 text-left transition-all" :class="devFilter === 'all' ? 'ring-2 ring-primary' : 'hover:border-primary/50'"
          @click="devFilter = 'all'">
          <div class="label">全部</div>
          <div class="text-[20px] font-semibold tabular-nums mt-1">{{ clients.length }} 台</div>
        </button>
        <button class="card p-4 text-left transition-all" :class="devFilter === 'online' ? 'ring-2 ring-primary' : 'hover:border-primary/50'"
          @click="devFilter = 'online'">
          <div class="label">在线</div>
          <div class="text-[20px] font-semibold tabular-nums mt-1 text-ok">{{ devStats.onlineN }} 台</div>
        </button>
        <button class="card p-4 text-left transition-all" :class="devFilter === 'offline' ? 'ring-2 ring-primary' : 'hover:border-primary/50'"
          @click="devFilter = 'offline'">
          <div class="label">离线</div>
          <div class="text-[20px] font-semibold tabular-nums mt-1 text-faint">{{ devStats.offlineN }} 台</div>
        </button>
        <button v-for="t in DEVTYPES" :key="t" class="card p-4 text-left transition-all"
          :class="devFilter === t ? 'ring-2 ring-primary' : 'hover:border-primary/50'"
          @click="devFilter = t">
          <div class="label">{{ t }}</div>
          <div class="text-[20px] font-semibold tabular-nums mt-1">{{ devStats.dist[t] || 0 }} 台</div>
        </button>
      </div>

      <div class="flex items-center gap-3 flex-wrap">
        <button class="btn" @click="loadClients">刷新</button>
        <input v-model="devQuery" class="input w-[240px]" placeholder="搜索名称 / IP / MAC" />
        <button class="btn h-7 px-2 text-[11px]" title="查看各终端最近 7 天访问的网站与域名" @click="tab = 'sites'">网站访问（近 7 天）→</button>
        <span class="text-[12px] text-faint">
          共 {{ devList.length }} 台
          <span v-if="devFilter !== 'all'" class="text-signal">· 筛选：{{ devFilter }}</span>
        </span>
        <button v-if="devFilter !== 'all'" class="btn h-7 px-2 text-[11px]" @click="devFilter = 'all'">清除筛选</button>
        <span v-if="error" class="text-[12px] text-danger">{{ error }}</span>
      </div>

      <!-- 终端表：列筛选 + 列排序 -->
      <div class="card px-3 py-2 flex flex-wrap items-center gap-2 text-[12px]">
        <span class="text-muted font-medium">列筛选：</span>
        <input v-model="devIpQ" class="input w-[120px] h-7 text-[12px]" placeholder="IP 包含" />
        <input v-model="devAppQ" class="input w-[150px] h-7 text-[12px]" placeholder="常用 APP 名称" />
        <label class="text-faint">上行≥</label><input v-model="devUpMin" type="number" min="0" class="input w-[72px] h-7 text-[12px]" placeholder="KB/s" />
        <label class="text-faint">下行≥</label><input v-model="devDownMin" type="number" min="0" class="input w-[72px] h-7 text-[12px]" placeholder="KB/s" />
        <label class="text-faint">会话≥</label><input v-model="devConnMin" type="number" min="0" class="input w-[72px] h-7 text-[12px]" />
        <select v-model="devAccess" class="input w-[126px] h-7 text-[12px]"><option value="all">正在访问：全部</option><option value="has">有</option><option value="none">无</option></select>
        <select v-model="devNet" class="input w-[140px] h-7 text-[12px]"><option value="all">联网：全部</option><option value="normal">正常</option><option value="limited">限速中</option><option value="blocked">已断网</option></select>
        <select v-model="devState" class="input w-[122px] h-7 text-[12px]"><option value="all">状态：全部</option><option value="online">在线</option><option value="offline">离线</option></select>
        <span class="text-faint">|</span>
        <span class="text-muted font-medium">排序：</span>
        <select v-model="devSortKey" class="input w-[175px] h-7 text-[12px]"><option v-for="k in devSortKeys" :key="k[0]" :value="k[0]">{{ k[1] }}</option></select>
        <button class="btn h-7 px-2 text-[11px]" :title="devSortDir === 'asc' ? '当前升序，点击切换为降序' : '当前降序，点击切换为升序'" :disabled="!devSortKey" @click="devSortDir = devSortDir === 'asc' ? 'desc' : 'asc'">{{ devSortDir === 'asc' ? '↑ 升序' : '↓ 降序' }}</button>
        <button v-if="devAdvActive" class="btn h-7 px-2 text-[11px]" @click="clearDevFilters">清除列筛选</button>
      </div>

      <!-- 终端网络管控面板：一键断网 / 一键限速 / 智能限速 / 实时状态 -->
      <div class="card space-y-3">
        <div class="card-header">
          <span class="card-title">终端网络管控</span>
          <span class="text-[11px] text-faint">直接对局域网终端断网、一键限速、自定义限速与智能分配带宽（实时状态每 5 秒自动刷新）</span>
        </div>
        <div class="card-body space-y-3 text-[12px]">
          <div class="flex flex-wrap items-center gap-2">
            <span class="tag">已断网 {{ devNetSummary.blk }} 台</span>
            <span class="tag">限速中 {{ devNetSummary.lim }} 台（一键 {{ devNetSummary.ok1 }}）</span>
            <span class="tag" :class="smartOn ? 'text-ok' : 'text-faint'">智能限速：{{ smartOn ? '运行中' : '未开启' }}<template v-if="smartOn">（生效 {{ devNetSummary.smartN }} 台）</template></span>
            <span class="text-faint">|</span>
            <span class="text-muted">已勾选 {{ devNetSummary.sel }} 台</span>
            <button class="btn h-7 px-2 text-[11px]" @click="selectAllOnline(true)">全选在线</button>
            <button class="btn h-7 px-2 text-[11px]" @click="selectAllOnline(false)">清空勾选</button>
            <button class="btn h-7 px-2 text-[11px] btn-primary" :disabled="!!qosBusy || !devNetSummary.sel" @click="savePresetAndOptionallyApply('sel')">对选中一键限速</button>
            <button class="btn h-7 px-2 text-[11px] btn-danger" :disabled="!!qosBusy || !devNetSummary.sel" @click="bulkNet(true)">对选中断网</button>
            <button class="btn h-7 px-2 text-[11px]" :disabled="!!qosBusy || !devNetSummary.sel" @click="bulkNet(false)">恢复选中</button>
          </div>

          <div class="flex flex-wrap items-center gap-2 pt-2 border-t border-line">
            <span class="text-muted font-medium">一键限速档位：</span>
            <label class="text-faint">上行 Kbps</label>
            <input v-model.number="presetUp" type="number" min="0" step="100" class="input w-[100px] h-7 text-[12px]" />
            <label class="text-faint">下行 Kbps</label>
            <input v-model.number="presetDown" type="number" min="0" step="100" class="input w-[100px] h-7 text-[12px]" />
            <div class="flex items-center gap-1 flex-wrap">
              <button class="btn h-7 px-2 text-[11px]" @click="presetUp = 1000; presetDown = 2000">1M/2M</button>
              <button class="btn h-7 px-2 text-[11px]" @click="presetUp = 2000; presetDown = 5000">2M/5M</button>
              <button class="btn h-7 px-2 text-[11px]" @click="presetUp = 5000; presetDown = 10000">5M/10M</button>
              <button class="btn h-7 px-2 text-[11px]" @click="presetUp = 10000; presetDown = 20000">10M/20M</button>
            </div>
            <button class="btn h-7 px-2 text-[11px]" :disabled="!!qosBusy" @click="savePresetAndOptionallyApply('')">保存档位</button>
            <button class="btn h-7 px-2 text-[11px]" :disabled="!!qosBusy" @click="savePresetAndOptionallyApply('all')">全部在线终端一键限速</button>
            <button class="btn h-7 px-2 text-[11px]" :disabled="!!qosBusy" @click="resetAllLimits">取消全部限速</button>
          </div>

          <div class="flex flex-wrap items-center gap-2 pt-2 border-t border-line">
            <span class="text-muted font-medium">智能限速：</span>
            <button class="btn h-7 px-2.5 text-[11px]" :class="smartOn ? 'btn-danger' : 'btn-primary'" :disabled="!!qosBusy" @click="toggleSmartQos">{{ smartOn ? '关闭智能限速' : '开启智能限速' }}</button>
            <label class="text-faint">下行总预算 Mbps</label>
            <input v-model.number="smartDownM" type="number" min="1" step="10" class="input w-[90px] h-7 text-[12px]" />
            <label class="text-faint">上行总预算 Mbps</label>
            <input v-model.number="smartUpM" type="number" min="1" step="5" class="input w-[90px] h-7 text-[12px]" />
            <span class="text-faint text-[11px]">原理：实时监测内网连接负载，超带宽预算时自动压缩大流量下载/上传终端，浏览网页与聊天自动让行；手动设置的限速优先于智能限速。</span>
          </div>
        </div>
      </div>

      <div v-if="!isPhone" class="card overflow-auto">
        <table class="w-full min-w-[1500px]">
          <thead><tr>
            <th class="th w-8"><input type="checkbox" :checked="devList.length > 0 && devList.every(c => selIps[c.ip])" @change="selectAllVisibleRows($event.target.checked)" /></th>
            <th class="th cursor-pointer select-none" @click="setDevSort('name')">终端信息<span v-if="devSortKey === 'name'" class="text-signal"> {{ devSortDir === 'asc' ? '▲' : '▼' }}</span></th>
            <th class="th cursor-pointer select-none" @click="setDevSort('ip')">IP 地址<span v-if="devSortKey === 'ip'" class="text-signal"> {{ devSortDir === 'asc' ? '▲' : '▼' }}</span></th>
            <th class="th cursor-pointer select-none" @click="setDevSort('up')">上行（实时）<span v-if="devSortKey === 'up'" class="text-signal"> {{ devSortDir === 'asc' ? '▲' : '▼' }}</span></th>
            <th class="th cursor-pointer select-none" @click="setDevSort('down')">下行（实时）<span v-if="devSortKey === 'down'" class="text-signal"> {{ devSortDir === 'asc' ? '▲' : '▼' }}</span></th>
            <th class="th cursor-pointer select-none" @click="setDevSort('conns')">会话数<span v-if="devSortKey === 'conns'" class="text-signal"> {{ devSortDir === 'asc' ? '▲' : '▼' }}</span></th>
            <th class="th cursor-pointer select-none" @click="setDevSort('app')">常用 APP（TOP5）<span v-if="devSortKey === 'app'" class="text-signal"> {{ devSortDir === 'asc' ? '▲' : '▼' }}</span></th>
            <th class="th cursor-pointer select-none" @click="setDevSort('access')">正在访问<span v-if="devSortKey === 'access'" class="text-signal"> {{ devSortDir === 'asc' ? '▲' : '▼' }}</span></th>
            <th class="th cursor-pointer select-none" @click="setDevSort('net')">限速 / 联网状态<span v-if="devSortKey === 'net'" class="text-signal"> {{ devSortDir === 'asc' ? '▲' : '▼' }}</span></th>
            <th class="th cursor-pointer select-none" @click="setDevSort('status')">状态<span v-if="devSortKey === 'status'" class="text-signal"> {{ devSortDir === 'asc' ? '▲' : '▼' }}</span></th>
            <th class="th text-right">操作</th>
          </tr></thead>
          <tbody>
            <tr v-for="c in devList" :key="c.ip" class="hover:bg-raised/60">
              <td class="td"><input type="checkbox" :checked="!!selIps[c.ip]" @change="toggleSel(c.ip, $event.target.checked)" /></td>
              <td class="td whitespace-nowrap">
                <div class="flex items-center gap-2">
                  <span class="w-7 h-7 shrink-0 rounded-[4px] bg-raised border border-line flex items-center justify-center overflow-hidden">
                    <img v-if="iconOf(c)" :src="iconOf(c)" class="w-full h-full object-contain" @error="e => { e.target.style.display = 'none'; e.target.nextElementSibling && (e.target.nextElementSibling.style.display = 'block') }" />
                    <svg v-else viewBox="0 0 24 24" class="w-4 h-4 text-faint" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><path :d="catIcon(c)" /></svg>
                  </span>
                  <div class="min-w-0">
                    <div class="cursor-pointer hover:text-signal truncate max-w-[180px]" :title="name(c)" @click="openDetail(c)">{{ name(c) }}</div>
                    <div class="text-[11px] text-faint font-mono mt-0.5">{{ c.mac || '-' }}</div>
                    <div v-if="devMeta(c)" class="text-[10px] text-faint/80 mt-0.5 truncate max-w-[180px]" :title="devMeta(c)">{{ devMeta(c) }}</div>
                  </div>
                </div>
              </td>
              <td class="td text-muted font-mono text-[12px]">{{ c.ip }}</td>
              <td class="td text-info">{{ rate(c.rate_up) }}</td>
              <td class="td text-signal">{{ rate(c.rate_down) }}</td>
              <td class="td text-muted whitespace-nowrap">{{ sessions(c.ip) === null ? '—' : sessions(c.ip) }}</td>
              <td class="td">
                <div class="flex flex-wrap gap-1.5 w-[300px] overflow-hidden">
                  <span v-for="a in (appByIp[c.ip] || [])" :key="a.name" class="inline-flex items-center gap-1 h-[22px] pl-0.5 pr-2 rounded-md bg-raised">
                    <img v-if="appIconSrc(a)" :src="appIconSrc(a)" class="w-[18px] h-[18px] rounded object-contain bg-surface" @error="onAppImgErr(a)" />
                    <span v-else class="w-[18px] h-[18px] rounded bg-primary/15 text-primary text-[10px] flex items-center justify-center shrink-0">{{ (a.name || '?').slice(0, 1) }}</span>
                    <span class="text-[11px]">{{ a.name }}</span>
                    <span class="text-[10px] text-faint">{{ a.bytes ? bytes(a.bytes) : a.n }}</span>
                  </span>
                  <span v-if="!(appByIp[c.ip] || []).length" class="text-faint text-[11px]">—</span>
                </div>
              </td>
              <td class="td text-muted text-[11px] max-w-[200px]">
                <button v-if="lastSeen[c.ip]" class="block max-w-full truncate text-left text-signal hover:underline" :title="'查看 ' + name(c) + ' 的网站访问'" @click.stop="sitesFromRow(c)">{{ lastSeen[c.ip] }}</button>
                <span v-else class="text-faint">—</span>
              </td>
              <td class="td whitespace-nowrap">
                <div :class="(c.blocked || qosOf(c).blocked) ? 'text-danger' : 'text-ok'">{{ (c.blocked || qosOf(c).blocked) ? '已断网' : '正常联网' }}</div>
                <div v-if="hasLimit(c)" class="text-[10px] text-primary mt-0.5">
                  ↑ {{ kbpsLabel(qosOf(c).up_kbps) }} / ↓ {{ kbpsLabel(qosOf(c).down_kbps) }}（{{ limitTagText(qosOf(c).tag) }}）
                </div>
                <div v-else class="text-[10px] text-faint mt-0.5">不限速</div>
              </td>
              <td class="td whitespace-nowrap">
                <span class="inline-flex items-center gap-1.5" :class="c.online ? 'text-ok' : 'text-faint'">
                  <span class="w-1.5 h-1.5 rounded-full" :class="(c.blocked || qosOf(c).blocked) ? 'bg-danger' : (c.online ? 'bg-ok' : 'bg-faint')"></span>
                  {{ c.online ? '在线' : '离线' }}
                </span>
              </td>
              <td class="td text-right whitespace-nowrap">
                <div class="flex items-center justify-end gap-1 flex-wrap">
                  <button class="btn h-7 px-2 text-[11px]" :class="(c.blocked || qosOf(c).blocked) ? '' : 'btn-danger'" :disabled="qosBusy === c.ip" @click="toggleNetFast(c)">{{ (c.blocked || qosOf(c).blocked) ? '恢复上网' : '断网' }}</button>
                  <button class="btn h-7 px-2 text-[11px]" :class="qosOf(c).tag === 'onekey' ? 'btn-primary' : ''" :disabled="qosBusy === c.ip" @click="applyOneKey(c)">{{ qosOf(c).tag === 'onekey' && hasLimit(c) ? '取消一键' : '一键限速' }}</button>
                  <button class="btn h-7 px-2 text-[11px]" @click="openLimitModal(c)">自定义</button>
                  <button class="btn h-7 px-2 text-[11px]" @click="renameDevice(c)">改名</button>
                  <button class="btn h-7 px-2 text-[11px]" @click="openIconPicker(c)">图标</button>
                  <button class="btn h-7 px-2 text-[11px]" @click="openDetail(c)">详情</button>
                </div>
              </td>
            </tr>
            <tr v-if="!devList.length"><td class="td text-faint" colspan="11">暂无终端</td></tr>
          </tbody>
        </table>
      </div>

      <!-- 手机端：卡片列表 -->
      <div v-else class="space-y-2">
        <div v-for="c in devList" :key="c.ip" class="card p-3">
          <div class="flex items-start justify-between gap-2">
            <div class="flex items-start gap-2 min-w-0">
              <span class="w-8 h-8 shrink-0 rounded-[4px] bg-raised border border-line flex items-center justify-center overflow-hidden">
                <img v-if="iconOf(c)" :src="iconOf(c)" class="w-full h-full object-contain" @error="e => e.target.style.display = 'none'" />
                <svg v-else viewBox="0 0 24 24" class="w-4 h-4 text-faint" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round"><path :d="catIcon(c)" /></svg>
              </span>
              <div class="min-w-0">
                <div class="flex items-center gap-1.5">
                  <input type="checkbox" :checked="!!selIps[c.ip]" @change="toggleSel(c.ip, $event.target.checked)" />
                  <span class="w-1.5 h-1.5 rounded-full shrink-0" :class="(c.blocked || qosOf(c).blocked) ? 'bg-danger' : (c.online ? 'bg-ok' : 'bg-faint')"></span>
                  <span class="text-[14px] font-medium truncate cursor-pointer hover:text-signal" @click="openDetail(c)">{{ name(c) }}</span>
                </div>
                <div class="text-[11px] text-faint font-mono mt-0.5">{{ c.ip }} · {{ c.mac }}</div>
                <div v-if="devMeta(c)" class="text-[10px] text-faint/80 mt-0.5 truncate">{{ devMeta(c) }}</div>
              </div>
            </div>
            <span class="text-[11px] shrink-0" :class="c.blocked ? 'text-danger' : (c.online ? 'text-ok' : 'text-faint')">
              {{ c.blocked ? '已拉黑' : (c.online ? '在线' : '离线') }}
            </span>
          </div>

          <div class="grid grid-cols-2 gap-2 mt-2 text-[12px]">
            <div><div class="text-[10px] text-faint">上行</div><div class="text-info tabular-nums">{{ rate(c.rate_up) }}</div></div>
            <div><div class="text-[10px] text-faint">下行</div><div class="text-signal tabular-nums">{{ rate(c.rate_down) }}</div></div>
          </div>

          <div v-if="(appByIp[c.ip] || []).length" class="flex flex-wrap gap-1.5 mt-2">
            <span v-for="a in appByIp[c.ip]" :key="a.name" class="inline-flex items-center gap-1 h-[20px] pl-0.5 pr-1.5 rounded-md bg-raised">
              <img v-if="appIconSrc(a)" :src="appIconSrc(a)" class="w-4 h-4 rounded object-contain" @error="onAppImgErr(a)" />
              <span v-else class="w-4 h-4 rounded bg-primary/15 text-primary text-[9px] flex items-center justify-center shrink-0">{{ (a.name || '?').slice(0, 1) }}</span>
              <span class="text-[10px]">{{ a.name }}</span>
              <span v-if="a.bytes" class="text-[9px] text-faint">{{ bytes(a.bytes) }}</span>
            </span>
          </div>

          <div v-if="hasLimit(c)" class="text-[11px] text-primary mt-1.5">限速中：↑ {{ kbpsLabel(qosOf(c).up_kbps) }} / ↓ {{ kbpsLabel(qosOf(c).down_kbps) }}（{{ limitTagText(qosOf(c).tag) }}）</div>
          <div class="grid grid-cols-3 gap-2 mt-3">
            <button class="btn justify-center" @click="openDetail(c)">详情</button>
            <button class="btn justify-center" @click="renameDevice(c)">改名</button>
            <button class="btn justify-center" @click="openIconPicker(c)">图标</button>
          </div>
          <div class="grid grid-cols-3 gap-2 mt-2">
            <button class="btn justify-center" :class="(c.blocked || qosOf(c).blocked) ? '' : 'btn-danger'" :disabled="qosBusy === c.ip" @click="toggleNetFast(c)">{{ (c.blocked || qosOf(c).blocked) ? '恢复' : '断网' }}</button>
            <button class="btn justify-center" :class="qosOf(c).tag === 'onekey' ? 'btn-primary' : ''" :disabled="qosBusy === c.ip" @click="applyOneKey(c)">{{ qosOf(c).tag === 'onekey' && hasLimit(c) ? '解限速' : '一键限速' }}</button>
            <button class="btn justify-center" @click="openLimitModal(c)">自定义</button>
          </div>
        </div>
        <div v-if="!devList.length" class="card p-4 text-[12px] text-faint">暂无终端</div>
      </div>

      <!-- 自定义限速弹窗 -->
      <div v-if="limitModal" class="fixed inset-0 z-[60] flex items-center justify-center bg-black/60 p-4" @click.self="limitModal = null">
        <div class="bg-surface border border-line rounded-[6px] w-full max-w-[460px] shadow-xl">
          <div class="flex items-center justify-between px-4 h-12 border-b border-line">
            <span class="text-[14px] font-medium">自定义限速 · {{ name(limitModal) }}</span>
            <button class="btn h-7 px-2 text-[11px]" @click="limitModal = null">关闭</button>
          </div>
          <div class="p-4 space-y-3 text-[12px]">
            <div class="text-faint">{{ limitModal.ip }} · {{ limitModal.mac }}</div>
            <div class="text-muted">当前实时：上行 {{ rate(limitModal.rate_up) }} · 下行 {{ rate(limitModal.rate_down) }}</div>
            <div v-if="hasLimit(limitModal)" class="text-primary">生效中限速：↑ {{ kbpsLabel(qosOf(limitModal).up_kbps) }} / ↓ {{ kbpsLabel(qosOf(limitModal).down_kbps) }}（0 表示该方向不限）</div>
            <div class="flex items-center gap-2">
              <label class="w-20 text-muted">上行 Kbps</label>
              <input v-model.number="customUpK" type="number" min="0" step="100" class="input flex-1" />
              <span class="text-faint text-[11px] w-24">≈ {{ kbpsLabel(customUpK) }}</span>
            </div>
            <div class="flex items-center gap-2">
              <label class="w-20 text-muted">下行 Kbps</label>
              <input v-model.number="customDownK" type="number" min="0" step="100" class="input flex-1" />
              <span class="text-faint text-[11px] w-24">≈ {{ kbpsLabel(customDownK) }}</span>
            </div>
            <div class="space-y-1.5">
              <div class="text-[11px] text-faint">快捷设下行（上行按下行一半同步）：</div>
              <div class="flex flex-wrap gap-1.5">
                <button v-for="p in [{l:'512K',k:512},{l:'1M',k:1000},{l:'2M',k:2000},{l:'4M',k:4000},{l:'10M',k:10000},{l:'20M',k:20000}]" :key="p.k" class="btn h-7 px-2 text-[11px]" @click="customDownK = p.k; customUpK = Math.round(p.k / 2)">{{ p.l }}</button>
                <button class="btn h-7 px-2 text-[11px]" @click="customUpK = 0; customDownK = 0">不限速</button>
              </div>
            </div>
            <div class="text-[11px] text-faint">提示：Kbps 为千比特每秒（1000 Kbps ≈ 1M 带宽，理论下载约 125 KB/s）。保存后立即下发到路由器底层队列与过滤器。</div>
          </div>
          <div class="flex items-center justify-end gap-2 px-4 py-3 border-t border-line">
            <button class="btn" :disabled="!!qosBusy" @click="clearCustomLimit">恢复不限速</button>
            <button class="btn btn-primary" :disabled="!!qosBusy" @click="saveCustomLimit(customUpK, customDownK)">保存限速</button>
          </div>
        </div>
      </div>

      <div v-if="devDetail" class="fixed inset-0 bg-black/70 flex items-center justify-center p-6 z-50" @click.self="closeDetail">
        <div class="card w-full max-w-[760px] max-h-[86vh] flex flex-col">
          <div class="flex items-center justify-between px-5 h-12 border-b border-line">
            <span class="text-[13px] font-medium">{{ name(devDetail.row) }} · 行为详情</span>
            <button class="btn" @click="closeDetail">关闭</button>
          </div>
          <div class="p-5 overflow-auto space-y-4">
            <div class="grid grid-cols-3 gap-3">
              <div class="bg-raised rounded-lg p-3"><div class="label">实时</div><div class="text-[13px] mt-1 tabular-nums">↑{{ rate(devDetail.row.rate_up) }} ↓{{ rate(devDetail.row.rate_down) }}</div></div>
              <div class="bg-raised rounded-lg p-3"><div class="label">今日</div><div class="text-[13px] mt-1 tabular-nums">↑{{ bytes(devDetail.row.today_up) }} ↓{{ bytes(devDetail.row.today_down) }}</div></div>
              <div class="bg-raised rounded-lg p-3"><div class="label">累计</div><div class="text-[13px] mt-1 tabular-nums">↑{{ bytes(devDetail.row.total_up) }} ↓{{ bytes(devDetail.row.total_down) }}</div></div>
            </div>
            <div class="text-[12px] text-muted">IP {{ devDetail.row.ip }} · MAC {{ devDetail.row.mac || '-' }} · {{ devType(devDetail.row) }}</div>
            <!-- 终端管理：断网 / 限速（与列表操作同一套 qos 接口） -->
            <div class="bg-raised rounded-lg p-3 flex flex-wrap items-center gap-2">
              <span class="label">终端管理</span>
              <button class="btn h-7 px-2 text-[11px]" :class="(devDetail.row.blocked || qosOf(devDetail.row).blocked) ? '' : 'btn-danger'" :disabled="qosBusy === devDetail.row.ip" @click="toggleNetFast(devDetail.row)">{{ (devDetail.row.blocked || qosOf(devDetail.row).blocked) ? '恢复上网' : '断网' }}</button>
              <button class="btn h-7 px-2 text-[11px]" :class="qosOf(devDetail.row).tag === 'onekey' ? 'btn-primary' : ''" :disabled="qosBusy === devDetail.row.ip" @click="applyOneKey(devDetail.row)">{{ qosOf(devDetail.row).tag === 'onekey' && hasLimit(devDetail.row) ? '取消一键' : '一键限速' }}</button>
              <button class="btn h-7 px-2 text-[11px]" @click="openLimitModal(devDetail.row)">自定义限速</button>
              <span class="text-[11px] ml-auto" :class="(devDetail.row.blocked || qosOf(devDetail.row).blocked) ? 'text-danger' : 'text-muted'">
                <template v-if="devDetail.row.blocked || qosOf(devDetail.row).blocked">已断网</template>
                <template v-else-if="hasLimit(devDetail.row)">限速中 ↑{{ kbpsLabel(qosOf(devDetail.row).up_kbps) }} / ↓{{ kbpsLabel(qosOf(devDetail.row).down_kbps) }}（{{ limitTagText(qosOf(devDetail.row).tag) }}）</template>
                <template v-else>正常联网 · 不限速</template>
              </span>
            </div>
            <!-- 最近 7 天访问记录：应用/域名的开始/结束时间 + 是否访问中 -->
            <div>
              <div class="flex items-center justify-between gap-2 mb-2">
                <div class="label">最近 7 天访问记录（应用 / 域名到底访问了多久）</div>
                <div class="flex items-center gap-1">
                  <button class="btn h-7 px-2 text-[11px]" @click="sitesFromDetail">查看该终端的网站访问 →</button>
                  <button class="btn h-7 px-2 text-[11px]" :disabled="sessLoading" @click="loadSessions(sessDay)">{{ sessLoading ? '刷新中…' : '刷新' }}</button>
                </div>
              </div>
              <div class="flex flex-wrap gap-1.5 mb-2">
                <button v-for="(d, i) in sessDays" :key="d" class="btn h-7 px-2 text-[11px]" :class="sessDay === d ? 'btn-primary' : ''" @click="pickSessDay(d)">{{ dayLabel(d, i, sessDays.length) }}</button>
              </div>
              <div class="text-[11px] text-faint mb-1.5">
                <template v-if="sessDay === sessDays[sessDays.length - 1]">当天实时记录（约每分钟采集一次，关闭面板也会持续记录）</template>
                <template v-else>历史记录 · 共 {{ sessTotal }} 条</template>
              </div>
              <div v-if="sessErr" class="text-[12px] text-danger mb-1.5">{{ sessErr }}</div>
              <div class="max-h-[320px] overflow-auto border border-line rounded-lg">
                <table v-if="sessRows.length" class="w-full">
                  <thead><tr>
                    <th class="th">应用 / 域名</th><th class="th">开始</th><th class="th">结束</th><th class="th">状态</th>
                  </tr></thead>
                  <tbody>
                    <tr v-for="(r, i) in sessRows" :key="r[0] + '|' + r[2] + '|' + i">
                      <td class="td">
                        <div class="text-[12px] flex items-center gap-1.5">
                          <span class="relative w-4 h-4 shrink-0 rounded bg-raised text-[9px] text-faint flex items-center justify-center overflow-hidden">
                            {{ (sessName(r) || '?').slice(0, 1) }}
                            <img v-if="sessLogo(r)" :src="sessLogo(r)" class="absolute inset-0 w-full h-full object-contain bg-raised" loading="lazy" @error="sessLogoErr(r)" />
                          </span>
                          <span class="truncate max-w-[260px]">{{ sessName(r) }}</span>
                        </div>
                        <div v-if="r[0] && r[0] !== sessName(r)" class="text-[10px] text-faint font-mono truncate max-w-[360px] mt-0.5">{{ r[0] }}</div>
                      </td>
                      <td class="td text-[12px] tabular-nums whitespace-nowrap">{{ fmtClock(r[2]) }}</td>
                      <td class="td text-[12px] tabular-nums whitespace-nowrap" :class="r[4] ? 'text-ok' : ''">{{ r[4] ? '访问中' : fmtClock(r[3]) }}</td>
                      <td class="td text-[11px] whitespace-nowrap" :class="r[4] ? 'text-ok' : 'text-faint'">{{ sessStatus(r) }}</td>
                    </tr>
                  </tbody>
                </table>
                <div v-else-if="sessLoading" class="text-[12px] text-faint p-3">加载中…</div>
                <div v-else class="text-[12px] text-faint p-3">这一天暂无访问记录</div>
              </div>
              <div v-if="sessTotal > sessRows.length" class="text-[11px] text-faint mt-1">仅显示最近 {{ sessRows.length }} 条（共 {{ sessTotal }} 条）</div>
            </div>
            <div>
              <div class="label mb-2">正在使用的应用</div>
              <div class="flex flex-wrap gap-2">
                <span v-for="a in devDetail.apps" :key="a.name" class="tag">{{ a.name }} · {{ a.n }}</span>
                <span v-if="devDetail.loading" class="text-[12px] text-faint">加载中…</span>
                <span v-else-if="!devDetail.apps.length" class="text-[12px] text-faint">暂无</span>
              </div>
            </div>
            <div>
              <div class="label mb-2">正在访问的网址</div>
              <div class="space-y-1 max-h-[240px] overflow-auto">
                <div v-for="s in devDetail.sites" :key="s.name" class="flex items-center justify-between gap-3 text-[12px]">
                  <span class="flex items-center gap-1.5 min-w-0">
                    <span class="relative w-4 h-4 rounded bg-raised flex items-center justify-center text-[9px] text-faint shrink-0 overflow-hidden">
                      {{ (s.name || '?').slice(0, 1).toUpperCase() }}
                      <img v-if="s.fav && !favIconErr[s.fav]" :src="s.fav" class="absolute inset-0 w-full h-full object-contain bg-raised" loading="lazy" @error="onSiteFavErr(s.fav)" />
                    </span>
                    <span class="truncate">{{ s.name }}</span>
                  </span>
                  <span class="text-faint">{{ s.n }}</span>
                </div>
                <div v-if="!devDetail.loading && !devDetail.sites.length" class="text-[12px] text-faint">暂无</div>
              </div>
            </div>
          </div>
        </div>
      </div>
    </template>

    <!-- 流量统计 -->
    <template v-else-if="tab === 'flow'">
      <div class="flex flex-wrap items-center gap-3">
        <button class="btn" @click="refreshFlow">刷新</button>
        <span class="text-[12px] text-faint">今日下行（WAN）<span class="text-signal">{{ wan ? bytes(todayDown) : '—' }}</span> ｜ 今日上行（WAN）<span class="text-info">{{ wan ? bytes(todayUp) : '—' }}</span></span>
      </div>
      <div class="card p-5">
        <div class="flex flex-wrap items-center justify-between gap-2">
          <div class="label">今日流量（24 小时）</div>
          <div class="flex items-center gap-4 text-[11px] text-faint">
            <span class="inline-flex items-center gap-1.5"><span class="w-1.5 h-1.5 rounded-full bg-info"></span>上行</span>
            <span class="inline-flex items-center gap-1.5"><span class="w-1.5 h-1.5 rounded-full bg-signal"></span>下行</span>
            <span>点击柱子看该时段各终端流量</span>
          </div>
        </div>
        <template v-if="flowHours">
          <div class="h-5 mt-3 text-[11px] text-signal truncate" :title="flowHoverHour !== null ? flowHourLine(flowHoverHour) : ''">
            <template v-if="flowHoverHour !== null">{{ flowHourLine(flowHoverHour) }}</template>
            <template v-else-if="flowHasHour">已选 {{ flowSelLabel }} · 再点一次取消</template>
          </div>
          <div class="mt-1 flex items-end gap-1 h-[150px]">
            <button v-for="(v, h) in flowHours.up" :key="h" type="button"
              class="flex-1 h-full flex flex-col justify-end gap-[1px] rounded-t-[3px] outline-none transition-colors"
              :class="[flowHasHour && flowSel && flowSel.hour === h ? 'bg-primary/15 ring-1 ring-primary' : 'hover:bg-raised/70', (flowHours.up[h] || 0) + (flowHours.down[h] || 0) === 0 ? 'opacity-50' : '']"
              :title="hourTip(h)"
              @mouseenter="flowHoverHour = h" @mouseleave="flowHoverHour = null"
              @click="pickFlowHour(h)">
              <div class="bg-info/80 rounded-t-[2px]" :style="{ height: Math.max(1, ((flowHours.up[h] || 0) / flowHours.maxHour) * 120) + 'px' }"></div>
              <div class="bg-signal/80 rounded-b-[2px]" :style="{ height: Math.max(1, ((flowHours.down[h] || 0) / flowHours.maxHour) * 120) + 'px' }"></div>
            </button>
          </div>
          <div class="flex justify-between text-[10px] text-faint mt-2">
            <span>0:00</span><span>6:00</span><span>12:00</span><span>18:00</span><span>23:00</span>
          </div>
        </template>
        <div v-else class="mt-4 text-[12px] text-faint">加载中…</div>
      </div>

      <div v-if="flowSel" class="card p-4">
        <div class="flex flex-wrap items-center gap-x-5 gap-y-1 text-[12px]">
          <span class="tag">当前选中：{{ flowSelLabel }}</span>
          <span class="text-faint">WAN 合计 <b class="text-ink">{{ bytes(flowWanSel.total) }}</b></span>
          <span class="text-faint">上行 <b class="text-info">{{ bytes(flowWanSel.tx) }}</b></span>
          <span class="text-faint">下行 <b class="text-signal">{{ bytes(flowWanSel.rx) }}</b></span>
          <span class="text-faint">终端合计 <b class="text-ink">{{ bytes(flowSumSel) }}</b></span>
          <span class="text-faint" title="WAN 合计 − 各终端合计：路由器自身流量，以及无法归属到终端的流量（例如历史上数据采集缺失的时段）">未归属 <b class="text-danger">{{ bytes(flowUnaccounted) }}</b></span>
          <span class="text-faint">有流量终端 <b class="text-ink">{{ flowActiveCount }}</b> / {{ flowRows.length }} 台</span>
          <button class="btn h-7 px-2 text-[11px]" @click="resetFlowSel">回到今日全天</button>
        </div>
      </div>

      <div class="grid grid-cols-1 lg:grid-cols-[300px_1fr] gap-4">
        <div class="card p-5">
          <div class="label mb-4">近 7 天用量</div>
          <div v-if="flowDays" class="flex items-end gap-2 h-[165px]">
            <button v-for="d in flowDays.list" :key="d.day" type="button"
              class="flex-1 h-full flex flex-col items-center justify-end gap-1.5 rounded-md outline-none transition-colors"
              :class="[flowDayActive === d.day ? 'ring-1 ring-primary bg-primary/10' : 'hover:bg-raised/70']"
              :title="dayTip(d)" @click="pickFlowDay(d.day)">
              <span class="text-[10px] text-faint">{{ shortBytes(d.total) }}</span>
              <div class="w-full bg-signal/70 rounded-t-[3px]" :style="{ height: Math.max(2, (d.total / flowDays.max) * 110) + 'px' }"></div>
              <span class="text-[10px] text-faint">{{ d.day.slice(5) }}</span>
            </button>
          </div>
          <div v-else class="text-[12px] text-faint">加载中…</div>
          <div class="text-[10px] text-faint mt-2">柱顶为当天 WAN 总流量，点击柱子查看该天各终端流量（再点一次取消）</div>
        </div>
        <div class="card overflow-hidden">
          <div class="p-4 flex flex-wrap items-center gap-2 border-b border-line">
            <span class="card-title">终端流量明细</span>
            <span class="tag">当前时段：{{ flowSelLabel }}</span>
            <span v-if="flowLoading" class="text-[11px] text-faint">加载中…</span>
            <span v-if="flowErr" class="text-[11px] text-danger">{{ flowErr }}</span>
            <span class="flex-1"></span>
            <input v-model="flowQ" class="input w-[190px] text-[12px]" placeholder="搜索终端名 / IP / MAC" />
            <select v-model="flowFilter.now" class="input text-[12px]" title="按当天流量筛选">
              <option v-for="o in FLOW_FILTER_OPTS.now" :key="o[0]" :value="o[0]">{{ flowNowCol }}：{{ o[1] }}</option>
            </select>
            <select v-model="flowFilter.week" class="input text-[12px]" title="按最近 7 天筛选">
              <option v-for="o in FLOW_FILTER_OPTS.week" :key="o[0]" :value="o[0]">近7天：{{ o[1] }}</option>
            </select>
            <select v-model="flowFilter.avg" class="input text-[12px]" title="按日均筛选">
              <option v-for="o in FLOW_FILTER_OPTS.avg" :key="o[0]" :value="o[0]">日均：{{ o[1] }}</option>
            </select>
            <select v-model="flowFilter.peak" class="input text-[12px]" title="按高峰期时段筛选">
              <option v-for="o in FLOW_FILTER_OPTS.peak" :key="o[0]" :value="o[0]">高峰：{{ o[1] }}</option>
            </select>
            <select v-model="flowSort" class="input text-[12px]" title="排序方式">
              <option v-for="o in FLOW_SORT_OPTS" :key="o[0]" :value="o[0]">{{ o[1] }}</option>
            </select>
            <button v-if="flowFilterActive" class="btn h-8 px-2 text-[11px]" @click="clearFlowFilters">清除筛选</button>
          </div>
          <div class="hidden md:block">
            <table class="w-full">
              <thead>
                <tr>
                  <th class="th"><button type="button" class="inline-flex items-center gap-1 hover:text-ink" @click="toggleFlowSort('name')">终端 {{ flowSortArrow('name') }}</button></th>
                  <th class="th"><button type="button" class="inline-flex items-center gap-1 hover:text-ink" @click="toggleFlowSort('now')">{{ flowNowCol }} {{ flowSortArrow('now') }}</button></th>
                  <th v-if="flowHasHour" class="th"><button type="button" class="inline-flex items-center gap-1 hover:text-ink" @click="toggleFlowSort('sel')">{{ pad(flowSel.hour) }}:00 流量 {{ flowSortArrow('sel') }}</button></th>
                  <th class="th"><button type="button" class="inline-flex items-center gap-1 hover:text-ink" @click="toggleFlowSort('week')">最近 7 天 {{ flowSortArrow('week') }}</button></th>
                  <th class="th"><button type="button" class="inline-flex items-center gap-1 hover:text-ink" @click="toggleFlowSort('avg')">日均 {{ flowSortArrow('avg') }}</button></th>
                  <th class="th"><button type="button" class="inline-flex items-center gap-1 hover:text-ink" @click="toggleFlowSort('peak')">高峰期时段 {{ flowSortArrow('peak') }}</button></th>
                </tr>
              </thead>
              <tbody>
                <tr v-for="r in flowSorted" :key="r.ip" class="hover:bg-raised/60">
                  <td class="td">
                    <div class="text-ink">{{ r.title }}</div>
                    <div class="text-[10px] text-faint">{{ r.ip }}<template v-if="r.mac"> · {{ r.mac }}</template></div>
                  </td>
                  <td class="td">{{ r.now > 0 ? bytes(r.now) : '—' }}</td>
                  <td v-if="flowHasHour" class="td" :class="r.sel > 0 ? 'text-signal' : 'text-faint'">{{ r.sel > 0 ? bytes(r.sel) : '—' }}</td>
                  <td class="td text-muted">{{ r.week > 0 ? bytes(r.week) : '—' }}</td>
                  <td class="td text-muted">{{ r.avg > 0 ? bytes(r.avg) : '—' }}</td>
                  <td class="td text-signal">{{ r.peak !== null ? pad(r.peak) + ':00' : '—' }}</td>
                </tr>
                <tr v-if="!flowSorted.length">
                  <td class="td text-faint" :colspan="flowHasHour ? 6 : 5">{{ flowErr ? '加载失败：' + flowErr : (flowDetail ? (flowFilterActive ? '没有符合筛选条件的终端' : '没有终端流量数据') : '加载中…') }}</td>
                </tr>
              </tbody>
            </table>
          </div>
          <div class="md:hidden p-3 space-y-2">
            <div v-for="r in flowSorted" :key="r.ip" class="card p-3">
              <div class="flex items-center justify-between gap-2">
                <div class="min-w-0">
                  <div class="text-ink text-[13px] truncate">{{ r.title }}</div>
                  <div class="text-[10px] text-faint truncate">{{ r.ip }}<template v-if="r.mac"> · {{ r.mac }}</template></div>
                </div>
                <div class="text-signal text-[12px]">{{ r.peak !== null ? '高峰 ' + pad(r.peak) + ':00' : '' }}</div>
              </div>
              <div class="mt-2 grid grid-cols-2 gap-1 text-[11px] text-muted">
                <div>{{ flowNowCol }}：{{ r.now > 0 ? bytes(r.now) : '—' }}</div>
                <div v-if="flowHasHour">该时段：{{ r.sel > 0 ? bytes(r.sel) : '—' }}</div>
                <div>近 7 天：{{ r.week > 0 ? bytes(r.week) : '—' }}</div>
                <div>日均：{{ r.avg > 0 ? bytes(r.avg) : '—' }}</div>
              </div>
            </div>
            <div v-if="!flowSorted.length" class="text-[12px] text-faint text-center py-6">{{ flowErr ? '加载失败：' + flowErr : (flowDetail ? (flowFilterActive ? '没有符合筛选条件的终端' : '没有终端流量数据') : '加载中…') }}</div>
          </div>
          <div class="px-4 py-2 text-[10px] text-faint border-t border-line">
            共 {{ flowSorted.length }} / {{ flowRows.length }} 台（按最近 7 天数据计算日均与高峰期；「{{ flowNowCol }}」为 {{ flowIsTodaySel ? '今日' : flowSelDay }} 的流量；未归属 = WAN 合计 − 各终端合计，含路由器自身流量与数据缺失时段的流量）
          </div>
        </div>
      </div>
    </template>

    <!-- 网站访问：最近 7 天各终端访问的网站/域名（按终端 / 按网站两种视图，带图标与网站名，与终端模块联动） -->
    <template v-else-if="tab === 'sites'">
      <div class="flex flex-wrap items-center gap-2">
        <div class="inline-flex rounded-lg bg-raised p-0.5">
          <button class="h-7 px-3 rounded-md text-[12px]" :class="siteView === 'term' ? 'bg-surface text-ink' : 'text-muted hover:text-ink'" @click="siteView = 'term'">按终端</button>
          <button class="h-7 px-3 rounded-md text-[12px]" :class="siteView === 'site' ? 'bg-surface text-ink' : 'text-muted hover:text-ink'" @click="siteView = 'site'">按网站</button>
        </div>
        <select v-model="siteIp" class="input w-[210px]" @change="loadSites">
          <option value="">全部终端</option>
          <option v-for="c in clients" :key="c.ip" :value="c.ip">{{ name(c) }} · {{ c.ip }}</option>
        </select>
        <input v-model="siteQ" class="input w-[220px]" placeholder="搜索终端 / 网站 / 域名 / 应用" />
        <button class="btn" :disabled="siteLoading" @click="loadSites">{{ siteLoading ? '刷新中…' : '刷新' }}</button>
        <button class="btn h-7 px-2 text-[11px]" :disabled="favFill.running" title="把最近 7 天访问过、还缺图标的网站交给后端逐个抓取 favicon（后台运行，可离开本页）" @click="startFavFill">{{ favFill.running ? '补缺中 ' + favFill.done + '/' + favFill.total : '一键补缺缺失图标' + (favFill.missing ? '（' + favFill.missing + '）' : '') }}</button>
        <span v-if="favFill.running || favFill.done" class="text-[11px] text-faint">图标补缺：成功 {{ favFill.ok }} · 失败 {{ favFill.fail }}<template v-if="favFill.running"> · 进行中…</template></span>
        <span class="text-[12px] text-faint">
          最近 7 天 {{ siteGroupsAll.length }} 个网站 · {{ siteTotal }} 个域名 · 正在访问 {{ siteActiveCount }} 个 · 每 30 秒自动刷新
        </span>
        <button v-if="siteIp || siteQ" class="btn h-7 px-2 text-[11px]" @click="siteIp = ''; siteQ = ''; loadSites()">清除筛选</button>
      </div>

      <!-- 按终端：每台联网终端各自访问了哪些网站/域名（带 logo + 网站名） -->
      <div v-if="siteView === 'term'" class="space-y-3">
        <div v-if="!termGroups.length" class="card p-4 text-[12px] text-faint">{{ siteLoading ? '加载中…' : (siteErr || '最近 7 天暂无网站/域名访问记录') }}</div>
        <div v-for="g in termGroups" :key="g.ip" class="card p-4">
          <div class="flex flex-wrap items-center gap-2 mb-2">
            <button class="text-[13px] font-medium hover:text-signal" :title="'打开 ' + g.title + ' 的终端详情'" @click="openDevByIp(g.ip)">{{ g.title }}</button>
            <span class="text-[11px] font-mono text-faint">{{ g.ip }}</span>
            <span class="inline-flex items-center gap-1 text-[11px]" :class="g.online ? 'text-ok' : 'text-faint'">
              <span class="w-1.5 h-1.5 rounded-full" :class="g.online ? 'bg-ok' : 'bg-faint'"></span>{{ g.online ? '在线' : '离线' }}
            </span>
            <span class="text-[11px] text-faint">{{ g.rows.length }} 个网站 · 访问中 {{ g.active }} 个{{ g.last ? ' · 最近 ' + fmtMd(g.last) : '' }}</span>
            <span class="ml-auto flex items-center gap-1">
              <button class="btn h-7 px-2 text-[11px]" @click="filterTerm(g.ip)">只看此终端</button>
              <button class="btn h-7 px-2 text-[11px]" @click="openDevByIp(g.ip)">终端详情</button>
            </span>
          </div>
          <div v-if="!g.rows.length" class="text-[12px] text-faint">最近 7 天暂无已识别的网站访问</div>
          <div v-else>
            <div v-for="r in termRows(g)" :key="r.host" class="flex items-center gap-2 py-1.5 border-b border-line last:border-0">
              <span class="relative w-6 h-6 shrink-0 rounded bg-raised text-[10px] text-faint flex items-center justify-center overflow-hidden">
                {{ (siteNameOf(r.aid, r.host) || '?').slice(0, 1) }}
                <img v-if="siteLogo(r)" :src="siteLogo(r)" class="absolute inset-0 w-full h-full object-contain bg-raised" loading="lazy" @error="siteLogoErr(r)" />
              </span>
              <div class="min-w-0 flex-1">
                <div class="text-[12px] truncate">{{ siteNameOf(r.aid, r.host) }}</div>
                <div class="text-[10px] text-faint font-mono truncate">{{ r.host }}</div>
              </div>
              <span v-if="r.active" class="px-1.5 py-0.5 rounded bg-ok/15 text-ok text-[10px] shrink-0">正在访问</span>
              <span class="text-[11px] text-muted tabular-nums whitespace-nowrap shrink-0">{{ fmtMd(r.last) }}</span>
              <span class="text-[11px] text-faint tabular-nums whitespace-nowrap shrink-0">{{ r.count }} 次</span>
            </div>
            <button v-if="g.rows.length > 10" class="btn h-7 px-2 text-[11px] mt-1.5" @click="siteOpen[g.ip] = !siteOpen[g.ip]">{{ siteOpen[g.ip] ? '收起' : '展开全部（' + g.rows.length + '）' }}</button>
          </div>
        </div>
      </div>

      <!-- 按网站：同一 App / 同一主域聚合，显示网站名 + 名下域名 + 访问终端 -->
      <div v-else class="card overflow-hidden">
        <table class="w-full">
          <thead><tr>
            <th class="th">网站 / 域名</th><th class="th">分类</th><th class="th">访问次数</th>
            <th class="th">首次访问</th><th class="th">最近访问</th><th class="th">状态</th>
            <th class="th">今日流量</th><th class="th">访问终端</th>
          </tr></thead>
          <tbody>
            <tr v-for="g in siteGroups" :key="g.key" class="hover:bg-raised/60">
              <td class="td">
                <div class="flex items-center gap-2 min-w-0">
                  <span class="relative w-6 h-6 shrink-0 rounded bg-raised text-[10px] text-faint flex items-center justify-center overflow-hidden">
                    {{ (g.name || '?').slice(0, 1) }}
                    <img v-if="siteLogo(g.logoRow)" :src="siteLogo(g.logoRow)" class="absolute inset-0 w-full h-full object-contain bg-raised" loading="lazy" @error="siteLogoErr(g.logoRow)" />
                  </span>
                  <div class="min-w-0">
                    <div class="truncate max-w-[240px] text-[12px]" :title="g.name">{{ g.name }}</div>
                    <div class="text-[10px] text-faint font-mono truncate max-w-[300px]" :title="g.hosts.join(', ')">{{ g.hosts.slice(0, 2).join(' · ') }}{{ g.hosts.length > 2 ? ' +' + (g.hosts.length - 2) : '' }}</div>
                  </div>
                </div>
              </td>
              <td class="td text-[12px] text-muted">{{ g.cat || '—' }}</td>
              <td class="td text-[12px] tabular-nums">{{ g.count }}</td>
              <td class="td text-[12px] tabular-nums text-muted whitespace-nowrap">{{ fmtMd(g.first) }}</td>
              <td class="td text-[12px] tabular-nums whitespace-nowrap">{{ fmtMd(g.last) }}</td>
              <td class="td text-[11px] whitespace-nowrap" :class="g.active ? 'text-ok' : 'text-faint'">{{ g.active ? '正在访问' : '已结束' }}</td>
              <td class="td text-[12px] tabular-nums text-muted">{{ g.bytes ? bytes(g.bytes) : '—' }}</td>
              <td class="td text-[12px]">
                <div class="flex flex-wrap gap-1">
                  <button v-for="ip in g.ipList" :key="ip" class="px-1.5 py-0.5 rounded bg-raised text-[11px] text-muted hover:text-signal" :title="'打开 ' + ipName(ip) + ' 的终端详情'" @click="openDevByIp(ip)">{{ ipName(ip) }}</button>
                  <span v-if="!g.ipList.length" class="text-faint">—</span>
                </div>
              </td>
            </tr>
            <tr v-if="!siteGroups.length"><td class="td text-faint" colspan="8">{{ siteLoading ? '加载中…' : (siteErr || '最近 7 天暂无网站/域名访问记录') }}</td></tr>
          </tbody>
        </table>
      </div>
      <div class="text-[11px] text-faint">记录来自内核连接表与 Clash 会话（每 60 秒采集一次，关闭面板也会持续记录）；图标 = 应用图标或该网站官方 favicon，网站名 = 应用名或网页标题。点终端名 / 终端按钮可打开该终端的「行为详情」。</div>
    </template>

    <!-- 上网记录 -->
    <template v-else-if="tab === 'audit'">
      <div class="flex flex-wrap items-center gap-2">
        <select v-model="fIp" class="input w-[190px]">
          <option value="">全部设备</option>
          <option v-for="c in clients" :key="c.ip" :value="c.ip">{{ name(c) }} · {{ c.ip }}</option>
        </select>
        <input v-model="fQ" class="input w-[210px]" placeholder="域名关键词，如 qq.com" @keyup.enter="loadAudit" />
        <select v-model="fStatus" class="input w-[120px]">
          <option value="all">全部结果</option>
          <option value="blocked">仅拦截</option>
          <option value="allowed">仅放行</option>
        </select>
        <button class="btn" @click="loadAudit">{{ loadingRows ? '查询中…' : '查询' }}</button>
        <button class="btn" :class="auditAuto ? 'text-ok' : ''" :title="auditAuto ? '每 5 秒自动拉取新增记录（仅本页可见时）' : '点此恢复实时刷新'" @click="toggleAuditAuto">{{ auditAuto ? '实时刷新：开' : '实时刷新：关' }}</button>
        <span v-if="auditUpdatedText" class="text-[11px] text-faint">更新于 {{ auditUpdatedText }}</span>
        <button class="btn" :class="hideBg ? '' : 'text-signal'" @click="hideBg = !hideBg">
          {{ hideBg ? '已隐藏系统自动流量' : '显示系统自动流量' }}
        </button>
        <span class="text-[12px] text-faint">共 {{ filtered.length }} 条<template v-if="hideBg">（另有 {{ rows.length - filtered.length }} 条系统自动流量已隐藏）</template></span>
      </div>
      <div class="card overflow-hidden">
        <table class="w-full">
          <thead><tr><th class="th" title="已转换为浏览器本地时间">时间（本地）</th><th class="th">设备</th><th class="th">域名</th><th class="th">应用</th><th class="th">结果</th></tr></thead>
          <tbody>
            <tr v-for="(e, i) in pagedAudit" :key="i" class="hover:bg-raised/60">
              <td class="td text-muted font-mono text-[12px]">{{ clock(e.time) }}</td>
              <td class="td text-muted">{{ ipName(e.client) }}</td>
              <td class="td">
                <div class="inline-flex items-center gap-1.5">
                  <span class="relative w-4 h-4 shrink-0 rounded bg-raised text-[10px] text-faint flex items-center justify-center overflow-hidden">
                    {{ (auditHost(e) || '?').slice(0, 1) }}
                    <img v-if="auditLogo(e)" :src="auditLogo(e)" class="absolute inset-0 w-full h-full object-contain bg-raised" loading="lazy" @error="auditLogoErr(e)" />
                  </span>
                  <span>{{ auditHost(e) }}</span>
                </div>
              </td>
              <td class="td text-muted">
                <template v-if="domainAppName(e.question && e.question.name)">{{ domainAppName(e.question && e.question.name) }}</template>
                <span v-else-if="isBackground(e.question && e.question.name)" class="text-faint">系统自动流量</span>
                <span v-else>—</span>
              </td>
              <td class="td">
                <span :class="isBlocked(e) ? 'text-danger' : 'text-ok'">{{ isBlocked(e) ? '拦截' : '放行' }}</span>
              </td>
            </tr>
            <tr v-if="!filtered.length"><td class="td text-faint" colspan="5">{{ loadingRows ? '查询中…' : '暂无记录' }}</td></tr>
          </tbody>
        </table>
      </div>
      <div class="flex items-center justify-between gap-3 text-[12px] text-muted">
        <span>第 {{ auditPage }} / {{ auditPages }} 页 · 每页 {{ pageSize }} 条</span>
        <div class="flex items-center gap-2">
          <button class="btn" :disabled="auditPage <= 1" @click="auditPage--">上一页</button>
          <button class="btn" :disabled="auditPage >= auditPages" @click="auditPage++">下一页</button>
        </div>
      </div>
    </template>

    <!-- 规则添加 -->
    <template v-else-if="tab === 'rules'">
      <div class="card p-5 space-y-3">
        <div class="label">新建规则</div>
        <div class="grid grid-cols-1 lg:grid-cols-4 gap-3">
          <input v-model="form.name" class="input" placeholder="规则名称，如：上课时段禁用娱乐" />
          <select v-model="form.type" class="input">
            <option value="block">拦截</option>
            <option value="allow">放行</option>
          </select>
          <div class="flex items-center gap-2">
            <input v-model="form.start" class="input w-full" placeholder="00:00" />
            <span class="text-faint text-[12px]">至</span>
            <input v-model="form.end" class="input w-full" placeholder="23:59" />
          </div>
          <input v-model="form.sites" class="input" placeholder="网址关键词（逗号分隔，可空）" />
        </div>

        <div class="flex flex-wrap gap-2">
          <button v-for="(d, i) in DAYS" :key="i" class="btn"
            :class="form.days.includes(i + 1) ? 'border-signal text-signal' : ''"
            @click="toggleArr(form.days, i + 1)">周{{ d }}</button>
          <span class="text-[11px] text-faint self-center">不选=每天</span>
        </div>

        <div class="grid grid-cols-1 lg:grid-cols-2 gap-4">
          <div>
            <div class="label mb-2">终端（可多选）</div>
            <div class="max-h-[150px] overflow-auto rounded-lg border border-line p-2 space-y-1">
              <label v-for="c in clients" :key="c.ip" class="flex items-center gap-2 text-[12px] px-1 py-0.5 hover:bg-raised/60 rounded">
                <input type="checkbox" v-model="form.users" :value="c.ip" />
                <span>{{ name(c) }}</span><span class="text-faint font-mono">{{ c.ip }}</span>
              </label>
            </div>
          </div>
          <div>
            <div class="label mb-2">应用（可多选，共 {{ apps.length }} 个特征）</div>
            <input v-model="ruleAppQuery" class="input w-full mb-2" placeholder="搜索应用 / 分类 / 包名 / 域名" />
            <div class="max-h-[150px] overflow-auto rounded-lg border border-line p-2 grid grid-cols-2 gap-1">
              <label v-for="a in ruleAppShown" :key="a.id" class="flex items-center gap-2 text-[12px] px-1 py-0.5 hover:bg-raised/60 rounded">
                <input type="checkbox" v-model="form.apps" :value="a.id" />
                <span class="truncate" :title="a.name + (a.cat ? ' · ' + a.cat : '')">{{ a.name }}</span>
                <span class="text-[10px] text-faint shrink-0">{{ a.cat }}</span>
              </label>
              <div v-if="!ruleAppShown.length" class="text-[12px] text-faint col-span-2">没有匹配的应用</div>
            </div>
            <div class="flex items-center gap-2 mt-1 flex-wrap">
              <span class="text-[11px] text-faint">匹配 {{ ruleAppList.length }} 个{{ ruleAppNew ? '，其中用户新增/导入 ' + ruleAppNew + ' 个（排最前）' : '' }}{{ (ruleAppShowAll || ruleAppQuery.trim()) ? '' : '，先显示前 300 个' }}</span>
              <button v-if="!ruleAppShowAll && !ruleAppQuery.trim() && ruleAppList.length > 300" class="btn h-6 px-2 text-[11px]" @click="ruleAppShowAll = true">显示全部 {{ ruleAppList.length }} 个</button>
            </div>
          </div>
        </div>

        <div class="flex items-center gap-3">
          <button class="btn btn-primary" :disabled="saving" @click="savePolicy">{{ saving ? '保存中…' : '保存规则' }}</button>
          <span class="text-[12px] text-faint">已选 {{ form.users.length }} 台终端 · {{ form.apps.length }} 个应用</span>
          <span v-if="toast" class="text-[12px] text-signal">{{ toast }}</span>
        </div>
      </div>

      <div class="card overflow-hidden">
        <table class="w-full">
          <thead><tr><th class="th">名称</th><th class="th">类型</th><th class="th">终端</th><th class="th">应用</th><th class="th">时段</th><th class="th">天数</th><th class="th text-right">操作</th></tr></thead>
          <tbody>
            <tr v-for="p in policies" :key="p.id" class="hover:bg-raised/60">
              <td class="td">{{ p.name }}</td>
              <td class="td"><span :class="(p.action || p.type) === 'block' ? 'text-danger' : 'text-ok'">{{ (p.action || p.type) === 'block' ? '拦截' : '放行' }}</span></td>
              <td class="td text-muted">{{ (p.users || '').split(',').filter(Boolean).length }} 台</td>
              <td class="td text-muted">{{ (p.apps || '').split(',').filter(Boolean).length }} 个</td>
              <td class="td text-muted">{{ p.windows || '全天' }}</td>
              <td class="td text-muted">{{ p.days === 'ALL' ? '每天' : (p.days || '—') }}</td>
              <td class="td text-right"><button class="btn btn-danger" @click="deletePolicy(p)">删除</button></td>
            </tr>
            <tr v-if="!policies.length"><td class="td text-faint" colspan="7">还没有规则</td></tr>
          </tbody>
        </table>
      </div>
    </template>

    <!-- 特征库 -->
    <template v-else-if="tab === 'apps'">
      <div class="card p-5 space-y-3">
        <div class="label">新增特征</div>
        <div class="grid grid-cols-1 lg:grid-cols-4 gap-3">
          <input v-model="newApp.name" class="input" placeholder="应用名称" />
          <input v-model="newApp.pkg" class="input" placeholder="包名（可空）" />
          <input v-model="newApp.domains" class="input lg:col-span-2" placeholder="域名，逗号分隔，如 example.com,api.example.com" />
        </div>
        <div class="flex items-center gap-3 flex-wrap">
          <button class="btn btn-primary" @click="addApp">添加</button>
          <input v-model="appQuery" class="input w-[220px]" placeholder="搜索应用 / 域名 / 包名" />
          <span class="text-[12px] text-faint">共 {{ apps.length }} 个应用</span>
        </div>
        <div class="flex items-center gap-3 flex-wrap pt-1 border-t border-line">
          <span class="text-[12px] text-faint">
            图标 {{ iconStatus ? iconStatus.have : '—' }} / {{ iconStatus ? iconStatus.total : apps.length }}
            · 来源：App Store {{ srcStats.itunes }} · 应用宝 {{ srcStats.yyb }} · Play {{ srcStats.play }}
          </span>
          <button class="btn" :disabled="iconBusy === 'batch'" @click="fetchIcons">{{ iconBusy === 'batch' ? '补齐中…' : '试补一批缺失（8 个，游标轮转）' }}</button>
          <button class="btn btn-primary" :disabled="iconBusy === 'fix' || (iconStatus && iconStatus.fixRunning)" @click="startIconFix">
            {{ (iconStatus && iconStatus.fixRunning) ? ('补缺中 ' + iconStatus.fixDone + '/' + iconStatus.fixTotal) : '一键补缺全部缺失图标（不覆盖已有）' }}
          </button>
          <button class="btn" @click="toggleIconAuto">{{ iconStatus && iconStatus.auto ? '定时自动补缺：开' : '定时自动补缺：关' }}</button>
        </div>
        <div class="text-[11px] text-faint leading-relaxed">
          未显示图标分两种：①「正在访问」里未归类的网站域名，会自动尝试抓该站官方 favicon（缓存 7 天），抓不到才显示首字圆标；② 少数应用官网已关停或下架（如天涯社区、拉勾部分包名），没有官方源可拉，宁可干净留空也不乱套其它 App 图标。卡片右上角「重拉图」可单独按包名重拉。
        </div>
        <div v-if="iconStatus && iconStatus.fixDone > 0" class="text-[12px] text-faint">
          补缺进度 {{ iconStatus.fixDone }}/{{ iconStatus.fixTotal }}：新补到 {{ iconStatus.fixChanged }} 个{{ iconStatus.fixFail ? ' · 暂无官方源保留首字圆标 ' + iconStatus.fixFail + ' 个' : '' }}
          <span v-if="iconStatus.fixRunning">（后台运行中，已自动更新列表）</span>
        </div>
        <!-- APP 适配进度：正在适配 / 最近适配 / 定时自动补缺健康状态（每 6 秒自动刷新） -->
        <div v-if="iconStatus" class="rounded-lg border border-line bg-raised/40 p-3 space-y-2">
          <div class="flex flex-wrap items-center gap-2 text-[12px]">
            <span class="label">APP 适配进度</span>
            <span class="px-1.5 py-0.5 rounded text-[11px]" :class="autoStateCls">{{ autoStateText }}</span>
            <span class="text-faint">
              定时自动补缺：{{ iconStatus.autoCron ? (iconStatus.autoCronRunning ? '已排程（每 10 分钟）' : '已排程，但 crond 未运行') : '未排程' }}
            </span>
            <span v-if="iconStatus.autoLast" class="text-faint">
              · 上次运行 {{ fmtMd(iconStatus.autoLast) }}（{{ iconStatus.autoLastMode === '--full' ? '一键补缺' : '定时巡检' }}）
              · 成功 {{ iconStatus.autoLastOk }} · 失败 {{ iconStatus.autoLastFail }} · 网站图标 {{ iconStatus.autoLastFav }}
            </span>
            <span class="text-faint ml-auto">每 6 秒自动刷新</span>
          </div>
          <div class="grid grid-cols-1 lg:grid-cols-2 gap-3">
            <div>
              <div class="label mb-1">正在适配（{{ adaptRunning.length }}）</div>
              <div v-if="adaptRunning.length" class="space-y-1.5">
                <div v-for="r in adaptRunning" :key="r.key + '|' + r.id" class="flex items-center gap-2 text-[12px]">
                  <span class="w-5 h-5 shrink-0 rounded bg-raised text-[9px] text-faint flex items-center justify-center overflow-hidden">{{ (r.name || r.id || '?').slice(0, 1) }}</span>
                  <span class="truncate max-w-[140px]" :title="r.id">{{ r.name || r.id }}</span>
                  <span class="text-faint shrink-0">{{ r.cat || '—' }}</span>
                  <span class="text-faint shrink-0">{{ r.store || '—' }}</span>
                  <span class="text-faint font-mono text-[10px] truncate max-w-[120px]" :title="'适配功能键：' + r.key">键 {{ r.key || '—' }}</span>
                  <span class="ml-auto text-faint shrink-0">{{ r.age }}s</span>
                </div>
              </div>
              <div v-else class="text-[12px] text-faint">当前没有正在适配的 APP</div>
            </div>
            <div>
              <div class="label mb-1">最近适配（{{ adaptRecent.length }}）</div>
              <div v-if="adaptRecent.length" class="space-y-1.5 max-h-[170px] overflow-auto">
                <div v-for="r in adaptRecent" :key="'r' + r.ts + '|' + r.id" class="flex items-center gap-2 text-[12px]">
                  <span class="w-5 h-5 shrink-0 rounded bg-raised text-[9px] text-faint flex items-center justify-center overflow-hidden">{{ (r.name || r.id || '?').slice(0, 1) }}</span>
                  <span class="truncate max-w-[140px]" :title="r.id">{{ r.name || r.id }}</span>
                  <span class="text-faint shrink-0">{{ r.cat || '—' }}</span>
                  <span class="text-faint shrink-0">{{ r.store || '—' }}</span>
                  <span class="text-faint font-mono text-[10px] truncate max-w-[110px]" :title="'适配功能键：' + r.key">键 {{ r.key || '—' }}</span>
                  <span class="ml-auto shrink-0" :class="r.result === 'ok' ? 'text-ok' : 'text-faint'">{{ r.result === 'ok' ? '已适配' : '失败' }}</span>
                  <span class="text-faint shrink-0">{{ r.age }}s 前</span>
                </div>
              </div>
              <div v-else class="text-[12px] text-faint">还没有适配完成记录</div>
            </div>
          </div>
        </div>
        <div class="flex flex-wrap items-center gap-1.5 pt-2 border-t border-line">
          <button v-for="c in ['全部', ...APP_CATS]" :key="c"
            :class="['px-2.5 py-1 rounded text-[12px]', catFilter === c ? 'bg-primary text-white' : 'bg-raised text-muted']"
            @click="catFilter = c">{{ c }}</button>
        </div>
      </div>

      <!-- 搜刮商店新应用 -->
      <div class="card">
        <div class="card-header">
          <span class="card-title">搜刮商店应用</span>
          <span class="text-[11px] text-faint">自动识别已收录并默认隐藏，列表里显示的都是可以直接勾选导入的新应用</span>
        </div>
        <div class="card-body space-y-3">
          <div class="flex flex-wrap items-center gap-2">
            <select v-model="scanSrc" class="input w-[140px]">
              <option value="yyb">应用宝</option>
              <option value="play">Google Play</option>
            </select>
            <select v-model="scanMode" class="input w-[240px]">
              <template v-if="scanSrc === 'yyb'">
                <option value="hot">热门全量（榜单+分类+热词，约 2100 个）</option>
                <option value="top">热门精选（核心榜单，约 320 个）</option>
                <option value="kw">关键词搜索（多个词用空格分隔）</option>
              </template>
              <template v-else>
                <option value="hot">热门全量（分类+热词，约 2000~2400 个，首次约 3~5 分钟）</option>
                <option value="top">热门精选（核心分类，约 310 个，首次约 30 秒）</option>
                <option value="top">热门精选（23 个核心分类，约 800 个）</option>
                <option value="new">新品与效率精选（约 300 个）</option>
                <option value="kw">关键词搜索（多个词用空格分隔，最多 30 词）</option>
              </template>
            </select>
            <input v-if="scanMode === 'kw'" v-model="scanQ" class="input w-[240px]" placeholder="如：短剧 小说 AI（空格分隔多词）" @keyup.enter="scanSearch" />
            <select v-if="scanMode !== 'kw'" v-model="scanLimit" class="input w-[170px]" title="单次最大返回条数">
              <option :value="200">上限 200 条</option>
              <option :value="500">上限 500 条</option>
              <option :value="1000">上限 1000 条</option>
              <option :value="2000">上限 2000 条</option>
              <option :value="5000">{{ scanSrc === 'play' ? '尽量全部（数千，上限 5000）' : '全部（约 2100 个，上限 5000）' }}</option>
            </select>
<button class="btn btn-primary" :disabled="scanBusy" @click="scanSearch">{{ scanBusy ? (scanSrc === 'play' ? (scanMode === 'kw' ? '搜索中…（约 10~20 秒）' : (scanMode === 'hot' ? '搜索中…（首次全量约 3~5 分钟，缓存后秒开）' : '搜索中…（首次约 30 秒，缓存后秒开）')) : (scanMode === 'hot' ? '搜索中…（全量约 15 秒）' : '搜索中…')) : '搜索' }}</button>
          </div>
          <div v-if="scanMsg" class="text-[12px] text-signal">{{ scanMsg }}</div>

          <div v-if="scanItems.length" class="space-y-2">
            <div class="flex flex-wrap items-center gap-x-3 gap-y-2 text-[12px] text-muted">
              <span>共 {{ scanItems.length }} 个：可添加 {{ scanFreshCount }} 个、已收录 {{ scanHaveCount }} 个</span>
              <label class="inline-flex items-center gap-1 cursor-pointer select-none">
                <input type="checkbox" v-model="scanHideHave" /> 隐藏已收录
              </label>
              <span class="text-faint">|</span>
              <span>已勾选 {{ scanSelCount }}</span>
              <button class="btn h-7 px-2 text-[11px]" :disabled="scanBusy" @click="scanTogglePage(true)">全选本页</button>
              <button class="btn h-7 px-2 text-[11px]" :disabled="scanBusy" @click="scanToggleAllFresh(true)">全选全部新应用</button>
              <button class="btn h-7 px-2 text-[11px]" :disabled="scanBusy" @click="scanToggleAllFresh(false)">清空勾选</button>
              <button class="btn btn-primary h-7 px-2 text-[11px]" :disabled="scanBusy || scanSelCount === 0" @click="scanImport">导入已选（{{ scanSelCount }}）</button>
            </div>
            <div class="flex flex-wrap items-center justify-between gap-2 text-[12px] text-faint">
              <span>当前显示 {{ scanVisibleItems.length }} 个（第 {{ Math.min(scanPage, scanPages) }} / {{ scanPages }} 页，每页 {{ scanPerPage }} 个）</span>
              <div class="flex items-center gap-1">
                <button class="btn h-7 px-2 text-[11px]" :disabled="scanPage <= 1" @click="scanPage = 1">首页</button>
                <button class="btn h-7 px-2 text-[11px]" :disabled="scanPage <= 1" @click="scanPage = Math.max(1, scanPage - 1)">上一页</button>
                <button class="btn h-7 px-2 text-[11px]" :disabled="scanPage >= scanPages" @click="scanPage = Math.min(scanPages, scanPage + 1)">下一页</button>
                <button class="btn h-7 px-2 text-[11px]" :disabled="scanPage >= scanPages" @click="scanPage = scanPages">末页</button>
              </div>
            </div>
            <div class="max-h-[420px] overflow-auto rounded-[4px] border border-line divide-y divide-line">
              <label v-for="it in scanPageItems" :key="it.pkg"
                class="flex items-center gap-3 px-3 py-2 text-[12px]"
                :title="it.have === 'yes' ? '已在特征库中：' + (it.hit || it.name) : it.name"
                :class="it.have === 'yes' ? 'opacity-45 cursor-not-allowed' : 'hover:bg-raised/60 cursor-pointer'">
                <input type="checkbox" :checked="!!scanSel[it.pkg]" :disabled="it.have === 'yes' || scanBusy" @change="scanToggle(it)" />
                <span class="relative w-6 h-6 rounded bg-raised shrink-0 overflow-hidden flex items-center justify-center">
                  <img v-if="scanIconUrl(it)" :src="scanIconUrl(it)" class="w-6 h-6 object-contain" loading="lazy" @error="onScanImgErr(it)" />
                  <span v-else class="w-6 h-6 bg-primary/15 text-primary text-[11px] flex items-center justify-center">{{ (it.name || '?').slice(0, 1) }}</span>
                </span>
                <span class="flex-1 truncate">{{ it.name || it.pkg.split('.').pop() }}</span>
                <span class="text-[11px] text-faint font-mono truncate max-w-[220px] hidden sm:inline">{{ it.pkg }}</span>
                <span class="tag text-[10px]">{{ it.cat || '工具' }}</span>
                <span v-if="it.have === 'yes'" class="tag text-[10px] text-signal" :title="'匹配已有：' + (it.hit || it.name)">已收录</span>
              </label>
              <div v-if="!scanPageItems.length" class="px-3 py-4 text-[12px] text-faint">
                {{ scanFreshCount === 0 ? '这批结果已全部收录进特征库了。可换「关键词搜索」或点上方「关键词」换个方向搜刮。' : '本页没有未收录的应用。' }}
              </div>
            </div>
          </div>
          <div v-else-if="!scanBusy" class="text-[12px] text-faint">选择来源和模式后点「搜索」。应用宝默认「热门全量」约 15 秒搜出约 2100 个去重手机应用；Google Play「热门全量」首次约 3~5 分钟（后台搜刮、页面自动等待，结果缓存 20 分钟，再次搜索秒开），均可搜出数千去重应用。已收录的默认自动隐藏。</div>
        </div>
      </div>

      <div v-for="cat in cats" :key="cat.name" class="space-y-2">
        <div class="text-[12px] text-muted px-1">{{ cat.name }} <span class="text-faint">({{ cat.list.length }})</span></div>
        <div class="grid grid-cols-2 lg:grid-cols-4 gap-2">
          <div v-for="a in cat.list" :key="a.id" class="card p-3 space-y-2">
            <div class="flex items-center gap-3">
              <img v-if="iconUrlOf(a.id, a)" :src="iconUrlOf(a.id, a)" class="w-9 h-9 rounded-lg bg-raised object-contain shrink-0" @error="onAppImgErr(a)" />
              <div v-else class="w-9 h-9 rounded-lg bg-primary/15 text-primary text-[13px] font-medium flex items-center justify-center shrink-0">{{ (a.name || '?').slice(0, 1) }}</div>
              <div class="min-w-0 flex-1">
                <div class="text-[13px] truncate">{{ a.name }}<span v-if="srcOf(a.id)" class="tag ml-1.5 text-[10px]">{{ srcOf(a.id) }}</span></div>
                <div class="text-[11px] text-faint font-mono truncate">{{ a.pkg || (a.domains || []).join(',') }}</div>
              </div>
              <button v-if="!a.builtin" class="btn btn-danger h-7 px-2 text-[11px]" @click="deleteApp(a)">删除</button>
            </div>
            <div class="flex items-center gap-1.5">
              <select :value="a.cat" class="input h-7 px-1.5 text-[11px] flex-1 min-w-0" :disabled="catSaving === a.id" @change="changeAppCat(a, $event.target.value)">
                <option v-for="c in APP_CATS" :key="c" :value="c">{{ c }}</option>
              </select>
              <button class="btn h-7 px-2 text-[11px]" :disabled="iconOneBusy === a.id" title="按包名从应用商店详情页重新拉取该应用自己的图标" @click="refetchOneIcon(a)">{{ iconOneBusy === a.id ? '拉取中' : '重拉图' }}</button>
            </div>
          </div>
        </div>
      </div>
      <div v-if="!cats.length" class="card p-6 text-[13px] text-faint">没有匹配的应用</div>
    </template>

    <!-- 图标选择器 -->
    <div v-if="iconPicker" class="fixed inset-0 z-50 flex items-center justify-center bg-black/60 p-4" @click.self="iconPicker = null">
      <div class="bg-surface border border-line rounded-[6px] w-full max-w-[860px] max-h-[80vh] flex flex-col shadow-xl">
        <div class="flex items-center justify-between gap-3 px-4 h-12 border-b border-line shrink-0">
          <div class="min-w-0">
            <span class="text-[13px] font-medium">选择图标</span>
            <span class="text-[11px] text-faint ml-2 truncate">{{ iconPicker.name }}</span>
          </div>
          <button class="btn h-7 px-2 text-[11px]" @click="iconPicker = null">关闭</button>
        </div>
        <div class="flex items-center gap-1 px-4 pt-2 shrink-0">
          <button class="h-7 px-3 text-[12px] rounded-t-[4px] border-b-2"
            :class="pickerTab === 'local' ? 'border-primary text-ink' : 'border-transparent text-muted hover:text-ink'"
            @click="switchTab('local')">本地图标包 ({{ iconLib.length || '…' }})</button>
          <button class="h-7 px-3 text-[12px] rounded-t-[4px] border-b-2"
            :class="pickerTab === 'miot' ? 'border-primary text-ink' : 'border-transparent text-muted hover:text-ink'"
            @click="switchTab('miot')">米家产品库 ({{ miotMeta.total || '…' }})</button>
          <span class="flex-1"></span>
          <button class="btn h-7 px-2 text-[11px]" @click="clearIcon">恢复默认</button>
          <button class="btn h-7 px-2 text-[11px]" title="用图片地址" @click="iconPicker = null; setDeviceIcon({ mac: iconPicker.mac })">自定义 URL</button>
        </div>

        <!-- 本地图标包 -->
        <template v-if="pickerTab === 'local'">
          <div class="flex items-center gap-2 px-4 py-2 border-b border-line shrink-0 flex-wrap">
            <input v-model="iconQuery" class="input h-7 text-[12px] w-[180px]" placeholder="搜索型号 / 品牌" />
            <select v-model="iconBrand" class="input h-7 py-0 text-[12px] w-[150px]">
              <option value="">全部品牌</option>
              <option v-for="br in iconBrands" :key="br" :value="br">{{ br }}</option>
            </select>
            <span class="text-[11px] text-faint">{{ iconFiltered.length }} / {{ iconLib.length }}</span>
          </div>
          <div class="flex-1 overflow-auto p-3">
            <div v-if="!iconLibLoaded" class="text-[12px] text-faint p-4">图标库加载中…</div>
            <div v-else-if="!iconFiltered.length" class="text-[12px] text-faint p-4">没有匹配的图标（图标包可能未安装）</div>
            <div v-else class="grid grid-cols-4 sm:grid-cols-6 lg:grid-cols-8 gap-2">
              <button v-for="ic in iconFiltered" :key="ic.f"
                class="flex flex-col items-center gap-1 p-2 rounded-[4px] border border-line hover:border-primary hover:bg-raised transition-colors"
                :title="ic.b + ' · ' + ic.n"
                @click="pickIcon(ic.f)">
                <img :src="ICONBASE + 'icons-lib/' + ic.f" class="w-10 h-10 object-contain" loading="lazy" @error="e => e.target.style.opacity = 0.2" />
                <span class="text-[9px] text-faint truncate w-full text-center">{{ ic.n.trim() }}</span>
              </button>
            </div>
          </div>
        </template>

        <!-- 米家产品库 -->
        <template v-else>
          <div class="flex items-center gap-2 px-4 py-2 border-b border-line shrink-0 flex-wrap">
            <select v-model="miotCat" class="input h-7 py-0 text-[12px] w-[130px]" @change="miotFilterChanged">
              <option value="">全部分类</option>
              <option v-for="c in miotMeta.cats" :key="c.n" :value="c.n">{{ c.n }} ({{ c.c }})</option>
            </select>
            <select v-model="miotBrand" class="input h-7 py-0 text-[12px] w-[140px]" @change="miotFilterChanged">
              <option value="">全部品牌</option>
              <option v-for="br in miotMeta.brands" :key="br.n" :value="br.n">{{ br.n }} ({{ br.c }})</option>
            </select>
            <input v-model="miotQ" class="input h-7 text-[12px] w-[160px]" placeholder="型号 / 名称 / 品牌" @keyup.enter="miotFilterChanged" />
            <button class="btn h-7 px-2 text-[11px]" :disabled="miotBusy" @click="miotFilterChanged">查询</button>
            <span class="text-[11px] text-faint">{{ miotTotal }} 个</span>
          </div>
          <div class="flex-1 overflow-auto p-3">
            <div v-if="miotBusy && !miotItems.length" class="text-[12px] text-faint p-4">加载中…</div>
            <div v-else-if="!miotItems.length" class="text-[12px] text-faint p-4">没有匹配的产品</div>
            <div v-else class="grid grid-cols-4 sm:grid-cols-6 lg:grid-cols-8 gap-2">
              <button v-for="it in miotItems" :key="it.m"
                class="flex flex-col items-center gap-1 p-2 rounded-[4px] border border-line hover:border-primary hover:bg-raised transition-colors"
                :title="it.b + ' · ' + it.n + ' · ' + it.m"
                @click="pickMiot(it)">
                <img :src="it.i" class="w-10 h-10 object-contain" loading="lazy" @error="e => e.target.style.opacity = 0.2" />
                <span class="text-[9px] text-faint truncate w-full text-center">{{ it.n }}</span>
              </button>
            </div>
          </div>
          <div class="flex items-center justify-between gap-2 px-4 py-2 border-t border-line shrink-0 text-[11px] text-muted">
            <span>第 {{ miotPage }} / {{ miotPages }} 页 · 共 {{ miotTotal }} 个</span>
            <div class="flex gap-2">
              <button class="btn h-7 px-2 text-[11px]" :disabled="miotPage <= 1 || miotBusy" @click="miotGoPage(-1)">上一页</button>
              <button class="btn h-7 px-2 text-[11px]" :disabled="miotPage >= miotPages || miotBusy" @click="miotGoPage(1)">下一页</button>
            </div>
          </div>
        </template>
      </div>
    </div>
  </div>
</template>
