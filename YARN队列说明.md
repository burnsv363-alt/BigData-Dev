# YARN 队列配额、实测峰值与时间线说明

> 数据基线：`dashboard/data/metrics-export.json`（`source = cluster_live_export`，2026-12-13 实测快照）。本文所有数字来自该快照及 `evidence/`，不是根据配额“反推伪造”的采样值。队列配额文件为 `cluster/capacity-scheduler.xml`，资源配置见 `cluster/yarn-site.xml`、`cluster/mapred-site.xml`。

## 1. 配额配置（保持不变）

| 配置项 | `mr` 队列 | `hive` 队列 | 含义 |
|---|---:|---:|---|
| `capacity`（保证份额） | 60% | 40% | 两队列保证份额之和 100%；资源紧张时按此基本份额保障 |
| `maximum-capacity`（借用上限） | 90% | 70% | 其他队列空闲时可借用，但不得超过本队列上限 |
| `maximum-am-resource-percent` | 0.8 | 0.8 | 队列用于 ApplicationMaster 的资源比例上限 |
| 状态 | RUNNING | RUNNING | 可提交 |

根队列只有 `mr`、`hive` 两个子队列。Capacity Scheduler 的 `capacity` 与 `maximum-capacity` 都是相对集群总资源的比例，不是固定内存分区：`maximum-capacity` 之和可以大于 100%，因为上限用于限制弹性借用，而不是要求所有队列同时达到上限。实测中两个上限同时存在，不等于两队列可以同时各自占满 90% 和 70%；实际总量始终受集群资源 1024 MB 约束。

## 2. 集群可调度资源换算

### 2.1 总资源与容器规格

- NodeManager 台数：2（每台 `yarn.nodemanager.resource.memory-mb = 512` MB、`cpu-vcores = 2`）。
- 可调度总内存：`2 × 512 = 1024 MB`；总 vCore 记账：`2 × 2 = 4`。
- 调度最小分配 `128 MB`；最大容器 `512 MB`。
- Map 容器 `256 MB`、Reduce 容器 `256 MB`；AM 容器 `128 MB`。
- Map/Reduce 各申请 1 vCore；AM 默认 1 vCore。
- 资源计算器：`org.apache.hadoop.yarn.util.resource.DefaultResourceCalculator`，即主要按内存决定是否可分配，vCore 主要做记账。

### 2.2 队列内存上限的粒度换算

| 队列 | 总资源的保证/上限 | 保证内存 | 硬上限内存 | 按 128 MB 粒度的实际上限（不超过硬上限） | 实测该队列自身峰值 |
|---|---:|---:|---:|---:|---:|
| `mr` | 60% / 90% | 614.4 MB | 921.6 MB | 896 MB（7 × 128） | **896 MB / 4 vCore** |
| `hive` | 40% / 70% | 409.6 MB | 716.8 MB | 640 MB（5 × 128） | **640 MB / 3 vCore** |

**为什么 `mr` 峰值是 896 MB 而不是 921.6 MB**：容器按 128 MB 粒度分配，超过 896 MB 的下一个可行组合至少是 1024 MB，已经大于 921.6 MB 上限。因此 `mr` 能分配的最大内存组合是 `896 MB`。典型单作业：`AM 128 + 3×256 工作容器 = 896 MB`，可容纳 3 个并行任务；再加第 4 个 256 MB 容器会变成 1152 MB，不可行。多个应用共享时，3 个 AM 占 384 MB，再运行 2 个 256 MB 工作容器，合计仍为 `384 + 512 = 896 MB`。

**为什么 `hive` 峰值是 640 MB 而不是 716.8 MB**：`AM 128 + 2×256 工作容器 = 640 MB` 不超过 716.8 MB；若再加一个 256 MB 工作容器则为 896 MB，超过 70% 上限（716.8 MB）。因此在保留 AM 的前提下，`hive` 队列的实际上限为 640 MB。该推导与实测 `hive_solo`、`cross_queue` 的峰值 640 MB 完全吻合。

### 2.3 一个必须说清楚的观测：同时活跃 vCore 峰值 5

