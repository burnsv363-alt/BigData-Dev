#!/bin/bash
# Back up previous results if present and reset job_metrics HBase table for a clean 4-scenario run.
set -eu
export JAVA_HOME=/opt/module/jdk1.8.0_112
export HBASE_HOME=/opt/module/hbase-2.4.17
export PATH="$JAVA_HOME/bin:$HBASE_HOME/bin:$PATH"

RES=/opt/project4/results
if [ -d "$RES" ] && [ "$(ls -A "$RES" 2>/dev/null || true)" ]; then
  BAK="/opt/project4/results-bak-$(date +%Y%m%d%H%M%S)"
  mv "$RES" "$BAK"
  echo "Backed up old results to $BAK"
fi
mkdir -p "$RES"

if echo "exists 'job_metrics'" | hbase shell -n 2>/dev/null | grep -q 'Table job_metrics does exist'; then
  echo "truncate 'job_metrics'" | hbase shell -n
else
  hbase shell -n /opt/project4/scripts/hbase-create.txt
fi
echo "RESET_DONE"
