#!/bin/bash
# Export HBase job_metrics (using MetricsQuery.java) and build metrics-export.json for the dashboard.
set -eu
export JAVA_HOME=/opt/module/jdk1.8.0_112
export HADOOP_HOME=/opt/module/hadoop-3.3.6
export HBASE_HOME=/opt/module/hbase-2.4.17
export PATH="$JAVA_HOME/bin:$HADOOP_HOME/bin:$HBASE_HOME/bin:$PATH"

JAR=/opt/project4/project4.jar
RES=/opt/project4/results
CP_CACHE=/tmp/project4-hbase.cp
if [ ! -s "$CP_CACHE" ]; then
  hbase classpath > "$CP_CACHE"
fi
HBASE_CP="$(cat "$CP_CACHE")"

java -cp "${JAR}:${HBASE_CP}" edu.henau.bigdata.project4.MetricsQuery --format json > "$RES/hbase-metrics.json"
{
  echo "=== ALL JOB METRICS ==="
  java -cp "${JAR}:${HBASE_CP}" edu.henau.bigdata.project4.MetricsQuery --format table
  echo ""
  echo "=== FILTER: --type mr_status ==="
  java -cp "${JAR}:${HBASE_CP}" edu.henau.bigdata.project4.MetricsQuery --type mr_status --format table
  echo ""
  echo "=== FILTER: --type hive_date_status ==="
  java -cp "${JAR}:${HBASE_CP}" edu.henau.bigdata.project4.MetricsQuery --type hive_date_status --format table
} | tee "$RES/hbase-query-samples.txt"

python /opt/project4/scripts/export-dashboard.py --results "$RES" --out "$RES/metrics-export.json"
echo EXPORT_DONE
