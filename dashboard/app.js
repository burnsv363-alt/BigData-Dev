(function () {
  "use strict";

  var DATA = null;
  var CHARTS = {};
  var ACTIVE_GANTT_EXP = "serial";
  var ACTIVE_TIMELINE_EXP = "concurrent";
  var POLL_TIMER = null;
  var COLLATOR = new Intl.Collator("zh-CN", { numeric: true, sensitivity: "base" });

  var EXP_LABELS = {
    serial: "串行 mr",
    concurrent: "队列内并发 mr",
    hive_solo: "单跑 Hive",
    cross_queue: "跨队列争用 mr+hive"
  };

  function el(tag, className, text) {
    var node = document.createElement(tag);
    if (className) node.className = className;
    if (text !== undefined && text !== null) node.textContent = String(text);
    return node;
  }

  function formatNum(val) {
    var n = Number(val);
    return Number.isFinite(n) ? n.toLocaleString("zh-CN") : "--";
  }

  function formatBytesMB(bytes) {
    return (Number(bytes) / (1024 * 1024)).toFixed(2) + " MB";
  }

  /* ---------------- Theme Management ---------------- */
  function getThemeMeta() {
    return document.querySelector('meta[name="color-scheme"]');
  }

  function getSavedThemeMode() {
    try {
      var saved = localStorage.getItem("project4-color-scheme");
      return saved === "light" || saved === "dark" ? saved : "system";
    } catch (e) {
      return "system";
    }
  }

  function getResolvedTheme() {
    var mode = getSavedThemeMode();
    if (mode === "light" || mode === "dark") return mode;
    return window.matchMedia("(prefers-color-scheme: dark)").matches ? "dark" : "light";
  }

  function getChartPalette() {
    var dark = getResolvedTheme() === "dark";
    return {
      dark: dark,
      bg: dark ? "#131c2e" : "#ffffff",
      text: dark ? "#f8fafc" : "#0f172a",
      muted: dark ? "#94a3b8" : "#475569",
      splitLine: dark ? "#24324d" : "#e2e8f0",
      mr: dark ? "#38bdf8" : "#0284c7",
      hive: dark ? "#fbbf24" : "#d97706",
      ok: dark ? "#22c55e" : "#15803d",
      bad: dark ? "#ef4444" : "#b91c1c",
      purple: dark ? "#a78bfa" : "#7c3aed"
    };
  }

  function applyThemeMode(mode) {
    var meta = getThemeMeta();
    try {
      if (mode === "system") {
        localStorage.removeItem("project4-color-scheme");
      } else {
        localStorage.setItem("project4-color-scheme", mode);
      }
    } catch (e) {}
    meta.content = mode === "system" ? "light dark" : mode;
    var btns = document.querySelectorAll(".theme-btn");
    btns.forEach(function (btn) {
      btn.setAttribute("aria-pressed", btn.dataset.theme === mode ? "true" : "false");
    });
    renderAllCharts();
  }

  function initTheme() {
    var current = getSavedThemeMode();
    applyThemeMode(current);
    document.querySelectorAll(".theme-btn").forEach(function (btn) {
      btn.addEventListener("click", function () {
        applyThemeMode(btn.dataset.theme);
      });
    });
    var mql = window.matchMedia("(prefers-color-scheme: dark)");
    if (mql.addEventListener) {
      mql.addEventListener("change", function () {
        if (getSavedThemeMode() === "system") renderAllCharts();
      });
    }
    window.addEventListener("storage", function (ev) {
      if (ev.key === "project4-color-scheme") {
        applyThemeMode(getSavedThemeMode());
      }
    });
  }

  /* ---------------- Tabs (Accessible Pattern) ---------------- */
  function initTabs() {
    var tabs = Array.prototype.slice.call(document.querySelectorAll('[role="tab"]'));
    var panels = Array.prototype.slice.call(document.querySelectorAll('[role="tabpanel"]'));

    function activateTab(targetTab, focusTab) {
      tabs.forEach(function (t) {
        var selected = t === targetTab;
        t.setAttribute("aria-selected", selected ? "true" : "false");
        t.tabIndex = selected ? 0 : -1;
      });
      panels.forEach(function (p) {
        var match = p.getAttribute("aria-labelledby") === targetTab.id;
        if (match) {
          p.removeAttribute("hidden");
          p.tabIndex = 0;
        } else {
          p.setAttribute("hidden", "until-found");
          p.removeAttribute("tabindex");
        }
      });
      if (focusTab) targetTab.focus();
      requestAnimationFrame(function () {
        Object.keys(CHARTS).forEach(function (k) {
          if (CHARTS[k]) CHARTS[k].resize();
        });
      });
    }

    tabs.forEach(function (tab, idx) {
      tab.addEventListener("click", function () {
        activateTab(tab, false);
      });
      tab.addEventListener("keydown", function (ev) {
        var nextIdx = idx;
        if (ev.key === "ArrowRight") nextIdx = (idx + 1) % tabs.length;
        else if (ev.key === "ArrowLeft") nextIdx = (idx - 1 + tabs.length) % tabs.length;
        else if (ev.key === "Home") nextIdx = 0;
        else if (ev.key === "End") nextIdx = tabs.length - 1;
        else return;
        ev.preventDefault();
        activateTab(tabs[nextIdx], true);
      });
    });

    panels.forEach(function (panel) {
      panel.addEventListener("beforematch", function () {
        var owner = document.getElementById(panel.getAttribute("aria-labelledby"));
        if (owner) activateTab(owner, false);
      });
    });
  }

  /* ---------------- ECharts Helper ---------------- */
  function getChart(id) {
    if (!window.echarts) return null;
    var dom = document.getElementById(id);
    if (!dom) return null;
    if (!CHARTS[id]) {
      CHARTS[id] = window.echarts.init(dom);
      if (window.ResizeObserver) {
        var ro = new ResizeObserver(function () {
          if (dom.clientWidth > 0 && dom.clientHeight > 0 && CHARTS[id]) {
            CHARTS[id].resize();
          }
        });
        ro.observe(dom);
      }
    }
    return CHARTS[id];
  }

  function baseToolbox(pal) {
    return {
      right: 8,
      top: 0,
      feature: {
        saveAsImage: {
          pixelRatio: 2,
          title: "导出高清 PNG",
          backgroundColor: pal.bg
        }
      },
      iconStyle: { borderColor: pal.muted }
    };
  }

  /* ---------------- Data Loading ---------------- */
  async function loadProjectData() {
    if (window.location.protocol !== "file:") {
      try {
        var resp = await fetch("./data/metrics-export.json", { cache: "no-store" });
        if (resp.ok) {
          DATA = await resp.json();
          return;
        }
      } catch (e) {}
    }
    if (window.PROJECT4_DATA) {
      DATA = window.PROJECT4_DATA;
    }
  }

  /* ---------------- Overview Rendering ---------------- */
  function renderOverviewHeaderAndCards() {
    if (!DATA) return;
    var srcLabel = document.getElementById("data-source-label");
    var isBaseline = DATA.source !== "cluster_live_export";
    srcLabel.textContent = (isBaseline ? "基线快照" : "集群实测导出") + " · 更新于 " + (DATA.generated_at || "--");
    document.getElementById("baseline-banner").hidden = !isBaseline;

    var cluster = DATA.cluster || {};
    document.getElementById("kpi-cluster-ram").textContent = (cluster.total_container_mb || 1024) + " MB";
    document.getElementById("kpi-cluster-meta").textContent = "2 个 NodeManager · " + (cluster.total_container_vcores || 4) + " vCores";

    var exps = DATA.experiments || {};
    var sWall = (exps.serial && exps.serial.wall_elapsed_s) || 0;
    var cWall = (exps.concurrent && exps.concurrent.wall_elapsed_s) || 0;
    if (sWall > 0 && cWall > 0) {
      var savedNum = ((sWall - cWall) / sWall) * 100;
      document.getElementById("kpi-speedup").textContent = (savedNum >= 0 ? "-" : "+") + Math.abs(savedNum).toFixed(1) + "%";
      document.getElementById("kpi-speedup-meta").textContent = "串行 " + sWall + "s → 并发 " + cWall + "s";
    }

    var jobs = DATA.jobs || [];
    document.getElementById("kpi-job-count").textContent = jobs.length + " 条";
    var okJobs = jobs.filter(function (j) { return j.status === "SUCCEEDED"; }).length;
    document.getElementById("kpi-job-meta").textContent = "SUCCEEDED " + okJobs + " / " + jobs.length + " · HBase job_metrics";

    // Node cards
    var nodeGrid = document.getElementById("cluster-node-grid");
    nodeGrid.innerHTML = "";
    (cluster.nodes || []).forEach(function (n) {
      var box = el("div", "node-box");
      var top = el("div", "node-title");
      top.appendChild(el("span", "", n.host));
      top.appendChild(el("span", "node-ip", n.ip));
      box.appendChild(top);
      var spec = n.cores + " 核 · " + n.ram_mb + " MB RAM";
      if (n.nm_mem_mb > 0) {
        spec += " · YARN " + n.nm_mem_mb + " MB / " + n.nm_vcores + " vCore";
      }
      box.appendChild(el("div", "node-ip", spec));
      var tags = el("div", "role-tags");
      (n.roles || []).forEach(function (r) {
        tags.appendChild(el("span", "role-tag", r));
      });
      box.appendChild(tags);
      nodeGrid.appendChild(box);
    });

    // Queue bars
    var qBox = document.getElementById("queue-quota-bars");
    qBox.innerHTML = "";
    (cluster.queues || []).forEach(function (q) {
      var row = el("div", "queue-row");
      var top = el("div", "queue-row-top");
      var left = el("span", "queue-name", "root." + q.name);
      var right = el("span", "node-ip", "保底容量 " + q.capacity_pct + "% · 弹性上限 " + q.max_capacity_pct + "% · " + q.purpose);
      top.appendChild(left);
      top.appendChild(right);
      row.appendChild(top);

      var track = el("div", "meter-track");
      var fill = el("div", "meter-fill " + (q.name === "mr" ? "is-mr" : "is-hive"));
      fill.style.width = q.capacity_pct + "%";
      var maxMark = el("div", "meter-max-marker");
      maxMark.style.left = q.max_capacity_pct + "%";
      maxMark.title = "Maximum Capacity " + q.max_capacity_pct + "%";
      track.appendChild(fill);
      track.appendChild(maxMark);
      row.appendChild(track);
      qBox.appendChild(row);
    });

    // Defense takeaways
    var defList = document.getElementById("defense-summary-list");
    defList.innerHTML = "";
    var cross = exps.cross_queue || {};
    var crossWallText = cross.wall_elapsed_s > 0
      ? "跨队列并发整批耗时 " + cross.wall_elapsed_s + "s，mr 与 hive 各自守住保底配额。"
      : "跨队列实验待在集群运行 run-cross-queue.sh 后自动填入实测耗时。";
    var bullets = [
      "资源怎么分配：2 台 NodeManager 共 1024 MB 与 4 vCore，CapacityScheduler 按 mr 60% 和 hive 40% 切分，AM 占 128 MB，Map 与 Reduce 容器各占 256 MB。",
      "并发为什么快或慢：串行 " + sWall + "s 降至并发 " + cWall + "s 是多任务时间重叠；但单作业变慢是因为 3 个 AM 先占 384 MB，剩余内存同时只能并行 2 个 Map 容器，导致排队争用。",
      "队列起了什么作用：空闲时允许 mr 借用至 90%、hive 借用至 70% 提升利用率；并发冲突时则隔离出保底容量，防止某一业务饿死。" + crossWallText
    ];
    bullets.forEach(function (b) {
      defList.appendChild(el("li", "", b));
    });
  }

  function renderOverviewCharts() {
    if (!DATA) return;
    var pal = getChartPalette();
    var exps = DATA.experiments || {};
    var order = ["serial", "concurrent", "hive_solo", "cross_queue"];

    // Chart 1: Wall vs Average Job Elapsed
    var c1 = getChart("chart-wall-vs-job");
    if (c1) {
      var names = [];
      var walls = [];
      var avgJobs = [];
      var sumJobs = [];
      order.forEach(function (k) {
        var exp = exps[k] || {};
        var jobs = exp.jobs || [];
        names.push(EXP_LABELS[k]);
        walls.push(Number(exp.wall_elapsed_s || 0));
        var totalJobS = jobs.reduce(function (acc, j) { return acc + Number(j.elapsed_ms || 0) / 1000; }, 0);
        sumJobs.push(Number(totalJobS.toFixed(1)));
        avgJobs.push(jobs.length ? Number((totalJobS / jobs.length).toFixed(1)) : 0);
      });
      c1.setOption({
        backgroundColor: pal.bg,
        toolbox: baseToolbox(pal),
        tooltip: { trigger: "axis", axisPointer: { type: "shadow" } },
        legend: { top: 2, textStyle: { color: pal.muted } },
        grid: { left: 48, right: 20, top: 44, bottom: 32 },
        xAxis: { type: "category", data: names, axisLabel: { color: pal.muted, interval: 0 } },
        yAxis: { type: "value", name: "秒 (s)", nameTextStyle: { color: pal.muted }, axisLabel: { color: pal.muted }, splitLine: { lineStyle: { color: pal.splitLine } } },
        series: [
          { name: "整批墙钟耗时", type: "bar", data: walls, itemStyle: { color: pal.mr }, label: { show: true, position: "top", color: pal.text } },
          { name: "作业累计耗时", type: "bar", data: sumJobs, itemStyle: { color: pal.hive }, label: { show: true, position: "top", color: pal.text } },
          { name: "单作业平均耗时", type: "bar", data: avgJobs, itemStyle: { color: pal.ok }, label: { show: true, position: "top", color: pal.text } }
        ]
      }, true);
    }

    // Chart 2: Resource Usage
    var c2 = getChart("chart-resource-usage");
    if (c2) {
      var xLabels = [];
      var vcores = [];
      var mbs = [];
      order.forEach(function (k) {
        var jobs = (exps[k] && exps[k].jobs) || [];
        xLabels.push(EXP_LABELS[k]);
        vcores.push(jobs.reduce(function (a, j) { return a + Number(j.vcore_seconds || 0); }, 0));
        mbs.push(Math.round(jobs.reduce(function (a, j) { return a + Number(j.memory_mb_seconds || 0); }, 0) / 1000));
      });
      c2.setOption({
        backgroundColor: pal.bg,
        toolbox: baseToolbox(pal),
        tooltip: { trigger: "axis", axisPointer: { type: "shadow" } },
        legend: { top: 2, left: "center", textStyle: { color: pal.muted } },
        grid: { left: 52, right: 56, top: 58, bottom: 32 },
        xAxis: { type: "category", data: xLabels, axisLabel: { color: pal.muted, interval: 0 } },
        yAxis: [
          { type: "value", name: "vcore-s", nameGap: 12, nameTextStyle: { color: pal.muted }, axisLabel: { color: pal.muted }, splitLine: { lineStyle: { color: pal.splitLine } } },
          { type: "value", name: "千MB·秒", nameGap: 12, nameTextStyle: { color: pal.muted }, axisLabel: { color: pal.muted }, splitLine: { show: false } }
        ],
        series: [
          { name: "vcore-seconds", type: "bar", data: vcores, itemStyle: { color: pal.purple }, label: { show: true, position: "top", color: pal.text } },
          { name: "MB-seconds (千)", type: "bar", yAxisIndex: 1, data: mbs, itemStyle: { color: pal.mr }, label: { show: true, position: "top", color: pal.text } }
        ]
      }, true);
    }

    renderGanttChart();
    renderTimelineChart();
  }

  function renderGanttChart() {
    var c = getChart("chart-gantt");
    if (!c || !DATA) return;
    var pal = getChartPalette();
    var exp = (DATA.experiments && DATA.experiments[ACTIVE_GANTT_EXP]) || {};
    var jobs = (exp.jobs || []).slice().sort(function (a, b) {
      return Number(a.start_ms || 0) - Number(b.start_ms || 0);
    });

    if (!jobs.length) {
      c.setOption({
        backgroundColor: pal.bg,
        title: { text: "该实验场景暂无记录（请在集群运行对应脚本后同步）", left: "center", top: "middle", textStyle: { color: pal.muted, fontSize: 13 } },
        xAxis: { show: false },
        yAxis: { show: false },
        series: []
      }, true);
      return;
    }

    var minStart = Math.min.apply(null, jobs.map(function (j) { return Number(j.submit_ms || j.start_ms || 0); }));
    var categories = jobs.map(function (j) { return j.type + " (" + j.queue + ")"; });
    var dataItems = jobs.map(function (j, idx) {
      var s = (Number(j.start_ms || j.submit_ms) - minStart) / 1000;
      var e = (Number(j.finish_ms) - minStart) / 1000;
      return {
        value: [idx, Number(s.toFixed(1)), Number(e.toFixed(1)), Number((Number(j.elapsed_ms) / 1000).toFixed(1))],
        job: j,
        itemStyle: { color: j.queue === "hive" ? pal.hive : pal.mr }
      };
    });

    c.setOption({
      backgroundColor: pal.bg,
      toolbox: baseToolbox(pal),
      tooltip: {
        formatter: function (params) {
          var j = params.data.job;
          return j.type + "<br>Application: " + j.job_id + "<br>队列: " + j.queue +
            "<br>耗时: " + (Number(j.elapsed_ms) / 1000).toFixed(1) + " s (" + j.elapsed_ms + " ms)" +
            "<br>Map/Reduce: " + j.map_tasks + " / " + j.reduce_tasks;
        }
      },
      grid: { left: 168, right: 24, top: 36, bottom: 44 },
      xAxis: { type: "value", name: "相对起跑时间 (s)", nameLocation: "middle", nameGap: 25, nameTextStyle: { color: pal.muted }, axisLabel: { color: pal.muted }, splitLine: { lineStyle: { color: pal.splitLine } } },
      yAxis: { type: "category", data: categories, inverse: true, axisLabel: { color: pal.text, fontSize: 11 } },
      series: [{
        type: "custom",
        renderItem: function (params, api) {
          var categoryIndex = api.value(0);
          var start = api.coord([api.value(1), categoryIndex]);
          var end = api.coord([api.value(2), categoryIndex]);
          var height = api.size([0, 1])[1] * 0.56;
          var rectShape = window.echarts.graphic.clipRectByRect({
            x: start[0],
            y: start[1] - height / 2,
            width: Math.max(4, end[0] - start[0]),
            height: height
          }, {
            x: params.coordSys.x,
            y: params.coordSys.y,
            width: params.coordSys.width,
            height: params.coordSys.height
          });
          return rectShape && { type: "rect", shape: rectShape, style: api.style() };
        },
        encode: { x: [1, 2], y: 0 },
        data: dataItems
      }]
    }, true);
  }

  function renderTimelineChart() {
    var c = getChart("chart-queue-timeline");
    if (!c || !DATA) return;
    var pal = getChartPalette();
    var exp = (DATA.experiments && DATA.experiments[ACTIVE_TIMELINE_EXP]) || {};
    var tl = exp.timeline || [];

    if (!tl.length) {
      c.setOption({
        backgroundColor: pal.bg,
        title: { text: "当前快照未包含 3 秒采样时间线（重跑新脚本后自动生成）", left: "center", top: "middle", textStyle: { color: pal.muted, fontSize: 13 } },
        xAxis: { show: false },
        yAxis: { show: false },
        series: []
      }, true);
      return;
    }

    var x = tl.map(function (r) { return r.offset_s + "s"; });
    var mrMem = tl.map(function (r) { return r.mr_mem_mb; });
    var hiveMem = tl.map(function (r) { return r.hive_mem_mb; });
    c.setOption({
      backgroundColor: pal.bg,
      toolbox: baseToolbox(pal),
      tooltip: { trigger: "axis" },
      legend: { top: 2, textStyle: { color: pal.muted } },
      grid: { left: 52, right: 20, top: 44, bottom: 32 },
      xAxis: { type: "category", data: x, axisLabel: { color: pal.muted } },
      yAxis: { type: "value", max: 1024, name: "MB", nameTextStyle: { color: pal.muted }, axisLabel: { color: pal.muted }, splitLine: { lineStyle: { color: pal.splitLine } } },
      series: [
        { name: "mr 队列占用 (MB)", type: "line", stack: "mem", areaStyle: { opacity: 0.28 }, smooth: true, data: mrMem, itemStyle: { color: pal.mr } },
        { name: "hive 队列占用 (MB)", type: "line", stack: "mem", areaStyle: { opacity: 0.28 }, smooth: true, data: hiveMem, itemStyle: { color: pal.hive } }
      ]
    }, true);
  }

  /* ---------------- HBase Table & Filter ---------------- */
  function getFilteredJobs() {
    if (!DATA) return [];
    var fType = document.getElementById("filter-type").value;
    var fExp = document.getElementById("filter-experiment").value;
    var fQueue = document.getElementById("filter-queue").value;
    var fFrom = document.getElementById("filter-from").value.trim();
    var fTo = document.getElementById("filter-to").value.trim();
    var fSearch = document.getElementById("filter-search").value.trim().toLowerCase();

    var cmdParts = ['java -cp "/opt/project4/project4.jar:$(hbase classpath)" edu.henau.bigdata.project4.MetricsQuery'];
    if (fType) cmdParts.push("--type " + fType);
    if (fExp) cmdParts.push("--experiment " + fExp);
    if (fFrom) cmdParts.push("--from " + fFrom);
    if (fTo) cmdParts.push("--to " + fTo);
    cmdParts.push("--format table");
    document.getElementById("hbase-cli-preview").textContent = cmdParts.join(" ");

    return (DATA.jobs || []).filter(function (j) {
      if (fType && String(j.row_key || "").indexOf(fType) !== 0 && String(j.type || "").indexOf(fType) !== 0) return false;
      if (fExp && j.experiment !== fExp) return false;
      if (fQueue && j.queue !== fQueue) return false;
      if (fFrom && String(j.submit_stamp || "") < fFrom) return false;
      if (fTo && String(j.submit_stamp || "") > fTo) return false;
      if (fSearch) {
        var hay = (j.row_key + " " + j.job_id + " " + j.type + " " + j.experiment).toLowerCase();
        if (hay.indexOf(fSearch) < 0) return false;
      }
      return true;
    });
  }

  function statusChip(statusText) {
    var st = String(statusText || "UNKNOWN").toUpperCase();
    var cls = "status-chip ";
    if (st === "SUCCEEDED" || st === "RUNNING") cls += "is-ok";
    else if (st === "ACCEPTED" || st === "SUBMITTED") cls += "is-warn";
    else cls += "is-bad";
    return el("span", cls, st);
  }

  function renderHBaseTable() {
    var tbody = document.getElementById("hbase-metrics-tbody");
    tbody.innerHTML = "";
    var rows = getFilteredJobs().slice().sort(function (a, b) {
      return Number(b.elapsed_ms || 0) - Number(a.elapsed_ms || 0);
    });
    rows.forEach(function (j) {
      var tr = document.createElement("tr");
      var tdRow = el("td", "mono", j.row_key);
      var tdId = el("td", "mono", j.job_id);
      var tdExp = el("td", "", j.experiment || "default");
      var tdQ = el("td", "mono", j.queue);
      var tdSt = document.createElement("td");
      tdSt.appendChild(statusChip(j.status));

      function numTd(val) {
        var td = el("td", "num", formatNum(val));
        td.dataset.value = String(Number(val || 0));
        return td;
      }

      tr.appendChild(tdRow);
      tr.appendChild(tdId);
      tr.appendChild(tdExp);
      tr.appendChild(tdQ);
      tr.appendChild(tdSt);
      tr.appendChild(numTd(j.elapsed_ms));
      tr.appendChild(numTd(j.vcore_seconds));
      tr.appendChild(numTd(j.memory_mb_seconds));
      tr.appendChild(numTd(j.map_tasks));
      tr.appendChild(numTd(j.reduce_tasks));
      tr.appendChild(numTd(j.containers));
      tbody.appendChild(tr);
    });
    document.getElementById("hbase-table-status").textContent = "已显示 " + rows.length + " 条指标记录";
  }

  function initSortableTable() {
    var table = document.getElementById("hbase-metrics-table");
    var tbody = table.tBodies[0];
    var statusEl = document.getElementById("hbase-table-status");

    function sortByButton(btn) {
      var th = btn.closest("th");
      var dir = th.getAttribute("aria-sort") === "ascending" ? "descending" : "ascending";
      Array.prototype.forEach.call(table.tHead.rows[0].cells, function (cell) {
        cell.removeAttribute("aria-sort");
      });
      th.setAttribute("aria-sort", dir);
      var idx = th.cellIndex;
      var type = th.dataset.type || "text";
      var factor = dir === "ascending" ? 1 : -1;
      var rows = Array.prototype.slice.call(tbody.rows);
      rows.sort(function (a, b) {
        var va = a.cells[idx].dataset.value !== undefined ? a.cells[idx].dataset.value : a.cells[idx].textContent.trim();
        var vb = b.cells[idx].dataset.value !== undefined ? b.cells[idx].dataset.value : b.cells[idx].textContent.trim();
        if (type === "number") return factor * (Number(va) - Number(vb));
        return factor * COLLATOR.compare(va, vb);
      });
      rows.forEach(function (r) {
        if (typeof tbody.moveBefore === "function") tbody.moveBefore(r, null);
        else tbody.appendChild(r);
      });
      statusEl.textContent = "已按 " + btn.textContent.trim() + " " + (dir === "ascending" ? "升序" : "降序") + "排列，共 " + rows.length + " 行";
    }

    table.tHead.querySelectorAll("th button").forEach(function (btn) {
      btn.addEventListener("click", function () {
        sortByButton(btn);
      });
    });

    ["filter-type", "filter-experiment", "filter-queue", "filter-from", "filter-to", "filter-search"].forEach(function (id) {
      document.getElementById(id).addEventListener("input", renderHBaseTable);
      document.getElementById(id).addEventListener("change", renderHBaseTable);
    });
    document.getElementById("filter-reset-btn").addEventListener("click", function () {
      document.getElementById("hbase-filter-form").reset();
      renderHBaseTable();
    });
  }

  /* ---------------- Calgary Analytics & Hive Reconciliation ---------------- */
  function renderAnalyticsShards() {
    if (!DATA || !DATA.analytics) return;
    var container = document.getElementById("dataset-shard-cards");
    container.innerHTML = "";
    (DATA.analytics.dataset_shards || []).forEach(function (s) {
      var card = el("article", "shard-card");
      var head = el("div", "shard-head");
      head.appendChild(el("strong", "", s.hdfs_path));
      head.appendChild(el("span", "badge", formatBytesMB(s.bytes)));
      card.appendChild(head);
      card.appendChild(el("div", "shard-meta", "时间范围: " + s.range));
      card.appendChild(el("div", "shard-meta", "总行 " + formatNum(s.total_lines) + " · 合格 " + formatNum(s.ok_lines) + " · 丢弃 " + formatNum(s.bad_lines)));
      container.appendChild(card);
    });
  }

  function renderAnalyticsCharts() {
    if (!DATA || !DATA.analytics) return;
    var pal = getChartPalette();
    var a = DATA.analytics;

    // Status reconciliation
    var mrMap = a.mr_status_counts || {};
    var hiveMap = a.hive_status_counts || {};
    var codes = Array.from(new Set(Object.keys(mrMap).concat(Object.keys(hiveMap)))).sort();
    var mrTotal = codes.reduce(function (acc, c) { return acc + Number(mrMap[c] || 0); }, 0);
    var hiveTotal = codes.reduce(function (acc, c) { return acc + Number(hiveMap[c] || 0); }, 0);
    var match = mrTotal > 0 && mrTotal === hiveTotal && codes.every(function (c) { return Number(mrMap[c] || 0) === Number(hiveMap[c] || 0); });
    document.getElementById("reconcile-badge").textContent = match
      ? "100% 对账一致 (" + formatNum(mrTotal) + " 条)"
      : "MR " + formatNum(mrTotal) + " / Hive " + formatNum(hiveTotal);

    var cStatus = getChart("chart-status-reconcile");
    if (cStatus) {
      cStatus.setOption({
        backgroundColor: pal.bg,
        toolbox: baseToolbox(pal),
        tooltip: { trigger: "axis", axisPointer: { type: "shadow" } },
        legend: { top: 2, textStyle: { color: pal.muted } },
        grid: { left: 60, right: 20, top: 44, bottom: 30 },
        xAxis: { type: "category", data: codes, axisLabel: { color: pal.muted } },
        yAxis: { type: "log", min: 1, name: "频次 (对数)", nameTextStyle: { color: pal.muted }, axisLabel: { color: pal.muted }, splitLine: { lineStyle: { color: pal.splitLine } } },
        series: [
          { name: "Job1 MapReduce", type: "bar", data: codes.map(function (k) { return Number(mrMap[k] || 0); }), itemStyle: { color: pal.mr } },
          { name: "Hive 聚合", type: "bar", data: codes.map(function (k) { return Number(hiveMap[k] || 0); }), itemStyle: { color: pal.hive } }
        ]
      }, true);
    }

    // Daily trend
    var cDaily = getChart("chart-daily-trend");
    if (cDaily) {
      var days = a.hive_daily_status || [];
      cDaily.setOption({
        backgroundColor: pal.bg,
        toolbox: baseToolbox(pal),
        tooltip: { trigger: "axis" },
        legend: { top: 2, textStyle: { color: pal.muted } },
        grid: { left: 52, right: 20, top: 44, bottom: 52 },
        dataZoom: [{ type: "inside" }, { type: "slider", height: 18, bottom: 6 }],
        xAxis: { type: "category", data: days.map(function (d) { return d.dt; }), axisLabel: { color: pal.muted } },
        yAxis: { type: "value", axisLabel: { color: pal.muted }, splitLine: { lineStyle: { color: pal.splitLine } } },
        series: [
          { name: "总请求", type: "line", showSymbol: false, areaStyle: { opacity: 0.18 }, data: days.map(function (d) { return d.total; }), itemStyle: { color: pal.mr } },
          { name: "4xx/5xx 异常", type: "line", showSymbol: false, data: days.map(function (d) { return d.error_4xx_5xx; }), itemStyle: { color: pal.bad } }
        ]
      }, true);
    }

    // Extensions Top 15
    var cExt = getChart("chart-extensions");
    if (cExt) {
      var exts = (a.top_extensions || []).slice().reverse();
      cExt.setOption({
        backgroundColor: pal.bg,
        toolbox: baseToolbox(pal),
        tooltip: { trigger: "axis", axisPointer: { type: "shadow" } },
        grid: { left: 72, right: 48, top: 24, bottom: 26 },
        xAxis: { type: "value", axisLabel: { color: pal.muted }, splitLine: { lineStyle: { color: pal.splitLine } } },
        yAxis: { type: "category", data: exts.map(function (e) { return e.ext; }), axisLabel: { color: pal.text } },
        series: [{ name: "次数", type: "bar", data: exts.map(function (e) { return e.count; }), itemStyle: { color: pal.mr }, label: { show: true, position: "right", color: pal.text } }]
      }, true);
    }

    // Clients donut
    var cClients = getChart("chart-clients");
    if (cClients) {
      var cl = a.client_classes || {};
      var clData = Object.keys(cl).map(function (k) { return { name: k, value: cl[k] }; });
      cClients.setOption({
        backgroundColor: pal.bg,
        toolbox: baseToolbox(pal),
        tooltip: { trigger: "item", formatter: "{b}: {c} ({d}%)" },
        legend: {
          bottom: 4,
          textStyle: { color: pal.muted },
          formatter: function (name) {
            return name + " (" + formatNum(cl[name] || 0) + ")";
          }
        },
        series: [{
          name: "客户端类别",
          type: "pie",
          radius: ["28%", "74%"],
          center: ["50%", "45%"],
          label: { position: "inside", color: "#ffffff", fontWeight: 600, fontSize: 11, formatter: "{d}%" },
          color: [pal.mr, pal.hive, pal.purple],
          data: clData
        }]
      }, true);
    }

    // Top bare paths
    var cPaths = getChart("chart-paths");
    if (cPaths) {
      var ps = (a.top_paths || []).slice(0, 15).reverse();
      cPaths.setOption({
        backgroundColor: pal.bg,
        toolbox: baseToolbox(pal),
        tooltip: { trigger: "axis", axisPointer: { type: "shadow" } },
        grid: { left: 96, right: 44, top: 28, bottom: 28 },
        xAxis: {
          type: "value",
          splitNumber: 4,
          axisLabel: {
            color: pal.muted,
            formatter: function (v) { return v >= 1000 ? (v / 1000) + "k" : v; }
          },
          splitLine: { lineStyle: { color: pal.splitLine } }
        },
        yAxis: { type: "category", data: ps.map(function (p) { return p.path; }), axisLabel: { color: pal.text, fontSize: 11 } },
        series: [{ name: "请求次数", type: "bar", data: ps.map(function (p) { return p.count; }), itemStyle: { color: pal.ok }, label: { show: true, position: "right", color: pal.text, fontSize: 10 } }]
      }, true);
    }
  }

  /* ---------------- Live YARN 8088 Proxy ---------------- */
  async function pollLiveYarn() {
    var pill = document.getElementById("live-status-pill");
    var pillText = document.getElementById("live-status-text");
    if (window.location.protocol === "file:") {
      pill.dataset.state = "offline";
      pillText.textContent = "file:// 离线模式";
      document.getElementById("live-offline-guide").hidden = false;
      document.getElementById("live-metrics-content").hidden = true;
      return;
    }

    try {
      var resp = await fetch("/api/live/yarn", { cache: "no-store" });
      var payload = await resp.json();
      if (!payload.online) {
        pill.dataset.state = "offline";
        pillText.textContent = "集群离线 (" + (payload.master || "192.168.73.129") + ")";
        document.getElementById("live-offline-guide").hidden = false;
        document.getElementById("live-metrics-content").hidden = true;
        return;
      }

      pill.dataset.state = "online";
      pillText.textContent = "集群在线" + (payload.history_online ? " · HistoryServer 就绪" : "");
      document.getElementById("live-offline-guide").hidden = true;
      document.getElementById("live-metrics-content").hidden = false;

      var m = payload.metrics || {};
      var kpiBox = document.getElementById("live-kpi-strip");
      kpiBox.innerHTML = "";
      [
        ["总可用内存", formatNum(m.totalMB) + " MB", "已分配 " + formatNum(m.allocatedMB) + " MB"],
        ["运行中作业", formatNum(m.appsRunning), "等待 " + formatNum(m.appsPending) + " · 已完成 " + formatNum(m.appsCompleted)],
        ["活跃 NodeManager", formatNum(m.activeNodes), "不健康 " + formatNum(m.unhealthyNodes)],
        ["已分配容器", formatNum(m.containersAllocated), "总 vCores " + formatNum(m.totalVirtualCores)]
      ].forEach(function (item) {
        var card = el("article", "kpi-card");
        card.appendChild(el("span", "kpi-label", item[0]));
        card.appendChild(el("strong", "kpi-value", item[1]));
        card.appendChild(el("span", "kpi-meta", item[2]));
        kpiBox.appendChild(card);
      });

      var queuesBox = document.getElementById("live-queues-box");
      queuesBox.innerHTML = "";
      var qList = (payload.scheduler && payload.scheduler.queues && payload.scheduler.queues.queue) || [];
      qList.forEach(function (q) {
        var row = el("div", "queue-row");
        var top = el("div", "queue-row-top");
        top.appendChild(el("span", "queue-name", "root." + q.queueName));
        var usedMem = (q.resourcesUsed && q.resourcesUsed.memory) || 0;
        top.appendChild(el("span", "node-ip", "已用 " + usedMem + " MB · 队列占用 " + Number(q.usedCapacity || 0).toFixed(1) + "% · 运行任务 " + (q.numActiveApplications || 0)));
        row.appendChild(top);
        var track = el("div", "meter-track");
        var fill = el("div", "meter-fill " + (q.queueName === "mr" ? "is-mr" : "is-hive"));
        fill.style.width = Math.min(100, Number(q.absoluteUsedCapacity || 0)) + "%";
        track.appendChild(fill);
        row.appendChild(track);
        queuesBox.appendChild(row);
      });

      var nodesBox = document.getElementById("live-nodes-box");
      nodesBox.innerHTML = "";
      (payload.nodes || []).forEach(function (n) {
        var box = el("div", "node-box");
        var top = el("div", "node-title");
        top.appendChild(el("span", "", n.nodeHostName || n.id));
        top.appendChild(statusChip(n.state));
        box.appendChild(top);
        box.appendChild(el("div", "node-ip", "可用 " + n.availMemoryMB + " MB · 已用 " + n.usedMemoryMB + " MB · 容器 " + n.numContainers));
        nodesBox.appendChild(box);
      });

      var appsBody = document.getElementById("live-apps-tbody");
      appsBody.innerHTML = "";
      (payload.apps || []).forEach(function (app) {
        var tr = document.createElement("tr");
        tr.appendChild(el("td", "mono", app.id));
        tr.appendChild(el("td", "", app.name));
        tr.appendChild(el("td", "mono", app.queue));
        var stTd = document.createElement("td");
        stTd.appendChild(statusChip(app.finalStatus && app.finalStatus !== "UNDEFINED" ? app.finalStatus : app.state));
        tr.appendChild(stTd);
        tr.appendChild(el("td", "num", Number(app.progress || 0).toFixed(0) + "%"));
        tr.appendChild(el("td", "num", formatNum(app.elapsedTime)));
        var allocText = Number(app.allocatedMB) >= 0
          ? formatNum(app.allocatedMB) + " MB / " + formatNum(app.allocatedVCores)
          : "已释放 (" + formatNum(app.memorySeconds) + " MB·s)";
        tr.appendChild(el("td", "num", allocText));
        appsBody.appendChild(tr);
      });
    } catch (e) {
      pill.dataset.state = "offline";
      pillText.textContent = "代理不可达";
    }
  }

  function renderAllCharts() {
    renderOverviewCharts();
    renderAnalyticsCharts();
  }

  function initSelectors() {
    document.querySelectorAll("#gantt-exp-selector .pill-btn").forEach(function (btn) {
      btn.addEventListener("click", function () {
        document.querySelectorAll("#gantt-exp-selector .pill-btn").forEach(function (b) { b.classList.remove("is-active"); });
        btn.classList.add("is-active");
        ACTIVE_GANTT_EXP = btn.dataset.exp;
        renderGanttChart();
      });
    });
    document.querySelectorAll("#timeline-exp-selector .pill-btn").forEach(function (btn) {
      btn.addEventListener("click", function () {
        document.querySelectorAll("#timeline-exp-selector .pill-btn").forEach(function (b) { b.classList.remove("is-active"); });
        btn.classList.add("is-active");
        ACTIVE_TIMELINE_EXP = btn.dataset.exp;
        renderTimelineChart();
      });
    });

    document.getElementById("refresh-live-btn").addEventListener("click", pollLiveYarn);
    document.getElementById("poll-now-btn").addEventListener("click", pollLiveYarn);
    document.getElementById("auto-poll-checkbox").addEventListener("change", function (ev) {
      if (POLL_TIMER) {
        clearInterval(POLL_TIMER);
        POLL_TIMER = null;
      }
      if (ev.target.checked) {
        pollLiveYarn();
        POLL_TIMER = setInterval(pollLiveYarn, 3000);
      }
    });

    window.addEventListener("resize", function () {
      Object.keys(CHARTS).forEach(function (k) {
        if (CHARTS[k]) CHARTS[k].resize();
      });
    });
  }

  document.addEventListener("DOMContentLoaded", async function () {
    initTheme();
    initTabs();
    initSortableTable();
    initSelectors();
    await loadProjectData();
    renderOverviewHeaderAndCards();
    renderHBaseTable();
    renderAnalyticsShards();
    renderAllCharts();
    pollLiveYarn();
  });
})();
