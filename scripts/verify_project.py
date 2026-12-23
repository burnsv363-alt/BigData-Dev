#!/usr/bin/env python3
"""Offline acceptance checks for BigData-Dev.

Uses only the Python standard library. It verifies tracked repository artifacts,
the cluster_live_export snapshot, HBase/HDFS/output evidence, and consistency
between the live snapshot and the file:// wrapper. It does not start the cluster.

Optional raw data check:
    python scripts/verify_project.py --data-dir D:/BigData Dev/data
The directory should contain job1/calgary_part1.log, job2/calgary_part2.log and
job3/calgary_part3.log (other flat layouts using calgary_partN.log also work).
"""

from __future__ import annotations

import argparse
import importlib.util
import json
import re
import subprocess
import sys
import xml.etree.ElementTree as ET
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DASH = ROOT / "dashboard"
DATA = DASH / "data" / "metrics-export.json"
DATA_JS = DASH / "data" / "metrics-export.js"
EVID = ROOT / "evidence"

EXPECTED_STATUS = {
    "200": 201692, "302": 11489, "304": 18102, "400": 13,
    "403": 2016, "404": 7231, "500": 14, "501": 18,
}
EXPECTED_SHARDS = [
    {"job": "job1", "bytes": 17376325, "total": 241902, "ok": 240575, "bad": 1327},
    {"job": "job2", "bytes": 17335195, "total": 241516, "ok": 240204, "bad": 1312},
    {"job": "job3", "bytes": 17565364, "total": 243321, "ok": 241367, "bad": 1954},
]
EXPECTED_SCENARIOS = {
    "serial": {"wall": 276, "jobs": 3, "elapsed": 120505, "vcore": 492, "mb": 104489,
               "peak_mr": 896, "peak_hive": 0, "samples": 93},
    "concurrent": {"wall": 174, "jobs": 3, "elapsed": 138278, "vcore": 462, "mb": 93308,
                   "peak_mr": 896, "peak_hive": 0, "samples": 55},
    "hive_solo": {"wall": 297, "jobs": 4, "elapsed": 144647, "vcore": 418, "mb": 78290,
                  "peak_mr": 0, "peak_hive": 640, "samples": 96},
    "cross_queue": {"wall": 440, "jobs": 7, "elapsed": 455406, "vcore": 1190, "mb": 224720,
                    "peak_mr": 896, "peak_hive": 640, "samples": 132},
}
EXPECTED_ACTIVE_PAIRS = {
    (512, 384): 13, (640, 384): 13, (768, 128): 9,
    (384, 640): 3, (128, 640): 2, (384, 384): 1,
}
REQUIRED = [
    "pom.xml", ".gitignore", ".gitattributes", "README.md",
    "项目整体说明.md", "项目框架说明.md", "项目四说明.md",
    "docs/项目设计说明书.md", "docs/数据集说明.md", "docs/验收文档.md",
    "验收命令.md", "YARN队列说明.md", "串行与并发对比.md", "可视化控制台说明.md",
    "cluster/core-site.xml", "cluster/hdfs-site.xml", "cluster/yarn-site.xml",
    "cluster/mapred-site.xml", "cluster/capacity-scheduler.xml", "cluster/hbase-site.xml",
    "src/main/java/edu/henau/bigdata/project4/StatusCountJob.java",
    "src/main/java/edu/henau/bigdata/project4/TokenFreqJob.java",
    "src/main/java/edu/henau/bigdata/project4/PathClientJob.java",
    "src/main/java/edu/henau/bigdata/project4/JobSupport.java",
    "src/main/java/edu/henau/bigdata/project4/LogParser.java",
    "src/main/java/edu/henau/bigdata/project4/ParsedLine.java",
    "src/main/java/edu/henau/bigdata/project4/LocalStatusCheck.java",
    "src/main/java/edu/henau/bigdata/project4/MetricsRecorder.java",
    "src/main/java/edu/henau/bigdata/project4/MetricsQuery.java",
    "scripts/start-cluster.sh", "scripts/prepare-hdfs-inputs.sh",
    "scripts/run-serial.sh", "scripts/run-concurrent.sh", "scripts/run-hive.sh",
    "scripts/run-cross-queue.sh", "scripts/sample-yarn.sh", "scripts/record-metrics.sh",
    "scripts/export-dashboard-data.sh", "scripts/export-dashboard.py",
    "scripts/sync-dashboard-data.py", "scripts/hive-date-status.sql", "scripts/hbase-create.txt",
    "dashboard/index.html", "dashboard/styles.css", "dashboard/app.js", "dashboard/server.py",
    "dashboard/vendor/echarts.min.js", "dashboard/data/metrics-export.json",
    "dashboard/data/metrics-export.js", "evidence/README.md", "evidence/hbase-metrics.json",
    "evidence/hbase-query-samples.txt", "evidence/hdfs-fsck.txt",
    "evidence/wall/serial.txt", "evidence/wall/concurrent.txt",
    "evidence/wall/hive_solo.txt", "evidence/wall/cross_queue.txt",
    "evidence/concurrent/yarn-running-snapshot.txt",
    "evidence/cross_queue/yarn-contention-snapshot.txt",
    "outputs/mr_status.tsv", "outputs/mr_token.tsv", "outputs/mr_path_client.tsv",
    "outputs/hive_status_sum.tsv", "outputs/hive_daily_status.tsv",
]


