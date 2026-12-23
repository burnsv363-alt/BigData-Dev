#!/bin/bash
# Upload the three chronological Calgary shards to /input/job1, /input/job2, /input/job3 and verify HDFS blocks.
set -eu
export JAVA_HOME=/opt/module/jdk1.8.0_112
export HADOOP_HOME=/opt/module/hadoop-3.3.6
export PATH="$JAVA_HOME/bin:$HADOOP_HOME/bin:$PATH"

DATA_DIR=/opt/project4/data
RES_DIR=/opt/project4/results
mkdir -p "$RES_DIR"

for j in job1 job2 job3; do
  hdfs dfs -mkdir -p "/input/$j"
done

hdfs dfs -put -f "$DATA_DIR/job1/calgary_part1.log" /input/job1/calgary_part1.log
hdfs dfs -put -f "$DATA_DIR/job2/calgary_part2.log" /input/job2/calgary_part2.log
hdfs dfs -put -f "$DATA_DIR/job3/calgary_part3.log" /input/job3/calgary_part3.log

{
  echo "=== HDFS INPUT DIRECTORIES ==="
  hdfs dfs -ls -h /input/job1 /input/job2 /input/job3
  for j in job1 job2 job3; do
    echo "=== HDFS FSCK /input/$j ==="
    hdfs fsck "/input/$j" -files -blocks -locations
  done
} | tee "$RES_DIR/hdfs-fsck.txt"

echo HDFS_INPUTS_READY
