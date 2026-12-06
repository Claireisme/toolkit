// 工具箱前端：无构建步骤。工具定义在 tools/<id>.json，目录在 tools/index.json。
// 路由：#/ 目录，#/t/<id> 工具安装向导。安装命令中的 {origin} 替换为本站地址，
// 这样所有下载都走本站（大陆服务器无需访问 GitHub）。
(function () {
  "use strict";
  var app = document.getElementById("app");
  var cache = {};

  function esc(s) {
    return String(s).replace(/[&<>"']/g, function (c) {
      return { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c];
    });
  }

  function load(path) {
    if (!cache[path]) {
      cache[path] = fetch(path, { cache: "no-cache" }).then(function (r) {
        if (!r.ok) throw new Error(path + " " + r.status);
        return r.json();
      });
    }
    return cache[path];
  }

  // 条件：{键: 值}，值以 ! 开头表示“不等于”（未回答也算不等于）
  function matches(when, answers) {
    if (!when) return true;
    return Object.keys(when).every(function (k) {
      var v = when[k];
      if (typeof v === "string" && v.charAt(0) === "!") return answers[k] !== v.slice(1);
      return answers[k] === v;
    });
  }

  // 字段值进入 shell 命令，只允许安全字符（域名、邮箱等）
  var SAFE = /^[A-Za-z0-9][A-Za-z0-9._@+-]*$/;

  // 工具图标（tools/<id>.json 的 icon，本站相对路径）；没有时不显示
  function icon(t, cls) {
    return t.icon ? '<img class="' + cls + '" src="' + esc(t.icon) + '" alt="" width="40" height="40" loading="lazy">' : "";
  }

  function renderCatalog() {
    load("tools/index.json").then(function (idx) {
      return Promise.all(idx.tools.map(function (id) { return load("tools/" + id + ".json"); }));
    }).then(function (tools) {
      document.title = "工具箱 · 一条命令装好服务器软件";
      app.innerHTML =
        '<div class="grid">' +
        tools.map(function (t) {
          return '<a class="card" href="#/t/' + esc(t.id) + '"><div class="card-head">' + icon(t, "icon") + "<h3>" + esc(t.name) + "</h3></div><p>" + esc(t.tagline) +
            '</p><div class="tags">' + (t.tags || []).map(function (g) { return '<span class="tag">' + esc(g) + "</span>"; }).join("") +
            "</div></a>";
        }).join("") +
        "</div>";
    }).catch(showError);
  }

  function renderTool(id) {
    load("tools/" + id + ".json").then(function (t) {
      document.title = t.name + " · 工具箱";
      var answers = {};
      var values = {};

      function draw() {
        var html = '<a class="back" href="#/">← 全部工具</a><div class="tool-head"><div class="title">' + icon(t, "icon icon-lg") + "<h1>" + esc(t.name) + "</h1></div><p>" +
          esc(t.tagline) + "</p></div>";
        if (t.features) html += '<ul class="features">' + t.features.map(function (f) { return "<li>" + esc(f) + "</li>"; }).join("") + "</ul>";

        // 逐步显示问题：前一步答完才显示下一步
        var n = 0, complete = true;
        t.steps.forEach(function (s) {
          if (!complete || !matches(s.when, answers)) return;
          n++;
          html += '<section class="panel"><p class="step-title"><span class="n">' + n + "</span>" + esc(s.question) + '</p><div class="options">' +
            s.options.map(function (o) {
              return '<button class="opt" data-step="' + esc(s.id) + '" data-value="' + esc(o.value) + '" aria-pressed="' +
                (answers[s.id] === o.value) + '"><b>' + esc(o.label) + "</b>" + (o.hint ? "<span>" + esc(o.hint) + "</span>" : "") + "</button>";
            }).join("") + "</div></section>";
          if (answers[s.id] === undefined) complete = false;
        });

        var result = complete && t.results.filter(function (r) { return matches(r.when, answers); })[0];
        if (result) {
          var fields = (t.fields || []).filter(function (f) { return matches(f.when, answers); });
          var cmd = buildCommand(result, fields);
          html += '<section class="panel"><p class="step-title"><span class="n">' + (n + 1) + "</span>复制安装命令" +
            (result.status === "ready" ? '<span class="status ready">可用</span>' : '<span class="status soon">开发中</span>') + "</p>";
          if (result.note) html += '<div class="notice">' + esc(result.note) + "</div>";
          if (fields.length && result.status === "ready") {
            html += '<div class="fields">' + fields.map(function (f) {
              var v = values[f.id] || "";
              var bad = v && !SAFE.test(v);
              return '<div class="field' + (bad ? " invalid" : "") + '"><label for="f-' + esc(f.id) + '">' + esc(f.label) + '（可选）</label><input id="f-' +
                esc(f.id) + '" data-field="' + esc(f.id) + '" placeholder="' + esc(f.placeholder || "") + '" value="' + esc(v) +
                '" autocomplete="off" spellcheck="false"><small>' + esc(bad ? "只能包含字母、数字和 . _ @ + -" : f.help || "") + "</small></div>";
            }).join("") + "</div><br>";
          }
          html += '<div class="cmd' + (result.status === "ready" ? "" : " disabled") + '"><code id="cmd">' + esc(cmd) + "</code>" +
            (result.status === "ready" ? '<button class="btn" id="copy">复制</button>' : "") + "</div>";
          if (result.before || result.after) {
            html += '<div class="lists">';
            if (result.before) html += "<div><h4>安装前</h4><ol>" + result.before.map(li).join("") + "</ol></div>";
            if (result.after) html += "<div><h4>安装后</h4><ol>" + result.after.map(li).join("") + "</ol></div>";
            html += "</div>";
          }
          // script：脚本地址（未镜像、直接用上游脚本的工具），默认是本站短链接
          var script = t.script || location.origin + "/" + t.id;
          html += '<p class="links">想先看看脚本：<a href="' + esc(script) + '" target="_blank" rel="noopener">' +
            esc(script.replace(/^https:\/\//, "")) + "</a>" + (t.repo ? ' · 源码：<a href="https://github.com/' + esc(t.repo) +
            '" target="_blank" rel="noopener">github.com/' + esc(t.repo) + "</a>" : "") + "</p></section>";
        }
        app.innerHTML = html;
        bind();
      }

      function li(s) { return "<li>" + esc(s) + "</li>"; }

      function buildCommand(result, fields) {
        var cmd = result.command.split("{origin}").join(location.origin);
        if (result.status !== "ready") return cmd;
        var args = [];
        fields.forEach(function (f) {
          var v = values[f.id];
          if (v && SAFE.test(v)) args.push(f.flag + " " + v);
        });
        // 所有字段都填了才能不询问直接安装
        if (result.yesFlag && fields.length && args.length === fields.length) args.push(result.yesFlag);
        if (!args.length) return cmd;
        return cmd.indexOf(" sh -s -- ") >= 0 ? cmd + " " + args.join(" ") : cmd.replace(/\| sh$/, "| sh -s -- " + args.join(" "));
      }

      function bind() {
        Array.prototype.forEach.call(app.querySelectorAll(".opt"), function (b) {
          b.addEventListener("click", function () {
            var step = b.getAttribute("data-step");
            answers[step] = b.getAttribute("data-value");
            // 改了前面的答案，清掉它之后的回答
            var after = false;
            t.steps.forEach(function (s) { if (after) delete answers[s.id]; if (s.id === step) after = true; });
            draw();
          });
        });
        Array.prototype.forEach.call(app.querySelectorAll("input[data-field]"), function (inp) {
          inp.addEventListener("input", function () {
            values[inp.getAttribute("data-field")] = inp.value.trim();
            var pos = inp.selectionStart, fid = inp.id;
            draw();
            var again = document.getElementById(fid);
            if (again) { again.focus(); again.setSelectionRange(pos, pos); }
          });
        });
        var copy = document.getElementById("copy");
        if (copy) copy.addEventListener("click", function () {
          var text = document.getElementById("cmd").textContent;
          var done = function () { copy.textContent = "已复制"; copy.classList.add("done"); setTimeout(function () { copy.textContent = "复制"; copy.classList.remove("done"); }, 1600); };
          if (navigator.clipboard && window.isSecureContext) navigator.clipboard.writeText(text).then(done, fallback);
          else fallback();
          function fallback() {
            var r = document.createRange(); r.selectNodeContents(document.getElementById("cmd"));
            var sel = getSelection(); sel.removeAllRanges(); sel.addRange(r);
            try { document.execCommand("copy"); done(); } catch (e) { copy.textContent = "请手动复制"; }
          }
        });
      }

      draw();
    }).catch(showError);
  }

  function showError(e) {
    app.innerHTML = '<div class="notice">加载失败：' + esc(e.message || e) + '。<a href="#/">返回目录</a></div>';
  }

  function route() {
    var m = location.hash.match(/^#\/t\/([a-z0-9-]+)$/);
    if (m) renderTool(m[1]); else renderCatalog();
    window.scrollTo(0, 0);
  }
  window.addEventListener("hashchange", route);
  route();
})();
