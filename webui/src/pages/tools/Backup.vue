<script setup>
import { ref, computed, onMounted, onActivated, onDeactivated, onUnmounted } from 'vue'

import { CGI_BASE as CGI, cgiFetch, cgiJson, cgiToken, withToken } from '../../cgi'

const HOST = location.hostname
const token = cgiToken

async function call(path, opts) {
  return await cgiJson(path, opts || {})
}

const latest = ref(null)
const runs = ref([])
const schedule = ref(null)
const status = ref({ running: false, phase: '' })
const loading = ref(true)
const error = ref('')
const busy = ref('')
const running = computed(() => !!status.value.running)

const verifying = ref('')
const checks = ref([])
const checkState = ref('')
const checkAt = ref('')
const checkCount = ref(0)

const rehearseBusy = ref(false)
const rehearseState = ref('')
const rehearseLines = ref([])

const dlBusy = ref('')
const copied = ref('')

const upBusy = ref(false)
const upResult = ref(null)
const upError = ref('')
const impUrl = ref('')
const impUser = ref('')
const impPass = ref('')
const applyBusy = ref(false)
const applyLines = ref([])
const applyDone = ref(false)

// —— NAS 同步 ——
const nas = ref(null)
const nasBusy = ref(false)
const nasLines = ref([])
const nasMsg = ref('')

// —— 微信通知 ——
const notifyCfg = ref(null)
const notifyBusy = ref(false)
const notifyMsg = ref('')
const notifyOk = ref(false)

async function loadAll() {
  loading.value = true
  error.value = ''
  try {
    const [a, b, c, d, e, f] = await Promise.all([
      call('/backup?action=latest'),
      call('/backup?action=runs&n=20'),
      call('/backup?action=schedule'),
      call('/backup?action=status'),
      call('/backup?action=nas'),
      call('/backup?action=notify')
    ])
    if (a && a.ok) latest.value = a.latest || a
    if (b && b.ok) runs.value = b.runs || []
    if (c && c.ok) schedule.value = c
    if (d && d.ok) status.value = d
    if (e && e.ok) nas.value = e
    if (f && f.ok) notifyCfg.value = f
    if (latest.value && latest.value.set) applyDetail(latest.value.verifyDetail, latest.value.verify)
  } catch (e) {
    error.value = '读取备份状态失败：' + e.message
  } finally {
    loading.value = false
  }
}

// 明细优先来自 latest.verifyDetail（备份生成时写下的结果），不再每次进页面重跑全量校验：
// 重跑会把 verify.txt 的「校验时间」刷成当前时间，让人误以为备份刚验过。
function checksFromDetail(d) {
  if (!d || !Array.isArray(d.checks)) return []
  return d.checks.map(c => (c.name + '  ' + (c.ok ? '通过' : '失败') + '  ' + (c.detail || '')).replace(/\s+$/, ''))
}

function applyDetail(detail, state) {
  checks.value = checksFromDetail(detail)
  checkCount.value = (detail && Array.isArray(detail.checks)) ? detail.checks.length : 0
  checkAt.value = (detail && detail.at) || ''
  checkState.value = state === 'ok' ? 'ok' : (state ? 'fail' : '')
}

let pollTimer = null
async function trigger() {
  busy.value = 'run'
  error.value = ''
  try {
    const d = await call('/backup?action=run', { method: 'POST' })
    if (!d || d.ok === false) { error.value = (d && d.msg) || '启动失败'; return }
    status.value = { running: true, phase: 'start' }
    let n = 0
    if (pollTimer) clearInterval(pollTimer)
    pollTimer = setInterval(async () => {
      if (document.hidden) return
      n += 1
      try {
        const s = await call('/backup?action=status')
        if (s && s.ok) status.value = s
        if (!s || !s.running) {
          clearInterval(pollTimer); pollTimer = null; busy.value = ''
          await loadAll()
        }
      } catch (e) { /* 打包期间面板忙，忽略单次失败 */ }
      if (n > 120) { clearInterval(pollTimer); pollTimer = null; busy.value = '' }
    }, 1500)
  } catch (e) {
    error.value = '启动备份失败：' + e.message
    busy.value = ''
  }
}

async function verify(set) {
  verifying.value = set
  error.value = ''
  try {
    const d = await call('/backup?action=verify&set=' + encodeURIComponent(set), { method: 'POST' })
    if (!d || d.ok === false) { error.value = (d && d.msg) || '校验失败'; return }
    checkState.value = d.result || 'fail'
    busy.value = ''
    await loadAll()
  } catch (e) {
    error.value = '校验失败：' + e.message
  } finally { verifying.value = '' }
}

async function rehearse(set) {
  rehearseBusy.value = true
  error.value = ''
  rehearseLines.value = []
  rehearseState.value = ''
  try {
    const url = '/backup?action=rehearse' + (set ? '&set=' + encodeURIComponent(set) : '')
    const d = await cgiJson(url, { method: 'POST' })
    if (!d || d.ok === false) { error.value = (d && d.msg) || '恢复预演失败'; return }
    rehearseState.value = d.result || 'fail'
    rehearseLines.value = d.lines || []
  } catch (e) {
    error.value = '恢复预演失败：' + e.message
  } finally { rehearseBusy.value = false }
}

const weeklyRun = computed(() => runs.value.find(r => r.tag === 'weekly') || null)
const dlUrlLatest = computed(() => CGI + '/backup?action=download&set=latest&tk=' + encodeURIComponent(token()))

