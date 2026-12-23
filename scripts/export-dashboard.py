#!/usr/bin/env python
# -*- coding: utf-8 -*-
"""Assemble cluster results, HBase JSON, YARN timelines, and MR/Hive outputs into metrics-export.json."""

from __future__ import print_function
import argparse
import io
import json
import os
import re
from collections import defaultdict
from datetime import datetime


def read_json_if_exists(path, default):
    if not path or not os.path.isfile(path):
        return default
    with io.open(path, "r", encoding="utf-8") as f:
        text = f.read().strip()
        if not text:
            return default
        return json.loads(text)


def parse_wall(path):
    res = {"wall_start": "", "wall_end": "", "wall_elapsed_s": 0}
    if not os.path.isfile(path):
        return res
    with io.open(path, "r", encoding="utf-8", errors="replace") as f:
        for line in f:
            line = line.strip()
            if line.startswith("WALL_START "):
                res["wall_start"] = line[len("WALL_START "):].strip()
            elif line.startswith("WALL_END "):
                res["wall_end"] = line[len("WALL_END "):].strip()
            elif line.startswith("WALL_ELAPSED_S "):
                try:
                    res["wall_elapsed_s"] = int(line.split()[1])
                except Exception:
                    pass
    return res


def parse_timeline(path):
    rows = []
    if not os.path.isfile(path):
        return rows
    with io.open(path, "r", encoding="utf-8", errors="replace") as f:
        header = None
        for line in f:
            parts = line.rstrip("\r\n").split("\t")
            if not parts or not parts[0]:
                continue
            if header is None:
                header = parts
                continue
            if len(parts) < 14:
                continue
            try:
                rows.append({
                    "ts_ms": int(parts[0]),
                    "experiment": parts[1],
                    "mr_used_pct": float(parts[2]),
                    "mr_abs_used_pct": float(parts[3]),
                    "mr_mem_mb": int(parts[4]),
                    "mr_vcores": int(parts[5]),
                    "mr_active_apps": int(parts[6]),
                    "mr_pending_apps": int(parts[7]),
                    "hive_used_pct": float(parts[8]),
                    "hive_abs_used_pct": float(parts[9]),
                    "hive_mem_mb": int(parts[10]),
                    "hive_vcores": int(parts[11]),
                    "hive_active_apps": int(parts[12]),
                    "hive_pending_apps": int(parts[13]),
                })
            except Exception:
                continue
    if rows:
        t0 = rows[0]["ts_ms"]
        for r in rows:
            r["offset_s"] = round((r["ts_ms"] - t0) / 1000.0, 1)
    return rows


def parse_kv_tsv(path):
    counts = {}
    if not os.path.isfile(path):
        return counts
    with io.open(path, "r", encoding="utf-8", errors="replace") as f:
        for line in f:
            parts = line.rstrip("\r\n").split("\t")
            if len(parts) >= 2:
                try:
                    counts[parts[0]] = int(parts[1])
                except Exception:
                    pass
    return counts


def parse_path_client_tsv(path):
    clients = {}
    paths = []
    if not os.path.isfile(path):
        return clients, paths
    with io.open(path, "r", encoding="utf-8", errors="replace") as f:
        for line in f:
            parts = line.rstrip("\r\n").split("\t")
            if len(parts) >= 3:
                kind, key, val = parts[0], parts[1], parts[2]
                try:
                    num = int(val)
                except Exception:
                    continue
                if kind == "C":
                    clients[key] = num
                elif kind == "P":
                    paths.append({"path": key, "count": num})
    paths.sort(key=lambda x: x["count"], reverse=True)
    return clients, paths[:15]


def to_iso_date(dt_str):
    months = {
        "Jan": "01", "Feb": "02", "Mar": "03", "Apr": "04",
        "May": "05", "Jun": "06", "Jul": "07", "Aug": "08",
        "Sep": "09", "Oct": "10", "Nov": "11", "Dec": "12",
    }
    m = re.match(r"^(\d{2})/([A-Za-z]{3})/(\d{4})$", dt_str.strip())
    if not m:
        return dt_str
    mon = months.get(m.group(2).capitalize(), "00")
    return "%s-%s-%s" % (m.group(3), mon, m.group(1))


def parse_hive_daily(path):
    by_day = defaultdict(dict)
    if not os.path.isfile(path):
        return []
    with io.open(path, "r", encoding="utf-8", errors="replace") as f:
        for line in f:
            parts = line.rstrip("\r\n").split("\t")
            if len(parts) >= 3:
                dt_raw, code, val = parts[0], parts[1], parts[2]
                if not dt_raw or dt_raw == "NULL":
                    continue
                iso = to_iso_date(dt_raw)
                try:
                    by_day[iso][code] = by_day[iso].get(code, 0) + int(val)
                except Exception:
                    pass
    out = []
    for dt in sorted(by_day.keys()):
        codes = by_day[dt]
        total = sum(codes.values())
        ok_200 = codes.get("200", 0)
        err_4xx5xx = sum(v for k, v in codes.items() if k.startswith("4") or k.startswith("5"))
        out.append({
            "dt": dt,
            "total": total,
            "ok_200": ok_200,
            "redirect_3xx": sum(v for k, v in codes.items() if k.startswith("3")),
            "error_4xx_5xx": err_4xx5xx,
            "by_code": codes,
        })
    return out


