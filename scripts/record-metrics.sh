#!/bin/bash
# Record one YARN application into results/metrics.tsv and HBase via MetricsRecorder.java.
# Usage: record-metrics.sh <applicationId> <jobType> <queue> <logfile> [submitMs] [experiment] [metricsTsv]
set -u
APP="$1"
TYPE="$2"
QUEUE="$3"
LOG="$4"
ARG_SUBMIT_MS="${5:-}"
EXPERIMENT="${6:-default}"
OUT="${7:-/opt/project4/results/metrics.tsv}"

mkdir -p "$(dirname "$OUT")"
export JAVA_HOME=/opt/module/jdk1.8.0_112
export HADOOP_HOME=/opt/module/hadoop-3.3.6
export HBASE_HOME=/opt/module/hbase-2.4.17
export PATH="$JAVA_HOME/bin:$HADOOP_HOME/bin:$HBASE_HOME/bin:$PATH"

JAR=/opt/project4/project4.jar
CP_CACHE=/tmp/project4-hbase.cp
if [ ! -s "$CP_CACHE" ]; then
  hbase classpath > "$CP_CACHE"
fi
HBASE_CP="$(cat "$CP_CACHE")"

STATUS="$(yarn application -status "$APP")"
echo "$STATUS" > "/opt/project4/results/${APP}.status"

APP_JSON="$(curl -sf --max-time 4 "http://master:8088/ws/v1/cluster/apps/${APP}" 2>/dev/null || true)"
JOB_ID="${APP/application_/job_}"
HIST_JSON=""
for _ in 1 2 3 4 5; do
  HIST_JSON="$(curl -sf --max-time 3 "http://master:19888/ws/v1/history/mapreduce/jobs/${JOB_ID}" 2>/dev/null || true)"
  if [ -n "$HIST_JSON" ]; then
    break
  fi
  sleep 1
done

PARSED="$(python -c '
import json, re, sys

status_txt, app_json_txt, hist_json_txt, log_path, arg_submit = sys.argv[1:6]
res = {
    "submit_ms": 0,
    "start_ms": 0,
    "finish_ms": 0,
    "elapsed_ms": 0,
    "state": "UNKNOWN",
    "vcore_seconds": 0,
    "memory_mb_seconds": 0,
    "maps": 0,
    "reduces": 0,
    "queue": ""
}

def field(name):
    for line in status_txt.splitlines():
        if ":" in line:
            k, v = line.split(":", 1)
            if name in k:
                return v.strip()
    return ""

st_ms = field("Start-Time")
fn_ms = field("Finish-Time")
if st_ms.isdigit():
    res["start_ms"] = int(st_ms)
if fn_ms.isdigit():
    res["finish_ms"] = int(fn_ms)
final_st = field("Final-State") or field("State")
if final_st:
    res["state"] = final_st
q_cli = field("Queue")
if q_cli:
    res["queue"] = q_cli

alloc = field("Aggregate Resource Allocation")
m_alloc = re.search(r"(\d+)\s+MB-seconds,\s+(\d+)\s+vcore-seconds", alloc)
if m_alloc:
    res["memory_mb_seconds"] = int(m_alloc.group(1))
    res["vcore_seconds"] = int(m_alloc.group(2))

if app_json_txt:
    try:
        app_obj = json.loads(app_json_txt).get("app", {})
        if app_obj.get("startedTime"):
            res["start_ms"] = int(app_obj["startedTime"])
        if app_obj.get("launchTime") and int(app_obj["launchTime"]) > 0:
            res["start_ms"] = int(app_obj["launchTime"])
        if app_obj.get("startedTime") and not arg_submit:
            res["submit_ms"] = int(app_obj["startedTime"])
        if app_obj.get("finishedTime"):
            res["finish_ms"] = int(app_obj["finishedTime"])
        if app_obj.get("finalStatus") and app_obj.get("finalStatus") != "UNDEFINED":
            res["state"] = app_obj["finalStatus"]
        elif app_obj.get("state"):
            res["state"] = app_obj["state"]
        if app_obj.get("vcoreSeconds") is not None:
            res["vcore_seconds"] = int(app_obj["vcoreSeconds"])
        if app_obj.get("memorySeconds") is not None:
            res["memory_mb_seconds"] = int(app_obj["memorySeconds"])
        if app_obj.get("queue"):
            res["queue"] = app_obj["queue"]
    except Exception:
        pass

