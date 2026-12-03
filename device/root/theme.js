(function () {
  "use strict";
  if (window.__xqTheme) { return; }
  window.__xqTheme = true;

  document.documentElement.classList.add("xq-dark");

  var CSS = [
    "html.xq-dark #loginContainer{background-color:#000 !important;}",
    "html.xq-dark #loginForm{background-color:#1A1A1A !important;color:rgba(255,255,255,.92) !important;border-radius:22px !important;}",
    "html.xq-dark #loginForm input{background:#242424 !important;color:rgba(255,255,255,.92) !important;border-color:rgba(255,255,255,.12) !important;border-radius:12px !important;}",
    "html.xq-dark #loginForm,html.xq-dark #loginForm div,html.xq-dark #loginForm span,html.xq-dark #loginForm label{color:rgba(255,255,255,.92) !important;}"
  ].join("\n");

  if (!document.getElementById("xq-theme-css")) {
    var s = document.createElement("style");
    s.id = "xq-theme-css";
    s.textContent = CSS;
    document.head.appendChild(s);
  }
})();
