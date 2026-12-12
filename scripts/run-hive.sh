#!/bin/bash
set -u
export JAVA_HOME=/opt/module/jdk1.8.0_112
export HADOOP_HOME=/opt/module/hadoop-3.3.6
export HIVE_HOME=/opt/module/apache-hive-3.1.3-bin
export PATH="$JAVA_HOME/bin:$HADOOP_HOME/bin:$HIVE_HOME/bin:$PATH"
RES=/opt/project4/results/hive
mkdir -p "$RES"
echo "WALL_START $(date '+%Y-%m-%d %H:%M:%S %z')" | tee "$RES/wall.txt"
WALL_START_S="$(date +%s)"
hive -f /opt/project4/scripts/hive-date-status.sql > "$RES/hive.log" 2>&1
rc=$?
echo "WALL_END $(date '+%Y-%m-%d %H:%M:%S %z') exit=$rc" | tee -a "$RES/wall.txt"
echo "WALL_ELAPSED_S $(( $(date +%s) - WALL_START_S ))" | tee -a "$RES/wall.txt"
app="$(awk '/Submitted application application_/{print $NF; exit}' "$RES/hive.log")"
echo "APP $app" | tee -a "$RES/wall.txt"
if [ -n "$app" ]; then
  bash /opt/project4/scripts/record-metrics.sh "$app" hive_date_status hive "$RES/hive.log" /opt/project4/results/metrics.tsv || true
  yarn application -status "$app" > "$RES/hive.yarn" || true
fi
echo HIVE_DONE exit=$rc
exit $rc
