<script setup>
import { ref, onMounted } from 'vue'
import { api } from '../api'
const list = ref([])
const error = ref('')
async function load() {
  try {
    const d = await api.volumes()
    list.value = (d && d.Data && d.Data.Volumes) || (d && d.Volumes) || []
  } catch (e) { error.value = e.message }
}
async function del(v) {
  if (!window.confirm('删除存储卷「' + v.Name + '」？数据将丢失。')) return
  error.value = ''
  try {
    await api.removeVolume(v.Name)
    await load()
  } catch (e) {
    if (window.confirm('删除失败：' + e.message + '\n\n尝试强制删除？')) {
      try { await api.removeVolume(v.Name, true); await load() } catch (e2) { error.value = '强制删除失败：' + e2.message }
    } else {
      error.value = '删除失败：' + e.message
    }
  }
}
function shortName(n) {
  if (!n) return '—'
  return /^[0-9a-f]{60,64}$/i.test(n) ? n.slice(0, 12) + '…' : n
}
function isAnon(n) { return /^[0-9a-f]{60,64}$/i.test(n || '') }
onMounted(load)
</script>
<template>
  <div class="space-y-3">
    <div class="flex items-center gap-3"><button class="btn" @click="load">刷新</button><span v-if="error" class="text-[12px] text-danger">{{ error }}</span></div>
    <div class="card overflow-hidden">
      <table class="w-full">
        <thead><tr><th class="th">名称</th><th class="th">驱动</th><th class="th">范围</th><th class="th text-right">操作</th></tr></thead>
        <tbody>
          <tr v-for="v in list" :key="v.Name" class="hover:bg-raised/60">
            <td class="td">
              <span class="font-mono text-[12px]" :title="v.Name">{{ shortName(v.Name) }}</span>
              <span v-if="isAnon(v.Name)" class="tag ml-2">匿名卷</span>
            </td><td class="td text-muted">{{ v.Driver }}</td><td class="td text-muted">{{ v.Scope }}</td>
            <td class="td text-right"><button class="btn btn-danger" @click="del(v)">删除</button></td>
          </tr>
          <tr v-if="!list.length"><td class="td text-faint" colspan="4">暂无存储卷</td></tr>
        </tbody>
      </table>
    </div>
  </div>
</template>
