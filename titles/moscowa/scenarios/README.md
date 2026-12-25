# 剧本

第 8–13 章每个剧本一份配置。声明时间、CP、事件开关、增援与地图差异。共享单位和地图只引用 ID，胜负由玩家判断。验收 T22。

现状：

- `schevardino.lua` —— 第 8 章舍瓦尔季诺（1812-09-05）已落地：30 回合、CP、事件表关、俄军初设 30 个单位、增援 48 条 7 波次。
  `map_overrides` 留空（8.1.2 停用桥梁要有地名层才能定位格边），因此 core 判定为 `missing(map_overrides)`，属预期而非缺陷。
  验收用例 `tests/titles/moscowa/scenarios_real.lua`。
- `borodino.lua` —— 第 9 章莫斯科河会战（1812-09-07）已落地：48 回合 06:00 起、事件表开（9.1 每回合指挥阶段双方各掷两骰）、
  续战 9 月 8 日再 48 回合（9.1.1，非强制）、续战细则与 VP 表按条文原文进 `special`（字符串，不进数值字段）、
  初设 OOB 427 个单位（9.3 俄军 211 + 9.4 法军 216）、增援 16 条 3 波次（8:00 第 7 回合 4 个、8:20 第 8 回合 5 个、8:40 第 9 回合 7 个，全是第 5 军波兰部队）。
  第 9 章条文没有地图差异，因此 `map_overrides = {}` 是「无覆盖」而不是待核；但全章没有规定每回合 CP，
  故 `cp` 留空、core 判定为 `missing(cp)`，属预期而非缺陷。部署位置只到「格区代号 + N 格」（RC/RC1/RC2/R3/R4/R11/R17/R1G/RMM/F13/FYG/LGB/CGB/RGB），
  当前地图无地名与区域标记层，落不到具体格，已登记 `verify`。
- 第 10–13 章待办，做法见 `docs/剧本OOB核对.md` 第 5 节。
- `oob_audit.json` —— 第 8–13 章与单位库的核对记录（逐章首轮粗扫数、未覆盖片段原文、舍瓦尔季诺逐波次明细、第 9 章落地值、库缺项与已裁定记录）。
- `sample_scenario.lua` 仅为合成示例；`fixtures/` 只服务虚构用例 `tests/titles/moscowa/scenarios.lua`。

口径：认不出的单位名进 `verify`，不猜 `unitId`；待核项不得补 0 或空表冒充已核对。
地图差异只用 core 的 `map_overrides`（`{ edge, kind, value, from, to }`，`edge` 为共享格边 id）。
`titles/moscowa/map/area.lua` 的旧写法 `overrides` 已折算到同一套记录（`M.overridesOf`），不再另算一套。