async function download(set) {
  dlBusy.value = set
  error.value = ''
  try {
    const r = await cgiFetch('/backup?action=download&set=' + encodeURIComponent(set))
    if (!r.ok) { error.value = '下载失败 HTTP ' + r.status; return }
    const blob = await r.blob()
    const name = set === 'all' ? 'be7000-backups-all.tar.gz' : (set === 'latest' ? 'be7000-latest.tar.gz' : set + '.tar.gz')
    const url = URL.createObjectURL(blob)
    const a = document.createElement('a')
    a.href = url; a.download = name
    document.body.appendChild(a); a.click(); a.remove()
    setTimeout(() => URL.revokeObjectURL(url), 10000)
  } catch (e) {
    error.value = '下载失败：' + e.message
  } finally { dlBusy.value = '' }
}

async function copyUrl(u) {
  try {
    await navigator.clipboard.writeText(u)
    copied.value = u
    setTimeout(() => { copied.value = '' }, 2000)
  } catch (e) { error.value = '复制失败，请手动选中复制' }
}

async function importPack() {
  const u = (impUrl.value || '').trim()
  if (!u) { upError.value = '请先填一个能访问到的地址（http/https，或 /mnt 下的本机路径）'; return }
  upBusy.value = true
  upError.value = ''
  upResult.value = null
  applyLines.value = []
  applyDone.value = false
  try {
    let q = '/backup?action=import&src=' + encodeURIComponent(u)
    if (impUser.value.trim()) q += '&usr=' + encodeURIComponent(impUser.value.trim()) + '&pwd=' + encodeURIComponent(impPass.value)
    const r = await cgiFetch(q)
    const d = await r.json()
    if (!d || !d.ok) throw new Error((d && d.msg) || ('导入失败 HTTP ' + r.status))
    upResult.value = d
    impUrl.value = ''
    await loadAll()
  } catch (err) {
    upError.value = '导入失败：' + (err.message || err)
  } finally { upBusy.value = false }
}

// ---------- 浏览器直传备份包（不需要任何 HTTP 服务、不需要 SSH）----------
const upFile = ref(null)
const upBusy2 = ref(false)
const upDrag = ref(false)
const upPct = ref(0)
const upLoaded = ref(0)
const upTotal = ref(0)

function openPicker() {
  if (upBusy2.value) return
  if (upFile.value) upFile.value.click()
}
function pickFile(e) {
  const f = e.target.files && e.target.files[0]
  if (f) startUpload(f)
  if (e.target) e.target.value = ''
}
function onDrop(e) {
  upDrag.value = false
  const f = e.dataTransfer && e.dataTransfer.files && e.dataTransfer.files[0]
  if (f) startUpload(f)
}
function startUpload(file) {
  if (!file) return
  if (!file.size) { upError.value = '这个文件是空的'; return }
  if (file.size < 1024) { upError.value = '文件太小（' + file.size + ' 字节），不像备份包'; return }
  if (file.size > 3 * 1024 * 1024 * 1024) { upError.value = '文件太大（超过 3 GB），请确认选对了包'; return }
  upBusy2.value = true
  upPct.value = 0
  upLoaded.value = 0
  upTotal.value = file.size
  upError.value = ''
  upResult.value = null
  applyLines.value = []
  applyDone.value = false
  const xhr = new XMLHttpRequest()
  xhr.open('POST', CGI + '/backup?action=upload&name=' + encodeURIComponent(file.name) + '&tk=' + encodeURIComponent(token()))
  // octet-stream 会触发 CORS 预检（uhttpd 预检后会毒化连接），改用安全列表头
  xhr.setRequestHeader('Content-Type', 'application/x-www-form-urlencoded')
  xhr.upload.onprogress = (e) => {
    if (e.lengthComputable) {
      upLoaded.value = e.loaded
      upTotal.value = e.total
      upPct.value = Math.min(99, Math.round(e.loaded * 100 / e.total))
    }
  }
  xhr.upload.onload = () => { upPct.value = 100 }
  xhr.onload = async () => {
    upBusy2.value = false
    let d = null
    try { d = JSON.parse(xhr.responseText) } catch (e) { d = null }
    if (!d) {
      upError.value = '上传失败：HTTP ' + xhr.status + '（' + String(xhr.responseText || '').slice(0, 160) + '）'
      return
    }
    if (!d.ok) { upError.value = '导入失败：' + (d.msg || '未知原因'); return }
    upResult.value = d
    await loadAll()
  }
  xhr.onerror = () => { upBusy2.value = false; upError.value = '上传失败：连接中断（包太大或路由器重启过），可重试' }
  xhr.ontimeout = () => { upBusy2.value = false; upError.value = '上传超时' }
  xhr.timeout = 0
  xhr.send(file)
}

async function applySet(set) {
  if (!set) return
  const ok = window.confirm('确认用这套备份（' + set + '）覆盖本机 /data 并重建服务吗？\n\n· 会先自动快照目标机现状\n· 恢复期间面板会短暂不可用')
  if (!ok) return
  applyBusy.value = true
  applyLines.value = []
  applyDone.value = false
  upError.value = ''
  try {
    const d = await cgiJson('/backup?action=apply&set=' + encodeURIComponent(set) + '&confirm=RESTORE', { method: 'POST' })
    if (!d || !d.ok) throw new Error((d && d.msg) || '启动恢复失败')
    for (let i = 0; i < 60; i++) {
      await new Promise(x => setTimeout(x, 1500))
      try {
        const lg = await call('/backup?action=restorelog')
        applyLines.value = (lg && lg.lines) || []
        if (applyLines.value.some(l => l.indexOf('恢复完成') >= 0)) { applyDone.value = true; break }
      } catch (e) { /* 服务重启期间可能短暂不可用 */ }
    }
    await loadAll()
  } catch (err) {
    upError.value = '恢复失败：' + (err.message || err)
  } finally { applyBusy.value = false }
}

