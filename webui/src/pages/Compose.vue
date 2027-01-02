<script setup>
import { ref, computed, onMounted } from 'vue'
import { api } from '../api'
import { fetchLinks, linksFor, saveLink } from '../links'
import { CGI_BASE, withToken } from '../cgi'
import { routerHost } from '../runtime'

const API = CGI_BASE + '/compose'

const list = ref([])
const containers = ref([])
const links = ref({})
const loading = ref(false)
const error = ref('')
const busy = ref('')
const modal = ref(null)
const modalText = ref('')
const form = ref({ name: '', yaml: '' })

async function call(action, params, method) {
  const qs = new URLSearchParams({ action })
  Object.keys(params || {}).forEach(k => qs.set(k, params[k]))
  const url = method === 'POST' ? withToken(API) : withToken(API + '?' + qs.toString())
  const opt = {}
  if (method === 'POST') {
    opt.method = 'POST'
    opt.headers = { 'Content-Type': 'application/x-www-form-urlencoded' }
    opt.body = qs.toString()
  }
  const ctl = new AbortController()
  const slow = ['up', 'pull', 'restart', 'create'].indexOf(action) >= 0
  const timer = setTimeout(() => ctl.abort(), slow ? 180000 : 30000)
  try {
    const res = await fetch(url, { ...opt, signal: ctl.signal })
    return await res.json()
  } finally { clearTimeout(timer) }
}

async function load() {
  error.value = ''
  if (loading.value) return
  loading.value = true
  try {
    const d = await call('list')
    list.value = Array.isArray(d) ? d : (d && d.data) || []
  } catch (e) { error.value = e.message }
  try {
    const arr = await api.containers()
    containers.value = Array.isArray(arr) ? arr : []
  } catch (e) { }
  links.value = await fetchLinks()
  loading.value = false
}

function projectContainers(name) {
  return containers.value.filter(c => ((c.Labels || {})['com.docker.compose.project'] || '') === name)
}
function projectLinks(name) {
  const out = []
  const seen = new Set()
  const push = l => { if (l && l.url && !seen.has(l.url)) { seen.add(l.url); out.push(l) } }
  ;(links.value[name] ? [{ url: links.value[name], label: '入口' }] : []).forEach(push)
  for (const c of projectContainers(name)) linksFor(c, links.value).forEach(push)
  return out
}
async function setLink(key) {
  const cur = links.value[key] || ''
  const url = window.prompt('设置「' + key + '」的入口地址（留空删除）', cur || 'http://' + routerHost() + ':')
  if (url === null) return
  if (!url.trim()) { links.value = { ...links.value }; delete links.value[key]; await saveLink(key, '') ; return }
  await saveLink(key, url.trim())
  links.value = await fetchLinks()
}

async function act(action, name, label) {
  busy.value = name + action
  try {
    const d = await call(action, { proj: name }, 'POST')
    if (d && d.ok === false) error.value = label + '失败：' + (d.msg || '')
    await new Promise(r => setTimeout(r, 800))
    await load()
  } catch (e) { error.value = label + '失败：' + e.message } finally { busy.value = '' }
}

async function showLogs(name) {
  modal.value = { title: '日志 · ' + name, kind: 'logs' }
  modalText.value = '加载中…'
  try {
    const d = await call('logs', { proj: name, lines: 200 })
    modalText.value = typeof d === 'string' ? d : (d.out || d.data || JSON.stringify(d))
  } catch (e) { modalText.value = '加载失败：' + e.message }
}
async function showYaml(name) {
  modal.value = { title: 'YAML · ' + name, kind: 'yaml' }
  modalText.value = '加载中…'
  try {
    const d = await call('yaml', { proj: name })
    modalText.value = typeof d === 'string' ? d : (d.yaml || d.data || JSON.stringify(d))
  } catch (e) { modalText.value = '加载失败：' + e.message }
}
async function remove(name) {
  if (!window.confirm('删除 compose 项目「' + name + '」？容器会被移除。')) return
  try {
    const d = await call('delete', { proj: name }, 'POST')
    if (d && d.ok === false) { error.value = '删除失败：' + (d.msg || ''); return }
    await load()
  } catch (e) { error.value = '删除失败：' + e.message }
}
async function create() {
  if (!form.value.name.trim() || !form.value.yaml.trim()) { error.value = '请填写项目名和 YAML'; return }
  try {
    const nm = form.value.name.trim()
    const d = await call('create', { name: nm, start: '1', yaml: btoa(unescape(encodeURIComponent(form.value.yaml))) }, 'POST')
    if (d && d.ok === false) { error.value = '创建失败：' + (d.msg || ''); return }
    modal.value = null
    form.value = { name: '', yaml: '' }
    error.value = ''
    await new Promise(r => setTimeout(r, 1500))
    await load()
  } catch (e) { error.value = '创建失败：' + e.message }
}

