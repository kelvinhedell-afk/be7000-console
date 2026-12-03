(function () {
  "use strict";
  if (window.__xqClashInit) { return; }
  window.__xqClashInit = true;

  var H = location.hostname;
  var ZASH = "http://" + H + ":9002/zash/index.html#/setup?hostname=" + H + "&port=9999&secret=";
  var panel = null, frame = null;

  function mk(tag, css, text) {
    var e = document.createElement(tag);
    if (css) { e.style.cssText = css; }
    if (text) { e.textContent = text; }
    return e;
  }

  function buildPanel() {
    panel = mk("div", "position:fixed;left:0;top:0;right:0;bottom:0;background:#111418;z-index:9999;display:none;flex-direction:column;box-sizing:border-box");
    panel.id = "xq-clash-panel";

    var head = mk("div", "display:flex;align-items:center;justify-content:space-between;padding:10px 16px;background:#171b21;border-bottom:1px solid #262c35");
    var title = mk("div", "display:flex;align-items:center;gap:8px;color:#e6edf3;font-size:14px;font-weight:600");
    title.innerHTML = '<span style="display:inline-block;width:8px;height:8px;border-radius:50%;background:#22c55e"></span>ShellClash · Zashboard';
    head.appendChild(title);

    var ops = mk("div");
    var btnCss = "margin-left:8px;padding:4px 12px;border:1px solid #333b47;background:#1d232b;color:#cbd5e1;border-radius:4px;cursor:pointer;font-size:12px";
    var reload = mk("button", btnCss, "刷新");
    reload.onclick = function () { if (frame) { frame.src = frame.src; } };
    var pop = mk("button", btnCss, "新窗口");
    pop.onclick = function () { window.open(ZASH, "_blank"); };
    var close = mk("button", btnCss, "关闭");
    close.onclick = function () { panel.style.display = "none"; };
    ops.appendChild(reload);
    ops.appendChild(pop);
    ops.appendChild(close);
    head.appendChild(ops);
    panel.appendChild(head);

    var body = mk("div", "flex:1;min-height:0;background:#0b0e12");
    frame = mk("iframe", "width:100%;height:100%;border:0;display:block");
    frame.id = "xq-clash-frame";
    frame.src = ZASH;
    body.appendChild(frame);
    panel.appendChild(body);
    document.body.appendChild(panel);
  }

  function openPanel() {
    if (!panel) { buildPanel(); }
    panel.style.display = "flex";
  }

  function injectMenu() {
    var ul = document.querySelector(".ant-layout-sider .ant-menu") || document.querySelector(".ant-menu");
    if (!ul) { return; }
    var collapsed = ul.className.indexOf("ant-menu-inline-collapsed") >= 0;
    var existing = document.getElementById("xq-clash-menu");
    if (existing) {
      var lbl0 = existing.querySelector(".xq-label");
      if (lbl0) { lbl0.style.display = collapsed ? "none" : ""; }
      return;
    }
    var li = document.createElement("li");
    li.id = "xq-clash-menu";
    li.className = "ant-menu-item";
    li.title = "ShellClash";
    li.style.cssText = "display:flex;align-items:center;padding:0 16px;height:40px;line-height:40px;cursor:pointer;white-space:nowrap;overflow:hidden;border-radius:6px;margin:2px 8px";
    li.innerHTML = '<svg viewBox="0 0 24 24" width="15" height="15" fill="currentColor" style="margin-right:10px;vertical-align:-2px;flex:none"><path d="M12 2L4 5v6c0 5 3.4 9.7 8 11 4.6-1.3 8-6 8-11V5l-8-3zm0 4.2l5 1.9v3.4c0 3.4-2.1 6.8-5 8.2-2.9-1.4-5-4.8-5-8.2V8.1l5-1.9zM11 9v4h2V9h-2zm0 5v2h2v-2h-2z"/></svg><span class="xq-label">ShellClash</span>';
    if (collapsed) { li.querySelector(".xq-label").style.display = "none"; }
    li.onclick = function (e) {
      e.preventDefault();
      e.stopPropagation();
      openPanel();
    };
    var anchor = document.getElementById("xq-console-menu");
    if (anchor && anchor.parentNode === ul) { ul.insertBefore(li, anchor.nextSibling); }
    else { ul.appendChild(li); }
  }

  function loop() {
    injectMenu();
    setTimeout(loop, 800);
  }

  if (document.readyState === "complete" || document.readyState === "interactive") { setTimeout(loop, 500); }
  else { document.addEventListener("DOMContentLoaded", function () { setTimeout(loop, 500); }); }
})();
