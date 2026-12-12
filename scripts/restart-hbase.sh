#!/bin/bash
export JAVA_HOME=/opt/module/jdk1.8.0_112
export HBASE_HOME=/opt/module/hbase-2.4.17
export PATH="$JAVA_HOME/bin:$HBASE_HOME/bin:$PATH"
"$HBASE_HOME/bin/stop-hbase.sh" || true
sleep 3
for pid in $(jps -l | awk '/HMaster|HRegionServer/{print $1}'); do
  kill "$pid" 2>/dev/null || true
done
sleep 2
"$HBASE_HOME/bin/start-hbase.sh"
sleep 25
jps -l | grep -E 'HMaster|HRegion' || true
hbase shell -n <<'EOS'
create 'job_metrics', {NAME => 'info'}, {NAME => 'time'}, {NAME => 'resource'}
exists 'job_metrics'
EOS
echo HBASE_TABLE_DONE