onMounted(load)
</script>

<template>
  <div class="space-y-3">
    <div class="flex items-center gap-3">
      <button class="btn" @click="load">刷新</button>
      <button class="btn btn-primary" @click="modal = { title: '新建项目', kind: 'create' }">新建项目</button>
      <span v-if="error" class="text-[12px] text-danger">{{ error }}</span>
    </div>
    <div class="card overflow-hidden">
      <table class="w-full">
        <thead><tr><th class="th">项目</th><th class="th">状态</th><th class="th">入口</th><th class="th text-right">操作</th></tr></thead>
        <tbody>
          <tr v-for="p in list" :key="p.name" class="hover:bg-raised/60">
            <td class="td">{{ p.name }}</td>
            <td class="td">
              <span class="inline-flex items-center gap-1.5">
                <span class="w-1.5 h-1.5 rounded-full" :class="p.running === p.total && p.total > 0 ? 'bg-ok' : (p.running > 0 ? 'bg-signal' : 'bg-faint')"></span>
                {{ p.running === p.total && p.total > 0 ? '运行中' : (p.running > 0 ? '部分运行' : '已停止') }}
                <span class="text-faint">({{ p.running }}/{{ p.total }})</span>
              </span>
            </td>
            <td class="td whitespace-nowrap">
              <a v-for="l in projectLinks(p.name)" :key="l.url" :href="l.url" target="_blank" rel="noopener"
                 class="btn mr-1.5 text-[12px]" :title="l.url">{{ l.label }}</a>
              <button class="btn text-[12px]" title="设置入口地址" @click="setLink(p.name)">＋</button>
            </td>
            <td class="td text-right whitespace-nowrap">
              <button class="btn mr-1.5" :disabled="!!busy" @click="act('up', p.name, '启动')">启动</button>
              <button class="btn mr-1.5" :disabled="!!busy" @click="act('down', p.name, '停止')">停止</button>
              <button class="btn mr-1.5" :disabled="!!busy" @click="act('restart', p.name, '重启')">重启</button>
              <button class="btn mr-1.5" @click="showLogs(p.name)">日志</button>
              <button class="btn mr-1.5" @click="showYaml(p.name)">YAML</button>
              <button class="btn btn-danger" @click="remove(p.name)">删除</button>
            </td>
          </tr>
          <tr v-if="!list.length"><td class="td text-faint" colspan="4">{{ loading ? '加载中…' : '暂无 compose 项目' }}</td></tr>
        </tbody>
      </table>
    </div>

    <div v-if="modal" class="fixed inset-0 bg-black/70 flex items-center justify-center p-6 z-50" @click.self="modal = null">
      <div class="card w-full max-w-[820px] max-h-[80vh] flex flex-col">
        <div class="flex items-center justify-between px-5 h-12 border-b border-line">
          <span class="text-[13px] font-medium">{{ modal.title }}</span>
          <button class="btn" @click="modal = null">关闭</button>
        </div>
        <div class="p-4 overflow-auto">
          <template v-if="modal.kind === 'create'">
            <input v-model="form.name" class="input w-full mb-3" placeholder="项目名（目录名）" />
            <textarea v-model="form.yaml" class="input w-full h-[320px] font-mono text-[12px] p-3" placeholder="services:
  web:
    image: nginx:alpine"></textarea>
            <div class="flex justify-end mt-3"><button class="btn btn-primary" @click="create">创建并启动</button></div>
          </template>
          <pre v-else class="text-[12px] font-mono text-muted whitespace-pre-wrap">{{ modalText }}</pre>
        </div>
      </div>
    </div>
  </div>
</template>
