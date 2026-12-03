(function () {
  "use strict";
  if (window.__xqComposeInit) { return; }
  window.__xqComposeInit = true;

  var API = "http://" + location.hostname + ":9002/cgi-bin/compose";
  var panel = null, tbody = null, msgEl = null, timer = null;
  var expanded = {};
  var modal = null;

  function mk(tag, css, text) {
    var e = document.createElement(tag);
    if (css) { e.style.cssText = css; }
    if (text !== undefined && text !== null) { e.textContent = text; }
    return e;
  }

  function token() {
    try { return localStorage.getItem("token") || ""; } catch (e) { return ""; }
  }

  function api(action, params, method) {
    var qs = "action=" + encodeURIComponent(action);
    if (params) {
      Object.keys(params).forEach(function (k) { qs += "&" + k + "=" + encodeURIComponent(params[k]); });
    }
    var url = API + (method === "POST" ? "" : "?" + qs + "&t=" + Date.now());
    var opt = { cache: "no-store", headers: { Authorization: token() } };
    if (method === "POST") {
      opt.method = "POST";
      opt.headers["Content-Type"] = "application/x-www-form-urlencoded";
      opt.body = qs;
    }
    return fetch(url, opt).then(function (r) { return r.json(); });
  }

  function btnCss(color) {
    return "margin-right:6px;padding:2px 9px;border:1px solid " + (color || "#d9d9d9") + ";background:#fff;color:" + (color || "#333") + ";border-radius:4px;cursor:pointer;font-size:12px";
  }

  function showMsg(text, ok) {
    if (!msgEl) { return; }
    msgEl.textContent = text;
    msgEl.style.color = ok === false ? "#f5222d" : "#666";
  }

  function closeModal() {
    if (modal && modal.parentNode) { modal.parentNode.removeChild(modal); }
    modal = null;
  }

  function openModal(title, bodyEl, footEl) {
    closeModal();
    modal = mk("div", "position:fixed;left:0;top:0;right:0;bottom:0;background:rgba(0,0,0,.45);z-index:10000;display:flex;align-items:center;justify-content:center");
    var box = mk("div", "background:#fff;border-radius:6px;width:min(880px,92vw);max-height:88vh;display:flex;flex-direction:column;padding:16px 18px;box-sizing:border-box");
    var head = mk("div", "display:flex;align-items:center;justify-content:space-between;margin-bottom:10px");
    head.appendChild(mk("div", "font-size:16px;font-weight:600", title));
    var x = mk("button", btnCss(), "关闭");
    x.onclick = closeModal;
    head.appendChild(x);
    box.appendChild(head);
    box.appendChild(bodyEl);
    if (footEl) { box.appendChild(footEl); }
    modal.appendChild(box);
    modal.addEventListener("click", function (e) { if (e.target === modal) { closeModal(); } });
    document.body.appendChild(modal);
  }

  function preBox(text) {
    var pre = mk("pre", "flex:1;overflow:auto;background:#151515;color:#d4d4d4;border-radius:4px;padding:10px;font-family:Consolas,Menlo,monospace;font-size:12px;line-height:1.5;margin:0;white-space:pre-wrap;word-break:break-all");
    pre.textContent = text;
    return pre;
  }

  function openLogs(name) {
    var body = mk("div", "display:flex;flex-direction:column;height:60vh");
    var pre = preBox("加载中...");
    body.appendChild(pre);
    var foot = mk("div", "margin-top:10px;text-align:right");
    var reload = mk("button", btnCss(), "刷新");
    reload.onclick = function () { loadLogs(name, pre); };
    foot.appendChild(reload);
    openModal("日志 · " + name + "（最近 150 行）", body, foot);
    loadLogs(name, pre);
  }

  function loadLogs(name, pre) {
    pre.textContent = "加载中...";
    api("logs", { proj: name, lines: 150 }).then(function (d) {
      pre.textContent = d.ok ? (d.out || "(无日志)") : ("失败：" + (d.msg || ""));
    }).catch(function (e) { pre.textContent = "请求失败：" + e; });
  }

  function openYaml(name) {
    var body = mk("div", "display:flex;flex-direction:column;height:60vh");
    var ta = mk("textarea", "flex:1;width:100%;box-sizing:border-box;font-family:Consolas,Menlo,monospace;font-size:12px;line-height:1.5;padding:10px;border:1px solid #d9d9d9;border-radius:4px;resize:none");
    ta.value = "加载中...";
    body.appendChild(ta);
    var foot = mk("div", "margin-top:10px;text-align:right");
    var save = mk("button", btnCss("#1890ff"), "保存");
    var info = mk("span", "color:#999;font-size:12px;margin-right:10px", "");
    save.onclick = function () {
      save.disabled = true;
      info.textContent = "保存中...";
      api("save", { proj: name, yaml: b64(ta.value) }, "POST").then(function (d) {
        info.textContent = d.ok ? "已保存（需重启项目生效）" : ("失败：" + (d.msg || ""));
        info.style.color = d.ok ? "#52c41a" : "#f5222d";
      }).catch(function (e) { info.textContent = "请求失败：" + e; })
        .then(function () { save.disabled = false; });
    };
    foot.appendChild(info);
    foot.appendChild(save);
    openModal("编辑 docker-compose.yml · " + name, body, foot);
    api("yaml", { proj: name }).then(function (d) {
      ta.value = d.ok ? (d.content || "") : ("# 读取失败：" + (d.msg || ""));
    }).catch(function (e) { ta.value = "# 请求失败：" + e; });
  }

  function openCreate() {
    var body = mk("div", "display:flex;flex-direction:column;height:62vh");

    var row1 = mk("div", "margin-bottom:10px;display:flex;align-items:center");
    row1.appendChild(mk("span", "width:80px;color:#666;font-size:13px", "项目名称"));
    var nameIn = mk("input", "flex:0 0 240px;padding:5px 8px;border:1px solid #d9d9d9;border-radius:4px;font-size:13px");
    nameIn.placeholder = "字母数字-_ ，例如 myapp";
    row1.appendChild(nameIn);
    body.appendChild(row1);

    var row2 = mk("div", "margin-bottom:10px;display:flex;align-items:center");
    row2.appendChild(mk("span", "width:80px;color:#666;font-size:13px", "存放目录"));
    var sel = mk("select", "flex:0 0 280px;padding:5px 8px;border:1px solid #d9d9d9;border-radius:4px;font-size:13px");
    var optNew = mk("option", "", "（按名称新建目录）");
    optNew.value = "__new__";
    sel.appendChild(optNew);
    row2.appendChild(sel);
    body.appendChild(row2);

    var pathLine = mk("div", "margin-bottom:10px;color:#999;font-size:12px", "");
    body.appendChild(pathLine);

    var ta = mk("textarea", "flex:1;width:100%;box-sizing:border-box;font-family:Consolas,Menlo,monospace;font-size:12px;line-height:1.5;padding:10px;border:1px solid #d9d9d9;border-radius:4px;resize:none");
    body.appendChild(ta);

    var row4 = mk("div", "margin-top:8px;display:flex;align-items:center;color:#666;font-size:13px");
    var cb = mk("input", "margin-right:6px");
    cb.type = "checkbox";
    cb.checked = true;
    row4.appendChild(cb);
    row4.appendChild(mk("span", "", "创建后立即启动（拉取镜像可能需要几分钟，可在「日志」里看进度）"));
    body.appendChild(row4);

    var foot = mk("div", "margin-top:10px;text-align:right");
    var info = mk("span", "color:#999;font-size:12px;margin-right:10px", "");
    var create = mk("button", btnCss("#1890ff"), "创建项目");
    foot.appendChild(info);
    foot.appendChild(create);

    function template() {
      return "services:\n  app:\n    image: alpine:3.20\n    container_name: myapp\n    restart: unless-stopped\n    command: [\"/bin/sh\", \"-c\", \"sleep infinity\"]\n";
    }
    function currentDir() {
      return sel.value === "__new__" ? nameIn.value.trim() : sel.value;
    }
    function refreshPath() {
      var d = currentDir();
      pathLine.textContent = "实际目录：@USB@/docker/" + (d || "<名称>") + "　（不存在会自动创建）";
    }
    function loadExisting(d) {
      ta.readOnly = true;
      ta.style.background = "#fafafa";
      ta.value = "加载中...";
      api("yaml", { proj: d }).then(function (r) {
        if (r.ok) {
          ta.value = r.content || "";
        } else {
          ta.readOnly = false;
          ta.style.background = "";
          ta.value = template();
        }
      }).catch(function () {
        ta.readOnly = false;
        ta.style.background = "";
        ta.value = template();
      });
    }

    sel.onchange = function () {
      if (sel.value === "__new__") {
        ta.readOnly = false;
        ta.style.background = "";
        if (!ta.value.trim()) { ta.value = template(); }
      } else {
        nameIn.value = sel.value;
        loadExisting(sel.value);
      }
      refreshPath();
    };
    nameIn.oninput = refreshPath;

    api("dirs").then(function (list) {
      if (!Array.isArray(list)) { return; }
      list.forEach(function (d) {
        var o = mk("option", "", d.name + (d.hasYaml ? "（已有 compose 文件）" : "（空目录）"));
        o.value = d.name;
        sel.appendChild(o);
      });
    }).catch(function () { });

    ta.value = template();
    refreshPath();

    create.onclick = function () {
      var d = currentDir();
      if (!d || !/^[a-zA-Z0-9_-]+$/.test(d)) {
        info.textContent = "项目名只能用字母数字-_";
        info.style.color = "#f5222d";
        return;
      }
      create.disabled = true;
      info.textContent = "创建中...";
      var payload = { name: d, dir: d, start: cb.checked ? 1 : 0 };
      if (!ta.readOnly) { payload.yaml = b64(ta.value); }
      api("create", payload, "POST").then(function (r) {
        if (r.ok) {
          info.textContent = r.started ? "项目已创建，正在后台拉取镜像并启动（可在「日志」查看进度）" : "项目已创建";
          info.style.color = "#52c41a";
          closeModal();
          load();
        } else {
          var map = {
            "invalid name": "项目名只能用字母数字-_",
            "invalid dir": "目录名非法",
            "yaml required": "该目录没有 docker-compose.yml，请填写内容",
            "mkdir failed": "目录创建失败",
            "not found": "项目不存在",
            "unauthorized": "登录已失效，请重新登录"
          };
          info.textContent = "失败：" + (map[r.msg] || r.msg || "");
          info.style.color = "#f5222d";
        }
      }).catch(function (e) { info.textContent = "请求失败：" + e; })
        .then(function () { create.disabled = false; });
    };

    openModal("新建 Compose 项目", body, foot);
  }

  function b64(str) {
    var bytes = new TextEncoder().encode(str);
    var bin = "";
    for (var i = 0; i < bytes.length; i++) { bin += String.fromCharCode(bytes[i]); }
    return btoa(bin);
  }

  function act(action, name, label) {
    showMsg(label + " " + name + " ...");
    api(action, { proj: name }, "POST").then(function (d) {
      showMsg((d.ok ? "✔ " : "✘ ") + name + "：" + ((d.msg || "").trim()), d.ok);
      load();
    }).catch(function (e) { showMsg("请求失败：" + e, false); });
  }

  function delProject(name) {
    if (!confirm("确定删除项目 " + name + "？\n\n将执行 docker-compose down 并删除目录 @USB@/docker/" + name)) { return; }
    showMsg("删除 " + name + " ...");
    api("delete", { proj: name }, "POST").then(function (d) {
      showMsg((d.ok ? "✔ 已删除 " : "✘ ") + name, d.ok);
      load();
    }).catch(function (e) { showMsg("请求失败：" + e, false); });
  }

  function toggleDetail(name, tr) {
    expanded[name] = !expanded[name];
    load();
  }

  function buildPanel() {
    panel = mk("div", "position:fixed;left:0;top:0;right:0;bottom:0;background:#f0f2f5;z-index:9999;padding:24px;overflow:auto;display:none");
    panel.id = "xq-compose-panel";

    var head = mk("div", "display:flex;align-items:center;justify-content:space-between;margin-bottom:16px");
    head.appendChild(mk("div", "font-size:20px;font-weight:600", "Docker Compose"));
    var ops = mk("div");
    var add = mk("button", btnCss("#1890ff"), "新建项目");
    add.onclick = openCreate;
    var refresh = mk("button", btnCss(), "刷新");
    refresh.onclick = function () { load(); };
    var close = mk("button", btnCss(), "关闭");
    close.onclick = function () { panel.style.display = "none"; if (timer) { clearInterval(timer); timer = null; } };
    ops.appendChild(add); ops.appendChild(refresh); ops.appendChild(close);
    head.appendChild(ops);
    panel.appendChild(head);

    msgEl = mk("div", "margin-bottom:12px;color:#666;font-size:13px;min-height:18px", "");
    panel.appendChild(msgEl);

    var table = mk("table", "width:100%;background:#fff;border-radius:4px;border-collapse:collapse;font-size:13px");
    var thead = mk("thead");
    var htr = mk("tr");
    ["项目", "状态", "操作"].forEach(function (t) {
      htr.appendChild(mk("th", "text-align:left;padding:10px 12px;color:#999;font-weight:normal;border-bottom:1px solid #f0f0f0", t));
    });
    thead.appendChild(htr);
    table.appendChild(thead);
    tbody = mk("tbody");
    table.appendChild(tbody);
    panel.appendChild(table);

    panel.appendChild(mk("div", "margin-top:12px;color:#aaa;font-size:12px", "项目目录：@USB@/docker/<项目名>　｜　启动=up -d，停止=down，删除含目录清理"));
    document.body.appendChild(panel);
  }

  function renderRow(p) {
    var tr = mk("tr");
    tr.appendChild(mk("td", "padding:10px 12px;border-bottom:1px solid #f0f0f0;font-weight:500", p.name));

    var tdS = mk("td", "padding:10px 12px;border-bottom:1px solid #f0f0f0");
    var running = p.total > 0 && p.running === p.total;
    var partial = p.running > 0 && p.running < p.total;
    var bg = running ? "#f6ffed" : (partial ? "#fff7e6" : "#fff1f0");
    var fg = running ? "#52c41a" : (partial ? "#fa8c16" : "#f5222d");
    var label = running ? "运行中" : (partial ? "部分运行" : "已停止");
    tdS.appendChild(mk("span", "padding:1px 8px;border-radius:10px;background:" + bg + ";color:" + fg + ";font-size:12px", label + "（" + p.running + "/" + p.total + "）"));
    tr.appendChild(tdS);

    var tdO = mk("td", "padding:10px 12px;border-bottom:1px solid #f0f0f0");
    var b1 = mk("button", btnCss("#52c41a"), "启动"); b1.onclick = function () { act("up", p.name, "启动"); };
    var b2 = mk("button", btnCss("#fa8c16"), "停止"); b2.onclick = function () { act("down", p.name, "停止"); };
    var b3 = mk("button", btnCss(), "重启"); b3.onclick = function () { act("restart", p.name, "重启"); };
    var b4 = mk("button", btnCss(), "拉取"); b4.onclick = function () { act("pull", p.name, "拉取镜像"); };
    var b5 = mk("button", btnCss(), "日志"); b5.onclick = function () { openLogs(p.name); };
    var b6 = mk("button", btnCss(), "YAML"); b6.onclick = function () { openYaml(p.name); };
    var b7 = mk("button", btnCss(), "详情"); b7.onclick = function () { toggleDetail(p.name, tr); };
    var b8 = mk("button", btnCss("#f5222d"), "删除"); b8.onclick = function () { delProject(p.name); };
    [b1, b2, b3, b4, b5, b6, b7, b8].forEach(function (b) { tdO.appendChild(b); });
    tr.appendChild(tdO);
    tbody.appendChild(tr);

    if (expanded[p.name]) {
      var dtr = mk("tr");
      var td = mk("td", "padding:0 12px 12px 24px;border-bottom:1px solid #f0f0f0;background:#fafafa");
      td.colSpan = 3;
      var box = mk("div", "color:#999;font-size:12px", "加载容器...");
      td.appendChild(box);
      dtr.appendChild(td);
      tbody.appendChild(dtr);
      api("containers", { proj: p.name }).then(function (list) {
        if (!Array.isArray(list)) { box.textContent = "读取失败"; return; }
        if (!list.length) { box.textContent = "该项目当前没有任何容器"; return; }
        box.innerHTML = "";
        list.forEach(function (c) {
          var line = mk("div", "display:flex;gap:12px;padding:4px 0;border-bottom:1px dashed #eee;color:#333;font-size:12px");
          line.appendChild(mk("span", "width:180px;font-weight:500", c.name));
          line.appendChild(mk("span", "width:70px;color:" + (c.state === "running" ? "#52c41a" : "#999"), c.state));
          line.appendChild(mk("span", "flex:1", (c.status || "").trim()));
          line.appendChild(mk("span", "color:#999", c.image));
          box.appendChild(line);
        });
      }).catch(function () { box.textContent = "读取容器失败"; });
    }
  }

  function load() {
    if (!tbody) { return; }
    api("list").then(function (list) {
      if (!Array.isArray(list)) {
        showMsg("加载失败：" + (list && list.msg ? list.msg : "未知错误"), false);
        return;
      }
      tbody.innerHTML = "";
      if (!list.length) {
        var tr = mk("tr");
        var td = mk("td", "padding:14px 12px;color:#999", "没有找到 compose 项目，点右上角「新建项目」添加");
        td.colSpan = 3;
        tr.appendChild(td); tbody.appendChild(tr);
        return;
      }
      list.forEach(renderRow);
    }).catch(function (e) { showMsg("请求失败：" + e, false); });
  }

  function openPanel() {
    if (!panel) { buildPanel(); }
    panel.style.display = "block";
    load();
    if (timer) { clearInterval(timer); }
    timer = setInterval(load, 5000);
  }

  function injectMenu() {
    if (document.getElementById("xq-compose-menu")) { return; }
    var ul = document.querySelector(".ant-layout-sider .ant-menu") || document.querySelector(".ant-menu");
    if (!ul) { return; }
    var collapsed = ul.className.indexOf("ant-menu-inline-collapsed") >= 0;
    var li = document.createElement("li");
    li.id = "xq-compose-menu";
    li.className = "ant-menu-item";
    li.title = "Docker Compose";
    li.style.cssText = "display:flex;align-items:center;padding:0 16px;height:40px;line-height:40px;cursor:pointer;white-space:nowrap;overflow:hidden;border-radius:6px;margin:2px 8px";
    li.innerHTML = '<svg viewBox="0 0 24 24" width="15" height="15" fill="currentColor" style="margin-right:10px;vertical-align:-2px;flex:none"><path d="M12 2.6l9 4.6-9 4.6-9-4.6 9-4.6zm0 10.2l9 4.6-9 4.6-9-4.6 9-4.6z"/></svg><span class="xq-label">Docker Compose</span>';
    if (collapsed) { li.querySelector(".xq-label").style.display = "none"; }
    li.onclick = function (e) { e.preventDefault(); e.stopPropagation(); openPanel(); };
    ul.appendChild(li);
  }

  function loop() { injectMenu(); setTimeout(loop, 800); }

  if (document.readyState === "complete" || document.readyState === "interactive") { setTimeout(loop, 500); }
  else { document.addEventListener("DOMContentLoaded", function () { setTimeout(loop, 500); }); }
})();
