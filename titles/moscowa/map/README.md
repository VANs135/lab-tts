# 地图数据

莫斯科瓦共享底图的**格库与格边库**。由本作地图识别流水线（专规 PDF ＋ 图例目检 ＋ 墨迹判据 ＋ 人工编辑器复核）导出。
按仓库约定，这里**只放结构与数值数据，不放图包原图、表卡与存档**（那些留在本地 `private/`）。

## 文件

| 文件 | 内容 |
|---|---|
| `hexes.csv` | 格：格号、列、行、格心、主地形、次级地形、聚落 |
| `edges.csv` | 格边：**一条共享边一行**（24127 条共享边 ＋ 754 条图边），方向性属性标明归属格号 |
| `ferries.csv` | 渡口连线：格对、类型、MP、经由格 |
| `未标格边登记.md` | Issue #166 A/B 的重建前后计数、格心修正量、**没有图源依据的格边**逐条登记，以及 Issue #166 F 的**水线层待人工标注清单**（按已有水线判据分组）（由 `tools/rebuild_moscowa_map.py` 生成） |

## 格号与格网

格号＝**三位列 + `.` + 三位行**，例 `042.022`；列向右增、行向下增。本作 8168 格。
六角格网为**尖顶朝上**（pointy-top），六个邻接方向 `E / SE / SW / W / NW / NE`，反向 `E↔W, SE↔NW, SW↔NE`。

## 格心与坐标

`cx,cy` 为**图面像素坐标**（底图 13000×8419 px，原点左上）。格心由下列仿射常量给出，便于换算到图板局部坐标：

| 常量 | 值 |
|---|---|
| 列间距 COL | 121.5 |
| 行间距 ROW | 105.22208655980927 |
| 外接圆 R | 70.14805770653952 |
| 边到心 HALF | 60.75 |
| 原点 OX | 138.1236（标定件原点，＝ `col=1` 的**偶数行**格心） |
| 原点 OY | 12813.3178 |

本表与 `tts/coords.lua` 的 `M.center` 同一式，只是把原点记在**列 0**（0 基）上：
`ox = OX − COL = 16.6236`，于是 `cx = ox + COL × col + (奇数行 ? 0.5 × COL : 0)`、`cy = OY − ROW × row`；
得到图面坐标后，再按图板摆放的缩放与平移映射为 TTS 世界坐标。

**行间错位**　本作图板是**奇数行右偏半格**（`stagger = {parity="odd", offset=0.5}`）：奇数行的格心横坐标还要再加 `0.5 × COL`＝60.75 px，即 `cx = ox + COL × (col + 0.5)`（奇数行）。这与图板标定件自述的 `protrudeLR="right"`（奇数行向东凸出）一致，也是本仓库的**地图／标定口径**；本仓库早先用的是反过来的"奇数行左偏"（`offset=-0.5`），已于 Issue #166 A/B 翻正。这一条只对**格心**成立，不影响格边属性——`hex_a|side_a` 的 `side_a` 是格自身的物理边方向，与 parity 无关；受 parity 影响的是**对面格**（`hex_b|side_b`）。

`hexes.csv` 的 `cx/cy` 列与 `edges.csv` 的 `hex_b/side_b` 都**已按本格网重算**（Issue #166 A/B，脚本 `tools/rebuild_moscowa_map.py`）：翻正把**偶数行 4148 个格心各减了 121.5 px**（＝一列宽；奇数行 4020 个与第 0 行不动，行距 `cy` 一律不变），`hex_b/side_b` 与 `M.normalize` 的输出逐字相同，即 `M.normalize` 现在是**恒等变换**；边表也从旧口径的 25001 行（24007 ＋ 994）落到图板格网真实的 24881 行（24127 ＋ 754）。消费方可直接读这两列，也可用 `tts/coords.lua` 的 `center` / `hexCenter` 现算复核。重建前后计数、格心改动量，以及**没有图源依据的格边**逐条登记，见 `未标格边登记.md`。
拼缝两侧按统一格网取邻接（参见 `docs/architecture.md`）。

## 取值表

