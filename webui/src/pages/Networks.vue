<script setup>
import { ref, onMounted } from 'vue'
import { api } from '../api'
const list = ref([])
const error = ref('')
async function load() {
  try {
    const d = await api.networks()
    list.value = Array.isArray(d) ? d : (Array.isArray(d && d.Data) ? d.Data : [])
    error.value = ''
  } catch (e) { error.value = e.message }
}
onMounted(load)
</script>
<template>
  <div class="space-y-3">
    <div class="flex items-center gap-3"><button class="btn" @click="load">刷新</button><span v-if="error" class="text-[12px] text-danger">{{ error }}</span></div>
    <div class="card overflow-hidden">
      <table class="w-full">
        <thead><tr><th class="th">名称</th><th class="th">驱动</th><th class="th">范围</th><th class="th">ID</th></tr></thead>
        <tbody>
          <tr v-for="n in list" :key="n.Id" class="hover:bg-raised/60">
            <td class="td">{{ n.Name }}</td><td class="td text-muted">{{ n.Driver }}</td><td class="td text-muted">{{ n.Scope }}</td>
            <td class="td text-muted font-mono text-[12px]">{{ (n.Id || '').slice(0, 12) }}</td>
          </tr>
          <tr v-if="!list.length"><td class="td text-faint" colspan="4">暂无网络</td></tr>
        </tbody>
      </table>
    </div>
  </div>
</template>