if hist_json_txt:
    try:
        job_obj = json.loads(hist_json_txt).get("job", {})
        if job_obj.get("submitTime"):
            res["submit_ms"] = int(job_obj["submitTime"])
        if job_obj.get("startTime"):
            res["start_ms"] = int(job_obj["startTime"])
        if job_obj.get("finishTime"):
            res["finish_ms"] = int(job_obj["finishTime"])
        if job_obj.get("mapsTotal") is not None:
            res["maps"] = int(job_obj["mapsTotal"])
        if job_obj.get("reducesTotal") is not None:
            res["reduces"] = int(job_obj["reducesTotal"])
        if job_obj.get("state"):
            res["state"] = job_obj["state"]
    except Exception:
        pass

if arg_submit and arg_submit.isdigit() and res["submit_ms"] == 0:
    res["submit_ms"] = int(arg_submit)
if res["submit_ms"] == 0:
    res["submit_ms"] = res["start_ms"]
if res["maps"] == 0 and log_path:
    try:
        with open(log_path, "r") as f:
            txt = f.read()
        m_map = re.search(r"Launched map tasks=(\d+)", txt)
        m_red = re.search(r"Launched reduce tasks=(\d+)", txt)
        if m_map:
            res["maps"] = int(m_map.group(1))
        if m_red:
            res["reduces"] = int(m_red.group(1))
    except Exception:
        pass

if res["finish_ms"] > 0 and res["start_ms"] > 0:
    res["elapsed_ms"] = res["finish_ms"] - res["start_ms"]
elif res["finish_ms"] > 0 and res["submit_ms"] > 0:
    res["elapsed_ms"] = res["finish_ms"] - res["submit_ms"]

print("\t".join([
    str(res["submit_ms"]),
    str(res["start_ms"]),
    str(res["finish_ms"]),
    str(res["elapsed_ms"]),
    str(res["state"]),
    str(res["vcore_seconds"]),
    str(res["memory_mb_seconds"]),
    str(res["maps"]),
    str(res["reduces"]),
    str(res["queue"]),
]))
' "$STATUS" "$APP_JSON" "$HIST_JSON" "$LOG" "$ARG_SUBMIT_MS")"

IFS=$'\t' read -r SUBMIT_MS START_MS FINISH_MS ELAPSED STATE VCORE MEM MAPS REDS APP_QUEUE <<< "$PARSED"
if [ -n "$APP_QUEUE" ]; then
  QUEUE="$APP_QUEUE"
fi
CONTAINERS=$((MAPS + REDS + 1))
STAMP_MS="$SUBMIT_MS"
if [ "$STAMP_MS" -eq 0 ] 2>/dev/null; then
  STAMP_MS="$START_MS"
fi
SUBMIT_STAMP="$(date -d "@$((STAMP_MS / 1000))" +%Y%m%d%H%M%S)"
ROW="${TYPE}_${SUBMIT_STAMP}"

if [ ! -f "$OUT" ]; then
  printf 'row_key\tjob_id\ttype\texperiment\tqueue\tstatus\tsubmit_ms\tstart_ms\tfinish_ms\telapsed_ms\tvcore_seconds\tmemory_mb_seconds\tmap_tasks\treduce_tasks\tcontainers\n' > "$OUT"
fi
printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
  "$ROW" "$APP" "$TYPE" "$EXPERIMENT" "$QUEUE" "$STATE" \
  "$SUBMIT_MS" "$START_MS" "$FINISH_MS" "$ELAPSED" \
  "$VCORE" "$MEM" "$MAPS" "$REDS" "$CONTAINERS" >> "$OUT"

java -cp "${JAR}:${HBASE_CP}" edu.henau.bigdata.project4.MetricsRecorder \
  "$ROW" "$APP" "$TYPE" "$QUEUE" "$STATE" \
  "$SUBMIT_MS" "$START_MS" "$FINISH_MS" "$ELAPSED" \
  "$VCORE" "$MEM" "$MAPS" "$REDS" "$CONTAINERS" "$EXPERIMENT"

echo "RECORDED $ROW $APP exp=$EXPERIMENT queue=$QUEUE elapsed_ms=$ELAPSED maps=$MAPS reds=$REDS"