| 列 | 取值 |
|---|---|
| `terrain` / `terrain_zh` / `sub` | 主地形代码与中文、同格次级地形 |
| `settlement` / `settlement_name` | 聚落级别与名称（空＝无聚落） |
| `road` | 0 无 / 1 公路 / 2 小径（LAB 口径的道路只有公路与小径两类） |
| `path` | 1 具名小径；与 `road` 独立，同一格边允许并存 |
| `rail` | 1 铁路 |
| `bridge` | 1 桥。本作**只有一种桥**；跨溪者同时 `stream=1`（专规 4.6/4.8） |
| `ferry` | 渡口连线标记。当前表内本列全 0：5 条渡口连线登记在 `ferries.csv`（格对、类型、MP、经由格），未投影回本列 |
| `river` | 1 格边河流（专规 4.3–4.8.3）。水库／阻塞水线不通行，见 `water_class`／`water_kind` |
| `stream` | 1 溪／干河床（专规 4.6：对移动无影响） |
| `slope` | 1 斜坡 / 2 陡坡（专规 4.9–4.9.2，沿格边） |
| `slope_up_hex` | **该格边高的一侧格号**＝上下坡方向（空＝未标）；方向与坡种独立 |
| `front_hex` | **工事正面的归属格号**（专规 4.1.1、4.2–4.2.11）：从这一格边进攻该格时为正面对敌 |
| `border` | 1 图边（`hex_b` 为空，仅 `hex_a` 侧存在） |
| `water_class` | **水库／阻塞水线层（契约列）**：空＝未标 / `river` 格边河 / `lake` 水库／湖岸水线 |
| `water_kind` | **水库／阻塞水线层（判据列）**：0 未标 / 1 `hexside_river` 格边河流 / 2 `lake_shore` 湖岸·水库水线 / 3 `dry_streambed` 干河床 / 4 `ford` 渡口 / 5 `blocked_waterline` **阻塞水线**（独立于湖线） |

一行是一个**共享格边**，`hex_a|side_a` 与 `hex_b|side_b` 指向同一条边；方向性属性（`slope_up_hex`、`front_hex`）已解析成归属格号，消费方不必再判 A/B 端。

## 水库／阻塞水线层（Issue #166 F）

`river` 是旧口径的 0/1 投影，装不下"湖线／水库／阻塞水线"。补上的两个可标注列**沿用地图编辑器的列名与取值**（`05_地图编辑器` 的补丁与 `apply_patch.py`，见 `说明.md` §3）；词表**只增不改**（2026-12-25 追加了一个码，既有 0..4 的含义一字未动）：

| 列 | 编辑器对应 | 取值与含义 |
|---|---|---|
| `water_class` | 契约列 `w`，导出名 `WATER_CLASS` | 空＝未标 / `river` 格边河 / `lake` 水库／湖岸水线（编辑器里 `block`、`sea`、`canal` 都归到 `w=2`，导出时一律写 `lake`） |
| `water_kind` | 判据列 `wk`，导出名 `WKIND_NAME` | 0＝未标 / 1 `hexside_river` / 2 `lake_shore` / 3 `dry_streambed` / 4 `ford` / 5 `blocked_waterline` |

**阻塞水线有独立的码**：编辑器「水」页的「阻塞水线」画笔写 `water_kind=5`（`blocked_waterline`），**独立于湖线**——它只写判据列，`water_class` 一般留空。之所以不挤进 `water_kind=2`：`w=2` 的导出名是 `lake`，把阻塞水线也写成 `lake` 会让"岸线"与"阻塞水线"在同一条格边上互相矛盾（`map.crossing` 报 `edge_water_conflict`）。水库／湖岸水线仍走 `water_kind=2`（`lake_shore`）＋ `water_class=lake`。`hexes.csv` 的地形码 `Reservoir/Mill`（水库／水坝／磨坊，专规 **4.7** 不可进入——2026-12-25 核规则书原文：禁入依据是 4.7「任何单位不能进入水库格」，4.18 只管跳弹终止；收口评论引的 4.41 不存在，本作专规地形章到 4.18 为止）是**格**地形（`terrain` 列），与本层是两件事；编辑器已把这个已有码做成"水库格"画笔，落地走 `terrain` 列。

