#!/usr/bin/env python3
"""Split calgary_access_log chronologically into three HDFS job shards."""

import argparse
import os
import re
from collections import Counter

TIMESTAMP_RE = re.compile(rb"\[(\d{2})/([A-Za-z]{3})/(\d{4}):")
FULL_LOG_RE = re.compile(
    rb'^(\S+)\s+\S+\s+\S+\s+\[(\d{2})/([A-Za-z]{3})/(\d{4}):\d{2}:\d{2}:\d{2}\s+[+-]\d{4}\]\s+"[A-Z]+\s+(\S+)\s+HTTP/\d\.\d"\s+(\d{3})\s+\S+\s*$'
)
MONTHS = {
    b"Jan": "01",
    b"Feb": "02",
    b"Mar": "03",
    b"Apr": "04",
    b"May": "05",
    b"Jun": "06",
    b"Jul": "07",
    b"Aug": "08",
    b"Sep": "09",
    b"Oct": "10",
    b"Nov": "11",
    b"Dec": "12",
}


def extract_date(raw_line: bytes):
    match = TIMESTAMP_RE.search(raw_line)
    if not match:
        return None
    month = MONTHS.get(match.group(2))
    if not month:
        return None
    return f"{match.group(3).decode('ascii')}-{month}-{match.group(1).decode('ascii')}"


def main():
    parser = argparse.ArgumentParser(description="Split calgary_access_log into job1, job2, job3 shards.")
    parser.add_argument("--input", default="calgary_access_log", help="Path to calgary_access_log")
    parser.add_argument("--outdir", default="data", help="Output base directory")
    parser.add_argument("--cut1", default="1995-03-17", help="Start date (inclusive) for job2")
    parser.add_argument("--cut2", default="1995-07-03", help="Start date (inclusive) for job3")
    args = parser.parse_args()

    shard_specs = [
        ("job1", "calgary_part1.log"),
        ("job2", "calgary_part2.log"),
        ("job3", "calgary_part3.log"),
    ]
    paths = []
    handles = []
    stats = [
        {"total": 0, "ok": 0, "bad": 0, "bytes": 0, "min_date": None, "max_date": None, "status": Counter()}
        for _ in shard_specs
    ]

    for folder, filename in shard_specs:
        d = os.path.join(args.outdir, folder)
        os.makedirs(d, exist_ok=True)
        p = os.path.join(d, filename)
        paths.append(p)
        handles.append(open(p, "wb"))

    current_shard = 0
    try:
        with open(args.input, "rb") as src:
            for raw in src:
                dt = extract_date(raw)
                if dt:
                    if current_shard == 0 and dt >= args.cut1:
                        current_shard = 1
                    elif current_shard == 1 and dt >= args.cut2:
                        current_shard = 2
                    st = stats[current_shard]
                    if st["min_date"] is None or dt < st["min_date"]:
                        st["min_date"] = dt
                    if st["max_date"] is None or dt > st["max_date"]:
                        st["max_date"] = dt

                handles[current_shard].write(raw)
                st = stats[current_shard]
                st["total"] += 1
                st["bytes"] += len(raw)

                stripped = raw.rstrip(b"\r\n")
                m = FULL_LOG_RE.match(stripped)
                if m and MONTHS.get(m.group(3)):
                    st["ok"] += 1
                    st["status"][m.group(6).decode("ascii")] += 1
                else:
                    st["bad"] += 1
    finally:
        for h in handles:
            h.close()

    for idx, (folder, filename) in enumerate(shard_specs):
        st = stats[idx]
        print(
            f"{folder}/{filename}: bytes={st['bytes']} total={st['total']} "
            f"ok={st['ok']} bad={st['bad']} range={st['min_date']}..{st['max_date']}"
        )
        print("  status:", dict(sorted(st["status"].items())))


if __name__ == "__main__":
    main()
