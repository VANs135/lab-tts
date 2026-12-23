# 作品表

《莫斯科瓦》专属表（`moscowa.*`）与通用表（`anxxx.*`）的转录数据统一放在仓库根目录 [`tables/`](../../tables/)，索引见 `tables/index.json`、SQLite 镜像见 `tables/tables.sqlite`。

按表 ID 分文件，区分专属表与通用表的差异。声明版次、来源编号、适用条件与脚注。表值 `status` 为 `proofread` 表示已对照原卡完成人工校读；原始表卡图片与 PDF 不入库。

## 装载与键映射（专规侧，薄层）

| 文件 | 职责 |
|---|---|
| [`json.lua`](json.lua) | 纯 Lua 5.2 薄 JSON 解码器（`M.decode(text)`）。`null` 用哨兵 `M.null` 表示；`M.is_array`／`M.is_null` 供装载器区分数组与对象；解析失败返回 `nil, 原因（含字符位置）`，不返回半成品 |
| [`db.lua`](db.lua) | 薄装载器：取文本（调用方注入 `read_file`，或直接给 `text`／已解表）、解码、报出表头元数据；另提供区间串（`"1-2"`／`"6-射程"`）、单元格取值（`"6^5"`／`"16/12"`／`"—"`）与脚注标记的机械解析。**解析不出的一律报缺，绝不当 0** |
| [`terrain.lua`](terrain.lua) | 地形代码 → 语义：火力防御表列名、跳弹终止（4.74）、上／下坡边（4.75）、工事（4.29／E4.2.9）、大多面堡（E4.1.6）。列名与 JSON 的 `columns` 逐字一致 |
| [`fire_defense_keys.lua`](fire_defense_keys.lua) | 表卡中文行／列标签 → 调用方键（兵种、阵型、`row_suffix` 第三段、斜杠二选一、可选项 6.19） |

消费方是 `titles/moscowa/rules/` 下的三个模块：`fire_defense.lua`（4.29／4.46／6.19 键注入）、`ricochet.lua`（4.74／4.75 跳弹终止地形与斜坡边）、`redoubt.lua`（4.11／4.12 大多面堡自动抵抗）。通规侧不含任何作品表值或标签；本目录只做「表 → 调用方键」的机械映射。

**缺映射不等于零（T21）**：列名没有对应地形代码、行标签没有对应键、单元格取值解析不出、地形代码未映射、缺朝向／缺格／缺行 → 一律显式报缺，并把未映射项逐条列在返回值的 `unmapped` 里，供回核与补录。空白单元格按表卡说明「表上未列该组合」处理，不得推断为任何数值。

用例：`tests/titles/moscowa/tables.lua`（装载器）、`fire_defense.lua`、`ricochet.lua`、`redoubt.lua`，全部为自造合成数据。