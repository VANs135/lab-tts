# 表格数据库

本目录保存从《莫斯科瓦》中文图包（WorkshopID 3597387521）中转录的 46 张表格，供后续规则实现与查表接线使用。**只收录 JSON / SQLite / 脚本等文本数据，不收录原始表卡图片、PDF 与放大校读图。**

## 目录

```text
tables/
  README.md
  build_tables_db.py      生成入口与已核对基线（原始扫描件不入库）
  review_overrides.py     校读记录验证与应用
  review_overrides.json   按表保存来源摘要、后续人工校读记录
  index.json              46 张表的索引 + 来源与 sha256
  tables.sqlite           通用 SQLite 镜像（tables / rows 两张表）
  db/<table_id>.json      每张表一个文件
  db/anxxx.fire_combat.lua_table.json  射击表的 fire.lua 兼容展开
```

## 状态口径

46 张表的 `status` 均为 `proofread`。其中突击近战矩阵另做独立复核：以图包内 ~6~ 页原卡（`ObjectStates[42]`，Mêlée Results Chart）逐格复读 324 格与 36 个 Fire-Fight 格，零差异；再以规则书正文（第 46–48、87–88、91–92 页）定义与战例 14 处逐格比对、行内（随赔率）与列内（随骰值）单调性校验，取证写入 `review_overrides.json`；同一矩阵在 `db/` 有两份载体（`anxxx.assault_melee.lua` 供引擎内联、`anxxx.assault_melee_matrix.json` 供工具与文档），构建期 `verify_melee_matrix_against_lua` 逐格、逐 Fire-Fight 比对，不一致即中止。数值按原卡逐项核对，空白单元格不填 0，未知不推断；修正以原表卡为准。源图只在本机 `private/tables/raw/`，不随库提交。

## 后续校读与重新生成

当前 45 张已校读结果保留在生成脚本的基线中，不从旧转录分支覆盖。未来修正只写入 `review_overrides.json` 的 `tables`（按表 ID），不要只修改生成产物。每条记录包含 `status`（`proofread`、`partially_proofread` 或 `transcribed_needs_proofread`）、已确认的 `source_sha256`、原表页/卡与校读范围 `evidence`、`changes`。修正条目形如 `{"path": ["rows", 0, "modifier"], "before": "旧值", "after": "核对值"}`（结构示意，非真实表值），列表下标从 0 开始；仅可修改 rows、columns、notes、footnotes，校读无误时 changes 可为空。原值、ID 或来源不匹配时在写出前中止。

`sources` 按表而非文件名登记原始文件引用及摘要，缺证据为 null；没有独立核实的突击近战矩阵不可继承同名卡的摘要。无需原件即可保留已有摘要；若已登记原件在 tables/raw/ 存在，校验 SHA-256 后才生成。证据图只在本机，不提交私人路径。

运行 `python3 tables/build_tables_db.py` 生成 JSON、索引、SQLite 与射击展开。JSON/索引保留校读证据和来源摘要，SQLite 保持原有列结构、镜像表值及状态；索引整体标为 partially_proofread 直至所有表核完。提交持久记录及生成产物，并运行 Python 回归。合成修正测试不代表真实原卡已核对。

已入库的 46 张表：
- 莫斯科瓦辅助表卡 13 张（射击效果、射击防御、移动、方阵结成、堆叠、补给站、指挥半径、骑兵召回、炮兵牵引、接近/抵抗/近战修正、骑兵散兵骚扰）；
- 30 年规则中文战斗结算表 24 张（射击、士气修正、堆叠违反、火炮、弹药、变阵、榴弹炮偏移、骑兵冲锋/反应/整队、集结方阵、刺塞火炮、移动修正、指挥官伤亡、近战各表等）；
- 突击近战赔率 × 骰点矩阵 1 张（36×9；已按图包内 ~6~ 页原卡逐格复核）。
- 随机事件表 2 张、士气等级轨 2 张、英文原版卡独有细表 4 张。

`anxxx.fire_combat.lua_table.json` 可直接注入 `core/an_xxx/engine/fire.lua` 的 `resolve`。

## 校读结论与已知缺件

2026-12-22 校读已修正的转录错误：
- `anxxx.fire_defense_mods`：首行条件 `纵列(15.7)` → `纵射(15.7)`。
- `moscowa.random_events_french` / `moscowa.random_events_russian`：按原卡全文重录（含 `The Torpid Napoléon`、`Murat Impetuous`、`Uvarov's Feint` 等标题与长段落、51-63 范围、66 号双近卫释放文本）。
- `anxxx.roll_to_close_en`：法军距离 6 为 `+3`、距离 4 为 `-3`（原误 0）。
- `anxxx.assault_odds_morale_check`：赔率行改为 `2:1*`、`3:1**`、`4:1***`，与脚注“侧翼/后方/侧翼+后方”对应。
- `anxxx.roll_to_stand_vs_cavalry_charge_en`：条件补全 `stream hexside` 与 `When the Target has an Assault marker (16.2.6.1)`。
- `anxxx.cavalry_skirmish_reform`：中文表卡（MK-145）最后两行均印“距离冲锋骑兵 2 格”（`-4` / `-6`），照录并在 `note` 说明，不再标“待核原文”。
- `moscowa.square_formation` 俄国 3 格 `11-56 / 61-66 / -` 正确：57–60 不是合法双骰码，不是缺口；突击近战结果表的空白格是规则结果（步兵互射/骑兵反弹），不是缺值。
- 标记库 MK-139/142/147/148/149/150 的登记名已回写为实际图名（见 `titles/moscowa/units/markers/标记库.csv`），`source.marker` 与新登记一致。

**图包明确缺件（不伪造）**：
1. 突击近战主表（近战比例 × 双骰结果表）：图包只有突击近战结果/修正表，没有主表。

说明：规则 5.3.11 的 4 种行动签（领袖、重新集结、火炮、援军）目前在图包存档的「MU判定袋」（`d5e1d0`）内，不是缺件；弹药车为编制内通用标记（大编制，不绑定具体炮兵单位），不算缺件——俄 1W 9 磅按 m024 复制同图补足 4 枚，法 IV 8 磅 AAW 已生成补图 `gen_fr_iv_8.png`（见标记库 MK-035/MK-057）。

说明：`private/tables/raw/` 中若干文件名沿用首轮临时命名（如 `MK-139_地形效果表.png`、`MK-147_近战火力表.png`），仅作本机证据文件，实际卡名以各表 `source.card` 与 `markers` 登记为准。