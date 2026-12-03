(function () {
  "use strict";
  if (window.__xqDash) { return; }
  window.__xqDash = true;

  var H = location.hostname;
  var API = "http://" + H + ":9002/cgi-bin/";
  var API_ICON = "http://" + H + ":9002/icons/";
  var S = { samples: [], prev: null, sys: null, clients: [], conn: {}, rows: [], flow: null };
  var refs = {};
  var timers = [];

  function el(tag, cls, text) {
    var e = document.createElement(tag);
    if (cls) { e.className = cls; }
    if (text !== undefined && text !== null) { e.textContent = text; }
    return e;
  }
  function token() { try { return localStorage.getItem("token") || ""; } catch (e) { return ""; } }
  function get(url, ms) {
    var ctl = new AbortController();
    var timer = setTimeout(function () { ctl.abort(); }, ms || 8000);
    return fetch(url, { headers: { "Authorization": token() }, cache: "no-store", signal: ctl.signal })
      .then(function (r) { clearTimeout(timer); return r.json(); })
      .catch(function (e) { clearTimeout(timer); throw e; });
  }
  function bytes(n) {
    n = Number(n) || 0;
    if (n >= 1073741824) { return (n / 1073741824).toFixed(2) + " GB"; }
    if (n >= 1048576) { return (n / 1048576).toFixed(1) + " MB"; }
    if (n >= 1024) { return (n / 1024).toFixed(1) + " KB"; }
    return n + " B";
  }
  function rate(n) {
    n = Number(n) || 0;
    if (n >= 1048576) { return (n / 1048576).toFixed(1) + " MB/s"; }
    if (n >= 1024) { return (n / 1024).toFixed(1) + " KB/s"; }
    return Math.round(n) + " B/s";
  }
  function uptime(sec) {
    sec = Number(sec) || 0;
    var d = Math.floor(sec / 86400), h = Math.floor(sec % 86400 / 3600), m = Math.floor(sec % 3600 / 60);
    return (d > 0 ? d + "d " : "") + h + "h " + m + "m";
  }

  var CSS = [
    ".xq-dash{--x:0;}",
    "body.xq-dash-on .home > *:not(#xq-dash){display:none !important;}",
    ".xq-dash{--d-bg:#0f1012;--d-card:#17181c;--d-card2:#1e2026;--d-line:#282a30;--d-text:#e7e8ea;--d-muted:#8b8d94;--d-accent:#F5A524;--d-blue:#4c9aff;--d-green:#3DD68C;--d-orange:#F5A524;--d-red:#F0584A;--d-cyan:#6EA8FE;display:grid;grid-template-columns:minmax(0,1fr) 340px;gap:14px;font-size:13px;color:var(--d-text);font-family:'Helvetica Neue',Helvetica,Arial,sans-serif;align-items:start;}",
    "html:not(.xq-dark) .xq-dash{--d-card:#fff;--d-card2:#f7f8fa;--d-line:#e6e7eb;--d-text:#1f2329;--d-muted:#8b8d94;--d-bg:#f2f3f5;}",
    ".xq-dash *{box-sizing:border-box;}",
    ".xq-main{display:flex;flex-direction:column;gap:14px;min-width:0;}",
    ".xq-side{display:flex;flex-direction:column;gap:14px;min-width:0;}",
    ".xq-panel{background:var(--d-card);border:1px solid var(--d-line);border-radius:8px;padding:14px 16px;}",
    ".xq-panel h3{font-size:13px;font-weight:600;margin:0 0 12px;display:flex;justify-content:space-between;align-items:center;color:var(--d-text);}",
    ".xq-stats{display:grid;grid-template-columns:repeat(5,minmax(0,1fr));gap:12px;}",
    ".xq-stat{background:var(--d-card);border:1px solid var(--d-line);border-radius:8px;padding:12px 14px;position:relative;}",
    ".xq-stat .l{color:var(--d-muted);font-size:12px;}",
    ".xq-stat .v{font-size:20px;font-weight:600;margin-top:6px;letter-spacing:.3px;}",
    ".xq-stat .u{position:absolute;right:12px;top:12px;color:var(--d-muted);font-size:15px;}",
    ".xq-chart{width:100%;height:260px;display:block;}",
    ".xq-legend{display:flex;gap:14px;color:var(--d-muted);font-size:12px;align-items:center;}",
    ".xq-legend i{display:inline-block;width:8px;height:8px;border-radius:50%;margin-right:5px;}",
    ".xq-foot{display:flex;justify-content:center;gap:26px;color:var(--d-muted);font-size:12px;margin-top:6px;}",
    ".xq-chart-row{display:flex;gap:16px;align-items:stretch;}",
    ".xq-live{flex:0 0 118px;display:flex;flex-direction:column;justify-content:center;gap:16px;}",
    ".xq-live .k{font-size:11px;color:var(--d-muted);}",
    ".xq-live .v{font-size:17px;font-weight:600;margin-top:2px;letter-spacing:.3px;}",
    ".xq-chart-wrap{flex:1 1 auto;min-width:0;}",
    ".xq-mem-row2{display:flex;gap:12px;align-items:center;margin-top:4px;}",
    ".xq-run-body{display:flex;align-items:center;gap:22px;height:132px;}",
    ".xq-run-flat{display:flex;align-items:center;gap:18px;}",
    ".xq-mem-side{flex:1 1 auto;min-width:0;display:flex;flex-direction:column;justify-content:center;}",
    ".xq-mem-row{border-top:none;padding-top:0;justify-content:flex-start;}",
    ".xq-mem-live{flex:0 0 62px;text-align:left;}",
    ".xq-mem-live b{display:block;font-size:14px;color:var(--d-text);white-space:nowrap;}",
    ".xq-mem-live span{font-size:10px;color:var(--d-muted);}",
    ".xq-mem-chart{flex:1 1 auto;width:auto;}",
    ".xq-chips{display:flex;flex-wrap:wrap;gap:18px;padding-top:4px;}",
    ".xq-chip{display:flex;align-items:center;gap:8px;font-size:12px;color:var(--d-text);}",
    ".xq-dot{width:30px;height:30px;border-radius:9px;display:flex;align-items:center;justify-content:center;color:#fff;font-size:12px;font-weight:600;}",
    ".xq-ico{width:30px;height:30px;border-radius:9px;object-fit:contain;background:#0e141c;flex:0 0 auto;}",
    ".xq-grid2{display:grid;grid-template-columns:minmax(0,1fr) minmax(0,1.15fr);gap:14px;}",
    ".xq-donut{width:150px;height:150px;border-radius:50%;margin:0 auto;position:relative;}",
    ".xq-donut::after{content:'';position:absolute;left:38px;top:38px;width:74px;height:74px;border-radius:50%;background:var(--d-card);}",
    ".xq-donut .ctr{position:absolute;left:0;right:0;top:50%;transform:translateY(-50%);text-align:center;z-index:2;font-size:12px;color:var(--d-muted);}",
    ".xq-dl{display:flex;flex-wrap:wrap;gap:8px 14px;margin-top:12px;font-size:12px;color:var(--d-muted);}",
    ".xq-dl span i{display:inline-block;width:8px;height:8px;border-radius:2px;margin-right:5px;}",
    ".xq-bars{display:flex;flex-direction:column;gap:9px;}",
    ".xq-bar{display:grid;grid-template-columns:18px 92px minmax(0,1fr) 74px;gap:8px;align-items:center;font-size:12px;}",
    ".xq-bar .n{color:var(--d-muted);}",
    ".xq-bar .nm{overflow:hidden;text-overflow:ellipsis;white-space:nowrap;}",
    ".xq-bar .track{height:16px;background:var(--d-card2);border-radius:4px;overflow:hidden;display:flex;}",
    ".xq-bar .up{background:var(--d-accent);height:100%;}",
    ".xq-bar .dn{background:var(--d-blue);height:100%;}",
    ".xq-bar .val{text-align:right;color:var(--d-muted);}",
    "table.xq-tbl{width:100%;border-collapse:collapse;font-size:12px;}",
    "table.xq-tbl th{text-align:left;color:var(--d-muted);font-weight:400;padding:7px 8px;border-bottom:1px solid var(--d-line);white-space:nowrap;}",
    "table.xq-tbl td{padding:7px 8px;border-bottom:1px solid var(--d-line);white-space:nowrap;overflow:hidden;text-overflow:ellipsis;max-width:180px;}",
    "table.xq-tbl tr:last-child td{border-bottom:none;}",
    ".xq-side .row{display:flex;justify-content:space-between;align-items:center;font-size:12px;padding:5px 0;color:var(--d-muted);gap:10px;}",
    ".xq-side .row span{flex:0 0 auto;white-space:nowrap;}",
    ".xq-side .row b{flex:1 1 auto;min-width:0;text-align:right;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;}",
    ".xq-side .row b{color:var(--d-text);font-weight:500;text-align:right;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;}",
    ".xq-ring{display:block;padding:4px 0;}",
    ".xq-ring .item{text-align:center;font-size:11px;color:var(--d-muted);}",
    ".xq-ring .item b{display:block;margin-top:4px;color:var(--d-text);font-size:12px;}",
    ".xq-core-grid{display:flex;gap:6px;margin-bottom:0; flex:0 0 auto;}",
    ".xq-core{flex:1;text-align:center;font-size:10px;color:var(--d-muted);}",
    ".xq-ring-wrap{position:relative;display:inline-block;line-height:0;}",
    ".xq-ring-wrap b{position:absolute;left:0;right:0;top:50%;transform:translateY(-50%);text-align:center;font-size:11px;color:var(--d-text);line-height:1.2;}",
    ".xq-core svg{display:block;margin:0 auto;}",
    ".xq-core>span{display:block;margin-top:3px;}",
    ".xq-mem-row{display:flex;justify-content:center;padding-top:6px;border-top:1px solid var(--d-line);}",
    ".xq-mem-ring{text-align:center;font-size:11px;color:var(--d-muted);}",
    ".xq-mem-ring svg{display:block;margin:0 auto;}",
    ".xq-mem-ring .xq-ring-wrap b{font-size:15px;}",
    ".xq-mem-cap{font-size:10px;color:var(--d-muted);margin:8px 0 2px;display:flex;justify-content:space-between;}",
    ".xq-mem-chart{width:100%;height:86px;display:block;}",
    ".xq-ports{display:grid;grid-template-columns:repeat(4,1fr);gap:8px;text-align:center;font-size:11px;color:var(--d-muted);}",
    ".xq-port{background:var(--d-card2);border-radius:6px;padding:8px 4px;}",
    ".xq-port .ic{font-size:14px;color:var(--d-muted);}",
    ".xq-port .sp{margin-top:3px;}",
    ".xq-port.up .ic{color:var(--d-green);}",
    ".xq-port-row{display:grid;grid-template-columns:40px 56px 1fr 1fr;gap:6px;align-items:center;font-size:11px;padding:6px 0;border-bottom:1px solid var(--d-line);}",
    ".xq-port-row:last-child{border-bottom:none;}",
    ".xq-port-row .nm{color:var(--d-text);}",
    ".xq-port-row .sp{color:var(--d-muted);}",
    ".xq-port-row .dn{color:#6EA8FE;text-align:right;}",
    ".xq-port-row .up{color:#F5A524;text-align:right;}",
    ".xq-meter{margin-top:4px;}",
    ".xq-meter .lab{display:flex;justify-content:space-between;font-size:12px;color:var(--d-muted);margin-bottom:5px;}",
    ".xq-meter .bg{height:6px;background:var(--d-card2);border-radius:3px;overflow:hidden;}",
    ".xq-meter .fg{height:6px;border-radius:3px;background:linear-gradient(90deg,#F5A524,#F0584A);}",
    ".xq-url{font-size:12px;color:var(--d-muted);display:flex;justify-content:space-between;gap:8px;padding:4px 0;}",
    ".xq-url span:first-child{color:var(--d-text);overflow:hidden;text-overflow:ellipsis;white-space:nowrap;}",
    "@media (max-width:1200px){.xq-dash{grid-template-columns:1fr;}.xq-stats{grid-template-columns:repeat(2,1fr);}.xq-grid2{grid-template-columns:1fr;}}"
  ].join("\n");

  function injectCss() {
    if (document.getElementById("xq-dash-css")) { return; }
    var s = document.createElement("style");
    s.id = "xq-dash-css";
    s.textContent = CSS;
    document.head.appendChild(s);
  }

  function build() {
    injectCss();
    var dash = el("div", "xq-dash");
    dash.id = "xq-dash";

    var main = el("div", "xq-main");
    // stats
    var stats = el("div", "xq-stats");
    function stat(label, color) {
      var c = el("div", "xq-stat");
      c.appendChild(el("div", "l", label));
      var v = el("div", "v");
      v.style.color = color;
      c.appendChild(v);
      c.appendChild(el("div", "u", "●"));
      stats.appendChild(c);
      return v;
    }
    refs.online = stat("联网状态", "var(--d-green)");
    refs.apps = stat("在线 APP", "var(--d-text)");
    refs.users = stat("在线用户", "var(--d-text)");
    refs.conns = stat("连接数", "var(--d-text)");
    refs.traffic = stat("今日流量", "var(--d-text)");
    main.appendChild(stats);

    // chart
    var chartPanel = el("div", "xq-panel");
    var ch = el("h3");
    ch.appendChild(el("span", "", "实时流量 (eth3)"));
    var lg = el("div", "xq-legend");
    lg.innerHTML = '<span><i style="background:#6EA8FE"></i>上行</span><span><i style="background:#F5A524"></i>下行</span>';
    ch.appendChild(lg);
    chartPanel.appendChild(ch);
    refs.svg = document.createElementNS("http://www.w3.org/2000/svg", "svg");
    refs.svg.setAttribute("class", "xq-chart");
    refs.svg.setAttribute("viewBox", "0 0 800 260");
    refs.svg.setAttribute("preserveAspectRatio", "none");
    var row = el("div", "xq-chart-row");
    var live = el("div", "xq-live");
    var l1 = el("div");
    l1.appendChild(el("div", "k", "实时上行"));
    refs.vUp = el("div", "v", "0 B/s");
    refs.vUp.style.color = "var(--d-info)";
    l1.appendChild(refs.vUp);
    var l2 = el("div");
    l2.appendChild(el("div", "k", "实时下行"));
    refs.vDn = el("div", "v", "0 B/s");
    refs.vDn.style.color = "var(--d-accent)";
    l2.appendChild(refs.vDn);
    live.appendChild(l1);
    live.appendChild(l2);
    var wrap = el("div", "xq-chart-wrap");
    wrap.appendChild(refs.svg);
    row.appendChild(live);
    row.appendChild(wrap);
    chartPanel.appendChild(row);
    main.appendChild(chartPanel);

    var runPanel = el("div", "xq-panel");
    runPanel.appendChild(el("h3", "", "运行状态"));
    var runBody = el("div", "xq-run-body");
    refs.rings = el("div", "xq-ring");
    runBody.appendChild(refs.rings);
    refs.memSide = el("div", "xq-mem-side");
    var cap = el("div", "xq-mem-cap");
    cap.appendChild(el("span", "", "内存趋势（60 秒）"));
    refs.memNow = el("span", "", "");
    cap.appendChild(refs.memNow);
    refs.memSide.appendChild(cap);
    var mrow = el("div", "xq-mem-row2");
    var mlive = el("div", "xq-mem-live");
    refs.memBig = el("b", "", "0 MB");
    mlive.appendChild(refs.memBig);
    mlive.appendChild(el("span", "", "当前占用"));
    mrow.appendChild(mlive);
    refs.memChart = document.createElementNS("http://www.w3.org/2000/svg", "svg");
    refs.memChart.setAttribute("class", "xq-mem-chart");
    refs.memChart.setAttribute("viewBox", "0 0 300 86");
    refs.memChart.setAttribute("preserveAspectRatio", "none");
    mrow.appendChild(refs.memChart);
    refs.memSide.appendChild(mrow);
    runBody.appendChild(refs.memSide);
    runPanel.appendChild(runBody);
    main.appendChild(runPanel);

    // visiting apps
    var vis = el("div", "xq-panel");
    vis.appendChild(el("h3", "", "正在访问"));
    refs.visiting = el("div", "xq-chips");
    vis.appendChild(refs.visiting);
    main.appendChild(vis);

    // donut + top users
    var g2 = el("div", "xq-grid2");
    var dp = el("div", "xq-panel");
    dp.appendChild(el("h3", "", "应用分类占比"));
    refs.donut = el("div", "xq-donut");
    refs.donutCtr = el("div", "ctr");
    refs.donut.appendChild(refs.donutCtr);
    dp.appendChild(refs.donut);
    refs.donutLegend = el("div", "xq-dl");
    dp.appendChild(refs.donutLegend);
    g2.appendChild(dp);

    var tp = el("div", "xq-panel");
    tp.appendChild(el("h3", "", "用户流量 Top8"));
    refs.topBars = el("div", "xq-bars");
    tp.appendChild(refs.topBars);
    g2.appendChild(tp);
    main.appendChild(g2);

    // active terminals
    var at = el("div", "xq-panel");
    at.appendChild(el("h3", "", "活跃终端 Top8"));
    var tbl = el("table", "xq-tbl");
    var thead = el("thead");
    var htr = el("tr");
    ["名称", "IP", "上行速率", "下行速率", "上传流量", "下载流量", "当前 APP", "当前 URL"].forEach(function (t) {
      htr.appendChild(el("th", "", t));
    });
    thead.appendChild(htr);
    tbl.appendChild(thead);
    refs.tbody = el("tbody");
    tbl.appendChild(refs.tbody);
    at.appendChild(tbl);
    main.appendChild(at);

    // side
    var side = el("div", "xq-side");
    function sidePanel(title) {
      var p = el("div", "xq-panel");
      p.appendChild(el("h3", "", title));
      side.appendChild(p);
      return p;
    }
    var si = sidePanel("系统信息");
    refs.sysBox = el("div");
    si.appendChild(refs.sysBox);


    var nw = sidePanel("网络");
    refs.netBox = el("div");
    nw.appendChild(refs.netBox);

    var ps = sidePanel("网口状态");
    refs.ports = el("div", "");
    refs.portRows = {};
    [["eth0", "lan1"], ["eth1", "lan2"], ["eth2", "lan3"], ["eth3", "wan"]].forEach(function (p) {
      var row = el("div", "xq-port-row");
      row.appendChild(el("span", "nm", p[1]));
      var sp = el("span", "sp", "-");
      var dn = el("span", "dn", "↓ 0 B/s");
      var up = el("span", "up", "↑ 0 B/s");
      row.appendChild(sp);
      row.appendChild(dn);
      row.appendChild(up);
      refs.ports.appendChild(row);
      refs.portRows[p[0]] = { sp: sp, dn: dn, up: up };
    });
    ps.appendChild(refs.ports);

    var mt = sidePanel("温度 / 磁盘");
    refs.temp = el("div", "xq-meter");
    refs.temp.innerHTML = '<div class="lab"><span>温度</span><span class="tv">--</span></div><div class="bg"><div class="fg" style="width:0%"></div></div>';
    refs.disk = el("div", "xq-meter");
    refs.disk.style.marginTop = "12px";
    refs.disk.innerHTML = '<div class="lab"><span>磁盘空间</span><span class="dv">--</span></div><div class="bg"><div class="fg" style="width:0%;background:linear-gradient(90deg,#4c9aff,#6EA8FE)"></div></div>';
    mt.appendChild(refs.temp);
    mt.appendChild(refs.disk);

    var ur = sidePanel("活跃 URL");
    refs.urls = el("div");
    ur.appendChild(refs.urls);

    dash.appendChild(main);
    dash.appendChild(side);
    return dash;
  }

  function ensure() {
    var home = document.querySelector(".home");
    if (!home) { return; }
    injectCss();
    var d = document.getElementById("xq-dash");
    if (!d) {
      home.appendChild(build());
      document.body.classList.add("xq-dash-on");
      window.__xqDashActive = true;
      start();
    } else if (d.parentNode !== home) {
      home.appendChild(d);
    }
  }

  function start() {
    if (timers.length) { return; }
    timers.push(setInterval(tickMetrics, 1000));
    timers.push(setInterval(loadExtra, 10000));
    timers.push(setInterval(loadSys, 60000));
    tickMetrics();
    loadExtra();
    loadSys();
  }

  function tickMetrics() {
    get(API + "metrics?t=" + Date.now()).then(function (d) {
      var now = Date.now();
      var PORTS = ["eth0", "eth1", "eth2", "eth3"];
      var rates = {};
      if (S.prevPorts) {
        var dt = (now - S.prevPorts.t) / 1000;
        if (dt > 0 && dt < 30) {
          PORTS.forEach(function (p) {
            var cur = d[p] || { rx: 0, tx: 0 };
            var old = S.prevPorts[p] || cur;
            rates[p] = [Math.max(0, (cur.tx - old.tx) / dt), Math.max(0, (cur.rx - old.rx) / dt)];
          });
          S.samples.push(rates.eth3 || [0, 0]);
          if (S.samples.length > 60) { S.samples.shift(); }
        }
      }
      var snap = { t: now };
      PORTS.forEach(function (p) { var c = d[p] || { rx: 0, tx: 0 }; snap[p] = { rx: c.rx, tx: c.tx }; });
      S.prevPorts = snap;
      renderPortRates(rates);
      if (d.cpu && d.mem) {
        if (S.prevCpu) {
          var dT = d.cpu.total - S.prevCpu.total;
          var dI = d.cpu.idle - S.prevCpu.idle;
          S.cpuPct = dT > 0 ? (1 - dI / dT) * 100 : 0;
          if (S.cpuPct < 0) { S.cpuPct = 0; }
          if (S.cpuPct > 100) { S.cpuPct = 100; }
        }
        if (S.prevCores && d.cores && d.cores.length === S.prevCores.length) {
          S.corePct = d.cores.map(function (c, i) {
            var t = c.total - S.prevCores[i].total;
            var idl = c.idle - S.prevCores[i].idle;
            var p = t > 0 ? (1 - idl / t) * 100 : 0;
            return Math.max(0, Math.min(100, p));
          });
        }
        S.prevCpu = { total: d.cpu.total, idle: d.cpu.idle };
        S.prevCores = d.cores ? d.cores.map(function (c) { return { total: c.total, idle: c.idle }; }) : null;
        S.memUsed = (d.mem.total - d.mem.available) / 1024;
        S.memTotal = d.mem.total / 1024;
        S.temp = d.temp;
        var mp = S.memTotal > 0 ? (1 - d.mem.available / d.mem.total) * 100 : 0;
        if (!S.memSamples) { S.memSamples = []; }
        S.memSamples.push(mp);
        while (S.memSamples.length > 60) { S.memSamples.shift(); }
        renderMemChart();
      }
      renderChart();
      renderRings();
      renderTemp();
    }).catch(function () { });
  }

  function renderPortRates(rates) {
    if (!refs.portRows) { return; }
    ["eth0", "eth1", "eth2", "eth3"].forEach(function (p) {
      var r = refs.portRows[p];
      if (!r) { return; }
      var v = rates && rates[p];
      r.dn.textContent = "↓ " + (v ? rate(v[1]) : "0 B/s");
      r.up.textContent = "↑ " + (v ? rate(v[0]) : "0 B/s");
    });
  }

  function renderChart() {
    var svg = refs.svg;
    if (!svg) { return; }
    var W = 800, Hh = 260, pad = 6;
    var arr = S.samples.slice();
    while (arr.length < 60) { arr.unshift([0, 0]); }
    var max = 1;
    arr.forEach(function (s) { max = Math.max(max, s[0], s[1]); });
    var n = Math.max(arr.length, 2);
    function path(idx) {
      var pts = [];
      arr.forEach(function (s, i) {
        var x = pad + (W - pad * 2) * (i / (n - 1));
        var y = Hh - pad - (s[idx] / max) * (Hh - pad * 2 - 14);
        pts.push([x, y]);
      });
      if (!pts.length) { return ""; }
      var d = "M" + pts[0][0] + "," + pts[0][1];
      for (var i = 1; i < pts.length; i++) { d += " L" + pts[i][0] + "," + pts[i][1]; }
      return d;
    }
    var up = path(0), dn = path(1);
    var grid = "";
    for (var g = 0; g <= 4; g++) {
      var y = pad + (Hh - pad * 2 - 14) * (g / 4);
      grid += '<line x1="' + pad + '" y1="' + y + '" x2="' + (W - pad) + '" y2="' + y + '" stroke="rgba(140,141,148,.18)" stroke-width="1"/>';
    }
    svg.innerHTML =
      '<defs><linearGradient id="xqg1" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#6EA8FE" stop-opacity=".35"/><stop offset="1" stop-color="#6EA8FE" stop-opacity="0"/></linearGradient>' +
      '<linearGradient id="xqg2" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#F5A524" stop-opacity=".35"/><stop offset="1" stop-color="#F5A524" stop-opacity="0"/></linearGradient></defs>' +
      grid +
      (dn ? '<path d="' + dn + ' L' + (W - pad) + ',' + (Hh - pad) + ' L' + pad + ',' + (Hh - pad) + ' Z" fill="url(#xqg2)"/>' : "") +
      (up ? '<path d="' + up + ' L' + (W - pad) + ',' + (Hh - pad) + ' L' + pad + ',' + (Hh - pad) + ' Z" fill="url(#xqg1)"/>' : "") +
      (dn ? '<path d="' + dn + '" fill="none" stroke="#F5A524" stroke-width="2"/>' : "") +
      (up ? '<path d="' + up + '" fill="none" stroke="#6EA8FE" stroke-width="2"/>' : "");
    var last = S.samples[S.samples.length - 1] || [0, 0];
    if (refs.vUp) { refs.vUp.textContent = rate(last[0]); }
    if (refs.vDn) { refs.vDn.textContent = rate(last[1]); }
  }

  function renderRings() {
    if (!refs.rings) { return; }
    var memPct = Math.min(100, Math.round((S.memUsed / Math.max(1, S.memTotal)) * 100));
    var cores = S.corePct && S.corePct.length ? S.corePct : [0, 0, 0, 0];

    function coreRing(pct, idx) {
      var r = 20, c = 2 * Math.PI * r;
      var off = c * (1 - Math.min(100, pct) / 100);
      var color = pct >= 80 ? "#F0584A" : (pct >= 40 ? "#F5A524" : "#6EA8FE");
      return '<div class="xq-core">' +
        '<div class="xq-ring-wrap">' +
        '<svg width="54" height="54" viewBox="0 0 54 54">' +
        '<circle cx="27" cy="27" r="' + r + '" fill="none" stroke="rgba(140,141,148,.18)" stroke-width="5"/>' +
        '<circle cx="27" cy="27" r="' + r + '" fill="none" stroke="' + color + '" stroke-width="5" stroke-linecap="round" stroke-dasharray="' + c + '" stroke-dashoffset="' + off + '" transform="rotate(-90 27 27)"/>' +
        '</svg>' +
        '<b>' + Math.round(pct) + '%</b>' +
        '</div>' +
        '<span>CPU ' + idx + '</span>' +
        '</div>';
    }

    function memRing(pct) {
      var r = 30, c = 2 * Math.PI * r;
      var off = c * (1 - Math.min(100, pct) / 100);
      return '<div class="xq-mem-ring">' +
        '<div class="xq-ring-wrap">' +
        '<svg width="78" height="78" viewBox="0 0 78 78">' +
        '<circle cx="39" cy="39" r="' + r + '" fill="none" stroke="rgba(140,141,148,.18)" stroke-width="7"/>' +
        '<circle cx="39" cy="39" r="' + r + '" fill="none" stroke="#F5A524" stroke-width="7" stroke-linecap="round" stroke-dasharray="' + c + '" stroke-dashoffset="' + off + '" transform="rotate(-90 39 39)"/>' +
        '</svg>' +
        '<b>' + pct + '%</b>' +
        '</div>' +
        '<span>内存 ' + Math.round(S.memUsed || 0) + 'MB</span>' +
        '</div>';
    }

    var html = '<div class="xq-run-flat"><div class="xq-core-grid">';
    cores.forEach(function (p, i) { html += coreRing(p, i); });
    html += '</div><div class="xq-mem-row">' + memRing(memPct) + '</div></div>';
    refs.rings.innerHTML = html;
  }

  function renderMemChart() {
    if (!refs.memChart) { return; }
    var W = 300, H = 86, pad = 4;
    var arr = (S.memSamples || []).slice();
    if (!arr.length) { return; }
    while (arr.length < 60) { arr.unshift(arr[0]); }
    var mn = Math.min.apply(null, arr), mx = Math.max.apply(null, arr);
    if (mx - mn < 8) { var mid = (mx + mn) / 2; mn = Math.max(0, mid - 4); mx = Math.min(100, mid + 4); }
    var span = Math.max(1, mx - mn);
    var pts = arr.map(function (v, i) {
      var x = pad + (W - pad * 2) * (i / (arr.length - 1));
      var y = H - pad - ((v - mn) / span) * (H - pad * 2);
      return [x.toFixed(1), y.toFixed(1)];
    });
    var d = "M" + pts[0][0] + "," + pts[0][1];
    for (var i = 1; i < pts.length; i++) { d += " L" + pts[i][0] + "," + pts[i][1]; }
    var area = d + " L" + (W - pad) + "," + (H - pad) + " L" + pad + "," + (H - pad) + " Z";
    refs.memChart.innerHTML =
      '<defs><linearGradient id="xqMemG" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#F5A524" stop-opacity=".35"/><stop offset="1" stop-color="#F5A524" stop-opacity="0"/></linearGradient></defs>' +
      '<path d="' + area + '" fill="url(#xqMemG)"/>' +
      '<path d="' + d + '" fill="none" stroke="#F5A524" stroke-width="2"/>';
    if (refs.memBig) { refs.memBig.textContent = Math.round(S.memUsed || 0) + " MB"; }
    if (refs.memNow) {
      refs.memNow.textContent = "当前 " + arr[arr.length - 1].toFixed(0) + "%";
    }
  }

  function renderTemp() {
    if (!refs.temp) { return; }
    var t = Number(S.temp) || 0;
    refs.temp.querySelector(".tv").textContent = t + " °C";
    refs.temp.querySelector(".fg").style.width = Math.min(100, (t / 100) * 100) + "%";
  }

  function loadSys() {
    get(API + "sysinfo", 8000).then(function (d) {
      if (d && d.model) { S.sys = d; renderSys(); }
    }).catch(function () {
      setTimeout(loadSys, 4000);
    });
  }

  function renderSys() {
    var d = S.sys;
    if (!d || !refs.sysBox) { return; }
    function row(k, v) {
      var r = el("div", "row");
      r.appendChild(el("span", "", k));
      r.appendChild(el("b", "", v || "-"));
      return r;
    }
    refs.sysBox.innerHTML = "";
    refs.sysBox.appendChild(row("设备型号", d.model));
    refs.sysBox.appendChild(row("主机名", d.host || "XiaoQiang"));
    refs.sysBox.appendChild(row("固件版本", d.fw));
    refs.sysBox.appendChild(row("内核版本", d.kernel));
    refs.sysBox.appendChild(row("运行时间", uptime(d.uptime)));

    refs.netBox.innerHTML = "";
    refs.netBox.appendChild(row("LAN", d.lan));
    refs.netBox.appendChild(row("WAN", d.wan));
    refs.netBox.appendChild(row("网关", d.gw));
    refs.netBox.appendChild(row("DNS", d.dns));

    (d.ports || []).forEach(function (p) {
      var row = refs.portRows && refs.portRows[p.n];
      if (!row) { return; }
      row.sp.textContent = p.state === "up" ? (p.speed > 0 ? p.speed + "M" : "up") : "-";
      row.sp.style.color = p.state === "up" ? "#3DD68C" : "var(--d-muted)";
    });

    if (refs.online && d.wan !== undefined) {
      refs.online.textContent = d.wan ? "已联网" : "未联网";
    }

    if (d.disk && refs.disk) {
      var usedPct = d.disk.total ? (d.disk.used / d.disk.total) * 100 : 0;
      refs.disk.querySelector(".dv").textContent = bytes(d.disk.used) + " / " + bytes(d.disk.total) + " (" + usedPct.toFixed(0) + "%)";
      refs.disk.querySelector(".fg").style.width = usedPct.toFixed(1) + "%";
    }
  }

  function loadExtra() {
    get(API + "clients?action=clients", 8000).then(function (d) {
      if (Array.isArray(d)) { S.clients = d; renderExtra(); }
    }).catch(function () { });
    get(API + "conn", 6000).then(function (d) {
      if (d && typeof d === "object") { S.conn = d; renderExtra(); }
    }).catch(function () { });
    get(API + "activity?limit=300", 12000).then(function (d) {
      if (d && d.data) { S.rows = d.data; renderExtra(); }
    }).catch(function () { });
    get(API + "flow", 8000).then(function (d) {
      if (d) { S.flow = d; renderExtra(); }
    }).catch(function () { });
  }

  function appOf(name, list) {
    for (var i = 0; i < list.length; i++) {
      for (var j = 0; j < list[i].domains.length; j++) {
        var d = list[i].domains[j];
        if (name === d || name.slice(-(d.length + 1)) === "." + d) { return list[i]; }
      }
    }
    return null;
  }
  var COLORS = ["#F5A524", "#4c9aff", "#6EA8FE", "#3DD68C", "#F5A524", "#F0584A", "#F5A524", "#38bdf8"];

  function renderExtra() {
    var online = S.clients.filter(function (c) { return c.online; }).length;
    var appsHit = {}, cats = {};
    var lastByClient = {};
    S.rows.forEach(function (e) {
      var n = (e.question && e.question.name) || "";
      if (!n) { return; }
      if (!lastByClient[e.client]) { lastByClient[e.client] = n; }
      var a = appOf(n, window.__xqApps || []);
      if (a) {
        var hit = appsHit[a.id] || (appsHit[a.id] = { a: a, n: 0 });
        hit.n++;
        cats[a.cat] = (cats[a.cat] || 0) + 1;
      }
    });
    var today = 0;
    S.clients.forEach(function (c) { today += (c.today_up || 0) + (c.today_down || 0); });

    refs.online.textContent = (S.sys && S.sys.wan) ? "已联网" : "未联网";
    refs.apps.textContent = Object.keys(appsHit).length;
    refs.users.textContent = online;
    refs.conns.textContent = S.conn.total || 0;
    refs.traffic.textContent = bytes(today);

    // visiting chips
    var list = Object.keys(appsHit).map(function (k) { return appsHit[k]; })
      .sort(function (x, y) { return y.n - x.n; }).slice(0, 10);
    refs.visiting.innerHTML = "";
    list.forEach(function (it, i) {
      var c = el("div", "xq-chip");
      var img = el("img", "xq-ico");
      img.src = API_ICON + it.a.id + ".png";
      img.alt = it.a.name;
      img.onerror = function () {
        this.style.display = "none";
        var dot = el("div", "xq-dot", it.a.name.slice(0, 1));
        dot.style.background = COLORS[i % COLORS.length];
        c.insertBefore(dot, c.firstChild);
      };
      c.appendChild(img);
      c.appendChild(el("span", "", it.a.name));
      refs.visiting.appendChild(c);
    });

    // donut by category
    var catKeys = Object.keys(cats).sort(function (a, b) { return cats[b] - cats[a]; }).slice(0, 8);
    var total = catKeys.reduce(function (s, k) { return s + cats[k]; }, 0) || 1;
    var stops = [], acc = 0;
    catKeys.forEach(function (k, i) {
      var pct = (cats[k] / total) * 100;
      stops.push(COLORS[i % COLORS.length] + " " + acc.toFixed(1) + "% " + (acc + pct).toFixed(1) + "%");
      acc += pct;
    });
    refs.donut.style.background = stops.length ? "conic-gradient(" + stops.join(",") + ")" : "var(--d-card2)";
    refs.donutCtr.textContent = total ? total + " 次" : "";
    refs.donutLegend.innerHTML = "";
    catKeys.forEach(function (k, i) {
      var s = el("span");
      s.innerHTML = '<i style="background:' + COLORS[i % COLORS.length] + '"></i>' + k + " " + Math.round((cats[k] / total) * 100) + "%";
      refs.donutLegend.appendChild(s);
    });

    // top users bars
    var top = S.clients.slice().sort(function (a, b) { return (b.today_up + b.today_down) - (a.today_up + a.today_down); }).slice(0, 8);
    var maxV = top.length ? (top[0].today_up + top[0].today_down) : 1;
    refs.topBars.innerHTML = "";
    top.forEach(function (c, i) {
      var v = c.today_up + c.today_down;
      if (!v) { return; }
      var b = el("div", "xq-bar");
      b.appendChild(el("span", "n", String(i + 1)));
      b.appendChild(el("span", "nm", c.remark || c.host || c.ip));
      var track = el("div", "track");
      var up = el("div", "up");
      up.style.width = (c.today_up / maxV * 100).toFixed(1) + "%";
      var dn = el("div", "dn");
      dn.style.width = (c.today_down / maxV * 100).toFixed(1) + "%";
      track.appendChild(up);
      track.appendChild(dn);
      b.appendChild(track);
      b.appendChild(el("span", "val", bytes(v)));
      refs.topBars.appendChild(b);
    });

    // active terminals table
    var topT = S.clients.slice().sort(function (a, b) { return (b.rate_up + b.rate_down) - (a.rate_up + a.rate_down); }).slice(0, 8);
    refs.tbody.innerHTML = "";
    topT.forEach(function (c) {
      var tr = el("tr");
      tr.appendChild(el("td", "", c.remark || c.host || "-"));
      tr.appendChild(el("td", "", c.ip));
      tr.appendChild(el("td", "", rate(c.rate_up)));
      tr.appendChild(el("td", "", rate(c.rate_down)));
      tr.appendChild(el("td", "", bytes(c.today_up)));
      tr.appendChild(el("td", "", bytes(c.today_down)));
      var url = lastByClient[c.ip] || "";
      var a = url ? appOf(url, window.__xqApps || []) : null;
      tr.appendChild(el("td", "", a ? a.name : "-"));
      tr.appendChild(el("td", "", url || "-"));
      refs.tbody.appendChild(tr);
    });

    // active urls
    var dom = {};
    S.rows.forEach(function (e) {
      var n = (e.question && e.question.name) || "";
      if (!n) { return; }
      dom[n] = (dom[n] || 0) + 1;
    });
    var dk = Object.keys(dom).sort(function (a, b) { return dom[b] - dom[a]; }).slice(0, 6);
    if (refs.urls) {
      refs.urls.innerHTML = "";
      dk.forEach(function (k) {
        var r = el("div", "xq-url");
        r.appendChild(el("span", "", k));
        r.appendChild(el("span", "", dom[k] + " 次"));
        refs.urls.appendChild(r);
      });
      if (!dk.length) { refs.urls.appendChild(el("div", "xq-url", "")); }
    }
  }

  // load app signatures once
  function loadApps() {
    get(API + "apps", 8000).then(function (a) {
      if (Array.isArray(a) && a.length) { window.__xqApps = a; renderExtra(); }
      else { setTimeout(loadApps, 5000); }
    }).catch(function () { setTimeout(loadApps, 5000); });
  }
  loadApps();

  setInterval(ensure, 1200);
  if (document.readyState === "complete" || document.readyState === "interactive") { setTimeout(ensure, 600); }
  else { document.addEventListener("DOMContentLoaded", function () { setTimeout(ensure, 600); }); }
})();
