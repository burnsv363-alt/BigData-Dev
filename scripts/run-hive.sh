#!/bin/bash
# Run Hive date+status aggregation alone on queue hive and record ALL spawned MR stages.
set -u
export JAVA_HOME=/opt/module/jdk1.8.0_112
export HADOOP_HOME=/opt/module/hadoop-3.3.6
export HIVE_HOME=/opt/module/apache-hive-3.1.3-bin
export PATH="$JAVA_HOME/bin:$HADOOP_HOME/bin:$HIVE_HOME/bin:$PATH"

RES=/opt/project4/results/hive
OUT_DIR=/opt/project4/results/outputs
mkdir -p "$RES" "$OUT_DIR"

SAMPLER_PID=""
cleanup() {
  if [ -n "$SAMPLER_PID" ]; then
    kill "$SAMPLER_PID" 2>/dev/null || true
    wait "$SAMPLER_PID" 2>/dev/null || true
    SAMPLER_PID=""
  fi
}
trap cleanup EXIT

bash /opt/project4/scripts/sample-yarn.sh hive_solo "$RES/queue-timeline.tsv" &
SAMPLER_PID=$!

SUBMIT_MS="$(date +%s%3N)"
echo "WALL_START $(date '+%Y-%m-%d %H:%M:%S %z') submit_ms=$SUBMIT_MS" | tee "$RES/wall.txt"
WALL_START_S="$(date +%s)"
hive -f /opt/project4/scripts/hive-date-status.sql > "$RES/hive.log" 2>&1
rc=$?
cleanup
echo "WALL_END $(date '+%Y-%m-%d %H:%M:%S %z') exit=$rc" | tee -a "$RES/wall.txt"
echo "WALL_ELAPSED_S $(( $(date +%s) - WALL_START_S ))" | tee -a "$RES/wall.txt"

idx=0
for app in $(grep -oE 'application_[0-9]+_[0-9]+' "$RES/hive.log" | awk '!seen[$0]++'); do
  idx=$((idx + 1))
  stage_type="hive_date_status_s${idx}"
  echo "APP stage=$idx $app" | tee -a "$RES/wall.txt"
  bash /opt/project4/scripts/record-metrics.sh "$app" "$stage_type" hive "$RES/hive.log" "$SUBMIT_MS" hive_solo /opt/project4/results/metrics.tsv || true
  yarn application -status "$app" > "$RES/hive_s${idx}.yarn" || true
done

hive -S -e "SET hive.cli.print.header=false; SET mapreduce.job.queuename=hive; SELECT dt, status_code, cnt FROM project4.calgary_by_date_status ORDER BY dt, status_code;" > "$OUT_DIR/hive_daily_status.tsv" 2>/dev/null || true
hive -S -e "SET hive.cli.print.header=false; SET mapreduce.job.queuename=hive; SELECT status_code, SUM(cnt) FROM project4.calgary_by_date_status GROUP BY status_code ORDER BY status_code;" > "$OUT_DIR/hive_status_sum.tsv" 2>/dev/null || true

echo '=== HIVE RECONCILIATION SUM ==='
cat "$OUT_DIR/hive_status_sum.tsv"
echo HIVE_DONE exit=$rc
exit $rc
