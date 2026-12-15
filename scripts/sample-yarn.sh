#!/bin/bash
# Sample YARN CapacityScheduler queue usage every 3 seconds into TSV for experiment timeline visualization.
# Usage: sample-yarn.sh <experiment> <outputTsv>
set -u
EXP="$1"
OUT="$2"
mkdir -p "$(dirname "$OUT")"
printf 'ts_ms\texperiment\tmr_used_pct\tmr_abs_used_pct\tmr_mem_mb\tmr_vcores\tmr_active_apps\tmr_pending_apps\thive_used_pct\thive_abs_used_pct\thive_mem_mb\thive_vcores\thive_active_apps\thive_pending_apps\n' > "$OUT"

while true; do
  RAW="$(curl -sf --max-time 2 http://master:8088/ws/v1/cluster/scheduler 2>/dev/null || true)"
  if [ -n "$RAW" ]; then
    TS_MS="$(date +%s%3N)"
    printf '%s' "$RAW" | python -c '
import json, sys
exp = sys.argv[1]
ts_ms = sys.argv[2]
try:
    data = json.loads(sys.stdin.read())
    queues = data.get("scheduler", {}).get("schedulerInfo", {}).get("queues", {}).get("queue", [])
except Exception:
    sys.exit(0)
by_name = {}
for q in queues:
    by_name[q.get("queueName", "")] = q
def row(name):
    q = by_name.get(name, {})
    res = q.get("resourcesUsed", {})
    return [
        "%.2f" % float(q.get("usedCapacity", 0.0)),
        "%.2f" % float(q.get("absoluteUsedCapacity", 0.0)),
        str(int(res.get("memory", 0))),
        str(int(res.get("vCores", 0))),
        str(int(q.get("numActiveApplications", 0))),
        str(int(q.get("numPendingApplications", 0))),
    ]
vals = [ts_ms, exp] + row("mr") + row("hive")
print("\t".join(vals))
' "$EXP" "$TS_MS" >> "$OUT" || true
  fi
  sleep 3
done
