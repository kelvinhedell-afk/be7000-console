<script setup>
import { ref, computed, onMounted, onUnmounted, onActivated, onDeactivated } from 'vue'
import { enqueue } from '../queue'

const HOST = location.hostname
const CGI = 'http://' + HOST + ':9002/cgi-bin/'
const ICON = 'http://' + HOST + ':9002/icons/'
const token = () => localStorage.getItem('sd_token') || ''

const sys = ref(null)
const metrics = ref(null)
const clients = ref([])
const apps = ref([])
const rows = ref([])
const samples = ref([])
const lastOk = ref(0)
const nowTick = ref(Date.now())
let lastReload = 0
const inflight = {}
const memSamples = ref([])
let prevPort = null
const prevPorts = {}
const portRates = ref({})
let prevCpu = null
let prevCores = null
let metricsTimer = null
let extraTimer = null
let watchdogTimer = null
let wanTimer = null

async function cgi(path, ms) {
  const limit = ms || 12000
  const ctl = new AbortController()
  let hardTimer
  const hard = new Promise((_, reject) => {
    hardTimer = setTimeout(() => { try { ctl.abort() } catch (e) { } reject(new Error('timeout')) }, limit)
  })
  try {
    const req = fetch(CGI + path, { headers: { Authorization: token() }, cache: 'no-store', signal: ctl.signal })
      .then(r => { if (!r.ok) throw new Error('HTTP ' + r.status); return r.json() })
    return await Promise.race([req, hard])
  } finally { clearTimeout(hardTimer) }
}
// uhttpd 串行处理 CGI，这里也用串行队列，避免并发排队导致超时
function qcg(path, ms, method) {
  const key = path.replace(/[?&]t=\d+/, '')
  return enqueue(key, () => cgi(path, ms, method))
}


// 时间戳锁：超过 15 秒视为失效，避免请求挂死后永远不再轮询
const LOCK_TTL = 15000
function begin(k) {
  const t = inflight[k]
  if (t && Date.now() - t < LOCK_TTL) return false
  inflight[k] = Date.now()
  return true
}
function end(k) { inflight[k] = 0 }
function resetLocks() { for (const k of Object.keys(inflight)) inflight[k] = 0 }

function fmt(n) {
  n = Number(n) || 0
  if (n >= 1073741824) return (n / 1073741824).toFixed(2) + ' GB'
  if (n >= 1048576) return (n / 1048576).toFixed(1) + ' MB'
  if (n >= 1024) return (n / 1024).toFixed(0) + ' KB'
  return n + ' B'
}
function rate(n) {
  n = Number(n) || 0
  if (n >= 1048576) return (n / 1048576).toFixed(1) + ' MB/s'
  if (n >= 1024) return (n / 1024).toFixed(1) + ' KB/s'
  return Math.round(n) + ' B/s'
}
function devName(c) {
  const mac = (c.mac || '').toUpperCase()
  return remarks.value[mac] || devNames.value[mac] || c.remark || c.host || c.ip
}
async function loadRemarks() {
  try { const d = await qcg('remark', 10000); if (d && d.remarks) remarks.value = d.remarks } catch (e) { }
}
async function loadDevNames() {
  try { const d = await qcg('devnames', 10000); if (d && d.devices) devNames.value = d.devices } catch (e) { }
}

function up(sec) {
  sec = Number(sec) || 0
  const d = Math.floor(sec / 86400), h = Math.floor(sec % 86400 / 3600), m = Math.floor(sec % 3600 / 60)
  return (d ? d + 'd ' : '') + h + 'h ' + m + 'm'
}

async function loadWan() {
  if (!begin('wan')) return
  try { wan.value = await qcg('wan', 6000) } catch (e) { } finally { end('wan') }
}

async function loadSys() {
  if (!begin('sys')) return
  try { sys.value = await qcg('sysinfo', 8000); lastOk.value = Date.now() } catch (e) { } finally { end('sys') }
}
async function loadExtras() {
  if (!begin('extras')) return
  try {
    try { const d = await qcg('clients?action=clients', 8000); if (Array.isArray(d)) clients.value = d } catch (e) { }
    try { const d = await qcg('conn', 5000); if (d) conn.value = d } catch (e) { }
    if (!apps.value.length) { try { const d = await qcg('apps', 8000); if (Array.isArray(d) && d.length) apps.value = d } catch (e) { } }
    if (!inflight.act || Date.now() - inflight.act > 60000) {
      inflight.act = Date.now()
      try { const d = await qcg('activity?limit=200', 10000); if (d && d.data) rows.value = d.data } catch (e) { }
    }
  } finally { end('extras') }
}

