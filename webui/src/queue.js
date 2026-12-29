// 限并发请求队列：去重（同 key 复用）、有界（超限拒绝）、最多 MAX_CONCURRENCY 个同时在跑
//
// 历史：这里原本是单并发串行（uhttpd 默认 -n 3 时并发会排队超时）。现在 uhttpd 已用 -n 16 -N 256
// 启动，串行反而让概览首屏 10 来个 CGI 叠成 5~8 秒；并发 4 个既不会压垮 uhttpd，又能让首屏/切页
// 的数据同时回来。同 key 去重保留（防止同一请求被定时器和按钮重复发出）。
const MAX_CONCURRENCY = 4
let active = 0
const pending = []
const byKey = new Map()

export function enqueue(key, fn, opts) {
  const maxQueue = (opts && opts.maxQueue) || 24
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
    const clear = () => { if (byKey.get(key) === task) byKey.delete(key) }
    task.then(clear, clear)
  }
  return task
}

function pump() {
  while (active < MAX_CONCURRENCY && pending.length) {
    const t = pending.shift()
    active += 1
    Promise.resolve()
      .then(() => t.fn())
      .then(t.resolve, t.reject)
      .finally(() => {
        active -= 1
        pump()
      })
  }
}

export function queueSize() { return pending.length + active }

// 丢弃尚未开始的任务（切页时清掉不再需要的轮询，避免挤占慢 CGI）
export function dropPending(predicate) {
  for (let i = pending.length - 1; i >= 0; i--) {
    if (predicate(pending[i].key)) {
      pending[i].reject(new Error('dropped'))
      pending.splice(i, 1)
    }
  }
}
