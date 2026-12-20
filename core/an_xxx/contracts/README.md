# 模块接口 v1

每个 Lua 文件返回模块表或构造函数，不在加载时操作桌面。Python 构建器只负责绑定。现有示例从 tts/global.lua 暴露两个入口。

| 接口 | 输入 | 输出 |
|---|---|---|
| LAB.shiftRoll(tens, ones, steps) | 两个 1–6 的整数、整数步数 | raw 原骰、index 从 0 起的修正序号、value 有效修正骰。越界时 value 缺省，交具体表处理 |
| LAB.nightCavalry(unit) | 含 mp、melee 的印刷值 | 返回新表 mp、melee。作品策略可提供 mpDelta、numerator、denominator |
| LAB.resolveFire(input) | 火力、防御、整数列移、原始有序双骰、整数骰移、注入的表结构 | status、结果码、effects、计算 trace。缺失与空白、明确无损分开 |

## 火力查表输入

表对象使用 `id`、`version`、`columns` 和 `rows`。columns 是按比率严格递增的数组，每列含稳定 `id`、正数 `numerator` 与 `denominator`。rows 用修正后的有序双骰值（11–66）索引，再用列 ID 索引单元格。

单元格必须显式声明 kind：
- `{kind="result", code="...", effects=...}`
- `{kind="blank"}`：表内空白，返回 status=`blank`。
- `{kind="no_loss", code="...", losses=0}`：明确无损，返回 status=`no_loss`。

缺失的表、行、列或单元格返回 status=`missing` 和 reason，不得推断为零伤亡。列移在选出基础比率列后应用；骰移按有序双骰 36 格序号应用。trace 保留输入、选中列、修正骰点和表版本。

最小自造表验收见 `tests/core/fire.lua`，覆盖 T02、T13、T21。不得提交原始表卡或未经核准的表格数值。
