# 表格数据库

本目录保存从《莫斯科瓦》中文图包（WorkshopID 3597387521）中转录的 45 张表格，供后续规则实现与查表接线使用。**只收录 JSON / SQLite / 脚本等文本数据，不收录原始表卡图片、PDF 与放大校读图。**

## 目录

```text
tables/
  README.md
  build_tables_db.py      原始转录与生成入口（原始扫描件在本机，不入库）
  review_overrides.py     校读记录校验与修正应用
  review_overrides.json   人工校读及来源 SHA-256 的唯一持久记录
  index.json              45 张表的索引 + 来源与 sha256
  tables.sqlite           通用 SQLite 镜像（tables / rows 两张表）
  db/<table_id>.json      每张表一个文件
  db/anxxx.fire_combat.lua_table.json  射击表的 fire.lua 兼容展开
```

## 状态口径

每张表初始为 `transcribed_needs_proofread`，部分核对为 `partially_proofread`，逐项核完才标记 `proofread`。**未人工校对前不得当作权威规则数据**。空白单元格不填 0，未知不推断；修正或校读以原表卡为准。当前尚未新增任何已校读标记。

## 校读工作流（#31）

- 原始转录仍在 `build_tables_db.py`；人工修正、校读状态及证据记录只写入 `review_overrides.json` 的 `tables`，按表 ID 分开提交。不要只改生成后的 JSON、index 或 SQLite。
- `source_sha256` 顶层映射保留原始来源的已登记摘要，无须原图即可生成。若本地 `tables/raw/` 中有原件，其 SHA-256 必须匹配；不匹配则中止，不会自动覆盖原摘要。原件更换必须人工核对、更新摘要并重新确认受影响的校读记录。
- 每条校读记录包含 `status`、与顶层来源对应的 `source_sha256`、原页/卡编号及本地证据说明 `evidence`、`changes`。不提交证据图片或个人路径。只确认无误时 `changes` 可为空。
- 修正使用从表根起的路径（列表下标从 0 开始），必须同时写原值 `before` 与正确值 `after`。例如结构示意（以下为虚构占位值，不能直接提交为真实校读）：

```json
{
  "status": "partially_proofread",
  "source_sha256": "<该表来源的已登记摘要>",
  "evidence": "<原表页/卡及核对范围>",
  "changes": [
    {"path": ["rows", 0, "modifier"], "before": "旧值", "after": "已核对值"}
  ]
}
```

  `rows`、`columns`、`notes`、`footnotes` 可用此方式修正；需要增删项时替换完整的上层列表或对象。原值不匹配、未知表 ID、来源不匹配或路径无效时，生成在写出前失败，需重新核对。
- 从仓库根目录运行 `python3 tables/build_tables_db.py`。JSON、索引、SQLite 及射击表的兼容展开都从同一份应用校读记录后的数据生成。SQLite 的 `tables` 增加 `source_sha256`、`review_json` 两列；原列不变。索引整体状态在各表不一致时为 `partially_proofread`。
- 提交校读记录与生成产物，并运行 `python3 -m unittest discover -s tests -p 'test_*.py'`。测试在临时目录内用虚构修正验证无原件连续生成、所有镜像一致、过期修正拒绝、射击兼容展开同步；不代表实际表值已校对。

已入库的 45 张表：
- 莫斯科瓦辅助表卡 13 张（射击效果、射击防御、移动、方阵结成、堆叠、补给站、指挥半径、骑兵召回、炮兵牵引、接近/抵抗/近战修正、骑兵散兵骚扰）；
- 30 年规则中文战斗结算表 24 张（射击、士气修正、堆叠违反、火炮、弹药、变阵、榴弹炮偏移、骑兵冲锋/反应/整队、集结方阵、刺塞火炮、移动修正、指挥官伤亡、近战各表等）；
- 随机事件表 2 张、士气等级轨 2 张、英文原版卡独有细表 4 张。

`anxxx.fire_combat.lua_table.json` 可直接注入 `core/an_xxx/engine/fire.lua` 的 `resolve`。

## 已知待校读

1. 骑兵散兵整队表最后两行均印“距离冲锋骑兵 2 格”（`-4` / `-6`），疑似最后一行应为 1 格/邻格，原文如此未擅改。
2. 随机事件表英文长段落为扫描读字，个别词标 `note` 待核。
3. 英文 `Roll to Close Modifiers` 中“目标格兵力弱/强”符号已放大核对为 `+9` / `-9`；`in Column formation` 为 `-6`。
4. 标记库 MK-139/142/147/148/149/150 名称与图像不符，实际图名对照见本库来源说明及 `index.json`。
5. 方阵结成表俄国 3 格范围 `11-56 / 61-66` 按合法有序双骰（11–66，36 个结果）连续衔接，57–60 不是合法骰码，不属于缺口。