#!/bin/bash
# Start ZooKeeper, HDFS, YARN, JobHistoryServer, HBase, and Hive Metastore. Does not format HDFS.
set -u
export JAVA_HOME=/opt/module/jdk1.8.0_112
export HADOOP_HOME=/opt/module/hadoop-3.3.6
export HBASE_HOME=/opt/module/hbase-2.4.17
export ZOOKEEPER_HOME=/opt/module/apache-zookeeper-3.7.2-bin
export HIVE_HOME=/opt/module/apache-hive-3.1.3-bin
export PATH="$JAVA_HOME/bin:$HADOOP_HOME/bin:$HADOOP_HOME/sbin:$ZOOKEEPER_HOME/bin:$HBASE_HOME/bin:$HIVE_HOME/bin:$PATH"

if [ "$(hostname)" != "master" ]; then
  echo "start-cluster.sh runs on master"
  exit 1
fi

setenforce 0 || true
for host in slave1 slave2; do
  ssh -o BatchMode=yes "$host" 'setenforce 0 || true'
done

start_zk_if_down() {
  local host="$1"
  local cmd="export JAVA_HOME=$JAVA_HOME; export ZOOKEEPER_HOME=$ZOOKEEPER_HOME; if ! $JAVA_HOME/bin/jps -l | grep -q QuorumPeerMain; then rm -f /opt/module/zk372-data/zookeeper_server.pid; \$ZOOKEEPER_HOME/bin/zkServer.sh start; else echo 'ZooKeeper already running'; fi"
  if [ "$host" = "master" ]; then
    bash -c "$cmd"
  else
    ssh -o BatchMode=yes "$host" "$cmd"
  fi
}

for host in master slave1 slave2; do
  start_zk_if_down "$host"
done
sleep 5
for host in master slave1 slave2; do
  echo "--- ZK STATUS $host ---"
  if [ "$host" = "master" ]; then
    "$ZOOKEEPER_HOME/bin/zkServer.sh" status || true
  else
    ssh -o BatchMode=yes "$host" "export JAVA_HOME=$JAVA_HOME; $ZOOKEEPER_HOME/bin/zkServer.sh status" || true
  fi
done

"$HADOOP_HOME/sbin/start-dfs.sh"
sleep 8
if "$HADOOP_HOME/bin/hdfs" dfsadmin -safemode get 2>/dev/null | grep -q 'Safe mode is ON'; then
  if "$HADOOP_HOME/bin/hdfs" dfsadmin -report 2>/dev/null | grep -q 'Missing blocks: 0'; then
    "$HADOOP_HOME/bin/hdfs" dfsadmin -safemode leave || true
  else
    "$HADOOP_HOME/bin/hdfs" dfsadmin -safemode wait || true
  fi
fi

# Preserve MapReduce history files across service restarts.
echo '=== PREPARE MAPREDUCE HISTORY DIRECTORIES ==='
hdfs dfs -mkdir -p /mr-history/tmp /mr-history/done
hdfs dfs -chmod -R 1777 /mr-history
hdfs dfs -mkdir -p /tmp/logs
hdfs dfs -chmod -R 1777 /tmp/logs

"$HADOOP_HOME/sbin/start-yarn.sh"

if ! jps -l | grep -q 'JobHistoryServer'; then
  "$HADOOP_HOME/bin/mapred" --daemon start historyserver
  sleep 3
fi

"$HBASE_HOME/bin/start-hbase.sh"

if ! "$HIVE_HOME/bin/schematool" -dbType mysql -info >/tmp/hive-schema-info.txt 2>&1; then
  echo '=== HIVE INIT SCHEMA ==='
  "$HIVE_HOME/bin/schematool" -dbType mysql -initSchema || true
fi
if ! ss -lnt | grep -q ':9083'; then
  mkdir -p /opt/module/hive-logs
  nohup "$HIVE_HOME/bin/hive" --service metastore > /opt/module/hive-logs/metastore.out 2>&1 &
  echo "metastore_pid=$!"
  sleep 8
fi

echo '=== JPS MASTER ==='
jps -l
echo '=== JPS SLAVE1 ==='
ssh -o BatchMode=yes slave1 'export JAVA_HOME=/opt/module/jdk1.8.0_112; export PATH=$JAVA_HOME/bin:$PATH; jps -l'
echo '=== JPS SLAVE2 ==='
ssh -o BatchMode=yes slave2 'export JAVA_HOME=/opt/module/jdk1.8.0_112; export PATH=$JAVA_HOME/bin:$PATH; jps -l'

echo probe-$(date +%Y%m%d%H%M%S) | hdfs dfs -mkdir -p /tmp/project4-probe
echo probe-$(date +%Y%m%d%H%M%S) | hdfs dfs -put -f - /tmp/project4-probe/ping
echo '=== HDFS CAT ==='
hdfs dfs -cat /tmp/project4-probe/ping
echo '=== HDFS REPORT ==='
hdfs dfsadmin -report | head -40
echo '=== YARN NODES ==='
yarn node -list
if ! echo "exists 'job_metrics'" | hbase shell -n 2>/dev/null | grep -q 'Table job_metrics does exist'; then
  hbase shell -n /opt/project4/scripts/hbase-create.txt || true
fi
echo "exists 'job_metrics'" | hbase shell -n | tee /tmp/hbase-exists.txt
echo START_DONE
