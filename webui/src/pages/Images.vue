<script setup>
import { ref, onMounted } from 'vue'
import { api } from '../api'

const list = ref([])
const error = ref('')
const busy = ref('')

function tags(img) {
  if (Array.isArray(img.RepoTags) && img.RepoTags.length) return img.RepoTags
  if (Array.isArray(img.RepoDigests) && img.RepoDigests.length) return img.RepoDigests.map(d => d.split('@')[0] + ':?')
  return ['<none>']
}
function size(n) {
  n = Number(n) || 0
  const mb = n / 1048576
  return mb > 1024 ? (mb / 1024).toFixed(1) + ' GB' : mb.toFixed(1) + ' MB'
}

async function load() {
  error.value = ''
  try {
    const d = await api.images()
    list.value = Array.isArray(d) ? d : []
  } catch (e) { error.value = e.message }
}

async function del(img) {
  if (!window.confirm('删除镜像「' + tags(img).join(', ') + '」？不可恢复。')) return
  busy.value = img.Id
  error.value = ''
  try {
    await api.removeImage(img.Id)
    await load()
  } catch (e) {
    // 镜像被容器占用等情况，允许强制删除
    if (window.confirm('删除失败：' + e.message + '\n\n尝试强制删除？')) {
      try { await api.removeImage(img.Id, true); await load() } catch (e2) { error.value = '强制删除失败：' + e2.message }
    } else {
      error.value = '删除失败：' + e.message
    }
  } finally { busy.value = '' }
}
async function prune() {
  if (!window.confirm('清理所有悬空镜像？不可恢复。')) return
  busy.value = 'prune'
  try { await api.pruneImages(); await load() } catch (e) { error.value = '清理失败：' + e.message } finally { busy.value = '' }
}
onMounted(load)
</script>

<template>
  <div class="space-y-3">
    <div class="flex items-center gap-3">
      <button class="btn" @click="load">刷新</button>
      <button class="btn" :disabled="busy === 'prune'" @click="prune">清理悬空镜像</button>
      <span v-if="error" class="text-[12px] text-danger">{{ error }}</span>
    </div>
    <div class="card overflow-hidden">
      <table class="w-full">
        <thead><tr><th class="th">仓库</th><th class="th">ID</th><th class="th">大小</th><th class="th">创建</th><th class="th text-right">操作</th></tr></thead>
        <tbody>
          <tr v-for="img in list" :key="img.Id" class="hover:bg-raised/60">
            <td class="td">{{ tags(img).join(', ') }}</td>
            <td class="td text-muted font-mono text-[12px]">{{ (img.Id || '').replace('sha256:', '').slice(0, 12) }}</td>
            <td class="td text-muted">{{ size(img.Size) }}</td>
            <td class="td text-muted">{{ img.Created ? new Date(img.Created * 1000).toLocaleDateString() : '—' }}</td>
            <td class="td text-right"><button class="btn btn-danger" :disabled="busy === img.Id" @click="del(img)">删除</button></td>
          </tr>
          <tr v-if="!list.length"><td class="td text-faint" colspan="5">暂无镜像</td></tr>
        </tbody>
      </table>
    </div>
  </div>
</template>
