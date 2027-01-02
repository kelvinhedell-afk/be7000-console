<script setup>
import { ref, onMounted, onActivated } from 'vue'
import { api } from '../api'
import { fetchLinks, linksFor, saveLink } from '../links'
import { routerHost } from '../runtime'

const list = ref([])
const busy = ref('')
const error = ref('')
const links = ref({})
const isPhone = ref(false)

async function load() {
  error.value = ''
  try {
    const d = await api.containers()
    list.value = Array.isArray(d) ? d : []
  } catch (e) { error.value = e.message }
  links.value = await fetchLinks()
}

async function op(c, action) {
  if (action === 'remove' && !window.confirm('删除容器「' + name(c) + '」？不可恢复。')) return
  if (action === 'restart' && !window.confirm('重启容器「' + name(c) + '」？')) return
  busy.value = c.Id + action
  error.value = ''
  try {
    if (action === 'remove') await api.removeContainer(c.Id, true)
    else await api.operate(c.Id, action)
    await new Promise(r => setTimeout(r, 600))
    await load()
  } catch (e) { error.value = action + ' 失败：' + e.message } finally { busy.value = '' }
}

function name(c) { return (c.Names && c.Names[0] || '').replace(/^\//, '') }
function ports(c) {
  const seen = new Set()
  return (c.Ports || []).filter(p => p.PublicPort).map(p => p.PublicPort + '→' + p.PrivatePort).filter(s => (seen.has(s) ? false : (seen.add(s), true))).join(', ') || '—'
}
function state(c) { return (c.State || '').toLowerCase() }
function linksOf(c) { return linksFor(c, links.value) }
async function setLink(c) {
  const key = name(c)
  const cur = links.value[key] || ''
  const url = window.prompt('设置「' + key + '」的入口地址', cur || 'http://' + routerHost() + ':')
  if (url === null || !url.trim()) return
  await saveLink(key, url.trim())
  links.value = await fetchLinks()
}
function detectPhone() {
  const coarse = window.matchMedia('(pointer: coarse)').matches
  isPhone.value = (coarse && window.innerWidth < 1024) || window.innerWidth < 768
}
onMounted(() => { detectPhone(); load() })
onActivated(load)
</script>

<template>
  <div class="space-y-3">
    <div class="flex items-center gap-3">
      <button class="btn" @click="load">刷新</button>
      <span v-if="error" class="text-[12px] text-danger">{{ error }}</span>
    </div>
    <div v-if="!isPhone" class="card overflow-hidden">
      <table class="w-full">
        <thead>
          <tr>
            <th class="th">名称</th><th class="th">镜像</th><th class="th">状态</th><th class="th">端口</th><th class="th">入口</th><th class="th text-right">操作</th>
          </tr>
        </thead>
        <tbody>
          <tr v-for="c in list" :key="c.Id" class="hover:bg-raised/60">
            <td class="td">{{ name(c) }}</td>
            <td class="td text-muted">{{ c.Image }}</td>
            <td class="td">
              <span class="inline-flex items-center gap-1.5">
                <span class="w-1.5 h-1.5 rounded-full" :class="state(c) === 'running' ? 'bg-ok' : 'bg-faint'"></span>
                {{ state(c) === 'running' ? '运行中' : (c.Status || '已停止') }}
              </span>
            </td>
            <td class="td text-muted">{{ ports(c) }}</td>
            <td class="td whitespace-nowrap">
              <a v-for="l in linksOf(c)" :key="l.url" :href="l.url" target="_blank" rel="noopener"
                 class="btn mr-1.5 text-[12px]" :title="l.url">{{ l.label }}</a>
              <button class="btn text-[12px]" title="设置入口地址" @click="setLink(c)">＋</button>
            </td>
            <td class="td text-right whitespace-nowrap">
              <button v-if="state(c) !== 'running'" class="btn mr-2" :disabled="busy === c.Id + 'start'" @click="op(c, 'start')">启动</button>
              <button v-else class="btn mr-2" :disabled="busy === c.Id + 'stop'" @click="op(c, 'stop')">停止</button>
              <button class="btn mr-2" :disabled="busy === c.Id + 'restart'" @click="op(c, 'restart')">重启</button>
              <button class="btn btn-danger" :disabled="busy === c.Id + 'remove'" @click="op(c, 'remove')">删除</button>
            </td>
          </tr>
          <tr v-if="!list.length"><td class="td text-faint" colspan="6">暂无容器</td></tr>
        </tbody>
      </table>
    </div>

    <div v-else class="space-y-2">
      <div v-for="c in list" :key="c.Id" class="card p-3">
        <div class="flex items-start justify-between gap-2">
          <div class="min-w-0">
            <div class="text-[14px] font-medium truncate">{{ name(c) }}</div>
            <div class="text-[11px] text-faint truncate mt-0.5">{{ c.Image }}</div>
          </div>
          <span class="text-[11px] shrink-0" :class="state(c) === 'running' ? 'text-ok' : 'text-faint'">
            {{ state(c) === 'running' ? '运行中' : (c.Status || '已停止') }}
          </span>
        </div>
        <div class="text-[11px] text-faint mt-1">{{ ports(c) }}</div>
        <div class="flex flex-wrap gap-2 mt-2">
          <a v-for="l in linksOf(c)" :key="l.url" :href="l.url" target="_blank" rel="noopener"
             class="btn text-[12px]">{{ l.label }}</a>
          <button class="btn text-[12px]" title="设置入口地址" @click="setLink(c)">＋</button>
        </div>
        <div class="grid grid-cols-3 gap-2 mt-3">
          <button v-if="state(c) !== 'running'" class="btn justify-center" :disabled="busy === c.Id + 'start'" @click="op(c, 'start')">启动</button>
          <button v-else class="btn justify-center" :disabled="busy === c.Id + 'stop'" @click="op(c, 'stop')">停止</button>
          <button class="btn justify-center" :disabled="busy === c.Id + 'restart'" @click="op(c, 'restart')">重启</button>
          <button class="btn btn-danger justify-center" :disabled="busy === c.Id + 'remove'" @click="op(c, 'remove')">删除</button>
        </div>
      </div>
      <div v-if="!list.length" class="card p-4 text-[12px] text-faint">暂无容器</div>
    </div>
  </div>
</template>