两列的"尚未标记"就是编辑器自己的零值（`water_class` 空、`water_kind` `0`）：**0 不是"确认没有"**。本轮只加了可标注的空位：全表 24881 行里只有编辑器已判的 **17 条阻塞水线**（`water_kind=5`，`water_class` 一律留空）有值，其余 24864 行一格未标；没有按邻居推断、没有按对称猜、没有批量置零、没有批量标"已核"。待标注清单按已有水线判据（`river`／`stream`）分组列在 `未标格边登记.md` 第六节，供照单勾选。

`map.crossing` 的这一层有**两条互相独立的来源**，两者都在时**必须一致**，否则报 `edge_water_conflict`，不挑一个当真：

1. `edges.csv` 的 `water_class`／`water_kind`（真正的人工标注层）。已标 ⇒ 结果带 `blocked_waterline`（`water_kind=2`、`water_kind=5`／`water_class=lake` 为 `true`，格边河／干河床／渡口为 `false`）与 `water_kind_name`；**未标 ⇒ `known=false, reason="edge_water_unmarked"`，并且不给 `blocked_waterline`**（未知不等于 0）。词表外的取值报 `edge_water_class_invalid`／`edge_water_kind_invalid`，同样按未标处理。
2. 独立复核记录的 `blocked_waterline` 布尔值（旧口径，仍然有效）。

`map.rawCrossing` 对未标的水线层只给 `water_layer_missing`，不给 `blocked_waterline`。

**打包表的已知缺口**：实机走的 `M.fromPacked` 读的是 `tools/build.py` 生成的定长记录（20 字符，末尾 3 位是保留位），该记录本轮**没有**带 `water_class`／`water_kind`，所以打包路径上这一层一律报"未标"。要让它生效需在 `tools/build.py` 的记录里补这两位（该文件不在 Issue #166 的改动边界内）。CSV 路径（`M.new`／`M.fromBundle`）与 `tests/titles/moscowa/map_index.lua` 的断言都已接上。

落地维护者的编辑器导出用 `tools/rebuild_moscowa_map.py --patch <moscowa_patch_*.json>`：补丁是**字段级差异、没有删行语义**（编辑器自己的说明是"右键/Shift 删除＝还原库初值"，`apply_patch.py` 也只改列），所以脚本只改已有行的字段，从不增删、重编号行；键先按 `(hex_a, side_a)` 再按 `(hex_b, side_b)` 解析，与 `apply_patch.py` 一致。补丁的 `hexes` 半边也落地（只落 `terrain` 列）：**水库格**（`terrain="Reservoir/Mill"`）就是这样进 `hexes.csv` 的；编辑器随行携带的派生字段（`terrains_present`／`movement_terrain` 等）本表没有列，脚本核对它们与 `terrain` 自洽后只登记、不写表。

## 地形代码

（地形代码表见库内 `terrain_enum`，本导出未携带）

## 覆盖与核验状态

| 层 | 状态 |
|---|---|
| 格（地形、聚落、图内外） | 全图已识别，逐区域图例目检 |
| 格边河流 / 溪 / 桥 / 渡口 | 已识别落库 |
| 道路（公路、小径） | **人工标记中**：墨迹判据对主干路欠识别，故道路层由编辑器人工标注，未标完 |
| 坡（斜坡、陡坡）与上下坡方向 | **人工标记中**，方向逐条标注 |
| 工事正面（箭堡、大多面堡） | 部分已标，其余待核 |
| 水库／阻塞水线（`water_class`／`water_kind`） | **人工标记中**：可标注列已建（Issue #166 F），编辑器已判 17 条阻塞水线（`water_kind=5`）、其余 24864 行未标，`crossing()` 对未标边显式报缺 |

**未知不等于零。** "人工标记中／待核"的层，`0` 只表示"尚未标记"，不表示"确认为无"。
消费方遇到 0 应先问（对应验收 **T21**：缺表、格边未知不得当平地或零伤亡），
跨陡坡的多方向进攻还需按各进攻者穿越的格边分别取修正（对应验收 **T15**）。

