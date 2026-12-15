# BigData-Dev

**基于 Hadoop MapReduce、Hive、HBase 与 YARN CapacityScheduler 的 Calgary-HTTP 访问日志分析平台**——课程设计完整实现。项目不只包含离线统计代码，还保留了从原始日志三分片、HDFS 上传、三作业计算、双引擎对账、HBase 指标入库，到四组调度对比实验、实测证据与可交互可视化控制台的完整链路。

> 当前仓库归档的是 **2026-12-13 在 3 节点集群上实跑并导出的实测结果**；仓库离线验收于 2026-12-15 通过（`PASS=78 / FAIL=0`，含本地原始三分片重扫）。集群现场复验步骤见 [验收命令](验收命令.md)，验收口径见 [验收文档](docs/验收文档.md)。

## 项目亮点

- **数据可追溯**：保留 52,276,884 字节 Calgary-HTTP 原始日志，本地解析校验后按时间跨度均分为三片，分别对应 `/input/job1/`、`/input/job2/`、`/input/job3/`；三片共 726,739 行，其中有效请求行 722,146 行、异常行 4,593 行。
- **三个 MapReduce 作业**：`StatusCountJob`（HTTP 状态码）、`TokenFreqJob`（路径 Token / 资源扩展名词频）、`PathClientJob`（热门裸路径与 `local/remote` 客户端分类）。
- **双引擎逐条对账**：作业 1 与 Hive 都读 `/input/job1/`，8 个状态码计数完全一致，合计 **240,575**；Hive 的 719 条“日 × 状态码”明细可按日折叠为 144 行，总量不变。
- **HBase 指标闭环**：`record-metrics.sh` 补齐 `submit_ms` 与 Hive 阶段 Map/Reduce 数后，直接调用 `MetricsRecorder` 通过 HBase Java API 写入 `job_metrics`；`MetricsQuery` 支持按作业类型前缀 + 时间范围扫描并导出 JSON/TSV。归档 17 条指标全部 `SUCCEEDED`，并通过恒等关系验收。
- **四组真实调度实验**：串行 MR 276 s、同队列并发 MR 174 s（墙钟缩短约 37%）、Hive 单跑 297 s、跨队列争用 440 s；`mr` 沿用 60%/90%、`hive` 沿用 40%/70% 配额，跨队列有 41 个采样点两队列同时活跃，同时活跃内存组合峰值 **1,024 MiB**。
- **离线优先的可视化控制台**：原生 HTML/CSS/JS + 本地 ECharts，无框架、无 CDN、无构建步骤。双击 `dashboard/index.html` 即可离线渲染四组甘特图、YARN 队列时间线、HBase 检索与 Calgary/Hive 对账；附带轻量 Python 代理，在集群开机时刷新 YARN 8088 / JobHistory 19888 实时状态。支持浅色截图/深色演示主题切换和 2× 高清 PNG 导出。

## 系统架构

```mermaid
flowchart LR
    A["Calgary-HTTP 原始日志<br/>本地解析校验"] --> B["时间顺序三分片<br/>data/job1 ~ job3"]
    B -->|上传，副本 2| C["HDFS /input/job1<br/>/input/job2 /input/job3"]
    C --> D1["StatusCountJob<br/>HTTP 状态码"]
    C --> D2["TokenFreqJob<br/>扩展名词频"]
    C --> D3["PathClientJob<br/>热门路径与客户端"]
    C --> E["Hive 外部表<br/>calgary_raw → mr 引擎"]
    D1 --> F["MR 输出 TSV"]
    E --> G["144 天日聚合 / 8 状态码对账"]
    F --> G
    D2 --> H["Top 扩展名（第二片）"]
    D3 --> I["Top 路径 / client 分类（第三片）"]
    F --> J["四组调度脚本<br/>YARN CapacityScheduler"]
    G --> J
    H --> J
    I --> J
    J --> K["MetricsRecorder<br/>HBase job_metrics"]
    K --> L["MetricsQuery<br/>前缀 + 时间范围扫描"]
    L --> M["metrics-export.json / .js"]
    M --> N["离线/实时可视化控制台"]
    J --> O["实测证据<br/>wall / 队列时间线 / fsck"]
    O --> M
```

