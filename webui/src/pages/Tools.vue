<script setup>
import { ref, computed, onMounted, onUnmounted } from 'vue'
import SelfTest from './tools/SelfTest.vue'
import Backup from './tools/Backup.vue'

const TABS = [
  { id: 'selftest', label: '系统自检', hint: '每日 06:10 自动体检' },
  { id: 'backup', label: '备份与恢复', hint: '每日 03:35 自动备份到 U 盘' }
]

function readSub() {
  const seg = location.hash.replace(/^#\/?/, '').split('/')
  return seg[1] === 'backup' ? 'backup' : 'selftest'
}

const sub = ref(readSub())
const page = computed(() => (sub.value === 'backup' ? Backup : SelfTest))
const hint = computed(() => (TABS.find(t => t.id === sub.value) || {}).hint || '')

function go(id) {
  if (sub.value === id) return
  sub.value = id
  const h = '#/tools' + (id === 'selftest' ? '' : '/' + id)
  if (location.hash !== h) history.replaceState(null, '', h)
}

function onHash() { sub.value = readSub() }

onMounted(() => window.addEventListener('hashchange', onHash))
onUnmounted(() => window.removeEventListener('hashchange', onHash))
</script>

<template>
  <div class="space-y-4">
    <!-- 二级横栏菜单：系统自检 / 备份与恢复 -->
    <div class="flex items-end gap-1 border-b border-line">
      <button
        v-for="t in TABS" :key="t.id"
        class="-mb-px h-9 px-3 border-b-2 text-[13px] transition-colors"
        :class="sub === t.id ? 'border-primary text-ink font-medium' : 'border-transparent text-muted hover:text-ink'"
        @click="go(t.id)">
        {{ t.label }}
      </button>
      <span class="ml-auto pb-2 text-[11px] text-faint hidden md:inline">{{ hint }}</span>
    </div>

    <component :is="page" />
  </div>
</template>
