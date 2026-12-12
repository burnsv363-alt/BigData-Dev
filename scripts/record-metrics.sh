#!/bin/bash
# Record one YARN application into results/metrics.tsv and HBase.
# Usage: record-metrics.sh <applicationId> <jobType> <queue> <logfile>
set -u
APP="$1"
TYPE="$2"
QUEUE="$3"
LOG="$4"
OUT="${5:-/opt/project4/results/metrics.tsv}"
mkdir -p "$(dirname "$OUT")"
export JAVA_HOME=/opt/module/jdk1.8.0_112
export HADOOP_HOME=/opt/module/hadoop-3.3.6
export HBASE_HOME=/opt/module/hbase-2.4.17
export PATH="$JAVA_HOME/bin:$HADOOP_HOME/bin:$HBASE_HOME/bin:$PATH"

STATUS="$(yarn application -status "$APP")"
echo "$STATUS" > "/opt/project4/results/${APP}.status"
field() { printf '%s\n' "$STATUS" | awk -F: -v k="$1" '$1 ~ k {gsub(/^[ \t]+/,"",$2); print $2; exit}'; }
START_MS="$(field "Start-Time")"
FINISH_MS="$(field "Finish-Time")"
STATE="$(field "Final-State")"
if [ -z "$STATE" ]; then STATE="$(field "State")"; fi
ALLOC="$(printf '%s\n' "$STATUS" | awk -F: '/Aggregate Resource Allocation/{sub(/^[^:]*: /,"",$0); print; exit}')"
MEM="$(printf '%s\n' "$ALLOC" | awk '{print $1}')"
VCORE="$(printf '%s\n' "$ALLOC" | awk '{print $3}' | tr -d ',')"
MAPS="$(grep -o 'Launched map tasks=[0-9][0-9]*' "$LOG" | head -1 | cut -d= -f2)"
REDS="$(grep -o 'Launched reduce tasks=[0-9][0-9]*' "$LOG" | head -1 | cut -d= -f2)"
MAPS="${MAPS:-0}"
REDS="${REDS:-0}"
CONTAINERS=$((MAPS + REDS + 1))
ELAPSED=$((FINISH_MS - START_MS))
SUBMIT_STAMP="$(date -d "@$((START_MS/1000))" +%Y%m%d%H%M%S)"
ROW="${TYPE}_${SUBMIT_STAMP}"
printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' \
  "$ROW" "$APP" "$TYPE" "$QUEUE" "$STATE" "$START_MS" "$FINISH_MS" "$ELAPSED" \
  "$VCORE" "$MEM" "$MAPS" "$REDS" "$CONTAINERS" >> "$OUT"
hbase shell <<EOF
put 'job_metrics', '$ROW', 'info:job_id', '$APP'
put 'job_metrics', '$ROW', 'info:type', '$TYPE'
put 'job_metrics', '$ROW', 'info:queue', '$QUEUE'
put 'job_metrics', '$ROW', 'info:status', '$STATE'
put 'job_metrics', '$ROW', 'time:submit_ms', '$START_MS'
put 'job_metrics', '$ROW', 'time:start_ms', '$START_MS'
put 'job_metrics', '$ROW', 'time:finish_ms', '$FINISH_MS'
put 'job_metrics', '$ROW', 'time:elapsed_ms', '$ELAPSED'
put 'job_metrics', '$ROW', 'resource:vcore_seconds', '$VCORE'
put 'job_metrics', '$ROW', 'resource:memory_mb_seconds', '$MEM'
put 'job_metrics', '$ROW', 'resource:map_tasks', '$MAPS'
put 'job_metrics', '$ROW', 'resource:reduce_tasks', '$REDS'
put 'job_metrics', '$ROW', 'resource:containers', '$CONTAINERS'
EOF
echo "RECORDED $ROW $APP elapsed_ms=$ELAPSED"