const notifyLast = computed(() => {
  const s = (notifyCfg.value && notifyCfg.value.last) || ''
  if (!s) return '—'
  const parts = String(s).split('|')
  const ts = Number(parts[1] || 0)
  return (parts[0] || '—') + (ts > 0 ? ' · ' + when(ts) : '')
})

async function testNotify() {
  if (notifyBusy.value) return
  notifyBusy.value = true; notifyMsg.value = ''; notifyOk.value = false
  try {
    const d = await call('/backup?action=notify', { method: 'POST' })
    let raw = ''
    if (d && typeof d.result === 'string') raw = d.result
    else if (d && d.result && typeof d.result === 'object') raw = JSON.stringify(d.result)
    let obj = null
    try { obj = raw ? JSON.parse(raw) : null } catch (e) { obj = null }
    notifyOk.value = !!(d && d.ok !== false && (!obj || obj.ok !== false))
    if (!notifyOk.value) {
      const m = raw.match(/"msg"\s*:\s*"([^"]*)"/) || raw.match(/"data"\s*:\s*"([^"]*)"/)
      const clean = raw.replace(/^\[.*?\]\s*/s, '').slice(0, 160)
      const reason = (m && m[1]) || (d && d.msg) || (obj && obj.msg) || clean || '未知错误'
      notifyMsg.value = '未送达：' + reason
    } else {
      notifyMsg.value = '已发送，请查收微信'
    }
    const g = await call('/backup?action=notify')
    if (g && g.ok) notifyCfg.value = g
  } catch (e) {
    notifyMsg.value = '发送失败：' + (e.message || e)
  } finally { notifyBusy.value = false }
}

async function syncNas() {
  if (nasBusy.value) return
  nasBusy.value = true
  nasMsg.value = ''
  nasLines.value = []
  try {
    const d = await call('/backup?action=nas', { method: 'POST' })
    if (!d || d.ok === false || d.started === false) { nasMsg.value = (d && d.msg) || '启动失败'; return }
    let exitCode = null
    for (let i = 0; i < 360; i++) {
      await new Promise(r => setTimeout(r, 2000))
      try {
        const s = await call('/backup?action=nasstatus')
        nasLines.value = (s && s.lines) || []
        const m = nasLines.value.join('\n').match(/=== EXIT=(\d+) /)
        if (m) { exitCode = Number(m[1]); break }
        if (s && s.running === false && i > 2) { exitCode = 0; break }
      } catch (e) { /* 打包高峰期偶发超时继续等 */ }
    }
    try { await loadAll() } catch (e) { }
    const g = await call('/backup?action=nas')
    if (g && g.ok) nas.value = g
    const st = g && g.state
    if (exitCode === null) {
      nasMsg.value = '备份与同步仍在后台进行，可稍后点刷新查看结果'
    } else if (exitCode === 0 && (!st || st.ok !== false)) {
      nasMsg.value = '完整周备与 NAS 同步已完成'
    } else {
      const failLine = [...nasLines.value].reverse().find(l => /失败|FAIL|错误/.test(l)) || ''
      nasMsg.value = '同步未成功' + (failLine ? '：' + failLine.slice(0, 120) : '（退出码 ' + exitCode + '），详见运行日志')
    }
  } catch (e) {
    nasMsg.value = '同步失败：' + (e.message || e)
  } finally { nasBusy.value = false }
}

const PHASES = {
  start: '准备', monitor: '面板与控制台', etcext: '系统配置',
  shellcrash: 'ShellCrash', userdata: '用户数据', docker: 'Docker 元数据',
  panel: '静态资源（周备）', engine: 'Docker 引擎（周备）', images: '镜像（周备）',
  meta: '清单与指纹', verify: '完整性校验', nas: '同步到 NAS', prune: '清理过期', done: '完成'
}
const PHASE_ORDER = ['start', 'monitor', 'etcext', 'shellcrash', 'userdata', 'docker', 'panel', 'engine', 'images', 'meta', 'verify', 'nas', 'prune', 'done']
const phaseIndex = computed(() => PHASE_ORDER.indexOf(status.value.phase || ''))

const GROUPS = [
  { k: 'monitor', n: '面板与控制台', d: 'CGI、前端、行为采集、页面风格、终端外壳、指标采样' },
  { k: 'etcext', n: '系统配置', d: '防火墙 include、开机钩子、计划任务、docker 配置、面板守护' },
  { k: 'shellcrash', n: 'ShellCrash', d: '服务/工具/规则/脚本/配置文件' },
  { k: 'userdata', n: '用户数据与日志', d: 'userdisk、logDB 及 ShellCrash 采集管道' },
  { k: 'dockermeta', n: 'Docker 元数据', d: 'daemon.json、每容器 run-<名字>.sh 重建脚本、volume 清单' },
  { k: 'dockerapp', n: 'Docker 应用数据', d: 'AdGuard 配置与过滤、ttyd 封装（不含查询日志）' },
  { k: 'engine', n: 'Docker 引擎（周备）', d: 'dockerd/containerd/runc 等二进制 + /etc/init.d/mi_docker' },
  { k: 'panel', n: '静态资源（周备）', d: '/mnt/usb 上的图标库与 Clash 前端（约 130 MB）' },
  { k: 'images', n: '镜像（周备）', d: 'docker save 全部镜像（约 85 MB，恢复时直接 load）' }
]