async function tick() {
  if (!begin('tick')) return
  try {
    const d = await qcg('metrics?t=' + Date.now(), 6000)
    metrics.value = d
    const now = Date.now()
    const w = d['pppoe-wan'] || d.eth3 || { rx: 0, tx: 0 }
    if (prevPort) {
      const dt = (now - prevPort.t) / 1000
      if (dt > 0 && dt < 60) {
        samples.value.push([Math.max(0, (w.tx - prevPort.tx) / dt), Math.max(0, (w.rx - prevPort.rx) / dt)])
        if (samples.value.length > 60) samples.value.shift()
      }
    }
    prevPort = { t: now, tx: w.tx, rx: w.rx }
    const rates = {}
    for (const k of ['eth0', 'eth1', 'eth2', 'eth3']) {
      const cur = d[k]
      if (!cur) continue
      const pv = prevPorts[k]
      if (pv) {
        const dt = (now - pv.t) / 1000
        if (dt > 0 && dt < 60) {
          rates[k] = { rx: Math.max(0, (cur.rx - pv.rx) / dt), tx: Math.max(0, (cur.tx - pv.tx) / dt) }
        }
      }
      prevPorts[k] = { t: now, rx: cur.rx, tx: cur.tx }
    }
    portRates.value = rates
    if (d.cpu && d.mem) {
      if (prevCpu) {
        const dt = d.cpu.total - prevCpu.total
        const di = d.cpu.idle - prevCpu.idle
        cpuPct.value = dt > 0 ? Math.max(0, Math.min(100, (1 - di / dt) * 100)) : 0
      }
      if (prevCores && d.cores && d.cores.length === prevCores.length) {
        corePct.value = d.cores.map((c, i) => {
          const t = c.total - prevCores[i].total
          const id = c.idle - prevCores[i].idle
          return t > 0 ? Math.max(0, Math.min(100, (1 - id / t) * 100)) : 0
        })
      }
      prevCpu = { total: d.cpu.total, idle: d.cpu.idle }
      prevCores = d.cores ? d.cores.map(c => ({ total: c.total, idle: c.idle })) : null
      memUsed.value = (d.mem.total - d.mem.available) / 1024
      memTotal.value = d.mem.total / 1024
      const mp = memTotal.value > 0 ? (1 - d.mem.available / d.mem.total) * 100 : 0
      memSamples.value.push(mp)
      if (memSamples.value.length > 60) memSamples.value.shift()
      temp.value = d.temp
    }
    lastOk.value = Date.now()
  } catch (e) {
  } finally { end('tick') }
}

const conn = ref(null)
const flow = ref(null)
const wan = ref(null)
const devNames = ref({})
const remarks = ref({})
const cpuPct = ref(0)
const corePct = ref([0, 0, 0, 0])
const memUsed = ref(0)
const memTotal = ref(1)
const temp = ref(0)
const isPhone = ref(false)
function detectPhone() {
  const coarse = window.matchMedia('(pointer: coarse)').matches
  isPhone.value = (coarse && window.innerWidth < 1024) || window.innerWidth < 768
}

const online = computed(() => clients.value.filter(c => c.online).length)
// 今日流量统一按路由器 WAN 口统计，上下行分开展示
const todayDown = computed(() => wan.value ? wan.value.rx : clients.value.reduce((s, c) => s + (c.today_down || 0), 0))
const todayUp = computed(() => wan.value ? wan.value.tx : clients.value.reduce((s, c) => s + (c.today_up || 0), 0))
const last = computed(() => samples.value[samples.value.length - 1] || [0, 0])
const memPct = computed(() => Math.round((memUsed.value / Math.max(1, memTotal.value)) * 100))