class Report:
    def __init__(self) -> None:
        self.passed = 0
        self.failed: list[str] = []
        self.skipped: list[str] = []

    def check(self, name: str, condition: bool, detail: str = "") -> None:
        if condition:
            self.passed += 1
            print(f"[PASS] {name}" + (f" — {detail}" if detail else ""))
        else:
            self.failed.append(name)
            print(f"[FAIL] {name}" + (f" — {detail}" if detail else ""))

    def section(self, title: str) -> None:
        print(f"\n== {title} ==")


def read_text(rel: str) -> str:
    return (ROOT / rel).read_text(encoding="utf-8")


def props(path: Path) -> dict[str, str]:
    tree = ET.parse(path)
    result = {}
    for item in tree.getroot().findall(".//property"):
        name = item.findtext("name")
        value = item.findtext("value")
        if name:
            result[name] = value if value is not None else ""
    return result


def read_tsv(rel: str) -> list[dict[str, str]]:
    lines = [x for x in read_text(rel).splitlines() if x.strip()]
    header = lines[0].split("\t")
    return [dict(zip(header, line.split("\t"))) for line in lines[1:]]


def locate_shards(data_dir: Path) -> list[Path] | None:
    layouts = [
        [data_dir / f"job{i}" / f"calgary_part{i}.log" for i in (1, 2, 3)],
        [data_dir / f"calgary_part{i}.log" for i in (1, 2, 3)],
    ]
    for candidate in layouts:
        if all(p.is_file() for p in candidate):
            return candidate
    if data_dir.is_dir():
        found = []
        for i in (1, 2, 3):
            hits = list(data_dir.rglob(f"calgary_part{i}.log"))
            if len(hits) == 1:
                found.append(hits[0])
        if len(found) == 3:
            return found
    return None


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--data-dir", type=Path, default=None, help="可选：包含三个原始分片的目录；扫描较慢但只读")
    args = parser.parse_args()
    r = Report()

    r.section("1. 仓库结构与代码入口")
    missing = [rel for rel in REQUIRED if not (ROOT / rel).is_file()]
    r.check("必需文件完整", not missing, "全部存在" if not missing else f"缺少 {missing}")
    jsize = (DASH / "vendor" / "echarts.min.js").stat().st_size if (DASH / "vendor" / "echarts.min.js").is_file() else 0
    r.check("本地 ECharts 资源存在且非占位文件", jsize > 500_000, f"{jsize} 字节，无 CDN 依赖")

    r.section("2. 集群配置与作业约定")
    try:
        cap = props(ROOT / "cluster" / "capacity-scheduler.xml")
        yarn = props(ROOT / "cluster" / "yarn-site.xml")
        hdfs = props(ROOT / "cluster" / "hdfs-site.xml")
        mapred = props(ROOT / "cluster" / "mapred-site.xml")
        r.check("容量调度器", yarn.get("yarn.resourcemanager.scheduler.class", "").endswith("CapacityScheduler"))
        r.check("mr 配额保持 60% / 90%", cap.get("yarn.scheduler.capacity.root.mr.capacity") == "60"
                and cap.get("yarn.scheduler.capacity.root.mr.maximum-capacity") == "90")
        r.check("hive 配额保持 40% / 70%", cap.get("yarn.scheduler.capacity.root.hive.capacity") == "40"
                and cap.get("yarn.scheduler.capacity.root.hive.maximum-capacity") == "70")
        r.check("资源规格与口径", yarn.get("yarn.nodemanager.resource.memory-mb") == "512"
                and yarn.get("yarn.nodemanager.resource.cpu-vcores") == "2"
                and mapred.get("mapreduce.map.memory.mb") == "256"
                and mapred.get("mapreduce.reduce.memory.mb") == "256"
                and mapred.get("yarn.app.mapreduce.am.resource.mb") == "128",
                "每 NM 512 MB / 2 vCore；Map/Reduce 256 MB；AM 128 MB")
        r.check("HDFS 副本数为 2", hdfs.get("dfs.replication") == "2")
        r.check("资源计算器记录为 DefaultResourceCalculator",
                cap.get("yarn.scheduler.capacity.resource-calculator", "").endswith("DefaultResourceCalculator"))
        hbase_create = read_text("scripts/hbase-create.txt")
        r.check("HBase 建表包含三列族", all(x in hbase_create for x in ["job_metrics", "'info'", "'time'", "'resource'"]))
        jobhistory = read_text("cluster/mapred-site.xml") + read_text("cluster/yarn-site.xml")
        r.check("HistoryServer 19888 配置", "19888" in jobhistory and "historyserver" in read_text("scripts/start-cluster.sh"))
        hs = read_text("scripts/start-cluster.sh").lower()
        r.check("start-cluster.sh 启动 historyserver", "historyserver" in hs and ("--daemon start historyserver" in hs or "daemon start historyserver" in hs))
        sql = read_text("scripts/hive-date-status.sql").replace(" ", "")
        r.check("Hive SQL 指向 /input/job1 且使用 mr 引擎", "/input/job1" in sql and "hive.execution.engine=mr" in sql)
        run_hive = read_text("scripts/run-hive.sh")
        r.check("run-hive.sh 记录全部 Hive Application", "record-metrics.sh" in run_hive and "application" in run_hive and "hive_date_status_s" in run_hive)
        record = read_text("scripts/record-metrics.sh")
        r.check("record-metrics.sh 直接调用 MetricsRecorder", "edu.henau.bigdata.project4.MetricsRecorder" in record and re.search(r"java\s+-cp[^\n]*edu\.henau\.bigdata\.project4\.MetricsRecorder", record) is not None)
        recorder = read_text("src/main/java/edu/henau/bigdata/project4/MetricsRecorder.java")
        r.check("MetricsRecorder 写入 submit_ms 等列",
                all(f'"{x}"' in recorder for x in ["submit_ms", "start_ms", "finish_ms", "elapsed_ms", "vcore_seconds", "memory_mb_seconds", "map_tasks", "reduce_tasks", "containers"]))
        r.check("三个 MR 作业入口存在", all(f"public class {name}" in read_text(f"src/main/java/edu/henau/bigdata/project4/{name}.java")
                                             for name in ["StatusCountJob", "TokenFreqJob", "PathClientJob"]))
    except Exception as exc:
        r.check("读取集群配置/脚本", False, repr(exc))

    r.section("3. 实测数据快照与 HBase 原始证据")
    data = None
    try:
        data = json.loads(DATA.read_text(encoding="utf-8"))
        r.check("快照来源为 cluster_live_export", data.get("source") == "cluster_live_export", str(data.get("source")))
        r.check("快照生成时间存在", bool(data.get("generated_at")), str(data.get("generated_at")))
        r.check("四组实验键齐全", set(data.get("experiments", {})) == set(EXPECTED_SCENARIOS),
                ", ".join(sorted(data.get("experiments", {}).keys())))
        jobs = data["jobs"]
        r.check("指标总行数为 17", len(jobs) == 17, f"{len(jobs)} 行")
        ids = [j["job_id"] for j in jobs]
        rkeys = [j["row_key"] for j in jobs]
        r.check("Application ID 与 RowKey 均唯一", len(set(ids)) == 17 and len(set(rkeys)) == 17)
        bad = []
        for j in jobs:
            if not re.fullmatch(r"\d{14}", j["submit_stamp"]):
                bad.append((j["job_id"], "submit_stamp 格式"))
            if j["row_key"] != f'{j["type"]}_{j["submit_stamp"]}':
                bad.append((j["job_id"], "RowKey 不等于 type_submit_stamp"))
            if j["status"] != "SUCCEEDED":
                bad.append((j["job_id"], "status"))
            if j["containers"] != j["map_tasks"] + j["reduce_tasks"] + 1:
                bad.append((j["job_id"], "containers != map + reduce + 1"))
            if j["elapsed_ms"] != j["finish_ms"] - j["start_ms"] or j["elapsed_ms"] <= 0:
                bad.append((j["job_id"], "elapsed_ms != finish_ms - start_ms"))
            if j["start_ms"] < j["submit_ms"] or j["finish_ms"] <= j["start_ms"]:
                bad.append((j["job_id"], "时间先后关系"))
            expected_queue = "mr" if j["type"].startswith("mr_") else "hive"
            if j["queue"] != expected_queue:
                bad.append((j["job_id"], "queue 与 type 不符"))
        r.check("17 条指标字段与恒等关系全部成立", not bad, "RowKey/状态/容器/elapsed/时间先后/队列均通过" if not bad else str(bad[:5]))
        suffix = sorted(j["job_id"].rsplit("_", 1)[-1] for j in jobs)
        r.check("Application 编号集合符合四组实测", suffix == ["0001", "0002", "0003", "0007", "0008", "0009", "0010", "0011", "0012", "0013", "0017", "0018", "0019", "0020", "0021", "0022", "0023"], str(suffix))
        try:
            raw_hbase = json.loads((EVID / "hbase-metrics.json").read_text(encoding="utf-8"))
            key = lambda x: x["row_key"]
            r.check("HBase 原始扫描与前端快照 jobs 逐字段一致",
                    isinstance(raw_hbase, list) and len(raw_hbase) == 17 and sorted(raw_hbase, key=key) == sorted(jobs, key=key))
        except Exception as exc:
            r.check("HBase 原始扫描与前端快照比对", False, repr(exc))
    except Exception as exc:
        r.check("读取实测数据快照", False, repr(exc))

    r.section("4. 四组调度结果、峰值与时间线")
    if data:
        try:
            all_ids = [j["job_id"] for j in data["jobs"]]
            for name, exp in EXPECTED_SCENARIOS.items():
                e = data["experiments"][name]
                ej = e["jobs"]
                r.check(f"{name}: 墙钟 {exp['wall']} s、应用数 {exp['jobs']}",
                        e["wall_elapsed_s"] == exp["wall"] and len(ej) == exp["jobs"],
                        f"墙钟 {e['wall_elapsed_s']} s，{len(ej)} 个应用")
                tot = lambda k: sum(x[k] for x in ej)
                r.check(f"{name}: elapsed/vCore/MB 合计与证据一致",
                        (tot("elapsed_ms"), tot("vcore_seconds"), tot("memory_mb_seconds")) == (exp["elapsed"], exp["vcore"], exp["mb"]),
                        f"elapsed={tot('elapsed_ms')} ms, vcore_s={tot('vcore_seconds')}, mb_s={tot('memory_mb_seconds')}")
                tl = e["timeline"]
                mr_values = [x["mr_mem_mb"] for x in tl]
                hive_values = [x["hive_mem_mb"] for x in tl]
                r.check(f"{name}: 采样 {exp['samples']} 点，队列峰值 mr={exp['peak_mr']} / hive={exp['peak_hive']} MB",
                        len(tl) == exp["samples"] and max(mr_values) == exp["peak_mr"] and max(hive_values) == exp["peak_hive"],
                        f"samples={len(tl)}, max_mr={max(mr_values)}, max_hive={max(hive_values)}")
                r.check(f"{name}: 实验内应用均在 17 行快照中且无重复",
                        len({j["job_id"] for j in ej}) == len(ej) and all(j["job_id"] in all_ids for j in ej)
                        and all(x.get("experiment") == name for x in ej))
                if name == "cross_queue":
                    both = [(x["mr_mem_mb"], x["hive_mem_mb"]) for x in tl if x["mr_mem_mb"] > 0 and x["hive_mem_mb"] > 0]
                    pairs = Counter(both)
                    r.check("cross_queue: 两队列同时活跃采样数为 41", len(both) == 41, f"{len(both)} 点")
                    r.check("cross_queue: 同时活跃内存组合与峰值 1024 MB",
                            dict(pairs) == EXPECTED_ACTIVE_PAIRS and max(a + b for a, b in both) == 1024,
                            f"simultaneous_peak={max(a + b for a, b in both)} MB")
                    r.check("cross_queue: 同时活跃 vCore 观测峰值为 5（配置记账 4）",
                            max(x["mr_vcores"] + x["hive_vcores"] for x in tl) == 5,
                            "DefaultResourceCalculator 按内存调度，vCore 非硬隔离")
                    r.check("cross_queue: 各自峰值非同一采样点",
                            not any(x["mr_mem_mb"] == 896 and x["hive_mem_mb"] == 640 for x in tl))
        except Exception as exc:
            r.check("四组调度结果校验", False, repr(exc))

    r.section("5. 日志分片、MR/Hive 对账与输出 TSV")
    if data:
        try:
            a = data["analytics"]
            shards = {s["job"]: s for s in a["dataset_shards"]}
            ok_shards = True
            for ex in EXPECTED_SHARDS:
                s = shards.get(ex["job"], {})
                if (s.get("bytes"), s.get("total_lines"), s.get("ok_lines"), s.get("bad_lines")) != (ex["bytes"], ex["total"], ex["ok"], ex["bad"]):
                    ok_shards = False
            totals = (sum(x["bytes"] for x in shards.values()), sum(x["total_lines"] for x in shards.values()),
                      sum(x["ok_lines"] for x in shards.values()), sum(x["bad_lines"] for x in shards.values()))
            r.check("三分片 bytes/行/有效/异常与证据一致", ok_shards and totals == (52276884, 726739, 722146, 4593), str(totals))
            r.check("job1 解析计数", a["job1_counters"] == {"ok_line": 240575, "bad_line": 1327})
            mr_counts = {str(k): int(v) for k, v in a["mr_status_counts"].items()}
            hive_counts = {str(k): int(v) for k, v in a["hive_status_counts"].items()}
            r.check("MR 与 Hive 8 个状态码逐项相等", mr_counts == EXPECTED_STATUS and hive_counts == EXPECTED_STATUS and mr_counts == hive_counts)
            daily = a["hive_daily_status"]
            agg = Counter()
            daily_total = 0
            for row in daily:
                daily_total += int(row["total"])
                if sum(int(v) for v in row["by_code"].values()) != int(row["total"]):
                    agg["__bad_row__"] += 1
                for code, n in row["by_code"].items():
                    agg[str(code)] += int(n)
            r.check("Hive 按日 144 行，总和 240575，按码聚合与 MR 相等",
                    len(daily) == 144 and daily_total == 240575 and dict(agg) == EXPECTED_STATUS)
            r.check("第三片客户端分类之和等于有效行", a["client_classes"].get("local") == 87769
                    and a["client_classes"].get("remote") == 153598
                    and sum(a["client_classes"].values()) == 241367)
            # Actual exported TSV files (not just the JSON summary)
            # Hadoop TextOutputFormat writes headerless, tab-separated key/value rows.
            mr_rows = [line.split("\t") for line in read_text("outputs/mr_status.tsv").splitlines() if line.strip()]
            hive_rows = [line.split("\t") for line in read_text("outputs/hive_status_sum.tsv").splitlines() if line.strip()]
            mr_tsv = {cols[0]: int(cols[1]) for cols in mr_rows}
            hive_tsv = {cols[0]: int(cols[1]) for cols in hive_rows}
            r.check("outputs/mr_status.tsv 与 Hive 汇总 TSV 一致", mr_tsv == EXPECTED_STATUS and hive_tsv == EXPECTED_STATUS)
            daily_rows = [line.split("\t") for line in read_text("outputs/hive_daily_status.tsv").splitlines() if line.strip()]
            month_map = {"Jan": "01", "Feb": "02", "Mar": "03", "Apr": "04", "May": "05", "Jun": "06",
                         "Jul": "07", "Aug": "08", "Sep": "09", "Oct": "10", "Nov": "11", "Dec": "12"}
            tsv_total = sum(int(cols[2]) for cols in daily_rows)
            tsv_days = {cols[0] for cols in daily_rows}
            r.check("outputs/hive_daily_status.tsv 719 个日×状态码行、144 天且总和 240575",
                    len(daily_rows) == 719 and len(tsv_days) == 144 and tsv_total == 240575,
                    f"{len(daily_rows)} 行 / {len(tsv_days)} 天 / {tsv_total} 条")
            # JSON vs TSV daily equality
            jdaily = {(x["dt"], code): int(n) for x in daily for code, n in x["by_code"].items()}
            tdaily = {}
            for cols in daily_rows:
                day, month, year = cols[0].split("/")
                tdaily[(f"{year}-{month_map[month]}-{day}", cols[1])] = int(cols[2])
            r.check("快照按日数据与 Hive 导出 TSV 完全一致", jdaily == tdaily)
            token_rows = [line for line in read_text("outputs/mr_token.tsv").splitlines() if line.strip()]
            path_rows = [line for line in read_text("outputs/mr_path_client.tsv").splitlines() if line.strip()]
            r.check("作业2/3 输出 TSV 非空", len(token_rows) > 0 and len(path_rows) > 0,
                    f"token {len(token_rows)} 行，path/client {len(path_rows)} 行")
        except Exception as exc:
            r.check("数据对账校验", False, repr(exc))

    r.section("6. 原始证据文件与墙体墙钟一致性")
    try:
        for f in ["serial", "concurrent", "hive_solo", "cross_queue"]:
            text = read_text(f"evidence/wall/{f}.txt")
            m = re.search(r"WALL_ELAPSED_S\s+(\d+)", text)
            r.check(f"evidence/wall/{f}.txt 墙钟与快照一致", bool(m) and int(m.group(1)) == EXPECTED_SCENARIOS[f]["wall"],
                    m.group(1) if m else "未找到 WALL_ELAPSED_S")
        fsck = read_text("evidence/hdfs-fsck.txt")
        r.check("HDFS fsck 三目录均 HEALTHY、副本 2.0、无缺失/损坏块",
                fsck.count("Status: HEALTHY") == 3
                and len(re.findall(r"Average block replication:\s+2\.0\b", fsck)) == 3
                and len(re.findall(r"Missing blocks:\s+0\b", fsck)) == 3
                and len(re.findall(r"Corrupt blocks:\s+0\b", fsck)) == 3
                and len(re.findall(r"Under-replicated blocks:\s+0\b", fsck)) == 3)
        r.check("HDFS 实测大小与三分片一致", all(str(x["bytes"]) in fsck for x in EXPECTED_SHARDS))
        samples = read_text("evidence/hbase-query-samples.txt")
        r.check("HBase 查询样例 TOTAL_ROWS=17 / mr_status 3 / hive_date_status 8",
                "TOTAL_ROWS=17" in samples and "TOTAL_ROWS=3" in samples and "TOTAL_ROWS=8" in samples)
    except Exception as exc:
        r.check("原始证据核对", False, repr(exc))

    r.section("7. 前端离线包装、主题/筛选/PNG 与本地服务")
    try:
        js = DATA_JS.read_text(encoding="utf-8")
        marker = "window.PROJECT4_DATA = "
        payload_text = js[js.index(marker) + len(marker):].strip()
        if payload_text.endswith(";"):
            payload_text = payload_text[:-1]
        payload = json.loads(payload_text)
        r.check("file:// 离线 JS 包装与 JSON 数据完全一致", payload == data)
        html = read_text("dashboard/index.html")
        appjs = read_text("dashboard/app.js")
        refs = re.findall(r'(?:src|href)="([^"]+)"', html)
        external = [x for x in refs if x.startswith(("http://", "https://", "//"))]
        local_bad = [x for x in refs if not x.startswith(("http://", "https://", "//", "#"))
                     and not (DASH / x.split("?")[0].split("#")[0]).is_file()]
        r.check("HTML 无外部 CDN 依赖且本地资源均存在", not external and not local_bad, f"检查 {len(refs)} 个引用")
        r.check("离线脚本/本地 ECharts/业务脚本加载顺序", "vendor/echarts.min.js" in html and "data/metrics-export.js" in html and "app.js" in html)
        r.check("控制台四标签齐全", all(f'tab-{x}' in html for x in ["overview", "hbase", "analytics", "live"]))
        r.check("双/三主题与 PNG 高清导出", "浅色截图" in html and "深色演示" in html and "saveAsImage" in appjs and "pixelRatio: 2" in appjs)
        r.check("HBase 检索包含结束提交时间过滤", 'id="filter-to"' in html and 'getElementById("filter-to")' in appjs and "fTo" in appjs)
        server = read_text("dashboard/server.py")
        r.check("本地服务端点与直连代理", all(x in server for x in ["/api/health", "/api/data", "/api/live/yarn", "ProxyHandler", "19888", "8088"]))
        r.check("本地服务默认仅绑定回环地址与允许 master 列表", "127.0.0.1" in server and "ALLOWED_MASTERS" in server)
    except Exception as exc:
        r.check("前端与服务校验", False, repr(exc))

    r.section("8. Git 跟踪边界（可用时）")
    try:
        git = ["git", "-C", str(ROOT)]
        r.check("dashboard 离线快照不被 .gitignore 忽略",
                subprocess.run(git + ["check-ignore", "-q", "--no-index", "dashboard/data/metrics-export.json"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 1
                and subprocess.run(git + ["check-ignore", "-q", "--no-index", "dashboard/data/metrics-export.js"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 1)
        r.check("根 /data 与 /results 仍被忽略（防止大产物误提交）",
                subprocess.run(git + ["check-ignore", "-q", "--no-index", "data/job1/calgary_part1.log"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0
                and subprocess.run(git + ["check-ignore", "-q", "--no-index", "results/serial/mr_status.log"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL).returncode == 0)
    except FileNotFoundError:
        r.skipped.append("未找到 git 可执行文件；跳过忽略边界检查")
    except Exception as exc:
        r.check("Git 忽略边界", False, repr(exc))

    r.section("9. 可选：原始三分片重新扫描")
    data_dir = args.data_dir
    if data_dir is None and (ROOT / "data").is_dir():
        data_dir = ROOT / "data"
    if data_dir is None:
        r.skipped.append("未传 --data-dir 且仓库内无 data/；跳过原始分片重扫（仍然验证了快照与归档输出）")
    else:
        shards_paths = locate_shards(data_dir)
        if not shards_paths:
            r.check("定位原始三分片", False, f"{data_dir} 下未找到完整 calgary_part1~3.log")
        else:
            try:
                sync_path = ROOT / "scripts" / "sync-dashboard-data.py"
                spec = importlib.util.spec_from_file_location("p4_sync", sync_path)
                mod = importlib.util.module_from_spec(spec)
                assert spec and spec.loader
                spec.loader.exec_module(mod)
                for ex, path in zip(EXPECTED_SHARDS, shards_paths):
                    scan = mod.scan_shard(path)
                    actual = (path.stat().st_size, scan["total"], scan["ok"], scan["bad"])
                    expected = (ex["bytes"], ex["total"], ex["ok"], ex["bad"])
                    r.check(f"原始分片 {ex['job']} 重新扫描：bytes/行/有效/异常", actual == expected, f"{actual}")
                    if ex["job"] == "job1":
                        r.check("原始分片 job1 状态码计数与 MR/Hive 一致", scan["status"] == EXPECTED_STATUS, str(len(scan["status"])) + " 个状态码")
                        agg = Counter()
                        for day, codes in scan["daily"].items():
                            for code, n in codes.items():
                                agg[code] += n
                        r.check("原始分片 job1 按日聚合与 Hive/MR 一致", len(scan["daily"]) == 144 and dict(agg) == EXPECTED_STATUS)
                    # The dashboard derives top_extensions from job2's TokenFreq output
                    # (mr_token.tsv), while client_classes and top_paths come from job3.
                    if ex["job"] == "job2":
                        ext_top = [[e, n] for e, n in scan["exts"].most_common(15)]
                        r.check("原始分片 job2 Top15 扩展名与快照 top_extensions 一致",
                                ext_top == [[x["ext"], x["count"]] for x in data["analytics"]["top_extensions"]])
                    if ex["job"] == "job3":
                        r.check("原始分片 job3 客户端分类与快照一致", scan["clients"].get("local") == 87769 and scan["clients"].get("remote") == 153598 and scan["clients"].get("other", 0) == 0)
                        paths_top = [[p, n] for p, n in scan["paths"].most_common(15)]
                        r.check("原始分片 job3 Top15 路径与快照 top_paths 一致",
                                paths_top == [[x["path"], x["count"]] for x in data["analytics"]["top_paths"]])
                r.passed += 0  # counts are recorded in check()
                print(f"[INFO] 原始分片目录：{data_dir}（只读扫描）")
            except Exception as exc:
                r.check("原始三分片扫描", False, repr(exc))

    print("\n== 验收汇总 ==")
    for item in r.skipped:
        print(f"[SKIP] {item}")
    print(f"PASS={r.passed}  FAIL={len(r.failed)}  SKIP={len(r.skipped)}")
    if r.failed:
        print("失败项：")
        for item in r.failed:
            print(f"  - {item}")
        return 1
    print("离线仓库验收通过。注意：脚本不启动集群，不替代开机后的 YARN/HBase 实时验收。")
    return 0


if __name__ == "__main__":
    sys.exit(main())
