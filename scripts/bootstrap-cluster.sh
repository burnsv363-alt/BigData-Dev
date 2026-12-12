#!/bin/bash
# Install missing pieces and start the existing Hadoop cluster.
# Does not format the NameNode. Does not remove ZooKeeper 3.6.4 or the EPA/NASA files.
set -u
SRC="$(cd "$(dirname "$0")/.." && pwd)/cluster"
HD=/opt/module/hadoop-3.3.6
ZK=/opt/module/apache-zookeeper-3.7.2-bin
HB=/opt/module/hbase-2.4.17
HIVE=/opt/module/apache-hive-3.1.3-bin
JAVA_HOME=/opt/module/jdk1.8.0_112
export JAVA_HOME
export PATH="$JAVA_HOME/bin:$PATH"

echo "BOOT hosts=$(hostname) java=$("$JAVA_HOME/bin/java" -version 2>&1 | head -1)"

if [ ! -d "$ZK" ]; then
  tar -xzf /opt/software/apache-zookeeper-3.7.2-bin.tar.gz -C /opt/module
fi
if [ ! -d "$HB" ]; then
  tar -xzf /opt/software/hbase-2.4.17-bin.tar.gz -C /opt/module
fi

install -m 644 "$SRC/core-site.xml" "$HD/etc/hadoop/core-site.xml"
install -m 644 "$SRC/hdfs-site.xml" "$HD/etc/hadoop/hdfs-site.xml"
install -m 644 "$SRC/yarn-site.xml" "$HD/etc/hadoop/yarn-site.xml"
install -m 644 "$SRC/mapred-site.xml" "$HD/etc/hadoop/mapred-site.xml"
if [ ! -f "$HD/etc/hadoop/capacity-scheduler.xml.bak-project4" ]; then
  cp -a "$HD/etc/hadoop/capacity-scheduler.xml" "$HD/etc/hadoop/capacity-scheduler.xml.bak-project4"
fi
install -m 644 "$SRC/capacity-scheduler.xml" "$HD/etc/hadoop/capacity-scheduler.xml"
printf 'slave1\nslave2\n' > "$HD/etc/hadoop/workers"

mark() {
  local file="$1"
  local block="$2"
  grep -q "PROJECT4-ENV" "$file" 2>/dev/null && return 0
  printf '\n# PROJECT4-ENV\n%s\n' "$block" >> "$file"
}
mark "$HD/etc/hadoop/hadoop-env.sh" "export HADOOP_HEAPSIZE_MAX=192m
export HDFS_NAMENODE_USER=root
export HDFS_DATANODE_USER=root
export HDFS_SECONDARYNAMENODE_USER=root
export YARN_RESOURCEMANAGER_USER=root
export YARN_NODEMANAGER_USER=root"

install -m 644 "$SRC/zoo.cfg" "$ZK/conf/zoo.cfg"
install -m 644 "$SRC/zookeeper-env.sh" "$ZK/conf/zookeeper-env.sh"
install -d /opt/module/zk372-data
if [ ! -f /opt/module/zk372-data/myid ]; then
  case "$(hostname)" in
    master) echo 1 > /opt/module/zk372-data/myid ;;
    slave1) echo 2 > /opt/module/zk372-data/myid ;;
    slave2) echo 3 > /opt/module/zk372-data/myid ;;
  esac
fi

install -m 644 "$SRC/hbase-site.xml" "$HB/conf/hbase-site.xml"
install -m 644 "$SRC/regionservers" "$HB/conf/regionservers"
mark "$HB/conf/hbase-env.sh" "export JAVA_HOME=/opt/module/jdk1.8.0_112
export HBASE_MANAGES_ZK=false
export HBASE_HEAPSIZE=160"

if [ -f "$HIVE/lib/guava-19.0.jar" ] && [ ! -f "$HIVE/lib/guava-19.0.jar.bak-project4" ]; then
  mv "$HIVE/lib/guava-19.0.jar" "$HIVE/lib/guava-19.0.jar.bak-project4"
fi
if [ ! -f "$HIVE/lib/guava-27.0-jre.jar" ]; then
  cp "$HD/share/hadoop/common/lib/guava-27.0-jre.jar" "$HIVE/lib/guava-27.0-jre.jar"
fi
if ! grep -q "hive.execution.engine" "$HIVE/conf/hive-site.xml"; then
  sed -i 's#</configuration>#  <property>\n    <name>hive.execution.engine</name>\n    <value>mr</value>\n  </property>\n</configuration>#' "$HIVE/conf/hive-site.xml"
fi

cat > /etc/profile.d/bigdata-project4.sh <<'EOF'
export JAVA_HOME=/opt/module/jdk1.8.0_112
export HADOOP_HOME=/opt/module/hadoop-3.3.6
export HIVE_HOME=/opt/module/apache-hive-3.1.3-bin
export ZOOKEEPER_HOME=/opt/module/apache-zookeeper-3.7.2-bin
export HBASE_HOME=/opt/module/hbase-2.4.17
export PATH=$JAVA_HOME/bin:$HADOOP_HOME/bin:$HADOOP_HOME/sbin:$HIVE_HOME/bin:$ZOOKEEPER_HOME/bin:$HBASE_HOME/bin:$PATH
EOF

if [ "$(hostname)" = "master" ]; then
  ROOT="$(cd "$(dirname "$0")/.." && pwd)"
  for host in slave1 slave2; do
    ssh -o BatchMode=yes "$host" 'mkdir -p /opt/software /opt/module /opt/project4'
    scp -o BatchMode=yes /opt/software/apache-zookeeper-3.7.2-bin.tar.gz /opt/software/hbase-2.4.17-bin.tar.gz "$host:/opt/software/"
    scp -o BatchMode=yes -r "$ROOT/cluster" "$ROOT/scripts" "$host:/opt/project4/"
    ssh -o BatchMode=yes "$host" 'bash /opt/project4/scripts/bootstrap-cluster.sh'
  done
fi

echo "BOOT_DONE $(hostname)"
