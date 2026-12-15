# 实测证据索引

本目录从集群实验/本地结果目录中精选**小体积、可核对**的原始证据纳入版本控制，目的是让仓库本身能证明看板数据不是手写演示值。完整运行日志、客户端/应用日志、YARN 大日志和原始 Calgary 文件不纳入 Git（体积大且可由命令重建）。

## 文件清单与来源

| 仓库内文件 | 内容 | 来源/对应关系 |
|---|---|---|
| `hbase-metrics.json` | HBase `job_metrics` 表全量扫描的 17 行 JSON（每行 RowKey、Application、实验、时间、资源、任务数） | `MetricsQuery --format json` 导出；验收脚本会与 `dashboard/data/metrics-export.json` 的 `jobs` 逐字段比较（排序后应完全相等） |
| `hbase-query-samples.txt` | `MetricsQuery` 的 table 输出样例：全表 `TOTAL_ROWS=17`、`--type mr_status` `3` 行、`--type hive_date_status` `8` 行 | 查询工具输入/过滤行为证据；`hive_date_status` 前缀包含 s1～s4 共 8 行 |
| `hdfs-fsck.txt` | 三个输入目录 `hdfs fsck -files -blocks -locations` 的实测输出 | `/input/job1`、`/input/job2`、`/input/job3` 均 HEALTHY、1 块、replication 2.0、缺失/损坏/副本不足 0；大小与分片一致 |
| `wall/serial.txt` | 场景 1 的开始/结束时间与 `wall_elapsed_s` 等原始墙钟记录 | 276 s |
| `wall/concurrent.txt` | 场景 2 墙钟原件 | 174 s |
| `wall/hive_solo.txt` | 场景 3 Hive 单跑墙钟原件 | 297 s |
| `wall/cross_queue.txt` | 场景 4 跨队列墙钟原件 | 440 s |
| `concurrent/yarn-running-snapshot.txt` | 并发 MR 启动约 8 s 后 YARN Application 快照 | 当时显示 0007 RUNNING、0008 ACCEPTED，0009 尚未提交；是早期过程旁证，三作业实际运行窗口与最终状态以快照 jobs/队列时间线为准 |
| `cross_queue/yarn-contention-snapshot.txt` | 跨队列启动约 12 s 后 YARN Application 与 mr/hive 队列快照 | 当时仅见 mr 的 0017 RUNNING、0018 ACCEPTED，hive 队列 Current Capacity 为 0；不能单独当作 Hive 同时分配资源的证据。真实重叠由作业运行区间与 41 个两队列同时活跃采样点证明 |

以上文件复制自集群项目工作副本的 `results/`（`hdfs-fsck.txt`、`hbase-query-samples.txt`、`hbase-metrics.json`、`[serial|concurrent|hive|cross_queue]/wall.txt`、运行中快照）。未修改其内容；如需逐行格式化查看请直接打开对应文件。

## 其他相关实测产物（在仓库中或可重建）

- `outputs/mr_status.tsv`、`outputs/mr_token.tsv`、`outputs/mr_path_client.tsv`：三个 MapReduce 作业的最终 HDFS `part-r-*` 导出（作业 1 的 70 B 文本应与 Hive 状态汇总一致）。
- `outputs/hive_status_sum.tsv`、`outputs/hive_daily_status.tsv`：Hive 按状态码汇总，以及按日×状态码的原始明细（719 条非空组合，覆盖 144 个自然日；看板按日折叠为 144 行）。
- `dashboard/data/metrics-export.json/.js`：由上述证据与全部墙钟/时间线/日志统计组装的展示快照；`source=cluster_live_export`，2026-12-13 实测。
- `results/`（工作副本本地，未入库）：四组详细 `.log`、`yarn list`、`metrics.tsv`、队列原始时间线 `queue-timeline.tsv`、各应用 `.yarn/.pid/.submit_ms` 等大产物。需要完整重放或写更细报告时在集群 `/opt/project4/results` 取用，不要从文档数字反造。

## 复核

在仓库根目录运行：

```bash
python scripts/verify_project.py
```

该脚本核对 HBase 原始 JSON 与看板快照逐字段一致、四组墙钟与原始 `wall/*.txt` 数字一致、HDFS fsck 三目录 HEALTHY、输出 TSV 与快照计数一致、17 条指标不变量、以及 Hive/MR 状态码对账。若你本地保留了原始 Calgary 三分片，可再加：

```bash
python scripts/verify_project.py --data-dir /path/to/data-with-three-parts
```

原始分片重扫会逐行按同样规则计算字节数/行数/有效/异常，必须与归档统计一致；未提供 `--data-dir` 时该项显示跳过（不把缺失的本地原始数据伪装成已验证）。