YARN 配额保持 `mr` 队列 60% 容量 / 90% 上限、`hive` 队列 40% 容量 / 70% 上限，抢占关闭。节点 `master` 承担 NameNode、ResourceManager、JobHistoryServer、HMaster、ZooKeeper、Hive Metastore；`slave1`、`slave2` 各提供 512 MiB / 2 vCore NodeManager 容器资源，并承担 DataNode、HRegionServer、ZooKeeper。

## 数据集与任务划分

| HDFS 输入目录 | 对应分片 | 时间跨度（日志顺序） | 字节数 | 原始行 | 有效行 | 异常行 | 使用它的任务 |
|---|---|---|---:|---:|---:|---:|---|
| `/input/job1/` | `calgary_part1.log` | 1994-10-24 ～ 1995-03-16 | 17,376,325 | 241,902 | 240,575 | 1,327 | `StatusCountJob`、Hive 对账、作业 1 指标 |
| `/input/job2/` | `calgary_part2.log` | 1995-03-17 ～ 1995-07-02 | 17,335,195 | 241,516 | 240,204 | 1,312 | `TokenFreqJob`、作业 2 指标 |
| `/input/job3/` | `calgary_part3.log` | 1995-07-03 ～ 1995-10-11 | 17,565,364 | 243,321 | 241,367 | 1,954 | `PathClientJob`、作业 3 指标 |
| **合计** | 三目录 | 1994-10-24 ～ 1995-10-11 | **52,276,884** | **726,739** | **722,146** | **4,593** | 四组调度实验共用同一批输入 |

切分按**时间顺序与行边界**进行，均分为三段但不修改行内容；HDFS `fsck` 实测三目录均为 `HEALTHY`、1 块、平均副本 2.0、无缺失/损坏/不足副本。原始日志不提交 Git，仓库保留导出统计、原始输出 TSV、HBase 扫描与墙钟证据，并支持通过 `--data-dir` 对本地保留的三片重新逐行扫描核验。

### 作业 1 × Hive 对账结果

| 状态码 | MR `StatusCountJob` | Hive 汇总 | 差值 |
|---:|---:|---:|---:|
| 200 | 201,692 | 201,692 | 0 |
| 302 | 11,489 | 11,489 | 0 |
| 304 | 18,102 | 18,102 | 0 |
| 400 | 13 | 13 | 0 |
| 403 | 2,016 | 2,016 | 0 |
| 404 | 7,231 | 7,231 | 0 |
| 500 | 14 | 14 | 0 |
| 501 | 18 | 18 | 0 |
| **合计** | **240,575** | **240,575** | **0** |

> 只对 `/input/job1/` 做 MR/Hive 逐条对账，不能用三片合计 722,146 替换作业 1 的 240,575。`outputs/hive_daily_status.tsv` 保存 719 条“日期 × 状态码”明细；`analytics.hive_daily_status` 是聚合后的 144 天日序列。

作业 2 的输出（`analytics.top_extensions`）来自**第二分片**，高频扩展名为 `html` 113,760、`gif` 102,746、`jpg` 12,163、`xbm` 5,650、`ps` 1,449；作业 3 的高频裸路径（`analytics.top_paths`）与客户端分类来自**第三分片**，如 `index.html` 39,948、`3.gif` 6,259，`local` 87,769 / `remote` 153,598（合计 241,367 等于第三片有效行）。这些字段各归其分片，不是三分片合并结果。

## 四组调度实验实测结果

墙钟来自各组 `wall.txt`，作业区间与资源来自 HBase 归档指标和队列采样时间线（`dashboard/data/metrics-export.json`）。所有作业均为 `SUCCEEDED`。

