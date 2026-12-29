<script setup>
import { ref, onMounted, onUnmounted, computed, watch, defineAsyncComponent } from 'vue'
import { api, state, setToken } from './api'
import Overview from './pages/Overview.vue'
// 首屏只加载概览；其余页面按需懒加载（代码分包，首开 JS 更小、解析更快）
const Containers = defineAsyncComponent(() => import('./pages/Containers.vue'))
const Images = defineAsyncComponent(() => import('./pages/Images.vue'))
const Volumes = defineAsyncComponent(() => import('./pages/Volumes.vue'))
const Networks = defineAsyncComponent(() => import('./pages/Networks.vue'))
const Settings = defineAsyncComponent(() => import('./pages/Settings.vue'))
const Clash = defineAsyncComponent(() => import('./pages/Clash.vue'))
const Tools = defineAsyncComponent(() => import('./pages/Tools.vue'))
const Behavior = defineAsyncComponent(() => import('./pages/Behavior.vue'))
const Compose = defineAsyncComponent(() => import('./pages/Compose.vue'))

const KNOWN = ['overview','containers','images','volumes','networks','behavior','compose','clash','tools','settings']
const initial = (location.hash.replace(/^#\/?/, '').split('/')[0] || 'overview')
const route = ref(KNOWN.includes(initial) ? initial : 'overview')
const drawer = ref(false)
const phone = ref(false)
const nowTick = ref(Date.now())
const online = computed(() => state.lastOk > 0 && (nowTick.value - state.lastOk) < 60000)
const username = ref('admin')
const password = ref('')
const error = ref('')
const loading = ref(false)
const sys = ref(null)

const nav = [
  { id: 'overview', label: '概览', icon: 'M4 13h6V4H4v9zm10 7h6V4h-6v16zM4 20h6v-5H4v5z' },
  { id: 'containers', label: '容器', icon: 'M4 8l8-4 8 4v8l-8 4-8-4V8z' },
  { id: 'images', label: '镜像', icon: 'M4 6h16v5H4V6zm0 7h16v5H4v-5z' },
  { id: 'volumes', label: '存储卷', icon: 'M4 7l8-3 8 3-8 3-8-3zm0 5l8 3 8-3m-16 5l8 3 8-3' },
  { id: 'networks', label: '网络', icon: 'M12 3v6m0 6v6M3 12h6m6 0h6' },
  { id: 'behavior', label: '行为管理', icon: 'M4 6h16M4 12h10M4 18h7' },
  { id: 'compose', label: 'Docker Compose', icon: 'M4 7l8-4 8 4v10l-8 4-8-4V7z' },
  { id: 'clash', label: 'ShellClash', icon: 'M12 3l7 3v6c0 4-3 7-7 9-4-2-7-5-7-9V6l7-3z' },
  { id: 'tools', label: '工具', icon: 'M4 7h9m3 0h4M4 17h4m3 0h9M8 4v6M16 14v6' },
  { id: 'settings', label: '设置', icon: 'M12 8a4 4 0 100 8 4 4 0 000-8zm8.4 4a8.4 8.4 0 01-.1 1.2l2 1.6-2 3.4-2.4-1a8.5 8.5 0 01-2 1.2l-.4 2.6h-4l-.4-2.6a8.5 8.5 0 01-2-1.2l-2.4 1-2-3.4 2-1.6a8.4 8.4 0 010-2.4l-2-1.6 2-3.4 2.4 1a8.5 8.5 0 012-1.2L11.6 3h4l.4 2.6a8.5 8.5 0 012 1.2l2.4-1 2 3.4-2 1.6c.1.4.1.8.1 1.2z' }
]

watch(route, () => {
  drawer.value = false
  syncHash()
  const sec = document.querySelector('section')
  if (sec) sec.scrollTop = 0
})

const bottomTabs = [
  { id: 'overview', label: '概览', icon: 'M4 13h6V4H4v9zm10 7h6V4h-6v16zM4 20h6v-5H4v5z' },
  { id: 'containers', label: '容器', icon: 'M4 8l8-4 8 4v8l-8 4-8-4V8z' },
  { id: 'behavior', label: '行为', icon: 'M4 6h16M4 12h10M4 18h7' },
  { id: 'more', label: '更多', icon: 'M4 7h16M4 12h16M4 17h16' }
]

function go(id) {
  if (id === 'more') { drawer.value = true; return }
  route.value = id
}

const pageTitle = computed(() => (nav.find(n => n.id === route.value) || { label: '概览' }).label)

const page = computed(() => ({ overview: Overview, containers: Containers, images: Images, volumes: Volumes, networks: Networks, behavior: Behavior, compose: Compose, clash: Clash, tools: Tools, settings: Settings }[route.value]))

async function doLogin() {
  error.value = ''
  loading.value = true
  try {
    const res = await api.login(username.value, password.value)
    const token = res && (res.Data || res.data || res.token)
    if (!token || typeof token !== 'string') throw new Error('登录失败')
    setToken(token)
    await loadSys()
  } catch (e) {
    error.value = e.message
  } finally {
    loading.value = false
  }
}

async function loadSys() {
  try { sys.value = await api.systemInfo() } catch (e) { }
}

function logout() {
  setToken('')
  sys.value = null
}

function syncHash() {
  const h = '#/' + route.value
  if (location.hash !== h) history.replaceState(null, '', h)
}

function onHashChange() {
  const r = (location.hash.replace(/^#\/?/, '').split('/')[0] || 'overview')
  if (KNOWN.includes(r) && r !== route.value) route.value = r
}

function detectPhone() {
  const coarse = window.matchMedia && window.matchMedia('(pointer: coarse)').matches
  phone.value = (coarse && window.innerWidth < 1024) || window.innerWidth < 768
  if (typeof document !== 'undefined') {
    document.documentElement.classList.toggle('phone', phone.value)
  }
}

onMounted(() => {
  detectPhone()
  window.addEventListener('hashchange', onHashChange)
  window.addEventListener('resize', detectPhone)
  window.addEventListener('orientationchange', detectPhone)
  if (state.token) loadSys()
  pingTimer = setInterval(() => { nowTick.value = Date.now(); if (state.token && !document.hidden) loadSys() }, 15000)
})

let pingTimer = null
onUnmounted(() => { if (pingTimer) clearInterval(pingTimer) })
</script>
<template>
  <div v-if="!state.token" class="login-wrap">
    <form class="login-card" @submit.prevent="doLogin">
      <div class="flex items-center gap-2.5">
        <span class="w-9 h-9 rounded-[6px] bg-primary text-white flex items-center justify-center">
          <svg viewBox="0 0 24 24" class="w-5 h-5" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M4 8l8-4 8 4v8l-8 4-8-4V8z"/></svg>
        </span>
        <div>
          <div class="text-[15px] font-semibold leading-tight">BE7000 Console</div>
          <div class="text-[11px] text-faint">SimpleDocker</div>
        </div>
      </div>
      <div class="mt-6 space-y-3">
        <input v-model="username" class="input w-full" placeholder="账号" autocomplete="username" />
        <input v-model="password" type="password" class="input w-full" placeholder="密码" autocomplete="current-password" />
      </div>
      <p v-if="error" class="mt-3 text-[12px] text-danger">{{ error }}</p>
      <button class="btn btn-primary w-full justify-center mt-5" :disabled="loading">{{ loading ? '登录中…' : '登录' }}</button>
    </form>
  </div>

  <div v-else class="app-shell">
    <div v-if="drawer && phone" class="fixed inset-0 bg-black/60 z-30" @click="drawer = false"></div>

    <aside class="sidebar" :class="phone
        ? ['fixed inset-y-0 left-0 z-40 w-[250px] transition-transform duration-200', drawer ? 'translate-x-0' : '-translate-x-full']
        : 'w-[250px]'">
      <div class="sidebar-brand">
        <span class="sidebar-brand-icon">
          <svg viewBox="0 0 24 24" class="w-[18px] h-[18px]" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M4 8l8-4 8 4v8l-8 4-8-4V8z"/></svg>
        </span>
        <span class="min-w-0">
          <span class="block text-[13px] font-semibold leading-tight truncate">BE7000 Console</span>
          <span class="block text-[10px] text-faint">SimpleDocker</span>
        </span>
        <button v-if="phone" class="ml-auto h-8 w-8 flex items-center justify-center text-muted hover:text-ink" @click="drawer = false">
          <svg viewBox="0 0 24 24" class="w-4 h-4" fill="none" stroke="currentColor" stroke-width="1.8"><path d="M6 6l12 12M18 6L6 18"/></svg>
        </button>
      </div>

      <div class="sidebar-user">
        <span class="avatar">A</span>
        <div class="min-w-0 flex-1">
          <div class="text-[12px] text-ink truncate">admin</div>
          <div class="text-[10px] text-faint truncate">{{ sys ? sys.HostName : '—' }}</div>
        </div>
        <span class="w-2 h-2 rounded-full shrink-0" :class="online ? 'bg-ok' : 'bg-danger'"></span>
      </div>

      <nav class="sidebar-nav">
        <div class="nav-caption">导航</div>
        <button v-for="n in nav" :key="n.id" class="nav-link" :class="route === n.id ? 'active' : ''" @click="route = n.id; drawer = false">
          <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round"><path :d="n.icon" /></svg>
          <span class="truncate">{{ n.label }}</span>
        </button>
      </nav>

      <div class="sidebar-footer">
        <button class="btn w-full justify-center" @click="logout">退出登录</button>
      </div>
    </aside>

    <div class="flex-1 min-w-0 flex flex-col">
      <header class="topbar">
        <button v-if="phone" class="h-8 w-8 -ml-1 flex items-center justify-center text-muted hover:text-ink" @click="drawer = true" aria-label="菜单">
          <svg viewBox="0 0 24 24" class="w-5 h-5" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round"><path d="M4 7h16M4 12h16M4 17h16"/></svg>
        </button>
        <div class="text-[12px] text-muted truncate">{{ sys ? sys.HostName : 'BE7000' }}</div>
        <div class="ml-auto flex items-center gap-3 shrink-0">
          <span class="conn-pill" :class="online ? 'ok' : 'bad'" :title="state.lastErr || ''">
            <span class="w-1.5 h-1.5 rounded-full" :class="online ? 'bg-ok' : 'bg-danger'"></span>
            {{ online ? '已连接' : '连接异常' }}
          </span>
          <span v-if="sys && !phone" class="text-[11px] text-faint">{{ sys.OS }} · {{ sys.Arch }} · {{ sys.Core }} 核</span>
        </div>
      </header>

      <div class="content-header">
        <h1>{{ pageTitle }}</h1>
        <div class="crumb">首页 <span>/</span> {{ pageTitle }}</div>
      </div>

      <section class="app-content" :class="phone ? 'pb-[76px]' : ''">
        <keep-alive>
          <component :is="page" />
        </keep-alive>
      </section>
    </div>

    <nav v-if="phone" class="bottom-nav">
      <div class="grid grid-cols-4 h-14">
        <button v-for="t in bottomTabs" :key="t.id" class="flex flex-col items-center justify-center gap-0.5"
          :class="route === t.id ? 'text-primary' : 'text-muted'" @click="go(t.id)">
          <svg viewBox="0 0 24 24" class="w-[18px] h-[18px]" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round"><path :d="t.icon" /></svg>
          <span class="text-[10px]">{{ t.label }}</span>
        </button>
      </div>
    </nav>
  </div>
</template>
