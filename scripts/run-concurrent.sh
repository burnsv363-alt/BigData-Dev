#!/bin/bash
# Submit Job1, Job2, Job3 concurrently to queue mr reading /input/job1, /input/job2, /input/job3.
set -u
export JAVA_HOME=/opt/module/jdk1.8.0_112
export HADOOP_HOME=/opt/module/hadoop-3.3.6
export PATH="$JAVA_HOME/bin:$HADOOP_HOME/bin:$HADOOP_HOME/sbin:$PATH"

JAR=/opt/project4/project4.jar
RES=/opt/project4/results/concurrent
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

bash /opt/project4/scripts/sample-yarn.sh concurrent "$RES/queue-timeline.tsv" &
SAMPLER_PID=$!

echo "WALL_START $(date '+%Y-%m-%d %H:%M:%S %z')" | tee "$RES/wall.txt"
WALL_START_S="$(date +%s)"
JOB_PIDS=()

launch() {
  local name="$1" class="$2" inpath="$3" out="$4"
  hdfs dfs -rm -r -f "$out" >/dev/null 2>&1 || true
  local submit_ms
  submit_ms="$(date +%s%3N)"
  echo "$submit_ms" > "$RES/${name}.submit_ms"
  echo "JOB_SUBMIT $name submit_ms=$submit_ms $(date '+%Y-%m-%d %H:%M:%S %z')" | tee -a "$RES/wall.txt"
  hadoop jar "$JAR" "$class" "$inpath" "$out" > "$RES/${name}.log" 2>&1 &
  local jpid=$!
  echo "$jpid" > "$RES/${name}.pid"
  JOB_PIDS+=("$jpid")
}

launch mr_status edu.henau.bigdata.project4.StatusCountJob /input/job1 /output/project4/concurrent/status
launch mr_token edu.henau.bigdata.project4.TokenFreqJob /input/job2 /output/project4/concurrent/token
launch mr_path_client edu.henau.bigdata.project4.PathClientJob /input/job3 /output/project4/concurrent/path

sleep 8
yarn application -list -appStates RUNNING,ACCEPTED | tee "$RES/yarn-running-snapshot.txt"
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
    bash /opt/project4/scripts/record-metrics.sh "$app" "$name" mr "$RES/${name}.log" "$submit_ms" concurrent /opt/project4/results/metrics.tsv
    yarn application -status "$app" > "$RES/${name}.yarn"
  fi
done
echo CONCURRENT_DONE