| 实验组 | 提交内容 | 墙钟 | 应用数 | 归档累计 elapsed | 归档累计 vCore·s | 归档累计 MB·s | 观测队列内存峰值 |
|---|---|---:|---:|---:|---:|---:|---|
| `serial` | `mr` 队列依次提交三个 MR | 276 s | 3 | 120,505 ms | 492 | 104,489 | mr 896 MiB |
| `concurrent` | `mr` 队列并发提交三个 MR | 174 s | 3 | 138,278 ms | 462 | 93,308 | mr 896 MiB |
| `hive_solo` | `hive` 队列单独运行 HiveQL（4 阶段） | 297 s | 4 | 144,647 ms | 418 | 78,290 | hive 640 MiB |
| `cross_queue` | `mr` 并发与 `hive` 同时提交 | 440 s | 7 | 455,406 ms | 1,190 | 224,720 | mr 896 / hive 640 MiB |

**如何解读：**

1. **串行 → 并发加速**：同队列并发使整批墙钟从 276 s 降到 174 s，减少 102 s、约 37%，墙钟加速比约 1.586×。三个并发应用是“重叠运行”而非同一秒一起启动：`mr_status` 与 `mr_token` 运行重叠，`mr_path_client` 在 `mr_token` 完成后约 9 s 才启动；资源争用与 AM/容器分配等待使单作业 elapsed 之和反而高于串行（138,278 ms > 120,505 ms）。因此看整批吞吐与墙钟，不能把单作业耗时简单相加当作实验墙钟。
2. **Hive 单独运行**：4 个阶段全部由 YARN `hive` 队列执行，期间 `mr` 活跃内存为 0；HiveQL 编译与四阶段提交使墙钟 297 s，远大于四阶段应用自身 elapsed 之和。
3. **跨队列争用**：两个队列配额未改动，但共享 1,024 MiB 容器池形成弹性借用与竞争；作业实际运行区间存在交叠，132 个采样点中有 **41** 个 `mr`、`hive` 内存同时大于 0，同时活跃内存组合峰值为 **1,024 MiB**（MR 768 + Hive 256）。早期运行快照仅见部分应用/Hive 尚未分配，不能单独作“同时活跃”证据；结论以完整时间线、区间和 HBase 指标为准。在该环境中跨队列总墙钟 440 s 最长，Hive 四阶段 282 s 是主要拖尾，但“配额保持不变”不等于两种负载自动达到理想隔离。

完整分析见 [YARN队列说明](YARN队列说明.md) 与 [串行与并发对比](串行与并发对比.md)。

## HBase 指标模型与查询

- 表：`job_metrics`，列族 `info`、`time`、`resource`。
- 归档行数：**17**（三组 MR 作业 × 3 次出现 = 9 行；Hive 4 阶段 × 2 次出现 = 8 行）。RowKey 形如 `mr_status_20261213234042`、`hive_date_status_s1_20261213234218`，由 `record-metrics.sh` 从 JobHistory 获取真实 `submitTime`、`startTime`、`finishTime` 后调用 `MetricsRecorder` 写入。
- 指标包括：`job_id`、`type`、`experiment`、`queue`、`status`、`submit_ms`、`start_ms`、`finish_ms`、`elapsed_ms`、`vcore_seconds`、`memory_mb_seconds`、`map_tasks`、`reduce_tasks`、`containers` 等。归档验收校验 17 行的字段、唯一性及 `elapsed_ms = finish_ms - submit_ms`/时间先后/资源恒等关系。
- Java 查询/导出工具 `MetricsQuery` 支持 `--type` 类型前缀、`--from` / `--to`（`yyyyMMddHHmmss`）、`--experiment`、`--queue`、`--format table|json|tsv`；`--type hive_date_status` 是前缀查询，会命中 s1～s4 共 8 行。

```bash
# 在集群 /opt/project4 下；/tmp/project4-hbase.cp 由 record-metrics.sh 缓存或手动执行 hbase classpath 生成
java -cp "/opt/project4/project4.jar:$(cat /tmp/project4-hbase.cp)" \
  edu.henau.bigdata.project4.MetricsQuery \
  --type hive_date_status --from 20261213234000 --to 20261213235959 \
  --experiment cross_queue --format json
```

## 可视化控制台

### 1) 离线直接打开（推荐演示/截图）

在资源管理器中双击 `dashboard/index.html`，或：

```powershell
Start-Process (Resolve-Path 'dashboard/index.html')
```

无需启动服务或连接集群：页面使用本地 `dashboard/vendor/echarts.min.js` 与 `dashboard/data/metrics-export.js` 中内嵌的真实 JSON 快照（`window.PROJECT4_DATA`）。这是可交互的真实数据页面，不是写死的截图。包含四个标签页：

