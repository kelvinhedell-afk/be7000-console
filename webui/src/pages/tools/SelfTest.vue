<script setup>
import { ref, computed, onMounted } from 'vue'

const HOST = location.hostname
const CGI = 'http://' + HOST + ':9002/cgi-bin'
const token = () => localStorage.getItem('sd_token') || ''
const legacy = 'http://' + HOST + ':9001/legacy/'

const latest = ref(null)
const runs = ref([])
const logs = ref([])
const suggests = ref([])
const busy = ref('')
const error = ref('')
const logDate = ref('')
const logFilter = ref('all')
const logLimit = ref(200)

async function call(path, opts) {
  const r = await fetch(CGI + path, {
    headers: { Authorization: token() },
    cache: 'no-store',
    ...(opts || {})
  })
  if (!r.ok) throw new Error('HTTP ' + r.status)
  return await r.json()
}

async function loadLatest() {
  try {
    const d = await call('/selftest?action=latest')
    latest.value = d && d.day ? d : null
  } catch (e) { error.value = '读取自检状态失败：' + e.message }
}

async function loadRuns() {
  try {
    const d = await call('/selftest?action=runs&days=14')
    runs.value = (d && d.runs) || []
  } catch (e) { }
}

async function loadLogs() {
  try {
    const p = ['/selftest?action=log', 'limit=' + logLimit.value]
    if (logDate.value) p.push('date=' + logDate.value)
    if (logFilter.value !== 'all') p.push('only=' + logFilter.value)
    const d = await call(p.length > 1 ? p[0] + '&' + p.slice(1).join('&') : p[0])
    logs.value = (d && d.logs) || []
  } catch (e) { error.value = '读取日志失败：' + e.message }
}

async function loadSuggest() {
  try {
    const d = await call('/selftest?action=suggest')
    suggests.value = (d && d.items) || []
  } catch (e) { }
}

async function runNow() {
  busy.value = 'run'
  error.value = ''
  try {
    const r = await fetch(CGI + '/selftest?action=run', {
      method: 'POST',
      headers: { Authorization: token() },
      cache: 'no-store'
    })
    const d = await r.json()
    if (d && d.started === false) { error.value = d.msg || '自检正在运行'; return }
    for (let i = 0; i < 40; i++) {
      await new Promise(x => setTimeout(x, 1500))
      const s = await call('/selftest?action=status')
      if (s && s.running === false) {
        latest.value = s.latest && s.latest.day ? s.latest : latest.value
        break
      }
    }
    await Promise.all([loadLatest(), loadRuns(), loadLogs(), loadSuggest()])
  } catch (e) {
    error.value = '触发自检失败：' + e.message
  } finally { busy.value = '' }
}

const rate = computed(() => (latest.value && latest.value.rate) || 0)
const rateColor = computed(() => {
  const r = rate.value
  return r >= 95 ? 'text-ok' : (r >= 80 ? 'text-signal' : 'text-danger')
})
const failCount = computed(() => (latest.value && latest.value.fail) || 0)
const warnCount = computed(() => (latest.value && latest.value.warn) || 0)

const grouped = computed(() => {
  const m = {}
  for (const l of logs.value) (m[l.mod] = m[l.mod] || []).push(l)
  return Object.keys(m).map(k => ({ mod: k, list: m[k] }))
})
const failRows = computed(() => logs.value.filter(l => l.ok === false))
const trend = computed(() => runs.value.slice(-14))

function sevClass(sev) {
  return sev === 'P0' ? 'text-danger' : (sev === 'P1' ? 'text-signal' : (sev === 'P2' ? 'text-info' : 'text-faint'))
}
function okClass(ok) {
  return ok === true ? 'text-ok' : (ok === null ? 'text-faint' : 'text-danger')
}
function okText(ok) {
  return ok === true ? '通过' : (ok === null ? '跳过' : '失败')
}
function barH(r) { return Math.max(3, Math.round(r * 0.42)) }

onMounted(() => { loadLatest(); loadRuns(); loadLogs(); loadSuggest() })
</script>