function fmtBytes(n) {
  if (n === null || n === undefined || n === '') return '—'
  const v = Number(n)
  if (!isFinite(v) || v <= 0) return '0'
  if (v < 1024) return v + ' B'
  if (v < 1024 * 1024) return (v / 1024).toFixed(1) + ' KB'
  if (v < 1024 * 1024 * 1024) return (v / 1024 / 1024).toFixed(1) + ' MB'
  return (v / 1024 / 1024 / 1024).toFixed(2) + ' GB'
}
function fmtDur(s) {
  const v = Number(s || 0)
  if (!v) return '—'
  return v >= 60 ? Math.floor(v / 60) + 'm' + (v % 60) + 's' : v + 's'
}
function when(at) {
  if (at === null || at === undefined || at === '') return '—'
  if (typeof at === 'string' && /^\d{4}-\d{2}-\d{2}/.test(at)) return at.replace('T', ' ').slice(0, 16)
  const t = Number(at)
  if (!isFinite(t) || t <= 0) return '—'
  const d = new Date(t * 1000)
  const p = n => String(n).padStart(2, '0')
  return d.getFullYear() + '-' + p(d.getMonth() + 1) + '-' + p(d.getDate()) + ' ' + p(d.getHours()) + ':' + p(d.getMinutes())
}
function verifyClass(v) {
  if (v === 'ok' || v === true) return 'text-ok'
  if (v === 'partial') return 'text-signal'
  if (v === 'fail' || v === false) return 'text-danger'
  return 'text-faint'
}
function verifyText(v) {
  return v === 'ok' ? '通过' : v === 'fail' ? '失败' : v === 'partial' ? '部分通过' : v === 'skipped' ? '已跳过' : (v || '—')
}

onMounted(loadAll)
onActivated(loadAll)
onDeactivated(() => { if (pollTimer) { clearInterval(pollTimer); pollTimer = null } })
onUnmounted(() => { if (pollTimer) { clearInterval(pollTimer); pollTimer = null } })
</script>

