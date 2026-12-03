// 串行请求队列：去重（同 key 复用）、有界（超限拒绝）、单并发
let running = false
const pending = []
const byKey = new Map()

export function enqueue(key, fn, opts) {
  const maxQueue = (opts && opts.maxQueue) || 16
  const dedupe = !(opts && opts.dedupe === false)
  if (dedupe && byKey.has(key)) return byKey.get(key)
  let task
  task = new Promise((resolve, reject) => {
    if (pending.length >= maxQueue) { reject(new Error('请求排队过多，请稍后重试')); return }
    const item = { key, fn, resolve, reject }
    if (opts && opts.priority) pending.unshift(item); else pending.push(item)
    pump()
  })
  if (dedupe) {
    byKey.set(key, task)
    task.then(() => { if (byKey.get(key) === task) byKey.delete(key) }, () => { if (byKey.get(key) === task) byKey.delete(key) })
  }
  return task
}

async function pump() {
  if (running) return
  running = true
  while (pending.length) {
    const t = pending.shift()
    try { t.resolve(await t.fn()) } catch (e) { t.reject(e) }
  }
  running = false
}

export function queueSize() { return pending.length }

// 丢弃尚未开始的任务（切页时清掉不再需要的轮询，避免挤占慢 CGI）
export function dropPending(predicate) {
  for (let i = pending.length - 1; i >= 0; i--) {
    if (predicate(pending[i].key)) {
      pending[i].reject(new Error('dropped'))
      pending.splice(i, 1)
    }
  }
}
