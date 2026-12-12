#!/bin/bash
# Submit the three MapReduce jobs at the same time. Timestamps are taken on master.
set -u
export JAVA_HOME=/opt/module/jdk1.8.0_112
export HADOOP_HOME=/opt/module/hadoop-3.3.6
export PATH="$JAVA_HOME/bin:$HADOOP_HOME/bin:$HADOOP_HOME/sbin:$PATH"
JAR=/opt/project4/project4.jar
IN=/input/logs/calgary_access_log
RES=/opt/project4/results/concurrent
mkdir -p "$RES"
echo "WALL_START $(date '+%Y-%m-%d %H:%M:%S %z')" | tee "$RES/wall.txt"
WALL_START_S="$(date +%s)"

launch() {
  local name="$1" class="$2" out="$3"
  hdfs dfs -rm -r -f "$out" >/dev/null 2>&1 || true
  echo "JOB_SUBMIT $name $(date '+%Y-%m-%d %H:%M:%S %z')" | tee -a "$RES/wall.txt"
  hadoop jar "$JAR" "$class" "$IN" "$out" > "$RES/${name}.log" 2>&1 &
  echo $! > "$RES/${name}.pid"
}

launch mr_status edu.henau.bigdata.project4.StatusCountJob /output/project4/concurrent/status
launch mr_token edu.henau.bigdata.project4.TokenFreqJob /output/project4/concurrent/token
launch mr_path_client edu.henau.bigdata.project4.PathClientJob /output/project4/concurrent/path
wait || true
echo "WALL_END $(date '+%Y-%m-%d %H:%M:%S %z')" | tee -a "$RES/wall.txt"
echo "WALL_ELAPSED_S $(( $(date +%s) - WALL_START_S ))" | tee -a "$RES/wall.txt"
yarn application -list -appStates ALL | tee "$RES/yarn-list.txt"

for name in mr_status mr_token mr_path_client; do
  app="$(awk '/Submitted application application_/{print $NF; exit}' "$RES/${name}.log")"
  echo "APP $name $app" | tee -a "$RES/wall.txt"
  if [ -n "$app" ]; then
    bash /opt/project4/scripts/record-metrics.sh "$app" "${name}_concurrent" mr "$RES/${name}.log" /opt/project4/results/metrics.tsv
    yarn application -status "$app" > "$RES/${name}.yarn"
  fi
done
echo CONCURRENT_DONE