<template>
  <div class="space-y-3">
    <div v-if="error" class="card">
      <div class="card-body text-[12px] text-danger">{{ error }}</div>
    </div>

    <!-- 顶部指标 -->
    <div class="grid grid-cols-2 md:grid-cols-5 gap-3">
      <div class="small-box">
        <div class="small-box-label">最近备份</div>
        <div class="small-box-value text-[15px]">
          {{ latest && latest.set ? when(latest.at) : (loading ? '…' : '无') }}
        </div>
        <div class="text-[11px] text-faint mt-1 font-mono truncate">{{ latest && latest.set ? latest.set : '尚未备份' }}</div>
      </div>
      <div class="small-box">
        <div class="small-box-label">当前体积</div>
        <div class="small-box-value">{{ latest ? fmtBytes(latest.bytes) : '—' }}</div>
        <div class="text-[11px] text-faint mt-1">{{ latest && latest.count ? latest.count + ' 个组件' : '' }}</div>
      </div>
      <div class="small-box">
        <div class="small-box-label">上次耗时</div>
        <div class="small-box-value">{{ latest ? fmtDur(latest.dur) : '—' }}</div>
        <div class="text-[11px] text-faint mt-1">{{ latest && latest.weekly ? '整机预留' : '日常备份' }}</div>
      </div>
      <div class="small-box">
        <div class="small-box-label">完整性校验</div>
        <div class="small-box-value" :class="verifyClass(latest && latest.verify)">
          {{ latest ? verifyText(latest.verify) : '—' }}
        </div>
        <div class="text-[11px] text-faint mt-1">{{ checkCount ? checkCount + ' 项自动核对' : '生成时自动核对' }}</div>
      </div>
      <div class="small-box">
        <div class="small-box-label">自动计划</div>
        <div class="small-box-value text-[15px]">{{ schedule ? schedule.auto : '—' }}</div>
        <div class="text-[11px] text-faint mt-1">{{ schedule ? schedule.keep : '' }}</div>
      </div>
    </div>

    <!-- 进度 -->
    <div v-if="running" class="card">
      <div class="card-header">
        <span class="card-title">正在备份</span>
        <div class="card-tools"><span class="text-[11px] text-signal">{{ PHASES[status.phase] || status.phase || '准备中' }}</span></div>
      </div>
      <div class="card-body">
        <div class="flex flex-wrap gap-1">
          <span v-for="(p, i) in PHASE_ORDER" :key="p"
                class="text-[10px] px-1.5 py-0.5 rounded-[3px] border"
                :class="i <= phaseIndex ? 'border-primary/50 bg-primary/10 text-ink' : 'border-line/60 text-faint'">
            {{ PHASES[p] }}
          </span>
        </div>
      </div>
    </div>

    <!-- 备份内容 -->
    <div class="card">
      <div class="card-header">
        <span class="card-title">备份内容</span>
        <div class="card-tools"><span class="text-[11px] text-faint">周备多打引擎/静态资源/镜像，可整机迁移</span></div>
      </div>
      <div class="card-body">
        <div class="grid md:grid-cols-2 gap-x-6 gap-y-2">
          <div v-for="g in GROUPS" :key="g.k" class="flex items-start gap-2 text-[12px]">
            <span class="mt-[6px] w-1.5 h-1.5 rounded-full bg-primary/60 shrink-0"></span>
            <div>
              <div class="text-ink">{{ g.n }}</div>
              <div class="text-[11px] text-faint leading-snug">{{ g.d }}</div>
            </div>
          </div>
        </div>
      </div>
    </div>

    <!-- 校验明细 -->
    <div class="card">
      <div class="card-header">
        <span class="card-title">最近一次完整性核对</span>
        <div class="card-tools">
          <span class="text-[11px]" :class="verifyClass(checkState)">{{ checkState ? verifyText(checkState) : '' }}</span>
          <button class="btn h-7 px-2 text-[11px]" :disabled="!!verifying || !latest"
                  @click="verify(latest && latest.set)">
            {{ verifying ? '核对中…' : '重新核对' }}
          </button>
        </div>
      </div>
      <div class="card-body">
        <div v-if="checkAt" class="text-[11px] text-faint mb-2">
          核对时间 {{ checkAt }}（备份生成时写入；点「重新核对」才会重跑全量校验）
        </div>
        <div v-if="checks.length" class="font-mono text-[11px] leading-5 overflow-x-auto">
          <div v-for="(l, i) in checks" :key="i" class="whitespace-pre"
               :class="l.indexOf('失败') >= 0 ? 'text-danger' : 'text-muted'">{{ l }}</div>
        </div>
        <div v-else class="text-[12px] text-faint">暂无明细（点右上「重新核对」跑一次）</div>
      </div>
    </div>

    <!-- 历史 -->
    <div class="card">
      <div class="card-header">
        <span class="card-title">备份历史</span>
        <div class="card-tools"><span class="text-[11px] text-faint">日备 7 天 + 周备 4 周，自动清理</span></div>
      </div>
      <div class="card-body">
        <div v-if="runs.length" class="overflow-x-auto">
          <table class="w-full text-[12px]">
            <thead>
              <tr class="text-[11px] text-faint border-b border-line/60">
                <th class="text-left font-normal py-1 pr-3">名称</th>
                <th class="text-left font-normal py-1 pr-3">类型</th>
                <th class="text-left font-normal py-1 pr-3">时间</th>
                <th class="text-right font-normal py-1 pr-3">体积</th>
                <th class="text-right font-normal py-1 pr-3">耗时</th>
                <th class="text-left font-normal py-1 pr-3">校验</th>
                <th class="text-right font-normal py-1">操作</th>
              </tr>
            </thead>
            <tbody>
              <tr v-for="r in runs" :key="r.set" class="border-b border-line/30">
                <td class="py-1 pr-3 font-mono text-[11px]">{{ r.set }}</td>
                <td class="py-1 pr-3 text-muted">{{ (r.tag === 'weekly' || /-w$/.test(r.set || '')) ? '周备' : '日备' }}</td>
                <td class="py-1 pr-3 text-muted">{{ when(r.at) }}</td>
                <td class="py-1 pr-3 text-right font-mono tabular-nums">{{ fmtBytes(r.bytes) }}</td>
                <td class="py-1 pr-3 text-right font-mono tabular-nums">{{ fmtDur(r.dur) }}</td>
                <td class="py-1 pr-3" :class="verifyClass(r.verify)">{{ verifyText(r.verify) }}</td>
                <td class="py-1 text-right">
                  <button class="btn h-6 px-2 text-[11px]" :disabled="!!verifying" @click="verify(r.set)">复核</button>
                </td>
              </tr>
            </tbody>
          </table>
        </div>
        <div v-else class="text-[12px] text-faint">还没有备份记录</div>
      </div>
    </div>

    <!-- 下载到其他设备 -->
    <div class="card">
      <div class="card-header">
        <span class="card-title">下载到其他设备</span>
        <div class="card-tools">
          <span class="text-[11px] text-faint">电脑 / NAS / 手机，存第二份</span>
        </div>
      </div>
      <div class="card-body space-y-2">
        <div class="flex flex-wrap gap-2">
          <button class="btn btn-primary h-7 px-2 text-[11px]" :disabled="!!dlBusy" @click="download('latest')">
            {{ dlBusy === 'latest' ? '打包中…' : '下载最新一套' }}
          </button>
          <button class="btn h-7 px-2 text-[11px]" :disabled="!!dlBusy || !weeklyRun" @click="download(weeklyRun.set)">
            {{ dlBusy === (weeklyRun && weeklyRun.set) ? '打包中…' : '下载周备' }}
          </button>
          <button class="btn h-7 px-2 text-[11px]" :disabled="!!dlBusy" @click="download('all')">
            {{ dlBusy === 'all' ? '打包中…' : '下载全部归档' }}
          </button>
        </div>
        <div class="text-[12px] text-muted leading-relaxed">
          下载下来的是完整备份包：顶层有 <span class="font-mono text-[11px]">恢复说明.txt</span>（四种场景怎么恢复），
          <span class="font-mono text-[11px]">restore/restore.sh</span> 是恢复器本体——解压到任何一台带 Docker 的小米路由器上都能跑。
          也可以在下面「从备份包恢复」里直接拉回来，不用 SSH。
        </div>
        <div class="flex items-center gap-2">
          <input readonly :value="dlUrlLatest" class="input h-8 flex-1 font-mono text-[11px]" />
          <button class="btn h-8 px-2 text-[11px]" @click="copyUrl(dlUrlLatest)">{{ copied ? '已复制' : '复制' }}</button>
          <a :href="dlUrlLatest" target="_blank" rel="noreferrer" class="btn h-8 px-2 text-[11px]">直链</a>
        </div>
        <div class="text-[11px] text-faint leading-relaxed">
          手机/NAS 直接拉取：把直链粘到浏览器，或 NAS 用
          <span class="font-mono text-[10px]">wget -O latest.tar.gz "&lt;直链&gt;"</span>。
          直链里的 <span class="font-mono text-[10px]">tk</span> 是登录令牌，等同于登录权限，别外传。
        </div>
        <div class="text-[11px] text-faint">
          包内容：恢复说明.txt / manifest / meta / verify / cron.lines / payload/*.tar.gz / restore/restore.sh
        </div>
      </div>
    </div>

    <!-- 同步到 NAS -->
    <div class="card">
      <div class="card-header">
        <span class="card-title">同步到 NAS</span>
        <div class="card-tools">
          <span class="text-[11px] text-faint">飞牛 NAS · WebDAV 优先，失败回落 FTP</span>
        </div>
      </div>
      <div class="card-body space-y-2">
        <div class="grid grid-cols-2 md:grid-cols-4 gap-2 text-[12px]">
          <div>
            <div class="text-[11px] text-faint">状态</div>
            <div class="font-medium" :class="nas && nas.state && nas.state.ok ? 'text-ok' : (nas && nas.state ? 'text-danger' : 'text-muted')">
              {{ !nas ? '读取中…' : (nas.enabled === false ? '未启用' : (!nas.state ? '尚未同步' : (nas.state.ok ? '已同步' : '上次失败'))) }}
            </div>
          </div>
          <div>
            <div class="text-[11px] text-faint">通道</div>
            <div class="font-medium">{{ (nas && nas.state && nas.state.transport) || '—' }}</div>
          </div>
          <div>
            <div class="text-[11px] text-faint">体积 / 文件</div>
            <div class="font-medium">{{ nas && nas.state ? (fmtBytes(nas.state.bytes) + ' / ' + (nas.state.files || 0) + ' 个') : '—' }}</div>
          </div>
          <div>
            <div class="text-[11px] text-faint">最近一次</div>
            <div class="font-medium">{{ (nas && nas.state && nas.state.at) || '—' }}</div>
          </div>
        </div>
        <div class="text-[12px] text-muted leading-relaxed">
          目标：<span class="font-mono text-[11px]">{{ (nas && nas.dav) || '—' }}</span>
          <span v-if="nas && nas.ftp" class="text-faint">（回落 FTP {{ nas.ftp }}）</span><br />
          远端保留
          <span class="font-medium">{{ (nas && nas.keep_daily) || 14 }}</span> 套日备 +
          <span class="font-medium">{{ (nas && nas.keep_weekly) || 4 }}</span> 套周备；
          每次备份完成后自动推送，失败每小时自动重试一次。
        </div>
        <div class="flex items-center gap-2">
          <button class="btn btn-primary h-7 px-2 text-[11px]" :disabled="nasBusy || !nas || nas.enabled === false" @click="syncNas">
            {{ nasBusy ? '周备并同步中…' : '立即完整备份并同步' }}
          </button>
          <span v-if="nasMsg" class="text-[11px] text-danger">{{ nasMsg }}</span>
          <span v-else-if="nasBusy" class="text-[11px] text-faint">先做一次周备（含镜像与引擎，约 180 MB），再上传并逐文件校验，约 3 分钟</span>
        </div>
        <pre v-if="nasLines.length" class="text-[11px] font-mono text-muted bg-black/5 rounded p-2 max-h-40 overflow-auto whitespace-pre-wrap">{{ nasLines.join('\n') }}</pre>
        <div class="text-[11px] text-faint">
          配置在设备上 <span class="font-mono text-[10px]">/data/monitor/nas.conf</span>（600，只有 root 可读）。
        </div>
      </div>
    </div>

    <!-- 微信通知 -->
    <div class="card">
      <div class="card-header">
        <span class="card-title">失败通知（微信）</span>
        <div class="card-tools">
          <span class="text-[11px] text-faint">NAS 同步失败 / 本地备份校验失败时推微信</span>
        </div>
      </div>
      <div class="card-body space-y-2">
        <div class="grid grid-cols-2 md:grid-cols-4 gap-2 text-[12px]">
          <div>
            <div class="text-[11px] text-faint">状态</div>
            <div class="font-medium" :class="notifyCfg && notifyCfg.enabled && notifyCfg.has_token ? 'text-ok' : 'text-danger'">
              {{ !notifyCfg ? '读取中…' : (!notifyCfg.has_token ? '未配置 TOKEN' : (notifyCfg.enabled ? '已启用' : '已关闭')) }}
            </div>
          </div>
          <div>
            <div class="text-[11px] text-faint">通道</div>
            <div class="font-medium">{{ (notifyCfg && notifyCfg.provider) || '—' }}</div>
          </div>
          <div>
            <div class="text-[11px] text-faint">同类消息间隔</div>
            <div class="font-medium">{{ notifyCfg ? Math.round((notifyCfg.min_interval || 3600) / 60) + ' 分钟' : '—' }}</div>
          </div>
          <div>
            <div class="text-[11px] text-faint">最近一次</div>
            <div class="font-medium truncate">{{ notifyLast }}</div>
          </div>
          <div>
            <div class="text-[11px] text-faint">每日日报</div>
            <div class="font-medium">
              {{ notifyCfg ? (notifyCfg.daily ? '每天成功时发一条' : '只报忧') : '—' }}
              <span v-if="notifyCfg && notifyCfg.last_daily" class="text-faint">· {{ notifyCfg.last_daily }}</span>
            </div>
          </div>
        </div>
        <div class="flex items-center gap-2">
          <button class="btn h-7 px-2 text-[11px]" :disabled="notifyBusy || !notifyCfg || !notifyCfg.has_token" @click="testNotify">
            {{ notifyBusy ? '发送中…' : '发送测试消息' }}
          </button>
          <span v-if="notifyMsg" class="text-[11px]" :class="notifyOk ? 'text-ok' : 'text-danger'">{{ notifyMsg }}</span>
        </div>
        <div class="text-[12px] text-muted leading-relaxed">
          触发点：① NAS 同步不完整或不可达；② 本地备份打包后校验失败；③ NAS 恢复后发一条「已恢复」。<br />
          同一标题 {{ notifyCfg ? Math.round((notifyCfg.min_interval || 3600) / 60) : 60 }} 分钟内只发一次，不会刷屏。
        </div>
        <div class="text-[11px] text-faint">
          凭证在设备上 <span class="font-mono text-[10px]">/data/monitor/notify.conf</span>（600）：改 <span class="font-mono text-[10px]">PROVIDER</span> 与 <span class="font-mono text-[10px]">TOKEN</span> 两行即可，不用重启。
        </div>
      </div>
    </div>

    <!-- 从备份包恢复 -->
    <div class="card">
      <div class="card-header">
        <span class="card-title">从备份包恢复</span>
        <div class="card-tools">
          <span class="text-[11px] text-faint">把电脑/手机/NAS 上那份 tar.gz 拉回来还原</span>
        </div>
      </div>
      <div class="card-body space-y-3">
        <!-- ① 浏览器直传：不需要任何 HTTP 服务，也不需要 SSH -->
        <div class="rounded-[4px] border border-dashed p-3 text-center cursor-pointer transition-colors"
             :class="upDrag ? 'border-primary bg-primary/5' : 'border-line/70 hover:border-primary/60'"
             @click="openPicker"
             @dragover.prevent="upDrag = true"
             @dragleave.prevent="upDrag = false"
             @drop.prevent="onDrop">
          <input ref="upFile" type="file" class="hidden" accept=".gz,.tgz,.tar,application/gzip,application/x-gzip" @change="pickFile" />
          <div class="text-[12px] text-ink font-medium">
            {{ upBusy2 ? '正在上传…' : '把备份包拖到这里，或点一下选择文件' }}
          </div>
          <div class="text-[11px] text-faint mt-1 leading-relaxed">
            电脑 / 手机上的 <span class="font-mono text-[10px]">be7000-*.tar.gz</span> · 日备约 7 MB、周备约 170 MB<br />
            浏览器直接传到路由器，<span class="text-ink">不需要任何 HTTP 服务，也不需要开 SSH</span>
          </div>
          <div v-if="upBusy2" class="mt-2">
            <div class="h-1.5 w-full rounded bg-line/40 overflow-hidden">
              <div class="h-full bg-primary transition-all" :style="{ width: upPct + '%' }"></div>
            </div>
            <div class="text-[11px] text-faint mt-1">
              {{ upPct < 100 ? '已传 ' + fmtBytes(upLoaded) + ' / ' + fmtBytes(upTotal) + '（' + upPct + '%）' : '传输完成，正在解包并校验…' }}
            </div>
          </div>
        </div>

        <div class="text-[11px] text-faint">或者让路由器自己去下载（包已在 NAS / 电脑共享 / 手机上，能 HTTP 访问时用）：</div>
        <div class="flex flex-wrap items-center gap-2">
          <input v-model="impUrl" class="input h-8 flex-1 min-w-[260px] font-mono text-[11px]"
                 placeholder="http://192.168.31.50:8129/be7000-latest.tar.gz  或  /mnt/usb-179149d7/xxx.tar.gz" />
          <button class="btn h-8 px-3 text-[12px]" :disabled="upBusy" @click="importPack">
            {{ upBusy ? '拉取并校验中…' : '从地址导入' }}
          </button>
        </div>
        <div class="flex flex-wrap items-center gap-2">
          <input v-model="impUser" class="input h-8 w-[150px] font-mono text-[11px]" placeholder="账号（NAS 需要时填）" autocomplete="off" />
          <input v-model="impPass" type="password" class="input h-8 w-[150px] font-mono text-[11px]" placeholder="密码" autocomplete="new-password" />
          <span class="text-[11px] text-faint">飞牛 NAS 的 WebDAV 地址需要账号密码；本地 HTTP 共享留空即可</span>
        </div>
        <div class="text-[11px] text-faint leading-relaxed">
          两种导入都会自动解包并跑全量校验，通过才允许恢复。包也可以先放进 U 盘，填
          <span class="font-mono text-[10px]">/mnt/usb-.../xxx.tar.gz</span> 这样的本机路径。
        </div>

        <div v-if="upError" class="rounded-[4px] border border-danger/40 bg-danger/10 p-2 text-[11px] text-danger">{{ upError }}</div>

        <div v-if="upResult" class="rounded-[4px] border p-2 space-y-2 text-[12px]"
             :class="upResult.verify === 'ok' ? 'border-ok/40 bg-ok/10' : 'border-signal/40 bg-signal/10'">
          <div class="flex flex-wrap items-center gap-x-4 gap-y-1">
            <span class="text-ink">已导入：<span class="font-mono text-[11px]">{{ upResult.set }}</span></span>
            <span :class="upResult.verify === 'ok' ? 'text-ok' : 'text-signal'">
              校验 {{ upResult.verify === 'ok' ? '通过' : '未通过' }}
            </span>
            <span class="text-faint">包 {{ fmtBytes(upResult.bytes) }}</span>
          </div>
          <div class="flex flex-wrap gap-2">
            <button class="btn h-8 px-2 text-[11px]" :disabled="rehearseBusy || applyBusy" @click="rehearse(upResult.set)">
              {{ rehearseBusy ? '预演中…' : '预演一次' }}
            </button>
            <button class="btn h-8 px-2 text-[11px]" :disabled="upResult.verify !== 'ok' || applyBusy || rehearseBusy" @click="applySet(upResult.set)">
              {{ applyBusy ? '恢复中…' : '正式恢复到本机' }}
            </button>
            <span class="text-[11px] text-faint self-center">正式恢复会先自动快照本机现状，再覆盖 /data</span>
          </div>
        </div>

        <div v-if="applyLines.length" class="rounded-[4px] border border-line/60 bg-white/70 p-2 font-mono text-[11px] leading-5 overflow-x-auto max-h-64 overflow-y-auto">
          <div class="font-sans text-[11px] mb-1" :class="applyDone ? 'text-ok' : 'text-signal'">
            {{ applyDone ? '恢复完成' : '恢复进行中…' }}
          </div>
          <div v-for="(l, i) in applyLines" :key="i" class="whitespace-pre">{{ l }}</div>
        </div>

        <div class="text-[11px] text-faint leading-relaxed">
          不经过面板的做法（任何 shell 都能跑）：
          <span class="font-mono text-[10px]">sh ./restore/restore.sh --check</span> →
          <span class="font-mono text-[10px]">--dry-run</span> →
          <span class="font-mono text-[10px]">--apply</span>；包内顶层有
          <span class="font-mono text-[10px]">恢复说明.txt</span>，下载后直接看它。
        </div>
      </div>
    </div>

    <!-- 恢复与迁移 -->
    <div class="card">
      <div class="card-header">
        <span class="card-title">恢复与迁移</span>
        <div class="card-tools">
          <span class="text-[11px] text-faint">在另一台带 Docker 的小米路由器上整套还原</span>
          <button class="btn h-7 px-2 text-[11px]" :disabled="rehearseBusy" @click="rehearse()">
            {{ rehearseBusy ? '预演中…' : '恢复预演' }}
          </button>
        </div>
      </div>
      <div class="card-body space-y-3">
        <div v-if="rehearseLines.length" class="rounded-[4px] border p-2 font-mono text-[11px] leading-5 overflow-x-auto"
             :class="rehearseState === 'ok' ? 'border-ok/40 bg-ok/10 text-ok' : 'border-danger/40 bg-danger/10 text-danger'">
          <div>恢复预演：{{ rehearseState === 'ok' ? '可完整还原' : '存在问题' }}</div>
          <div v-for="(l, i) in rehearseLines" :key="i" class="whitespace-pre">{{ l }}</div>
        </div>
        <div class="text-[12px] text-muted leading-relaxed">
          把 U 盘插到新路由器，用 SSH 执行：
        </div>
        <pre class="rounded-[4px] border border-line/60 bg-white/70 p-2 font-mono text-[11px] leading-5 overflow-x-auto">sh /mnt/&lt;新U盘挂载点&gt;/backups/latest/restore/restore.sh --check
sh /mnt/&lt;新U盘挂载点&gt;/backups/latest/restore/restore.sh --dry-run
sh /mnt/&lt;新U盘挂载点&gt;/backups/latest/restore/restore.sh --apply --force</pre>
        <div class="text-[12px] text-muted leading-relaxed">
          恢复器会自己探测新机的 <span class="font-mono text-[11px]">/data</span>、U 盘挂载点和 docker 位置，
          并把包内写死的旧盘路径改写成新盘路径；周备还会把 Docker 引擎装到新盘、补回
          <span class="font-mono text-[11px]">/etc/init.d/mi_docker</span>。整个过程不需要人工改脚本。
        </div>
        <div class="grid grid-cols-1 md:grid-cols-3 gap-2 text-[11px]">
          <div class="rounded-[4px] border border-line/60 p-2">
            <div class="text-ink mb-1">① 只坏了 /data</div>
            <div class="text-faint leading-relaxed">U 盘还在 → 直接 --apply，几分钟内面板与容器全部回来。</div>
          </div>
          <div class="rounded-[4px] border border-line/60 p-2">
            <div class="text-ink mb-1">② 换了新 U 盘</div>
            <div class="text-faint leading-relaxed">把本备份目录拷到新盘 → --apply，引擎与静态资源一并装到新盘。</div>
          </div>
          <div class="flex flex-col rounded-[4px] border border-line/60 p-2">
            <div class="text-ink mb-1">③ 换了一台路由器</div>
            <div class="text-faint leading-relaxed">装上 Docker → 插盘 → --apply，脚本自动适配新机路径。</div>
          </div>
        </div>
        <div class="text-[11px] text-faint leading-relaxed">
          注意：日备不含镜像与静态资源；整机迁移请用周备（-w），或用日备恢复后再跑一次周备。
          AdGuard 的查询日志/统计刻意不备份，恢复后从零统计。
        </div>
      </div>
    </div>
  </div>
</template>
