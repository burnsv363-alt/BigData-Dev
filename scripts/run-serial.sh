#!/bin/bash
# Serial Job1 -> Job2 -> Job3 on queue mr. Timestamps are taken on master.
set -u
export JAVA_HOME=/opt/module/jdk1.8.0_112
export HADOOP_HOME=/opt/module/hadoop-3.3.6
export PATH="$JAVA_HOME/bin:$HADOOP_HOME/bin:$HADOOP_HOME/sbin:$PATH"
JAR=/opt/project4/project4.jar
IN=/input/logs/calgary_access_log
RES=/opt/project4/results/serial
mkdir -p "$RES"
WALL_START="$(date '+%Y-%m-%d %H:%M:%S %z')"
WALL_START_S="$(date +%s)"
echo "WALL_START $WALL_START" | tee "$RES/wall.txt"

run_one() {
  local name="$1" class="$2" out="$3"
  hdfs dfs -rm -r -f "$out" >/dev/null 2>&1 || true
  local log="$RES/${name}.log"
  echo "JOB_START $name $(date '+%Y-%m-%d %H:%M:%S %z')" | tee -a "$RES/wall.txt"
  hadoop jar "$JAR" "$class" "$IN" "$out" > "$log" 2>&1
  local rc=$?
  echo "JOB_END $name $(date '+%Y-%m-%d %H:%M:%S %z') exit=$rc" | tee -a "$RES/wall.txt"
  local app
  app="$(awk '/Submitted application application_/{print $NF; exit}' "$log")"
  echo "APP $name $app" | tee -a "$RES/wall.txt"
  if [ -n "$app" ]; then
    bash /opt/project4/scripts/record-metrics.sh "$app" "$name" mr "$log" /opt/project4/results/metrics.tsv
    yarn application -status "$app" > "$RES/${name}.yarn"
  fi
  return $rc
}

run_one mr_status edu.henau.bigdata.project4.StatusCountJob /output/project4/serial/status
run_one mr_token edu.henau.bigdata.project4.TokenFreqJob /output/project4/serial/token
run_one mr_path_client edu.henau.bigdata.project4.PathClientJob /output/project4/serial/path
WALL_END="$(date '+%Y-%m-%d %H:%M:%S %z')"
WALL_END_S="$(date +%s)"
echo "WALL_END $WALL_END" | tee -a "$RES/wall.txt"
echo "WALL_ELAPSED_S $((WALL_END_S - WALL_START_S))" | tee -a "$RES/wall.txt"
echo '=== STATUS OUTPUT ==='
hdfs dfs -cat /output/project4/serial/status/part-r-00000
echo SERIAL_DONE