- **调度对比概览**：集群三节点逻辑拓扑、YARN 配额条、四组墙钟/资源 KPI、各应用甘特图、队列内存时间线等。
- **HBase 指标检索**：17 条实测指标表格，支持类型前缀、实验、队列、起始/结束提交时间闭区间、关键词筛选与 CLI 预览；新增结束时间筛选 `filter-to`。
- **Calgary 与 Hive 对账**：三分片质量概览、8 状态码 MR/Hive 对比、144 天日趋势、作业 2 的 Top 15 扩展名、作业 3 的客户端分类与热门路径。
- **实时 YARN 监控**：通过本地代理只读拉取 YARN 8088 与 JobHistory 19888；不可达时提示离线并保留快照，不覆盖展示数据。

顶部可切换浅色截图 / 深色演示 / 跟随系统主题（ECharts 会重绘），每张 ECharts 图可通过工具栏导出 `pixelRatio=2` 的高清 PNG，适合报告和 PPT。详见 [可视化控制台说明](可视化控制台说明.md)。

### 2) 本地服务（集群开机时刷新实时状态）

在仓库根目录执行（仅用 Python 标准库，默认绑定 `127.0.0.1:8765`）：

```bash
python dashboard/server.py --port 8765 --master 192.168.73.129
```

浏览器访问 `http://127.0.0.1:8765/`。接口：

- `GET /api/health` → `{"ok": true}`
- `GET /api/data` → 最新实测 `metrics-export.json`
- `GET /api/live/yarn` → 代理 `http://<master>:8088/ws/v1/cluster/...` 与 `http://<master>:19888/ws/v1/history/info`；超时/不可达时 HTTP 200 返回 `{"online":false,...}`。

## 快速开始与验收

### 仓库离线验收（任何装有 Python 3 的机器）

```bash
python scripts/verify_project.py
# 若本机保留原始三分片 data/job1/calgary_part1.log 等，可追加逐行重扫：
python scripts/verify_project.py --data-dir "D:\BigData Dev\data"
# Linux / 通用路径示例：python3 scripts/verify_project.py --data-dir /path/to/three-shards
```

- 默认（无原始分片）：实测 **`PASS=70 FAIL=0 SKIP=1`**，SKIP 仅表示未重扫本地原始日志。
- 在保留原始三分片的当前开发机追加 `--data-dir`：实测 **`PASS=78 FAIL=0 SKIP=0`**，覆盖重新扫描字节/总行/有效行/异常行、状态码与按日聚合、job2 Top 15 扩展名、job3 客户端分类与 Top 15 路径。
- Python 编译与 JS 语法检查：`python -m py_compile scripts/verify_project.py scripts/export-dashboard.py scripts/sync-dashboard-data.py dashboard/server.py`、`node --check dashboard/app.js` 均通过。

### 集群复现

集群项目路径 `/opt/project4`，提交 jar 为 `/opt/project4/project4.jar`。启动集群、HDFS 输入核对、四组脚本、HBase/Hive 查询与重新导出前端的完整命令在 [验收命令](验收命令.md)；逐项通过标准与本次实际验收记录在 [验收文档](docs/验收文档.md)。

> 本次为仓库离线维护复验（2026-12-15），**未启动集群**。归档的四组实验数字来自 2026-12-13 实测；重新运行后墙钟等会有正常浮动，应按验收命令重新导出并更新证据，而不是让旧文档与新数据并存。

## 仓库结构

