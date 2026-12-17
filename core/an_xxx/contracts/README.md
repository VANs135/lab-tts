# 模块接口 v1

每个 Lua 文件返回模块表或构造函数，不在加载时操作桌面。Python 构建器只负责绑定。现有示例从 tts/global.lua 暴露两个入口。

| 接口 | 输入 | 输出 |
|---|---|---|
| LAB.shiftRoll(tens, ones, steps) | 两个 1–6 的整数、整数步数 | raw 原骰、index 从 0 起的修正序号、value 有效修正骰。越界时 value 缺省，交具体表处理 |
| LAB.nightCavalry(unit) | 含 mp、melee 的印刷值 | 返回新表 mp、melee。作品策略可提供 mpDelta、numerator、denominator |

下一批模块拟共用三类结果。接口变更先提 Issue 明确字段和用例。

- done 携带 effects 和 trace，由接入层应用。
- choice 携带 actionId、step、side、options 和可保存的 continuation。
- missing 携带所缺字段、规则编号与补录方式。未知数据不能当成零。

测试使用固定骰序列，单位用稳定 ID。单位数据与物件绑定分离。效果不得包含 TTS 对象引用。
