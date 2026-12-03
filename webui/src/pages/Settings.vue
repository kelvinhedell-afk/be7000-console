<script setup>
import { ref, onMounted } from 'vue'
import { api } from '../api'
const info = ref(null)
const error = ref('')
onMounted(async () => { try { info.value = await api.systemInfo() } catch (e) { error.value = e.message } })
</script>
<template>
  <div class="space-y-4 max-w-[720px]">
    <div class="card p-5">
      <div class="label mb-3">系统信息</div>
      <div v-if="error" class="text-[12px] text-danger">{{ error }}</div>
      <div v-else-if="info" class="grid grid-cols-[160px_1fr] gap-y-2.5 text-[13px]">
        <div class="text-muted">主机名</div><div class="value">{{ info.HostName }}</div>
        <div class="text-muted">操作系统</div><div class="value">{{ info.OS }} ({{ info.Arch }})</div>
        <div class="text-muted">CPU 核心</div><div class="value">{{ info.Core }}</div>
        <div class="text-muted">Docker 版本</div><div class="value">{{ info.ServerVersion || '—' }}</div>
        <div class="text-muted">内核版本</div><div class="value">{{ info.KernelVersion || '—' }}</div>
      </div>
      <div v-else class="text-[13px] text-faint">加载中…</div>
    </div>
    <div class="card p-5">
      <div class="label mb-2">关于</div>
      <p class="text-[12px] text-faint mb-2">构建版本：20261201a</p>
      <p class="text-[13px] text-muted leading-relaxed">BE7000 Console 是 SimpleDocker 的现代前端重实现，后端 API 未改动。监控、行为管理、ShellClash 等模块仍在旧界面中提供。</p>
    </div>
  </div>
</template>
