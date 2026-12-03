(function () {
  "use strict";
  if (window.__xqConsoleInit) { return; }
  window.__xqConsoleInit = true;

  var API = "http://" + location.hostname + ":9002/cgi-bin/console";
  var panel = null, outEl = null, inEl = null, statusEl = null;
  var history = [], hIndex = -1, busy = false;

  function mk(tag, css, text) {
    var e = document.createElement(tag);
    if (css) { e.style.cssText = css; }
    if (text) { e.textContent = text; }
    return e;
  }

  function b64(str) {
    var bytes = new TextEncoder().encode(str);
    var bin = "";
    for (var i = 0; i < bytes.length; i++) { bin += String.fromCharCode(bytes[i]); }
    return btoa(bin);
  }

  function token() {
    try { return localStorage.getItem("token") || ""; } catch (e) { return ""; }
  }

  function append(text, color) {
    var span = mk("div", "white-space:pre-wrap;word-break:break-all;" + (color ? "color:" + color + ";" : ""), text);
    outEl.appendChild(span);
    outEl.scrollTop = outEl.scrollHeight;
  }

  var mode = "cmd";
  var termFrame = null, cmdView = null, termView = null, tabCmd = null, tabTerm = null;

  function tabCss(active) {
    return "padding:5px 14px;border:1px solid " + (active ? "#3b82f6" : "#444") + ";background:" + (active ? "#1d4ed8" : "#2b2b2b") +
      ";color:#fff;border-radius:4px;cursor:pointer;font-size:12px;margin-right:8px";
  }

  function switchMode(m) {
    mode = m;
    try { localStorage.setItem("xq_console_mode", m); } catch (e) { }
    if (!cmdView) { return; }
    cmdView.style.display = m === "cmd" ? "flex" : "none";
    termView.style.display = m === "term" ? "flex" : "none";
    tabCmd.style.cssText = tabCss(m === "cmd");
    tabTerm.style.cssText = tabCss(m === "term");
    if (m === "term") {
      if (!termFrame) {
        termFrame = mk("iframe", "width:100%;height:100%;border:0;border-radius:4px;background:#000");
        termFrame.id = "xq-term-frame";
        termFrame.src = "http://" + location.hostname + ":9003/";
        termView.appendChild(termFrame);
      }
    } else if (inEl) {
      setTimeout(function () { inEl.focus(); }, 30);
    }
  }

  function buildPanel() {
    panel = mk("div", "position:fixed;left:0;top:0;right:0;bottom:0;background:#1e1e1e;z-index:9999;padding:16px;display:none;flex-direction:column;box-sizing:border-box");
    panel.id = "xq-console-panel";

    var head = mk("div", "display:flex;align-items:center;justify-content:space-between;margin-bottom:10px");
    head.appendChild(mk("div", "color:#ddd;font-size:16px;font-weight:600", "终端控制台 · BE7000"));
    var ops = mk("div");
    var btnCss = "margin-left:8px;padding:4px 12px;border:1px solid #444;background:#2b2b2b;color:#ddd;border-radius:4px;cursor:pointer;font-size:12px";
    var clear = mk("button", btnCss, "清屏");
    clear.onclick = function () { outEl.innerHTML = ""; };
    var close = mk("button", btnCss, "关闭");
    close.onclick = function () { panel.style.display = "none"; };
    ops.appendChild(clear);
    ops.appendChild(close);
    head.appendChild(ops);
    panel.appendChild(head);

    var tabs = mk("div", "margin-bottom:10px");
    tabCmd = mk("button", "", "命令");
    tabCmd.onclick = function () { switchMode("cmd"); };
    tabTerm = mk("button", "", "交互终端");
    tabTerm.onclick = function () { switchMode("term"); };
    tabs.appendChild(tabCmd);
    tabs.appendChild(tabTerm);
    panel.appendChild(tabs);

    cmdView = mk("div", "display:flex;flex-direction:column;flex:1;min-height:0");
    termView = mk("div", "display:none;flex:1;min-height:0");
    panel.appendChild(cmdView);
    panel.appendChild(termView);

    statusEl = mk("div", "color:#888;font-size:12px;margin-bottom:8px", "root 权限 · 独立 shell（cd 不保持）· 超时 30 秒 · 需要按键交互的程序请切到「交互终端」（xterm 全功能 PTY）");
    cmdView.appendChild(statusEl);

    outEl = mk("div", "flex:1;overflow:auto;color:#d4d4d4;font-family:Consolas,Menlo,monospace;font-size:13px;line-height:1.5;background:#151515;border-radius:4px;padding:10px;margin-bottom:10px");
    cmdView.appendChild(outEl);

    var row = mk("div", "display:flex;align-items:center;background:#151515;border-radius:4px;padding:6px 10px");
    row.appendChild(mk("span", "color:#52c41a;font-family:Consolas,monospace;margin-right:8px", "root@XiaoQiang:~#"));
    inEl = mk("input", "flex:1;background:transparent;border:0;outline:0;color:#d4d4d4;font-family:Consolas,monospace;font-size:13px");
    inEl.setAttribute("spellcheck", "false");
    inEl.setAttribute("autocomplete", "off");
    inEl.addEventListener("keydown", function (e) {
      if (e.key === "Enter") { run(); }
      else if (e.key === "ArrowUp") { if (history.length) { hIndex = Math.max(0, (hIndex < 0 ? history.length : hIndex) - 1); inEl.value = history[hIndex]; } e.preventDefault(); }
      else if (e.key === "ArrowDown") { if (history.length) { hIndex = Math.min(history.length - 1, (hIndex < 0 ? -1 : hIndex) + 1); inEl.value = history[hIndex] || ""; } e.preventDefault(); }
    });
    row.appendChild(inEl);
    var runBtn = mk("button", "margin-left:8px;padding:3px 10px;border:1px solid #444;background:#2b2b2b;color:#ddd;border-radius:4px;cursor:pointer;font-size:12px", "执行");
    runBtn.onclick = function () { run(); };
    row.appendChild(runBtn);
    cmdView.appendChild(row);

    document.body.appendChild(panel);
    append("BE7000 终端控制台就绪（root，已加载 /etc/profile）。输入命令后回车执行，↑/↓ 可翻历史。", "#52c41a");
    var saved = "cmd";
    try { saved = localStorage.getItem("xq_console_mode") || "cmd"; } catch (e) { }
    switchMode(saved);
  }

  function openPanel() {
    if (!panel) { buildPanel(); }
    panel.style.display = "flex";
    if (mode === "cmd" && inEl) { setTimeout(function () { inEl.focus(); }, 50); }
  }

  function run() {
    var cmd = inEl.value;
    if (!cmd.trim() || busy) { return; }
    var tok = token();
    if (!tok) { append("[错误] 未登录或登录已失效，请重新登录 SimpleDocker 后再试。", "#f5222d"); return; }
    history.push(cmd);
    hIndex = -1;
    inEl.value = "";
    append("root@XiaoQiang:~# " + cmd, "#1890ff");
    busy = true;
    fetch(API, {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded", "Authorization": tok },
      body: "cmd=" + encodeURIComponent(b64(cmd))
    })
      .then(function (r) { return r.json(); })
      .then(function (d) {
        if (!d.ok) { append("[失败] " + (d.msg || "未知错误"), "#f5222d"); return; }
        if (d.out) { append(d.out.replace(/\n$/, "")); }
        else { append("(无输出)", "#888"); }
      })
      .catch(function (e) { append("[请求失败] " + e, "#f5222d"); })
      .then(function () { busy = false; inEl.focus(); });
  }

  function injectMenu() {
    var ul = document.querySelector(".ant-layout-sider .ant-menu") || document.querySelector(".ant-menu");
    if (!ul) { return; }
    var collapsed = ul.className.indexOf("ant-menu-inline-collapsed") >= 0;
    var existing = document.getElementById("xq-console-menu");
    if (existing) {
      var lbl = existing.querySelector(".xq-label");
      if (lbl) { lbl.style.display = collapsed ? "none" : ""; }
      return;
    }
    var li = document.createElement("li");
    li.id = "xq-console-menu";
    li.className = "ant-menu-item";
    li.title = "终端控制台";
    li.style.cssText = "display:flex;align-items:center;padding:0 16px;height:40px;line-height:40px;cursor:pointer;white-space:nowrap;overflow:hidden;border-radius:6px;margin:2px 8px";
    li.innerHTML = '<svg viewBox="0 0 24 24" width="15" height="15" fill="currentColor" style="margin-right:10px;vertical-align:-2px;flex:none"><path d="M8.6 6.4L3.9 12l4.7 5.6 1.5-1.3L6.9 12l3.2-4.3-1.5-1.3zM12.5 15.8H21v1.9h-8.5v-1.9z"/></svg><span class="xq-label">终端控制台</span>';
    if (collapsed) { li.querySelector(".xq-label").style.display = "none"; }
    li.onclick = function (e) {
      e.preventDefault();
      e.stopPropagation();
      openPanel();
    };
    ul.appendChild(li);
  }

  function loop() {
    injectMenu();
    setTimeout(loop, 800);
  }

  if (document.readyState === "complete" || document.readyState === "interactive") { setTimeout(loop, 500); }
  else { document.addEventListener("DOMContentLoaded", function () { setTimeout(loop, 500); }); }
})();
