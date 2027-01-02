<script setup>
import { ref, onMounted, onUnmounted } from 'vue'
import { routerHost, zashPageUrl } from '../runtime'

const host = routerHost()
const src = zashPageUrl() + '#/setup?hostname=' + host + '&port=9999&secret='
const loaded = ref(false)
const failed = ref(false)
const key = ref(0)
let timer = null

function onLoad() {
  loaded.value = true
  failed.value = false
  clearTimeout(timer)
}
function reload() {
  loaded.value = false
  failed.value = false
  key.value++
  arm()
}
function arm() {
  clearTimeout(timer)
  timer = setTimeout(() => { if (!loaded.value) failed.value = true }, 8000)
}
onMounted(arm)
onUnmounted(() => clearTimeout(timer))
</script>

<template>
  <div class="relative card overflow-hidden h-[calc(100dvh-104px)] md:h-[calc(100vh-140px)]">
    <iframe :key="key" :src="src" class="w-full h-full border-0 "
      @load="onLoad" @error="failed = true"></iframe>
    <div v-if="!loaded" class="absolute inset-0 flex flex-col items-center justify-center gap-2 bg-bg/90 text-[12px] text-muted">
      <div v-if="!failed">正在加载 ShellClash…</div>
      <template v-else>
        <div class="text-danger">ShellClash 面板无响应（:9002/zash）</div>
        <div class="text-faint">确认 Zashboard 已部署，且本机与路由器在同一网段</div>
        <button class="btn mt-1" @click="reload">重新加载</button>
      </template>
    </div>
    <button v-if="loaded" class="absolute right-2 top-2 btn h-7 px-2 text-[11px] opacity-60" @click="reload">刷新</button>
  </div>
</template>
