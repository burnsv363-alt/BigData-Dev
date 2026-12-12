# YARN 队列说明

核对时间：2026-12-10（北京时间）。比例按当时机器上读到的 CPU 和内存填写，不是规划页里尚未核对的数字。

## 实测机器

三台都是 CentOS Linux 7.9.2009。MobaXterm 会话是 root。

| 主机名 | 地址 | 进程角色 | 核数 | 内存 |
| --- | --- | --- | --- | --- |
| master | 192.168.73.129 | NameNode、ResourceManager、HMaster、ZooKeeper | 1 | 1819 MB |
| slave1 | 192.168.73.130 | DataNode、NodeManager、RegionServer、ZooKeeper | 1 | 1819 MB |
| slave2 | 192.168.73.131 | DataNode、NodeManager、RegionServer、ZooKeeper | 1 | 1819 MB |

规划里的 3 GB / 2.5 GB 没有改到虚拟机上。当前每台约 1.8 GB，所以 YARN 容器按这个内存来，没有按 3 GB 去配。每台还有 2 GB swap，开始时未使用。

磁盘：master 根分区可用约 31 GB，两台 slave 约 33 GB。

## 已在用的版本

- JDK：`/opt/module/jdk1.8.0_112`
- Hadoop：3.3.6，`/opt/module/hadoop-3.3.6`。NameNode 已有 2026-11-20 的格式化数据，没有重新 format。
- Hive：3.1.3，元数据库是本机 MySQL。执行引擎改为 MapReduce，否则 Hive 3 默认走 Tez，YARN 上看不到 MapReduce 阶段。
- ZooKeeper：按课题安装 3.7.2 到 `/opt/module/apache-zookeeper-3.7.2-bin`，数据目录 `/opt/module/zk372-data`。原来的 3.6.4 目录保留，没有删。
- HBase：2.4.17。表 `job_metrics`，列族 `info`、`time`、`resource`。

## 调度器

Capacity Scheduler。配置文件是 `cluster/capacity-scheduler.xml`，部署到三台的 `etc/hadoop/capacity-scheduler.xml`。原来的文件备份为 `capacity-scheduler.xml.bak-project4`。

| 队列 | 容量 | 上限 | 用途 |
| --- | --- | --- | --- |
| mr | 60% | 90% | 三个 MapReduce |
| hive | 40% | 70% | Hive 的 MapReduce |

两个 NodeManager 各 512 MB、2 个 YARN vcore。物理机只有 1 个 vCPU，vcore 设成 2 是为了让一个 ApplicationMaster 和一个 map 能同时被调度；真正的 CPU 仍然是 1 核。最小分配 128 MB，map/reduce 各 256 MB，ApplicationMaster 128 MB。集群容器内存合计 1024 MB。`maximum-am-resource-percent` 从默认 0.1 改成 0.5，否则 0.1 连一个 128 MB 的 ApplicationMaster 都放不下，并发实验无法开始。

60/40 的理由：三个 MapReduce 对一个 Hive，MapReduce 占多数；上限 90% 和 70% 允许空闲时互相借用，又留下一部分不让一个队列占满。内存只有约 1 GB 能给容器，所以没有把 Hive 再加大。

## 数据口径

输入是 `hdfs:///input/logs/calgary_access_log`。卡尔加里日志没有真实路径和 IP，作业 3 统计的是文件名，以及出版方留下的 `local` / `remote`。坏行丢掉，不计入状态码。