## 测试样区（Issue #4）

`fixtures/sample_area.lua` 是**自造最小数据**（格号 901–903 段，与实际作品不重叠），集中覆盖主地形、上下坡方向、桥渡、工事正面，并**故意漏登一条格边**用于 T21。
`area.lua` 是其接口，规则如下：

| 接口 | 输入 → 输出 |
|---|---|
| `M.edge(格, 边)` | 原始格边记录（含 `slope_up_hex`、`front_hex` 等方向性属性）；未标返回 `nil` |
| `M.crossing(起格, 止格)` | `{known, slope, steep, gentle, flat, uphill, downhill, front, bridge, ferry, river, stream}`；**未标格边 `known=false` 且不给 `slope`**。水线层（Issue #166 F）另加：已标给 `blocked_waterline`／`water_class`／`water_kind`／`water_kind_name`，未标只给 `water_layer_missing`（缺，不是 0） |
| `M.attack(守方格, {攻方…})` | 逐名攻方的 `per_attacker`、`steep_count`、`any_steep`、`all_steep`，以及 `unknown` 列表 |
| `M.effective(格, 边, 剧本, 日期)` | 基础库叠加剧本覆盖后的生效值（剧本差异不改共用底图） |

**未知不等于平地**：缺记录的格边返回 `known=false`，`M.attack` 会把它列进 `unknown` 并**拒绝**给出 `all_steep` 结论（T21）。
**全体/部分跨陡坡**：`all_steep` 仅在全部攻方都跨 `slope=2` 时成立（T15）。

剧本示例见 `titles/moscowa/scenarios/sample_scenario.lua`（自指定日期起停用样区木桥，专规 8.1.2/4.8.1 同类做法）。
用例见 `tests/titles/moscowa/map.lua`，随 `tests/run.lua` 执行。


## 生产包入口

`LAB.newTitleMap(review)` 从包内 CSV 建立索引（共享边 ID 为字典序排列的两个格号、以 `|` 相连），并按 `titleBindings.grid` 的 `stagger` 走 `M.normalize` 重建对面格。`map.edge` 供查看原始标注，`map.crossing` 只在独立复核记录明确提供 `evidence` 时返回已知跨边；未核则返回 `known=false`。**水库／阻塞水线层**（Issue #166 F）另有一条来源：`edges.csv` 的 `water_class`／`water_kind` 已标时结果带上 `blocked_waterline`，未标时显式报 `edge_water_unmarked`；该层未标而复核记录也没给 `blocked_waterline` 时，一样返回 `known=false`。不可批量把所有边标为已核，也不可把未标的水线当成"没有"。剧本装配可通过 `LAB.newScenarioAssembly({map=map,...})` 注入索引。

`LAB.titleMoveContext(step, unit, opts)` 读取已校读移动、堆叠表；`opts` 需包含上述地图、当前格内已有单位、当前影响区与敌战斗单位格等真实上下文。已接入的移动面：步兵／骑兵／炮兵的单格普通移动，明确方向坡，通用阵型地形（森林、沼泽按专规 4.11／4.15，特殊建筑即教堂与水车按专规 4.10，通用口径 12.7），水库格禁入（专规 4.7：`Reservoir/Mill` 5 格任何单位不能进入，明文禁止按无效处理而非待核；两格横队另一格压水库格同样禁止），方阵叠加炮兵（12.9.3 注／12.9.4.2）与方阵每格 +1 MP（12.9.2）。移动表写 `NP` 的地形按规则明确禁止进入处理（如骑兵与炮兵不得进入特殊建筑），与“这一格没填”区分开。**仍未接入**：跨越水线（含桥梁／渡口的通行判定）、土垒与大多面堡（正面判定依赖尚未核完的 `front_hex`，见 #166）、多格阵型推进、骑兵与步炮的混堆上限（堆叠表无此列，显式 `title_cavalry_mixed_stack_required`）。数值查询可通过 `LAB.title_movement.movementValue` 保留 1/2、3/4 的准确分数。适配器的 `moveContext` 回调可调用该接口；不能把合成数据用于正式游戏。