const chart = computed(() => {
  const arr = samples.value.slice()
  while (arr.length < 60) arr.unshift([0, 0])
  const W = 900, H = 170, pad = 4
  const max = Math.max(1, ...arr.map(s => Math.max(s[0], s[1])))
  const line = idx => arr.map((s, i) => {
    const x = pad + (W - pad * 2) * (i / (arr.length - 1))
    const y = H - pad - (s[idx] / max) * (H - pad * 2)
    return x.toFixed(1) + ',' + y.toFixed(1)
  }).join(' ')
  return { up: line(0), down: line(1) }
})
const memChart = computed(() => {
  const arr = memSamples.value.slice()
  if (!arr.length) return ''
  while (arr.length < 60) arr.unshift(arr[0])
  const W = 520, H = 70, pad = 3
  let mn = Math.min(...arr), mx = Math.max(...arr)
  if (mx - mn < 8) { const mid = (mx + mn) / 2; mn = Math.max(0, mid - 4); mx = Math.min(100, mid + 4) }
  const span = Math.max(1, mx - mn)
  return arr.map((v, i) => (pad + (W - pad * 2) * (i / (arr.length - 1))).toFixed(1) + ',' + (H - pad - ((v - mn) / span) * (H - pad * 2)).toFixed(1)).join(' ')
})

function appOf(name) {
  for (const a of apps.value) {
    for (const d of (a.domains || [])) {
      if (name === d || name.endsWith('.' + d)) return a
    }
  }
  return null
}
const visiting = computed(() => {
  const hit = {}
  for (const e of rows.value) {
    const n = e.question && e.question.name
    if (!n) continue
    const a = appOf(n)
    if (a) hit[a.id] = (hit[a.id] || 0) + 1
  }
  return Object.keys(hit).map(id => apps.value.find(a => a.id === id)).filter(Boolean)
    .sort((a, b) => hit[b.id] - hit[a.id]).slice(0, 10)
})
const urls = computed(() => {
  const m = {}
  for (const e of rows.value) {
    const n = e.question && e.question.name
    if (n) m[n] = (m[n] || 0) + 1
  }
  return Object.keys(m).sort((a, b) => m[b] - m[a]).slice(0, 6).map(k => ({ name: k, n: m[k] }))
})
const topDevices = computed(() => clients.value.slice().sort((a, b) => (b.today_up + b.today_down) - (a.today_up + a.today_down)).slice(0, 8))
const topRate = computed(() => clients.value.slice().sort((a, b) => (b.rate_up + b.rate_down) - (a.rate_up + a.rate_down)).slice(0, 8))
const COLORS = ['#F5A524', '#6EA8FE', '#3DD68C', '#F0584A', '#B794F6', '#4FD1C5', '#E2B93B']
const catShare = computed(() => {
  const m = {}
  for (const a of visiting.value) m[a.cat || '其他'] = (m[a.cat || '其他'] || 0) + 1
  const keys = Object.keys(m).sort((a, b) => m[b] - m[a])
  const total = keys.reduce((s, k) => s + m[k], 0) || 1
  let acc = 0
  const parts = keys.map((k, i) => {
    const from = acc
    acc += (m[k] / total) * 100
    return { name: k, n: m[k], pct: Math.round((m[k] / total) * 100), color: COLORS[i % COLORS.length], from, to: acc }
  })
  const gradient = parts.map(p => p.color + ' ' + p.from.toFixed(1) + '% ' + p.to.toFixed(1) + '%').join(', ')
  return { parts, gradient, total: keys.reduce((s, k) => s + m[k], 0) }
})
const maxToday = computed(() => Math.max(1, ...topDevices.value.map(c => c.today_up + c.today_down)))

function watchdog() {
  nowTick.value = Date.now()
  if (!lastOk.value) return
  const age = Date.now() - lastOk.value
  if (age > 30000) resetLocks()
  if (age > 180000 && document.visibilityState === 'visible' && Date.now() - lastReload > 600000) {
    lastReload = Date.now()
    location.reload()
  }
}

function onVisible() {
  if (document.visibilityState !== 'visible') return
  resetLocks()
  loadSys(); loadExtras(); tick(); loadWan(); loadDevNames(); loadRemarks()
}

const staleSec = computed(() => lastOk.value ? Math.floor((nowTick.value - lastOk.value) / 1000) : -1)

