(function () {
  "use strict";
  if (window.__xqBehInit) { return; }
  window.__xqBehInit = true;

  var H = location.hostname;
  var API_CLIENTS = "http://" + H + ":9002/cgi-bin/clients";
  var API_AGH = "http://" + H + ":9002/cgi-bin/aghs?p=";
  var API_APPS = "http://" + H + ":9002/cgi-bin/apps";

  var panel = null, bodyEl = null, tabEls = {}, currentTab = "board";
  var apps = [], rules = [], clients = [], history = [], scanHits = {};
  var stats = {};

  function mk(tag, css, text) {
    var e = document.createElement(tag);
    if (css) { e.style.cssText = css; }
    if (text !== undefined && text !== null) { e.textContent = text; }
    return e;
  }
  function token() { try { return localStorage.getItem("token") || ""; } catch (e) { return ""; } }
  function api(url, opt) {
    opt = opt || {};
    var h = { "Authorization": token() };
    if (opt.body) { h["Content-Type"] = "application/json"; }
    var ctl = null, timer = null;
    try {
      if (typeof AbortController !== "undefined") {
        ctl = new AbortController();
        timer = setTimeout(function () { try { ctl.abort(); } catch (e) { } }, 8000);
      }
    } catch (e) { ctl = null; }
    return fetch(url, {
      method: opt.method || "GET",
      headers: h,
      body: opt.body ? JSON.stringify(opt.body) : undefined,
      cache: "no-store",
      signal: ctl ? ctl.signal : undefined
    }).then(function (r) { return r.json(); }).then(function (v) {
      if (timer) { clearTimeout(timer); }
      return v;
    }, function (e) {
      if (timer) { clearTimeout(timer); }
      throw e;
    });
  }
  function agh(path, opt) { return api(API_AGH + encodeURIComponent(path), opt); }

  function fmtBytes(n) {
    n = n || 0;
    if (n >= 1073741824) { return (n / 1073741824).toFixed(2) + " GB"; }
    if (n >= 1048576) { return (n / 1048576).toFixed(1) + " MB"; }
    if (n >= 1024) { return (n / 1024).toFixed(1) + " KB"; }
    return n + " B";
  }
  function btn(label, color, fn, small, filled) {
    var c = color || "#d9d9d9";
    var css = "padding:" + (small ? "2px 8px" : "3px 10px") + ";border:1px solid " + c + ";border-radius:4px;cursor:pointer;font-size:12px;margin-right:6px";
    if (filled && color) {
      css += ";background:" + color + " !important;color:#fff !important;border-color:" + color + " !important";
    } else {
      css += ";background:#fff;color:" + (color || "#333");
    }
    var b = mk("button", css, label);
    b.onclick = fn;
    return b;
  }
  function card(title) {
    var c = mk("div", "background:#fff;border-radius:8px;padding:14px 16px;margin-bottom:12px;box-shadow:0 1px 2px rgba(0,0,0,.04)");
    if (title) { c.appendChild(mk("div", "font-weight:600;margin-bottom:10px;font-size:14px", title)); }
    return c;
  }
  function bar(pct, color, label) {
    var w = mk("div", "height:8px;background:#f0f0f0;border-radius:4px;overflow:hidden;flex:1");
    var f = mk("div", "height:8px;width:" + Math.min(100, pct).toFixed(1) + "%;background:" + (color || "#1677ff"));
    w.appendChild(f);
    return w;
  }

  // ---------- data ----------
  function loadAll() {
    return Promise.all([
      api(API_CLIENTS + "?action=clients").catch(function () { return []; }),
      api(API_CLIENTS + "?action=history").catch(function () { return []; }),
      api(API_APPS).catch(function () { return []; }),
      agh("/control/filtering/status").catch(function () { return {}; }),
      agh("/control/stats").catch(function () { return {}; })
    ]).then(function (res) {
      clients = Array.isArray(res[0]) ? res[0] : [];
      history = Array.isArray(res[1]) ? res[1] : [];
      apps = Array.isArray(res[2]) ? res[2] : [];
      rules = (res[3] && res[3].user_rules) || [];
      stats = res[4] || {};
    });
  }

  // ---------- board ----------
  var API_METRICS = "http://" + H + ":9002/cgi-bin/metrics";
  var API_CONN = "http://" + H + ":9002/cgi-bin/conn";
  var API_ACT = "http://" + H + ":9002/cgi-bin/activity";
  var API_LIVE = "http://" + H + ":9002/cgi-bin/live";
  var API_ICON = "http://" + H + ":9002/icons/";
  var API_ICONFETCH = "http://" + H + ":9002/cgi-bin/iconfetch";
  var boardTimer = null, boardExtraTimer = null;
  var boardSamples = [], boardPrev = null, boardRefs = null;
  var boardExtra = { clients: [], conn: null, rows: [] };
  var devLiveTimer = null, devAppTimer = null, devCellRefs = null, devBusy = false, devAppsBusy = false;
  var boardLiveTimer = null, boardLiveMap = null, boardLiveBusy = false;

  var XQ_ICONS = {
    cloud: '<path d="M6.5 18a4.5 4.5 0 01-.4-9A6 6 0 0117.8 8 4 4 0 0117.5 18h-11z"/>',
    users: '<path d="M9 11a3.5 3.5 0 100-7 3.5 3.5 0 000 7zm7 0a3 3 0 100-6 3 3 0 000 6zM2.5 19.5c0-3 2.9-5 6.5-5s6.5 2 6.5 5V21h-13v-1.5zm13.4-4.3c2.9.3 5.6 2.1 5.6 4.3V21h-4.4v-1.5c0-1.7-.9-3.2-2.3-4.3z"/>',
    apps: '<path d="M4 4h6.5v6.5H4V4zm9.5 0H20v6.5h-6.5V4zM4 13.5h6.5V20H4v-6.5zm9.5 0H20V20h-6.5v-6.5z"/>',
    link: '<path d="M10.5 13.5a4.5 4.5 0 006.4 0l2.2-2.2a4.5 4.5 0 00-6.4-6.4l-1.1 1.1 1.6 1.6 1.1-1.1a2.3 2.3 0 013.2 3.2l-2.2 2.2a2.3 2.3 0 01-3.2 0l-1.6 1.6zm3-3a4.5 4.5 0 00-6.4 0L4.9 12.7a4.5 4.5 0 006.4 6.4l1.1-1.1-1.6-1.6-1.1 1.1a2.3 2.3 0 01-3.2-3.2l2.2-2.2a2.3 2.3 0 013.2 0l1.6-1.6z"/>',
    swap: '<path d="M7 4L3 8h2.8v8h2.4V8H11L7 4zm10 16l4-4h-2.8V8h-2.4v8H13l4 4z"/>',
    shield: '<path d="M12 2l8 3v6.2c0 5-3.4 9.4-8 10.8-4.6-1.4-8-5.8-8-10.8V5l8-3z"/>'
  };

  function xqLegendDot(color, text, val) {
    var it = mk("div", "display:flex;align-items:center;gap:6px");
    it.appendChild(mk("span", "display:inline-block;width:10px;height:10px;border-radius:2px;background:" + color));
    it.appendChild(mk("span", "", text));
    if (val) { it.appendChild(mk("span", "color:#cbd5e1", val)); }
    return it;
  }

  function xqStatCard(label, color, icon) {
    var c = mk("div", "min-width:0;background:#121821;border:1px solid #1f2a37;border-radius:22px;padding:14px 16px;position:relative");
    c.appendChild(mk("div", "color:#8b98a9;font-size:12px", label));
    var v = mk("div", "font-size:22px;font-weight:600;color:" + color + ";margin-top:8px;letter-spacing:.3px", "--");
    c.appendChild(v);
    var ic = mk("div", "position:absolute;right:14px;top:12px;width:22px;height:22px;color:#3d4c5e");
    ic.innerHTML = '<svg viewBox="0 0 24 24" width="22" height="22" fill="currentColor">' + icon + '</svg>';
    c.appendChild(ic);
    return { box: c, val: v };
  }

  function renderBoard() {
    bodyEl.innerHTML = "";

    var cards = mk("div", "display:grid;grid-template-columns:repeat(3,minmax(0,1fr));gap:12px;margin-bottom:14px");
    var s1 = xqStatCard("联网状态", "#22c55e", XQ_ICONS.cloud);
    var s2 = xqStatCard("在线终端", "#e6edf3", XQ_ICONS.users);
    var s3 = xqStatCard("活跃应用", "#60a5fa", XQ_ICONS.apps);
    var s4 = xqStatCard("活跃连接", "#a855f7", XQ_ICONS.link);
    var s5 = xqStatCard("今日流量", "#22d3ee", XQ_ICONS.swap);
    var s6 = xqStatCard("今日拦截", "#ef4444", XQ_ICONS.shield);
    [s1, s2, s3, s4, s5, s6].forEach(function (s) { cards.appendChild(s.box); });
    s1.val.textContent = "已联网";
    bodyEl.appendChild(cards);

    var rt = mk("div", "background:#121821;border:1px solid #1f2a37;border-radius:8px;padding:14px 16px 8px;margin-bottom:14px");
    var rtHead = mk("div", "display:flex;justify-content:space-between;align-items:center");
    rtHead.appendChild(mk("div", "font-size:13px;color:#cbd5e1;font-weight:600", "实时流量（eth3）"));
    var lg = mk("div", "display:flex;gap:18px;font-size:12px;color:#8b98a9");
    lg.appendChild(xqLegendDot("#3b82f6", "上行"));
    lg.appendChild(xqLegendDot("#7bc96f", "下行"));
    rtHead.appendChild(lg);
    rt.appendChild(rtHead);

    var rtBody = mk("div", "position:relative;margin-top:10px;display:flex");
    var ylab = mk("div", "width:64px;height:240px;position:relative;flex:none;font-size:11px;color:#8b98a9");
    var chartEl = mk("div", "flex:1;min-width:0;height:240px");
    rtBody.appendChild(ylab);
    rtBody.appendChild(chartEl);
    rt.appendChild(rtBody);

    var xlab = mk("div", "display:flex;justify-content:space-between;margin-left:64px;font-size:11px;color:#8b98a9;margin-top:2px");
    ["-60s", "-45s", "-30s", "-15s", "现在"].forEach(function (t) { xlab.appendChild(mk("span", "", t)); });
    rt.appendChild(xlab);

    var sum = mk("div", "text-align:center;font-size:12px;color:#8b98a9;margin:4px 0 6px", "上行 0 B/s ｜ 下行 0 B/s");
    rt.appendChild(sum);
    bodyEl.appendChild(rt);

    var mid = mk("div", "display:flex;gap:14px;flex-wrap:wrap;margin-bottom:14px");
    var appCard = mk("div", "flex:1 1 400px;background:#121821;border:1px solid #1f2a37;border-radius:8px;padding:14px 16px");
    appCard.appendChild(mk("div", "font-size:13px;font-weight:600;color:#cbd5e1;margin-bottom:10px", "应用访问分布"));
    var appWrap = mk("div", "display:flex;gap:18px;align-items:center;flex-wrap:wrap");
    var donut = mk("div", "width:180px;height:180px;flex:none");
    var appLegend = mk("div", "flex:1;min-width:160px;font-size:12px");
    appWrap.appendChild(donut);
    appWrap.appendChild(appLegend);
    appCard.appendChild(appWrap);
    mid.appendChild(appCard);

    var topCard = mk("div", "flex:1 1 420px;background:#121821;border:1px solid #1f2a37;border-radius:8px;padding:14px 16px");
    topCard.appendChild(mk("div", "font-size:13px;font-weight:600;color:#cbd5e1;margin-bottom:12px", "终端流量 Top8"));
    var topBody = mk("div", "");
    topCard.appendChild(topBody);
    mid.appendChild(topCard);
    bodyEl.appendChild(mid);

    var tblCard = mk("div", "background:#121821;border:1px solid #1f2a37;border-radius:8px;padding:6px 8px;margin-bottom:14px;overflow:hidden");
    var tblBody = mk("div", "");
    tblCard.appendChild(tblBody);
    bodyEl.appendChild(tblCard);

    var anomaly = mk("div", "background:#121821;border:1px solid #1f2a37;border-radius:8px;padding:12px 16px");
    anomaly.appendChild(mk("div", "font-size:13px;font-weight:600;color:#cbd5e1;margin-bottom:8px", "异常与风险"));
    var anomalyBox = mk("div", "font-size:12px");
    anomaly.appendChild(anomalyBox);
    bodyEl.appendChild(anomaly);

    boardRefs = { vals: [s1.val, s2.val, s3.val, s4.val, s5.val, s6.val], chart: chartEl, ylab: ylab, sum: sum, donut: donut, appLegend: appLegend, topBody: topBody, table: tblBody, anomaly: anomalyBox };
    loadBoardExtra();
    tickBoard();
    if (boardTimer) { clearInterval(boardTimer); }
    boardTimer = setInterval(function () { if (!document.hidden) { tickBoard(); } }, 1000);
    if (boardExtraTimer) { clearInterval(boardExtraTimer); }
    boardExtraTimer = setInterval(function () { if (!document.hidden) { loadBoardExtra(); } }, 3000);
    if (boardLiveTimer) { clearInterval(boardLiveTimer); }
    boardLiveTimer = setInterval(function () { if (!document.hidden) { pollBoardLive(); } }, 1000);
    pollBoardLive();
  }

  function drawRealtime() {
    if (!boardRefs || !boardRefs.chart) { return; }
    var n = boardSamples.length;
    var maxV = 1;
    boardSamples.forEach(function (s) { maxV = Math.max(maxV, s[0], s[1]); });
    var scale = maxV * 1.15;
    var H = 240, BASE = 230, PLOT = 220, W = 1000;

    function pathFor(idx) {
      if (!n) { return ""; }
      var pts = [];
      for (var i = 0; i < n; i++) {
        var x = n === 1 ? 0 : (i / (n - 1)) * W;
        var y = BASE - Math.min(1, boardSamples[i][idx] / scale) * PLOT;
        pts.push(x.toFixed(1) + "," + y.toFixed(1));
      }
      return "M" + pts.join(" L");
    }
    var upLine = pathFor(0), dnLine = pathFor(1);
    var upArea = upLine ? upLine + " L" + W + "," + BASE + " L0," + BASE + " Z" : "";
    var dnArea = dnLine ? dnLine + " L" + W + "," + BASE + " L0," + BASE + " Z" : "";

    var grid = "";
    for (var k = 0; k <= 4; k++) {
      var y = BASE - (k / 4) * PLOT;
      grid += '<line x1="0" y1="' + y + '" x2="' + W + '" y2="' + y + '" stroke="rgba(255,255,255,' + (k === 0 ? ".22" : ".06") + ')" stroke-width="1"' + (k === 0 ? "" : ' stroke-dasharray="4 4"') + '/>';
    }

    boardRefs.chart.innerHTML = '<svg viewBox="0 0 1000 240" preserveAspectRatio="none" style="width:100%;height:240px;display:block">' +
      '<defs>' +
      '<linearGradient id="xqUpG" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#3b82f6" stop-opacity=".38"/><stop offset="1" stop-color="#3b82f6" stop-opacity="0"/></linearGradient>' +
      '<linearGradient id="xqDnG" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#7bc96f" stop-opacity=".26"/><stop offset="1" stop-color="#7bc96f" stop-opacity="0"/></linearGradient>' +
      '</defs>' + grid +
      (dnArea ? '<path d="' + dnArea + '" fill="url(#xqDnG)"/>' : "") +
      (upArea ? '<path d="' + upArea + '" fill="url(#xqUpG)"/>' : "") +
      (dnLine ? '<path d="' + dnLine + '" fill="none" stroke="#7bc96f" stroke-width="2" vector-effect="non-scaling-stroke"/>' : "") +
      (upLine ? '<path d="' + upLine + '" fill="none" stroke="#3b82f6" stroke-width="2" vector-effect="non-scaling-stroke"/>' : "") +
      '</svg>';

    boardRefs.ylab.innerHTML = "";
    for (var t = 4; t >= 0; t--) {
      var top = ((BASE - (t / 4) * PLOT) / H) * 100;
      boardRefs.ylab.appendChild(mk("div", "position:absolute;right:10px;top:" + top + "%;transform:translateY(-50%);white-space:nowrap", fmtRate(scale * t / 4)));
    }
  }

  function tickBoard() {
    if (!boardRefs) { return; }
    fetch(API_METRICS + "?t=" + Date.now(), { cache: "no-store" })
      .then(function (r) { return r.json(); })
      .then(function (d) {
        var now = Date.now();
        var w = d.eth3 || { rx: 0, tx: 0 };
        if (boardPrev) {
          var dt = (now - boardPrev.t) / 1000;
          if (dt > 0 && dt < 30) {
            var up = Math.max(0, (w.tx - boardPrev.tx) / dt);
            var dn = Math.max(0, (w.rx - boardPrev.rx) / dt);
            boardSamples.push([up, dn]);
            if (boardSamples.length > 60) { boardSamples.shift(); }
          }
        }
        boardPrev = { t: now, tx: w.tx, rx: w.rx };
        var last = boardSamples[boardSamples.length - 1] || [0, 0];
        if (boardRefs.sum) { boardRefs.sum.textContent = "上行 " + fmtRate(last[0]) + " ｜ 下行 " + fmtRate(last[1]); }
        drawRealtime();
      })
      .catch(function () { });
  }

  function renderDonut(items) {
    if (!boardRefs || !boardRefs.donut) { return; }
    var total = 0;
    items.forEach(function (x) { total += x.v; });
    var colors = ["#3b82f6", "#22c55e", "#f59e0b", "#a855f7", "#22d3ee", "#ef4444", "#64748b"];
    var R = 70, C = 2 * Math.PI * R, off = 0, segs = "";
    items.forEach(function (x, i) {
      var len = total ? (x.v / total) * C : 0;
      segs += '<circle cx="100" cy="100" r="' + R + '" fill="none" stroke="' + colors[i % colors.length] + '" stroke-width="24" stroke-dasharray="' + len.toFixed(2) + ' ' + (C - len).toFixed(2) + '" stroke-dashoffset="' + (-off).toFixed(2) + '" transform="rotate(-90 100 100)"/>';
      off += len;
    });
    boardRefs.donut.innerHTML = '<svg viewBox="0 0 200 200" style="width:100%;height:100%">' +
      '<circle cx="100" cy="100" r="' + R + '" fill="none" stroke="#1f2a37" stroke-width="24"/>' + segs +
      '<text x="100" y="96" text-anchor="middle" fill="#e6edf3" font-size="20" font-weight="600">' + total + '</text>' +
      '<text x="100" y="118" text-anchor="middle" fill="#8b98a9" font-size="11">次访问</text></svg>';

    boardRefs.appLegend.innerHTML = "";
    items.forEach(function (x, i) {
      var row = mk("div", "display:flex;align-items:center;gap:8px;margin-bottom:8px");
      row.appendChild(mk("span", "width:9px;height:9px;border-radius:2px;background:" + colors[i % colors.length] + ";flex:none"));
      row.appendChild(mk("span", "flex:1;color:#cbd5e1;overflow:hidden;text-overflow:ellipsis;white-space:nowrap", x.name));
      row.appendChild(mk("span", "color:#8b98a9", x.v + " · " + (total ? Math.round(x.v / total * 100) : 0) + "%"));
      boardRefs.appLegend.appendChild(row);
    });
  }

  function loadBoardExtra() {
    if (!boardRefs) { return; }
    Promise.all([
      api(API_CLIENTS + "?action=clients").catch(function () { return []; }),
      api(API_CONN).catch(function () { return null; }),
      api(API_ACT + "?limit=1200").catch(function () { return { data: [] }; }),
      api(API_FLOW).catch(function () { return null; })
    ]).then(function (res) {
      if (res[3]) { flowData = res[3]; }
      var cls = Array.isArray(res[0]) ? res[0] : [];
      var conn = res[1] || {};
      var rows = (res[2] && res[2].data) || [];
      boardExtra = { clients: cls, conn: conn, rows: rows };

      var online = cls.filter(function (c) { return c.online; }).length;
      var todayUp = 0, todayDn = 0;
      cls.forEach(function (c) { todayUp += c.today_up || 0; todayDn += c.today_down || 0; });
      var blockedN = rows.filter(isBlocked).length;

      var appCount = {};
      rows.forEach(function (e) {
        var dm = (e.question && e.question.name) || "";
        var nm = xqAppName(dm);
        if (nm) { appCount[nm] = (appCount[nm] || 0) + 1; }
      });
      var appList = Object.keys(appCount).map(function (k) { return { name: k, v: appCount[k] }; })
        .sort(function (a, b) { return b.v - a.v; });

      boardRefs.vals[1].textContent = online + " / " + cls.length;
      boardRefs.vals[2].textContent = appList.length + " 款";
      boardRefs.vals[3].textContent = (conn.total || 0) + "";
      boardRefs.vals[4].textContent = fmtBytes(todayUp + todayDn);
      boardRefs.vals[5].textContent = blockedN + "";

      var donutItems = appList.slice(0, 6);
      if (appList.length > 6) {
        var other = 0;
        appList.slice(6).forEach(function (x) { other += x.v; });
        donutItems.push({ name: "其他", v: other });
      }
      renderDonut(donutItems);

      var urlMap = {};
      rows.forEach(function (e) {
        if (!e.client || urlMap[e.client]) { return; }
        var dm = (e.question && e.question.name) || "";
        if (dm) { urlMap[e.client] = dm; }
      });
      boardExtra.urlMap = urlMap;
      renderBoardLists(boardLiveMap);

      var items = [];
      var dports = (conn.dports || []).slice(0, 3);
      dports.forEach(function (p) { items.push("端口 " + p[0] + " 有 " + p[1] + " 个连接"); });
      items.push("最近 " + rows.length + " 条记录中有 " + blockedN + " 条被拦截");
      boardRefs.anomaly.innerHTML = "";
      items.forEach(function (t) {
        var line = mk("div", "padding:6px 0;border-bottom:1px dashed #1f2a37;color:#cbd5e1");
        line.appendChild(mk("span", "", t));
        var tail = mk("span", "float:right;color:#f87171", "");
        boardRefs.anomaly.appendChild(line);
      });
    }).catch(function () { });
  }

  function renderBoardLists(liveMap) {
    if (!boardRefs || !boardRefs.topBody) { return; }
    var cls = (boardExtra && boardExtra.clients) || [];
    var urlMap = (boardExtra && boardExtra.urlMap) || {};
    var rows = cls.map(function (c) {
      var lv = liveMap && liveMap[c.ip];
      var up = lv ? lv[0] : (c.rate_up || 0);
      var dn = lv ? lv[1] : (c.rate_down || 0);
      var tu = lv ? (lv[2] || 0) : (c.today_up || 0);
      var td = lv ? (lv[3] || 0) : (c.today_down || 0);
      return { ip: c.ip, name: c.remark || c.host || "-", up: up, dn: dn, upB: tu, dnB: td, today: tu + td };
    }).sort(function (x, y) { return y.today - x.today; });

    var maxT = 1;
    rows.forEach(function (r) { if (r.today > maxT) { maxT = r.today; } });
    var anyTraffic = false;
    rows.forEach(function (r) { if (r.today > 0) { anyTraffic = true; } });

    boardRefs.topBody.innerHTML = "";
    if (!anyTraffic) {
      boardRefs.topBody.appendChild(mk("div", "color:#8b98a9;font-size:12px;padding:8px 0", "今日暂无流量（统计从 0 点开始累计）"));
    } else {
      rows.slice(0, 8).forEach(function (r) {
        if (r.today <= 0) { return; }
        var row = mk("div", "margin-bottom:12px");
        var head = mk("div", "display:flex;justify-content:space-between;font-size:12px;margin-bottom:5px");
        head.appendChild(mk("span", "color:#cbd5e1;overflow:hidden;text-overflow:ellipsis;white-space:nowrap;max-width:60%", r.name));
        head.appendChild(mk("span", "color:#8b98a9", fmtBytes(r.today)));
        row.appendChild(head);
        var track = mk("div", "display:flex;height:12px;background:#16202c;border-radius:3px;overflow:hidden");
        var ub = mk("div", "background:#3b82f6;height:100%"); ub.style.width = (r.upB / maxT * 100) + "%";
        var db = mk("div", "background:#7bc96f;height:100%"); db.style.width = (r.dnB / maxT * 100) + "%";
        track.appendChild(ub); track.appendChild(db);
        row.appendChild(track);
        boardRefs.topBody.appendChild(row);
      });
    }

    var table = mk("table", "width:100%;border-collapse:collapse;font-size:12px");
    var htr = mk("tr");
    ["终端", "IP", "上行速率", "下行速率", "上传流量", "下载流量", "最近访问"].forEach(function (t) {
      htr.appendChild(mk("th", "text-align:left;padding:10px 12px;color:#8b98a9;font-weight:500;border-bottom:1px solid #1f2a37", t));
    });
    table.appendChild(htr);
    rows.slice(0, 8).forEach(function (r) {
      var tr = mk("tr");
      tr.appendChild(mk("td", "padding:9px 12px;border-bottom:1px solid #1a2432;color:#e6edf3", r.name));
      tr.appendChild(mk("td", "padding:9px 12px;border-bottom:1px solid #1a2432;color:#8b98a9", r.ip));
      tr.appendChild(mk("td", "padding:9px 12px;border-bottom:1px solid #1a2432;color:#60a5fa", fmtRate(r.up)));
      tr.appendChild(mk("td", "padding:9px 12px;border-bottom:1px solid #1a2432;color:#7bc96f", fmtRate(r.dn)));
      tr.appendChild(mk("td", "padding:9px 12px;border-bottom:1px solid #1a2432", fmtBytes(r.upB)));
      tr.appendChild(mk("td", "padding:9px 12px;border-bottom:1px solid #1a2432", fmtBytes(r.dnB)));
      tr.appendChild(mk("td", "padding:9px 12px;border-bottom:1px solid #1a2432;color:#8b98a9;max-width:240px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap", urlMap[r.ip] || "-"));
      table.appendChild(tr);
    });
    boardRefs.table.innerHTML = "";
    boardRefs.table.appendChild(table);
  }

  function pollBoardLive() {
    if (!boardRefs || document.hidden || boardLiveBusy) { return; }
    boardLiveBusy = true;
    fetch(API_LIVE, { headers: { "Authorization": token() }, cache: "no-store" })
      .then(function (r) { return r.json(); })
      .then(function (d) {
        boardLiveMap = d;
        var sum = 0;
        Object.keys(d).forEach(function (ip) { sum += (d[ip][2] || 0) + (d[ip][3] || 0); });
        if (boardRefs.vals[4]) { boardRefs.vals[4].textContent = fmtBytes(sum); }
        renderBoardLists(d);
      })
      .catch(function () { })
      .then(function () { boardLiveBusy = false; });
  }

  function drawSpark() {
    if (!boardRefs) { return; }
    var max = 1;
    boardSamples.forEach(function (s) { max = Math.max(max, s[0], s[1]); });
    boardRefs.rtChart.innerHTML = "";
    boardSamples.forEach(function (s) {
      var wrap = mk("div", "flex:1;display:flex;align-items:flex-end;gap:1px;height:100%");
      var up = mk("div", "flex:1;background:#fa8c16;min-height:1px");
      up.style.height = Math.max(1, (s[0] / max) * 66) + "px";
      var dn = mk("div", "flex:1;background:#1677ff;min-height:1px");
      dn.style.height = Math.max(1, (s[1] / max) * 66) + "px";
      wrap.appendChild(up);
      wrap.appendChild(dn);
      boardRefs.rtChart.appendChild(wrap);
    });
  }


  function devType(c) {
    var h = ((c.host || "") + " " + (c.remark || "")).toLowerCase();
    if (/iphone|oneplus|meizu|redmi|xiaomi|huawei|oppo|vivo|honor|pixel|phone|手机|ace/.test(h)) { return "手机"; }
    if (/pc|desktop|laptop|thinkpad|macbook|windows|电脑/.test(h)) { return "电脑"; }
    if (/camera|ipc|chuangmi|摄像头/.test(h)) { return "摄像头"; }
    if (/tv|box|speaker|plug|ac_|midea|miot|灯|插座|空调/.test(h)) { return "智能家居"; }
    return "其他";
  }
  function fmtRate(bps) {
    bps = Math.round(bps || 0);
    if (bps >= 1048576) { return (bps / 1048576).toFixed(1) + " MB/s"; }
    if (bps >= 1024) { return (bps / 1024).toFixed(1) + " KB/s"; }
    return bps + " B/s";
  }

  function xqAppColor(name) {
    var palette = ["#3b82f6", "#22c55e", "#f59e0b", "#a855f7", "#22d3ee", "#ef4444", "#84cc16", "#ec4899"];
    var h = 0;
    for (var i = 0; i < name.length; i++) { h = (h * 31 + name.charCodeAt(i)) % 9973; }
    return palette[h % palette.length];
  }

  function xqAppId(name) {
    for (var i = 0; i < apps.length; i++) { if (apps[i].name === name) { return apps[i].id; } }
    return "";
  }

  function xqAppChip(name) {
    var id = xqAppId(name);
    var chip;
    if (id) {
      chip = mk("img", "width:22px;height:22px;border-radius:5px;margin-right:4px;object-fit:contain;background:#0e141c;flex:none");
      chip.src = API_ICON + id + ".png";
      chip.onerror = function () { this.style.visibility = "hidden"; };
    } else {
      chip = mk("span", "display:inline-flex;width:22px;height:22px;border-radius:5px;align-items:center;justify-content:center;font-size:11px;color:#fff;margin-right:4px;background:" + xqAppColor(name) + ";flex:none", name.slice(0, 1));
    }
    chip.title = name;
    return chip;
  }

  function renderDevices() {
    bodyEl.innerHTML = "";
    if (devLiveTimer) { clearInterval(devLiveTimer); devLiveTimer = null; }
    if (devAppTimer) { clearInterval(devAppTimer); devAppTimer = null; }
    devCellRefs = null;

    var online = clients.filter(function (c) { return c.online; }).length;
    var dist = {};
    clients.forEach(function (c) { var t = devType(c); dist[t] = (dist[t] || 0) + 1; });

    var sum = mk("div", "display:flex;flex-wrap:wrap;gap:12px;margin-bottom:14px");
    var cards = [["在线", online + " 台", "#22c55e"], ["离线", (clients.length - online) + " 台", "#8b98a9"]];
    Object.keys(dist).forEach(function (k) { cards.push([k, dist[k] + " 台", "#60a5fa"]); });
    cards.forEach(function (x) {
      var c = mk("div", "flex:1 1 120px;background:#121821;border:1px solid #1f2a37;border-radius:8px;padding:12px 16px");
      c.appendChild(mk("div", "color:#8b98a9;font-size:12px", x[0]));
      c.appendChild(mk("div", "font-size:20px;font-weight:600;color:" + x[2] + ";margin-top:6px", x[1]));
      sum.appendChild(c);
    });
    bodyEl.appendChild(sum);

    var bar1 = mk("div", "display:flex;gap:10px;align-items:center;margin-bottom:12px;flex-wrap:wrap");
    bar1.appendChild(btn("刷新", "#2563eb", function () { loadAll().then(renderDevices); }));
    bar1.appendChild(mk("span", "color:#8b98a9;font-size:12px", "速率/会话/流量 每 100ms 刷新 · APP/URL 每 1 秒刷新 · 页面隐藏时自动暂停"));
    bodyEl.appendChild(bar1);

    var wrap = mk("div", "background:#121821;border:1px solid #1f2a37;border-radius:8px;overflow:auto");
    var table = mk("table", "width:100%;border-collapse:collapse;font-size:12px;min-width:1180px");
    var htr = mk("tr");
    ["终端信息", "IP 地址", "上行速率", "下行速率", "信号强度", "会话数", "今日流量", "常用 APP（TOP5）", "活跃 APP", "正在访问 URL", "联网权限", "在线状态", "操作"].forEach(function (t) {
      htr.appendChild(mk("th", "text-align:left;padding:11px 12px;color:#8b98a9;font-weight:500;border-bottom:1px solid #1f2a37;white-space:nowrap", t));
    });
    table.appendChild(htr);

    var refs = {};
    clients.slice().sort(function (x, y) {
      return (y.online ? 1 : 0) - (x.online ? 1 : 0) || ((y.rate_up + y.rate_down) - (x.rate_up + x.rate_down));
    }).forEach(function (c) {
      var tr = mk("tr");

      var tdName = mk("td", "padding:10px 12px;border-bottom:1px solid #1a2432;white-space:nowrap");
      var nm = mk("div", "color:#e6edf3;font-weight:500;cursor:pointer", c.remark || c.host || "(未知设备)");
      nm.onclick = function () { openDeviceDetail(c); };
      tdName.appendChild(nm);
      tdName.appendChild(mk("div", "color:#8b98a9;font-size:11px;margin-top:2px", (c.mac || "-")));
      tr.appendChild(tdName);

      tr.appendChild(mk("td", "padding:10px 12px;border-bottom:1px solid #1a2432;color:#cbd5e1;font-family:Consolas,monospace", c.ip));

      var tdUp = mk("td", "padding:10px 12px;border-bottom:1px solid #1a2432;color:#60a5fa", fmtRate(c.rate_up));
      var tdDn = mk("td", "padding:10px 12px;border-bottom:1px solid #1a2432;color:#7bc96f", fmtRate(c.rate_down));
      tr.appendChild(tdUp);
      tr.appendChild(tdDn);
      tr.appendChild(mk("td", "padding:10px 12px;border-bottom:1px solid #1a2432;color:#8b98a9", "-"));

      var tdSess = mk("td", "padding:10px 12px;border-bottom:1px solid #1a2432;color:#cbd5e1", "-");
      tr.appendChild(tdSess);

      var tdToday = mk("td", "padding:10px 12px;border-bottom:1px solid #1a2432;color:#22d3ee", fmtBytes((c.today_up || 0) + (c.today_down || 0)));
      tr.appendChild(tdToday);

      var tdApps = mk("td", "padding:10px 12px;border-bottom:1px solid #1a2432;white-space:nowrap", "");
      tr.appendChild(tdApps);
      var tdActive = mk("td", "padding:10px 12px;border-bottom:1px solid #1a2432;color:#cbd5e1", "-");
      tr.appendChild(tdActive);
      var tdUrl = mk("td", "padding:10px 12px;border-bottom:1px solid #1a2432;color:#8b98a9;max-width:220px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap", "-");
      tr.appendChild(tdUrl);

      tr.appendChild(mk("td", "padding:10px 12px;border-bottom:1px solid #1a2432;color:" + (c.blocked ? "#f87171" : "#22c55e"), c.blocked ? "已拉黑" : "无限制"));

      var stTd = mk("td", "padding:10px 12px;border-bottom:1px solid #1a2432;white-space:nowrap");
      var active = c.online && ((c.rate_up || 0) + (c.rate_down || 0)) > 0;
      var stSpan = mk("span", "font-size:12px;color:" + (active ? "#22c55e" : (c.online ? "#60a5fa" : "#8b98a9")), active ? "活跃" : (c.online ? "在线" : "离线"));
      stTd.appendChild(stSpan);
      tr.appendChild(stTd);

      var ops = mk("td", "padding:8px 12px;border-bottom:1px solid #1a2432;white-space:nowrap");
      ops.appendChild(btn("详情", "#3b82f6", function () { openDeviceDetail(c); }, true));
      ops.appendChild(btn(c.blocked ? "恢复" : "拉黑", c.blocked ? "#22c55e" : "#ef4444", function () {
        api(API_CLIENTS + "?action=" + (c.blocked ? "unblock" : "block") + "&ip=" + encodeURIComponent(c.ip))
          .then(function () { loadAll().then(renderDevices); })
          .catch(function () { });
      }, false));
      tr.appendChild(ops);

      table.appendChild(tr);
      refs[c.ip] = { up: tdUp, dn: tdDn, sess: tdSess, today: tdToday, status: stSpan, online: !!c.online, apps: tdApps, active: tdActive, url: tdUrl, lastApps: "" };
    });
    wrap.appendChild(table);
    bodyEl.appendChild(wrap);
    devCellRefs = refs;

    pollLive();
    loadDevApps();
    devLiveTimer = setInterval(function () { if (!document.hidden) { pollLive(); } }, 100);
    devAppTimer = setInterval(function () { if (!document.hidden) { loadDevApps(); } }, 1000);
  }

  function pollLive() {
    if (!devCellRefs || document.hidden || devBusy) { return; }
    devBusy = true;
    fetch(API_LIVE, { headers: { "Authorization": token() }, cache: "no-store" })
      .then(function (r) { return r.json(); })
      .then(function (d) {
        if (!devCellRefs) { return; }
        Object.keys(d).forEach(function (ip) {
          var ref = devCellRefs[ip];
          if (!ref) { return; }
          var v = d[ip];
          ref.up.textContent = fmtRate(v[0]);
          ref.dn.textContent = fmtRate(v[1]);
          ref.today.textContent = fmtBytes((v[2] || 0) + (v[3] || 0));
          ref.sess.textContent = v[4];
          var act = ref.online && (v[0] + v[1]) > 0;
          ref.status.textContent = act ? "活跃" : (ref.online ? "在线" : "离线");
          ref.status.style.color = act ? "#22c55e" : (ref.online ? "#60a5fa" : "#8b98a9");
        });
      })
      .catch(function () { })
      .then(function () { devBusy = false; });
  }

  function loadDevApps() {
    if (!devCellRefs || document.hidden || devAppsBusy) { return; }
    devAppsBusy = true;
    fetch(API_ACT + "?limit=800", { headers: { "Authorization": token() }, cache: "no-store" })
      .then(function (r) { return r.json(); })
      .then(function (d) {
        if (!devCellRefs) { return; }
        var rows = (d && d.data) || [];
        var appCount = {}, appLast = {}, urlLast = {};
        rows.forEach(function (e) {
          var ip = e.client;
          if (!ip) { return; }
          var dm = (e.question && e.question.name) || "";
          var nm = xqAppName(dm) || "";
          if (nm) {
            appCount[ip] = appCount[ip] || {};
            appCount[ip][nm] = (appCount[ip][nm] || 0) + 1;
            if (!appLast[ip]) { appLast[ip] = nm; }
          }
          if (dm && !urlLast[ip]) { urlLast[ip] = dm; }
        });
        Object.keys(devCellRefs).forEach(function (ip) {
          var ref = devCellRefs[ip];
          var cnt = appCount[ip];
          var key = "";
          if (cnt) {
            var top = Object.keys(cnt).map(function (k) { return { n: k, v: cnt[k] }; })
              .sort(function (a, b) { return b.v - a.v; }).slice(0, 5);
            key = top.map(function (t) { return t.n; }).join("|");
            if (key !== ref.lastApps) {
              ref.lastApps = key;
              ref.apps.innerHTML = "";
              top.forEach(function (t) { ref.apps.appendChild(xqAppChip(t.n)); });
            }
          } else if (ref.lastApps !== "-") {
            ref.lastApps = "-";
            ref.apps.textContent = "-";
            ref.apps.style.color = "#8b98a9";
          }
          ref.active.textContent = appLast[ip] || "-";
          if (urlLast[ip]) { ref.url.textContent = urlLast[ip]; ref.url.title = urlLast[ip]; }
        });
      })
      .catch(function () { })
      .then(function () { devAppsBusy = false; });
  }

  function openDeviceDetail(c) {
    var modal = mk("div", "position:fixed;left:0;top:0;right:0;bottom:0;background:rgba(0,0,0,.45);z-index:10001;display:flex;align-items:center;justify-content:center");
    var box = mk("div", "background:#fff;border-radius:10px;width:min(760px,94vw);max-height:88vh;display:flex;flex-direction:column;padding:16px 18px;box-sizing:border-box");
    var head = mk("div", "display:flex;justify-content:space-between;align-items:center;margin-bottom:8px");
    head.appendChild(mk("div", "font-size:16px;font-weight:600", (c.remark || c.host || c.ip) + " · 行为详情"));
    head.appendChild(btn("关闭", "#999", function () { document.body.removeChild(modal); }, true));
    box.appendChild(head);

    var sum = mk("div", "display:flex;gap:10px;margin-bottom:10px;flex-wrap:wrap");
    [["实时", "↑" + fmtRate(c.rate_up) + " ↓" + fmtRate(c.rate_down)], ["今日", "↑" + fmtBytes(c.today_up) + " ↓" + fmtBytes(c.today_down)],
     ["累计", "↑" + fmtBytes(c.total_up) + " ↓" + fmtBytes(c.total_down)]].forEach(function (x) {
      var d = mk("div", "flex:1 1 150px;background:#f7f9fc;border-radius:8px;padding:8px 12px");
      d.appendChild(mk("div", "color:#999;font-size:12px", x[0]));
      d.appendChild(mk("div", "font-size:13px;font-weight:600;margin-top:2px", x[1]));
      sum.appendChild(d);
    });
    box.appendChild(sum);

    var content = mk("div", "overflow:auto;flex:1;display:flex;gap:14px;flex-wrap:wrap");
    var appsCol = mk("div", "flex:1 1 220px;min-width:200px");
    appsCol.appendChild(mk("div", "font-weight:600;font-size:13px;margin-bottom:6px", "正在使用的应用"));
    var appsBox = mk("div", "display:flex;flex-wrap:wrap;gap:6px;margin-bottom:8px");
    appsCol.appendChild(appsBox);
    appsCol.appendChild(mk("div", "font-weight:600;font-size:13px;margin-bottom:6px;margin-top:8px", "正在访问的网址"));
    var sitesBox = mk("div", "font-size:12px;color:#444;max-height:240px;overflow:auto");
    appsCol.appendChild(sitesBox);
    content.appendChild(appsCol);
    box.appendChild(content);
    modal.appendChild(box);
    document.body.appendChild(modal);

    appsBox.appendChild(mk("div", "color:#999;font-size:12px", "加载中…"));
    fetch(API_ACT + "?ip=" + encodeURIComponent(c.ip) + "&limit=150", { headers: { "Authorization": token() } })
      .then(function (r) { return r.json(); })
      .then(function (d) {
        var rows = (d && d.data) || [];
        var hit = {};
        var seen = {}, order = [];
        rows.forEach(function (e) {
          var n = (e.question && e.question.name) || "";
          if (!n) { return; }
          if (!seen[n]) { seen[n] = 1; order.push(n); }
          apps.forEach(function (a) {
            a.domains.forEach(function (dm) {
              if (n === dm || n.slice(-(dm.length + 1)) === "." + dm) { hit[a.name] = (hit[a.name] || 0) + 1; }
            });
          });
        });
        appsBox.innerHTML = "";
        var names = Object.keys(hit).sort(function (x, y) { return hit[y] - hit[x]; });
        if (!names.length) { appsBox.appendChild(mk("div", "color:#bbb;font-size:12px", "暂未识别到已知应用")); }
        names.slice(0, 8).forEach(function (n) {
          appsBox.appendChild(mk("span", "background:#e6f4ff;color:#1677ff;border-radius:12px;padding:2px 10px;font-size:12px", n + " (" + hit[n] + ")"));
        });
        sitesBox.innerHTML = "";
        if (!order.length) { sitesBox.appendChild(mk("div", "color:#bbb;font-size:12px", "暂无访问记录")); }
        order.slice(0, 40).forEach(function (n) {
          var line = mk("div", "padding:3px 0;border-bottom:1px dashed #f2f2f2", n);
          sitesBox.appendChild(line);
        });
      })
      .catch(function () {
        appsBox.innerHTML = "";
        appsBox.appendChild(mk("div", "color:#f5222d;font-size:12px", "读取失败"));
      });
  }

  // ---------- traffic analytics ----------
  var API_FLOW = "http://" + H + ":9002/cgi-bin/flow";
  var flowData = null, flowSel = "ALL", flowRefs = null, flowTimer = null;

  function hourLabel(h) { return (h < 10 ? "0" + h : h) + ":00"; }

  function renderFlow() {
    bodyEl.innerHTML = "";
    var bar = mk("div", "display:flex;gap:10px;align-items:center;flex-wrap:wrap;margin-bottom:12px");
    var sel = mk("select", "padding:7px 10px;border:1px solid #d9d9d9;border-radius:6px;font-size:13px");
    var all = mk("option", "", "全部设备汇总"); all.value = "ALL"; sel.appendChild(all);
    clients.forEach(function (c) {
      var o = mk("option", "", (c.remark || c.host || c.ip) + " (" + c.ip + ")");
      o.value = c.ip;
      if (flowSel === c.ip) { o.selected = true; }
      sel.appendChild(o);
    });
    sel.onchange = function () { flowSel = sel.value; renderFlowResult(); };
    bar.appendChild(sel);
    bar.appendChild(btn("🔄 刷新", "#1677ff", function () { loadFlow(); }));
    var stamp = mk("span", "color:#999;font-size:12px", "每 1 分钟统计，页面 10 秒自动刷新");
    bar.appendChild(stamp);
    bodyEl.appendChild(bar);

    var cards = mk("div", "display:flex;gap:10px;flex-wrap:wrap;margin-bottom:12px");
    bodyEl.appendChild(cards);
    var charts = mk("div", "display:flex;gap:12px;flex-wrap:wrap;margin-bottom:12px");
    var c1 = mk("div", "flex:1 1 380px;background:#fff;border-radius:8px;padding:12px 14px");
    c1.appendChild(mk("div", "font-weight:600;font-size:13px;margin-bottom:8px", "今日 24 小时用量"));
    var hchart = mk("div", "display:flex;align-items:flex-end;gap:3px;height:130px");
    c1.appendChild(hchart);
    var c2 = mk("div", "flex:1 1 380px;background:#fff;border-radius:8px;padding:12px 14px");
    c2.appendChild(mk("div", "font-weight:600;font-size:13px;margin-bottom:8px", "近 7 天每日用量"));
    var dchart = mk("div", "display:flex;align-items:flex-end;gap:10px;height:130px");
    c2.appendChild(dchart);
    charts.appendChild(c1); charts.appendChild(c2);
    bodyEl.appendChild(charts);
    var tableBox = mk("div", "");
    bodyEl.appendChild(tableBox);

    flowRefs = { cards: cards, hchart: hchart, dchart: dchart, table: tableBox, stamp: stamp };
    loadFlow();
    if (flowTimer) { clearInterval(flowTimer); }
    flowTimer = setInterval(function () { if (!document.hidden) { loadFlow(); } }, 10000);
  }

  function loadFlow() {
    if (flowRefs) { flowRefs.table.innerHTML = ""; flowRefs.table.appendChild(mk("div", "color:#999;font-size:12px", "加载中…")); }
    fetch(API_FLOW, { headers: { "Authorization": token() }, cache: "no-store" })
      .then(function (r) { return r.json(); })
      .then(function (d) {
        flowData = d;
        renderFlowResult();
        if (flowRefs && flowRefs.stamp) {
          var n = new Date();
          flowRefs.stamp.textContent = "更新于 " + n.toTimeString().slice(0, 8) + " · 每 10 秒自动刷新";
        }
      })
      .catch(function (e) { if (flowRefs) { flowRefs.table.innerHTML = ""; flowRefs.table.appendChild(mk("div", "color:#f5222d;font-size:12px", "读取失败：" + e)); } });
  }

  function flowAggregate() {
    if (!flowData) { return null; }
    var cur = flowData.cur || {}, base = flowData.base || {};
    var today = flowData.today;
    var flow = flowData.flow || [];
    var hist = flowData.hist || [];
    var ips = {};
    Object.keys(cur).forEach(function (ip) { ips[ip] = 1; });
    Object.keys(base).forEach(function (ip) { ips[ip] = 1; });

    var res = { today: today, hourly: {}, hourUp: {}, hourDn: {}, daily: {}, todayTotals: {}, devices: Object.keys(ips) };
    res.devices.forEach(function (ip) {
      res.hourly[ip] = new Array(24).fill(0);
      res.hourUp[ip] = new Array(24).fill(0);
      res.hourDn[ip] = new Array(24).fill(0);
      res.daily[ip] = {};
    });

    flow.forEach(function (row) {
      if (row[0] !== today) { return; }
      var ip = row[2], h = parseInt(row[1], 10);
      if (!res.hourly[ip]) { res.hourly[ip] = new Array(24).fill(0); res.hourUp[ip] = new Array(24).fill(0); res.hourDn[ip] = new Array(24).fill(0); }
      res.hourly[ip][h] += (row[3] + row[4]);
      res.hourUp[ip][h] += row[3];
      res.hourDn[ip][h] += row[4];
      res.todayTotals[ip] = (res.todayTotals[ip] || 0) + row[3] + row[4];
    });
    hist.forEach(function (row) {
      var day = row[0], ip = row[1];
      if (!res.daily[ip]) { res.daily[ip] = {}; }
      res.daily[ip][day] = (res.daily[ip][day] || 0) + row[2] + row[3];
    });
    var last = flowData.last || {};
    res.devices.forEach(function (ip) {
      var fsum = res.todayTotals[ip] || 0;
      var up = Math.max(0, (cur[ip] || [0, 0])[0] - (last[ip] || [0, 0])[0]);
      var dn = Math.max(0, (cur[ip] || [0, 0])[1] - (last[ip] || [0, 0])[1]);
      res.daily[ip][today] = fsum + up + dn;
    });
    return res;
  }

  function niceMax(v) {
    if (!v || v <= 0) { return 1; }
    var p = Math.pow(10, Math.floor(Math.log(v) / Math.LN10));
    var n = v / p;
    var m = n <= 1 ? 1 : n <= 2 ? 2 : n <= 5 ? 5 : 10;
    return m * p;
  }

  function renderFlow() {
    bodyEl.innerHTML = "";
    var bar = mk("div", "display:flex;gap:10px;align-items:center;flex-wrap:wrap;margin-bottom:14px");
    var sel = mk("select", "padding:7px 12px;border:1px solid #24313f;border-radius:6px;font-size:13px;background:#0e141c;color:#e6edf3;min-width:230px;outline:none");
    var all = mk("option", "", "全部设备汇总"); all.value = "ALL"; sel.appendChild(all);
    clients.forEach(function (c) {
      var o = mk("option", "", (c.remark || c.host || c.ip) + " (" + c.ip + ")");
      o.value = c.ip;
      if (flowSel === c.ip) { o.selected = true; }
      sel.appendChild(o);
    });
    sel.onchange = function () { flowSel = sel.value; renderFlowResult(); };
    bar.appendChild(sel);
    bar.appendChild(btn("刷新", "#2563eb", function () { loadFlow(); }));
    var stamp = mk("span", "color:#8b98a9;font-size:12px", "每 1 分钟统计 · 10 秒自动刷新");
    bar.appendChild(stamp);
    bodyEl.appendChild(bar);

    var card = mk("div", "background:#121821;border:1px solid #1f2a37;border-radius:8px;padding:18px 20px 8px;margin-bottom:14px");
    var head = mk("div", "text-align:center");
    head.appendChild(mk("div", "font-size:16px;font-weight:600;color:#e6edf3;letter-spacing:.3px", "今日流量统计（24 小时）"));
    var legend = mk("div", "display:flex;gap:22px;justify-content:center;margin-top:10px;font-size:12px;color:#8b98a9");
    function legendItem(color, text) {
      var it = mk("div", "display:flex;align-items:center;gap:6px");
      it.appendChild(mk("span", "display:inline-block;width:12px;height:12px;border-radius:2px;background:" + color));
      it.appendChild(mk("span", "", text));
      return it;
    }
    legend.appendChild(legendItem("#3b82f6", "上传流量"));
    legend.appendChild(legendItem("#7bc96f", "下载流量"));
    head.appendChild(legend);
    card.appendChild(head);

    var chartRow = mk("div", "display:flex;margin-top:14px");
    var yaxis = mk("div", "width:66px;height:300px;position:relative;flex:none");
    var right = mk("div", "flex:1;min-width:0");
    var plot = mk("div", "position:relative;height:300px");
    var xrow = mk("div", "display:flex;height:62px;margin-top:2px");
    right.appendChild(plot);
    right.appendChild(xrow);
    chartRow.appendChild(yaxis);
    chartRow.appendChild(right);
    card.appendChild(chartRow);
    bodyEl.appendChild(card);

    var row2 = mk("div", "display:flex;gap:14px;flex-wrap:wrap");
    var c2 = mk("div", "flex:1 1 340px;background:#121821;border:1px solid #1f2a37;border-radius:8px;padding:14px 16px");
    c2.appendChild(mk("div", "font-size:13px;font-weight:600;color:#e6edf3;margin-bottom:12px", "近 7 天每日用量"));
    var dchart = mk("div", "display:flex;align-items:flex-end;gap:10px;height:150px");
    c2.appendChild(dchart);
    row2.appendChild(c2);

    var c3 = mk("div", "flex:2 1 520px;background:#121821;border:1px solid #1f2a37;border-radius:8px;padding:6px 8px 2px;overflow:hidden");
    var tableBox = mk("div", "");
    c3.appendChild(tableBox);
    row2.appendChild(c3);
    bodyEl.appendChild(row2);

    flowRefs = { dchart: dchart, table: tableBox, yaxis: yaxis, plot: plot, xrow: xrow, stamp: stamp };
    loadFlow();
    if (flowTimer) { clearInterval(flowTimer); }
    flowTimer = setInterval(function () { if (!document.hidden) { loadFlow(); } }, 10000);
  }

  function loadFlow() {
    if (flowRefs && flowRefs.table) {
      flowRefs.table.innerHTML = "";
      flowRefs.table.appendChild(mk("div", "color:#8b98a9;font-size:12px;padding:12px", "加载中…"));
    }
    fetch(API_FLOW, { headers: { "Authorization": token() }, cache: "no-store" })
      .then(function (r) { return r.json(); })
      .then(function (d) {
        flowData = d;
        renderFlowResult();
        if (flowRefs && flowRefs.stamp) {
          var n = new Date();
          flowRefs.stamp.textContent = "更新于 " + n.toTimeString().slice(0, 8) + " · 每 10 秒自动刷新";
        }
      })
      .catch(function () { });
  }

  function renderFlowResult() {
    var agg = flowAggregate();
    if (!agg || !flowRefs) { return; }
    var ips = flowSel === "ALL" ? agg.devices : [flowSel];

    function sumUp(h) { var s = 0; ips.forEach(function (ip) { s += (agg.hourUp[ip] || [])[h] || 0; }); return s; }
    function sumDn(h) { var s = 0; ips.forEach(function (ip) { s += (agg.hourDn[ip] || [])[h] || 0; }); return s; }
    function sumDay(day) { var s = 0; ips.forEach(function (ip) { s += ((agg.daily[ip] || {})[day] || 0); }); return s; }

    var ups = [], dns = [], totals = [];
    for (var h = 0; h < 24; h++) {
      var u = sumUp(h), d = sumDn(h);
      if (!u && !d) { u = 0; d = 0; }
      ups.push(u); dns.push(d); totals.push(u + d);
    }
    var maxV = Math.max.apply(null, totals) || 1;
    var scaleMax = niceMax(maxV);

    flowRefs.yaxis.innerHTML = "";
    for (var t = 4; t >= 0; t--) {
      var pct = t * 25;
      var lab = mk("div", "position:absolute;right:10px;top:" + (100 - t * 25) + "%;transform:translateY(-50%);font-size:11px;color:#8b98a9;white-space:nowrap", fmtBytes(scaleMax * t / 4));
      flowRefs.yaxis.appendChild(lab);
    }

    var plot = flowRefs.plot;
    plot.innerHTML = "";
    for (var g = 0; g < 5; g++) {
      plot.appendChild(mk("div", "position:absolute;left:0;right:0;top:" + (g * 25) + "%;border-top:1px " + (g === 4 ? "solid" : "dashed") + " rgba(255,255,255," + (g === 4 ? ".25" : ".07") + ");pointer-events:none"));
    }

    var tip = mk("div", "position:absolute;display:none;background:#1b2431;border:1px solid #2c3a4b;border-radius:6px;padding:8px 10px;font-size:12px;line-height:1.7;color:#e6edf3;pointer-events:none;z-index:5;white-space:nowrap;box-shadow:0 6px 18px rgba(0,0,0,.45)");

    var barsWrap = mk("div", "position:absolute;left:0;right:0;top:0;bottom:0;display:flex;align-items:flex-end;padding:0 2px");
    for (var hh = 0; hh < 24; hh++) {
      var col = mk("div", "position:relative;flex:1;height:100%;display:flex;flex-direction:column;justify-content:flex-end;align-items:center;cursor:pointer");
      var totalPct = (totals[hh] / scaleMax) * 100;
      var upPct = totals[hh] ? totalPct * (ups[hh] / totals[hh]) : 0;
      var dnPct = totalPct - upPct;
      var dnBar = mk("div", "width:56%;max-width:24px;background:#7bc96f");
      if (dnPct > 0) { dnBar.style.height = dnPct + "%"; dnBar.style.borderRadius = "2px 2px 0 0"; }
      var upBar = mk("div", "width:56%;max-width:24px;background:#3b82f6");
      if (upPct > 0) { upBar.style.height = upPct + "%"; upBar.style.borderRadius = dnPct > 0 ? "0" : "2px 2px 0 0"; }
      if (dnPct > 0) { col.appendChild(dnBar); }
      if (upPct > 0) { col.appendChild(upBar); }
      (function (idx, upv, dnv, el) {
        el.onmouseenter = function () {
          el.style.background = "rgba(255,255,255,.04)";
          tip.innerHTML = '<div style="color:#8b98a9">' + hourLabel(idx) + '</div>' +
            '<div>上传流量：' + fmtBytes(upv) + '</div>' +
            '<div>下载流量：' + fmtBytes(dnv) + '</div>';
          tip.style.display = "block";
          var left = el.offsetLeft + el.offsetWidth / 2 - 58;
          if (left < 0) { left = 0; }
          tip.style.left = left + "px";
          tip.style.top = "10px";
        };
        el.onmouseleave = function () {
          el.style.background = "";
          tip.style.display = "none";
        };
      })(hh, ups[hh], dns[hh], col);
      barsWrap.appendChild(col);
    }
    plot.appendChild(barsWrap);
    plot.appendChild(tip);

    flowRefs.xrow.innerHTML = "";
    for (var k = 0; k < 24; k++) {
      var xc = mk("div", "flex:1;position:relative");
      var xl = mk("span", "position:absolute;left:50%;top:10px;transform:translateX(-50%) rotate(-45deg);transform-origin:top center;font-size:11px;color:#8b98a9;white-space:nowrap", k + ":00");
      xc.appendChild(xl);
      flowRefs.xrow.appendChild(xc);
    }

    var days = [];
    ips.forEach(function (ip) {
      Object.keys((agg.daily[ip] || {})).forEach(function (d) { if (days.indexOf(d) < 0) { days.push(d); } });
    });
    if (days.indexOf(agg.today) < 0) { days.push(agg.today); }
    days.sort();
    var last7 = days.slice(-7);
    var maxD = Math.max.apply(null, last7.map(sumDay)) || 1;
    flowRefs.dchart.innerHTML = "";
    last7.forEach(function (d) {
      var col = mk("div", "flex:1;display:flex;flex-direction:column;justify-content:flex-end;align-items:center;height:100%");
      var v = mk("div", "width:60%;max-width:34px;background:linear-gradient(180deg,#3b82f6,#1d4ed8);border-radius:3px 3px 0 0");
      v.style.height = Math.max(3, (sumDay(d) / maxD) * 100) + "%";
      v.title = d + " · " + fmtBytes(sumDay(d));
      col.appendChild(v);
      col.appendChild(mk("div", "color:#8b98a9;font-size:10px;margin-top:6px", d.slice(5)));
      flowRefs.dchart.appendChild(col);
    });

    var table = mk("table", "width:100%;border-collapse:collapse;font-size:12px");
    var htr = mk("tr");
    ["终端", "今日", "近 7 天", "日均", "高峰时段"].forEach(function (t) {
      htr.appendChild(mk("th", "text-align:left;padding:10px 12px;color:#8b98a9;font-weight:500;border-bottom:1px solid #1f2a37", t));
    });
    table.appendChild(htr);
    var rows = agg.devices.map(function (ip) {
      var t7 = last7.reduce(function (a, d) { return a + ((agg.daily[ip] || {})[d] || 0); }, 0);
      var tToday = (agg.daily[ip] || {})[agg.today] || 0;
      var ph = 0, pv = -1;
      (agg.hourly[ip] || []).forEach(function (v, i) { if (v > pv) { pv = v; ph = i; } });
      return { ip: ip, today: tToday, week: t7, avg: last7.length ? t7 / last7.length : 0, peak: pv > 0 ? hourLabel(ph) : "-" };
    }).filter(function (r) { return r.week > 0; }).sort(function (a, b) { return b.week - a.week; }).slice(0, 12);

    rows.forEach(function (r) {
      var tr = mk("tr");
      tr.appendChild(mk("td", "padding:8px 12px;border-bottom:1px solid #1a2432;color:#e6edf3", clientName(r.ip)));
      tr.appendChild(mk("td", "padding:8px 12px;border-bottom:1px solid #1a2432;color:#60a5fa", fmtBytes(r.today)));
      tr.appendChild(mk("td", "padding:8px 12px;border-bottom:1px solid #1a2432", fmtBytes(r.week)));
      tr.appendChild(mk("td", "padding:8px 12px;border-bottom:1px solid #1a2432;color:#8b98a9", fmtBytes(r.avg)));
      tr.appendChild(mk("td", "padding:8px 12px;border-bottom:1px solid #1a2432;color:#f59e0b", r.peak));
      table.appendChild(tr);
    });
    flowRefs.table.innerHTML = "";
    flowRefs.table.appendChild(table);
  }

  // ---------- audit (browsing records) ----------
  var auditRows = [], auditRefs = null;
  var auditFilters = { ip: "", q: "", range: "24", status: "all" };

  function renderAudit() {
    bodyEl.innerHTML = "";
    var bar = mk("div", "display:flex;gap:8px;align-items:center;flex-wrap:wrap;margin-bottom:10px");

    var selIp = mk("select", "padding:7px 10px;border:1px solid #d9d9d9;border-radius:6px;font-size:13px");
    var opAll = mk("option", "", "全部设备");
    opAll.value = "";
    selIp.appendChild(opAll);
    clients.forEach(function (c) {
      var o = mk("option", "", (c.remark || c.host || c.ip) + " (" + c.ip + ")");
      o.value = c.ip;
      if (auditFilters.ip === c.ip) { o.selected = true; }
      selIp.appendChild(o);
    });
    selIp.onchange = function () { auditFilters.ip = selIp.value; loadAudit(true); };

    var kw = mk("input", "padding:7px 10px;border:1px solid #d9d9d9;border-radius:6px;font-size:13px;width:180px");
    kw.placeholder = "域名关键词，如 jd.com";
    kw.value = auditFilters.q;
    kw.oninput = function () { auditFilters.q = kw.value; };
    kw.onkeydown = function (e) { if (e.key === "Enter") { loadAudit(true); } };

    var selRange = mk("select", "padding:7px 10px;border:1px solid #d9d9d9;border-radius:6px;font-size:13px");
    [["1", "最近 1 小时"], ["24", "最近 24 小时"], ["168", "最近 7 天"], ["0", "全部"]].forEach(function (x) {
      var o = mk("option", "", x[1]);
      o.value = x[0];
      if (auditFilters.range === x[0]) { o.selected = true; }
      selRange.appendChild(o);
    });
    selRange.onchange = function () { auditFilters.range = selRange.value; loadAudit(true); };

    var selStatus = mk("select", "padding:7px 10px;border:1px solid #d9d9d9;border-radius:6px;font-size:13px");
    [["all", "全部结果"], ["blocked", "仅拦截"], ["allowed", "仅放行"]].forEach(function (x) {
      var o = mk("option", "", x[1]);
      o.value = x[0];
      if (auditFilters.status === x[0]) { o.selected = true; }
      selStatus.appendChild(o);
    });
    selStatus.onchange = function () { auditFilters.status = selStatus.value; loadAudit(true); };

    bar.appendChild(selIp);
    bar.appendChild(kw);
    bar.appendChild(selRange);
    bar.appendChild(selStatus);
    bar.appendChild(btn("🔍 查询", "#1677ff", function () { loadAudit(true); }));
    bar.appendChild(btn("⬇ 导出 CSV", "#52c41a", function () { exportAudit(); }));
    bodyEl.appendChild(bar);

    var summary = mk("div", "color:#666;font-size:12px;margin-bottom:10px", "准备查询…");
    var riskBox = mk("div", "display:flex;gap:10px;flex-wrap:wrap;margin-bottom:10px");
    var tableBox = mk("div", "");
    bodyEl.appendChild(summary);
    bodyEl.appendChild(riskBox);
    bodyEl.appendChild(tableBox);
    auditRefs = { summary: summary, risk: riskBox, table: tableBox, selIp: selIp };

    loadAudit(false);
  }

  function auditTime(e) {
    var t = e.time || "";
    var d = new Date(t);
    return isNaN(d.getTime()) ? 0 : d.getTime();
  }
  function isBlocked(e) {
    if ((e.reason || "").indexOf("Filtered") === 0) { return true; }
    return !!(e.rules && e.rules.length);
  }

  function loadAudit(showLoading) {
    if (!auditRefs) { return; }
    auditRefs.summary.textContent = "查询中…";
    var url = API_ACT + "?limit=1200";
    if (auditFilters.ip) { url += "&ip=" + encodeURIComponent(auditFilters.ip); }
    if (auditFilters.q) { url += "&q=" + encodeURIComponent(auditFilters.q); }
    fetch(url, { headers: { "Authorization": token() }, cache: "no-store" })
      .then(function (r) { return r.json(); })
      .then(function (d) {
        if (!d || !Array.isArray(d.data)) {
          auditRefs.summary.textContent = "接口返回异常：" + JSON.stringify(d).slice(0, 120);
          return;
        }
        var rows = d.data;
        var cutoff = 0;
        if (auditFilters.range !== "0") {
          cutoff = Date.now() - parseInt(auditFilters.range, 10) * 3600 * 1000;
        }
        auditRows = rows.filter(function (e) {
          if (cutoff && auditTime(e) < cutoff) { return false; }
          var blk = isBlocked(e);
          if (auditFilters.status === "blocked" && !blk) { return false; }
          if (auditFilters.status === "allowed" && blk) { return false; }
          return true;
        });
        renderAuditResult();
      })
      .catch(function (e) {
        if (auditRefs) { auditRefs.summary.textContent = "请求失败：" + e; auditRefs.summary.style.color = "#f5222d"; }
      });
  }

  function renderAuditResult() {
    if (!auditRefs) { return; }
    var rows = auditRows;
    var blockedN = 0;
    var devices = {};
    rows.forEach(function (e) {
      if (isBlocked(e)) { blockedN++; }
      devices[e.client] = 1;
    });
    auditRefs.summary.style.color = "#666";
    var f = [];
    if (auditFilters.ip) { f.push("设备 " + clientName(auditFilters.ip)); }
    if (auditFilters.q) { f.push("关键词 " + auditFilters.q); }
    f.push(auditFilters.range === "0" ? "全部时间" : ("最近 " + auditFilters.range + " 小时"));
    if (auditFilters.status !== "all") { f.push(auditFilters.status === "blocked" ? "仅拦截" : "仅放行"); }
    auditRefs.summary.textContent = "共 " + rows.length + " 条记录 · 拦截 " + blockedN + " 条 · 涉及 " + Object.keys(devices).length + " 台设备 ｜ 当前筛选：" + f.join(" · ");

    var freq = {}, blockedDom = {}, risky = {};
    var RISKY = /(porn|xxx|adult|casino|bet|gambl|torrent|bypass)/i;
    rows.forEach(function (e) {
      var n = (e.question && e.question.name) || "";
      if (!n) { return; }
      freq[n] = (freq[n] || 0) + 1;
      if (isBlocked(e)) { blockedDom[n] = (blockedDom[n] || 0) + 1; }
      if (RISKY.test(n)) { risky[n] = (risky[n] || 0) + 1; }
    });
    var highFreq = {};
    Object.keys(freq).forEach(function (k) { if (freq[k] >= 20) { highFreq[k] = freq[k]; } });

    auditRefs.risk.innerHTML = "";
    function panel(title, obj, color) {
      var c = mk("div", "flex:1 1 240px;background:#fff;border-radius:8px;padding:10px 12px");
      c.appendChild(mk("div", "font-weight:600;font-size:13px;color:" + color + ";margin-bottom:6px", title));
      var keys = Object.keys(obj).sort(function (x, y) { return obj[y] - obj[x]; }).slice(0, 5);
      if (!keys.length) { c.appendChild(mk("div", "color:#bbb;font-size:12px", "无")); }
      keys.forEach(function (k) {
        var line = mk("div", "display:flex;justify-content:space-between;font-size:12px;padding:2px 0;color:#444");
        line.appendChild(mk("span", "overflow:hidden;text-overflow:ellipsis;white-space:nowrap;max-width:180px", k));
        line.appendChild(mk("span", "color:#999", obj[k] + " 次"));
        c.appendChild(line);
      });
      return c;
    }
    auditRefs.risk.appendChild(panel("拦截最多的域名", blockedDom, "#f5222d"));
    auditRefs.risk.appendChild(panel("高频访问（≥20 次）", highFreq, "#fa8c16"));
    auditRefs.risk.appendChild(panel("敏感/风险关键词", risky, "#722ed1"));

    var table = mk("table", "width:100%;border-collapse:collapse;font-size:12px;background:#fff;border-radius:8px");
    var htr = mk("tr");
    ["时间", "设备", "域名", "应用", "结果", "响应"].forEach(function (t) {
      htr.appendChild(mk("th", "text-align:left;padding:8px 10px;color:#999;font-weight:normal;border-bottom:1px solid #eee", t));
    });
    table.appendChild(htr);

    function appOf(name) {
      for (var i = 0; i < apps.length; i++) {
        for (var j = 0; j < apps[i].domains.length; j++) {
          var dm = apps[i].domains[j];
          if (name === dm || name.slice(-(dm.length + 1)) === "." + dm) { return apps[i].name; }
        }
      }
      return "";
    }

    auditRefs.table.innerHTML = "";
    if (!rows.length) {
      auditRefs.table.appendChild(mk("div", "color:#999;font-size:13px;background:#fff;border-radius:8px;padding:16px", "没有符合条件的记录，试试放宽时间范围或清空关键词。"));
      return;
    }
    rows.slice(0, 300).forEach(function (e) {
      var n = (e.question && e.question.name) || "";
      var blk = isBlocked(e);
      var tr = mk("tr");
      tr.appendChild(mk("td", "padding:6px 10px;border-bottom:1px solid #f7f7f7;color:#999;white-space:nowrap", (e.time || "").replace("T", " ").slice(0, 19)));
      var tdDev = mk("td", "padding:6px 10px;border-bottom:1px solid #f7f7f7;color:#1677ff;cursor:pointer", clientName(e.client));
      tdDev.title = "点击只看这台设备";
      tdDev.onclick = function () {
        auditFilters.ip = e.client;
        if (auditRefs && auditRefs.selIp) { auditRefs.selIp.value = e.client; }
        loadAudit(true);
      };
      tr.appendChild(tdDev);
      tr.appendChild(mk("td", "padding:6px 10px;border-bottom:1px solid #f7f7f7;max-width:280px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap", n));
      tr.appendChild(mk("td", "padding:6px 10px;border-bottom:1px solid #f7f7f7;color:#1677ff", appOf(n)));
      var st = mk("td", "padding:6px 10px;border-bottom:1px solid #f7f7f7");
      st.appendChild(mk("span", "padding:1px 8px;border-radius:10px;font-size:11px;background:" + (blk ? "#fff1f0" : "#f6ffed") + ";color:" + (blk ? "#f5222d" : "#52c41a"), blk ? "拦截" : "放行"));
      tr.appendChild(st);
      var ans = (e.answer || []).filter(function (x) { return x.type === "A"; }).map(function (x) { return x.value; }).slice(0, 2).join(", ");
      tr.appendChild(mk("td", "padding:6px 10px;border-bottom:1px solid #f7f7f7;color:#999", ans || "-"));
      table.appendChild(tr);
    });
    auditRefs.table.appendChild(table);
    if (rows.length > 300) {
      auditRefs.table.appendChild(mk("div", "color:#999;font-size:12px;margin-top:8px", "仅显示前 300 条，请用筛选缩小范围"));
    }
  }

  function exportAudit() {
    var lines = ["时间,设备,域名,应用,结果,响应"];
    auditRows.slice(0, 2000).forEach(function (e) {
      var n = ((e.question && e.question.name) || "").replace(/,/g, " ");
      var blk = isBlocked(e) ? "拦截" : "放行";
      var ans = (e.answer || []).filter(function (x) { return x.type === "A"; }).map(function (x) { return x.value; }).join(" ");
      lines.push([(e.time || "").replace("T", " ").slice(0, 19), e.client || "", n, "", blk, ans].join(","));
    });
    var blob = new Blob(["\ufeff" + lines.join("\n")], { type: "text/csv;charset=utf-8" });
    var a = document.createElement("a");
    a.href = URL.createObjectURL(blob);
    a.download = "browse-log-" + new Date().toISOString().slice(0, 10) + ".csv";
    document.body.appendChild(a);
    a.click();
    document.body.removeChild(a);
  }

  // ---------- rules / policies ----------
  var API_POLICY = "http://" + H + ":9002/cgi-bin/policy";

  function xqAppName(name) {
    for (var i = 0; i < apps.length; i++) {
      for (var j = 0; j < apps[i].domains.length; j++) {
        var dm = apps[i].domains[j];
        if (name === dm || name.slice(-(dm.length + 1)) === "." + dm) { return apps[i].name; }
      }
    }
    return "";
  }

  function clientName(ip) {
    var c = null;
    for (var i = 0; i < clients.length; i++) { if (clients[i].ip === ip) { c = clients[i]; break; } }
    return c ? (c.remark || c.host || ip) : ip;
  }

  function xqAppMeta() {
    var m = {};
    apps.forEach(function (a) { m[a.id] = a; });
    return m;
  }

  function xqRuleMode(p) {
    if (p.users === "ALL") { return "所有终端"; }
    var ips = (p.users || "").split(",").filter(Boolean);
    var names = ips.map(function (ip) { return clientName(ip); });
    if (names.length === 1) { return "单个用户: " + names[0]; }
    return "多用户: " + names.slice(0, 2).join("、") + (names.length > 2 ? " 等 " + names.length + " 台" : "");
  }

  function xqRuleDays(p) {
    if (p.days === "ALL") { return "日,一,二,三,四,五,六"; }
    var map = ["日", "一", "二", "三", "四", "五", "六"];
    return (p.days || "").split(",").filter(Boolean).map(function (d) { return map[parseInt(d, 10)] || ""; }).join(",");
  }

  function xqRuleApps(p) {
    var meta = xqAppMeta();
    var cnt = {}, unknown = 0;
    (p.apps || "").split(",").filter(Boolean).forEach(function (key) {
      var a = meta[key];
      if (a) { cnt[a.cat] = (cnt[a.cat] || 0) + 1; }
      else { unknown++; }
    });
    var parts = Object.keys(cnt).map(function (k) { return k + "<span style='color:#8b98a9'>(" + cnt[k] + ")</span>"; });
    if (unknown) { parts.push("其他<span style='color:#8b98a9'>(" + unknown + ")</span>"); }
    if (!parts.length) {
      var n = (p.sites || "").split(",").filter(Boolean).length;
      return n ? "网站限制 <span style='color:#8b98a9'>(" + n + ")</span>" : "-";
    }
    return parts.join("、");
  }

  function renderRules() {
    bodyEl.innerHTML = "";

    var head = mk("div", "display:flex;justify-content:space-between;align-items:center;margin-bottom:14px");
    head.appendChild(mk("div", "font-size:15px;font-weight:600;color:#e6edf3", "过滤规则"));
    head.appendChild(btn("添加规则", "#2563eb", function () { openPolicyEditor(null); }, false, true));
    bodyEl.appendChild(head);

    var tabs = mk("div", "display:flex;gap:6px;margin-bottom:14px");
    ["过滤规则", "用户白名单", "高级设置"].forEach(function (t, i) {
      tabs.appendChild(mk("div", "padding:6px 14px;border-radius:4px;font-size:13px;cursor:default;background:" + (i === 0 ? "#16202c" : "transparent") + ";color:" + (i === 0 ? "#e6edf3" : "#8b98a9") + ";border:1px solid " + (i === 0 ? "#24313f" : "transparent"), t));
    });
    bodyEl.appendChild(tabs);

    fetch(API_POLICY + "?action=list", { headers: { "Authorization": token() } })
      .then(function (r) { return r.json(); })
      .then(function (list) {
        var wrap = mk("div", "background:#121821;border:1px solid #1f2a37;border-radius:8px;overflow:auto");
        var table = mk("table", "width:100%;border-collapse:collapse;font-size:12.5px;min-width:1100px");
        var htr = mk("tr");
        ["名称", "模式", "时间规则", "应用", "状态", "操作"].forEach(function (t) {
          htr.appendChild(mk("th", "text-align:left;padding:11px 14px;color:#8b98a9;font-weight:500;border-bottom:1px solid #1f2a37;white-space:nowrap", t));
        });
        table.appendChild(htr);

        if (!Array.isArray(list) || !list.length) {
          var empty = mk("div", "color:#8b98a9;font-size:13px;padding:22px 16px", "还没有规则。点右上角「添加规则」创建第一条。");
          wrap.appendChild(empty);
          bodyEl.appendChild(wrap);
          return;
        }

        list.forEach(function (p) {
          var tr = mk("tr");

          tr.appendChild(mk("td", "padding:12px 14px;border-bottom:1px solid #1a2432;color:#e6edf3;font-weight:500;white-space:nowrap", p.name));

          tr.appendChild(mk("td", "padding:12px 14px;border-bottom:1px solid #1a2432;color:#cbd5e1;white-space:nowrap", xqRuleMode(p)));

          var tdTime = mk("td", "padding:12px 14px;border-bottom:1px solid #1a2432;color:#cbd5e1;white-space:nowrap");
          tdTime.appendChild(mk("span", "", xqRuleDays(p) + " " + (p.windows || "-")));
          var dots = mk("span", "display:inline-block;margin-left:8px;padding:0 6px;border:1px solid #24313f;border-radius:4px;color:#8b98a9;cursor:pointer;font-size:11px", "…");
          dots.title = "查看时间规则";
          dots.onclick = function () { xqTimeGrid(p); };
          tdTime.appendChild(dots);
          tr.appendChild(tdTime);

          var tdApps = mk("td", "padding:12px 14px;border-bottom:1px solid #1a2432;color:#cbd5e1");
          tdApps.innerHTML = xqRuleApps(p);
          tr.appendChild(tdApps);

          var enabled = !!(p.windows && p.windows.length);
          tr.appendChild(mk("td", "padding:12px 14px;border-bottom:1px solid #1a2432;color:" + (enabled ? "#8b98a9" : "#f87171"), enabled ? "已启用" : "已禁用"));

          var ops = mk("td", "padding:10px 14px;border-bottom:1px solid #1a2432;white-space:nowrap");
          ops.appendChild(btn("编辑", "#2563eb", function () { openPolicyEditor(p); }, false, true));
          ops.appendChild(btn("删除", "#ef4444", function () {
            if (!confirm("删除规则「" + p.name + "」？")) { return; }
            fetch(API_POLICY + "?action=del&id=" + encodeURIComponent(p.id), { method: "POST", headers: { "Authorization": token() } })
              .then(function () { renderRules(); });
          }, false, true));
          tr.appendChild(ops);

          table.appendChild(tr);
        });
        wrap.appendChild(table);
        bodyEl.appendChild(wrap);
      })
      .catch(function () {
        bodyEl.appendChild(mk("div", "color:#f87171;font-size:13px", "加载规则失败"));
      });
  }

  function xqTimeGrid(p) {
    var map = ["日", "一", "二", "三", "四", "五", "六"];
    var selDays = p.days === "ALL" ? [0, 1, 2, 3, 4, 5, 6] : (p.days || "").split(",").map(Number);
    var wins = (p.windows || "").split(";").filter(Boolean).map(function (w) {
      var q = w.split("-"); return { s: q[0] || "00:00", e: q[1] || "23:59" };
    });
    function on(h) {
      for (var i = 0; i < wins.length; i++) {
        var s = parseInt(wins[i].s.split(":")[0], 10), e = parseInt(wins[i].e.split(":")[0], 10);
        if (s <= e) { if (h >= s && h <= e) { return true; } }
        else { if (h >= s || h <= e) { return true; } }
      }
      return false;
    }
    var mask = mk("div", "position:fixed;left:0;top:0;right:0;bottom:0;background:rgba(0,0,0,.55);z-index:10002;display:flex;align-items:center;justify-content:center");
    var box = mk("div", "background:#121821;border:1px solid #2a3746;border-radius:8px;padding:14px 16px;box-shadow:0 16px 48px rgba(0,0,0,.6)");
    var hd = mk("div", "display:flex;justify-content:space-between;align-items:center;margin-bottom:10px");
    hd.appendChild(mk("div", "font-size:14px;font-weight:600;color:#e6edf3", "时间规则"));
    var x = mk("span", "color:#8b98a9;cursor:pointer;font-size:16px;line-height:1", "×");
    x.onclick = function () { document.body.removeChild(mask); };
    hd.appendChild(x);
    box.appendChild(hd);

    var grid = mk("div", "display:grid;grid-template-columns:52px repeat(7,42px);gap:2px");
    grid.appendChild(mk("div", "", ""));
    for (var d = 0; d < 7; d++) {
      grid.appendChild(mk("div", "text-align:center;color:#8b98a9;font-size:11px;padding-bottom:2px", map[d]));
    }
    for (var h = 0; h < 24; h++) {
      grid.appendChild(mk("div", "color:#8b98a9;font-size:10px;text-align:right;padding-right:6px;line-height:16px", (h < 10 ? "0" + h : h) + ":00"));
      for (var dd = 0; dd < 7; dd++) {
        var active = selDays.indexOf(dd) >= 0 && on(h);
        grid.appendChild(mk("div", "height:16px;border-radius:2px;background:" + (active ? "#f59e0b" : "#1f2a37"), active ? "" : ";opacity:.55"));
      }
    }
    var scroller = mk("div", "max-height:60vh;overflow:auto");
    scroller.appendChild(grid);
    box.appendChild(scroller);
    mask.appendChild(box);
    document.body.appendChild(mask);
  }

  function openPolicyEditor(policy) {
    var selUsers = {};      // ip or ALL
    var selApps = {};       // app id
    var windows = [{ s: "22:00", e: "07:00" }];
    var days = [0, 1, 2, 3, 4, 5, 6];
    var ptype = policy && policy.action === "net" ? "net" : "app";

    if (policy) {
      if (policy.users === "ALL") { selUsers.ALL = 1; }
      else { policy.users.split(",").filter(Boolean).forEach(function (ip) { selUsers[ip] = 1; }); }
      policy.apps.split(",").filter(Boolean).forEach(function (id) { selApps[id] = 1; });
      windows = policy.windows.split(";").filter(Boolean).map(function (w) { var q = w.split("-"); return { s: q[0], e: q[1] }; });
      days = policy.days === "ALL" ? [0, 1, 2, 3, 4, 5, 6] : policy.days.split(",").map(Number);
    }

    var modal = mk("div", "position:fixed;left:0;top:0;right:0;bottom:0;background:rgba(0,0,0,.45);z-index:10001;display:flex;align-items:center;justify-content:center");
    var box = mk("div", "background:#fff;border-radius:10px;width:min(900px,94vw);max-height:90vh;display:flex;flex-direction:column;padding:16px 18px;box-sizing:border-box");
    var head = mk("div", "display:flex;justify-content:space-between;align-items:center;margin-bottom:10px");
    head.appendChild(mk("div", "font-size:16px;font-weight:600", policy ? "编辑策略" : "新建策略"));
    var close = btn("关闭", "#999", function () { document.body.removeChild(modal); }, true);
    head.appendChild(close);
    box.appendChild(head);

    var scroll = mk("div", "overflow:auto;flex:1;padding-right:4px");
    box.appendChild(scroll);

    // name
    var r1 = mk("div", "margin-bottom:10px");
    r1.appendChild(mk("div", "color:#666;font-size:13px;margin-bottom:4px", "策略名称"));
    var nameIn = mk("input", "width:100%;padding:8px 10px;border:1px solid #d9d9d9;border-radius:6px;font-size:13px");
    nameIn.value = policy ? policy.name : "";
    nameIn.placeholder = "例如：孩子晚上禁用抖音";
    r1.appendChild(nameIn);
    scroll.appendChild(r1);

    // type
    var r2 = mk("div", "margin-bottom:10px");
    r2.appendChild(mk("div", "color:#666;font-size:13px;margin-bottom:4px", "策略类型"));
    var selType = mk("select", "padding:7px 10px;border:1px solid #d9d9d9;border-radius:6px;font-size:13px");
    [["app", "应用 / 网站限制"], ["net", "完全禁止上网"]].forEach(function (o) {
      var op = mk("option", "", o[1]); op.value = o[0]; if (o[0] === ptype) { op.selected = true; } selType.appendChild(op);
    });
    r2.appendChild(selType);
    scroll.appendChild(r2);

    // users
    var r3 = mk("div", "margin-bottom:10px");
    r3.appendChild(mk("div", "color:#666;font-size:13px;margin-bottom:6px", "目标用户（可多选）"));
    var usersBox = mk("div", "display:flex;flex-wrap:wrap;gap:8px;max-height:120px;overflow:auto;border:1px solid #f0f0f0;border-radius:6px;padding:8px");
    function userChk(ip, label) {
      var lab = mk("label", "display:flex;align-items:center;gap:4px;font-size:12px;color:#333;background:#f7f9fc;border-radius:4px;padding:3px 8px;cursor:pointer");
      var cb = mk("input", "");
      cb.type = "checkbox";
      cb.checked = !!selUsers[ip];
      cb.onchange = function () { if (cb.checked) { selUsers[ip] = 1; } else { delete selUsers[ip]; } };
      lab.appendChild(cb);
      lab.appendChild(mk("span", "", label));
      return lab;
    }
    usersBox.appendChild(userChk("ALL", "全网络设备"));
    clients.forEach(function (c) { usersBox.appendChild(userChk(c.ip, (c.remark || c.host || c.ip) + " (" + c.ip + ")")); });
    r3.appendChild(usersBox);
    scroll.appendChild(r3);

    // apps
    var r4 = mk("div", "margin-bottom:10px");
    r4.appendChild(mk("div", "color:#666;font-size:13px;margin-bottom:6px", "应用 / 分类（可多选，选中分类等于选中该类全部应用）"));
    var catBox = mk("div", "display:flex;flex-wrap:wrap;gap:6px;margin-bottom:8px");
    var appBox = mk("div", "display:flex;flex-wrap:wrap;gap:6px;max-height:180px;overflow:auto;border:1px solid #f0f0f0;border-radius:6px;padding:8px");
    var appCount = mk("span", "color:#999;font-size:12px;margin-left:8px", "");
    var cats = [];
    apps.forEach(function (a) { if (cats.indexOf(a.cat) < 0) { cats.push(a.cat); } });
    function appChk(a) {
      var lab = mk("label", "display:flex;align-items:center;gap:4px;font-size:12px;background:#f7f9fc;border-radius:4px;padding:3px 8px;cursor:pointer");
      var cb = mk("input", "");
      cb.type = "checkbox";
      cb.checked = !!selApps[a.id];
      cb.onchange = function () { if (cb.checked) { selApps[a.id] = 1; } else { delete selApps[a.id]; } updateCount(); };
      lab.appendChild(cb);
      lab.appendChild(mk("span", "", a.name));
      lab.dataset.cat = a.cat;
      return lab;
    }
    function updateCount() {
      appCount.textContent = "已选 " + Object.keys(selApps).length + " 个应用";
    }
    var appLabels = [];
    cats.forEach(function (cat) {
      var chip = btn(cat, "#999", function () {
        var list = apps.filter(function (a) { return a.cat === cat; });
        var allOn = list.every(function (a) { return selApps[a.id]; });
        list.forEach(function (a) { if (allOn) { delete selApps[a.id]; } else { selApps[a.id] = 1; } });
        appLabels.forEach(function (o) { if (o.cat === cat) { o.cb.checked = allOn ? false : true; } });
        updateCount();
      }, true);
      catBox.appendChild(chip);
    });
    apps.forEach(function (a) {
      var lab = appChk(a);
      appBox.appendChild(lab);
      appLabels.push({ cat: a.cat, cb: lab.querySelector("input") });
    });
    r4.appendChild(catBox);
    r4.appendChild(appBox);
    r4.appendChild(appCount);
    updateCount();
    scroll.appendChild(r4);

    // sites
    var r5 = mk("div", "margin-bottom:10px");
    r5.appendChild(mk("div", "color:#666;font-size:13px;margin-bottom:4px", "网站域名（逗号或换行分隔，可留空）"));
    var sitesIn = mk("textarea", "width:100%;height:60px;padding:8px 10px;border:1px solid #d9d9d9;border-radius:6px;font-size:13px;box-sizing:border-box");
    sitesIn.value = policy ? policy.sites.split(",").filter(Boolean).join(",") : "";
    r5.appendChild(sitesIn);
    scroll.appendChild(r5);

    // windows
    var r6 = mk("div", "margin-bottom:10px");
    r6.appendChild(mk("div", "color:#666;font-size:13px;margin-bottom:6px", "生效时段（可添加多个）"));
    var winBox = mk("div", "");
    function renderWindows() {
      winBox.innerHTML = "";
      windows.forEach(function (w, idx) {
        var line = mk("div", "display:flex;gap:8px;align-items:center;margin-bottom:6px");
        var s = mk("input", "width:90px;padding:6px 8px;border:1px solid #d9d9d9;border-radius:6px;font-size:13px");
        s.value = w.s; s.placeholder = "22:00";
        s.onchange = function () { w.s = s.value; };
        var e = mk("input", "width:90px;padding:6px 8px;border:1px solid #d9d9d9;border-radius:6px;font-size:13px");
        e.value = w.e; e.placeholder = "07:00";
        e.onchange = function () { w.e = e.value; };
        line.appendChild(mk("span", "color:#999;font-size:12px", "从"));
        line.appendChild(s);
        line.appendChild(mk("span", "color:#999;font-size:12px", "到"));
        line.appendChild(e);
        line.appendChild(btn("删除", "#999", function () { windows.splice(idx, 1); renderWindows(); }, true));
        winBox.appendChild(line);
      });
      winBox.appendChild(btn("➕ 添加时段", "#1677ff", function () { windows.push({ s: "08:00", e: "12:00" }); renderWindows(); }, true));
    }
    renderWindows();
    r6.appendChild(winBox);
    scroll.appendChild(r6);

    // days
    var r7 = mk("div", "margin-bottom:6px");
    r7.appendChild(mk("div", "color:#666;font-size:13px;margin-bottom:6px", "生效星期"));
    var dayBox = mk("div", "display:flex;gap:8px;flex-wrap:wrap");
    ["日", "一", "二", "三", "四", "五", "六"].forEach(function (dn, i) {
      var lab = mk("label", "display:flex;align-items:center;gap:4px;font-size:12px;background:#f7f9fc;border-radius:4px;padding:3px 8px;cursor:pointer");
      var cb = mk("input", "");
      cb.type = "checkbox";
      cb.checked = days.indexOf(i) >= 0;
      cb.onchange = function () {
        var k = days.indexOf(i);
        if (cb.checked && k < 0) { days.push(i); }
        if (!cb.checked && k >= 0) { days.splice(k, 1); }
      };
      lab.appendChild(cb);
      lab.appendChild(mk("span", "", "周" + dn));
      dayBox.appendChild(lab);
    });
    r7.appendChild(dayBox);
    scroll.appendChild(r7);

    var foot = mk("div", "margin-top:10px;text-align:right");
    var msg = mk("span", "color:#999;font-size:12px;margin-right:10px", "");
    var save = btn("保存策略", "#1677ff", function () {
      var name = nameIn.value.trim();
      if (!name) { msg.textContent = "请填写策略名称"; msg.style.color = "#f5222d"; return; }
      var us = Object.keys(selUsers);
      if (!us.length) { msg.textContent = "请选择至少一个用户"; msg.style.color = "#f5222d"; return; }
      var wstr = windows.filter(function (w) { return w.s && w.e; }).map(function (w) { return w.s + "-" + w.e; }).join(";");
      if (!wstr) { msg.textContent = "请至少设置一个时段"; msg.style.color = "#f5222d"; return; }
      var dstr = days.length === 7 ? "ALL" : days.join(",");
      var sites = sitesIn.value.split(/[\s,]+/).filter(Boolean).join(",");
      var payload = {
        action: "save",
        id: policy ? policy.id : "",
        name: name,
        users: us.join(","),
        apps: Object.keys(selApps).join(","),
        sites: sites,
        windows: wstr,
        days: dstr,
        type: selType.value
      };
      var qs = Object.keys(payload).map(function (k) { return k + "=" + encodeURIComponent(payload[k]); }).join("&");
      fetch(API_POLICY + "?" + qs, { method: "POST", headers: { "Authorization": token() } })
        .then(function (r) { return r.json(); })
        .then(function (r) {
          if (r.ok) { document.body.removeChild(modal); renderRules(); }
          else { msg.textContent = "保存失败：" + (r.msg || ""); msg.style.color = "#f5222d"; }
        });
    });
    foot.appendChild(msg);
    foot.appendChild(save);
    box.appendChild(foot);
    modal.appendChild(box);
    document.body.appendChild(modal);
  }

  // ---------- signatures ----------
  function appBlocked(a) { return rules.indexOf("||" + a.domains[0] + "^") >= 0; }
  var appsQuery = "";
  function renderApps() {
    bodyEl.innerHTML = "";
    var bar1 = mk("div", "display:flex;gap:10px;align-items:center;margin-bottom:14px;flex-wrap:wrap");
    var scan = btn("扫描在用应用", "#1677ff", function () {
      scan.disabled = true;
      scan.textContent = "扫描中…";
      agh("/control/querylog?limit=1500").then(function (d) {
        scanHits = {};
        ((d && d.data) || []).forEach(function (e) {
          var n = (e.question && e.question.name) || "";
          apps.forEach(function (a) {
            a.domains.forEach(function (d2) {
              if (n === d2 || n.slice(-(d2.length + 1)) === "." + d2) { scanHits[a.id] = (scanHits[a.id] || 0) + 1; }
            });
          });
        });
        renderApps();
      });
    }, false, true);
    var addBtn = btn("新增特征", "#22c55e", addSignature, false, true);
    var iconMsg = mk("span", "color:#8b98a9;font-size:12px;", "");
    var iconBtn = btn("手动补齐图标", "#f59e0b", function () { runIconSync(iconBtn, iconMsg); }, false, true);
    var autoBtn = btn("自动补齐：关", "#8b98a9", function () { toggleIconAuto(autoBtn); }, false, true);
    bar1.appendChild(scan);
    bar1.appendChild(addBtn);
    bar1.appendChild(iconBtn);
    bar1.appendChild(autoBtn);
    bar1.appendChild(iconMsg);
    api(API_ICONFETCH + "?action=status").then(function (s) {
      if (s && s.ok) {
        iconMsg.textContent = "图标 " + s.have + "/" + s.total + (s.auto ? " · 自动补齐已开启" : "");
        autoBtn.textContent = "自动补齐：" + (s.auto ? "开" : "关");
        try { autoBtn.style.setProperty("background", s.auto ? "#22c55e" : "#16202c", "important"); } catch (e) { }
      }
    }).catch(function () { });

    var q = mk("input", "padding:7px 12px;border:1px solid #24313f;border-radius:6px;background:#0e141c;color:#e6edf3;font-size:13px;width:220px;outline:none");
    q.placeholder = "搜索应用 / 域名 / 包名";
    q.value = appsQuery;
    var deb = null;
    q.oninput = function () {
      appsQuery = q.value;
      if (deb) { clearTimeout(deb); }
      deb = setTimeout(function () { renderApps(); }, 200);
    };
    bar1.appendChild(q);
    bar1.appendChild(mk("span", "color:#8b98a9;font-size:12px", "共 " + apps.length + " 个应用 · " + apps.filter(function (a) { return !a.builtin; }).length + " 条自定义"));
    bodyEl.appendChild(bar1);

    var needle = appsQuery.trim().toLowerCase();
    var list = apps.filter(function (a) {
      if (!needle) { return true; }
      if (a.name.toLowerCase().indexOf(needle) >= 0) { return true; }
      if ((a.pkg || "").toLowerCase().indexOf(needle) >= 0) { return true; }
      for (var i = 0; i < a.domains.length; i++) {
        if (a.domains[i].toLowerCase().indexOf(needle) >= 0) { return true; }
      }
      return false;
    });

    var groups = {};
    list.forEach(function (a) { (groups[a.cat] = groups[a.cat] || []).push(a); });
    var ORDER = ["聊天", "游戏", "视频", "购物", "音乐", "招聘", "下载", "常用网站", "生活", "金融", "工具"];
    var cats = Object.keys(groups).sort(function (x, y) {
      var ix = ORDER.indexOf(x), iy = ORDER.indexOf(y);
      if (ix < 0) { ix = 99; }
      if (iy < 0) { iy = 99; }
      return ix - iy;
    });
    if (!cats.length) {
      bodyEl.appendChild(mk("div", "color:#8b98a9;font-size:13px;padding:18px 4px", "没有匹配的应用"));
      return;
    }

    cats.forEach(function (cat) {
      var sec = mk("div", "margin-bottom:20px");
      var hd = mk("div", "display:flex;align-items:center;gap:8px;margin-bottom:10px");
      hd.appendChild(mk("div", "font-size:14px;font-weight:600;color:#e6edf3", cat));
      hd.appendChild(mk("div", "color:#8b98a9;font-size:12px", "(" + groups[cat].length + ")"));
      sec.appendChild(hd);

      var grid = mk("div", "display:grid;grid-template-columns:repeat(auto-fill,minmax(260px,1fr));gap:10px");
      groups[cat].forEach(function (a) {
        var c = mk("div", "background:#121821;border:1px solid #1f2a37;border-radius:8px;padding:12px 14px");
        var top = mk("div", "display:flex;justify-content:space-between;align-items:center");
        var nameWrap = mk("div", "display:flex;align-items:center;gap:8px;min-width:0");
        var ico = mk("img", "width:40px;height:40px;border-radius:6px;object-fit:contain;background:#0e141c;flex:none");
        ico.src = API_ICON + a.id + ".png";
        ico.loading = "lazy";
        ico.onerror = function () { this.style.display = "none"; };
        nameWrap.appendChild(ico);
        nameWrap.appendChild(mk("div", "font-weight:600;font-size:14px;color:#e6edf3;overflow:hidden;text-overflow:ellipsis;white-space:nowrap", a.name));
        top.appendChild(nameWrap);
        var blocked = appBlocked(a);
        top.appendChild(mk("span", "padding:1px 8px;border-radius:10px;font-size:11px;background:" + (blocked ? "#33151a" : "#14301f") + ";color:" + (blocked ? "#f87171" : "#22c55e"), blocked ? "已禁止" : "允许"));
        c.appendChild(top);
        c.appendChild(mk("div", "color:#8b98a9;font-size:11px;margin:6px 0 2px", "识别码：" + (a.pkg || "-")));
        var hasDom = a.domains && a.domains.length > 0;
        c.appendChild(mk("div", "color:#6b7a8d;font-size:11px", (hasDom ? (a.domains.length + " 个特征域名") : "无域名特征（仅收录）") + (scanHits[a.id] ? " · 近期 " + scanHits[a.id] + " 次" : "")));
        var ops = mk("div", "margin-top:10px");
        if (hasDom) {
          ops.appendChild(btn(blocked ? "放行" : "禁止", blocked ? "#22c55e" : "#ef4444", function () { toggleApp(a, !blocked); }, true, true));
        } else {
          ops.appendChild(mk("span", "color:#6b7a8d;font-size:11px", "缺少域名，暂不可拦截"));
        }
        if (!a.builtin) {
          ops.appendChild(btn("删除", "#8b98a9", function () {
            fetch(API_APPS + "?action=del&id=" + encodeURIComponent(a.id), { method: "POST", headers: { "Authorization": token() } })
              .then(function () { loadAll().then(renderApps); });
          }, true));
        }
        c.appendChild(ops);
        grid.appendChild(c);
      });
      sec.appendChild(grid);
      bodyEl.appendChild(sec);
    });
  }

  function runIconSync(btnEl, msgEl) {
    btnEl.disabled = true;
    btnEl.textContent = "补齐中…";
    var done = 0;
    function step() {
      api(API_ICONFETCH + "?action=batch&limit=20").then(function (r) {
        if (!r || !r.ok) {
          msgEl.textContent = "补齐失败";
          btnEl.disabled = false; btnEl.textContent = "手动补齐图标";
          return;
        }
        done += r.updated;
        msgEl.textContent = "已补 " + done + " 个 · 剩余 " + r.remaining + " · 图标 " + r.have + "/" + r.total;
        if (r.remaining > 0 && (r.updated + r.failed) > 0) {
          setTimeout(step, 400);
        } else {
          btnEl.disabled = false;
          btnEl.textContent = "手动补齐图标";
          loadAll().then(renderApps);
        }
      }).catch(function () {
        msgEl.textContent = "网络错误";
        btnEl.disabled = false; btnEl.textContent = "手动补齐图标";
      });
    }
    step();
  }

  function toggleIconAuto(btnEl) {
    api(API_ICONFETCH + "?action=status").then(function (s) {
      var on = s && s.auto ? 0 : 1;
      return api(API_ICONFETCH + "?action=auto&on=" + on);
    }).then(function (r) {
      var on = !!(r && r.auto);
      btnEl.textContent = "自动补齐：" + (on ? "开" : "关");
      try { btnEl.style.setProperty("background", on ? "#22c55e" : "#16202c", "important"); } catch (e) { }
    }).catch(function () { });
  }

  function saveRules(list) {
    return agh("/control/filtering/set_rules", { method: "POST", body: { rules: list } }).then(function (r) {
      if (r && r.ok === false) { throw new Error("保存失败"); }
      rules = list.slice();
      return r;
    });
  }

  function toggleApp(a, block) {
    var next = rules.slice();
    a.domains.forEach(function (d) {
      var rule = "||" + d + "^";
      var i = next.indexOf(rule);
      if (block && i < 0) { next.push(rule); }
      if (!block && i >= 0) { next.splice(i, 1); }
    });
    saveRules(next).then(renderApps);
  }
  function addSignature() {
    var name = prompt("应用名称（例：我的应用）：");
    if (!name) { return; }
    var pkg = prompt("识别码 / 包名（可留空）：") || "";
    var doms = prompt("特征域名，逗号分隔（例：a.com,b.com）：");
    if (!doms) { return; }
    fetch(API_APPS + "?action=add&name=" + encodeURIComponent(name) + "&pkg=" + encodeURIComponent(pkg) + "&domains=" + encodeURIComponent(doms), { method: "POST", headers: { "Authorization": token() } })
      .then(function () { loadAll().then(renderApps); });
  }

  // ---------- shell ----------
  function switchTab(tab) {
    currentTab = tab;
    if (flowTimer) { clearInterval(flowTimer); flowTimer = null; }
    if (boardTimer) { clearInterval(boardTimer); boardTimer = null; }
    if (boardExtraTimer) { clearInterval(boardExtraTimer); boardExtraTimer = null; }
    if (devLiveTimer) { clearInterval(devLiveTimer); devLiveTimer = null; }
    if (devAppTimer) { clearInterval(devAppTimer); devAppTimer = null; }
    if (boardLiveTimer) { clearInterval(boardLiveTimer); boardLiveTimer = null; }
    boardRefs = null;
    Object.keys(tabEls).forEach(function (k) {
      tabEls[k].className = "xq-tab" + (k === tab ? " active" : "");
    });
    if (tab === "board") { renderBoard(); }
    if (tab === "devices") { renderDevices(); }
    if (tab === "flow") { renderFlow(); }
    if (tab === "audit") { renderAudit(); }
    if (tab === "rules") { renderRules(); }
    if (tab === "apps") { renderApps(); }
  }

  function injectPanelCss() {
    if (document.getElementById("xq-beh-style")) { return; }
    var css = document.createElement("style");
    css.id = "xq-beh-style";
    css.textContent = [
      "#xq-behavior-panel{background:#f2f2f2 !important;padding:0 !important;}",
      "#xq-behavior-panel,#xq-behavior-panel *{font-family:'Helvetica Neue',Helvetica,Arial,sans-serif !important;}",
      "#xq-behavior-panel{font-size:13px;color:#333;}",
      ".xq-header{background:#fff;border-bottom:1px solid #ddd;padding:0 20px;height:52px;display:flex;align-items:center;justify-content:space-between;}",
      ".xq-header h1{font-size:16px;font-weight:600;margin:0;color:#333;letter-spacing:.5px;display:inline-block;vertical-align:middle;}",
      ".xq-header .sub{font-size:12px;color:#999;margin-left:10px;font-weight:400;vertical-align:middle;}",
      ".xq-tabs{background:#fff;border-bottom:1px solid #ddd;padding:0 20px;display:flex;gap:0;overflow-x:auto;}",
      ".xq-tab{padding:11px 18px;font-size:13px;color:#666;cursor:pointer;border-bottom:2px solid transparent;white-space:nowrap;}",
      ".xq-tab:hover{color:#1976d2;}",
      ".xq-tab.active{color:#1976d2;border-bottom-color:#1976d2;font-weight:600;}",
      ".xq-content{padding:16px 20px 40px;max-width:1500px;margin:0 auto;}",
      ".xq-content div[style*='background:#fff'],.xq-content div[style*='background: rgb(255, 255, 255)']{border:1px solid #ddd !important;border-radius:3px !important;box-shadow:none !important;}",
      ".xq-content div[style*='box-shadow']{box-shadow:none !important;border:1px solid #ddd !important;border-radius:3px !important;}",
      ".xq-content table{border:1px solid #ddd !important;border-radius:3px;overflow:hidden;}",
      ".xq-content th{background:#f7f7f7 !important;color:#555 !important;font-weight:600 !important;border-bottom:1px solid #ddd !important;font-size:12px !important;}",
      ".xq-content td{border-bottom:1px solid #eee !important;border-top:none !important;}",
      ".xq-content tr:last-child td{border-bottom:none !important;}",
      ".xq-content tr:hover td{background:#fafafa;}",
      ".xq-content button{border-radius:3px !important;box-shadow:none !important;font-size:12px !important;padding:4px 10px !important;transition:background .15s;}",
      ".xq-content button[style*='#1677ff']{background:#1976d2 !important;color:#fff !important;border-color:#1976d2 !important;}",
      ".xq-content button[style*='#f5222d']{background:#fff !important;color:#d15653 !important;border-color:#d15653 !important;}",
      ".xq-content button[style*='#52c41a']{background:#fff !important;color:#00ac59 !important;border-color:#00ac59 !important;}",
      ".xq-content [style*='color:#1677ff']{color:#1976d2 !important;}",
      ".xq-content [style*='background:#f7f9fc'],.xq-content [style*='background:#f0f2f5']{background:#f7f7f7 !important;}",
      ".xq-content select,.xq-content input[type=text],.xq-content input:not([type]){border:1px solid #ccc !important;border-radius:3px !important;padding:5px 8px !important;font-size:13px !important;background:#fff;}",
      ".xq-content select:focus,.xq-content input:focus{border-color:#1976d2 !important;outline:none;}",
      ".xq-close{background:#fff;border:1px solid #ccc;border-radius:3px;padding:5px 14px;cursor:pointer;font-size:13px;color:#333;}",
      ".xq-close:hover{background:#f5f5f5;}"
    ].join("\n");
    document.head.appendChild(css);
  }

  function buildPanel() {
    injectPanelCss();
    panel = mk("div", "position:fixed;left:0;top:0;right:0;bottom:0;z-index:9999;overflow:auto;display:none");
    panel.id = "xq-behavior-panel";

    var head = mk("div", "");
    head.className = "xq-header";
    var title = mk("div");
    var h1 = mk("h1", "", "行为管理");
    title.appendChild(h1);
    title.appendChild(mk("span", "sub", "终端 · 应用 · 网站 · 流量 · 审计"));
    head.appendChild(title);
    var close = mk("button", "", "关闭");
    close.className = "xq-close";
    close.onclick = function () {
      panel.style.display = "none";
      stopAll();
    };
    head.appendChild(close);
    panel.appendChild(head);

    var tabs = mk("div", "");
    tabs.className = "xq-tabs";
    [["board", "可视化看板"], ["devices", "终端管理"], ["flow", "流量统计"], ["audit", "上网记录"], ["rules", "规则添加"], ["apps", "特征库"]].forEach(function (t) {
      var el = mk("div", "", t[1]);
      el.className = "xq-tab";
      el.onclick = function () { switchTab(t[0]); };
      tabEls[t[0]] = el;
      tabs.appendChild(el);
    });
    panel.appendChild(tabs);

    bodyEl = mk("div", "");
    bodyEl.className = "xq-content";
    panel.appendChild(bodyEl);
    document.body.appendChild(panel);
  }

  function stopAll() {
    if (boardTimer) { clearInterval(boardTimer); boardTimer = null; }
    if (boardExtraTimer) { clearInterval(boardExtraTimer); boardExtraTimer = null; }
    if (flowTimer) { clearInterval(flowTimer); flowTimer = null; }
    if (devLiveTimer) { clearInterval(devLiveTimer); devLiveTimer = null; }
    if (devAppTimer) { clearInterval(devAppTimer); devAppTimer = null; }
    if (boardLiveTimer) { clearInterval(boardLiveTimer); boardLiveTimer = null; }
    boardRefs = null;
    flowRefs = null;
    devCellRefs = null;
    auditRefs = null;
    auditRows = [];
    if (bodyEl) { bodyEl.innerHTML = ""; }
  }

  document.addEventListener("xq:hide", function (e) {
    if (e && e.detail === "xq-behavior-panel") { stopAll(); }
  });

  setInterval(function () {
    if (!panel) { return; }
    var hidden = panel.style.display === "none" || !panel.isConnected;
    if (hidden && (boardTimer || boardExtraTimer || boardLiveTimer || devLiveTimer || devAppTimer || flowTimer)) { stopAll(); }
  }, 2000);

  function openPanel() {
    if (!panel) { buildPanel(); }
    panel.style.display = "block";
    bodyEl.innerHTML = "";
    bodyEl.appendChild(mk("div", "color:#999", "加载中…"));
    switchTab(currentTab);
    loadAll().then(function () { if (panel && panel.style.display !== "none") { switchTab(currentTab); } }).catch(function (e) { window.__xqErr = String(e && e.stack || e).slice(0, 300); });
  }

  function injectMenu() {
    if (document.getElementById("xq-behavior-menu")) { return; }
    var ul = document.querySelector(".ant-layout-sider .ant-menu") || document.querySelector(".ant-menu");
    if (!ul) { return; }
    var collapsed = ul.className.indexOf("ant-menu-inline-collapsed") >= 0;
    var li = document.createElement("li");
    li.id = "xq-behavior-menu";
    li.className = "ant-menu-item";
    li.title = "行为管理";
    li.style.cssText = "display:flex;align-items:center;padding:0 16px;height:40px;line-height:40px;cursor:pointer;white-space:nowrap;overflow:hidden;border-radius:6px;margin:2px 8px";
    li.innerHTML = '<svg viewBox="0 0 24 24" width="15" height="15" fill="currentColor" style="margin-right:10px;vertical-align:-2px;flex:none"><path d="M12 2l7.6 3v6.1c0 4.9-3.2 9.2-7.6 10.9C7.6 20.3 4.4 16 4.4 11.1V5L12 2zm0 4.2L6.6 8.3v2.8c0 3.4 2.1 6.5 5.4 7.9 3.3-1.4 5.4-4.5 5.4-7.9V8.3L12 6.2z"/></svg><span class="xq-label">行为管理</span>';
    if (collapsed) { li.querySelector(".xq-label").style.display = "none"; }
    li.onclick = function (e) { e.preventDefault(); e.stopPropagation(); openPanel(); };
    ul.appendChild(li);
  }

  function loop() { injectMenu(); setTimeout(loop, 800); }
  if (document.readyState === "complete" || document.readyState === "interactive") { setTimeout(loop, 500); }
  else { document.addEventListener("DOMContentLoaded", function () { setTimeout(loop, 500); }); }
})();
