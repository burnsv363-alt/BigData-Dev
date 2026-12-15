#!/bin/bash
# Cross-queue contention experiment: run 3 MapReduce jobs in queue mr AND HiveQL in queue hive simultaneously.
set -u
export JAVA_HOME=/opt/module/jdk1.8.0_112
export HADOOP_HOME=/opt/module/hadoop-3.3.6
export HIVE_HOME=/opt/module/apache-hive-3.1.3-bin
export PATH="$JAVA_HOME/bin:$HADOOP_HOME/bin:$HADOOP_HOME/sbin:$HIVE_HOME/bin:$PATH"

JAR=/opt/project4/project4.jar
RES=/opt/project4/results/cross_queue
mkdir -p "$RES"

SAMPLER_PID=""
cleanup() {
  if [ -n "$SAMPLER_PID" ]; then
    kill "$SAMPLER_PID" 2>/dev/null || true
    wait "$SAMPLER_PID" 2>/dev/null || true
    SAMPLER_PID=""
  fi
}
trap cleanup EXIT

bash /opt/project4/scripts/sample-yarn.sh cross_queue "$RES/queue-timeline.tsv" &
SAMPLER_PID=$!

echo "WALL_START $(date '+%Y-%m-%d %H:%M:%S %z')" | tee "$RES/wall.txt"
WALL_START_S="$(date +%s)"
JOB_PIDS=()

launch_mr() {
  local name="$1" class="$2" inpath="$3" out="$4"
  hdfs dfs -rm -r -f "$out" >/dev/null 2>&1 || true
  local submit_ms
  submit_ms="$(date +%s%3N)"
  echo "$submit_ms" > "$RES/${name}.submit_ms"
  echo "JOB_SUBMIT $name queue=mr submit_ms=$submit_ms $(date '+%Y-%m-%d %H:%M:%S %z')" | tee -a "$RES/wall.txt"
  hadoop jar "$JAR" "$class" "$inpath" "$out" > "$RES/${name}.log" 2>&1 &
  local jpid=$!
  echo "$jpid" > "$RES/${name}.pid"
  JOB_PIDS+=("$jpid")
}

HIVE_SUBMIT_MS="$(date +%s%3N)"
echo "$HIVE_SUBMIT_MS" > "$RES/hive.submit_ms"
echo "JOB_SUBMIT hive_date_status queue=hive submit_ms=$HIVE_SUBMIT_MS $(date '+%Y-%m-%d %H:%M:%S %z')" | tee -a "$RES/wall.txt"
hive -f /opt/project4/scripts/hive-date-status.sql > "$RES/hive.log" 2>&1 &
HIVE_PID=$!
echo "$HIVE_PID" > "$RES/hive.pid"
JOB_PIDS+=("$HIVE_PID")

sleep 2
launch_mr mr_status edu.henau.bigdata.project4.StatusCountJob /input/job1 /output/project4/cross/status
launch_mr mr_token edu.henau.bigdata.project4.TokenFreqJob /input/job2 /output/project4/cross/token
launch_mr mr_path_client edu.henau.bigdata.project4.PathClientJob /input/job3 /output/project4/cross/path

sleep 12
{
  echo "=== YARN RUNNING APPS ==="
  yarn application -list -appStates RUNNING,ACCEPTED
  echo "=== QUEUE MR ==="
  yarn queue -status mr
  echo "=== QUEUE HIVE ==="
  yarn queue -status hive
} | tee "$RES/yarn-contention-snapshot.txt"

for jpid in "${JOB_PIDS[@]}"; do
  wait "$jpid" || true
done
cleanup

echo "WALL_END $(date '+%Y-%m-%d %H:%M:%S %z')" | tee -a "$RES/wall.txt"
echo "WALL_ELAPSED_S $(( $(date +%s) - WALL_START_S ))" | tee -a "$RES/wall.txt"
yarn application -list -appStates ALL | tee "$RES/yarn-list.txt"

for name in mr_status mr_token mr_path_client; do
  app="$(awk '/Submitted application application_/{print $NF; exit}' "$RES/${name}.log")"
  submit_ms="$(cat "$RES/${name}.submit_ms" 2>/dev/null || true)"
  echo "APP $name $app" | tee -a "$RES/wall.txt"
  if [ -n "$app" ]; then
    bash /opt/project4/scripts/record-metrics.sh "$app" "$name" mr "$RES/${name}.log" "$submit_ms" cross_queue /opt/project4/results/metrics.tsv
    yarn application -status "$app" > "$RES/${name}.yarn"
  fi
done

idx=0
for app in $(grep -oE 'application_[0-9]+_[0-9]+' "$RES/hive.log" | awk '!seen[$0]++'); do
  idx=$((idx + 1))
  stage_type="hive_date_status_s${idx}"
  echo "APP $stage_type $app" | tee -a "$RES/wall.txt"
  bash /opt/project4/scripts/record-metrics.sh "$app" "$stage_type" hive "$RES/hive.log" "$HIVE_SUBMIT_MS" cross_queue /opt/project4/results/metrics.tsv || true
  yarn application -status "$app" > "$RES/hive_s${idx}.yarn" || true
done

echo CROSS_QUEUE_DONE
