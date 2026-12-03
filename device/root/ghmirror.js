(function () {
  "use strict";
  if (window.__xqGhInit) { return; }
  window.__xqGhInit = true;

  var H = location.hostname;
  var API = "http://" + H + ":9002/cgi-bin/ghmirror";
  var panel = null, bodyEl = null, mirrors = [];

  function token() { try { return localStorage.getItem("token") || ""; } catch (e) { return ""; } }
  function mk(tag, css, text) {
    var e = document.createElement(tag);
    if (css) { e.style.cssText = css; }
    if (text !== undefined && text !== null) { e.textContent = text; }
    return e;
  }
  function btn(label, color, fn, filled) {
    var b = mk("button", "padding:6px 14px;border-radius:6px;font-size:12px;cursor:pointer;margin-right:8px;border:1px solid " + color + ";font-weight:500");
    b.style.setProperty("background", filled ? color : "#16202c", "important");
    b.style.setProperty("color", filled ? "#fff" : color, "important");
    b.textContent = label;
    b.onclick = fn;
    return b;
  }
  function api(qs) {
    var ctl = null, timer = null;
    try { ctl = new AbortController(); timer = setTimeout(function () { ctl.abort(); }, 60000); } catch (e) { }
    return fetch(API + qs, { headers: { "Authorization": token() }, cache: "no-store", signal: ctl ? ctl.signal : undefined })
      .then(function (r) { return r.json(); })
      .then(function (v) { if (timer) { clearTimeout(timer); } return v; }, function (e) { if (timer) { clearTimeout(timer); } throw e; });
  }
  function copyText(t) {
    try {
      if (navigator.clipboard && window.isSecureContext) { navigator.clipboard.writeText(t); return true; }
    } catch (e) { }
    var ta = document.createElement("textarea");
    ta.value = t; ta.style.position = "fixed"; ta.style.opacity = "0";
    document.body.appendChild(ta); ta.select();
    try { document.execCommand("copy"); } catch (e) { }
    document.body.removeChild(ta);
    return true;
  }

  function build() {
    panel = mk("div", "position:fixed;left:0;top:0;right:0;bottom:0;background:#0b0f14;z-index:9999;overflow:auto;display:none;font-family:inherit");
    panel.id = "xq-gh-panel";

    var head = mk("div", "display:flex;align-items:center;justify-content:space-between;padding:16px 24px;border-bottom:1px solid #1f2a37;background:#0e141c");
    head.appendChild(mk("div", "font-size:16px;font-weight:600;color:#e6edf3", "GitHub 加速镜像"));
    var close = btn("关闭", "#8b98a9", function () { panel.style.display = "none"; });
    head.appendChild(close);
    panel.appendChild(head);

    bodyEl = mk("div", "padding:20px 24px 40px");
    panel.appendChild(bodyEl);
    document.body.appendChild(panel);
  }

  function render() {
    bodyEl.innerHTML = "";

    var bar = mk("div", "display:flex;gap:8px;align-items:center;flex-wrap:wrap;margin-bottom:16px");
    var msg = mk("span", "color:#8b98a9;font-size:12px;margin-left:6px", "");
    bar.appendChild(btn("测试全部", "#3b82f6", function () {
      msg.textContent = "测速中…";
      api("?action=test").then(function (list) { mirrors = Array.isArray(list) ? list : mirrors; render(); }).catch(function () { msg.textContent = "测速失败"; });
    }, true));
    bar.appendChild(btn("自动更新源", "#22c55e", function () {
      msg.textContent = "正在爬取并验证镜像…";
      api("?action=update").then(function (list) { mirrors = Array.isArray(list) ? list : mirrors; render(); }).catch(function () { msg.textContent = "更新失败"; });
    }, true));
    bar.appendChild(btn("刷新", "#8b98a9", function () { load(); }));
    bar.appendChild(msg);
    bodyEl.appendChild(bar);

    var local = "http://" + H + ":9002/cgi-bin/ghfetch?u=";
    var lc = mk("div", "background:#121821;border:1px solid #22c55e;border-radius:8px;padding:14px 16px;margin-bottom:16px");
    lc.appendChild(mk("div", "font-size:13px;font-weight:600;color:#22c55e;margin-bottom:6px", "本地加速（手机可直接用，不依赖手机能否访问镜像站）"));
    lc.appendChild(mk("div", "color:#8b98a9;font-size:12px;margin-bottom:8px", "路由器代抓，局域网设备只需访问路由器：" + local + "<GitHub 链接>"));
    var lrow = mk("div", "display:flex;gap:8px;align-items:center");
    var lin = mk("input", "flex:1;min-width:0;padding:7px 10px;background:#0e141c;border:1px solid #24313f;border-radius:6px;color:#cbd5e1;font-size:12px;font-family:Consolas,monospace");
    lin.value = local + "https://github.com/user/repo/archive/refs/heads/main.zip";
    lin.readOnly = true;
    lrow.appendChild(lin);
    var lcp = mk("span", "color:#22c55e;cursor:pointer;font-size:12px;flex:none", "复制");
    lcp.onclick = function () { copyText(lin.value); lcp.textContent = "已复制"; setTimeout(function () { lcp.textContent = "复制"; }, 1200); };
    lrow.appendChild(lcp);
    lc.appendChild(lrow);
    bodyEl.appendChild(lc);

    var okN = mirrors.filter(function (m) { return m.ok; }).length;
    var stat = mk("div", "color:#8b98a9;font-size:12px;margin-bottom:10px", "共 " + mirrors.length + " 个镜像 · " + okN + " 个可用");
    bodyEl.appendChild(stat);

    var card = mk("div", "background:#121821;border:1px solid #1f2a37;border-radius:8px;overflow:hidden;margin-bottom:18px");
    var table = mk("table", "width:100%;border-collapse:collapse;font-size:13px");
    var htr = mk("tr");
    ["镜像地址", "状态", "延迟", "操作"].forEach(function (t) {
      htr.appendChild(mk("th", "text-align:left;padding:11px 14px;color:#8b98a9;font-weight:500;border-bottom:1px solid #1f2a37;font-size:12px", t));
    });
    table.appendChild(htr);

    var sorted = mirrors.slice().sort(function (a, b) {
      if (a.ok !== b.ok) { return a.ok ? -1 : 1; }
      return (a.ms || 0) - (b.ms || 0);
    });
    sorted.forEach(function (m) {
      var tr = mk("tr");
      var td = mk("td", "padding:11px 14px;border-bottom:1px solid #1a2432;color:#e6edf3;font-family:Consolas,monospace", m.url);
      tr.appendChild(td);
      tr.appendChild(mk("td", "padding:11px 14px;border-bottom:1px solid #1a2432;color:" + (m.ok ? "#22c55e" : "#f87171"), m.ok ? "可用" : "不可用"));
      tr.appendChild(mk("td", "padding:11px 14px;border-bottom:1px solid #1a2432;color:#8b98a9", m.ok ? (m.ms + " ms") : "-"));
      var ops = mk("td", "padding:11px 14px;border-bottom:1px solid #1a2432");
      var cp = mk("span", "color:#60a5fa;cursor:pointer;font-size:12px", "复制");
      cp.onclick = function () { copyText(m.url); cp.textContent = "已复制"; setTimeout(function () { cp.textContent = "复制"; }, 1200); };
      ops.appendChild(cp);
      var op = mk("span", "color:#8b98a9;cursor:pointer;font-size:12px;margin-left:12px", "打开");
      op.onclick = function () { window.open(m.url, "_blank"); };
      ops.appendChild(op);
      tr.appendChild(ops);
      table.appendChild(tr);
    });
    card.appendChild(table);
    bodyEl.appendChild(card);

    // URL 转换
    var conv = mk("div", "background:#121821;border:1px solid #1f2a37;border-radius:8px;padding:16px 18px;margin-bottom:18px");
    conv.appendChild(mk("div", "font-size:14px;font-weight:600;color:#e6edf3;margin-bottom:10px", "链接转换"));
    var row = mk("div", "display:flex;gap:8px;flex-wrap:wrap");
    var inp = mk("input", "flex:1;min-width:260px;padding:8px 12px;background:#0e141c;border:1px solid #24313f;border-radius:6px;color:#e6edf3;font-size:13px;outline:none");
    inp.placeholder = "粘贴 GitHub 链接，如 https://github.com/user/repo/archive/refs/heads/main.zip";
    row.appendChild(inp);
    row.appendChild(btn("转换", "#3b82f6", function () { doConvert(inp.value); }, true));
    conv.appendChild(row);

    var outBox = mk("div", "margin-top:12px");
    outBox.id = "xq-gh-out";
    if (window.__xqGhLastUrl) { doConvert(window.__xqGhLastUrl, true); }
    conv.appendChild(outBox);
    bodyEl.appendChild(conv);

    var tip = mk("div", "color:#6b7a8d;font-size:12px;line-height:1.9",
      "用法：把 GitHub 链接拼在镜像地址后面即可，例如 " +
      "https://ghproxy.net/https://github.com/user/repo/archive/refs/heads/main.zip。\n" +
      "git clone 同理：git clone <镜像>/https://github.com/user/repo.git。\n" +
      "镜像来自网络公开列表，可用性会变化，点「测试全部」可重新测速。");
    tip.style.whiteSpace = "pre-wrap";
    bodyEl.appendChild(tip);
  }

  function doConvert(input, silent) {
    var box = document.getElementById("xq-gh-out");
    if (!box) { return; }
    var raw = (input || "").trim();
    window.__xqGhLastUrl = raw;
    box.innerHTML = "";
    if (!raw) { return; }
    if (raw.indexOf("http") !== 0) { raw = "https://" + raw; }
    var ok = mirrors.filter(function (m) { return m.ok; }).sort(function (a, b) { return a.ms - b.ms; });
    if (!ok.length) { box.appendChild(mk("div", "color:#8b98a9;font-size:12px", "没有可用镜像")); return; }
    var localBase = "http://" + H + ":9002/cgi-bin/ghfetch?u=";
    var lline = mk("div", "display:flex;gap:8px;align-items:center;margin-bottom:8px");
    lline.appendChild(mk("span", "color:#22c55e;font-size:11px;width:150px;flex:none", "本地加速"));
    var lcode = mk("input", "flex:1;min-width:0;padding:6px 10px;background:#0e141c;border:1px solid #1f6f3f;border-radius:5px;color:#cbd5e1;font-size:12px;font-family:Consolas,monospace");
    lcode.value = localBase + raw; lcode.readOnly = true;
    lline.appendChild(lcode);
    var lc2 = mk("span", "color:#22c55e;cursor:pointer;font-size:12px;flex:none", "复制");
    lc2.onclick = function () { copyText(lcode.value); lc2.textContent = "已复制"; setTimeout(function () { lc2.textContent = "复制"; }, 1200); };
    lline.appendChild(lc2);
    box.appendChild(lline);

    ok.slice(0, 6).forEach(function (m) {
      var line = mk("div", "display:flex;gap:8px;align-items:center;margin-bottom:8px");
      line.appendChild(mk("span", "color:#8b98a9;font-size:11px;width:150px;flex:none", m.name));
      var u = m.url + "/" + raw;
      var code = mk("input", "flex:1;min-width:0;padding:6px 10px;background:#0e141c;border:1px solid #24313f;border-radius:5px;color:#cbd5e1;font-size:12px;font-family:Consolas,monospace");
      code.value = u; code.readOnly = true;
      line.appendChild(code);
      var cp = mk("span", "color:#60a5fa;cursor:pointer;font-size:12px;flex:none", "复制");
      cp.onclick = function () { copyText(u); cp.textContent = "已复制"; setTimeout(function () { cp.textContent = "复制"; }, 1200); };
      line.appendChild(cp);
      box.appendChild(line);
    });
  }

  function load() {
    if (!bodyEl) { return; }
    bodyEl.innerHTML = "";
    bodyEl.appendChild(mk("div", "color:#8b98a9;font-size:13px", "加载中…"));
    api("?action=list").then(function (list) { mirrors = Array.isArray(list) ? list : []; render(); })
      .catch(function () { bodyEl.innerHTML = ""; bodyEl.appendChild(mk("div", "color:#f87171;font-size:13px", "加载失败")); });
  }

  function open() {
    if (!panel) { build(); }
    panel.style.display = "block";
    load();
  }

  function injectMenu() {
    if (document.getElementById("xq-gh-menu")) { return; }
    var ul = document.querySelector(".ant-layout-sider .ant-menu") || document.querySelector(".ant-menu");
    if (!ul) { return; }
    var collapsed = ul.className.indexOf("ant-menu-inline-collapsed") >= 0;
    var li = document.createElement("li");
    li.id = "xq-gh-menu";
    li.className = "ant-menu-item";
    li.title = "GitHub 加速";
    li.style.cssText = "display:flex;align-items:center;padding:0 16px;height:40px;line-height:40px;cursor:pointer;white-space:nowrap;overflow:hidden;border-radius:6px;margin:2px 8px";
    li.innerHTML = '<svg viewBox="0 0 24 24" width="15" height="15" fill="currentColor" style="margin-right:10px;vertical-align:-2px;flex:none"><path d="M12 2a10 10 0 00-3.16 19.49c.5.09.68-.22.68-.48v-1.7c-2.78.6-3.37-1.34-3.37-1.34-.45-1.16-1.1-1.47-1.1-1.47-.9-.62.07-.6.07-.6 1 .07 1.53 1.03 1.53 1.03.88 1.52 2.31 1.08 2.87.83.09-.65.35-1.09.63-1.34-2.22-.25-4.55-1.11-4.55-4.94 0-1.09.39-1.98 1.03-2.68-.1-.25-.45-1.27.1-2.65 0 0 .84-.27 2.75 1.02a9.6 9.6 0 015 0c1.91-1.29 2.75-1.02 2.75-1.02.55 1.38.2 2.4.1 2.65.64.7 1.03 1.59 1.03 2.68 0 3.84-2.34 4.69-4.57 4.93.36.31.68.92.68 1.85v2.74c0 .27.18.58.69.48A10 10 0 0012 2z"/></svg><span class="xq-label">GitHub 加速</span>';
    if (collapsed) { li.querySelector(".xq-label").style.display = "none"; }
    li.onclick = function (e) { e.preventDefault(); e.stopPropagation(); open(); };
    ul.appendChild(li);
  }

  function loop() { injectMenu(); setTimeout(loop, 800); }
  if (document.readyState === "complete" || document.readyState === "interactive") { setTimeout(loop, 500); }
  else { document.addEventListener("DOMContentLoaded", function () { setTimeout(loop, 500); }); }
})();