<template>
  <div class="space-y-4">
    <!-- 自检总览 -->
    <div class="card">
      <div class="card-header">
        <span class="card-title">系统自检</span>
        <div class="card-tools">
          <span class="text-[11px] text-faint">每日 06:10 自动执行</span>
          <button class="btn h-7 px-2 text-[11px]" :disabled="!!busy" @click="runNow">
            {{ busy === 'run' ? '自检中…' : '立即自检' }}
          </button>
          <button class="btn h-7 px-2 text-[11px]" @click="loadLatest(); loadRuns(); loadLogs(); loadSuggest()">刷新</button>
        </div>
      </div>
      <div class="card-body">
        <div v-if="latest" class="grid grid-cols-2 lg:grid-cols-5 gap-3">
          <div class="small-box">
            <div class="small-box-label">通过率</div>
            <div class="small-box-value" :class="rateColor">{{ rate }}%</div>
          </div>
          <div class="small-box">
            <div class="small-box-label">检查项</div>
            <div class="small-box-value">{{ latest.total }}</div>
          </div>
          <div class="small-box">
            <div class="small-box-label">失败</div>
            <div class="small-box-value" :class="failCount ? 'text-danger' : 'text-ok'">{{ failCount }}</div>
          </div>
          <div class="small-box">
            <div class="small-box-label">警告</div>
            <div class="small-box-value" :class="warnCount ? 'text-signal' : ''">{{ warnCount }}</div>
          </div>
          <div class="small-box">
            <div class="small-box-label">上次执行</div>
            <div class="small-box-value text-[13px] font-mono">{{ (latest.at || '').slice(5) }}</div>
          </div>
        </div>
        <div v-else class="text-[12px] text-faint">还没有自检记录，点「立即自检」跑一次。</div>
        <div v-if="error" class="mt-3 text-[12px] text-danger">{{ error }}</div>
      </div>
    </div>

    <!-- 趋势 -->
    <div v-if="trend.length" class="card">
      <div class="card-header"><span class="card-title">近 14 天通过率</span></div>
      <div class="card-body">
        <div class="flex items-end gap-1.5 h-[60px]">
          <div v-for="r in trend" :key="r.day + r.at" class="flex-1 flex flex-col items-center justify-end gap-1"
               :title="r.day + ' ' + r.at + ' · ' + r.rate + '%'">
            <span class="text-[10px] tabular-nums" :class="r.rate >= 95 ? 'text-ok' : (r.rate >= 80 ? 'text-signal' : 'text-danger')">{{ r.rate }}</span>
            <div class="w-full rounded-sm" :class="r.rate >= 95 ? 'bg-ok/70' : (r.rate >= 80 ? 'bg-signal/70' : 'bg-danger/70')"
                 :style="{ height: barH(r.rate) + 'px' }"></div>
          </div>
        </div>
        <div class="flex justify-between text-[10px] text-faint mt-1">
          <span>{{ trend[0].day.slice(5) }}</span>
          <span>{{ trend[trend.length - 1].day.slice(5) }}</span>
        </div>
      </div>
    </div>

    <!-- 检查明细 -->
    <div class="card">
      <div class="card-header">
        <span class="card-title">检查明细</span>
        <div class="card-tools">
          <select v-model="logFilter" class="input h-7 py-0 text-[11px] w-[100px]" @change="loadLogs">
            <option value="all">全部</option>
            <option value="fail">仅失败</option>
            <option value="warn">仅警告</option>
            <option value="skip">仅跳过</option>
          </select>
          <input v-model="logDate" class="input h-7 py-0 text-[11px] w-[120px]" placeholder="YYYY-MM-DD" @keyup.enter="loadLogs" />
          <button class="btn h-7 px-2 text-[11px]" @click="loadLogs">查询</button>
        </div>
      </div>
      <div class="card-body">
        <div v-if="failRows.length" class="mb-3 rounded-[4px] border border-danger/40 bg-danger/10 p-2 text-[12px] text-danger">
          <div v-for="f in failRows.slice(0, 5)" :key="f.mod + f.chk" class="flex gap-2">
            <span class="font-mono">[{{ f.sev }}]</span>
            <span class="flex-1">{{ f.mod }} / {{ f.chk }}</span>
            <span class="text-danger/80">{{ f.note }}</span>
          </div>
        </div>
        <div v-for="g in grouped" :key="g.mod" class="mb-2">
          <div class="text-[11px] text-muted px-1 mb-1">{{ g.mod }}</div>
          <div class="grid grid-cols-1 lg:grid-cols-2 gap-x-4">
            <div v-for="l in g.list" :key="l.mod + l.chk" class="flex items-center gap-2 py-1 border-b border-line/60 text-[12px]">
              <span class="w-7 shrink-0 font-mono text-[10px]" :class="sevClass(l.sev)">{{ l.sev }}</span>
              <span class="flex-1 truncate">{{ l.chk }}</span>
              <span class="text-[10px] text-faint tabular-nums w-[52px] text-right">{{ l.ms }}ms</span>
              <span class="w-8 text-right text-[11px]" :class="okClass(l.ok)">{{ okText(l.ok) }}</span>
            </div>
          </div>
        </div>
        <div v-if="!logs.length" class="text-[12px] text-faint">暂无日志</div>
      </div>
    </div>

    <!-- 改进建议 -->
    <div class="card">
      <div class="card-header">
        <span class="card-title">改进建议</span>
        <span class="text-[11px] text-faint">每次自检自动生成</span>
      </div>
      <div class="card-body space-y-2">
        <div v-for="(s, i) in suggests" :key="i" class="flex gap-2 text-[12px]">
          <span class="shrink-0 mt-[2px] w-1.5 h-1.5 rounded-full"
                :class="s.level === 'warn' ? 'bg-signal' : (s.level === 'ok' ? 'bg-ok' : 'bg-info')"></span>
          <div class="min-w-0">
            <div class="text-ink">{{ s.title }}</div>
            <div class="text-[11px] text-faint">{{ s.detail }}</div>
          </div>
        </div>
        <div v-if="!suggests.length" class="text-[12px] text-faint">暂无建议</div>
      </div>
    </div>

    <!-- 迁移状态 -->
    <div class="card p-5">
      <div class="label">迁移状态</div>
      <p class="mt-2 text-[13px] text-muted leading-relaxed">
        行为管理（看板 / 终端 / 流量统计 / 上网记录 / 规则添加 / 特征库）、Docker Compose、ShellClash
        均已迁移到新界面左侧菜单。旧界面保留在 <span class="font-mono">/legacy/</span> 作为回退。
      </p>
    </div>
    <div class="card p-4 flex items-center justify-between">
      <div>
        <div class="text-[13px] font-medium">旧版控制台</div>
        <div class="text-[12px] text-muted mt-1">SimpleDocker 原界面（Vue 2 + Ant Design），仍可登录使用</div>
      </div>
      <a :href="legacy" target="_blank" class="btn">打开</a>
    </div>
  </div>
</template>