def parse_status_log_counters(path):
    if not os.path.isfile(path):
        return None
    with io.open(path, "r", encoding="utf-8", errors="replace") as f:
        txt = f.read()
    m = re.search(r"PROJECT4_COUNTER\s+ok_line=(\d+)\s+bad_line=(\d+)", txt)
    if m:
        return {"ok_line": int(m.group(1)), "bad_line": int(m.group(2))}
    return None


def main():
    parser = argparse.ArgumentParser(description="Export Project 4 results to metrics-export.json")
    parser.add_argument("--results", default="/opt/project4/results", help="Cluster results directory")
    parser.add_argument("--out", default="/opt/project4/results/metrics-export.json", help="Output JSON file")
    args = parser.parse_args()

    res_dir = args.results
    jobs = read_json_if_exists(os.path.join(res_dir, "hbase-metrics.json"), [])

    exp_dirs = {
        "serial": os.path.join(res_dir, "serial"),
        "concurrent": os.path.join(res_dir, "concurrent"),
        "hive_solo": os.path.join(res_dir, "hive"),
        "cross_queue": os.path.join(res_dir, "cross_queue"),
    }
    experiments = {}
    for name, d in exp_dirs.items():
        w = parse_wall(os.path.join(d, "wall.txt"))
        w["timeline"] = parse_timeline(os.path.join(d, "queue-timeline.tsv"))
        w["jobs"] = [j for j in jobs if j.get("experiment") == name]
        experiments[name] = w

    out_dir = os.path.join(res_dir, "outputs")
    mr_status = parse_kv_tsv(os.path.join(out_dir, "mr_status.tsv"))
    hive_status = parse_kv_tsv(os.path.join(out_dir, "hive_status_sum.tsv"))
    ext_counts = parse_kv_tsv(os.path.join(out_dir, "mr_token.tsv"))
    top_extensions = [
        {"ext": k, "count": v}
        for k, v in sorted(ext_counts.items(), key=lambda kv: kv[1], reverse=True)[:15]
    ]
    clients, top_paths = parse_path_client_tsv(os.path.join(out_dir, "mr_path_client.tsv"))
    hive_daily = parse_hive_daily(os.path.join(out_dir, "hive_daily_status.tsv"))
    job1_counters = parse_status_log_counters(os.path.join(res_dir, "serial", "mr_status.log"))

    payload = {
        "generated_at": datetime.now().strftime("%Y-%m-%d %H:%M:%S"),
        "source": "cluster_live_export",
        "cluster": {
            "nodes": [
                {
                    "host": "master",
                    "ip": "192.168.73.129",
                    "cores": 1,
                    "ram_mb": 1819,
                    "nm_mem_mb": 0,
                    "nm_vcores": 0,
                    "roles": ["NameNode", "ResourceManager", "JobHistoryServer", "HMaster", "ZooKeeper", "HiveMetastore"],
                },
                {
                    "host": "slave1",
                    "ip": "192.168.73.130",
                    "cores": 1,
                    "ram_mb": 1819,
                    "nm_mem_mb": 512,
                    "nm_vcores": 2,
                    "roles": ["DataNode", "NodeManager", "HRegionServer", "ZooKeeper"],
                },
                {
                    "host": "slave2",
                    "ip": "192.168.73.131",
                    "cores": 1,
                    "ram_mb": 1819,
                    "nm_mem_mb": 512,
                    "nm_vcores": 2,
                    "roles": ["DataNode", "NodeManager", "HRegionServer", "ZooKeeper"],
                },
            ],
            "total_container_mb": 1024,
            "total_container_vcores": 4,
            "min_alloc_mb": 128,
            "max_alloc_mb": 512,
            "map_mb": 256,
            "reduce_mb": 256,
            "am_mb": 128,
            "split_maxsize_bytes": 4194304,
            "queues": [
                {"name": "mr", "capacity_pct": 60, "max_capacity_pct": 90, "max_am_pct": 80, "purpose": "Job1~Job3 MapReduce"},
                {"name": "hive", "capacity_pct": 40, "max_capacity_pct": 70, "max_am_pct": 80, "purpose": "HiveQL (MR Engine)"},
            ],
        },
        "experiments": experiments,
        "jobs": jobs,
        "analytics": {
            "dataset_shards": [
                {"job": "job1", "hdfs_path": "/input/job1/calgary_part1.log", "range": "1994-10-24..1995-03-16", "bytes": 17376325, "total_lines": 241902, "ok_lines": 240575, "bad_lines": 1327},
                {"job": "job2", "hdfs_path": "/input/job2/calgary_part2.log", "range": "1995-03-17..1995-07-02", "bytes": 17335195, "total_lines": 241516, "ok_lines": 240204, "bad_lines": 1312},
                {"job": "job3", "hdfs_path": "/input/job3/calgary_part3.log", "range": "1995-07-03..1995-10-11", "bytes": 17565364, "total_lines": 243321, "ok_lines": 241367, "bad_lines": 1954},
            ],
            "job1_counters": job1_counters,
            "mr_status_counts": mr_status,
            "hive_status_counts": hive_status,
            "hive_daily_status": hive_daily,
            "top_extensions": top_extensions,
            "client_classes": clients,
            "top_paths": top_paths,
        },
    }

    with io.open(args.out, "w", encoding="utf-8") as f:
        txt = json.dumps(payload, ensure_ascii=False, indent=2)
        if isinstance(txt, bytes):
            txt = txt.decode("utf-8")
        f.write(txt)
    print("EXPORTED", args.out, "jobs=", len(jobs), "daily=", len(hive_daily))


if __name__ == "__main__":
    main()