function startTimers() {
  stopTimers()
  detectPhone()
  loadSys(); loadExtras(); tick(); loadWan(); loadDevNames(); loadRemarks()
  metricsTimer = setInterval(tick, 1000)
  extraTimer = setInterval(() => { loadExtras(); loadSys() }, 10000)
  wanTimer = setInterval(loadWan, 30000)
  watchdogTimer = setInterval(watchdog, 1000)
}

function stopTimers() {
  clearInterval(metricsTimer); clearInterval(extraTimer); clearInterval(watchdogTimer); clearInterval(wanTimer)
}

onMounted(() => {
  detectPhone()
  window.addEventListener('resize', detectPhone)
  startTimers()
  document.addEventListener('visibilitychange', onVisible)
})
onActivated(() => { startTimers() })
onDeactivated(() => { stopTimers() })
onUnmounted(() => {
  stopTimers()
  document.removeEventListener('visibilitychange', onVisible)
  window.removeEventListener('resize', detectPhone)
})
</script>

<template>
  <div class="grid grid-cols-1 xl:grid-cols-[1fr_320px] gap-4">
    <div class="space-y-4 min-w-0">
      <div class="flex items-center justify-between text-[11px]" :class="staleSec > 15 ? 'text-danger' : 'text-faint'">
        <span>
          <span v-if="staleSec < 0">数据加载中…</span>
          <span v-else-if="staleSec <= 5">数据实时更新中</span>
          <span v-else>数据已 {{ staleSec }} 秒未更新</span>
        </span>
        <button class="btn h-6 px-2 text-[11px]" @click="resetLocks(); loadSys(); loadExtras(); tick()">立即刷新</button>
      </div>
      <!-- stats -->
      <div class="grid grid-cols-2 lg:grid-cols-3 2xl:grid-cols-6 gap-3">
        <div class="small-box">
          <div class="small-box-label">联网状态</div>
          <div class="small-box-value" :class="sys && sys.wan ? 'text-ok' : 'text-danger'">{{ sys && sys.wan ? '已联网' : '未联网' }}</div>
          <span class="small-box-icon" :class="sys && sys.wan ? 'bg-ok/15 text-ok' : 'bg-danger/15 text-danger'">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><path d="M5 12.5a10 10 0 0114 0M8 15.5a6 6 0 018 0M12 19h.01"/></svg>
          </span>
        </div>
        <div class="small-box">
          <div class="small-box-label">在线 APP</div>
          <div class="small-box-value">{{ visiting.length }}</div>
          <span class="small-box-icon bg-primary/15 text-primary">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8"><path d="M4 5h16v12H4zM9 21h6M12 17v4"/></svg>
          </span>
        </div>
        <div class="small-box">
          <div class="small-box-label">在线用户</div>
          <div class="small-box-value">{{ online }}</div>
          <span class="small-box-icon bg-info/15 text-info">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><path d="M16 19v-1a4 4 0 00-4-4H7a4 4 0 00-4 4v1M9.5 7a3 3 0 106 0 3 3 0 00-6 0M17 11a3 3 0 100-6M21 19v-1a4 4 0 00-3-3.8"/></svg>
          </span>
        </div>
        <div class="small-box">
          <div class="small-box-label">连接数</div>
          <div class="small-box-value">{{ conn ? (conn.total || 0) : '—' }}</div>
          <span class="small-box-icon bg-signal/15 text-signal">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><path d="M10 13a5 5 0 007 0l2-2a5 5 0 00-7-7l-1 1M14 11a5 5 0 00-7 0l-2 2a5 5 0 007 7l1-1"/></svg>
          </span>
        </div>
        <div class="small-box">
          <div class="small-box-label">今日下行 · WAN</div>
          <div class="small-box-value text-signal text-[18px]">{{ wan ? fmt(todayDown) : '—' }}</div>
          <span class="small-box-icon bg-signal/15 text-signal">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><path d="M12 4v14m0 0l5-5m-5 5l-5-5"/></svg>
          </span>
        </div>
        <div class="small-box">
          <div class="small-box-label">今日上行 · WAN</div>
          <div class="small-box-value text-info text-[18px]">{{ wan ? fmt(todayUp) : '—' }}</div>
          <span class="small-box-icon bg-info/15 text-info">
            <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><path d="M12 20V6m0 0l5 5m-5-5l-5 5"/></svg>
          </span>
        </div>
      </div>

      <!-- realtime traffic -->
      <div class="card">
        <div class="card-header">
          <span class="card-title">实时流量（WAN）</span>
          <div class="card-tools">
            <span class="inline-flex items-center gap-1.5"><span class="w-1.5 h-1.5 rounded-full bg-info"></span>上行</span>
            <span class="inline-flex items-center gap-1.5"><span class="w-1.5 h-1.5 rounded-full bg-signal"></span>下行</span>
          </div>
        </div>
        <div class="card-body">
        <div class="flex gap-6">
          <div class="w-[110px] shrink-0 flex flex-col justify-center gap-4">
            <div><div class="label">实时上行</div><div class="text-[17px] font-semibold tabular-nums text-info mt-0.5">{{ rate(last[0]) }}</div></div>
            <div><div class="label">实时下行</div><div class="text-[17px] font-semibold tabular-nums text-signal mt-0.5">{{ rate(last[1]) }}</div></div>
          </div>
          <svg viewBox="0 0 900 170" preserveAspectRatio="none" class="flex-1 h-[170px]">
            <polyline :points="chart.up" fill="none" stroke="#6EA8FE" stroke-width="1.6" />
            <polyline :points="chart.down" fill="none" stroke="#F5A524" stroke-width="1.6" />
          </svg>
        </div>
        <div class="flex justify-between text-[10px] text-faint mt-1"><span>-60s</span><span>-30s</span><span>现在</span></div>
        </div>
      </div>

      <!-- run status -->
      <div class="card">
        <div class="card-header"><span class="card-title">运行状态</span></div>
        <div class="card-body">
        <div class="flex items-center gap-8 flex-wrap">
          <div class="flex gap-4">
            <div v-for="(p, i) in corePct" :key="i" class="text-center">
              <svg width="54" height="54" viewBox="0 0 54 54">
                <circle cx="27" cy="27" r="21" fill="none" stroke="rgba(255,255,255,.08)" stroke-width="5" />
                <circle cx="27" cy="27" r="21" fill="none" :stroke="p >= 80 ? '#F0584A' : (p >= 40 ? '#F5A524' : '#6EA8FE')" stroke-width="5"
                  stroke-linecap="round" :stroke-dasharray="132" :stroke-dashoffset="132 * (1 - Math.min(100, p) / 100)" transform="rotate(-90 27 27)" />
              </svg>
              <div class="text-[11px] text-ink tabular-nums mt-1">{{ Math.round(p) }}%</div>
              <div class="text-[10px] text-faint">CPU {{ i }}</div>
            </div>
          </div>
          <div class="flex items-center gap-4">
            <div class="text-center">
              <svg width="76" height="76" viewBox="0 0 76 76">
                <circle cx="38" cy="38" r="30" fill="none" stroke="rgba(255,255,255,.08)" stroke-width="7" />
                <circle cx="38" cy="38" r="30" fill="none" stroke="#F5A524" stroke-width="7" stroke-linecap="round"
                  :stroke-dasharray="188" :stroke-dashoffset="188 * (1 - memPct / 100)" transform="rotate(-90 38 38)" />
              </svg>
              <div class="text-[15px] font-semibold tabular-nums -mt-[46px] mb-[26px]">{{ memPct }}%</div>
              <div class="text-[11px] text-faint">内存 {{ Math.round(memUsed) }}MB</div>
            </div>
            <div class="flex-1 min-w-[240px]">
              <div class="flex items-center justify-between">
                <div class="label">内存趋势（60 秒）</div>
                <div class="text-[11px] text-faint">当前 {{ memPct }}%</div>
              </div>
              <div class="flex items-center gap-3 mt-1">
                <div class="w-[62px]"><div class="text-[14px] font-semibold tabular-nums">{{ Math.round(memUsed) }} MB</div><div class="text-[10px] text-faint">当前占用</div></div>
                <svg v-if="memChart" viewBox="0 0 520 70" preserveAspectRatio="none" class="flex-1 h-[70px]">
                  <polyline :points="memChart" fill="none" stroke="#F5A524" stroke-width="1.6" />
                </svg>
              </div>
            </div>
          </div>
        </div>
        </div>
      </div>

      <!-- visiting apps -->
      <div class="card">
        <div class="card-header"><span class="card-title">正在访问</span></div>
        <div class="card-body">
        <div class="flex flex-wrap gap-4">
          <div v-for="a in visiting" :key="a.id" class="flex items-center gap-2 text-[12px]">
            <img :src="ICON + a.id + '.png'" class="w-7 h-7 rounded-lg bg-raised object-contain" @error="e => e.target.style.visibility = 'hidden'" />
            <span>{{ a.name }}</span>
          </div>
          <div v-if="!visiting.length" class="text-[12px] text-faint">暂无数据</div>
        </div>
        </div>
      </div>

      <!-- categories + flow -->
      <div class="grid grid-cols-1 lg:grid-cols-[280px_1fr] gap-4">
        <div class="card">
          <div class="card-header"><span class="card-title">应用分类占比</span></div>
          <div class="card-body">
          <div class="flex items-center gap-4">
            <div class="w-[110px] h-[110px] rounded-full relative shrink-0" :style="{ background: 'conic-gradient(' + catShare.gradient + ')' }">
              <div class="absolute inset-[16px] rounded-full bg-surface flex flex-col items-center justify-center">
                <span class="text-[16px] font-semibold tabular-nums">{{ catShare.total }}</span>
                <span class="text-[10px] text-faint">应用</span>
              </div>
            </div>
            <div class="space-y-1.5 min-w-0">
              <div v-for="p in catShare.parts.slice(0, 5)" :key="p.name" class="flex items-center gap-2 text-[12px]">
                <span class="w-2 h-2 rounded-sm shrink-0" :style="{ background: p.color }"></span>
                <span class="truncate">{{ p.name }}</span>
                <span class="text-faint tabular-nums">{{ p.pct }}%</span>
              </div>
              <div v-if="!catShare.parts.length" class="text-[12px] text-faint">暂无数据</div>
            </div>
          </div>
          </div>
        </div>

        <div class="card">
          <div class="card-header"><span class="card-title">用户流量 Top8</span></div>
          <div class="card-body">
          <div class="!py-0">
          <div v-for="(c, i) in topDevices" :key="c.ip" class="flex items-center gap-3 py-1.5">
            <span class="text-[11px] text-faint w-4">{{ i + 1 }}</span>
            <span class="text-[13px] w-[150px] truncate">{{ devName(c) }}</span>
            <div class="flex-1 h-1.5 rounded bg-raised overflow-hidden">
              <div class="h-full bg-signal" :style="{ width: Math.min(100, ((c.today_up + c.today_down) / maxToday) * 100) + '%' }"></div>
            </div>
            <span class="text-[12px] text-muted tabular-nums w-[80px] text-right">{{ fmt(c.today_up + c.today_down) }}</span>
          </div>
          </div>
        </div>
      </div>
      </div>

      <!-- active terminals -->
      <div class="card overflow-hidden">
        <div class="card-header"><span class="card-title">活跃终端 Top8</span></div>
        <table v-if="!isPhone" class="w-full">
          <thead><tr><th class="th">名称</th><th class="th">IP</th><th class="th">上行</th><th class="th">下行</th><th class="th">今日流量</th></tr></thead>
          <tbody>
            <tr v-for="c in topRate" :key="c.ip" class="hover:bg-raised/60">
              <td class="td">{{ devName(c) }}</td>
              <td class="td text-muted font-mono text-[12px]">{{ c.ip }}</td>
              <td class="td text-muted">{{ rate(c.rate_up) }}</td>
              <td class="td text-muted">{{ rate(c.rate_down) }}</td>
              <td class="td">{{ fmt((c.today_up || 0) + (c.today_down || 0)) }}</td>
            </tr>
            <tr v-if="!topRate.length"><td class="td text-faint" colspan="5">暂无数据</td></tr>
          </tbody>
        </table>
        <div v-else class="divide-y divide-line">
          <div v-for="c in topRate" :key="c.ip" class="p-3">
            <div class="flex items-center justify-between gap-2">
              <span class="text-[13px] truncate">{{ devName(c) }}</span>
              <span class="text-[11px] text-faint font-mono shrink-0">{{ c.ip }}</span>
            </div>
            <div class="grid grid-cols-3 gap-2 mt-2 text-[12px]">
              <div><div class="text-[10px] text-faint">上行</div><div class="text-info tabular-nums">{{ rate(c.rate_up) }}</div></div>
              <div><div class="text-[10px] text-faint">下行</div><div class="text-signal tabular-nums">{{ rate(c.rate_down) }}</div></div>
              <div><div class="text-[10px] text-faint">今日</div><div class="tabular-nums">{{ fmt((c.today_up || 0) + (c.today_down || 0)) }}</div></div>
            </div>
          </div>
          <div v-if="!topRate.length" class="p-4 text-[12px] text-faint">暂无数据</div>
        </div>
      </div>
    </div>

    <!-- side -->
    <div class="space-y-4 min-w-0">
      <div class="card">
        <div class="card-header"><span class="card-title">系统信息</span></div>
        <div class="card-body">
        <div v-if="sys" class="space-y-1.5 text-[12px]">
          <div class="flex justify-between gap-3"><span class="text-faint">设备型号</span><span class="truncate">{{ sys.model }}</span></div>
          <div class="flex justify-between gap-3"><span class="text-faint">主机名</span><span>{{ sys.host || 'XiaoQiang' }}</span></div>
          <div class="flex justify-between gap-3"><span class="text-faint">固件版本</span><span>{{ sys.fw }}</span></div>
          <div class="flex justify-between gap-3"><span class="text-faint">内核版本</span><span>{{ sys.kernel }}</span></div>
          <div class="flex justify-between gap-3"><span class="text-faint">运行时间</span><span>{{ up(sys.uptime) }}</span></div>
        </div>
        <div v-else class="text-[12px] text-faint">加载中…</div>
        </div>
      </div>

      <div class="card">
        <div class="card-header"><span class="card-title">网络</span></div>
        <div class="card-body">
        <div v-if="sys" class="space-y-1.5 text-[12px]">
          <div class="flex justify-between"><span class="text-faint">LAN</span><span>{{ sys.lan }}</span></div>
          <div class="flex justify-between"><span class="text-faint">WAN</span><span>{{ sys.wan || '—' }}</span></div>
          <div class="flex justify-between"><span class="text-faint">网关</span><span>{{ sys.gw }}</span></div>
          <div class="flex justify-between"><span class="text-faint">DNS</span><span>{{ sys.dns }}</span></div>
        </div>
        </div>
      </div>

      <div class="card">
        <div class="card-header"><span class="card-title">网口状态</span></div>
        <div class="card-body">
        <div v-for="(p, i) in (sys ? sys.ports : [])" :key="p.n" class="flex items-center justify-between text-[12px] py-1">
          <span>{{ i === 3 ? 'wan' : 'lan' + (i + 1) }}</span>
          <span :class="p.state === 'up' ? 'text-ok' : 'text-faint'">{{ p.state === 'up' ? (p.speed > 0 ? p.speed + 'M' : 'up') : '-' }}</span>
          <span class="text-muted tabular-nums">{{ rate((portRates[p.n] || {}).rx) }}</span>
          <span class="text-muted tabular-nums">{{ rate((portRates[p.n] || {}).tx) }}</span>
        </div>
        </div>
      </div>

      <div class="card p-4 space-y-3">
        <div>
          <div class="flex justify-between text-[12px] mb-1"><span class="text-faint">温度</span><span>{{ temp }} °C</span></div>
          <div class="h-1.5 rounded bg-raised overflow-hidden"><div class="h-full bg-signal" :style="{ width: Math.min(100, temp) + '%' }"></div></div>
        </div>
        <div v-if="sys && sys.disk">
          <div class="flex justify-between text-[12px] mb-1"><span class="text-faint">磁盘空间</span><span>{{ fmt(sys.disk.used) }} / {{ fmt(sys.disk.total) }}</span></div>
          <div class="h-1.5 rounded bg-raised overflow-hidden"><div class="h-full bg-info" :style="{ width: Math.min(100, (sys.disk.used / Math.max(1, sys.disk.total)) * 100) + '%' }"></div></div>
        </div>
      </div>

      <div class="card p-5">
        <div class="label mb-2">活跃 URL</div>
        <div v-for="u in urls" :key="u.name" class="flex justify-between gap-2 text-[12px] py-1">
          <span class="truncate">{{ u.name }}</span><span class="text-faint">{{ u.n }} 次</span>
        </div>
        <div v-if="!urls.length" class="text-[12px] text-faint">暂无数据</div>
      </div>
    </div>
  </div>
</template>
