(function () {
  "use strict";
  if (window.__xqPageHost) { return; }
  window.__xqPageHost = true;

  var PANELS = ["xq-compose-panel", "xq-console-panel", "xq-clash-panel", "xq-behavior-panel", "xq-gh-panel"];
  var host = null;

  function contentArea() {
    return document.querySelector(".ant-layout-content") || document.querySelector(".home") || document.body;
  }

  function ensureHost() {
    var area = contentArea();
    if (!area) { return null; }
    if (!host || host.parentNode !== area) {
      if (!host) {
        host = document.createElement("div");
        host.id = "xq-page-host";
      }
      area.appendChild(host);
    }
    return host;
  }

  function visible() {
    for (var i = 0; i < PANELS.length; i++) {
      var el = document.getElementById(PANELS[i]);
      if (el && el.style.display && el.style.display !== "none") { return el; }
    }
    return null;
  }

  function sync() {
    var h = ensureHost();
    if (!h) { return; }
    for (var i = 0; i < PANELS.length; i++) {
      var el = document.getElementById(PANELS[i]);
      if (el && el.parentNode !== h) { h.appendChild(el); }
    }
    var act = window.__xqActivePanel;
    if (act) {
      for (var j = 0; j < PANELS.length; j++) {
        if (PANELS[j] === act) { continue; }
        var other = document.getElementById(PANELS[j]);
        if (other && other.style.display && other.style.display !== "none") { fireHide(other.id); other.style.display = "none"; }
      }
    }
    var vis = visible();
    if (!vis) { setActive(null); }
    if (vis) {
      h.style.display = "block";
      document.body.classList.add("xq-page-open");
    } else {
      h.style.display = "none";
      document.body.classList.remove("xq-page-open");
    }
  }

  var obs = new MutationObserver(function (muts) {
    var need = false;
    for (var i = 0; i < muts.length; i++) {
      var t = muts[i].target;
      if (t && t.nodeType === 1 && PANELS.indexOf(t.id) >= 0) { need = true; }
      var added = muts[i].addedNodes;
      for (var k = 0; k < added.length; k++) {
        var n = added[k];
        if (n.nodeType === 1 && (PANELS.indexOf(n.id) >= 0 || n.querySelector && n.querySelector("#xq-compose-panel,#xq-console-panel,#xq-clash-panel,#xq-behavior-panel,#xq-gh-panel"))) { need = true; }
      }
    }
    if (need) { sync(); }
  });

  var MAP = {
    "xq-compose-menu": "xq-compose-panel",
    "xq-console-menu": "xq-console-panel",
    "xq-clash-menu": "xq-clash-panel",
    "xq-behavior-menu": "xq-behavior-panel",
    "xq-gh-menu": "xq-gh-panel"
  };

  function setActive(li) {
    var old = document.querySelectorAll(".ant-layout-sider .ant-menu-item.xq-on");
    for (var i = 0; i < old.length; i++) { old[i].classList.remove("xq-on"); }
    if (li) {
      li.classList.add("xq-on");
      var sel = document.querySelectorAll(".ant-layout-sider .ant-menu-item-selected");
      for (var k = 0; k < sel.length; k++) { sel[k].classList.remove("ant-menu-item-selected"); }
    }
  }

  function fireHide(id) {
    var el = document.getElementById(id);
    if (!el) { return; }
    try { el.dispatchEvent(new CustomEvent("xq:hide", { detail: id })); } catch (e) { }
  }

  function hideAll(exceptId) {
    PANELS.forEach(function (id) {
      if (id === exceptId) { return; }
      var el = document.getElementById(id);
      if (el && el.style.display !== "none") { fireHide(id); el.style.display = "none"; }
    });
  }

  document.addEventListener("click", function (e) {
    var li = e.target && e.target.closest ? e.target.closest(".ant-menu-item") : null;
    if (!li) { return; }
    if (MAP[li.id]) {
      window.__xqActivePanel = MAP[li.id];
      hideAll(MAP[li.id]);
      setActive(li);
    } else if (!/^xq-/.test(li.id || "")) {
      hideAll(null);
      setActive(null);
    }
  }, true);

  function boot() {
    ensureHost();
    obs.observe(document.body, { childList: true, subtree: true, attributes: true, attributeFilter: ["style"] });
    setInterval(sync, 1000);
    sync();
  }

  if (document.readyState === "complete" || document.readyState === "interactive") { setTimeout(boot, 800); }
  else { document.addEventListener("DOMContentLoaded", function () { setTimeout(boot, 800); }); }
})();
