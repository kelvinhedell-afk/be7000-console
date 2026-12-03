(function(){
"use strict";
if (window.__coUi) { return; }
window.__coUi = true;
var d = document;
var styleEl = d.getElementById("co-ui");
if (!styleEl) {
  styleEl = d.createElement("style");
  styleEl.id = "co-ui";
  styleEl.textContent = "\n:root{\n  color-scheme:dark;\n  --co-bg:#0A0B0C;\n  --co-surface:#131518;\n  --co-surface-2:#191C20;\n  --co-raised:#1F2328;\n  --co-text:#ECEEF0;\n  --co-muted:#9AA1A9;\n  --co-faint:#6B7279;\n  --co-line:rgba(255,255,255,.07);\n  --co-line-strong:rgba(255,255,255,.12);\n  --co-accent:#F5A524;\n  --co-accent-weak:rgba(245,165,36,.12);\n  --co-success:#3DD68C;\n  --co-danger:#F0584A;\n  --co-info:#6EA8FE;\n  --co-r-lg:14px;\n  --co-r-md:10px;\n  --co-r-sm:8px;\n  --co-r-pill:999px;\n  --co-font:ui-sans-serif,-apple-system,\"Segoe UI\",Roboto,\"Helvetica Neue\",\"PingFang SC\",\"Microsoft YaHei\",sans-serif;\n  --co-mono:ui-monospace,SFMono-Regular,\"SF Mono\",Menlo,Consolas,monospace;\n}\nhtml body,html #app{background:var(--co-bg) !important;color:var(--co-text) !important;font-family:var(--co-font) !important;-webkit-font-smoothing:antialiased;}\n.ant-layout,.ant-layout-content{background:var(--co-bg) !important;}\n.ant-layout-header,.ant-layout-sider{background:var(--co-surface) !important;border-color:var(--co-line) !important;}\n.ant-layout-header{border-bottom:1px solid var(--co-line) !important;height:56px !important;line-height:56px !important;}\n.ant-menu{background:transparent !important;color:var(--co-muted) !important;}\n.ant-menu-item{color:var(--co-muted) !important;border-radius:var(--co-r-sm) !important;margin:2px 8px !important;height:38px !important;line-height:38px !important;font-size:13px !important;}\n.ant-menu-item-selected{background:var(--co-surface-2) !important;color:var(--co-text) !important;}\n.ant-menu-item-selected::after{content:'';position:absolute;left:0;top:9px;bottom:9px;width:2px;border-radius:2px;background:var(--co-accent);}\n.ant-menu-item:hover{color:var(--co-text) !important;}\n.ant-card{background:var(--co-surface) !important;border:1px solid var(--co-line) !important;border-radius:var(--co-r-lg) !important;color:var(--co-text) !important;box-shadow:none !important;}\n.ant-card-head{background:transparent !important;border-color:var(--co-line) !important;color:var(--co-text) !important;min-height:48px !important;font-size:14px !important;}\n.ant-card-body{padding:18px 20px !important;}\n.ant-table-wrapper{background:var(--co-surface) !important;border:1px solid var(--co-line) !important;border-radius:var(--co-r-lg) !important;padding:6px 8px !important;overflow:hidden;}\n.ant-table,.ant-table-tbody>tr>td{background:transparent !important;color:var(--co-text) !important;border-color:var(--co-line) !important;}\n.ant-table-thead>tr>th{background:transparent !important;color:var(--co-faint) !important;border-color:var(--co-line) !important;font-weight:500 !important;font-size:12px !important;letter-spacing:.02em;padding-top:12px !important;padding-bottom:12px !important;}\n.ant-table-tbody>tr>td{font-size:13px !important;padding-top:13px !important;padding-bottom:13px !important;font-variant-numeric:tabular-nums;}\n.ant-table-tbody>tr:hover>td{background:var(--co-surface-2) !important;}\n.ant-table-placeholder{background:transparent !important;}\n.ant-table-fixed-right,.ant-table-fixed-left{background:transparent !important;}\n.ant-table-fixed-right .ant-table-tbody>tr>td,.ant-table-fixed-left .ant-table-tbody>tr>td{background:var(--co-surface) !important;}\n.ant-table-fixed-right .ant-table-thead>tr>th,.ant-table-fixed-left .ant-table-thead>tr>th{background:var(--co-surface) !important;}\n.ant-table-fixed-right::before,.ant-table-fixed-left::before,.ant-table-fixed-right::after,.ant-table-fixed-left::after{box-shadow:none !important;background:transparent !important;}\n.ant-btn{border-radius:var(--co-r-sm) !important;background:var(--co-surface-2) !important;border-color:var(--co-line-strong) !important;color:var(--co-text) !important;height:32px;font-size:13px;}\n.ant-btn-primary{background:var(--co-accent) !important;border-color:var(--co-accent) !important;color:#1A1204 !important;font-weight:600;}\n.ant-btn:hover{border-color:var(--co-accent) !important;color:var(--co-accent) !important;}\n.ant-btn-primary:hover{color:#1A1204 !important;filter:brightness(1.06);}\n.ant-input,.ant-select-selection,.ant-input-affix-wrapper,textarea.ant-input{background:var(--co-surface-2) !important;border-color:var(--co-line-strong) !important;color:var(--co-text) !important;border-radius:var(--co-r-sm) !important;height:32px;}\n.ant-input::placeholder{color:var(--co-faint) !important;}\n.ant-select-selection-selected-value,.ant-select-selection__placeholder{color:var(--co-text) !important;}\n.ant-modal-content,.ant-modal-header{background:var(--co-surface) !important;color:var(--co-text) !important;border-radius:var(--co-r-lg) !important;}\n.ant-modal-title,.ant-modal-close{color:var(--co-text) !important;}\n.ant-descriptions-title,.ant-descriptions-item-label{color:var(--co-faint) !important;font-size:12px !important;}\n.ant-descriptions-item-content{color:var(--co-text) !important;font-size:13px !important;font-variant-numeric:tabular-nums;}\n.ant-descriptions-bordered .ant-descriptions-view,.ant-descriptions-row>th,.ant-descriptions-row>td{border-color:var(--co-line) !important;}\n.ant-pagination-item{background:transparent !important;border-color:var(--co-line) !important;border-radius:var(--co-r-sm) !important;}\n.ant-pagination-item a{color:var(--co-muted) !important;}\n.ant-pagination-item-active{background:var(--co-accent-weak) !important;border-color:var(--co-accent) !important;}\n.ant-pagination-item-active a{color:var(--co-accent) !important;}\n.ant-tabs-bar{border-color:var(--co-line) !important;}\n.ant-tabs-tab{color:var(--co-muted) !important;font-size:13px !important;}\n.ant-tabs-tab-active{color:var(--co-text) !important;}\n.ant-tag{background:var(--co-surface-2) !important;border-color:var(--co-line) !important;color:var(--co-muted) !important;border-radius:var(--co-r-sm) !important;}\n.ant-tooltip-inner{background:var(--co-raised) !important;color:var(--co-text) !important;border-radius:var(--co-r-sm) !important;}\n.ant-message-notice-content,.ant-notification-notice{background:var(--co-surface) !important;color:var(--co-text) !important;border:1px solid var(--co-line) !important;border-radius:var(--co-r-md) !important;}\n.ant-empty-description{color:var(--co-faint) !important;}\n.ant-divider{background:var(--co-line) !important;}\n.ant-spin-dot i{background:var(--co-accent) !important;}\n.ant-form label{color:var(--co-muted) !important;}\n.ant-dropdown-menu{background:var(--co-surface) !important;border:1px solid var(--co-line) !important;border-radius:var(--co-r-md) !important;}\n.ant-dropdown-menu-item{color:var(--co-text) !important;}\n.ant-checkbox-wrapper{color:var(--co-muted) !important;}\n.ant-switch-checked{background-color:var(--co-accent) !important;}\n.ant-alert{background:var(--co-surface) !important;border:1px solid var(--co-line) !important;border-radius:var(--co-r-md) !important;color:var(--co-text) !important;}\n.ant-alert-success{background:rgba(61,214,140,.08) !important;border-color:rgba(61,214,140,.25) !important;}\n.ant-alert-info{background:rgba(110,168,254,.08) !important;border-color:rgba(110,168,254,.25) !important;}\n.ant-alert-warning{background:rgba(245,165,36,.08) !important;border-color:rgba(245,165,36,.25) !important;}\n.ant-alert-error{background:rgba(240,88,74,.08) !important;border-color:rgba(240,88,74,.25) !important;}\n.ant-layout-sider .ant-menu-item a,.ant-layout-sider .ant-menu-item span,.ant-layout-sider .ant-menu-item .anticon{color:inherit !important;}\n\n/* ---------- dashboard ---------- */\n.xq-dash{--d-bg:var(--co-bg);--d-card:var(--co-surface);--d-card2:var(--co-surface-2);--d-line:var(--co-line);--d-text:var(--co-text);--d-muted:var(--co-muted);--d-accent:var(--co-accent);--d-info:var(--co-info);--d-blue:var(--co-info);--d-cyan:var(--co-info);--d-green:var(--co-success);--d-orange:var(--co-accent);--d-red:var(--co-danger);font-family:var(--co-font);}\n.xq-dash .xq-panel,.xq-dash .xq-stat{border-radius:var(--co-r-lg) !important;border-color:var(--co-line) !important;}\n.xq-dash .xq-stat .v{font-variant-numeric:tabular-nums;font-size:22px !important;font-weight:600 !important;letter-spacing:-.01em;}\n.xq-dash .xq-stat .l{font-size:11px !important;letter-spacing:.02em;color:var(--co-faint) !important;}\n.xq-dash .xq-stat .u{display:none;}\n.xq-dash .xq-panel h3{font-size:12px !important;font-weight:500 !important;color:var(--co-muted) !important;letter-spacing:.02em;}\n.xq-dash .xq-chip{border-radius:var(--co-r-sm);}\n.xq-dash .xq-ico,.xq-dash .xq-dot{border-radius:var(--co-r-sm) !important;}\n.xq-dash .xq-live .k{font-size:11px;color:var(--co-faint);}\n.xq-dash .xq-live .v{font-size:18px !important;font-variant-numeric:tabular-nums;}\n\n/* ---------- custom pages ---------- */\n#xq-page-host{padding:20px 24px !important;box-sizing:border-box;}\n#xq-page-host > div{background:var(--co-bg) !important;padding:0 !important;flex-direction:column !important;align-items:stretch !important;}\n#xq-page-host > div > div:first-child{background:var(--co-surface) !important;border:1px solid var(--co-line) !important;border-radius:var(--co-r-lg) !important;padding:12px 20px !important;margin:0 0 14px 0 !important;box-sizing:border-box;flex:none;}\n#xq-page-host > div > div:first-child h1{font-size:15px !important;font-weight:600 !important;letter-spacing:-.01em;}\n#xq-behavior-panel .xq-header{padding:14px 20px !important;align-items:center !important;}\n#xq-behavior-panel .xq-header > div{display:flex !important;align-items:baseline !important;gap:12px !important;min-width:0;}\n#xq-behavior-panel .xq-header h1{font-size:15px !important;font-weight:600 !important;margin:0 !important;white-space:nowrap;}\n#xq-behavior-panel .xq-header .sub{font-size:12px !important;color:var(--co-faint) !important;margin:0 !important;letter-spacing:.01em;white-space:nowrap;overflow:hidden;text-overflow:ellipsis;}\n#xq-behavior-panel .xq-tabs{background:var(--co-surface) !important;border:1px solid var(--co-line) !important;border-radius:var(--co-r-lg) !important;padding:0 14px !important;margin:0 0 14px 0 !important;flex:none;}\n#xq-behavior-panel .xq-tab{font-size:13px !important;color:var(--co-muted) !important;padding:12px 14px !important;}\n#xq-behavior-panel .xq-tab.active{color:var(--co-text) !important;border-bottom-color:var(--co-accent) !important;}\n#xq-behavior-panel .xq-content{flex:1 1 auto;min-height:0;overflow:auto;}\n#xq-clash-panel > div:nth-child(2){border:1px solid var(--co-line) !important;border-radius:var(--co-r-lg) !important;overflow:hidden !important;flex:1 1 auto;min-height:0;}\n#xq-console-panel > div:nth-child(2){background:var(--co-surface) !important;border:1px solid var(--co-line) !important;border-radius:var(--co-r-lg) !important;padding:6px 14px !important;margin:0 0 14px 0 !important;flex:none;}\n#xq-console-panel > div:nth-child(3){flex:1 1 auto;min-height:0;}\n#xq-page-host button{border-radius:var(--co-r-sm) !important;}\n#xq-page-host input,#xq-page-host select,#xq-page-host textarea{border-radius:var(--co-r-sm) !important;background:var(--co-surface-2) !important;color:var(--co-text) !important;border:1px solid var(--co-line-strong) !important;}\n#xq-page-host table{background:var(--co-surface) !important;border-radius:var(--co-r-lg) !important;overflow:hidden !important;border-collapse:separate;border-spacing:0;width:100%;}\n#xq-page-host table thead th{background:transparent !important;color:var(--co-faint) !important;font-weight:500 !important;font-size:12px !important;}\n#xq-page-host table tbody td{border-bottom:1px solid var(--co-line) !important;font-size:13px !important;font-variant-numeric:tabular-nums;}\n#xq-page-host table tbody tr:last-child td{border-bottom:none !important;}\n#xq-page-host table tbody tr:hover,#xq-page-host table tbody tr:hover td{background:var(--co-surface-2) !important;color:var(--co-text) !important;}\n#xq-behavior-panel .xq-content tr:hover td,#xq-behavior-panel .xq-content tr:hover{background:var(--co-surface-2) !important;color:var(--co-text) !important;}\n#xq-behavior-panel .xq-content tr:hover td *{color:var(--co-text) !important;}\n#xq-behavior-panel .xq-close:hover,#xq-gh-panel button:hover,#xq-compose-panel button:hover,#xq-console-panel button:hover{background:var(--co-surface-2) !important;color:var(--co-text) !important;}\n#xq-behavior-panel .xq-tab:hover{color:var(--co-text) !important;}\n.xq-hover-fixed{background-color:var(--co-surface-2) !important;}\n#xq-monitor-card,#xq-compose-panel{border-radius:var(--co-r-lg) !important;}\n#xq-monitor-card [style*=\"background:#fff\"],#xq-compose-panel [style*=\"background:#fff\"]{border-radius:var(--co-r-md) !important;}\n";
  d.head.appendChild(styleEl);
}
function bump() { if (styleEl && styleEl.parentNode) { d.head.appendChild(styleEl); } }

var PANELS = "#xq-behavior-panel,#xq-compose-panel,#xq-monitor-card,#xq-console-panel,#xq-clash-panel,#xq-gh-panel";
var MAP_BG = {
  "rgb(255, 255, 255)": "#131518",
  "rgb(247, 249, 252)": "#191C20",
  "rgb(247, 247, 247)": "#191C20",
  "rgb(245, 247, 250)": "#191C20",
  "rgb(250, 250, 250)": "#191C20",
  "rgb(244, 246, 248)": "#191C20",
  "rgb(240, 240, 240)": "#191C20",
  "rgb(240, 242, 245)": "#0A0B0C",
  "rgb(245, 245, 245)": "#191C20",
  "rgb(22, 32, 44)": "#191C20",
  "rgb(27, 36, 49)": "#191C20",
  "rgb(18, 24, 33)": "#131518",
  "rgb(14, 20, 28)": "#191C20",
  "rgb(15, 20, 27)": "#0A0B0C"
};
var MAP_FG = {
  "rgb(51, 51, 51)": "#ECEEF0",
  "rgb(68, 68, 68)": "#ECEEF0",
  "rgb(38, 38, 38)": "#ECEEF0",
  "rgb(0, 0, 0)": "#ECEEF0",
  "rgb(102, 102, 102)": "#9AA1A9",
  "rgb(139, 152, 169)": "#9AA1A9",
  "rgb(153, 153, 153)": "#9AA1A9",
  "rgb(230, 237, 243)": "#ECEEF0",
  "rgb(203, 213, 225)": "#ECEEF0"
};
var MAP_BD = {
  "rgb(221, 221, 221)": "rgba(255,255,255,.07)",
  "rgb(217, 217, 217)": "rgba(255,255,255,.07)",
  "rgb(204, 204, 204)": "rgba(255,255,255,.07)",
  "rgb(31, 42, 55)": "rgba(255,255,255,.07)",
  "rgb(36, 49, 63)": "rgba(255,255,255,.07)",
  "rgb(44, 58, 75)": "rgba(255,255,255,.07)",
  "rgb(42, 55, 70)": "rgba(255,255,255,.07)",
  "rgb(240, 240, 240)": "rgba(255,255,255,.05)",
  "rgb(245, 245, 245)": "rgba(255,255,255,.05)"
};
function grey(s) {
  var m = /^rgba?\((\d+), (\d+), (\d+)/.exec(s || "");
  if (!m) { return null; }
  var r = +m[1], g = +m[2], b = +m[3];
  return (Math.abs(r - g) < 10 && Math.abs(g - b) < 10) ? [r, g, b] : null;
}
function norm(el) {
  if (!el || el.nodeType !== 1 || !el.style) { return; }
  var st = el.style;
  var bg = st.backgroundColor;
  if (bg) {
    if (MAP_BG[bg]) { st.backgroundColor = MAP_BG[bg]; }
    else {
      var g1 = grey(bg);
      if (g1 && g1[0] > 200) { st.backgroundColor = g1[0] >= 250 ? "#131518" : "#191C20"; }
    }
  }
  var fg = st.color;
  if (fg) {
    if (MAP_FG[fg]) { st.color = MAP_FG[fg]; }
    else {
      var g2 = grey(fg);
      if (g2) {
        if (g2[0] < 110) { st.color = "#ECEEF0"; }
        else if (g2[0] < 190) { st.color = "#9AA1A9"; }
      }
    }
  }
  var bd = st.borderColor;
  if (bd) {
    if (MAP_BD[bd]) { st.borderColor = MAP_BD[bd]; }
    else {
      var g3 = grey(bd);
      if (g3 && g3[0] > 190) { st.borderColor = "rgba(255,255,255,.07)"; }
    }
  }
}
function scan(root) {
  if (!root || root.nodeType !== 1) { return; }
  if (!root.matches(PANELS) && !root.closest(PANELS)) {
    var inner = root.querySelectorAll(PANELS + " *");
    for (var i = 0; i < inner.length; i++) { norm(inner[i]); }
    return;
  }
  norm(root);
  var all = root.querySelectorAll("*");
  for (var j = 0; j < all.length; j++) { norm(all[j]); }
}
var mo = new MutationObserver(function (muts) {
  for (var i = 0; i < muts.length; i++) {
    var mu = muts[i];
    if (mu.type === "attributes" && mu.target && mu.target.closest && mu.target.closest(PANELS)) {
      norm(mu.target);
      continue;
    }
    var added = mu.addedNodes;
    for (var k = 0; k < added.length; k++) {
      var n = added[k];
      if (n.nodeType === 1 && /xq-(behavior|compose|console|clash|gh)-panel/.test(n.id || "")) { bump(); }
      scan(n);
    }
  }
});
d.addEventListener("DOMContentLoaded", function () {
  mo.observe(d.body, { childList: true, subtree: true, attributes: true, attributeFilter: ["style", "class"] });
  scan(d.body);
});
function lightBg(s) {
  var m = /^rgba?\((\d+), (\d+), (\d+)/.exec(s || "");
  if (!m) { return null; }
  var r = +m[1], g = +m[2], b = +m[3];
  return (r > 200 && g > 200 && b > 200) ? [r, g, b] : null;
}
d.addEventListener("mouseover", function (e) {
  var t = e.target;
  if (!t || !t.closest || !t.closest(PANELS)) { return; }
  var el = t;
  for (var i = 0; i < 4 && el && el !== d.body; i++) {
    if (lightBg(getComputedStyle(el).backgroundColor)) {
      el.style.setProperty("background-color", "#191C20", "important");
      el.classList.add("xq-hover-fixed");
    }
    el = el.parentElement;
  }
}, true);
d.addEventListener("mouseout", function (e) {
  var t = e.target;
  if (!t || !t.classList || !t.classList.contains("xq-hover-fixed")) { return; }
  t.style.removeProperty("background-color");
  t.classList.remove("xq-hover-fixed");
}, true);
})();