四组采样中，`cross_queue` 某一时刻两队列累计 vCore 为 `mr 2 + hive 3 = 5`（或等价总分配 5），超过 NodeManager 配置的 `2 × 2 = 4`。原因不是读错数据，而是 `DefaultResourceCalculator` 在内存可满足时不按 vCore 上限拒绝容器，CPU 在本实验是逻辑记账，不是 cgroup 硬隔离。它意味着“分配了 5 个 vCore 的记录”并不等于“物理上有 5 个独占 CPU 核”，物理机 CPU 仍共享，争用时可能互相拖慢。因此：

- 内存配额结论（896 MB ≤ 90%、640 MB ≤ 70%、同时总量不超过 1024 MB）仍成立；
- 不应把 vCore 峰值 5 写成“系统配置了 5 核”或“CPU 被硬性保障”；
- 若要严格限制 CPU，需要改用 `DominantResourceCalculator` 或容器 CPU 隔离策略，这会改变实验条件，不属于当前快照。

## 3. 四组队列峰值与采样概览

| 实验 | 采样点数 | `mr` 峰值内存 / vCore | `hive` 峰值内存 / vCore | 观察 |
|---|---:|---:|---:|---|
| `serial` | 93 | 896 MB / 4 | 0 | 三个 MR 串行；每个时刻单队列，资源有任务启动/退出间隙 |
| `concurrent` | 55 | 896 MB / 4 | 0 | 三个 MR 同队列并发；队列上限仍为 896 MB，AM 与工作容器竞争该预算 |
| `hive_solo` | 96 | 0 | 640 MB / 3 | Hive 单跑 4 个 MR 阶段；首阶段用满可达上限，后续阶段小作业快速完成 |
| `cross_queue` | 132 | 896 MB / 4 | 640 MB / 3 | 两队列同时活跃 41 个采样点；各自峰值并非同一瞬间；同时内存峰值 1024 MB |

### 跨队列同时活跃的实测组合

从 `cross_queue.timeline` 取两队列同时 `mem > 0` 的 41 个样本，按 `(mr_mem_mb, hive_mem_mb)` 汇总：

| `(mr MB, hive MB)` | 样本数 | 合计内存 | 解释 |
|---|---:|---:|---|
| (512, 384) | 13 | 896 MB | 跨队列混跑早期，MR AM/工作容器与 Hive AM/工作容器共享 1024 MB |
| (640, 384) | 13 | 1024 MB | 两队列合计用满可调度内存；各队列均未超自身上限 |
| (768, 128) | 9 | 896 MB | MR 占用较高，Hive 处于 AM/容器交替或较轻阶段 |
| (384, 640) | 3 | 1024 MB | Hive 首阶段较重、MR 暂时较少容器；合计仍为满额 1024 MB |
| (128, 640) | 2 | 768 MB | Hive 640 + MR 剩余 AM 128 |
| (384, 384) | 1 | 768 MB | 两队列各 384 MB 的中间状态 |

合计同时内存分布：896 MB 出现 22 次、1024 MB 出现 16 次、768 MB 出现 3 次（22+16+3=41）。同时活跃窗口从首个两队列同时非零样本到最后一个非零样本的跨度约 **124.6 s**（按采样时间戳首尾差计算；3 秒采样间隔的离散采样，不等同于作业生命周期的精确交集长度）。

> **口径纠正**：旧文档中“hive 稳定分到 384 MB 与 mr 512 MB 并行推进、峰值合计 1024 MB”的说法把不同采样点混在了一起。实测 `(512,384)` 与 `(640,384)` 并不等于 1024；真正达到 1024 MB 的是 `(640,384)` 与 `(384,640)`（以及可能的采样外瞬时状态，但只应按采样证据写）。本文以快照逐点统计为准：同时活跃时内存大多为 896 或 1024 MB，峰值 1024 MB；两队列各自峰值 896/640 出现在不同时刻。

## 4. 如何读 `cross_queue` 的争用时间线

