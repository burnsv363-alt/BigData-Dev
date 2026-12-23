# YARN 队列说明

更新日期：2026-12-13（北京时间）。集群配置与实测资源按三台 CentOS 7 虚拟机实际读数与 2026-12-13 四组实验结果核对。

## 实测机器与进程分布

三台节点均为 CentOS Linux 7.9.2009，MobaXterm 会话用户为 root。

| 主机名 | 地址 | 常驻进程角色 | 核数 | 内存 |
| --- | --- | --- | --- | --- |
| master | 192.168.73.129 | NameNode、SecondaryNameNode、ResourceManager、JobHistoryServer、HMaster、ZooKeeper、HiveMetastore | 1 | 1819 MB |
| slave1 | 192.168.73.130 | DataNode、NodeManager、HRegionServer、ZooKeeper | 1 | 1819 MB |
| slave2 | 192.168.73.131 | DataNode、NodeManager、HRegionServer、ZooKeeper | 1 | 1819 MB |

磁盘：master 根分区容量 37 GB（已用 7.6 GB、可用 30 GB）。

## 已在用的软件版本

- JDK：`/opt/module/jdk1.8.0_112`（项目编译目标为 Java 8）
- Hadoop：3.3.6，`/opt/module/hadoop-3.3.6`（包含 HDFS、YARN、MapReduce 及 JobHistoryServer `master:19888`）
- Hive：3.1.3，`/opt/module/apache-hive-3.1.3-bin`，元数据库为本机 MySQL（Thrift `192.168.73.129:9083`），执行引擎固定为 `mr`，使 Hive 阶段可在 YARN 上观测
- ZooKeeper：3.7.2，`/opt/module/apache-zookeeper-3.7.2-bin`，数据目录 `/opt/module/zk372-data`（`myid` 为 master=1、slave1=2、slave2=3）
- HBase：2.4.17，`/opt/module/hbase-2.4.17`（`HBASE_MANAGES_ZK=false`）。表 `job_metrics`，列族 `info`、`time`、`resource`

## CapacityScheduler 队列规划

配置文件为 `cluster/capacity-scheduler.xml`，容器资源配置在 `cluster/yarn-site.xml` 与 `cluster/mapred-site.xml`。

| 队列 | 保底容量 capacity | 弹性上限 maximum-capacity | AM 资源上限 | 用途 |
| --- | --- | --- | --- | --- |
| root.mr | 60% | 90% | 80% | 三个 Java MapReduce 作业 |
| root.hive | 40% | 70% | 80% | HiveQL 拆出的 MapReduce 阶段 |

容器内存与任务预算：
- 两个 NodeManager（slave1、slave2）各提供 512 MB 内存与 2 个 YARN vcore，集群容器总池为 1024 MB、4 vCore。物理机为单核，vcore 设为 2 用于允许一个 ApplicationMaster 与一个业务容器并行调度。
- 最小分配单位 `yarn.scheduler.minimum-allocation-mb` 为 128 MB，最大 512 MB。
- Map 容器 256 MB（`-Xmx192m`）、Reduce 容器 256 MB（`-Xmx192m`）、ApplicationMaster 128 MB（`-Xmx96m`），并关闭容器虚拟/物理内存强杀检查以避免小内存虚拟机误杀。
- 切片上限 `mapreduce.input.fileinputformat.split.maxsize` 默认设为 4 MB（4194304 字节），使每组约 16.6 MB 分片稳定产生 4–5 个 Map 任务，以便充分观测波次调度与队列争用。
- 60% / 40% 与弹性上限 90% / 70% 的依据：3 个并发 MapReduce 作业对 1 个 Hive 作业，`mr` 占大头；空闲时允许队列借用另一方空闲资源（实测 `mr` 最高借用到 896 MB / 87.5%，`hive` 最高借用到 640 MB / 62.5%），跨队列同时活跃时则各自退回保底份额附近，防止低并发队列被饿死。

## 输入数据集与 HDFS 分片口径

原始数据集为 Lawrence Berkeley National Laboratory Internet Traffic Archive 发布的 Calgary-HTTP 访问日志（726,739 行、52,276,884 字节）。为满足项目四多目录输入与调度对账要求，使用 `scripts/split-logs.py` 按时间顺序切分为三组上传至 HDFS：

| 目录 | 文件名 | 时间范围 | 字节数 | 总行数 | 合格行数 | 丢弃坏行 | 对应作业 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `/input/job1` | `calgary_part1.log` | 1994-10-24 至 1995-03-16 | 17,376,325 | 241,902 | 240,575 | 1,327 | `StatusCountJob` 与 Hive 对账 |
| `/input/job2` | `calgary_part2.log` | 1995-03-17 至 1995-07-02 | 17,335,195 | 241,516 | 240,204 | 1,312 | `TokenFreqJob`（扩展名词频） |
| `/input/job3` | `calgary_part3.log` | 1995-07-03 至 1995-10-11 | 17,565,364 | 243,321 | 241,367 | 1,954 | `PathClientJob`（裸文件名与客户端） |

`hdfs fsck` 验证三个输入目录均处于 `HEALTHY` 状态，平均副本数 2.0，零缺失块。由于出版方脱敏了目录与真实 IP，`TokenFreqJob` 统计的是去掉查询串后的文件扩展名，`PathClientJob` 统计的是裸文件名与 `local` / `remote` 两类客户端标签。