```text
BigData-Dev/
├─ README.md                       # 本仓库介绍
├─ pom.xml                         # Maven 构建：Hadoop 3.3.6 / HBase 2.4.17 客户端等
├─ 项目整体说明.md / 项目四说明.md   # 项目定位、需求与结果总览
├─ 项目框架说明.md                  # 仓库、集群、调度与数据框架
├─ YARN队列说明.md / 串行与并发对比.md # 四组实验分析
├─ 可视化控制台说明.md               # 看板功能与本地代理用法
├─ 验收命令.md                      # 本地/集群验收命令手册
├─ docs/
│  ├─ 项目设计说明书.md              # 原理、架构、功能、数据流、结果（主文档）
│  ├─ 数据集说明.md                 # Calgary 数据规范、解析口径、对账
│  ├─ 验收文档.md                   # 验收矩阵、标准、步骤与记录
│  └─ 历史资料-项目四任务调研.md      # 保留的历史调研资料
├─ dashboard/
│  ├─ index.html / styles.css / app.js
│  ├─ server.py                    # 轻量静态 + YARN/JobHistory 只读代理
│  ├─ vendor/echarts.min.js        # 本地 ECharts，无 CDN
│  └─ data/metrics-export.json|.js # 实测导出快照（JSON 与 file:// 内嵌包装）
├─ src/main/java/edu/henau/bigdata/project4/
│  ├─ StatusCountJob.java / TokenFreqJob.java / PathClientJob.java
│  ├─ LogParser.java / ParsedLine.java / JobSupport.java
│  ├─ MetricsRecorder.java         # HBase 指标写入
│  ├─ MetricsQuery.java            # HBase 前缀+时间范围查询、JSON/TSV 导出
│  └─ LocalStatusCheck.java        # 本地解析/对账辅助
├─ cluster/                        # Hadoop/Hive/HBase/YARN/ZooKeeper 配置（含 mr/hive 配额）
├─ scripts/
│  ├─ split-logs.py / prepare-hdfs-inputs.sh
│  ├─ start-cluster.sh / bootstrap-cluster.sh / restart-hbase.sh
│  ├─ run-serial.sh / run-concurrent.sh / run-hive.sh / run-cross-queue.sh
│  ├─ sample-yarn.sh / record-metrics.sh / reset-metrics.sh
│  ├─ hive-date-status.sql / hbase-create.txt
│  ├─ export-dashboard.py / export-dashboard-data.sh / sync-dashboard-data.py
│  └─ verify_project.py            # 一键离线验收与可选原始分片重扫
├─ evidence/                       # HBase 扫描、查询样本、fsck、墙钟、运行快照
├─ outputs/                        # MR/Hive 导出 TSV（归档实测）
└─ 文档、输出与证据均随本次实测同步归档
```

> 大体积原始日志、完整 YARN/客户端日志与中间结果不入库，由 [`.gitignore`](.gitignore) 在根目录锚定排除；可复现所需的归档数据、证据和导出均在仓库内。

## 文档导航

| 想了解什么 | 建议阅读 |
|---|---|
| 项目整体说明、架构、功能、组件原理、数据集、任务划分、流程与结果 | [项目设计说明书](docs/项目设计说明书.md) |
| 项目定位、框架与模块边界 | [项目整体说明](项目整体说明.md)、[项目框架说明](项目框架说明.md) |
| Calgary 数据规范、解析口径、分片与对账 | [数据集说明](docs/数据集说明.md)、[公开数据集](公开数据集.md) |
| YARN 配额与跨队列资源争用 | [YARN队列说明](YARN队列说明.md) |
| 串行与并发的真实数据、加速与代价 | [串行与并发对比](串行与并发对比.md) |
| 看板操作、主题/PNG、实时 YARN | [可视化控制台说明](可视化控制台说明.md) |
| 如何本地/集群验收、通过标准与记录 | [验收文档](docs/验收文档.md)、[验收命令](验收命令.md) |
| 项目最早的任务理解与调研（历史存档） | [项目四说明](项目四说明.md)、[历史调研资料](docs/历史资料-项目四任务调研.md) |

## 实测口径与边界

- 所有实验数字来自 **2026-12-13 实测快照**（`generated_at=2026-12-13 23:56:22`，`source=cluster_live_export`）。2026-12-15 的离线验收验证的是仓库自洽、原始分片重算和本地代理，不冒充重新运行了集群。
- 并行/并发实验的结论受本实验 3 节点小集群、1 GiB 容器池、具体输入与调度配置约束；文档报告的是实测结果与机制分析，不外推为 Hadoop 的普遍性能定律。
- 原始日志中主机字段为 `local`/`remote`、路径为脱敏裸文件名；项目不伪造真实 IP 或完整 URL。
