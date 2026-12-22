# 表格数据库

本目录保存从《莫斯科瓦》中文图包（WorkshopID 3597387521）中转录的 46 张表格，供后续规则实现与查表接线使用。**只收录 JSON / SQLite / 脚本等文本数据，不收录原始表卡图片、PDF 与放大校读图。**

## 目录

```text
tables/
  README.md
  build_tables_db.py      唯一构建/转录脚本（原始扫描件在本机 private/，不入库）
  index.json              46 张表的索引 + 来源与 sha256
  tables.sqlite           通用 SQLite 镜像（tables / rows 两张表）
  db/<table_id>.json      每张表一个文件
  db/anxxx.fire_combat.lua_table.json  射击表的 fire.lua 兼容展开
```

## 状态口径

除新增的突击近战矩阵外，其余 45 张表的 `status` 均为 `proofread`；突击近战矩阵单独标记为 `transcribed_needs_proofread`，不把待复核数据冒充已校读。数值按原卡逐项核对，空白单元格不填 0，未知不推断；修正以原表卡为准。源图只在本机 `private/tables/raw/`，不随库提交。

已入库的 46 张表：
- 莫斯科瓦辅助表卡 13 张（射击效果、射击防御、移动、方阵结成、堆叠、补给站、指挥半径、骑兵召回、炮兵牵引、接近/抵抗/近战修正、骑兵散兵骚扰）；
- 30 年规则中文战斗结算表 24 张（射击、士气修正、堆叠违反、火炮、弹药、变阵、榴弹炮偏移、骑兵冲锋/反应/整队、集结方阵、刺塞火炮、移动修正、指挥官伤亡、近战各表等）；
- 突击近战赔率 × 骰点矩阵 1 张（36×9；待独立复核）。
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
2. 规则 5.3.11 的 4 种行动签：图包不存在对应图案。

说明：弹药车为编制内通用算子，不算缺件——俄 1W 9 磅按 m024 复制同图补足 4 枚，法 IV 8 磅 AAW 已生成补图 `gen_fr_iv_8.png`（见标记库 MK-035/MK-057）。

说明：`private/tables/raw/` 中若干文件名沿用首轮临时命名（如 `MK-139_地形效果表.png`、`MK-147_近战火力表.png`），仅作本机证据文件，实际卡名以各表 `source.card` 与 `markers` 登记为准。