1. **开始阶段**：脚本先启动 Hive CLI（wall `JOB_START/WALL_START` 记录客户端 23:39:53 启动），随后后台启动三个 MR 客户端（wall 中客户端提交时刻 23:40:04 / 23:40:24 / 23:40:47）。客户端启动和 Hive 编译需要时间，YARN 实际记录（JobHistory `submit_ms`）的提交时刻为 Hive s1 23:42:18、MR status 23:40:42、token 23:41:09、path 23:41:47；实际开始运行时刻为 MR status 23:41:00、token 23:41:55、path 23:42:12、Hive s1 23:42:43。因此不能把“脚本先启动 Hive”误读为“Hive 已先独占资源数分钟”，也不能把 wall 中客户端毫秒直接当 YARN 提交时间。
2. **重叠阶段**：Hive s1 实际运行 23:42:43–23:44:34，与 `mr_token`（23:41:55–23:43:20）和 `mr_path_client`（23:42:12–23:44:21）直接重叠；MR 的 AM/工作容器在 896 MB 上限内分配，Hive 首阶段容器在 640 MB 上限内分配，两队列总内存达到 896～1024 MB 并随时间交替，3 秒采样中有 41 个样本两队列同时 `mem>0`，这是“同时运行、资源争用”的直接证据。运行中快照 `evidence/cross_queue/yarn-contention-snapshot.txt` 抓取得较早：当时仅显示 mr 的 0017 RUNNING、0018 ACCEPTED，hive 队列 `Current Capacity` 为 0，它只能证明 MR 已开始提交/运行，不能单独证明 Hive 同时分配了容器；请以作业实际运行区间与队列时间线为准。
3. **Hive 后续阶段**：Hive 首阶段（`hive_date_status_s1`）耗时 110.590 s，与 MR 主要执行期重叠；后续 `s2–s4` 都是 1 Map/1 Reduce 小阶段，在 MR 结束释放资源后恢复到约 27～30 s（27.499 / 30.353 / 28.140 s），接近单跑对应阶段的 27.509 / 27.248 / 26.777 s。
4. **为何各自峰值不同时**：节点只有 1024 MB；若 `mr` 达 896 MB，则 `hive` 最多 128 MB（刚够一个 AM），不可能同时再达 640 MB；反之亦然。因此“各自峰值 896/640”与“同时峰值 1024”并不矛盾，前者是各队列不同时间的最大值，后者是两队列同一采样点的和最大值。
5. **公平与效率的取舍**：在 `mr` 上限 90% 内，MR 并发不会被 Hive 无限挤占；`hive` 可通过借用达到 70% 上限而不被完全饿死。结果是所有 7 个应用最终成功，总墙钟 440 s，小于单独串行跑两个批次的 471 s；但单个作业完成时间显著拉长（见 [串行与并发对比](串行与并发对比.md)），所以实验结论应同时陈述“批完成时间/利用率”和“单作业响应时间”两个维度。

## 5. 采样方法、局限与复查方法

- `scripts/sample-yarn.sh` 每 3 s 调 RM `ws/v1/cluster/scheduler`，解析 `usedCapacity`、`absoluteUsedCapacity`、`usedResources.memory/vCores`、活跃/等待应用数。`usedCapacity` 是相对队列保证容量的比例（当实际用量超过保证份额时可大于 100%），`absoluteUsedCapacity` 才是相对集群总资源的比例；比较 90%/70% 上限时应使用绝对资源量或 `absoluteUsedCapacity`，不要把相对 `usedCapacity` 直接与 90 比较。
- `memory_mb_seconds` 是应用累计分配资源·时间（RM 指标），不是采样峰值；`wall_elapsed_s` 是驱动脚本含提交/等待的墙钟。二者口径不同，需结合使用。
- 采样是离散的，3 s 间隔可能错过极短的峰值/交替；`concurrent` 的 8 s 与 `cross_queue` 的 12 s 运行中快照抓取较早，只是启动过程的旁证（数量/状态见上文），不是连续监控，也不应当作两队列同时满载的截图。真实重叠与资源上限由队列时间线连续采样和 YARN 作业运行区间相互校验。
- 复查命令：
  ```bash
  python scripts/verify_project.py
  # 在集群或原始数据目录，用 HBase 查询校验 17 行与类型前缀
  hbase --config /opt/module/hbase-2.4.17/conf classpath
  java -cp target/project4.jar:$(cat /tmp/project4-hbase.cp) edu.henau.bigdata.project4.MetricsQuery --format table
  # 集群当前状态（开机时）
  curl --noproxy '*' -s http://master:8088/ws/v1/cluster/scheduler
  ```
  验收脚本会对四组墙钟、Application 数、峰值和同时活跃组合重新计算，结果必须与本文一致。
