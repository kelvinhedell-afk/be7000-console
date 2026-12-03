(function () {
  "use strict";
  if (window.__xqMonitorInit) { return; }
  window.__xqMonitorInit = true;

  var PORTS = [["eth0", "网口 1"], ["eth1", "网口 2"], ["eth2", "网口 3"], ["eth3", "网口 4 (WAN)"]];
  var API = "http://" + location.hostname + ":9002/cgi-bin/metrics";
  var REFRESH = 1000;
  var CTR_REFRESH = 1000;
  var card = null, refs = {}, prev = null, prevAt = 0;
  var ctrRows = {};

  function mk(tag, css, text) {
    var e = document.createElement(tag);
    if (css) { e.style.cssText = css; }
    if (text) { e.textContent = text; }
    return e;
  }

  function fmt(bps) {
    if (bps >= 1e9) { return (bps / 1e9).toFixed(2) + " Gbps"; }
    if (bps >= 1e6) { return (bps / 1e6).toFixed(2) + " Mbps"; }
    if (bps >= 1e3) { return (bps / 1e3).toFixed(1) + " Kbps"; }
    return bps.toFixed(0) + " bps";
  }

  function fmtUptime(sec) {
    var d = Math.floor(sec / 86400), h = Math.floor((sec % 86400) / 3600), m = Math.floor((sec % 3600) / 60);
    if (d > 0) { return d + " 天 " + h + " 小时"; }
    if (h > 0) { return h + " 小时 " + m + " 分"; }
    return m + " 分";
  }

  function stateText(s) {
    var m = { running: "运行中", exited: "已停止", paused: "已暂停", created: "已创建", restarting: "重启中", dead: "异常", removing: "删除中" };
    return m[s] || s || "-";
  }

  function statBox(label) {
    var box = mk("div", "flex:1 1 120px;min-width:110px;background:#f5f7fa;border-radius:4px;padding:8px 12px");
    box.appendChild(mk("div", "color:#888;font-size:12px", label));
    var val = mk("div", "font-size:15px;font-weight:600;color:#333;margin-top:2px", "--");
    box.appendChild(val);
    return { box: box, val: val };
  }

  function build() {
    card = mk("div", "margin:0 0 20px 0;background:#fff;border-radius:4px;box-shadow:0 1px 2px rgba(0,0,0,.08);padding:14px 18px;font-size:13px;color:#333");
    card.id = "xq-monitor-card";
    card.appendChild(mk("div", "font-size:15px;font-weight:600;margin-bottom:12px", "系统实时监控"));

    var top = mk("div", "display:flex;flex-wrap:wrap;gap:10px;margin-bottom:12px");
    var cpuBox = mk("div", "flex:1 1 200px;min-width:180px;background:#f5f7fa;border-radius:4px;padding:8px 12px");
    cpuBox.appendChild(mk("div", "color:#888;font-size:12px", "CPU 使用率"));
    refs.cpu = mk("div", "font-size:22px;font-weight:600;color:#1890ff", "--");
    cpuBox.appendChild(refs.cpu);

    var memBox = mk("div", "flex:1 1 200px;min-width:180px;background:#f5f7fa;border-radius:4px;padding:8px 12px");
    memBox.appendChild(mk("div", "color:#888;font-size:12px", "内存使用率"));
    refs.mem = mk("div", "font-size:22px;font-weight:600;color:#52c41a", "--");
    memBox.appendChild(refs.mem);
    refs.memSub = mk("div", "color:#999;font-size:11px", "");
    memBox.appendChild(refs.memSub);

    top.appendChild(cpuBox);
    top.appendChild(memBox);
    card.appendChild(top);

    var grid = mk("div", "display:flex;flex-wrap:wrap;gap:10px;margin-bottom:12px");
    for (var i = 0; i < PORTS.length; i++) {
      var key = PORTS[i][0];
      var box = mk("div", "flex:1 1 150px;min-width:140px;background:#f5f7fa;border-radius:4px;padding:8px 12px");
      box.appendChild(mk("div", "color:#888;font-size:12px", PORTS[i][1]));
      refs[key + "_rx"] = mk("div", "font-size:14px;color:#52c41a;margin-top:2px", "↓ --");
      refs[key + "_tx"] = mk("div", "font-size:14px;color:#fa8c16", "↑ --");
      box.appendChild(refs[key + "_rx"]);
      box.appendChild(refs[key + "_tx"]);
      grid.appendChild(box);
    }
    card.appendChild(grid);

    var cores = mk("div", "display:flex;flex-wrap:wrap;gap:10px;margin-bottom:12px");
    refs.cores = [];
    for (var c = 0; c < 4; c++) {
      var cbox = mk("div", "flex:1 1 110px;min-width:100px;background:#f5f7fa;border-radius:4px;padding:8px 12px");
      cbox.appendChild(mk("div", "color:#888;font-size:12px", "CPU " + c));
      var bar = mk("div", "height:6px;background:#e8e8e8;border-radius:3px;margin:6px 0 4px 0;overflow:hidden");
      var fill = mk("div", "height:6px;width:0%;background:#1890ff;transition:width .1s linear");
      bar.appendChild(fill);
      cbox.appendChild(bar);
      var txt = mk("div", "font-size:12px;color:#333", "--");
      cbox.appendChild(txt);
      refs.cores.push({ fill: fill, txt: txt });
      cores.appendChild(cbox);
    }
    card.appendChild(cores);

    var stats = mk("div", "display:flex;flex-wrap:wrap;gap:10px;margin-bottom:4px");
    refs.load = statBox("系统负载 (1/5/15)");
    refs.uptime = statBox("运行时间");
    refs.swap = statBox("Swap");
    refs.temp = statBox("温度");
    refs.disk = statBox("磁盘读写");
    stats.appendChild(refs.load.box);
    stats.appendChild(refs.uptime.box);
    stats.appendChild(refs.swap.box);
    stats.appendChild(refs.temp.box);
    stats.appendChild(refs.disk.box);
    card.appendChild(stats);

    card.appendChild(mk("div", "font-weight:600;margin:14px 0 8px 0", "温度传感器"));
    refs.tempsBox = mk("div", "display:flex;flex-wrap:wrap;gap:8px");
    card.appendChild(refs.tempsBox);

    card.appendChild(mk("div", "height:1px;background:#f0f0f0;margin:14px 0 12px 0", ""));
    card.appendChild(mk("div", "font-weight:600;margin-bottom:8px", "容器资源占用"));

    var table = mk("table", "width:100%;border-collapse:collapse;font-size:12px");
    var thead = mk("thead");
    var htr = mk("tr");
    ["容器", "状态", "CPU", "内存"].forEach(function (t) {
      htr.appendChild(mk("th", "text-align:left;padding:6px 8px;color:#999;font-weight:normal;border-bottom:1px solid #f0f0f0", t));
    });
    thead.appendChild(htr);
    table.appendChild(thead);
    refs.tbody = mk("tbody");
    table.appendChild(refs.tbody);
    card.appendChild(table);

    card.appendChild(mk("div", "margin-top:10px;color:#c0c0c0;font-size:11px", "主机 /proc + cgroup，刷新间隔 " + REFRESH + "ms"));
  }

  function ensureRow(c) {
    var id = c.Id.substring(0, 12);
    if (ctrRows[id]) { return ctrRows[id]; }
    var tr = mk("tr");
    var name = (c.Names && c.Names[0]) ? c.Names[0].replace(/^\//, "") : id;
    var tdName = mk("td", "padding:6px 8px;border-bottom:1px solid #fafafa", name);
    var tdState = mk("td", "padding:6px 8px;border-bottom:1px solid #fafafa");
    var tdCpu = mk("td", "padding:6px 8px;border-bottom:1px solid #fafafa", "-");
    var tdMem = mk("td", "padding:6px 8px;border-bottom:1px solid #fafafa", "-");
    var badge = mk("span", "padding:1px 8px;border-radius:10px;background:#f6ffed;color:#52c41a;font-size:11px", stateText(c.State));
    tdState.appendChild(badge);
    tr.appendChild(tdName); tr.appendChild(tdState); tr.appendChild(tdCpu); tr.appendChild(tdMem);
    refs.tbody.appendChild(tr);
    ctrRows[id] = { tr: tr, badge: badge, cpu: tdCpu, mem: tdMem };
    return ctrRows[id];
  }

  function loadContainers() {
    if (document.hidden) { setTimeout(loadContainers, CTR_REFRESH); return; }
    var token = "";
    try { token = localStorage.getItem("token") || ""; } catch (e) { }
    if (!token) { setTimeout(loadContainers, CTR_REFRESH); return; }
    fetch("/api/container", { headers: { Authorization: token }, cache: "no-store" })
      .then(function (r) { return r.json(); })
      .then(function (list) {
        if (!Array.isArray(list)) { return; }
        var seen = {};
        list.forEach(function (c) {
          var id = c.Id.substring(0, 12);
          seen[id] = 1;
          var row = ensureRow(c);
          row.badge.textContent = stateText(c.State);
          var running = c.State === "running";
          row.badge.style.background = running ? "#f6ffed" : "#fff1f0";
          row.badge.style.color = running ? "#52c41a" : "#f5222d";
        });
        Object.keys(ctrRows).forEach(function (id) {
          if (!seen[id]) { refs.tbody.removeChild(ctrRows[id].tr); delete ctrRows[id]; }
        });
      })
      .catch(function () { })
      .then(function () { setTimeout(loadContainers, CTR_REFRESH); });
  }

  function renderTemps(temps) {
    if (!refs.tempsBox || !temps) { return; }
    if (!refs.temps || refs.temps.length !== temps.length) {
      refs.tempsBox.innerHTML = "";
      refs.temps = [];
      for (var i = 0; i < temps.length; i++) {
        var chip = mk("div", "flex:0 0 auto;background:#f5f7fa;border-radius:4px;padding:6px 10px;font-size:12px;color:#333;min-width:92px;text-align:center");
        var name = mk("div", "color:#999;font-size:11px", "TSENS " + (temps[i].zone + 3));
        var val = mk("div", "font-size:15px;font-weight:600", "--");
        chip.appendChild(name); chip.appendChild(val);
        refs.tempsBox.appendChild(chip);
        refs.temps.push({ val: val });
      }
    }
    for (var j = 0; j < temps.length; j++) {
      var t = temps[j].t;
      refs.temps[j].val.textContent = t + " \u00b0C";
      refs.temps[j].val.style.color = t > 75 ? "#f5222d" : (t > 60 ? "#fa8c16" : "#333");
    }
  }

  function apply(d) {
    var now = Date.now();
    if (prev && prevAt) {
      var dt = (now - prevAt) / 1000;
      if (dt > 0.02) {
        var dTotal = d.cpu.total - prev.cpu.total;
        var dIdle = d.cpu.idle - prev.cpu.idle;
        var cpuPct = dTotal > 0 ? (1 - dIdle / dTotal) * 100 : 0;
        if (cpuPct < 0) { cpuPct = 0; }
        if (cpuPct > 100) { cpuPct = 100; }
        refs.cpu.textContent = cpuPct.toFixed(1) + "%";

        var memTotal = d.mem.total, memAvail = d.mem.available;
        var memPct = memTotal > 0 ? (1 - memAvail / memTotal) * 100 : 0;
        refs.mem.textContent = memPct.toFixed(1) + "%";
        refs.memSub.textContent = ((memTotal - memAvail) / 1024).toFixed(0) + " MB / " + (memTotal / 1024).toFixed(0) + " MB";

        for (var i = 0; i < PORTS.length; i++) {
          var k = PORTS[i][0];
          var cur = d[k], old = prev[k];
          if (!cur || !old) { continue; }
          var rx = Math.max(0, (cur.rx - old.rx) / dt) * 8;
          var tx = Math.max(0, (cur.tx - old.tx) / dt) * 8;
          refs[k + "_rx"].textContent = "↓ " + fmt(rx);
          refs[k + "_tx"].textContent = "↑ " + fmt(tx);
        }

        if (d.cores && prev.cores) {
          for (var ci = 0; ci < refs.cores.length && ci < d.cores.length; ci++) {
            var ct = d.cores[ci].total - prev.cores[ci].total;
            var cid = d.cores[ci].idle - prev.cores[ci].idle;
            var p = ct > 0 ? (1 - cid / ct) * 100 : 0;
            if (p < 0) { p = 0; }
            if (p > 100) { p = 100; }
            refs.cores[ci].fill.style.width = p.toFixed(1) + "%";
            refs.cores[ci].fill.style.background = p > 80 ? "#f5222d" : (p > 40 ? "#fa8c16" : "#1890ff");
            refs.cores[ci].txt.textContent = p.toFixed(1) + "%";
          }
        }

        if (d.disk && prev.disk) {
          var rd = Math.max(0, (d.disk.r - prev.disk.r) * 512) / dt;
          var wr = Math.max(0, (d.disk.w - prev.disk.w) * 512) / dt;
          refs.disk.val.textContent = "读 " + (rd / 1048576).toFixed(2) + " / 写 " + (wr / 1048576).toFixed(2) + " MB/s";
        }

        if (d.ctr && prev.ctr) {
          Object.keys(ctrRows).forEach(function (id) {
            var row = ctrRows[id];
            var c = d.ctr[id], p = prev.ctr[id];
            if (!c) { row.cpu.textContent = "-"; row.mem.textContent = "-"; return; }
            row.mem.textContent = (c.mem / 1048576).toFixed(1) + " MB";
            if (!p) { row.cpu.textContent = "-"; return; }
            var cp = ((c.cpu - p.cpu) / 1e9) / dt * 100;
            if (cp < 0) { cp = 0; }
            row.cpu.textContent = cp.toFixed(1) + "%";
            row.cpu.style.color = cp > 50 ? "#f5222d" : (cp > 10 ? "#fa8c16" : "#333");
          });
        }
      }
    }

    if (d.load) { refs.load.val.textContent = d.load.l1 + " / " + d.load.l5 + " / " + d.load.l15; }
    if (typeof d.uptime === "number") { refs.uptime.val.textContent = fmtUptime(d.uptime); }
    if (d.mem && d.mem.swap_total > 0) {
      var used = d.mem.swap_total - d.mem.swap_free;
      refs.swap.val.textContent = ((used / d.mem.swap_total) * 100).toFixed(1) + "% (" + (used / 1024).toFixed(0) + " MB)";
    } else { refs.swap.val.textContent = "未启用"; }
    if (typeof d.temp === "number" && d.temp > 0) {
      refs.temp.val.textContent = d.temp + " \u00b0C";
      refs.temp.val.style.color = d.temp > 75 ? "#f5222d" : (d.temp > 60 ? "#fa8c16" : "#333");
    }

    if (d.temps) { renderTemps(d.temps.slice().sort(function (a, b) { return a.zone - b.zone; })); }

    prev = d;
    prevAt = now;
  }

  function tick() {
    if (window.__xqDashActive) { setTimeout(tick, 3000); return; }
    fetch(API + "?t=" + Date.now(), { cache: "no-store" })
      .then(function (r) { return r.json(); })
      .then(function (d) { apply(d); })
      .catch(function () { })
      .then(function () { setTimeout(tick, REFRESH); });
  }

  function place() {
    var home = document.querySelector(".home");
    if (home) {
      if (!card) { build(); }
      if (card.parentNode !== home) {
        var block = null;
        var titles = home.querySelectorAll(".ant-descriptions-title");
        for (var i = 0; i < titles.length; i++) {
          if (titles[i].textContent.indexOf("系统信息") >= 0) { block = titles[i].closest(".ant-descriptions"); break; }
        }
        if (block && block.parentNode) { block.parentNode.insertBefore(card, block.nextSibling); }
        else { home.appendChild(card); }
      }
    }
    setTimeout(place, 500);
  }

  function boot() {
    place();
    tick();
    loadContainers();
  }

  if (document.readyState === "complete" || document.readyState === "interactive") { setTimeout(boot, 300); }
  else { document.addEventListener("DOMContentLoaded", function () { setTimeout(boot, 300); }); }
})();
